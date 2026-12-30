import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../engines/on_device_sherpa_engine.dart';
import '../models/app_models.dart';

/// Immutable specification for a single file in a pinned Hugging Face model pack.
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

/// Immutable manifest describing one downloadable on-device `sherpa-onnx` pack.
class ModelPackSpec {
  const ModelPackSpec({
    required this.variant,
    required this.repoId,
    required this.pinnedCommit,
    required this.folderName,
    required this.sizeSummary,
    required this.files,
  });

  final OnDeviceModelVariant variant;
  final String repoId;
  final String pinnedCommit;
  final String folderName;
  final String sizeSummary;
  final List<ModelFileSpec> files;

  int get totalBytes => files.fold(0, (sum, f) => sum + f.sizeBytes);

  String downloadUrlFor(String filename) =>
      'https://huggingface.co/$repoId/resolve/$pinnedCommit/$filename';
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

/// Manages downloading, resuming, SHA-256 verification, and cleanup of pinned
/// `sherpa-onnx` model packs for Cohere Transcribe 2.0 Nano (int4) and Full 2B (int8).
class ModelDownloadService extends ChangeNotifier {
  ModelDownloadService({http.Client? client})
      : _client = client ?? http.Client();

  static const ModelPackSpec nanoInt4Pack = ModelPackSpec(
    variant: OnDeviceModelVariant.nanoInt4,
    repoId: 'douinc/cohere-transcribe-2.0-nano-sherpa-onnx-compact',
    pinnedCommit: 'ce314e84b6375d25219ad377a70b16bfa87210be',
    folderName: 'cohere_transcribe_2_0_nano_int4',
    sizeSummary: '458 MiB',
    files: [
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
    ],
  );

  static const ModelPackSpec fullInt8Pack = ModelPackSpec(
    variant: OnDeviceModelVariant.fullInt8,
    repoId: 'sakurasui/cohere-transcribe-2.0-sherpa-onnx-int8',
    pinnedCommit: '547f4f99834883cb3ce964a83d538ea476f5ccfb',
    folderName: 'cohere_transcribe_2_0_full_int8',
    sizeSummary: '2.00 GiB',
    files: [
      ModelFileSpec(
        filename: 'tokens.txt',
        sizeBytes: 207432,
        sha256:
            '21ab6cd6f8e45f78021764f2e904e66434ff3a82508463a7f0a218eada320899',
      ),
      ModelFileSpec(
        filename: 'decoder.onnx',
        sizeBytes: 646914,
        sha256:
            'f7eebbf5803b4bf586777206ab0ffa5825c2f459f7ca012e9b0ed05e305ca7ea',
      ),
      ModelFileSpec(
        filename: 'encoder.onnx',
        sizeBytes: 9810832,
        sha256:
            '667d38fb12725f9bc5f1e3899659752b127ce74843d575306b2ec861554917c7',
      ),
      ModelFileSpec(
        filename: 'decoder.onnx.data',
        sizeBytes: 139661312,
        sha256:
            'b58ed114afcb2df6dd40374e6c4ef2bfb89572db10d5ae858a782e947466a5b8',
      ),
      ModelFileSpec(
        filename: 'encoder.onnx.data',
        sizeBytes: 1997842432,
        sha256:
            '62fbea08306f13c47fb50c0537d3fecf21e1cd69391b54a07b582a7a182adfb5',
      ),
    ],
  );

  static const Map<OnDeviceModelVariant, ModelPackSpec> packs = {
    OnDeviceModelVariant.nanoInt4: nanoInt4Pack,
    OnDeviceModelVariant.fullInt8: fullInt8Pack,
  };

  // Backwards-compatible defaults referencing the compact Nano pack.
  static const String repoId =
      'douinc/cohere-transcribe-2.0-nano-sherpa-onnx-compact';
  static const String pinnedCommit = 'ce314e84b6375d25219ad377a70b16bfa87210be';
  static const String modelFolderName = 'cohere_transcribe_2_0_nano_int4';
  static const int totalModelBytes =
      207432 + 378953 + 362558 + 103862272 + 375134208; // 479,945,423 bytes

  static ModelPackSpec packFor(OnDeviceModelVariant variant) => packs[variant]!;

