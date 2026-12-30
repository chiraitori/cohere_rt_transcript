import 'dart:async';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/export/transcript_formatter.dart';
import '../../models/app_models.dart';
import '../../services/live_transcription_controller.dart';

/// Detail view for a saved transcription session with inline audio playback,
/// rename, copy, TXT/SRT/WAV export & share, and delete actions.
class SessionDetailScreen extends StatefulWidget {
  const SessionDetailScreen({
    super.key,
    required this.controller,
    required this.sessionId,
  });

  final AppController controller;
  final String sessionId;

  @override
  State<SessionDetailScreen> createState() => _SessionDetailScreenState();
}

class _SessionDetailScreenState extends State<SessionDetailScreen> {
  TranscriptSession? _session;
  bool _loading = true;
  bool _audioExists = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final loaded = await widget.controller.loadSessionDetail(widget.sessionId);
    var hasFile = false;
    if (loaded?.audioPath != null && loaded!.audioPath!.isNotEmpty) {
      hasFile = await File(loaded.audioPath!).exists();
    }
    if (!mounted) return;
    setState(() {
      _session = loaded;
      _audioExists = hasFile;
      _loading = false;
    });
  }

  Future<void> _rename() async {
    final session = _session;
    if (session == null) return;
    final textCtrl = TextEditingController(text: session.title);

    final newTitle = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Đổi tên bản ghi'),
        content: TextField(
          controller: textCtrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Nhập tiêu đề mới'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(textCtrl.text.trim()),
            child: const Text('Lưu'),
          ),
        ],
      ),
    );
    textCtrl.dispose();

    if (newTitle != null && newTitle.isNotEmpty) {
      await widget.controller.renameSession(session.id, newTitle);
      await _load();
    }
  }

  Future<void> _exportAndShare({required bool asSrt}) async {
    final session = _session;
    if (session == null) return;
    try {
      final content = asSrt
          ? TranscriptFormatter.formatAsSrt(session)
          : TranscriptFormatter.formatAsTxt(session);
      final ext = asSrt ? 'srt' : 'txt';
      final tempDir = await getTemporaryDirectory();
      final safeId = session.id.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '');
      final file = File(p.join(tempDir.path, 'ameano_$safeId.$ext'));
      await file.writeAsString(content);

      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path)],
          subject: session.title,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Không thể chia sẻ tệp: $e')),
      );
    }
  }

  Future<void> _shareAudioWav() async {
    final session = _session;
    if (session == null || session.audioPath == null) return;
    try {
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(session.audioPath!)],
          subject: '${session.title}.wav',
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Không thể chia sẻ tệp ghi âm: $e')),
      );
    }
  }

  void _showShareSheet() {
    final scheme = Theme.of(context).colorScheme;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: scheme.surface,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.description_outlined),
                title: const Text('Xuất tệp văn bản (.txt)'),
                subtitle: const Text('Kèm tiêu đề, thời gian và thông tin model'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _exportAndShare(asSrt: false);
                },
              ),
              ListTile(
                leading: const Icon(Icons.subtitles_outlined),
                title: const Text('Xuất phụ đề (.srt)'),
                subtitle: const Text('Định dạng mốc thời gian cho video/podcast'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _exportAndShare(asSrt: true);
                },
              ),
              if (_audioExists)
                ListTile(
                  leading: const Icon(Icons.audio_file_outlined),
                  title: const Text('Xuất tệp ghi âm (.wav)'),
                  subtitle: const Text('Âm thanh gốc 16 kHz mono PCM16'),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    _shareAudioWav();
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _confirmDelete() async {
    final session = _session;
    if (session == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Xóa bản ghi?'),
        content: Text(
          _audioExists
              ? 'Xóa "${session.title}" cùng tệp âm thanh .wav liên kết?'
              : 'Bạn có chắc muốn xóa "${session.title}" không?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Colors.white,
            ),
            child: const Text('Xóa'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await widget.controller.deleteSession(session.id, deleteAudioFile: true);
      if (mounted) Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final session = _session;

    return Scaffold(
      appBar: AppBar(
        title: Text(session?.title ?? 'Chi tiết'),
        actions: [
          IconButton(
            tooltip: 'Đổi tên',
            onPressed: session == null ? null : _rename,
            icon: const Icon(Icons.edit_outlined),
          ),
          IconButton(
            tooltip: 'Sao chép tất cả',
            onPressed: session == null || session.fullText.trim().isEmpty
                ? null
                : () {
                    Clipboard.setData(ClipboardData(text: session.fullText));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Đã sao chép toàn bộ nội dung.'),
                      ),
                    );
                  },
            icon: const Icon(Icons.copy_rounded),
          ),
          IconButton(
            tooltip: 'Xuất TXT / SRT / WAV',
            onPressed: session == null ? null : _showShareSheet,
            icon: const Icon(Icons.ios_share_rounded),
          ),
          IconButton(
            tooltip: 'Xóa',
            onPressed: session == null ? null : _confirmDelete,
            icon: Icon(Icons.delete_outline_rounded, color: scheme.error),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : session == null
              ? const Center(child: Text('Không tìm thấy bản ghi này.'))
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                  children: [
                    if (_audioExists && session.audioPath != null) ...[
                      _AudioPlayerCard(
                        audioPath: session.audioPath!,
                        fallbackDurationMs: session.durationMs,
                      ),
                      const SizedBox(height: 14),
                    ],
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Wrap(
                          spacing: 12,
                          runSpacing: 8,
                          children: [
                            _MetaItem(
                              label: 'Ngày tạo',
                              value: DateFormat('dd/MM/yyyy HH:mm')
                                  .format(session.createdAt),
                            ),
                            _MetaItem(
                              label: 'Thời lượng',
                              value: TranscriptFormatter.formatDuration(
                                session.durationMs,
                              ),
                            ),
                            _MetaItem(
                              label: 'Số từ',
                              value: '${session.wordCount}',
                            ),
                            _MetaItem(
                              label: 'Engine',
                              value: session.engineType.shortLabel,
                            ),
                            _MetaItem(
                              label: 'Ngôn ngữ',
                              value: SupportedLanguage.fromCode(
                                session.language,
                              ).name,
                            ),
                            _MetaItem(
                              label: 'Chế độ',
                              value: session.transcriptMode.label,
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),
                    if (session.segments.isNotEmpty)
                      for (final seg in session.segments)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 14),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                margin: const EdgeInsets.only(top: 4),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: scheme.surfaceContainerHighest,
                                  borderRadius: BorderRadius.circular(7),
                                ),
                                child: Text(
                                  TranscriptFormatter.formatDuration(
                                    seg.startMs,
                                  ),
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodySmall
                                      ?.copyWith(
                                        fontSize: 11.5,
                                        color: scheme.primary,
                                        fontWeight: FontWeight.w600,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: SelectableText(
                                  seg.text,
                                  style: Theme.of(context).textTheme.bodyLarge,
                                ),
                              ),
                            ],
                          ),
                        )
                    else if (session.fullText.trim().isNotEmpty)
                      SelectableText(
                        session.fullText,
                        style: Theme.of(context).textTheme.bodyLarge,
                      )
                    else
                      Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 24),
                          child: Text(
                            'Bản ghi này chỉ có tệp âm thanh (không có văn bản được nhận diện).',
                            style: Theme.of(context).textTheme.bodySmall,
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
                  ],
                ),
    );
  }
}

