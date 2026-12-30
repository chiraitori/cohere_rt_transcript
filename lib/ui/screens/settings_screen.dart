import 'package:material_ui/material_ui.dart';

import '../../models/app_models.dart';
import '../../services/live_transcription_controller.dart';
import '../../services/model_download_service.dart';
import '../theme/app_theme.dart';

/// Settings screen managing engine selection, verified on-device model
/// download/removal, secure API keys, self-hosted server, and VAD tuning.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final TextEditingController _cohereKeyCtrl = TextEditingController();
  final TextEditingController _selfUrlCtrl = TextEditingController();
  final TextEditingController _selfKeyCtrl = TextEditingController();
  final TextEditingController _selfModelCtrl = TextEditingController();

  bool _showCohereKey = false;
  bool _showSelfKey = false;
  bool _testingServer = false;
  String? _serverTestResult;
  bool _hydrated = false;

  @override
  void dispose() {
    _cohereKeyCtrl.dispose();
    _selfUrlCtrl.dispose();
    _selfKeyCtrl.dispose();
    _selfModelCtrl.dispose();
    super.dispose();
  }

  void _hydrateControllersIfNeeded() {
    if (_hydrated || !widget.controller.initialized) return;
    _hydrated = true;
    _cohereKeyCtrl.text = widget.controller.cohereApiKey;
    _selfUrlCtrl.text = widget.controller.settings.selfHostedBaseUrl;
    _selfKeyCtrl.text = widget.controller.selfHostedApiKey;
    _selfModelCtrl.text = widget.controller.settings.selfHostedModel;
  }

  Future<void> _saveCohereKey() async {
    await widget.controller.saveCohereApiKey(_cohereKeyCtrl.text);
    if (!mounted) return;
    FocusScope.of(context).unfocus();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Đã lưu Cohere API key an toàn.')),
    );
  }

  Future<void> _saveSelfHostedConfig() async {
    await widget.controller.updateSettings(
      widget.controller.settings.copyWith(
        selfHostedBaseUrl: _selfUrlCtrl.text.trim(),
        selfHostedModel: _selfModelCtrl.text.trim(),
      ),
    );
    await widget.controller.saveSelfHostedApiKey(_selfKeyCtrl.text);
    if (!mounted) return;
    FocusScope.of(context).unfocus();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Đã lưu cấu hình server tự host.')),
    );
  }

  Future<void> _testSelfHosted() async {
    setState(() {
      _testingServer = true;
      _serverTestResult = null;
    });
    try {
      final msg = await widget.controller.testSelfHostedConnection(
        _selfUrlCtrl.text,
        _selfKeyCtrl.text,
      );
      if (mounted) {
        setState(() => _serverTestResult = msg);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _serverTestResult = '$e');
      }
    } finally {
      if (mounted) {
        setState(() => _testingServer = false);
      }
    }
  }

  Future<void> _confirmDeleteModel(OnDeviceModelVariant variant) async {
    final pack = ModelDownloadService.packFor(variant);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Xóa ${variant.displayName}?'),
        content: Text(
          'Hành động này sẽ giải phóng khoảng ${pack.sizeSummary} dung lượng. Bạn có thể tải lại bất cứ lúc nào.',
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
            child: const Text('Xóa model'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await widget.controller.modelDownloads.deleteModel(variant: variant);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.controller;
    final scheme = Theme.of(context).colorScheme;

    return ListenableBuilder(
      listenable: ctrl,
      builder: (context, _) {
        _hydrateControllersIfNeeded();
        final settings = ctrl.settings;
        final activeVariant = settings.onDeviceModelVariant;
        final activePack = ModelDownloadService.packFor(activeVariant);
        final dl = ctrl.modelDownloads.stateFor(activeVariant);
        final otherVariant = activeVariant == OnDeviceModelVariant.nanoInt4
            ? OnDeviceModelVariant.fullInt8
            : OnDeviceModelVariant.nanoInt4;
        final otherReady = ctrl.modelDownloads.isReadyFor(otherVariant);

        return Scaffold(
          appBar: AppBar(
            titleSpacing: 20,
            title: const Text('Cài đặt'),
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
            children: [
              // 1. Engine selection
              const _SectionHeader('Engine phiên âm'),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: SegmentedButton<TranscriptionEngineType>(
                    segments: const [
                      ButtonSegment(
                        value: TranscriptionEngineType.onDevice,
                        label: Text('On-device'),
                        icon: Icon(Icons.memory_rounded, size: 16),
                      ),
                      ButtonSegment(
                        value: TranscriptionEngineType.cohereApi,
                        label: Text('Cohere API'),
                        icon: Icon(Icons.cloud_rounded, size: 16),
                      ),
                      ButtonSegment(
                        value: TranscriptionEngineType.selfHosted,
                        label: Text('Tự host'),
                        icon: Icon(Icons.dns_rounded, size: 16),
                      ),
                    ],
                    selected: {settings.engineType},
                    onSelectionChanged: ctrl.phase == LiveRecordingPhase.idle
                        ? (set) => ctrl.updateSettings(
                              settings.copyWith(engineType: set.first),
                            )
                        : null,
                  ),
                ),
              ),

              const SizedBox(height: 18),

              // 2. On-device model manager
              const _SectionHeader('Model On-device (sherpa-onnx)'),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: double.infinity,
                        child: SegmentedButton<OnDeviceModelVariant>(
                          segments: const [
                            ButtonSegment(
                              value: OnDeviceModelVariant.nanoInt4,
                              label: Text('Nano (458 MiB)'),
                            ),
                            ButtonSegment(
                              value: OnDeviceModelVariant.fullInt8,
                              label: Text('Full 2B (2.0 GiB)'),
                            ),
                          ],
                          selected: {activeVariant},
                          onSelectionChanged:
                              ctrl.phase == LiveRecordingPhase.idle
                                  ? (set) => ctrl.updateSettings(
                                        settings.copyWith(
                                          onDeviceModelVariant: set.first,
                                        ),
                                      )
                                  : null,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              activeVariant.displayName,
                              style: Theme.of(context)
                                  .textTheme
                                  .titleMedium
                                  ?.copyWith(fontSize: 15),
                            ),
                          ),
                          _StatusPill(
                            text: dl.isReady
                                ? 'Đã cài'
                                : dl.isBusy
                                    ? 'Đang xử lý'
                                    : 'Chưa tải',
                            color: dl.isReady
                                ? AppTheme.mintAccent
                                : dl.isBusy
                                    ? scheme.secondary
                                    : AppTheme.amberWarn,
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '${activeVariant.description}\n'
                        'Nguồn: ${activePack.repoId}\n'
                        'Apache 2.0 • 5 tệp • ${ModelDownloadService.formatBytes(activePack.totalBytes)} • Kiểm tra SHA-256 tự động.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      if (otherReady) ...[
                        const SizedBox(height: 4),
                        Text(
                          'Bản ${otherVariant.chipLabel} cũng đã cài sẵn trên máy.',
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                color: AppTheme.mintAccent,
                                fontSize: 11.5,
                              ),
                        ),
                      ],
                      if (activeVariant == OnDeviceModelVariant.fullInt8) ...[
                        const SizedBox(height: 6),
                        Text(
                          ctrl.deviceInfo.isQualcomm
                              ? 'Khớp tốt với Snapdragon 8 Elite (6 luồng Oryon). Khi ghi âm họp dài nên chỉnh Hop ~1.8–2.5 s để máy mát hơn.'
                              : 'Lưu ý: bản 2B cần ~2.5 GB RAM và 2.00 GiB dung lượng trống (khuyến nghị RAM 12 GB+).',
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                color: ctrl.deviceInfo.isQualcomm
                                    ? AppTheme.mintAccent
                                    : AppTheme.amberWarn,
                                fontSize: 11.5,
                              ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      if (dl.isBusy) ...[
                        ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: LinearProgressIndicator(
                            value: dl.progress,
                            minHeight: 7,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          dl.status == ModelDownloadStatus.verifying
                              ? 'Đang xác thực SHA-256: ${dl.currentFile}'
                              : '${dl.currentFile}: ${ModelDownloadService.formatBytes(dl.bytesDownloaded)} / ${ModelDownloadService.formatBytes(dl.totalBytes)}'
                                  '${dl.speedBytesPerSec > 0 ? ' (${(dl.speedBytesPerSec / (1024 * 1024)).toStringAsFixed(1)} MB/s)' : ''}',
                          style:
                              Theme.of(context).textTheme.bodySmall?.copyWith(
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                        ),
                        const SizedBox(height: 10),
                        OutlinedButton.icon(
                          onPressed: () => ctrl.modelDownloads
                              .cancelDownload(variant: activeVariant),
                          icon: const Icon(Icons.close_rounded, size: 18),
                          label: const Text('Hủy tải'),
                        ),
                      ] else ...[
                        if (dl.errorMessage != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Text(
                              dl.errorMessage!,
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(color: scheme.error),
                            ),
                          ),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            if (!dl.isReady)
                              FilledButton.icon(
                                onPressed: () => ctrl.modelDownloads
                                    .downloadModel(variant: activeVariant),
                                icon: const Icon(Icons.download_rounded,
                                    size: 18),
                                label: Text(
                                  dl.bytesDownloaded > 0
                                      ? 'Tiếp tục tải (${ModelDownloadService.formatBytes(dl.bytesDownloaded)} / ${activePack.sizeSummary})'
                                      : 'Tải model (${activePack.sizeSummary})',
                                ),
                              ),
                            if (dl.isReady)
                              OutlinedButton.icon(
                                onPressed: () =>
                                    _confirmDeleteModel(activeVariant),
                                icon: Icon(Icons.delete_outline_rounded,
                                    size: 18, color: scheme.error),
                                label: Text(
                                  'Xóa ${activeVariant.chipLabel}',
                                  style: TextStyle(color: scheme.error),
                                ),
                              ),
                          ],
                        ),
                      ],
                      const Divider(height: 24),
                      Row(
                        children: [
                          Icon(
                            Icons.speed_rounded,
                            size: 16,
                            color: ctrl.deviceInfo.isQualcomm
                                ? AppTheme.mintAccent
                                : scheme.primary,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              ctrl.deviceInfo.displayLabel,
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(fontWeight: FontWeight.w600),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          _StatusPill(
                            text: ctrl.activeRuntimeSummary,
                            color: ctrl.deviceInfo.isQualcomm
                                ? AppTheme.mintAccent
                                : scheme.primary,
                          ),
                          if (ctrl.providerFallbackNote != null)
                            Text(
                              ctrl.providerFallbackNote!,
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(
                                    color: AppTheme.amberWarn,
                                    fontSize: 11.5,
                                  ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Tự tối ưu luồng CPU'),
                        subtitle: Text(
                          'Chạy trên nhân hiệu năng (${ctrl.deviceInfo.recommendedThreads} luồng) để tránh nghẽn ở nhân tiết kiệm điện trên Snapdragon / big.LITTLE.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        value: settings.autoTuneThreads,
                        onChanged: (v) => ctrl.updateSettings(
                          settings.copyWith(autoTuneThreads: v),
                        ),
                      ),
                      if (!settings.autoTuneThreads) ...[
                        _SliderRow(
                          label: 'Số luồng CPU thủ công',
                          valueLabel: '${settings.numThreads} luồng',
                          value: settings.numThreads.toDouble(),
                          min: 1,
                          max: 8,
                          divisions: 7,
                          onChanged: (v) => ctrl.updateSettings(
                            settings.copyWith(numThreads: v.round()),
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),
                      DropdownButtonFormField<OnDeviceProvider>(
                        isExpanded: true,
                        initialValue: settings.onDeviceProvider,
                        decoration: const InputDecoration(
                          labelText: 'Bộ tăng tốc suy luận (Execution Provider)',
                        ),
                        items: OnDeviceProvider.values
                            .map(
                              (prov) => DropdownMenuItem(
                                value: prov,
                                child: Text(
                                  '${prov.label} — ${prov.description}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: ctrl.phase == LiveRecordingPhase.idle
                            ? (prov) {
                                if (prov != null) {
                                  ctrl.updateSettings(
                                    settings.copyWith(onDeviceProvider: prov),
                                  );
                                }
                              }
                            : null,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Bản sherpa-onnx 2.0.4 tích hợp nhân Arm KleidiAI NEON DotProd/I8MM tăng tốc int4 trực tiếp trên CPU Qualcomm. NNAPI có thể tự lùi về CPU tùy driver; Hexagon NPU (QNN HTP) chưa có gói context binary cho model này.',
                        style: Theme.of(context)
                            .textTheme
                            .bodySmall
                            ?.copyWith(fontSize: 11.5),
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        isExpanded: true,
                        initialValue: settings.onDeviceFallbackLanguage,
                        decoration: const InputDecoration(
                          labelText: 'Ngôn ngữ dự phòng khi chọn Auto',
                        ),
                        items: SupportedLanguage.explicitOnly
                            .map(
                              (l) => DropdownMenuItem(
                                value: l.code,
                                child: Text(
                                  '${l.name} (${l.code})',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: (code) {
                          if (code != null) {
                            ctrl.updateSettings(
                              settings.copyWith(onDeviceFallbackLanguage: code),
                            );
                          }
                        },
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 18),

              // 3. Cohere Cloud API v2
              const _SectionHeader('Cohere API v2'),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        controller: _cohereKeyCtrl,
                        obscureText: !_showCohereKey,
                        decoration: InputDecoration(
                          labelText: 'Cohere API Key',
                          hintText: 'Lưu mã hóa trong Keystore / Keychain',
                          suffixIcon: IconButton(
                            icon: Icon(
                              _showCohereKey
                                  ? Icons.visibility_off_outlined
                                  : Icons.visibility_outlined,
                            ),
                            onPressed: () => setState(
                              () => _showCohereKey = !_showCohereKey,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        isExpanded: true,
                        initialValue: settings.cohereModel,
                        decoration: const InputDecoration(
                          labelText: 'Model Cohere',
                        ),
                        items: const [
                          DropdownMenuItem(
                            value: 'cohere-transcribe-2.0-nano',
                            child: Text(
                              'cohere-transcribe-2.0-nano (Nhanh)',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          DropdownMenuItem(
                            value: 'cohere-transcribe-2.0',
                            child: Text(
                              'cohere-transcribe-2.0 (Chính xác nhất)',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                        onChanged: (model) {
                          if (model != null) {
                            ctrl.updateSettings(
                              settings.copyWith(cohereModel: model),
                            );
                          }
                        },
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Trial key miễn phí giới hạn 20 request/phút — app tự giữ khoảng hop tối thiểu 3.2 giây ở chế độ Cohere API.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: _saveCohereKey,
                        icon: const Icon(Icons.save_outlined, size: 18),
                        label: const Text('Lưu API key'),
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 18),

              // 4. Self-hosted OpenAI-compatible server
              const _SectionHeader('Server tự host (vLLM / SGLang-Omni)'),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        controller: _selfUrlCtrl,
                        keyboardType: TextInputType.url,
                        decoration: const InputDecoration(
                          labelText: 'Base URL',
                          hintText: 'https://your-host.example/v1',
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _selfModelCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Model ID',
                          hintText: 'cohere-transcribe-2.0-nano',
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _selfKeyCtrl,
                        obscureText: !_showSelfKey,
                        decoration: InputDecoration(
                          labelText: 'API Key (tùy chọn)',
                          suffixIcon: IconButton(
                            icon: Icon(
                              _showSelfKey
                                  ? Icons.visibility_off_outlined
                                  : Icons.visibility_outlined,
                            ),
                            onPressed: () => setState(
                              () => _showSelfKey = !_showSelfKey,
                            ),
                          ),
                        ),
                      ),
                      if (_serverTestResult != null) ...[
                        const SizedBox(height: 10),
                        Text(
                          _serverTestResult!,
                          style: Theme.of(context)
                              .textTheme
                              .bodySmall
                              ?.copyWith(color: scheme.primary),
                        ),
                      ],
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.icon(
                            onPressed: _saveSelfHostedConfig,
                            icon: const Icon(Icons.save_outlined, size: 18),
                            label: const Text('Lưu cấu hình'),
                          ),
                          OutlinedButton.icon(
                            onPressed: _testingServer ? null : _testSelfHosted,
                            icon: _testingServer
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.wifi_tethering_rounded,
                                    size: 18),
                            label: const Text('Kiểm tra kết nối'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 18),

              // 5. Simultaneous WAV recording & Xiaomi HyperOS 4 Hyper Island
              const _SectionHeader('Ghi âm & Hyper Island (HyperOS 4)'),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Lưu tệp ghi âm (.wav)'),
                        subtitle: const Text(
                          'Ghi âm 16 kHz mono song song khi transcribe (~1.9 MB/phút). Nghe lại ngay sau khi dừng hoặc xuất WAV trong Lịch sử.',
                        ),
                        value: settings.saveAudioRecording,
                        onChanged: (v) => ctrl.updateSettings(
                          settings.copyWith(saveAudioRecording: v),
                        ),
                      ),
                      const Divider(height: 20),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Xiaomi Hyper Island / Live Updates'),
                        subtitle: Text(
                          'Hiển thị đồng hồ & phụ đề trực tiếp trên viên thuốc trạng thái kèm nút Dừng.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        value: settings.enableHyperIsland,
                        onChanged: (v) => ctrl.updateSettings(
                          settings.copyWith(enableHyperIsland: v),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              ctrl.islandCapabilities.displayLabel,
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(fontWeight: FontWeight.w600),
                            ),
                          ),
                          _StatusPill(
                            text: ctrl.islandCapabilities.canPostPromoted
                                ? 'Đã cấp quyền'
                                : ctrl.islandCapabilities.supportsLiveUpdates
                                    ? 'Chưa bật quyền'
                                    : 'Nền chuẩn',
                            color: ctrl.islandCapabilities.canPostPromoted
                                ? AppTheme.mintAccent
                                : ctrl.islandCapabilities.supportsLiveUpdates
                                    ? AppTheme.amberWarn
                                    : scheme.secondary,
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            onPressed: ctrl.openIslandPermissionSettings,
                            icon: const Icon(Icons.notifications_active_outlined,
                                size: 18),
                            label: const Text('Quyền Live Updates'),
                          ),
                          TextButton.icon(
                            onPressed: ctrl.refreshIslandCapabilities,
                            icon: const Icon(Icons.refresh_rounded, size: 18),
                            label: const Text('Kiểm tra lại'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Trên HyperOS 4 (Android 17), Ameano dùng AOSP Promoted Ongoing nên hiện trực tiếp trên Hyper Island không cần root. Nút "Quyền Live Updates" sẽ mở cài đặt Focus/Live Updates của hệ thống.',
                        style: Theme.of(context)
                            .textTheme
                            .bodySmall
                            ?.copyWith(fontSize: 11.5),
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 18),

              // 6. Real-time VAD tuning & Theme
              const _SectionHeader('Tùy chỉnh Real-time & Giao diện'),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _SliderRow(
                        label: 'Ngưỡng nhận diện giọng (VAD)',
                        valueLabel: settings.vadThreshold.toStringAsFixed(3),
                        value: settings.vadThreshold,
                        min: 0.006,
                        max: 0.060,
                        divisions: 18,
                        onChanged: (v) => ctrl.updateSettings(
                          settings.copyWith(vadThreshold: v),
                        ),
                      ),
                      _SliderRow(
                        label: 'Khoảng nghỉ chốt câu',
                        valueLabel:
                            '${(settings.endpointSilenceMs / 1000).toStringAsFixed(2)}s',
                        value: settings.endpointSilenceMs.toDouble(),
                        min: 450,
                        max: 1800,
                        divisions: 9,
                        onChanged: (v) => ctrl.updateSettings(
                          settings.copyWith(endpointSilenceMs: v.round()),
                        ),
                      ),
                      _SliderRow(
                        label: 'Chu kỳ cập nhật nháp (Hop)',
                        valueLabel:
                            '${(settings.hopIntervalMs / 1000).toStringAsFixed(1)}s',
                        value: settings.hopIntervalMs.toDouble(),
                        min: 800,
                        max: 4000,
                        divisions: 16,
                        onChanged: (v) => ctrl.updateSettings(
                          settings.copyWith(hopIntervalMs: v.round()),
                        ),
                      ),
                      const Divider(height: 24),
                      Text(
                        'Giao diện',
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                      const SizedBox(height: 8),
                      SegmentedButton<ThemeMode>(
                        segments: const [
                          ButtonSegment(
                            value: ThemeMode.dark,
                            label: Text('Tối'),
                            icon: Icon(Icons.dark_mode_outlined, size: 16),
                          ),
                          ButtonSegment(
                            value: ThemeMode.light,
                            label: Text('Sáng'),
                            icon: Icon(Icons.light_mode_outlined, size: 16),
                          ),
                          ButtonSegment(
                            value: ThemeMode.system,
                            label: Text('Hệ thống'),
                            icon: Icon(Icons.brightness_auto_outlined, size: 16),
                          ),
                        ],
                        selected: {settings.themeMode},
                        onSelectionChanged: (s) => ctrl.updateSettings(
                          settings.copyWith(themeMode: s.first),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Center(
                child: Text(
                  'Ameano • Powered by Cohere Transcribe 2.0 Nano (Apache 2.0) & sherpa-onnx',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        fontSize: 11.5,
                      ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        title.toUpperCase(),
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.w700,
              letterSpacing: 0.7,
              fontSize: 11.5,
            ),
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}

class _SliderRow extends StatelessWidget {
  const _SliderRow({
    required this.label,
    required this.valueLabel,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onChanged,
  });

  final String label;
  final String valueLabel;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(
                label,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      fontSize: 13.5,
                    ),
              ),
            ),
            Text(
              valueLabel,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.primary,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
            ),
          ],
        ),
        Slider(
          value: value.clamp(min, max),
          min: min,
          max: max,
          divisions: divisions,
          onChanged: onChanged,
        ),
      ],
    );
  }
}
