import 'package:intl/intl.dart';

import '../../models/app_models.dart';

/// Formats transcript sessions as plain text or SubRip (.srt) subtitles.
class TranscriptFormatter {
  TranscriptFormatter._();

  static String formatDuration(int milliseconds) {
    final totalSeconds = milliseconds ~/ 1000;
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final seconds = totalSeconds % 60;
    if (hours > 0) {
      return '${_two(hours)}:${_two(minutes)}:${_two(seconds)}';
    }
    return '${_two(minutes)}:${_two(seconds)}';
  }

  static String formatSrtTimestamp(int milliseconds) {
    final clamped = milliseconds < 0 ? 0 : milliseconds;
    final hours = clamped ~/ 3600000;
    final minutes = (clamped % 3600000) ~/ 60000;
    final seconds = (clamped % 60000) ~/ 1000;
    final ms = clamped % 1000;
    return '${_two(hours)}:${_two(minutes)}:${_two(seconds)},${_three(ms)}';
  }

  static String formatAsTxt(TranscriptSession session) {
    final buf = StringBuffer();
    final date = DateFormat('dd/MM/yyyy HH:mm').format(session.createdAt);
    buf.writeln(session.title);
    buf.writeln(
      'Thời gian: $date • Thời lượng: ${formatDuration(session.durationMs)} • Model: ${session.modelName} • Chế độ: ${session.transcriptMode.label}',
    );
    buf.writeln('---');
    if (session.segments.isNotEmpty) {
      for (final seg in session.segments) {
        buf.writeln('[${formatDuration(seg.startMs)}] ${seg.text}');
      }
    } else {
      buf.writeln(session.fullText);
    }
    return buf.toString().trim();
  }

  static String formatAsSrt(TranscriptSession session) {
    final buf = StringBuffer();
    if (session.segments.isEmpty) {
      if (session.fullText.trim().isEmpty) return '';
      buf.writeln('1');
      buf.writeln(
        '${formatSrtTimestamp(0)} --> ${formatSrtTimestamp(session.durationMs > 0 ? session.durationMs : 3000)}',
      );
      buf.writeln(session.fullText.trim());
      return buf.toString().trim();
    }

    for (var i = 0; i < session.segments.length; i++) {
      final seg = session.segments[i];
      final endMs = seg.endMs > seg.startMs ? seg.endMs : seg.startMs + 1000;
      buf.writeln('${i + 1}');
      buf.writeln(
        '${formatSrtTimestamp(seg.startMs)} --> ${formatSrtTimestamp(endMs)}',
      );
      buf.writeln(seg.text.trim());
      if (i < session.segments.length - 1) {
        buf.writeln();
      }
    }
    return buf.toString().trim();
  }

  static String _two(int n) => n.toString().padLeft(2, '0');
  static String _three(int n) => n.toString().padLeft(3, '0');
}
