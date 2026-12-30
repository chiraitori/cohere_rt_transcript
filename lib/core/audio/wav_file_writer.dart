import 'dart:io';
import 'dart:typed_data';

import 'pcm_utils.dart';

/// Streams raw little-endian PCM16 mono bytes directly to disk as a valid
/// RIFF/WAVE file, avoiding large in-memory buffers on long recordings.
class WavFileWriter {
  WavFileWriter._({
    required this.file,
    required this._raf,
    required this.sampleRate,
    required this.channels,
  });

  static const int _headerSize = 44;

  final File file;
  final RandomAccessFile _raf;
  final int sampleRate;
  final int channels;

  int _dataBytesWritten = 0;
  int? _carryByte;
  bool _closed = false;

  int get dataBytesWritten => _dataBytesWritten;
  bool get isClosed => _closed;

  static Future<WavFileWriter> open(
    String path, {
    int sampleRate = PcmUtils.targetSampleRate,
    int channels = 1,
  }) async {
    final file = File(path);
    await file.parent.create(recursive: true);
    final raf = await file.open(mode: FileMode.write);
    final writer = WavFileWriter._(
      file: file,
      raf: raf,
      sampleRate: sampleRate,
      channels: channels,
    );
    await raf.writeFrom(_buildHeader(0, sampleRate, channels));
    return writer;
  }

  /// Appends raw PCM16 byte chunks safely while keeping 2-byte alignment.
  Future<void> appendPcm16(Uint8List chunk) async {
    if (_closed || chunk.isEmpty) return;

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

    if (aligned.isEmpty) return;
    await _raf.writeFrom(aligned);
    _dataBytesWritten += aligned.length;
  }

  /// Finalizes the RIFF/WAVE header with exact byte lengths and closes the file.
  Future<String?> close() async {
    if (_closed) {
      return _dataBytesWritten > 0 ? file.path : null;
    }
    _closed = true;
    _carryByte = null;
    try {
      await _raf.setPosition(0);
      await _raf.writeFrom(
        _buildHeader(_dataBytesWritten, sampleRate, channels),
      );
      await _raf.flush();
    } finally {
      await _raf.close();
    }

    if (_dataBytesWritten == 0) {
      try {
        if (await file.exists()) {
          await file.delete();
        }
      } catch (_) {}
      return null;
    }
    return file.path;
  }

  Future<void> abort() async {
    if (_closed) return;
    _closed = true;
    _carryByte = null;
    try {
      await _raf.close();
    } catch (_) {}
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }

  static Uint8List _buildHeader(
    int dataByteLength,
    int sampleRate,
    int channels,
  ) {
    final bd = ByteData(_headerSize);
    void writeAscii(int offset, String value) {
      for (var i = 0; i < value.length; i++) {
        bd.setUint8(offset + i, value.codeUnitAt(i));
      }
    }

    writeAscii(0, 'RIFF');
    bd.setUint32(4, 36 + dataByteLength, Endian.little);
    writeAscii(8, 'WAVE');

    writeAscii(12, 'fmt ');
    bd.setUint32(16, 16, Endian.little);
    bd.setUint16(20, 1, Endian.little); // PCM
    bd.setUint16(22, channels, Endian.little);
    bd.setUint32(24, sampleRate, Endian.little);
    bd.setUint32(28, sampleRate * channels * 2, Endian.little);
    bd.setUint16(32, channels * 2, Endian.little);
    bd.setUint16(34, 16, Endian.little);

    writeAscii(36, 'data');
    bd.setUint32(40, dataByteLength, Endian.little);
    return bd.buffer.asUint8List();
  }
}
