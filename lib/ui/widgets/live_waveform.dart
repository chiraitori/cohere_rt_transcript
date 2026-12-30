import 'package:material_ui/material_ui.dart';

/// Lightweight 36-bar real-time audio amplitude visualizer driven by a
/// [ValueNotifier] so waveform animation never triggers transcript rebuilds.
class LiveWaveform extends StatelessWidget {
  const LiveWaveform({
    super.key,
    required this.levelsListenable,
    required this.isRecording,
    required this.isSpeaking,
    this.height = 44,
  });

  final ValueNotifier<List<double>> levelsListenable;
  final bool isRecording;
  final bool isSpeaking;
  final double height;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final activeColor = isSpeaking ? scheme.primary : scheme.secondary;
    final idleColor = scheme.onSurface.withValues(alpha: 0.16);

    return SizedBox(
      height: height,
      width: double.infinity,
      child: ValueListenableBuilder<List<double>>(
        valueListenable: levelsListenable,
        builder: (context, levels, _) {
          return CustomPaint(
            painter: _WaveformPainter(
              levels: levels,
              activeColor: activeColor,
              idleColor: idleColor,
              isRecording: isRecording,
            ),
          );
        },
      ),
    );
  }
}

class _WaveformPainter extends CustomPainter {
  _WaveformPainter({
    required this.levels,
    required this.activeColor,
    required this.idleColor,
    required this.isRecording,
  });

  final List<double> levels;
  final Color activeColor;
  final Color idleColor;
  final bool isRecording;

  @override
  void paint(Canvas canvas, Size size) {
    if (levels.isEmpty) return;

    final barCount = levels.length;
    const gap = 3.0;
    final totalGap = gap * (barCount - 1);
    final barWidth = ((size.width - totalGap) / barCount).clamp(2.0, 6.0);
    final actualTotalWidth = barCount * barWidth + totalGap;
    final startX = (size.width - actualTotalWidth) / 2;
    final midY = size.height / 2;

    final paint = Paint()..style = PaintingStyle.fill;

    for (var i = 0; i < barCount; i++) {
      final level = isRecording ? levels[i].clamp(0.08, 1.0) : 0.08;
      final barHeight = (level * size.height).clamp(4.0, size.height);
      final x = startX + i * (barWidth + gap);
      final rect = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(x + barWidth / 2, midY),
          width: barWidth,
          height: barHeight,
        ),
        Radius.circular(barWidth / 2),
      );

      final fade = 0.35 + (i / (barCount - 1)) * 0.65;
      paint.color = isRecording
          ? activeColor.withValues(alpha: fade * (0.45 + level * 0.55))
          : idleColor;
      canvas.drawRRect(rect, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _WaveformPainter oldDelegate) {
    return oldDelegate.levels != levels ||
        oldDelegate.isRecording != isRecording ||
        oldDelegate.activeColor != activeColor ||
        oldDelegate.idleColor != idleColor;
  }
}
