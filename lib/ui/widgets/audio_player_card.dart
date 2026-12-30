import 'dart:async';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/export/transcript_formatter.dart';

/// Shared WAV playback card used both right after recording stops on
/// [LiveTranscriptScreen] and inside [SessionDetailScreen].
class AudioPlayerCard extends StatefulWidget {
  const AudioPlayerCard({
    super.key,
    required this.audioPath,
    required this.fallbackDurationMs,
    this.compact = false,
    this.label,
    this.onOpenDetail,
  });

  final String audioPath;
  final int fallbackDurationMs;
  final bool compact;
  final String? label;
  final VoidCallback? onOpenDetail;

  @override
  State<AudioPlayerCard> createState() => _AudioPlayerCardState();
}

class _AudioPlayerCardState extends State<AudioPlayerCard> {
  static const List<double> _speeds = [1.0, 1.25, 1.5, 2.0];
  static const int _wavHeaderBytes = 44;

  static final AudioContext _speechPlaybackContext = AudioContext(
    android: const AudioContextAndroid(
      isSpeakerphoneOn: false,
      audioMode: AndroidAudioMode.normal,
      stayAwake: false,
      contentType: AndroidContentType.speech,
      usageType: AndroidUsageType.media,
      audioFocus: AndroidAudioFocus.gainTransientMayDuck,
    ),
    iOS: AudioContextIOS(
      category: AVAudioSessionCategory.playback,
    ),
  );

  final AudioPlayer _player = AudioPlayer();
  StreamSubscription<PlayerState>? _stateSub;
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration>? _durSub;
  StreamSubscription<void>? _completeSub;

  bool _isPlaying = false;
  bool _isCompleted = false;
  bool _isPreparing = true;
  bool _sourceReady = false;
  String? _errorText;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  int _speedIndex = 0;

  @override
  void initState() {
    super.initState();
    _duration = Duration(milliseconds: widget.fallbackDurationMs);
    _stateSub = _player.onPlayerStateChanged.listen((state) {
      if (!mounted) return;
      setState(() {
        _isPlaying = state == PlayerState.playing;
        if (state == PlayerState.playing) {
          _isCompleted = false;
          _errorText = null;
        }
      });
    });
    _posSub = _player.onPositionChanged.listen((pos) {
      if (!mounted) return;
      setState(() => _position = pos);
    });
    _durSub = _player.onDurationChanged.listen((dur) {
      if (!mounted || dur.inMilliseconds <= 0) return;
      setState(() => _duration = dur);
    });
    _completeSub = _player.onPlayerComplete.listen((_) {
      if (!mounted) return;
      setState(() {
        _isPlaying = false;
        _isCompleted = true;
        _position = _duration;
      });
    });
    unawaited(_prepareSource(widget.audioPath));
  }

