import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../engines/on_device_sherpa_engine.dart';

/// Immutable specification for a single file in the pinned Hugging Face model pack.
class ModelFileSpec {
  const ModelFileSpec({
    required this.filename,
    required this.sizeBytes,
    required this.sha256,
  });

  final String filename;
  final int sizeBytes;
  final String sha256;
}

enum ModelDownloadStatus {
  idle,
  checking,
  downloading,
  verifying,
  ready,
  error,
  cancelled,
}

class ModelDownloadState {
  const ModelDownloadState({
    this.status = ModelDownloadStatus.idle,
    this.bytesDownloaded = 0,
    this.totalBytes = ModelDownloadService.totalModelBytes,
    this.speedBytesPerSec = 0,
    this.currentFile = '',
    this.errorMessage,
  });

  final ModelDownloadStatus status;
  final int bytesDownloaded;
  final int totalBytes;
  final double speedBytesPerSec;
  final String currentFile;
  final String? errorMessage;

  double get progress =>
      totalBytes > 0 ? (bytesDownloaded / totalBytes).clamp(0.0, 1.0) : 0.0;

  bool get isReady => status == ModelDownloadStatus.ready;
  bool get isBusy =>
      status == ModelDownloadStatus.checking ||
      status == ModelDownloadStatus.downloading ||
      status == ModelDownloadStatus.verifying;
}

/// Manages downloading, resuming, SHA-256 verification, and cleanup of the
/// compact int4 `cohere-transcribe-2.0-nano` sherpa-onnx model pack.
class ModelDownloadService extends ChangeNotifier {
  ModelDownloadService({http.Client? client})
      : _client = client ?? http.Client();

  static const String repoId =
      'douinc/cohere-transcribe-2.0-nano-sherpa-onnx-compact';
  static const String pinnedCommit = 'ce314e84b6375d25219ad377a70b16bfa87210be';
  static const String modelFolderName = 'cohere_transcribe_2_0_nano_int4';

  static const List<ModelFileSpec> files = [
    ModelFileSpec(
      filename: 'tokens.txt',
      sizeBytes: 207432,
      sha256:
          '21ab6cd6f8e45f78021764f2e904e66434ff3a82508463a7f0a218eada320899',
    ),
    ModelFileSpec(
      filename: 'encoder.onnx',
      sizeBytes: 378953,
      sha256:
          'fe9533c8ca1751a387f953dee23630b93af3a4200753e8c9adc024fb8d13f8c2',
    ),
    ModelFileSpec(
      filename: 'decoder.onnx',
      sizeBytes: 362558,
      sha256:
          '761befa0e417423e3a57e5d7f04a6f9135779abc949ee8009e5973c5dababb5a',
    ),
    ModelFileSpec(
      filename: 'decoder.onnx.data',
      sizeBytes: 103862272,
      sha256:
          'd920308c540eda9bbd5b704ceb0abfc4bc89c8621c86903418baf24c3a786369',
    ),
    ModelFileSpec(
      filename: 'encoder.onnx.data',
      sizeBytes: 375134208,
      sha256:
          '11578f6b291907a062353bdd0fdfb96d68bf12283b007d9638e5fbd0ae24d984',
    ),
  ];

  static const int totalModelBytes =
      207432 + 378953 + 362558 + 103862272 + 375134208; // 479,945,423 bytes

  final http.Client _client;
  ModelDownloadState _state = const ModelDownloadState();
  ModelDownloadState get state => _state;

  bool _cancelRequested = false;

  static String downloadUrlFor(String filename) {
    return 'https://huggingface.co/$repoId/resolve/$pinnedCommit/$filename';
  }

