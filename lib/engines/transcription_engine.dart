import 'dart:typed_data';

import '../models/app_models.dart';

/// User-facing error thrown by any [TranscriptionEngine].
class EngineException implements Exception {
  const EngineException(this.message, {this.isAuthError = false, this.isRateLimit = false});

  final String message;
  final bool isAuthError;
  final bool isRateLimit;

  @override
  String toString() => message;
}

/// Unified contract for on-device, Cohere Cloud v2, and self-hosted backends.
abstract class TranscriptionEngine {
  TranscriptionEngineType get type;
  String get modelName;

  /// Transcribes a mono 16 kHz normalized float32 PCM audio buffer.
  Future<TranscriptionResult> transcribe(
    Float32List pcm16k, {
    required String language,
    required TranscriptMode mode,
  });

  /// Releases any native resources or HTTP clients held by this engine.
  Future<void> dispose();
}