  static String formatBytes(int bytes) {
    if (bytes >= 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GiB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MiB';
  }

  final http.Client _client;
  OnDeviceModelVariant _activeVariant = OnDeviceModelVariant.nanoInt4;
  OnDeviceModelVariant get activeVariant => _activeVariant;
  ModelPackSpec get activePack => packFor(_activeVariant);

  final Map<OnDeviceModelVariant, ModelDownloadState> _states = {
    OnDeviceModelVariant.nanoInt4: ModelDownloadState(
      totalBytes: nanoInt4Pack.totalBytes,
    ),
    OnDeviceModelVariant.fullInt8: ModelDownloadState(
      totalBytes: fullInt8Pack.totalBytes,
    ),
  };

  final Set<OnDeviceModelVariant> _cancelRequested = {};

  ModelDownloadState get state => stateFor(_activeVariant);

  ModelDownloadState stateFor(OnDeviceModelVariant variant) =>
      _states[variant] ??
      ModelDownloadState(totalBytes: packFor(variant).totalBytes);

  bool isReadyFor(OnDeviceModelVariant variant) => stateFor(variant).isReady;

  void setActiveVariant(OnDeviceModelVariant variant) {
    if (_activeVariant == variant) return;
    _activeVariant = variant;
    notifyListeners();
  }

  Future<Directory> getModelDirectory({OnDeviceModelVariant? variant}) async {
    final pack = packFor(variant ?? _activeVariant);
    final supportDir = await getApplicationSupportDirectory();
    final dir = Directory(p.join(supportDir.path, 'models', pack.folderName));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<SherpaModelPaths?> getReadyModelPaths({
    OnDeviceModelVariant? variant,
  }) async {
    final pack = packFor(variant ?? _activeVariant);
    final dir = await getModelDirectory(variant: pack.variant);
    for (final spec in pack.files) {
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

  Future<void> checkAllInstalledStatus() async {
    await Future.wait(
      OnDeviceModelVariant.values.map((v) => checkInstalledStatus(variant: v)),
    );
  }

  Future<void> checkInstalledStatus({OnDeviceModelVariant? variant}) async {
    final target = variant ?? _activeVariant;
    final pack = packFor(target);
    _emit(
      target,
      ModelDownloadState(
        status: ModelDownloadStatus.checking,
        totalBytes: pack.totalBytes,
      ),
    );
    final dir = await getModelDirectory(variant: target);
    var existingBytes = 0;
    var allComplete = true;

    for (final spec in pack.files) {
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
      target,
      ModelDownloadState(
        status: allComplete
            ? ModelDownloadStatus.ready
            : ModelDownloadStatus.idle,
        bytesDownloaded: existingBytes.clamp(0, pack.totalBytes),
        totalBytes: pack.totalBytes,
      ),
    );
  }

  Future<void> downloadModel({OnDeviceModelVariant? variant}) async {
    final target = variant ?? _activeVariant;
    final pack = packFor(target);
    if (stateFor(target).isBusy) return;
    _cancelRequested.remove(target);

    final dir = await getModelDirectory(variant: target);
    var completedBytes = 0;

    try {
      for (final spec in pack.files) {
        if (_cancelRequested.contains(target)) {
          _emitCancelled(target, completedBytes);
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
            pack: pack,
            spec: spec,
            partFile: partFile,
            offset: existingPartBytes,
            baseCompletedBytes: completedBytes,
          );
        }

        if (_cancelRequested.contains(target)) {
          _emitCancelled(target, completedBytes + existingPartBytes);
          return;
        }

        // Streamed SHA-256 verification keeps RAM usage flat even on 2 GB files.
        _emit(
          target,
          ModelDownloadState(
            status: ModelDownloadStatus.verifying,
            bytesDownloaded: completedBytes + spec.sizeBytes,
            totalBytes: pack.totalBytes,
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
        target,
        ModelDownloadState(
          status: ModelDownloadStatus.ready,
          bytesDownloaded: pack.totalBytes,
          totalBytes: pack.totalBytes,
        ),
      );
    } catch (e) {
      if (_cancelRequested.contains(target)) {
        _emitCancelled(target, completedBytes);
        return;
      }
      _emit(
        target,
        ModelDownloadState(
          status: ModelDownloadStatus.error,
          bytesDownloaded: completedBytes,
          totalBytes: pack.totalBytes,
          errorMessage: 'Tải model thất bại: $e',
        ),
      );
    }
  }

  Future<void> _downloadSingleFile({
    required ModelPackSpec pack,
    required ModelFileSpec spec,
    required File partFile,
    required int offset,
    required int baseCompletedBytes,
  }) async {
    final uri = Uri.parse(pack.downloadUrlFor(spec.filename));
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
        if (_cancelRequested.contains(pack.variant)) {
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
            pack.variant,
            ModelDownloadState(
              status: ModelDownloadStatus.downloading,
              bytesDownloaded: baseCompletedBytes + fileBytes,
              totalBytes: pack.totalBytes,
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

    if (!_cancelRequested.contains(pack.variant) &&
        fileBytes != spec.sizeBytes) {
      throw Exception(
        'Tệp ${spec.filename} tải thiếu ($fileBytes / ${spec.sizeBytes} bytes).',
      );
    }
  }

  void cancelDownload({OnDeviceModelVariant? variant}) {
    _cancelRequested.add(variant ?? _activeVariant);
  }

  Future<void> deleteModel({OnDeviceModelVariant? variant}) async {
    final target = variant ?? _activeVariant;
    final pack = packFor(target);
    _cancelRequested.add(target);
    final dir = await getModelDirectory(variant: target);
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
    _emit(
      target,
      ModelDownloadState(
        status: ModelDownloadStatus.idle,
        totalBytes: pack.totalBytes,
      ),
    );
  }

  Future<String> _computeSha256(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString();
  }

  void _emitCancelled(OnDeviceModelVariant target, int downloaded) {
    final pack = packFor(target);
    _emit(
      target,
      ModelDownloadState(
        status: ModelDownloadStatus.cancelled,
        bytesDownloaded: downloaded.clamp(0, pack.totalBytes),
        totalBytes: pack.totalBytes,
      ),
    );
  }

  void _emit(OnDeviceModelVariant target, ModelDownloadState next) {
    _states[target] = next;
    notifyListeners();
  }

  @override
  void dispose() {
    _cancelRequested.addAll(OnDeviceModelVariant.values);
    _client.close();
    super.dispose();
  }
}
