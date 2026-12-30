import 'dart:math' as math;
import 'dart:typed_data';

import 'pcm_utils.dart';

enum VadEventKind { partialWindow, finalUtterance }

/// A speech window emitted by [VadSegmenter] for decoding.
class VadSpeechEvent {
  const VadSpeechEvent({
    required this.kind,
    required this.samples,
    required this.startMs,
    required this.endMs,
    required this.utteranceIndex,
  });

  final VadEventKind kind;
  final Float32List samples;
  final int startMs;
  final int endMs;
  final int utteranceIndex;

  int get durationMs => math.max(0, endMs - startMs);
}

/// Adaptive energy-based Voice Activity Detector + sliding-window emitter.
///
/// Designed for non-streaming encoder-decoder ASR models like
/// `cohere-transcribe-2.0-nano` (max ~35 s per decode pass):
/// - Keeps a short pre-roll ring buffer so initial consonants aren't clipped.
/// - Tracks an adaptive noise floor during quiet frames.
/// - Emits periodic [VadEventKind.partialWindow] snapshots during active speech.
/// - Emits [VadEventKind.finalUtterance] on endpoint silence or when reaching
///   [maxWindowMs] (default 24 s, safely below the 35 s model ceiling).
class VadSegmenter {
  VadSegmenter({
    this.sampleRate = PcmUtils.targetSampleRate,
    this.baseThreshold = 0.018,
    this.endpointSilenceMs = 750,
    this.hopIntervalMs = 1200,
    this.preRollMs = 300,
    this.minSpeechMs = 260,
    this.minPartialMs = 700,
    this.maxWindowMs = 24000,
    this.onsetSpeechMs = 60,
  })  : _frameSize = (sampleRate * 30) ~/ 1000,
        _preRollMaxSamples = (sampleRate * preRollMs) ~/ 1000;

  final int sampleRate;
  double baseThreshold;
  int endpointSilenceMs;
  int hopIntervalMs;
  final int preRollMs;
  final int minSpeechMs;
  final int minPartialMs;
  final int maxWindowMs;
  final int onsetSpeechMs;

  final int _frameSize;
  final int _preRollMaxSamples;

  final List<double> _pendingFrame = [];
  final List<double> _preRoll = [];
  final List<double> _activeBuffer = [];

  bool _inSpeech = false;
  int _utteranceIndex = 0;
  int _totalSamplesSeen = 0;
  int _utteranceStartSample = 0;
  int _consecutiveSpeechSamples = 0;
  int _trailingSilenceSamples = 0;
  int _speechSamplesInUtterance = 0;
  int _samplesSinceLastPartial = 0;
  double _noiseFloor = 0.005;

  bool get isSpeaking => _inSpeech;
  double get noiseFloor => _noiseFloor;
  double get effectiveThreshold => math.max(baseThreshold, _noiseFloor * 2.8);

  void updateConfig({
    double? baseThreshold,
    int? endpointSilenceMs,
    int? hopIntervalMs,
  }) {
    if (baseThreshold != null) this.baseThreshold = baseThreshold;
    if (endpointSilenceMs != null) this.endpointSilenceMs = endpointSilenceMs;
    if (hopIntervalMs != null) this.hopIntervalMs = hopIntervalMs;
  }

  /// Feeds normalized float32 mono PCM and returns zero or more speech events.
  List<VadSpeechEvent> push(Float32List samples) {
    if (samples.isEmpty) return const [];
    final events = <VadSpeechEvent>[];

    for (var i = 0; i < samples.length; i++) {
      _pendingFrame.add(samples[i]);
      if (_pendingFrame.length >= _frameSize) {
        final frame = Float32List.fromList(_pendingFrame);
        _pendingFrame.clear();
        _processFrame(frame, events);
      }
    }
    return events;
  }

  /// Flushes any in-progress utterance (e.g., when user taps Stop).
  VadSpeechEvent? flush() {
    if (_pendingFrame.isNotEmpty) {
      final tail = Float32List.fromList(_pendingFrame);
      _pendingFrame.clear();
      if (_inSpeech) {
        _activeBuffer.addAll(tail);
        _totalSamplesSeen += tail.length;
      }
    }

    if (!_inSpeech) {
      _resetUtteranceState();
      return null;
    }

    final minSamples = (sampleRate * minSpeechMs) ~/ 1000;
    if (_speechSamplesInUtterance < minSamples && _activeBuffer.length < minSamples) {
      _resetUtteranceState();
      return null;
    }

    final event = _buildEvent(VadEventKind.finalUtterance);
    _utteranceIndex++;
    _resetUtteranceState();
    return event;
  }

