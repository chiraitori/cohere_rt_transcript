import 'dart:math' as math;
import 'dart:typed_data';

/// Helpers for converting raw PCM16 streams to normalized float32 waveforms
/// and encoding standard 16 kHz mono WAV payloads for multipart API uploads.
class PcmUtils {
  PcmUtils._();

  static const int targetSampleRate = 16000;

  /// Converts little-endian signed 16-bit PCM bytes into normalized float32
  /// samples in `[-1.0, 1.0]`. Any odd trailing byte is ignored; use
  /// [PcmByteAccumulator] when consuming chunked streams.
  static Float32List pcm16BytesToFloat32(Uint8List bytes) {
    final sampleCount = bytes.length ~/ 2;
    if (sampleCount == 0) return Float32List(0);

    final out = Float32List(sampleCount);
    final bd = ByteData.sublistView(bytes, 0, sampleCount * 2);
    for (var i = 0; i < sampleCount; i++) {
      final s = bd.getInt16(i * 2, Endian.little);
      out[i] = s / 32768.0;
    }
    return out;
  }

  /// Root-mean-square energy of normalized PCM samples.
  static double computeRms(Float32List samples) {
    if (samples.isEmpty) return 0.0;
    double sumSq = 0.0;
    for (var i = 0; i < samples.length; i++) {
      final v = samples[i];
      sumSq += v * v;
    }
    return math.sqrt(sumSq / samples.length);
  }

  /// Encodes normalized float32 mono PCM into a standard 16-bit PCM RIFF/WAVE file.
  static Uint8List encodeWavPcm16(
    Float32List samples, {
    int sampleRate = targetSampleRate,
    int channels = 1,
  }) {
    final dataByteLength = samples.length * 2;
    final totalLength = 44 + dataByteLength;
    final buffer = ByteData(totalLength);

    void writeAscii(int offset, String value) {
      for (var i = 0; i < value.length; i++) {
        buffer.setUint8(offset + i, value.codeUnitAt(i));
      }
    }

    // RIFF header
    writeAscii(0, 'RIFF');
    buffer.setUint32(4, 36 + dataByteLength, Endian.little);
    writeAscii(8, 'WAVE');

    // fmt subchunk
    writeAscii(12, 'fmt ');
    buffer.setUint32(16, 16, Endian.little); // PCM subchunk size
    buffer.setUint16(20, 1, Endian.little); // AudioFormat = 1 (PCM)
    buffer.setUint16(22, channels, Endian.little);
    buffer.setUint32(24, sampleRate, Endian.little);
    final byteRate = sampleRate * channels * 2;
    buffer.setUint32(28, byteRate, Endian.little);
    buffer.setUint16(32, channels * 2, Endian.little); // block align
    buffer.setUint16(34, 16, Endian.little); // bits per sample

    // data subchunk
    writeAscii(36, 'data');
    buffer.setUint32(40, dataByteLength, Endian.little);

    var offset = 44;
    for (var i = 0; i < samples.length; i++) {
      final clamped = samples[i].clamp(-1.0, 1.0);
      final pcm16 = (clamped * 32767.0).round();
      buffer.setInt16(offset, pcm16, Endian.little);
      offset += 2;
    }

    return buffer.buffer.asUint8List();
  }
}

/// Safely accumulates byte chunks from a microphone stream so odd-sized chunks
/// never corrupt 16-bit sample alignment.
class PcmByteAccumulator {
  int? _carryByte;

  Float32List push(Uint8List chunk) {
    if (chunk.isEmpty) return Float32List(0);

    Uint8List aligned;
    if (_carryByte != null) {
      aligned = Uint8List(chunk.length + 1);
      aligned[0] = _carryByte!;
      aligned.setRange(1, aligned.length, chunk);
      _carryByte = null;
    } else {
      aligned = chunk;
    }

    if (aligned.length.isOdd) {
      _carryByte = aligned.last;
      aligned = Uint8List.sublistView(aligned, 0, aligned.length - 1);
    }

    return PcmUtils.pcm16BytesToFloat32(aligned);
  }

  void reset() {
    _carryByte = null;
  }
}
