import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';
import 'package:uuid/uuid.dart';

import '../core/audio/local_agreement.dart';
import '../core/audio/pcm_utils.dart';
import '../core/audio/vad_segmenter.dart';
import '../core/audio/wav_file_writer.dart';
import '../core/export/transcript_formatter.dart';
import '../engines/cohere_api_engine.dart';
import '../engines/on_device_sherpa_engine.dart';
import '../engines/openai_compatible_engine.dart';
import '../engines/transcription_engine.dart';
import '../models/app_models.dart';
import 'hyper_island_service.dart';
import 'model_download_service.dart';
import 'storage_service.dart';

enum LiveRecordingPhase { idle, warmingUp, listening, finalizing }

/// Central app controller coordinating settings, local history, model status,
/// audio capture, VAD sliding-window decoding, and LocalAgreement-2 stabilization.
class AppController extends ChangeNotifier {
  AppController({
    SettingsStorage? settingsStorage,
    HistoryDatabase? historyDatabase,
    ModelDownloadService? modelDownloads,
    HyperIslandService? hyperIsland,
  })  : _settingsStorage = settingsStorage ?? SettingsStorage(),
        _historyDb = historyDatabase ?? HistoryDatabase(),
        modelDownloads = modelDownloads ?? ModelDownloadService() {
    this.modelDownloads.addListener(_onModelDownloadChanged);
    _hyperIsland = hyperIsland ??
        HyperIslandService(
          onStopRequested: () => unawaited(stopRecording()),
        );
  }

  final SettingsStorage _settingsStorage;
  final HistoryDatabase _historyDb;
  final ModelDownloadService modelDownloads;
  late final HyperIslandService _hyperIsland;
  final AudioRecorder _recorder = AudioRecorder();
  final Uuid _uuid = const Uuid();

  final PcmByteAccumulator _pcmAccumulator = PcmByteAccumulator();
  final VadSegmenter _vad = VadSegmenter();
  final LocalAgreementTracker _agreement = LocalAgreementTracker();

  /// Smooth waveform bars (36 normalized values in `[0.04, 1.0]`).
  final ValueNotifier<List<double>> waveformLevels =
      ValueNotifier<List<double>>(List<double>.filled(36, 0.06));

  /// High-frequency elapsed timer notifier so the recording clock updates
  /// without rebuilding the transcript ListView (preventing scroll hijack).
  final ValueNotifier<int> elapsedMsNotifier = ValueNotifier<int>(0);

  AppSettings _settings = const AppSettings();
  AppSettings get settings => _settings;

  HyperIslandCapabilities _islandCapabilities = const HyperIslandCapabilities();
  HyperIslandCapabilities get islandCapabilities => _islandCapabilities;

  DevicePerformanceInfo _deviceInfo = const DevicePerformanceInfo();
  DevicePerformanceInfo get deviceInfo => _deviceInfo;

  String _activeOnDeviceProvider = 'cpu';
  String get activeOnDeviceProvider => _activeOnDeviceProvider;

  String? _providerFallbackNote;
  String? get providerFallbackNote => _providerFallbackNote;

  int get effectiveOnDeviceThreads => _settings.autoTuneThreads
      ? _deviceInfo.recommendedThreads.clamp(1, 8)
      : _settings.numThreads.clamp(1, 8);

  String get activeRuntimeSummary {
    final providerLabel = _activeOnDeviceProvider == 'nnapi'
        ? 'NNAPI'
        : _settings.onDeviceModelVariant == OnDeviceModelVariant.fullInt8
            ? 'CPU (int8 · 2B)'
            : 'CPU (KleidiAI int4)';
    return '$providerLabel · $effectiveOnDeviceThreads luồng';
  }

  String _cohereApiKey = '';
  String get cohereApiKey => _cohereApiKey;

  String _selfHostedApiKey = '';
  String get selfHostedApiKey => _selfHostedApiKey;

  List<TranscriptSession> _history = [];
  List<TranscriptSession> get history => _history;

  String _historyQuery = '';
  String get historyQuery => _historyQuery;

  LiveRecordingPhase _phase = LiveRecordingPhase.idle;
  LiveRecordingPhase get phase => _phase;

  final List<TranscriptSegment> _segments = [];
  List<TranscriptSegment> get segments => List.unmodifiable(_segments);

  /// Live text inside the active utterance: committed prefix + unstable tail.
  String _liveCommitted = '';
  String get liveCommitted => _liveCommitted;

