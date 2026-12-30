import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/export/transcript_formatter.dart';
import '../../models/app_models.dart';
import '../../services/live_transcription_controller.dart';
import '../../services/model_download_service.dart';
import '../theme/app_theme.dart';
import '../widgets/audio_player_card.dart';
import '../widgets/live_waveform.dart';
import 'session_detail_screen.dart';

/// Primary real-time transcription screen with live waveform, LocalAgreement-2
/// streaming text, engine switcher, and tactile record/stop dock.
class LiveTranscriptScreen extends StatefulWidget {
  const LiveTranscriptScreen({
    super.key,
    required this.controller,
    required this.onOpenSettings,
  });

  final AppController controller;
  final VoidCallback onOpenSettings;

  @override
  State<LiveTranscriptScreen> createState() => _LiveTranscriptScreenState();
}

class _LiveTranscriptScreenState extends State<LiveTranscriptScreen>
    with SingleTickerProviderStateMixin {
  final ScrollController _scrollController = ScrollController();
  late final AnimationController _pulseController;
  bool _autoScroll = true;
  bool _userDragging = false;
  String _lastContentSignature = '';

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _pulseController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    final distanceFromBottom = pos.maxScrollExtent - pos.pixels;
    if (!_userDragging && distanceFromBottom < 36 && !_autoScroll) {
      setState(() => _autoScroll = true);
    }
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    if (notification is ScrollStartNotification &&
        notification.dragDetails != null) {
      _userDragging = true;
    } else if (notification is UserScrollNotification) {
      // ScrollDirection.forward means user is scrolling back toward earlier text.
      if (notification.direction == ScrollDirection.forward && _autoScroll) {
        setState(() => _autoScroll = false);
      }
    } else if (notification is ScrollEndNotification) {
      _userDragging = false;
      final distanceFromBottom =
          notification.metrics.maxScrollExtent - notification.metrics.pixels;
      if (distanceFromBottom < 36 && !_autoScroll) {
        setState(() => _autoScroll = true);
      }
    }
    return false;
  }

  void _scrollToBottom({bool force = false}) {
    if (!_scrollController.hasClients) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      if (!force && (_userDragging || !_autoScroll)) return;
      final target = _scrollController.position.maxScrollExtent;
      final delta = (target - _scrollController.offset).abs();
      if (delta < 2) return;
      if (force || delta > 600) {
        _scrollController.jumpTo(target);
      } else {
        _scrollController.animateTo(
          target,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  void _copyFullText() {
    final text = widget.controller.fullLiveText.trim();
    if (text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Chưa có nội dung transcript để sao chép.')),
      );
      return;
    }
    Clipboard.setData(ClipboardData(text: text));
    HapticFeedback.lightImpact();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Đã sao chép toàn bộ transcript.')),
    );
  }

  void _showEngineSheet() {
    final ctrl = widget.controller;
    final scheme = Theme.of(context).colorScheme;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: scheme.surface,
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Chọn engine Cohere Transcribe 2.0 Nano',
                  style: Theme.of(ctx).textTheme.titleMedium,
                ),
                const SizedBox(height: 12),
                for (final engine in TranscriptionEngineType.values)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _EngineOptionTile(
                      engine: engine,
                      selected: ctrl.settings.engineType == engine,
                      ready: switch (engine) {
                        TranscriptionEngineType.onDevice =>
                          ctrl.modelDownloads.state.isReady,
                        TranscriptionEngineType.cohereApi =>
                          ctrl.cohereApiKey.trim().isNotEmpty,
                        TranscriptionEngineType.selfHosted =>
                          ctrl.settings.selfHostedBaseUrl.trim().isNotEmpty,
                      },
                      onTap: ctrl.phase == LiveRecordingPhase.idle
                          ? () {
                              ctrl.updateSettings(
                                ctrl.settings.copyWith(engineType: engine),
                              );
                              Navigator.of(ctx).pop();
                            }
                          : null,
                    ),
                  ),
                if (ctrl.phase != LiveRecordingPhase.idle)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      'Hãy dừng ghi âm trước khi đổi engine.',
                      style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                            color: AppTheme.amberWarn,
                          ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _showLanguageSheet() {
    final ctrl = widget.controller;
    final scheme = Theme.of(context).colorScheme;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      backgroundColor: scheme.surface,
      builder: (ctx) {
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.65,
          maxChildSize: 0.88,
          builder: (_, scrollCtrl) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Ngôn ngữ nhận diện (14 ngôn ngữ)',
                        style: Theme.of(ctx).textTheme.titleMedium,
                      ),
                      if (ctrl.settings.engineType ==
                          TranscriptionEngineType.onDevice)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            'Bản On-device chưa hỗ trợ Auto-detect — chọn Tự động sẽ dùng ngôn ngữ dự phòng (${SupportedLanguage.fromCode(ctrl.settings.onDeviceFallbackLanguage).name}).',
                            style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                                  color: AppTheme.amberWarn,
                                ),
                          ),
                        ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: ListView.builder(
                    controller: scrollCtrl,
                    itemCount: SupportedLanguage.all.length,
                    itemBuilder: (_, idx) {
                      final lang = SupportedLanguage.all[idx];
                      final isSelected =
                          ctrl.settings.languageCode == lang.code;
                      return ListTile(
                        title: Text(lang.name),
                        subtitle: Text(lang.nativeName),
                        trailing: isSelected
                            ? Icon(Icons.check_circle_rounded,
                                color: scheme.primary)
                            : Text(
                                lang.code.toUpperCase(),
                                style: Theme.of(ctx).textTheme.bodySmall,
                              ),
                        onTap: () {
                          ctrl.updateSettings(
                            ctrl.settings.copyWith(languageCode: lang.code),
                          );
                          Navigator.of(ctx).pop();
                        },
                      );
                    },
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.controller;
    final scheme = Theme.of(context).colorScheme;

    return ListenableBuilder(
      listenable: ctrl,
      builder: (context, _) {
        final hasContent = ctrl.segments.isNotEmpty ||
            ctrl.liveCommitted.isNotEmpty ||
            ctrl.livePartial.isNotEmpty;
        final contentSignature =
            '${ctrl.segments.length}|${ctrl.liveCommitted.length}|${ctrl.livePartial.length}';
        if (contentSignature != _lastContentSignature) {
          _lastContentSignature = contentSignature;
          if (!hasContent) {
            _autoScroll = true;
          } else if (_autoScroll && !_userDragging) {
            _scrollToBottom();
          }
        }

        final isListening = ctrl.phase == LiveRecordingPhase.listening;
        if (isListening && !_pulseController.isAnimating) {
          _pulseController.repeat(reverse: true);
        } else if (!isListening && _pulseController.isAnimating) {
          _pulseController.stop();
          _pulseController.value = 0;
        }
        final isBusyTransition = ctrl.phase == LiveRecordingPhase.warmingUp ||
            ctrl.phase == LiveRecordingPhase.finalizing;
        final activeLang =
            SupportedLanguage.fromCode(ctrl.settings.languageCode);
        final effectiveLang =
            SupportedLanguage.fromCode(ctrl.settings.effectiveLanguageCode);
        final showInstantPlayer = ctrl.phase == LiveRecordingPhase.idle &&
            ctrl.activeAudioPath != null &&
            ctrl.activeAudioPath!.isNotEmpty;

        return Scaffold(
          appBar: AppBar(
            titleSpacing: 16,
            title: Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [scheme.primary, scheme.secondary],
                    ),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Icon(
                    Icons.graphic_eq_rounded,
                    size: 18,
                    color: scheme.onPrimary,
                  ),
                ),
                const SizedBox(width: 8),
                const Flexible(
                  child: Text(
                    'Ameano',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            actions: [
              Padding(
                padding: const EdgeInsets.only(right: 16),
                child: _EnginePill(
                  label: ctrl.settings.engineType.shortLabel,
                  ready: ctrl.isEngineReady,
                  onTap: _showEngineSheet,
                ),
              ),
            ],
          ),
          body: SafeArea(
            top: false,
            child: Column(
              children: [
                // Compact control strip: Language, Mode, Latency badge
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        _ControlChip(
                          icon: Icons.translate_rounded,
                          label: ctrl.settings.languageCode == 'auto' &&
                                  ctrl.settings.engineType ==
                                      TranscriptionEngineType.onDevice
                              ? 'Auto → ${effectiveLang.code.toUpperCase()}'
                              : activeLang.name,
                          onTap: _showLanguageSheet,
                        ),
                        const SizedBox(width: 8),
                        _ControlChip(
                          icon: ctrl.settings.transcriptMode ==
                                  TranscriptMode.clean
                              ? Icons.auto_fix_high_rounded
                              : Icons.record_voice_over_rounded,
                          label: ctrl.settings.transcriptMode.label,
                          onTap: () {
                            final next = ctrl.settings.transcriptMode ==
                                    TranscriptMode.clean
                                ? TranscriptMode.verbatim
                                : TranscriptMode.clean;
                            ctrl.updateSettings(
                              ctrl.settings.copyWith(transcriptMode: next),
                            );
                          },
                        ),
                        const SizedBox(width: 8),
                        if (ctrl.settings.saveAudioRecording) ...[
                          _InfoBadge(
                            icon: isListening
                                ? Icons.fiber_manual_record_rounded
                                : Icons.audio_file_outlined,
                            text: isListening ? 'REC · WAV' : 'Lưu WAV',
                          ),
                          const SizedBox(width: 8),
                        ],
                        if (ctrl.lastLatencyMs != null)
                          _InfoBadge(
                            icon: Icons.bolt_rounded,
                            text:
                                '${ctrl.lastLatencyMs} ms${ctrl.lastRtf != null ? ' · ${ctrl.lastRtf!.toStringAsFixed(2)}×' : ''}',
                          ),
                      ],
                    ),
                  ),
                ),

                // Inline readiness / download / error banners
                if (ctrl.statusError != null)
                  _ErrorBanner(
                    message: ctrl.statusError!,
                    onDismiss: ctrl.clearError,
                    onConfigure: widget.onOpenSettings,
                  ),
                if (!ctrl.isEngineReady &&
                    ctrl.statusError == null &&
                    ctrl.initialized)
                  _SetupBanner(
                    engineType: ctrl.settings.engineType,
                    variant: ctrl.settings.onDeviceModelVariant,
                    downloadState: ctrl.modelDownloads.stateFor(
                      ctrl.settings.onDeviceModelVariant,
                    ),
                    onDownload: () => ctrl.modelDownloads.downloadModel(
                      variant: ctrl.settings.onDeviceModelVariant,
                    ),
                    onCancelDownload: () => ctrl.modelDownloads.cancelDownload(
                      variant: ctrl.settings.onDeviceModelVariant,
                    ),
                    onOpenSettings: widget.onOpenSettings,
                  ),

                // Transcript canvas
                Expanded(
                  child: Stack(
                    children: [
                      hasContent
                          ? NotificationListener<ScrollNotification>(
                              onNotification: _handleScrollNotification,
                              child: ListView.builder(
                                controller: _scrollController,
                                physics:
                                    const AlwaysScrollableScrollPhysics(),
                                padding:
                                    const EdgeInsets.fromLTRB(16, 6, 16, 24),
                                itemCount: ctrl.segments.length +
                                    ((ctrl.liveCommitted.isNotEmpty ||
                                            ctrl.livePartial.isNotEmpty)
                                        ? 1
                                        : 0),
                                itemBuilder: (context, idx) {
                                  if (idx < ctrl.segments.length) {
                                    final seg = ctrl.segments[idx];
                                    return _SegmentTile(
                                      segment: seg,
                                      onTap: () {
                                        Clipboard.setData(
                                          ClipboardData(text: seg.text),
                                        );
                                        HapticFeedback.selectionClick();
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                          const SnackBar(
                                            content:
                                                Text('Đã sao chép đoạn này.'),
                                            duration: Duration(seconds: 1),
                                          ),
                                        );
                                      },
                                    );
                                  }
                                  return _LiveHypothesisCard(
                                    committed: ctrl.liveCommitted,
                                    partial: ctrl.livePartial,
                                    pulseAnimation: _pulseController,
                                  );
                                },
                              ),
                            )
                          : _EmptyCanvas(
                              phase: ctrl.phase,
                              engineName: ctrl.settings.activeModelName,
                              isReady: ctrl.isEngineReady,
                            ),
                      if (!_autoScroll && hasContent)
                        Positioned(
                          right: 16,
                          bottom: 12,
                          child: FilledButton.tonalIcon(
                            onPressed: () {
                              setState(() => _autoScroll = true);
                              _scrollToBottom(force: true);
                            },
                            icon: const Icon(Icons.arrow_downward_rounded,
                                size: 18),
                            label: const Text('Cuộn xuống'),
                          ),
                        ),
                    ],
                  ),
                ),

                // Immediate audio playback card right after stopping recording
                if (showInstantPlayer)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
                    child: AudioPlayerCard(
                      audioPath: ctrl.activeAudioPath!,
                      fallbackDurationMs: ctrl.elapsedMs,
                      compact: true,
                      label: 'Nghe lại bản ghi vừa xong',
                      onOpenDetail: ctrl.lastSavedSessionId != null
                          ? () {
                              Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => SessionDetailScreen(
                                    controller: ctrl,
                                    sessionId: ctrl.lastSavedSessionId!,
                                  ),
                                ),
                              );
                            }
                          : null,
                    ),
                  ),

                // Bottom tactile recording dock
                _RecordingDock(
                  controller: ctrl,
                  isListening: isListening,
                  isBusyTransition: isBusyTransition,
                  pulseAnimation: _pulseController,
                  onCopy: _copyFullText,
                  onNewSession: () {
                    ctrl.startNewSessionView();
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Đã làm mới màn hình ghi âm.'),
                        duration: Duration(seconds: 1),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _EnginePill extends StatelessWidget {
  const _EnginePill({
    required this.label,
    required this.ready,
    required this.onTap,
  });

  final String label;
  final bool ready;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dotColor = ready ? AppTheme.mintAccent : AppTheme.amberWarn;

    return Material(
      color: scheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: scheme.outline),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: dotColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 7),
              Text(
                label,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurface,
                    ),
              ),
              const SizedBox(width: 3),
              Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 16,
                color: scheme.onSurface.withValues(alpha: 0.65),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ControlChip extends StatelessWidget {
  const _ControlChip({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: scheme.outlineVariant),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: scheme.primary),
              const SizedBox(width: 6),
              Text(
                label,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurface,
                    ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InfoBadge extends StatelessWidget {
  const _InfoBadge({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: scheme.primary),
          const SizedBox(width: 4),
          Text(
            text,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: scheme.primary,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
          ),
        ],
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({
    required this.message,
    required this.onDismiss,
    required this.onConfigure,
  });

  final String message;
  final VoidCallback onDismiss;
  final VoidCallback onConfigure;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.error.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: scheme.error.withValues(alpha: 0.4)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline_rounded, size: 18, color: scheme.error),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  message,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: scheme.onSurface,
                      ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    TextButton(
                      onPressed: onConfigure,
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: const Size(0, 30),
                      ),
                      child: const Text('Mở Cài đặt'),
                    ),
                    TextButton(
                      onPressed: onDismiss,
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: const Size(0, 30),
                      ),
                      child: const Text('Đóng'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SetupBanner extends StatelessWidget {
  const _SetupBanner({
    required this.engineType,
    required this.variant,
    required this.downloadState,
    required this.onDownload,
    required this.onCancelDownload,
    required this.onOpenSettings,
  });

  final TranscriptionEngineType engineType;
  final OnDeviceModelVariant variant;
  final ModelDownloadState downloadState;
  final VoidCallback onDownload;
  final VoidCallback onCancelDownload;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDownloading = downloadState.isBusy;
    final pack = ModelDownloadService.packFor(variant);

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDownloading
              ? scheme.primary.withValues(alpha: 0.45)
              : AppTheme.amberWarn.withValues(alpha: 0.45),
        ),
      ),
      child: engineType == TranscriptionEngineType.onDevice
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      isDownloading
                          ? Icons.downloading_rounded
                          : Icons.download_for_offline_rounded,
                      color:
                          isDownloading ? scheme.primary : AppTheme.amberWarn,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        isDownloading
                            ? (downloadState.status ==
                                    ModelDownloadStatus.verifying
                                ? 'Đang kiểm tra SHA-256: ${downloadState.currentFile}'
                                : 'Đang tải ${downloadState.currentFile}…')
                            : 'Cần tải ${variant.chipLabel} (~${pack.sizeSummary})',
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                    ),
                  ],
                ),
                if (isDownloading) ...[
                  const SizedBox(height: 10),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(
                      value: downloadState.progress,
                      minHeight: 7,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        '${ModelDownloadService.formatBytes(downloadState.bytesDownloaded)} / ${ModelDownloadService.formatBytes(downloadState.totalBytes)}'
                        '${downloadState.speedBytesPerSec > 0 ? ' · ${(downloadState.speedBytesPerSec / (1024 * 1024)).toStringAsFixed(1)} MB/s' : ''}',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                      ),
                      TextButton(
                        onPressed: onCancelDownload,
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          minimumSize: const Size(0, 28),
                        ),
                        child: const Text('Hủy'),
                      ),
                    ],
                  ),
                ] else ...[
                  const SizedBox(height: 6),
                  Text(
                    'Chạy offline 100% với sherpa-onnx. Tải một lần, xác thực SHA-256.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: onDownload,
                        icon: const Icon(Icons.download_rounded, size: 18),
                        label: const Text('Tải model ngay'),
                      ),
                      OutlinedButton(
                        onPressed: onOpenSettings,
                        child: const Text('Dùng API thay thế'),
                      ),
                    ],
                  ),
                ],
              ],
            )
          : Row(
              children: [
                const Icon(Icons.key_rounded,
                    color: AppTheme.amberWarn, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    engineType == TranscriptionEngineType.cohereApi
                        ? 'Nhập Cohere API key để bắt đầu phiên âm qua cloud.'
                        : 'Cấu hình URL server tự host (OpenAI-compatible) trong Cài đặt.',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.onSurface,
                        ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.tonal(
                  onPressed: onOpenSettings,
                  child: const Text('Thiết lập'),
                ),
              ],
            ),
    );
  }
}