  @override
  void didUpdateWidget(covariant AudioPlayerCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.audioPath != widget.audioPath) {
      unawaited(_reloadNewSource(widget.audioPath));
    }
  }

  Future<void> _reloadNewSource(String path) async {
    try {
      await _player.stop();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _isPlaying = false;
      _isCompleted = false;
      _position = Duration.zero;
      _duration = Duration(milliseconds: widget.fallbackDurationMs);
      _errorText = null;
      _sourceReady = false;
      _isPreparing = true;
    });
    await _prepareSource(path);
  }

  Future<void> _prepareSource(String path) async {
    try {
      final file = File(path);
      final exists = await file.exists();
      if (!exists) {
        if (!mounted) return;
        setState(() {
          _isPreparing = false;
          _sourceReady = false;
          _errorText = 'Không tìm thấy tệp ghi âm .wav trên thiết bị.';
        });
        return;
      }
      final length = await file.length();
      if (length <= _wavHeaderBytes) {
        if (!mounted) return;
        setState(() {
          _isPreparing = false;
          _sourceReady = false;
          _errorText = 'Tệp ghi âm rỗng (chưa có dữ liệu âm thanh).';
        });
        return;
      }

      // MediaPlayer supports long WAV files and seeking cleanly on Android/iOS;
      // explicit speech/media context routes audio to loudspeaker after recording.
      await _player.setPlayerMode(PlayerMode.mediaPlayer);
      await _player.setReleaseMode(ReleaseMode.stop);
      await _player.setAudioContext(_speechPlaybackContext);
      await _player
          .setSource(DeviceFileSource(path))
          .timeout(const Duration(seconds: 6));
      await _player.setPlaybackRate(_speeds[_speedIndex]);

      final reportedDuration = await _player.getDuration();
      if (!mounted) return;
      setState(() {
        _isPreparing = false;
        _sourceReady = true;
        _errorText = null;
        if (reportedDuration != null && reportedDuration.inMilliseconds > 0) {
          _duration = reportedDuration;
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isPreparing = false;
        _sourceReady = false;
        _errorText = 'Không nạp được tệp âm thanh: $e';
      });
    }
  }

  @override
  void dispose() {
    unawaited(_stateSub?.cancel());
    unawaited(_posSub?.cancel());
    unawaited(_durSub?.cancel());
    unawaited(_completeSub?.cancel());
    unawaited(_player.dispose());
    super.dispose();
  }

  Future<void> _togglePlay() async {
    if (_isPreparing) return;
    if (!_sourceReady) {
      await _reloadNewSource(widget.audioPath);
      if (!_sourceReady) return;
    }

    try {
      if (_isPlaying) {
        await _player.pause();
        return;
      }
      final nearEnd = _isCompleted ||
          (_duration.inMilliseconds > 0 &&
              _position.inMilliseconds >= _duration.inMilliseconds - 150);
      if (nearEnd) {
        await _player.seek(Duration.zero);
        if (mounted) {
          setState(() {
            _position = Duration.zero;
            _isCompleted = false;
          });
        }
      }
      // Ensure playback routes through media loudspeaker right after recording.
      await _player.setAudioContext(_speechPlaybackContext);
      await _player.resume();
    } catch (_) {
      try {
        await _player.play(DeviceFileSource(widget.audioPath));
        await _player.setPlaybackRate(_speeds[_speedIndex]);
      } catch (e) {
        if (!mounted) return;
        setState(() => _errorText = 'Không phát được tệp âm thanh: $e');
      }
    }
  }

  Future<void> _cycleSpeed() async {
    final nextIdx = (_speedIndex + 1) % _speeds.length;
    setState(() => _speedIndex = nextIdx);
    try {
      await _player.setPlaybackRate(_speeds[nextIdx]);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final totalMs = _duration.inMilliseconds > 0 ? _duration.inMilliseconds : 1;
    final clampedPosMs = _position.inMilliseconds.clamp(0, totalMs);
    final speedLabel = _speeds[_speedIndex] == _speeds[_speedIndex].roundToDouble()
        ? '${_speeds[_speedIndex].round()}×'
        : '${_speeds[_speedIndex]}×';

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: widget.compact ? 12 : 14,
          vertical: widget.compact ? 8 : 12,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.label != null || widget.onOpenDetail != null) ...[
              Row(
                children: [
                  Icon(
                    Icons.graphic_eq_rounded,
                    size: 14,
                    color: scheme.primary,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      widget.label ?? 'Bản ghi âm vừa lưu (.wav)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: scheme.onSurface,
                          ),
                    ),
                  ),
                  TextButton(
                    onPressed: _cycleSpeed,
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      minimumSize: const Size(0, 26),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: Text(
                      speedLabel,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: scheme.primary,
                            fontWeight: FontWeight.w700,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                    ),
                  ),
                  if (widget.onOpenDetail != null)
                    TextButton.icon(
                      onPressed: widget.onOpenDetail,
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        minimumSize: const Size(0, 26),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      icon: const Icon(Icons.ios_share_rounded, size: 14),
                      label: const Text('Xuất'),
                    ),
                ],
              ),
              const SizedBox(height: 2),
            ],
            if (_errorText != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Icon(
                      Icons.error_outline_rounded,
                      size: 16,
                      color: scheme.error,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _errorText!,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: scheme.error,
                            ),
                      ),
                    ),
                    TextButton(
                      onPressed: () => _reloadNewSource(widget.audioPath),
                      child: const Text('Thử lại'),
                    ),
                  ],
                ),
              )
            else
              Row(
                children: [
                  FilledButton.tonal(
                    onPressed: _isPreparing ? null : _togglePlay,
                    style: FilledButton.styleFrom(
                      shape: const CircleBorder(),
                      minimumSize: Size(
                        widget.compact ? 40 : 44,
                        widget.compact ? 40 : 44,
                      ),
                      padding: EdgeInsets.zero,
                    ),
                    child: _isPreparing
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Icon(
                            _isPlaying
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            size: widget.compact ? 22 : 26,
                          ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SliderTheme(
                          data: SliderTheme.of(context).copyWith(
                            trackHeight: widget.compact ? 3 : 4,
                            thumbShape: RoundSliderThumbShape(
                              enabledThumbRadius: widget.compact ? 6 : 7,
                            ),
                            overlayShape: RoundSliderOverlayShape(
                              overlayRadius: widget.compact ? 12 : 16,
                            ),
                          ),
                          child: Slider(
                            value: clampedPosMs.toDouble(),
                            min: 0,
                            max: totalMs.toDouble(),
                            onChanged: _sourceReady
                                ? (v) async {
                                    final target =
                                        Duration(milliseconds: v.round());
                                    setState(() {
                                      _position = target;
                                      _isCompleted = false;
                                    });
                                    await _player.seek(target);
                                  }
                                : null,
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                TranscriptFormatter.formatDuration(
                                  clampedPosMs,
                                ),
                                style: Theme.of(context)
                                    .textTheme
                                    .bodySmall
                                    ?.copyWith(
                                      fontSize: 11,
                                      color: scheme.primary,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                              ),
                              if (widget.label == null &&
                                  widget.onOpenDetail == null)
                                GestureDetector(
                                  onTap: _cycleSpeed,
                                  child: Text(
                                    speedLabel,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall
                                        ?.copyWith(
                                          fontSize: 11,
                                          color: scheme.primary,
                                          fontWeight: FontWeight.w700,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                  ),
                                ),
                              Text(
                                TranscriptFormatter.formatDuration(totalMs),
                                style: Theme.of(context)
                                    .textTheme
                                    .bodySmall
                                    ?.copyWith(
                                      fontSize: 11,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