  Future<Directory> getModelDirectory() async {
    final supportDir = await getApplicationSupportDirectory();
    final dir = Directory(p.join(supportDir.path, 'models', modelFolderName));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<SherpaModelPaths?> getReadyModelPaths() async {
    final dir = await getModelDirectory();
    for (final spec in files) {
      final file = File(p.join(dir.path, spec.filename));
      if (!await file.exists()) return null;
      if (await file.length() != spec.sizeBytes) return null;
    }
    return SherpaModelPaths(
      encoderPath: p.join(dir.path, 'encoder.onnx'),
      decoderPath: p.join(dir.path, 'decoder.onnx'),
      tokensPath: p.join(dir.path, 'tokens.txt'),
    );
  }

  Future<void> checkInstalledStatus() async {
    _emit(const ModelDownloadState(status: ModelDownloadStatus.checking));
    final dir = await getModelDirectory();
    var existingBytes = 0;
    var allComplete = true;

    for (final spec in files) {
      final file = File(p.join(dir.path, spec.filename));
      final part = File(p.join(dir.path, '${spec.filename}.part'));
      if (await file.exists() && await file.length() == spec.sizeBytes) {
        existingBytes += spec.sizeBytes;
      } else {
        allComplete = false;
        if (await part.exists()) {
          existingBytes += await part.length();
        }
      }
    }

    _emit(
      ModelDownloadState(
        status: allComplete
            ? ModelDownloadStatus.ready
            : ModelDownloadStatus.idle,
        bytesDownloaded: existingBytes.clamp(0, totalModelBytes),
        totalBytes: totalModelBytes,
      ),
    );
  }

  Future<void> downloadModel() async {
    if (_state.isBusy) return;
    _cancelRequested = false;

    final dir = await getModelDirectory();
    var completedBytes = 0;

    try {
      for (final spec in files) {
        if (_cancelRequested) {
          _emitCancelled(completedBytes);
          return;
        }

        final targetFile = File(p.join(dir.path, spec.filename));
        if (await targetFile.exists() &&
            await targetFile.length() == spec.sizeBytes) {
          completedBytes += spec.sizeBytes;
          continue;
        }

        final partFile = File(p.join(dir.path, '${spec.filename}.part'));
        var existingPartBytes =
            await partFile.exists() ? await partFile.length() : 0;
        if (existingPartBytes > spec.sizeBytes) {
          await partFile.delete();
          existingPartBytes = 0;
        }

        if (existingPartBytes < spec.sizeBytes) {
          await _downloadSingleFile(
            spec: spec,
            partFile: partFile,
            offset: existingPartBytes,
            baseCompletedBytes: completedBytes,
          );
        }

        if (_cancelRequested) {
          _emitCancelled(completedBytes + existingPartBytes);
          return;
        }

        // Streamed SHA-256 verification before promoting .part -> final file.
        _emit(
          ModelDownloadState(
            status: ModelDownloadStatus.verifying,
            bytesDownloaded: completedBytes + spec.sizeBytes,
            totalBytes: totalModelBytes,
            currentFile: spec.filename,
          ),
        );

        final actualHash = await _computeSha256(partFile);
        if (actualHash != spec.sha256) {
          if (await partFile.exists()) {
            await partFile.delete();
          }
          throw Exception(
            'Checksum SHA-256 không khớp cho ${spec.filename}. Hãy thử tải lại.',
          );
        }

        if (await targetFile.exists()) {
          await targetFile.delete();
        }
        await partFile.rename(targetFile.path);
        completedBytes += spec.sizeBytes;
      }

      _emit(
        const ModelDownloadState(
          status: ModelDownloadStatus.ready,
          bytesDownloaded: totalModelBytes,
          totalBytes: totalModelBytes,
        ),
      );
    } catch (e) {
      if (_cancelRequested) {
        _emitCancelled(completedBytes);
        return;
      }
      _emit(
        ModelDownloadState(
          status: ModelDownloadStatus.error,
          bytesDownloaded: completedBytes,
          totalBytes: totalModelBytes,
          errorMessage: 'Tải model thất bại: $e',
        ),
      );
    }
  }

  Future<void> _downloadSingleFile({
    required ModelFileSpec spec,
    required File partFile,
    required int offset,
    required int baseCompletedBytes,
  }) async {
    final uri = Uri.parse(downloadUrlFor(spec.filename));
    final request = http.Request('GET', uri);
    if (offset > 0) {
      request.headers['Range'] = 'bytes=$offset-';
    }

    final response = await _client.send(request);
    final isPartial = response.statusCode == 206 && offset > 0;
    if (response.statusCode != 200 && !isPartial) {
      throw Exception('HTTP ${response.statusCode} khi tải ${spec.filename}');
    }

    final actualStart = isPartial ? offset : 0;
    final sink = partFile.openWrite(
      mode: isPartial ? FileMode.append : FileMode.write,
    );

    var fileBytes = actualStart;
    var lastEmitTime = DateTime.now();
    var bytesSinceEmit = 0;

    try {
      await for (final chunk in response.stream) {
        if (_cancelRequested) {
          break;
        }
        sink.add(chunk);
        fileBytes += chunk.length;
        bytesSinceEmit += chunk.length;

        final now = DateTime.now();
        final elapsedMs = now.difference(lastEmitTime).inMilliseconds;
        if (elapsedMs >= 150) {
          final speed = bytesSinceEmit * 1000.0 / elapsedMs;
          _emit(
            ModelDownloadState(
              status: ModelDownloadStatus.downloading,
              bytesDownloaded: baseCompletedBytes + fileBytes,
              totalBytes: totalModelBytes,
              speedBytesPerSec: speed,
              currentFile: spec.filename,
            ),
          );
          lastEmitTime = now;
          bytesSinceEmit = 0;
        }
      }
      await sink.flush();
    } finally {
      await sink.close();
    }

    if (!_cancelRequested && fileBytes != spec.sizeBytes) {
      throw Exception(
        'Tệp ${spec.filename} tải thiếu ($fileBytes / ${spec.sizeBytes} bytes).',
      );
    }
  }

  void cancelDownload() {
    _cancelRequested = true;
  }

  Future<void> deleteModel() async {
    _cancelRequested = true;
    final dir = await getModelDirectory();
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
    _emit(const ModelDownloadState(status: ModelDownloadStatus.idle));
  }

  Future<String> _computeSha256(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString();
  }

  void _emitCancelled(int downloaded) {
    _emit(
      ModelDownloadState(
        status: ModelDownloadStatus.cancelled,
        bytesDownloaded: downloaded.clamp(0, totalModelBytes),
        totalBytes: totalModelBytes,
      ),
    );
  }

  void _emit(ModelDownloadState next) {
    _state = next;
    notifyListeners();
  }

  @override
  void dispose() {
    _cancelRequested = true;
    _client.close();
    super.dispose();
  }
}