  String _livePartial = '';
  String get livePartial => _livePartial;

  bool _isSpeaking = false;
  bool get isSpeaking => _isSpeaking;

  int _elapsedMs = 0;
  int get elapsedMs => _elapsedMs;

  int? _lastLatencyMs;
  int? get lastLatencyMs => _lastLatencyMs;

  double? _lastRtf;
  double? get lastRtf => _lastRtf;

  String? _statusError;
  String? get statusError => _statusError;

  String? _lastSavedSessionId;
  String? get lastSavedSessionId => _lastSavedSessionId;

  String? _activeAudioPath;
  String? get activeAudioPath => _activeAudioPath;

  bool _initialized = false;
  bool get initialized => _initialized;

  TranscriptionEngine? _activeEngine;
  StreamSubscription<Uint8List>? _audioSub;
  Timer? _elapsedTimer;
  DateTime? _sessionStartTime;
  int _activeUtteranceStartMs = 0;
  int _activeUtteranceEndMs = 0;
  WavFileWriter? _wavWriter;
  Future<void> _wavWriteQueue = Future<void>.value();
  Object? _wavWriteError;

  // Decode queue ensures strictly single in-flight inference while coalescing
  // stale partial snapshots and preserving every final utterance flush.
  bool _decodeWorkerRunning = false;
  VadSpeechEvent? _pendingPartialEvent;
  final List<VadSpeechEvent> _pendingFinalEvents = [];
  Completer<void>? _drainCompleter;

  bool get isEngineReady {
    switch (_settings.engineType) {
      case TranscriptionEngineType.onDevice:
        return modelDownloads.isReadyFor(_settings.onDeviceModelVariant);
      case TranscriptionEngineType.cohereApi:
        return _cohereApiKey.trim().isNotEmpty;
      case TranscriptionEngineType.selfHosted:
        return _settings.selfHostedBaseUrl.trim().isNotEmpty;
    }
  }

  String get fullLiveText {
    final parts = <String>[
      ..._segments.map((s) => s.text.trim()).where((t) => t.isNotEmpty),
    ];
    final activeCombined = _joinNonEmpty([_liveCommitted, _livePartial]);
    if (activeCombined.isNotEmpty) {
      parts.add(activeCombined);
    }
    return parts.join('\n');
  }

  int get liveWordCount {
    final text = fullLiveText.trim();
    if (text.isEmpty) return 0;
    return text.split(RegExp(r'\s+')).length;
  }

  Future<void> initialize() async {
    if (_initialized) return;
    _settings = await _settingsStorage.loadSettings();
    _cohereApiKey = await _settingsStorage.loadCohereApiKey();
    _selfHostedApiKey = await _settingsStorage.loadSelfHostedApiKey();
    modelDownloads.setActiveVariant(_settings.onDeviceModelVariant);
    _syncVadConfig();
    await Future.wait([
      modelDownloads.checkAllInstalledStatus(),
      refreshHistory(),
      refreshIslandCapabilities(),
      refreshDeviceInfo(),
    ]);
    _initialized = true;
    notifyListeners();
  }

  Future<void> refreshDeviceInfo() async {
    _deviceInfo = await _hyperIsland.getDeviceInfo();
    _activeOnDeviceProvider =
        OnDeviceSherpaEngine.resolveProviderName(_settings.onDeviceProvider);
    notifyListeners();
  }

  Future<void> refreshIslandCapabilities() async {
    _islandCapabilities = await _hyperIsland.getCapabilities();
    notifyListeners();
  }

  Future<void> openIslandPermissionSettings() async {
    await _hyperIsland.openPromotionSettings();
  }

  void _onModelDownloadChanged() {
    notifyListeners();
  }

  Future<void> updateSettings(AppSettings next) async {
    final engineChanged = next.engineType != _settings.engineType ||
        next.numThreads != _settings.numThreads ||
        next.autoTuneThreads != _settings.autoTuneThreads ||
        next.onDeviceProvider != _settings.onDeviceProvider ||
        next.onDeviceModelVariant != _settings.onDeviceModelVariant ||
        next.cohereModel != _settings.cohereModel ||
        next.selfHostedBaseUrl != _settings.selfHostedBaseUrl ||
        next.selfHostedModel != _settings.selfHostedModel;

    _settings = next;
    modelDownloads.setActiveVariant(next.onDeviceModelVariant);
    _activeOnDeviceProvider =
        OnDeviceSherpaEngine.resolveProviderName(next.onDeviceProvider);
    _providerFallbackNote = null;
    _syncVadConfig();
    await _settingsStorage.saveSettings(next);

    if (engineChanged && _phase == LiveRecordingPhase.idle) {
      await _disposeActiveEngine();
    }
    notifyListeners();
  }