class _AudioPlayerCard extends StatefulWidget {
  const _AudioPlayerCard({
    required this.audioPath,
    required this.fallbackDurationMs,
  });

  final String audioPath;
  final int fallbackDurationMs;

  @override
  State<_AudioPlayerCard> createState() => _AudioPlayerCardState();
}

class _AudioPlayerCardState extends State<_AudioPlayerCard> {
  final AudioPlayer _player = AudioPlayer();
  StreamSubscription<PlayerState>? _stateSub;
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration>? _durSub;

  bool _isPlaying = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;

  @override
  void initState() {
    super.initState();
    _duration = Duration(milliseconds: widget.fallbackDurationMs);
    _stateSub = _player.onPlayerStateChanged.listen((state) {
      if (!mounted) return;
      setState(() => _isPlaying = state == PlayerState.playing);
    });
    _posSub = _player.onPositionChanged.listen((pos) {
      if (!mounted) return;
      setState(() => _position = pos);
    });
    _durSub = _player.onDurationChanged.listen((dur) {
      if (!mounted || dur.inMilliseconds <= 0) return;
      setState(() => _duration = dur);
    });
    unawaited(_player.setSource(DeviceFileSource(widget.audioPath)));
  }

  @override
  void dispose() {
    unawaited(_stateSub?.cancel());
    unawaited(_posSub?.cancel());
    unawaited(_durSub?.cancel());
    unawaited(_player.dispose());
    super.dispose();
  }

  Future<void> _togglePlay() async {
    try {
      if (_isPlaying) {
        await _player.pause();
      } else {
        if (_duration.inMilliseconds > 0 &&
            _position.inMilliseconds >= _duration.inMilliseconds - 150) {
          await _player.seek(Duration.zero);
        }
        await _player.play(DeviceFileSource(widget.audioPath));
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Không phát được tệp âm thanh: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final totalMs = _duration.inMilliseconds > 0 ? _duration.inMilliseconds : 1;
    final clampedPosMs = _position.inMilliseconds.clamp(0, totalMs);

    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            FilledButton.tonal(
              onPressed: _togglePlay,
              style: FilledButton.styleFrom(
                shape: const CircleBorder(),
                minimumSize: const Size(44, 44),
                padding: EdgeInsets.zero,
              ),
              child: Icon(
                _isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                size: 26,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Slider(
                    value: clampedPosMs.toDouble(),
                    min: 0,
                    max: totalMs.toDouble(),
                    onChanged: (v) async {
                      await _player.seek(Duration(milliseconds: v.round()));
                    },
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          TranscriptFormatter.formatDuration(clampedPosMs),
                          style:
                              Theme.of(context).textTheme.bodySmall?.copyWith(
                                    color: scheme.primary,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                        ),
                        Text(
                          TranscriptFormatter.formatDuration(totalMs),
                          style:
                              Theme.of(context).textTheme.bodySmall?.copyWith(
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
      ),
    );
  }
}

class _MetaItem extends StatelessWidget {
  const _MetaItem({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 11),
        ),
        Text(
          value,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
                fontSize: 13,
              ),
        ),
      ],
    );
  }
}
