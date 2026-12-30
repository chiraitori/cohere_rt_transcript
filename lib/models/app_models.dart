import 'package:material_ui/material_ui.dart';

/// Active inference backend for Cohere Transcribe 2.0 Nano.
enum TranscriptionEngineType {
  onDevice('on_device', 'On-device', 'Offline (sherpa-onnx)'),
  cohereApi('cohere_api', 'Cohere API', 'Cohere v2 Cloud'),
  selfHosted('self_hosted', 'Tự host', 'OpenAI-compatible');

  const TranscriptionEngineType(this.id, this.shortLabel, this.subtitle);

  final String id;
  final String shortLabel;
  final String subtitle;

  static TranscriptionEngineType fromId(String? id) {
    return TranscriptionEngineType.values.firstWhere(
      (e) => e.id == id,
      orElse: () => TranscriptionEngineType.onDevice,
    );
  }
}

/// Execution provider selection for on-device `sherpa_onnx` inference.
/// Prebuilt `sherpa_onnx_android_arm64-2.0.4` bundles Arm KleidiAI NEON
/// DotProd/I8MM kernels (`cpu`) and Android `nnapi` (no Hexagon QNN libs).
enum OnDeviceProvider {
  auto('auto', 'Tự động (khuyên dùng)', 'KleidiAI int4 + tối ưu nhân hiệu năng'),
  cpu('cpu', 'CPU (KleidiAI int4)', 'Ổn định nhất trên Qualcomm Snapdragon'),
  nnapi('nnapi', 'NNAPI (thử nghiệm)', 'Tự về CPU nếu driver không hỗ trợ');

  const OnDeviceProvider(this.id, this.label, this.description);

  final String id;
  final String label;
  final String description;

  static OnDeviceProvider fromId(String? id) {
    return OnDeviceProvider.values.firstWhere(
      (p) => p.id == id,
      orElse: () => OnDeviceProvider.auto,
    );
  }
}

/// Downloadable on-device `sherpa-onnx` model variants for Cohere Transcribe 2.0.
enum OnDeviceModelVariant {
  nanoInt4(
    'nano_int4',
    'Nano (458 MiB)',
    'Cohere Transcribe 2.0 Nano (int4)',
    'cohere-transcribe-2.0-nano (int4)',
    'Nhanh, nhẹ máy (~0.9 GB RAM) — hợp ghi âm liên tục',
  ),
  fullInt8(
    'full_int8',
    'Full 2B (2.0 GiB)',
    'Cohere Transcribe 2.0 Full (int8 · 2B)',
    'cohere-transcribe-2.0 (int8)',
    'Chính xác nhất, ít ảo giác tiếng ồn (~2.5 GB RAM) — hợp Snapdragon 8 Elite / RAM 12 GB+',
  );

  const OnDeviceModelVariant(
    this.id,
    this.chipLabel,
    this.displayName,
    this.modelName,
    this.description,
  );

  final String id;
  final String chipLabel;
  final String displayName;
  final String modelName;
  final String description;

  static OnDeviceModelVariant fromId(String? id) {
    return OnDeviceModelVariant.values.firstWhere(
      (v) => v.id == id,
      orElse: () => OnDeviceModelVariant.nanoInt4,
    );
  }
}

/// Output mode supported natively by Cohere Transcribe 2.0 & 2.0 Nano.
enum TranscriptMode {
  clean('clean', 'Clean', 'Lọc từ đệm (ừm, à, lặp từ)'),
  verbatim('verbatim', 'Verbatim', 'Giữ nguyên từng từ đã nói');

  const TranscriptMode(this.id, this.label, this.description);

  final String id;
  final String label;
  final String description;

  static TranscriptMode fromId(String? id) {
    return TranscriptMode.values.firstWhere(
      (e) => e.id == id,
      orElse: () => TranscriptMode.clean,
    );
  }
}

/// Language option from the 14 languages supported by Cohere Transcribe 2.0 Nano.
class SupportedLanguage {
  const SupportedLanguage(
    this.code,
    this.name,
    this.nativeName, {
    this.isSpaceDelimited = true,
  });

  final String code;
  final String name;
  final String nativeName;
  final bool isSpaceDelimited;

  static const auto = SupportedLanguage('auto', 'Tự động', 'Auto-detect');

  static const List<SupportedLanguage> all = [
    auto,
    SupportedLanguage('vi', 'Tiếng Việt', 'Vietnamese'),
    SupportedLanguage('en', 'Tiếng Anh', 'English'),
    SupportedLanguage('zh', 'Tiếng Trung', '中文', isSpaceDelimited: false),
    SupportedLanguage('ja', 'Tiếng Nhật', '日本語', isSpaceDelimited: false),
    SupportedLanguage('ko', 'Tiếng Hàn', '한국어'),
    SupportedLanguage('fr', 'Tiếng Pháp', 'Français'),
    SupportedLanguage('de', 'Tiếng Đức', 'Deutsch'),
    SupportedLanguage('es', 'Tiếng Tây Ban Nha', 'Español'),
    SupportedLanguage('it', 'Tiếng Ý', 'Italiano'),
    SupportedLanguage('pt', 'Tiếng Bồ Đào Nha', 'Português'),
    SupportedLanguage('nl', 'Tiếng Hà Lan', 'Nederlands'),
    SupportedLanguage('pl', 'Tiếng Ba Lan', 'Polski'),
    SupportedLanguage('el', 'Tiếng Hy Lạp', 'Ελληνικά'),
    SupportedLanguage('ar', 'Tiếng Ả Rập', 'العربية'),
  ];