  Future<void> saveCohereApiKey(String key) async {
    _cohereApiKey = key.trim();
    await _settingsStorage.saveCohereApiKey(_cohereApiKey);
    if (_settings.engineType == TranscriptionEngineType.cohereApi &&
        _phase == LiveRecordingPhase.idle) {
      await _disposeActiveEngine();
    }
    notifyListeners();
  }

  Future<void> saveSelfHostedApiKey(String key) async {
    _selfHostedApiKey = key.trim();
    await _settingsStorage.saveSelfHostedApiKey(_selfHostedApiKey);
    if (_settings.engineType == TranscriptionEngineType.selfHosted &&
        _phase == LiveRecordingPhase.idle) {
      await _disposeActiveEngine();
    }
    notifyListeners();
  }

  Future<String> testSelfHostedConnection(String url, String apiKey) async {
    final tempEngine = OpenAiCompatibleEngine(
      baseUrl: url,
      apiKey: apiKey,
      model: _settings.selfHostedModel,
    );
    try {
      return await tempEngine.testConnection();
    } finally {
      await tempEngine.dispose();
    }
  }

  void clearError() {
    _statusError = null;
    notifyListeners();
  }

  void startNewSessionView() {
    if (_phase != LiveRecordingPhase.idle) return;
    _segments.clear();
    _liveCommitted = '';
    _livePartial = '';
    _elapsedMs = 0;
    elapsedMsNotifier.value = 0;
    _lastLatencyMs = null;
    _lastRtf = null;
    _lastSavedSessionId = null;
    _activeAudioPath = null;
    _statusError = null;
    waveformLevels.value = List<double>.filled(36, 0.06);
    notifyListeners();
  }

  /// Seeds live state for widget regression tests (scroll lock, instant playback).
  @visibleForTesting
  void seedTestState({
    LiveRecordingPhase? phase,
    List<TranscriptSegment>? segments,
    String? liveCommitted,
    String? livePartial,
    String? activeAudioPath,
    String? lastSavedSessionId,
    int? elapsedMs,
  }) {
    if (phase != null) _phase = phase;
    if (segments != null) {
      _segments
        ..clear()
        ..addAll(segments);
    }
    if (liveCommitted != null) _liveCommitted = liveCommitted;
    if (livePartial != null) _livePartial = livePartial;
    if (activeAudioPath != null) _activeAudioPath = activeAudioPath;
    if (lastSavedSessionId != null) _lastSavedSessionId = lastSavedSessionId;
    if (elapsedMs != null) {
      _elapsedMs = elapsedMs;
      elapsedMsNotifier.value = elapsedMs;
    }
    notifyListeners();
  }

  Future<void> toggleRecording() async {
    if (_phase == LiveRecordingPhase.listening) {
      await stopRecording();
    } else if (_phase == LiveRecordingPhase.idle) {
      await startRecording();
    }
  }