class _SegmentTile extends StatelessWidget {
  const _SegmentTile({required this.segment, required this.onTap});

  final TranscriptSegment segment;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                margin: const EdgeInsets.only(top: 4),
                padding:
                    const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(color: scheme.outlineVariant),
                ),
                child: Text(
                  TranscriptFormatter.formatDuration(segment.startMs),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: scheme.primary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: SelectableText(
                  segment.text,
                  style: Theme.of(context).textTheme.bodyLarge,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LiveHypothesisCard extends StatelessWidget {
  const _LiveHypothesisCard({
    required this.committed,
    required this.partial,
    required this.pulseAnimation,
  });

  final String committed;
  final String partial;
  final Animation<double> pulseAnimation;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(top: 4, bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: scheme.primary.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              FadeTransition(
                opacity: Tween<double>(begin: 0.3, end: 1.0)
                    .animate(pulseAnimation),
                child: Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: scheme.primary,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
              const SizedBox(width: 7),
              Text(
                'Đang nhận diện trực tiếp…',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: scheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          RichText(
            text: TextSpan(
              style: Theme.of(context).textTheme.bodyLarge,
              children: [
                if (committed.isNotEmpty)
                  TextSpan(
                    text: partial.isNotEmpty ? '$committed ' : committed,
                    style: TextStyle(color: scheme.onSurface),
                  ),
                if (partial.isNotEmpty)
                  TextSpan(
                    text: partial,
                    style: TextStyle(
                      color: scheme.primary.withValues(alpha: 0.9),
                      fontStyle: FontStyle.italic,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyCanvas extends StatelessWidget {
  const _EmptyCanvas({
    required this.phase,
    required this.engineName,
    required this.isReady,
  });

  final LiveRecordingPhase phase;
  final String engineName;
  final bool isReady;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final String title;
    final String subtitle;
    final IconData icon;

    switch (phase) {
      case LiveRecordingPhase.warmingUp:
        icon = Icons.memory_rounded;
        title = 'Đang nạp model vào bộ nhớ…';
        subtitle = 'Lần khởi động đầu có thể mất vài giây trên CPU điện thoại.';
      case LiveRecordingPhase.listening:
        icon = Icons.hearing_rounded;
        title = 'Đang lắng nghe…';
        subtitle = 'Hãy bắt đầu nói, văn bản sẽ xuất hiện theo thời gian thực.';
      case LiveRecordingPhase.finalizing:
        icon = Icons.check_circle_outline_rounded;
        title = 'Đang hoàn tất câu cuối…';
        subtitle = 'Tự động lưu phiên ghi âm vào Lịch sử.';
      case LiveRecordingPhase.idle:
        icon = Icons.mic_none_rounded;
        title = isReady ? 'Sẵn sàng phiên âm' : 'Hoàn tất thiết lập để bắt đầu';
        subtitle = isReady
            ? 'Nhấn nút micro bên dưới để ghi âm trực tiếp bằng $engineName.'
            : 'Tải model offline hoặc nhập Cohere API key để bắt đầu.';
    }

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 36, vertical: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 68,
              height: 68,
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest,
                shape: BoxShape.circle,
                border: Border.all(color: scheme.outlineVariant),
              ),
              child: Icon(
                icon,
                size: 32,
                color: isReady ? scheme.primary : AppTheme.amberWarn,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              title,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

class _RecordingDock extends StatelessWidget {
  const _RecordingDock({
    required this.controller,
    required this.isListening,
    required this.isBusyTransition,
    required this.pulseAnimation,
    required this.onCopy,
    required this.onNewSession,
  });

  final AppController controller;
  final bool isListening;
  final bool isBusyTransition;
  final Animation<double> pulseAnimation;
  final VoidCallback onCopy;
  final VoidCallback onNewSession;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hasText = controller.fullLiveText.trim().isNotEmpty;

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: isListening
              ? scheme.primary.withValues(alpha: 0.45)
              : scheme.outline,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              ValueListenableBuilder<int>(
                valueListenable: controller.elapsedMsNotifier,
                builder: (context, elapsedMs, _) => Text(
                  TranscriptFormatter.formatDuration(elapsedMs),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: isListening ? scheme.primary : scheme.onSurface,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: LiveWaveform(
                  levelsListenable: controller.waveformLevels,
                  isRecording: isListening,
                  isSpeaking: controller.isSpeaking,
                  height: 36,
                ),
              ),
              const SizedBox(width: 10),
              Text(
                '${controller.liveWordCount} từ',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _DockActionButton(
                  icon: Icons.note_add_outlined,
                  label: 'Phiên mới',
                  onTap: (!isListening && !isBusyTransition && hasText)
                      ? onNewSession
                      : null,
                ),
              ),
              const SizedBox(width: 8),
              AnimatedBuilder(
                animation: pulseAnimation,
                builder: (context, child) {
                  final ringScale =
                      isListening ? 1.0 + (pulseAnimation.value * 0.14) : 1.0;
                  return Stack(
                    alignment: Alignment.center,
                    children: [
                      if (isListening)
                        Transform.scale(
                          scale: ringScale,
                          child: Container(
                            width: 78,
                            height: 78,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: AppTheme.roseRecord.withValues(alpha: 0.2),
                            ),
                          ),
                        ),
                      child!,
                    ],
                  );
                },
                child: Material(
                  color: isListening ? AppTheme.roseRecord : scheme.primary,
                  shape: const CircleBorder(),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: isBusyTransition
                        ? null
                        : () {
                            HapticFeedback.mediumImpact();
                            controller.toggleRecording();
                          },
                    child: SizedBox(
                      width: 68,
                      height: 68,
                      child: Center(
                        child: isBusyTransition
                            ? SizedBox(
                                width: 26,
                                height: 26,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.8,
                                  color: scheme.onPrimary,
                                ),
                              )
                            : Icon(
                                isListening
                                    ? Icons.stop_rounded
                                    : Icons.mic_rounded,
                                size: 32,
                                color: isListening
                                    ? Colors.white
                                    : scheme.onPrimary,
                              ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _DockActionButton(
                  icon: Icons.copy_rounded,
                  label: 'Sao chép',
                  onTap: hasText ? onCopy : null,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DockActionButton extends StatelessWidget {
  const _DockActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = onTap != null;
    final color = enabled
        ? scheme.onSurface.withValues(alpha: 0.85)
        : scheme.onSurface.withValues(alpha: 0.28);

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 22, color: color),
            const SizedBox(height: 3),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontSize: 11.5,
                    color: color,
                  ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EngineOptionTile extends StatelessWidget {
  const _EngineOptionTile({
    required this.engine,
    required this.selected,
    required this.ready,
    required this.onTap,
  });

  final TranscriptionEngineType engine;
  final bool selected;
  final bool ready;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: selected
          ? scheme.primary.withValues(alpha: 0.12)
          : scheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected ? scheme.primary : scheme.outlineVariant,
            ),
          ),
          child: Row(
            children: [
              Icon(
                switch (engine) {
                  TranscriptionEngineType.onDevice => Icons.memory_rounded,
                  TranscriptionEngineType.cohereApi => Icons.cloud_rounded,
                  TranscriptionEngineType.selfHosted => Icons.dns_rounded,
                },
                color: selected ? scheme.primary : scheme.onSurface,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      engine.shortLabel,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                    Text(
                      engine.subtitle,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: (ready ? AppTheme.mintAccent : AppTheme.amberWarn)
                      .withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  ready ? 'Sẵn sàng' : 'Chưa cấu hình',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: ready ? AppTheme.mintAccent : AppTheme.amberWarn,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