  static List<SupportedLanguage> get explicitOnly =>
      all.where((l) => l.code != 'auto').toList(growable: false);

  static SupportedLanguage fromCode(String? code) {
    return all.firstWhere(
      (l) => l.code == code,
      orElse: () => all[1], // Vietnamese default
    );
  }
}

/// A single finalized or live segment inside a transcription session.
class TranscriptSegment {
  const TranscriptSegment({
    required this.id,
    required this.text,
    required this.startMs,
    required this.endMs,
    this.isFinal = true,
    this.language = 'vi',
    this.latencyMs,
  });

  final String id;
  final String text;
  final int startMs;
  final int endMs;
  final bool isFinal;
  final String language;
  final int? latencyMs;

  TranscriptSegment copyWith({
    String? id,
    String? text,
    int? startMs,
    int? endMs,
    bool? isFinal,
    String? language,
    int? latencyMs,
  }) {
    return TranscriptSegment(
      id: id ?? this.id,
      text: text ?? this.text,
      startMs: startMs ?? this.startMs,
      endMs: endMs ?? this.endMs,
      isFinal: isFinal ?? this.isFinal,
      language: language ?? this.language,
      latencyMs: latencyMs ?? this.latencyMs,
    );
  }

  Map<String, dynamic> toDbMap(String sessionId, int sortOrder) => {
        'id': id,
        'session_id': sessionId,
        'sort_order': sortOrder,
        'text': text,
        'start_ms': startMs,
        'end_ms': endMs,
        'language': language,
        'latency_ms': latencyMs,
      };

  factory TranscriptSegment.fromDbMap(Map<String, dynamic> map) {
    return TranscriptSegment(
      id: map['id'] as String,
      text: map['text'] as String,
      startMs: map['start_ms'] as int,
      endMs: map['end_ms'] as int,
      isFinal: true,
      language: map['language'] as String? ?? 'vi',
      latencyMs: map['latency_ms'] as int?,
    );
  }
}

/// A saved transcription session stored locally in SQLite.
class TranscriptSession {
  const TranscriptSession({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.durationMs,
    required this.engineType,
    required this.modelName,
    required this.language,
    required this.transcriptMode,
    required this.fullText,
    this.audioPath,
    this.segments = const [],
  });

  final String id;
  final String title;
  final DateTime createdAt;
  final int durationMs;
  final TranscriptionEngineType engineType;
  final String modelName;
  final String language;
  final TranscriptMode transcriptMode;
  final String fullText;
  final String? audioPath;
  final List<TranscriptSegment> segments;

  bool get hasAudio => audioPath != null && audioPath!.trim().isNotEmpty;

  int get wordCount {
    final trimmed = fullText.trim();
    if (trimmed.isEmpty) return 0;
    return trimmed.split(RegExp(r'\s+')).length;
  }

  TranscriptSession copyWith({
    String? title,
    String? fullText,
    String? audioPath,
    List<TranscriptSegment>? segments,
    int? durationMs,
  }) {
    return TranscriptSession(
      id: id,
      title: title ?? this.title,
      createdAt: createdAt,
      durationMs: durationMs ?? this.durationMs,
      engineType: engineType,
      modelName: modelName,
      language: language,
      transcriptMode: transcriptMode,
      fullText: fullText ?? this.fullText,
      audioPath: audioPath ?? this.audioPath,
      segments: segments ?? this.segments,
    );
  }

  Map<String, dynamic> toDbMap() => {
        'id': id,
        'title': title,
        'created_at': createdAt.millisecondsSinceEpoch,
        'duration_ms': durationMs,
        'engine_type': engineType.id,
        'model_name': modelName,
        'language': language,
        'transcript_mode': transcriptMode.id,
        'full_text': fullText,
        'audio_path': audioPath,
      };

  factory TranscriptSession.fromDbMap(
    Map<String, dynamic> map, {
    List<TranscriptSegment> segments = const [],
  }) {
    return TranscriptSession(
      id: map['id'] as String,
      title: map['title'] as String,
      createdAt: DateTime.fromMillisecondsSinceEpoch(map['created_at'] as int),
      durationMs: map['duration_ms'] as int,
      engineType: TranscriptionEngineType.fromId(map['engine_type'] as String?),
      modelName: map['model_name'] as String? ?? 'cohere-transcribe-2.0-nano',
      language: map['language'] as String? ?? 'vi',
      transcriptMode: TranscriptMode.fromId(map['transcript_mode'] as String?),
      fullText: map['full_text'] as String? ?? '',
      audioPath: map['audio_path'] as String?,
      segments: segments,
    );
  }
}

