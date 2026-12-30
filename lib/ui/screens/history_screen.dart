import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../../core/export/transcript_formatter.dart';
import '../../models/app_models.dart';
import '../../services/live_transcription_controller.dart';
import 'session_detail_screen.dart';

/// Displays locally saved transcription sessions with live SQLite search and
/// swipe-to-delete with Undo.
class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  final TextEditingController _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _handleDelete(TranscriptSession session) async {
    final full = await widget.controller.loadSessionDetail(session.id) ?? session;
    await widget.controller.deleteSession(session.id, deleteAudioFile: false);
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final controller = messenger.showSnackBar(
      SnackBar(
        content: Text('Đã xóa "${session.title}".'),
        action: SnackBarAction(
          label: 'Hoàn tác',
          onPressed: () => widget.controller.restoreSession(full),
        ),
      ),
    );
    final reason = await controller.closed;
    if (reason != SnackBarClosedReason.action) {
      await widget.controller.deleteAudioFile(full.audioPath);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.controller;
    final scheme = Theme.of(context).colorScheme;

    return ListenableBuilder(
      listenable: ctrl,
      builder: (context, _) {
        final items = ctrl.history;
        return Scaffold(
          appBar: AppBar(
            titleSpacing: 20,
            title: const Text('Lịch sử'),
            actions: [
              if (items.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(right: 16),
                  child: Center(
                    child: Text(
                      '${items.length} bản ghi',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ),
            ],
          ),
          body: SafeArea(
            top: false,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: TextField(
                    controller: _searchCtrl,
                    onChanged: (q) => ctrl.refreshHistory(query: q),
                    decoration: InputDecoration(
                      hintText: 'Tìm kiếm theo tiêu đề hoặc nội dung…',
                      prefixIcon: const Icon(Icons.search_rounded, size: 20),
                      suffixIcon: _searchCtrl.text.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.close_rounded, size: 18),
                              onPressed: () {
                                _searchCtrl.clear();
                                ctrl.refreshHistory(query: '');
                              },
                            )
                          : null,
                    ),
                  ),
                ),
                Expanded(
                  child: items.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 36),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.history_toggle_off_rounded,
                                  size: 48,
                                  color:
                                      scheme.onSurface.withValues(alpha: 0.28),
                                ),
                                const SizedBox(height: 14),
                                Text(
                                  _searchCtrl.text.trim().isNotEmpty
                                      ? 'Không tìm thấy bản ghi phù hợp'
                                      : 'Chưa có phiên ghi âm nào',
                                  textAlign: TextAlign.center,
                                  style:
                                      Theme.of(context).textTheme.titleMedium,
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  _searchCtrl.text.trim().isNotEmpty
                                      ? 'Thử từ khóa khác hoặc xóa bộ lọc tìm kiếm.'
                                      : 'Mỗi phiên ghi âm sau khi dừng sẽ tự động lưu tại đây.',
                                  textAlign: TextAlign.center,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ],
                            ),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(16, 2, 16, 20),
                          itemCount: items.length,
                          separatorBuilder: (_, _) =>
                              const SizedBox(height: 10),
                          itemBuilder: (context, idx) {
                            final session = items[idx];
                            return Dismissible(
                              key: ValueKey(session.id),
                              direction: DismissDirection.endToStart,
                              background: Container(
                                alignment: Alignment.centerRight,
                                padding: const EdgeInsets.only(right: 20),
                                decoration: BoxDecoration(
                                  color: scheme.error.withValues(alpha: 0.18),
                                  borderRadius: BorderRadius.circular(18),
                                ),
                                child: Icon(
                                  Icons.delete_outline_rounded,
                                  color: scheme.error,
                                ),
                              ),
                              onDismissed: (_) => _handleDelete(session),
                              child: _SessionCard(
                                session: session,
                                onTap: () async {
                                  await Navigator.of(context).push(
                                    MaterialPageRoute<void>(
                                      builder: (_) => SessionDetailScreen(
                                        controller: ctrl,
                                        sessionId: session.id,
                                      ),
                                    ),
                                  );
                                },
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _SessionCard extends StatelessWidget {
  const _SessionCard({required this.session, required this.onTap});

  final TranscriptSession session;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dateText = DateFormat('dd/MM/yyyy · HH:mm').format(session.createdAt);

    return Card(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      session.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontSize: 15.5,
                          ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    TranscriptFormatter.formatDuration(session.durationMs),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.primary,
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                session.fullText.replaceAll('\n', ' '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      fontSize: 13.5,
                      color: scheme.onSurface.withValues(alpha: 0.72),
                    ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _MiniTag(text: session.engineType.shortLabel),
                  _MiniTag(text: session.language.toUpperCase()),
                  _MiniTag(text: session.transcriptMode.label),
                  if (session.hasAudio) const _MiniTag(text: 'WAV'),
                  Text(
                    '$dateText · ${session.wordCount} từ',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          fontSize: 11.5,
                        ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniTag extends StatelessWidget {
  const _MiniTag({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: scheme.primary,
        ),
      ),
    );
  }
}
