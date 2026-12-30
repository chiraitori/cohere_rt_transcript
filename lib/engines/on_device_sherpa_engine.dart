import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import '../core/audio/pcm_utils.dart';
import '../models/app_models.dart';
import 'transcription_engine.dart';

/// Paths to the 5 required `cohere-transcribe-2.0-nano` sherpa-onnx files.
class SherpaModelPaths {
  const SherpaModelPaths({
    required this.encoderPath,
    required this.decoderPath,
    required this.tokensPath,
  });

  final String encoderPath;
  final String decoderPath;
  final String tokensPath;
}

/// Runs `cohere-transcribe-2.0-nano` fully offline inside a dedicated worker
/// [Isolate] using `sherpa_onnx` so the UI thread stays smooth at 60 fps.
class OnDeviceSherpaEngine implements TranscriptionEngine {
  OnDeviceSherpaEngine({
    required this.modelPaths,
    this.numThreads = 4,
    this.provider = OnDeviceProvider.auto,
    this.modelName = 'cohere-transcribe-2.0-nano (int4)',
  });

  final SherpaModelPaths modelPaths;
  final int numThreads;
  final OnDeviceProvider provider;

  @override
  final String modelName;

  /// Resolves user-facing provider choice to the exact sherpa-onnx provider string.
  static String resolveProviderName(OnDeviceProvider provider) {
    return switch (provider) {
      OnDeviceProvider.auto => 'cpu',
      OnDeviceProvider.cpu => 'cpu',
      OnDeviceProvider.nnapi => 'nnapi',
    };
  }

  Isolate? _isolate;
  SendPort? _workerPort;
  ReceivePort? _responses;
  final Map<int, Completer<Map<String, dynamic>>> _pending = {};
  int _nextId = 1;
  bool _disposed = false;
  Future<void>? _starting;

  String? _loadedLanguage;
  bool? _loadedUseItn;
  String? _loadedProvider;
  String? _loadedEncoderPath;
  String _activeProvider = 'cpu';
  String? _fallbackReason;

  String get activeProvider => _activeProvider;
  String? get fallbackReason => _fallbackReason;

  @override
  TranscriptionEngineType get type => TranscriptionEngineType.onDevice;

  Future<void> _ensureStarted() async {
    if (_disposed) {
      throw const EngineException('Engine on-device đã bị đóng.');
    }
    if (_workerPort != null) return;
    _starting ??= _spawnWorker();
    await _starting;
  }

  Future<void> _spawnWorker() async {
    final readyPort = ReceivePort();
    _responses = ReceivePort();

    _responses!.listen((dynamic message) {
      if (message is Map<String, dynamic>) {
        final id = message['id'] as int?;
        if (id != null) {
          final completer = _pending.remove(id);
          completer?.complete(message);
        }
      }
    });

    _isolate = await Isolate.spawn(
      _workerEntry,
      readyPort.sendPort,
      debugName: 'sherpa_cohere_worker',
    );

    final workerPort = await readyPort.first as SendPort;
    readyPort.close();
    _workerPort = workerPort;

    // Register main response port with worker.
    workerPort.send({
      'cmd': 'init',
      'replyTo': _responses!.sendPort,
    });
  }

  Future<Map<String, dynamic>> _callWorker(Map<String, dynamic> payload) async {
    await _ensureStarted();
    final id = _nextId++;
    final completer = Completer<Map<String, dynamic>>();
    _pending[id] = completer;
    _workerPort!.send({
      ...payload,
      'id': id,
    });
    return completer.future;
  }

  /// Preloads the model weights into RAM so first speech utterance has low latency.
  Future<void> warmup({
    required String language,
    required TranscriptMode mode,
  }) async {
    final effectiveLang = language == 'auto' ? 'vi' : language;
    final useItn = mode == TranscriptMode.clean;
    final targetProvider = resolveProviderName(provider);
    if (_loadedLanguage == effectiveLang &&
        _loadedUseItn == useItn &&
        _loadedProvider == targetProvider &&
        _loadedEncoderPath == modelPaths.encoderPath) {
      return;
    }

    final resp = await _callWorker({
      'cmd': 'load',
      'encoder': modelPaths.encoderPath,
      'decoder': modelPaths.decoderPath,
      'tokens': modelPaths.tokensPath,
      'language': effectiveLang,
      'useItn': useItn,
      'numThreads': numThreads.clamp(1, 8),
      'provider': targetProvider,
    });

    if (resp['ok'] != true) {
      throw EngineException(
        resp['error'] as String? ?? 'Không thể tải model ONNX trên thiết bị.',
      );
    }
    _loadedLanguage = effectiveLang;
    _loadedUseItn = useItn;
    _loadedProvider = targetProvider;
    _loadedEncoderPath = modelPaths.encoderPath;
    _activeProvider = resp['activeProvider'] as String? ?? 'cpu';
    _fallbackReason = resp['fallbackReason'] as String?;
  }