  void reset() {
    _pendingFrame.clear();
    _preRoll.clear();
    _totalSamplesSeen = 0;
    _utteranceIndex = 0;
    _noiseFloor = 0.005;
    _resetUtteranceState();
  }

  void _processFrame(Float32List frame, List<VadSpeechEvent> events) {
    final rms = PcmUtils.computeRms(frame);
    final isVoiceFrame = rms >= effectiveThreshold;

    _totalSamplesSeen += frame.length;

    if (!_inSpeech) {
      // Gently track background noise while idle.
      if (!isVoiceFrame) {
        _noiseFloor = (_noiseFloor * 0.96) + (rms * 0.04);
      }

      _preRoll.addAll(frame);
      if (_preRoll.length > _preRollMaxSamples) {
        _preRoll.removeRange(0, _preRoll.length - _preRollMaxSamples);
      }

      if (isVoiceFrame) {
        _consecutiveSpeechSamples += frame.length;
        final onsetSamples = (sampleRate * onsetSpeechMs) ~/ 1000;
        if (_consecutiveSpeechSamples >= onsetSamples) {
          _inSpeech = true;
          _activeBuffer
            ..clear()
            ..addAll(_preRoll);
          _utteranceStartSample =
              math.max(0, _totalSamplesSeen - _activeBuffer.length);
          _speechSamplesInUtterance = _consecutiveSpeechSamples;
          _trailingSilenceSamples = 0;
          _samplesSinceLastPartial = _activeBuffer.length;
          _preRoll.clear();
        }
      } else {
        _consecutiveSpeechSamples = 0;
      }
      return;
    }

    // Active speech state.
    _activeBuffer.addAll(frame);
    _samplesSinceLastPartial += frame.length;

    if (isVoiceFrame) {
      _speechSamplesInUtterance += frame.length;
      _trailingSilenceSamples = 0;
    } else {
      _trailingSilenceSamples += frame.length;
    }

    final activeDurationMs = (_activeBuffer.length * 1000) ~/ sampleRate;
    final silenceMs = (_trailingSilenceSamples * 1000) ~/ sampleRate;
    final sincePartialMs = (_samplesSinceLastPartial * 1000) ~/ sampleRate;

    // Force-finalize near the model window ceiling.
    if (activeDurationMs >= maxWindowMs) {
      events.add(_buildEvent(VadEventKind.finalUtterance));
      _utteranceIndex++;
      _resetUtteranceState();
      return;
    }

    // Endpoint reached after sufficient trailing silence.
    if (silenceMs >= endpointSilenceMs) {
      final minSamples = (sampleRate * minSpeechMs) ~/ 1000;
      if (_speechSamplesInUtterance >= minSamples) {
        events.add(_buildEvent(VadEventKind.finalUtterance));
        _utteranceIndex++;
      }
      _resetUtteranceState();
      return;
    }

    // Emit intermediate partial window on hop schedule while speaking.
    if (hopIntervalMs > 0 &&
        activeDurationMs >= minPartialMs &&
        sincePartialMs >= hopIntervalMs &&
        _trailingSilenceSamples < (sampleRate * endpointSilenceMs) ~/ 1000) {
      events.add(_buildEvent(VadEventKind.partialWindow));
      _samplesSinceLastPartial = 0;
    }
  }

  VadSpeechEvent _buildEvent(VadEventKind kind) {
    final startMs = (_utteranceStartSample * 1000) ~/ sampleRate;
    final endMs =
        ((_utteranceStartSample + _activeBuffer.length) * 1000) ~/ sampleRate;
    return VadSpeechEvent(
      kind: kind,
      samples: Float32List.fromList(_activeBuffer),
      startMs: startMs,
      endMs: endMs,
      utteranceIndex: _utteranceIndex,
    );
  }

  void _resetUtteranceState() {
    _inSpeech = false;
    _activeBuffer.clear();
    _consecutiveSpeechSamples = 0;
    _trailingSilenceSamples = 0;
    _speechSamplesInUtterance = 0;
    _samplesSinceLastPartial = 0;
  }
}