/// Non-secret user preferences persisted with SharedPreferences.
class AppSettings {
  const AppSettings({
    this.engineType = TranscriptionEngineType.onDevice,
    this.languageCode = 'vi',
    this.onDeviceFallbackLanguage = 'vi',
    this.transcriptMode = TranscriptMode.clean,
    this.cohereModel = 'cohere-transcribe-2.0-nano',
    this.selfHostedBaseUrl = '',
    this.selfHostedModel = 'cohere-transcribe-2.0-nano',
    this.numThreads = 4,
    this.autoTuneThreads = true,
    this.onDeviceProvider = OnDeviceProvider.auto,
    this.onDeviceModelVariant = OnDeviceModelVariant.nanoInt4,
    this.vadThreshold = 0.018,
    this.endpointSilenceMs = 750,
    this.hopIntervalMs = 1200,
    this.saveAudioRecording = true,
    this.enableHyperIsland = true,
    this.themeMode = ThemeMode.dark,
  });

  final TranscriptionEngineType engineType;
  final String languageCode;
  final String onDeviceFallbackLanguage;
  final TranscriptMode transcriptMode;
  final String cohereModel;
  final String selfHostedBaseUrl;
  final String selfHostedModel;
  final int numThreads;
  final bool autoTuneThreads;
  final OnDeviceProvider onDeviceProvider;
  final OnDeviceModelVariant onDeviceModelVariant;
  final double vadThreshold;
  final int endpointSilenceMs;
  final int hopIntervalMs;
  final bool saveAudioRecording;
  final bool enableHyperIsland;
  final ThemeMode themeMode;

  /// Effective language sent to the active engine.
  /// On-device sherpa-onnx export requires an explicit ISO-639-1 code.
  String get effectiveLanguageCode {
    if (engineType == TranscriptionEngineType.onDevice &&
        languageCode == 'auto') {
      return onDeviceFallbackLanguage;
    }
    return languageCode;
  }

  /// Conservative hop interval so Cohere free trial keys (20 RPM) aren't throttled.
  int get effectiveHopIntervalMs {
    if (engineType == TranscriptionEngineType.cohereApi) {
      return hopIntervalMs < 3200 ? 3200 : hopIntervalMs;
    }
    return hopIntervalMs;
  }

  String get activeModelName => switch (engineType) {
        TranscriptionEngineType.onDevice => onDeviceModelVariant.modelName,
        TranscriptionEngineType.cohereApi => cohereModel,
        TranscriptionEngineType.selfHosted =>
          selfHostedModel.trim().isEmpty
              ? 'cohere-transcribe-2.0-nano'
              : selfHostedModel.trim(),
      };

  AppSettings copyWith({
    TranscriptionEngineType? engineType,
    String? languageCode,
    String? onDeviceFallbackLanguage,
    TranscriptMode? transcriptMode,
    String? cohereModel,
    String? selfHostedBaseUrl,
    String? selfHostedModel,
    int? numThreads,
    bool? autoTuneThreads,
    OnDeviceProvider? onDeviceProvider,
    OnDeviceModelVariant? onDeviceModelVariant,
    double? vadThreshold,
    int? endpointSilenceMs,
    int? hopIntervalMs,
    bool? saveAudioRecording,
    bool? enableHyperIsland,
    ThemeMode? themeMode,
  }) {
    return AppSettings(
      engineType: engineType ?? this.engineType,
      languageCode: languageCode ?? this.languageCode,
      onDeviceFallbackLanguage:
          onDeviceFallbackLanguage ?? this.onDeviceFallbackLanguage,
      transcriptMode: transcriptMode ?? this.transcriptMode,
      cohereModel: cohereModel ?? this.cohereModel,
      selfHostedBaseUrl: selfHostedBaseUrl ?? this.selfHostedBaseUrl,
      selfHostedModel: selfHostedModel ?? this.selfHostedModel,
      numThreads: numThreads ?? this.numThreads,
      autoTuneThreads: autoTuneThreads ?? this.autoTuneThreads,
      onDeviceProvider: onDeviceProvider ?? this.onDeviceProvider,
      onDeviceModelVariant: onDeviceModelVariant ?? this.onDeviceModelVariant,
      vadThreshold: vadThreshold ?? this.vadThreshold,
      endpointSilenceMs: endpointSilenceMs ?? this.endpointSilenceMs,
      hopIntervalMs: hopIntervalMs ?? this.hopIntervalMs,
      saveAudioRecording: saveAudioRecording ?? this.saveAudioRecording,
      enableHyperIsland: enableHyperIsland ?? this.enableHyperIsland,
      themeMode: themeMode ?? this.themeMode,
    );
  }
}

/// Output of a single transcription request against an audio chunk.
class TranscriptionResult {
  const TranscriptionResult({
    required this.text,
    required this.latencyMs,
    required this.audioDurationMs,
    this.detectedLanguage,
  });

  final String text;
  final int latencyMs;
  final int audioDurationMs;
  final String? detectedLanguage;

  double get rtf =>
      audioDurationMs > 0 ? latencyMs / audioDurationMs : 0.0;
}