  @override
  Future<TranscriptionResult> transcribe(
    Float32List pcm16k, {
    required String language,
    required TranscriptMode mode,
  }) async {
    final effectiveLang = language == 'auto' ? 'vi' : language;
    final useItn = mode == TranscriptMode.clean;
    final audioDurationMs =
        (pcm16k.length * 1000) ~/ PcmUtils.targetSampleRate;

    // Skip sub-100ms buffers so empty tails don't waste an inference pass.
    if (pcm16k.length < 1600) {
      return TranscriptionResult(
        text: '',
        latencyMs: 0,
        audioDurationMs: audioDurationMs,
        detectedLanguage: effectiveLang,
      );
    }

    final targetProvider = resolveProviderName(provider);
    if (_loadedLanguage != effectiveLang ||
        _loadedUseItn != useItn ||
        _loadedProvider != targetProvider) {
      await warmup(language: effectiveLang, mode: mode);
    }

    final transferable = TransferableTypedData.fromList([pcm16k]);
    final resp = await _callWorker({
      'cmd': 'decode',
      'samples': transferable,
      'sampleRate': PcmUtils.targetSampleRate,
    });

    if (resp['ok'] != true) {
      throw EngineException(
        resp['error'] as String? ?? 'Lỗi giải mã âm thanh on-device.',
      );
    }

    return TranscriptionResult(
      text: (resp['text'] as String? ?? '').trim(),
      latencyMs: resp['latencyMs'] as int? ?? 0,
      audioDurationMs: audioDurationMs,
      detectedLanguage: effectiveLang,
    );
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final port = _workerPort;
    if (port != null) {
      final completer = Completer<Map<String, dynamic>>();
      final id = _nextId++;
      _pending[id] = completer;
      port.send({'cmd': 'dispose', 'id': id});
      try {
        await completer.future.timeout(const Duration(seconds: 3));
      } catch (_) {}
    }
    for (final c in _pending.values) {
      if (!c.isCompleted) {
        c.complete({'ok': false, 'error': 'Worker disposed'});
      }
    }
    _pending.clear();
    _responses?.close();
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _workerPort = null;
    _responses = null;
  }

  static sherpa.OfflineRecognizerConfig _buildConfig(
    Map<String, dynamic> raw,
    String providerName,
  ) {
    return sherpa.OfflineRecognizerConfig(
      feat: const sherpa.FeatureConfig(sampleRate: 16000, featureDim: 128),
      model: sherpa.OfflineModelConfig(
        cohereTranscribe: sherpa.OfflineCohereTranscribeModelConfig(
          encoder: raw['encoder'] as String,
          decoder: raw['decoder'] as String,
          language: raw['language'] as String,
          usePunct: true,
          useItn: raw['useItn'] as bool? ?? true,
        ),
        tokens: raw['tokens'] as String,
        numThreads: raw['numThreads'] as int? ?? 4,
        debug: false,
        provider: providerName,
      ),
      decodingMethod: 'greedy_search',
    );
  }

  static void _workerEntry(SendPort readyPort) {
    final inbox = ReceivePort();
    readyPort.send(inbox.sendPort);

    SendPort? replyPort;
    sherpa.OfflineRecognizer? recognizer;
    var bindingsInitialized = false;

    inbox.listen((dynamic raw) {
      if (raw is! Map<String, dynamic>) return;
      final cmd = raw['cmd'] as String?;
      final id = raw['id'] as int?;

      if (cmd == 'init') {
        replyPort = raw['replyTo'] as SendPort?;
        return;
      }

      if (cmd == 'dispose') {
        try {
          recognizer?.free();
          recognizer = null;
        } catch (_) {}
        if (id != null) {
          replyPort?.send({'id': id, 'ok': true});
        }
        inbox.close();
        return;
      }

      if (cmd == 'load') {
        try {
          if (!bindingsInitialized) {
            sherpa.initBindings();
            bindingsInitialized = true;
          }

          recognizer?.free();
          recognizer = null;

          final requestedProvider = raw['provider'] as String? ?? 'cpu';
          var activeProvider = requestedProvider;
          String? fallbackReason;

          try {
            recognizer = sherpa.OfflineRecognizer(
              _buildConfig(raw, requestedProvider),
            );
          } catch (e) {
            if (requestedProvider == 'cpu') rethrow;
            activeProvider = 'cpu';
            fallbackReason =
                'Không khởi tạo được $requestedProvider ($e), đã tự chuyển về CPU (KleidiAI int4).';
            recognizer = sherpa.OfflineRecognizer(_buildConfig(raw, 'cpu'));
          }

          replyPort?.send({
            'id': id,
            'ok': true,
            'activeProvider': activeProvider,
            'fallbackReason': fallbackReason,
          });
        } catch (e) {
          replyPort?.send({
            'id': id,
            'ok': false,
            'error': 'Không thể khởi tạo sherpa-onnx: $e',
          });
        }
        return;
      }

      if (cmd == 'decode') {
        final rec = recognizer;
        if (rec == null) {
          replyPort?.send({
            'id': id,
            'ok': false,
            'error': 'Model chưa được tải vào bộ nhớ.',
          });
          return;
        }

        sherpa.OfflineStream? stream;
        try {
          final transferable = raw['samples'] as TransferableTypedData;
          final buffer = transferable.materialize();
          final samples = buffer.asFloat32List();
          final sampleRate = raw['sampleRate'] as int? ?? 16000;

          final sw = Stopwatch()..start();
          stream = rec.createStream();
          stream.acceptWaveform(samples: samples, sampleRate: sampleRate);
          rec.decode(stream);
          final result = rec.getResult(stream);
          sw.stop();

          replyPort?.send({
            'id': id,
            'ok': true,
            'text': result.text,
            'latencyMs': sw.elapsedMilliseconds,
          });
        } catch (e) {
          replyPort?.send({
            'id': id,
            'ok': false,
            'error': 'Lỗi suy luận on-device: $e',
          });
        } finally {
          stream?.free();
        }
      }
    });
  }
}