  Future<void> startRecording() async {
    if (_phase != LiveRecordingPhase.idle) return;
    _statusError = null;

    if (!isEngineReady) {
      _statusError = switch (_settings.engineType) {
        TranscriptionEngineType.onDevice =>
          'Bạn chưa tải model On-device (~480 MB). Nhấn "Tải model" hoặc chuyển sang Cohere API.',
        TranscriptionEngineType.cohereApi =>
          'Bạn chưa nhập Cohere API key trong Cài đặt.',
        TranscriptionEngineType.selfHosted =>
          'Bạn chưa cấu hình URL server tự host trong Cài đặt.',
      };
      notifyListeners();
      return;
    }

    final micStatus = await Permission.microphone.request();
    if (!micStatus.isGranted) {
      _statusError = micStatus.isPermanentlyDenied
          ? 'Quyền micro bị từ chối vĩnh viễn. Vui lòng bật lại trong Cài đặt hệ thống.'
          : 'Cần cấp quyền micro để bắt đầu ghi âm thời gian thực.';
      notifyListeners();
      return;
    }

    if (Platform.isAndroid && _settings.enableHyperIsland) {
      // Request non-blocking notification permission so Hyper Island / FGS can show.
      unawaited(Permission.notification.request());
    }

    _phase = LiveRecordingPhase.warmingUp;
    _segments.clear();
    _liveCommitted = '';
    _livePartial = '';
    _elapsedMs = 0;
    elapsedMsNotifier.value = 0;
    _lastSavedSessionId = _uuid.v4();
    _activeAudioPath = null;
    _wavWriteError = null;
    _pcmAccumulator.reset();
    _vad.reset();
    _agreement.reset();
    _syncVadConfig();
    notifyListeners();

    try {
      final engine = await _ensureActiveEngine();
      if (engine is OnDeviceSherpaEngine) {
        await engine.warmup(
          language: _settings.effectiveLanguageCode,
          mode: _settings.transcriptMode,
        );
        _activeOnDeviceProvider = engine.activeProvider;
        _providerFallbackNote = engine.fallbackReason;
      }

      if (_settings.saveAudioRecording) {
        final supportDir = await getApplicationSupportDirectory();
        final audioPath = p.join(
          supportDir.path,
          'recordings',
          'ameano_${_lastSavedSessionId!}.wav',
        );
        _wavWriter = await WavFileWriter.open(audioPath);
        _wavWriteQueue = Future<void>.value();
      }

      const config = RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: PcmUtils.targetSampleRate,
        numChannels: 1,
        autoGain: true,
        echoCancel: true,
        noiseSuppress: true,
      );

      final stream = await _recorder.startStream(config);
      _sessionStartTime = DateTime.now();
      _phase = LiveRecordingPhase.listening;

      if (_settings.enableHyperIsland) {
        unawaited(
          _hyperIsland.start(
            startTime: _sessionStartTime!,
            chipText: '● 00:00',
            title: 'Ameano • Đang ghi âm',
            preview: 'Đang lắng nghe và chuyển giọng nói thành văn bản…',
          ),
        );
      }

      _elapsedTimer?.cancel();
      _elapsedTimer = Timer.periodic(const Duration(milliseconds: 200), (_) {
        if (_sessionStartTime != null && _phase == LiveRecordingPhase.listening) {
          _elapsedMs = DateTime.now().difference(_sessionStartTime!).inMilliseconds;
          // Update clock notifier only; avoid rebuilding transcript ListView at 5 Hz.
          elapsedMsNotifier.value = _elapsedMs;
          if (_settings.enableHyperIsland) {
            unawaited(
              _hyperIsland.update(
                chipText: '● ${TranscriptFormatter.formatDuration(_elapsedMs)}',
                title: 'Ameano • Đang ghi âm',
                preview: _islandPreviewText(),
              ),
            );
          }
        }
      });

      _audioSub = stream.listen(
        _onPcmChunk,
        onError: (Object error) {
          _statusError = 'Lỗi luồng micro: $error';
          stopRecording();
        },
      );
      notifyListeners();
    } catch (e) {
      await _wavWriter?.abort();
      _wavWriter = null;
      await _hyperIsland.stop();
      _phase = LiveRecordingPhase.idle;
      _statusError = 'Không thể bắt đầu phiên âm: $e';
      notifyListeners();
    }
  }

  Future<void> stopRecording() async {
    if (_phase != LiveRecordingPhase.listening &&
        _phase != LiveRecordingPhase.warmingUp) {
      return;
    }

    _phase = LiveRecordingPhase.finalizing;
    _elapsedTimer?.cancel();
    _elapsedTimer = null;
    if (_sessionStartTime != null) {
      _elapsedMs = DateTime.now().difference(_sessionStartTime!).inMilliseconds;
      elapsedMsNotifier.value = _elapsedMs;
    }
    notifyListeners();

    if (_settings.enableHyperIsland) {
      unawaited(
        _hyperIsland.update(
          chipText: 'Đang chốt',
          title: 'Ameano • Đang hoàn tất…',
          preview: _islandPreviewText(),
          force: true,
        ),
      );
    }

    await _audioSub?.cancel();
    _audioSub = null;
    try {
      if (await _recorder.isRecording()) {
        await _recorder.stop();
      }
    } catch (_) {}

    // Drain queued disk writes and finalize the RIFF/WAVE header.
    final writer = _wavWriter;
    _wavWriter = null;
    if (writer != null) {
      try {
        await _wavWriteQueue;
        final savedPath = await writer.close();
        if (savedPath != null) {
          final wavFile = File(savedPath);
          if (await wavFile.exists() && await wavFile.length() > 44) {
            _activeAudioPath = savedPath;
          } else {
            _activeAudioPath = null;
            _statusError = 'Không lưu được dữ liệu âm thanh (.wav rỗng).';
          }
        }
        if (_wavWriteError != null && _activeAudioPath == null) {
          _statusError = 'Lỗi ghi tệp âm thanh (.wav): $_wavWriteError';
        }
      } catch (e) {
        await writer.abort();
        _activeAudioPath = null;
        _statusError = 'Không thể hoàn tất tệp ghi âm (.wav): $e';
      }
    }

    _isSpeaking = false;
    waveformLevels.value = List<double>.filled(36, 0.06);

    final tailEvent = _vad.flush();
    _pendingPartialEvent = null;
    if (tailEvent != null) {
      _enqueueEvent(tailEvent);
    }

    // Wait for queued final decodes to finish so no trailing sentence is lost.
    if (_decodeWorkerRunning || _pendingFinalEvents.isNotEmpty) {
      _drainCompleter ??= Completer<void>();
      await _drainCompleter!.future.timeout(
        const Duration(seconds: 15),
        onTimeout: () {},
      );
      _drainCompleter = null;
    }

    // Promote any remaining active hypothesis text if final pass was skipped.
    final leftover = _joinNonEmpty([_liveCommitted, _livePartial]);
    if (leftover.isNotEmpty) {
      _segments.add(
        TranscriptSegment(
          id: _uuid.v4(),
          text: leftover,
          startMs: _activeUtteranceStartMs,
          endMs: math.max(_activeUtteranceEndMs, _elapsedMs),
          isFinal: true,
          language: _settings.effectiveLanguageCode,
          latencyMs: _lastLatencyMs,
        ),
      );
      _liveCommitted = '';
      _livePartial = '';
    }

    final saved = await _autoSaveCurrentSession();

    if (_settings.enableHyperIsland) {
      if (saved) {
        unawaited(
          _hyperIsland.finish(
            chipText: 'Đã lưu',
            title: 'Ameano • Đã lưu bản ghi',
            preview: _islandPreviewText(
              fallback: 'Đã lưu tệp ghi âm (${TranscriptFormatter.formatDuration(_elapsedMs)}).',
            ),
          ),
        );
      } else {
        unawaited(_hyperIsland.stop());
      }
    }

    _phase = LiveRecordingPhase.idle;
    notifyListeners();
  }

  Future<void> saveCurrentSessionManually() async {
    if (_segments.isEmpty && _activeAudioPath == null) return;
    await _autoSaveCurrentSession();
    notifyListeners();
  }

  Future<bool> _autoSaveCurrentSession() async {
    final text =
        _segments.map((s) => s.text.trim()).where((t) => t.isNotEmpty).join('\n');
    if (text.isEmpty && _activeAudioPath == null) return false;

    final now = _sessionStartTime ?? DateTime.now();
    final title = _deriveSessionTitle(text, now);
    final sessionId = _lastSavedSessionId ?? _uuid.v4();
    _lastSavedSessionId = sessionId;

    final session = TranscriptSession(
      id: sessionId,
      title: title,
      createdAt: now,
      durationMs: _elapsedMs,
      engineType: _settings.engineType,
      modelName: _settings.activeModelName,
      language: _settings.effectiveLanguageCode,
      transcriptMode: _settings.transcriptMode,
      fullText: text,
      audioPath: _activeAudioPath,
      segments: List<TranscriptSegment>.from(_segments),
    );

    await _historyDb.upsertSession(session);
    await refreshHistory();
    return true;
  }

  String _islandPreviewText({String fallback = 'Đang lắng nghe…'}) {
    final text = fullLiveText.replaceAll('\n', ' ').trim();
    if (text.isEmpty) return fallback;
    if (text.length <= 160) return text;
    return '…${text.substring(text.length - 159)}';
  }

  String _deriveSessionTitle(String fullText, DateTime createdAt) {
    final firstLine = fullText.split('\n').first.trim();
    if (firstLine.isNotEmpty) {
      final words = firstLine.split(RegExp(r'\s+'));
      final snippet = words.take(7).join(' ');
      return words.length > 7 ? '$snippet…' : snippet;
    }
    return 'Bản ghi âm ${DateFormat('dd/MM HH:mm').format(createdAt)}';
  }

  void _onPcmChunk(Uint8List chunk) {
    final writer = _wavWriter;
    if (writer != null && chunk.isNotEmpty) {
      // Copy chunk bytes before async queue so stream buffer reuse can't mutate data.
      final copy = Uint8List.fromList(chunk);
      _wavWriteQueue = _wavWriteQueue.then((_) async {
        try {
          await writer.appendPcm16(copy);
        } catch (e) {
          _wavWriteError ??= e;
        }
      });
    }

    final samples = _pcmAccumulator.push(chunk);
    if (samples.isEmpty) return;

    final rms = PcmUtils.computeRms(samples);
    _pushWaveformLevel(rms);

    final events = _vad.push(samples);
    if (_vad.isSpeaking != _isSpeaking) {
      _isSpeaking = _vad.isSpeaking;
      notifyListeners();
    }

    for (final event in events) {
      _enqueueEvent(event);
    }
  }

  void _pushWaveformLevel(double rms) {
    // Map RMS (~0.0 .. 0.25) to visually expressive bar height [0.06, 1.0].
    final normalized = (math.sqrt((rms * 6.5).clamp(0.0, 1.0))).clamp(0.06, 1.0);
    final current = List<double>.from(waveformLevels.value);
    current.removeAt(0);
    current.add(normalized);
    waveformLevels.value = current;
  }

  void _enqueueEvent(VadSpeechEvent event) {
    if (event.kind == VadEventKind.finalUtterance) {
      _pendingPartialEvent = null;
      _pendingFinalEvents.add(event);
    } else {
      // Coalesce partial windows so inference never backs up.
      _pendingPartialEvent = event;
    }
    if (!_decodeWorkerRunning) {
      unawaited(_processDecodeQueue());
    }
  }

  Future<void> _processDecodeQueue() async {
    _decodeWorkerRunning = true;
    try {
      while (_pendingFinalEvents.isNotEmpty || _pendingPartialEvent != null) {
        final VadSpeechEvent event;
        if (_pendingFinalEvents.isNotEmpty) {
          event = _pendingFinalEvents.removeAt(0);
        } else {
          event = _pendingPartialEvent!;
          _pendingPartialEvent = null;
        }

        await _decodeSingleEvent(event);
      }
    } finally {
      _decodeWorkerRunning = false;
      final completer = _drainCompleter;
      if (completer != null && !completer.isCompleted) {
        completer.complete();
      }
    }
  }

  Future<void> _decodeSingleEvent(VadSpeechEvent event) async {
    final engine = _activeEngine;
    if (engine == null) return;

    final langCode = _settings.effectiveLanguageCode;
    final langMeta = SupportedLanguage.fromCode(langCode);

    try {
      final result = await engine.transcribe(
        event.samples,
        language: langCode,
        mode: _settings.transcriptMode,
      );

      _lastLatencyMs = result.latencyMs;
      _lastRtf = result.rtf;
      _activeUtteranceStartMs = event.startMs;
      _activeUtteranceEndMs = event.endMs;

      // Adapt partial hop window on thermally throttled / slower devices so
      // inference stays responsive without queuing stale audio snapshots.
      if (_settings.engineType == TranscriptionEngineType.onDevice &&
          result.latencyMs > 0) {
        final baseHop = _settings.effectiveHopIntervalMs;
        final adaptiveHop = result.latencyMs > baseHop
            ? math.min(3000, math.max(baseHop, result.latencyMs + 250))
            : baseHop;
        _vad.updateConfig(
          baseThreshold: _settings.vadThreshold,
          endpointSilenceMs: _settings.endpointSilenceMs,
          hopIntervalMs: adaptiveHop,
        );
      }

      if (event.kind == VadEventKind.partialWindow) {
        final update = _agreement.updatePartial(
          utteranceIndex: event.utteranceIndex,
          hypothesis: result.text,
          isSpaceDelimited: langMeta.isSpaceDelimited,
        );
        _liveCommitted = update.committed;
        _livePartial = update.partial;
      } else {
        final finalized = _agreement.finalize(
          utteranceIndex: event.utteranceIndex,
          hypothesis: result.text,
        );
        _liveCommitted = '';
        _livePartial = '';
        if (finalized.isNotEmpty) {
          _segments.add(
            TranscriptSegment(
              id: _uuid.v4(),
              text: finalized,
              startMs: event.startMs,
              endMs: event.endMs,
              isFinal: true,
              language: result.detectedLanguage ?? langCode,
              latencyMs: result.latencyMs,
            ),
          );
        }
      }
      _statusError = null;
      notifyListeners();
      if (_settings.enableHyperIsland &&
          _phase == LiveRecordingPhase.listening) {
        unawaited(
          _hyperIsland.update(
            chipText: '● ${TranscriptFormatter.formatDuration(_elapsedMs)}',
            title: 'Ameano • Đang ghi âm',
            preview: _islandPreviewText(),
            force: true,
          ),
        );
      }
    } on EngineException catch (e) {
      _statusError = e.message;
      notifyListeners();
    } catch (e) {
      _statusError = 'Lỗi phiên âm: $e';
      notifyListeners();
    }
  }

  Future<TranscriptionEngine> _ensureActiveEngine() async {
    final existing = _activeEngine;
    if (existing != null && existing.type == _settings.engineType) {
      return existing;
    }
    await _disposeActiveEngine();

    final TranscriptionEngine next;
    switch (_settings.engineType) {
      case TranscriptionEngineType.onDevice:
        final paths = await modelDownloads.getReadyModelPaths(
          variant: _settings.onDeviceModelVariant,
        );
        if (paths == null) {
          throw EngineException(
            'Chưa tải đủ 5 tệp cho ${_settings.onDeviceModelVariant.displayName}. Hãy tải lại trong Cài đặt.',
          );
        }
        next = OnDeviceSherpaEngine(
          modelPaths: paths,
          numThreads: effectiveOnDeviceThreads,
          provider: _settings.onDeviceProvider,
          modelName: _settings.activeModelName,
        );
      case TranscriptionEngineType.cohereApi:
        next = CohereApiEngine(
          apiKey: _cohereApiKey,
          model: _settings.cohereModel,
        );
      case TranscriptionEngineType.selfHosted:
        next = OpenAiCompatibleEngine(
          baseUrl: _settings.selfHostedBaseUrl,
          apiKey: _selfHostedApiKey,
          model: _settings.selfHostedModel,
        );
    }

    _activeEngine = next;
    return next;
  }

  Future<void> _disposeActiveEngine() async {
    final existing = _activeEngine;
    _activeEngine = null;
    if (existing != null) {
      await existing.dispose();
    }
  }

  void _syncVadConfig() {
    _vad.updateConfig(
      baseThreshold: _settings.vadThreshold,
      endpointSilenceMs: _settings.endpointSilenceMs,
      hopIntervalMs: _settings.effectiveHopIntervalMs,
    );
  }

  Future<void> refreshHistory({String? query}) async {
    if (query != null) {
      _historyQuery = query;
    }
    _history = await _historyDb.listSessions(query: _historyQuery);
    notifyListeners();
  }

  Future<TranscriptSession?> loadSessionDetail(String id) {
    return _historyDb.getSessionWithSegments(id);
  }

  Future<void> renameSession(String id, String title) async {
    if (title.trim().isEmpty) return;
    await _historyDb.renameSession(id, title.trim());
    await refreshHistory();
  }

  Future<void> deleteSession(String id, {bool deleteAudioFile = true}) async {
    final existing = await _historyDb.getSessionWithSegments(id);
    await _historyDb.deleteSession(id);
    if (deleteAudioFile && existing?.audioPath != null) {
      try {
        final file = File(existing!.audioPath!);
        if (await file.exists()) {
          await file.delete();
        }
      } catch (_) {}
    }
    await refreshHistory();
  }

  Future<void> deleteAudioFile(String? path) async {
    if (path == null) return;
    try {
      final file = File(path);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }

  Future<void> restoreSession(TranscriptSession session) async {
    await _historyDb.upsertSession(session);
    await refreshHistory();
  }

  static String _joinNonEmpty(List<String> items) {
    return items.map((e) => e.trim()).where((e) => e.isNotEmpty).join(' ');
  }

  @override
  void dispose() {
    modelDownloads.removeListener(_onModelDownloadChanged);
    _elapsedTimer?.cancel();
    _audioSub?.cancel();
    unawaited(_wavWriter?.abort() ?? Future<void>.value());
    unawaited(_hyperIsland.stop());
    _recorder.dispose();
    unawaited(_disposeActiveEngine());
    unawaited(_historyDb.close());
    waveformLevels.dispose();
    elapsedMsNotifier.dispose();
    modelDownloads.dispose();
    super.dispose();
  }
}
