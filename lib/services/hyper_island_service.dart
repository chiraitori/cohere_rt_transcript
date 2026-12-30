import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Detected Android Live Updates / Xiaomi HyperOS 4 Hyper Island capabilities.
class HyperIslandCapabilities {
  const HyperIslandCapabilities({
    this.isXiaomi = false,
    this.osVersionName = '',
    this.hasHyperIsland = false,
    this.focusProtocol = 0,
    this.sdkInt = 0,
    this.supportsLiveUpdates = false,
    this.canPostPromoted = false,
    this.notificationsEnabled = false,
  });

  final bool isXiaomi;
  final String osVersionName;
  final bool hasHyperIsland;
  final int focusProtocol;
  final int sdkInt;
  final bool supportsLiveUpdates;
  final bool canPostPromoted;
  final bool notificationsEnabled;

  String get displayLabel {
    if (!Platform.isAndroid) return 'Chỉ hỗ trợ Android 16+ / HyperOS 4';
    if (isXiaomi && hasHyperIsland) {
      final version = osVersionName.isNotEmpty ? ' ($osVersionName)' : '';
      return 'Xiaomi Hyper Island$version';
    }
    if (supportsLiveUpdates) {
      return 'Android Live Updates (API $sdkInt)';
    }
    return 'Thông báo nền chuẩn (API $sdkInt)';
  }

  factory HyperIslandCapabilities.fromMap(Map<Object?, Object?> map) {
    return HyperIslandCapabilities(
      isXiaomi: map['isXiaomi'] as bool? ?? false,
      osVersionName: map['osVersionName'] as String? ?? '',
      hasHyperIsland: map['hasHyperIsland'] as bool? ?? false,
      focusProtocol: (map['focusProtocol'] as num?)?.toInt() ?? 0,
      sdkInt: (map['sdkInt'] as num?)?.toInt() ?? 0,
      supportsLiveUpdates: map['supportsLiveUpdates'] as bool? ?? false,
      canPostPromoted: map['canPostPromoted'] as bool? ?? false,
      notificationsEnabled: map['notificationsEnabled'] as bool? ?? false,
    );
  }
}

/// Detected SoC / CPU topology info used to tune on-device sherpa-onnx inference.
class DevicePerformanceInfo {
  const DevicePerformanceInfo({
    this.socManufacturer = '',
    this.socModel = '',
    this.platform = '',
    this.isQualcomm = false,
    this.totalCores = 0,
    this.performanceCores = 0,
    this.maxFreqMhz = 0,
    this.hasDotProd = false,
    this.hasI8mm = false,
    this.hasSme = false,
    this.sdkInt = 0,
    this.supportsNnapi = false,
    this.recommendedThreads = 4,
    this.recommendedProvider = 'cpu',
  });

  final String socManufacturer;
  final String socModel;
  final String platform;
  final bool isQualcomm;
  final int totalCores;
  final int performanceCores;
  final int maxFreqMhz;
  final bool hasDotProd;
  final bool hasI8mm;
  final bool hasSme;
  final int sdkInt;
  final bool supportsNnapi;
  final int recommendedThreads;
  final String recommendedProvider;

  /// Pure helper for recommending ORT thread count across big.LITTLE / Oryon SoCs.
  static int recommendThreads({
    required int totalCores,
    required int performanceCores,
    required int maxFreqMhz,
  }) {
    final safeTotal = totalCores > 0 ? totalCores : 4;
    final safePerf =
        performanceCores > 0 ? performanceCores : (safeTotal ~/ 2).clamp(2, 4);
    if (maxFreqMhz >= 2800 && safePerf >= 6) return 6;
    if (safePerf >= 4) return 4;
    return safePerf.clamp(2, 4);
  }

  List<String> get instructionBadges => [
        if (hasDotProd) 'DotProd',
        if (hasI8mm) 'I8MM',
        if (hasSme) 'SME',
      ];

  String get displayLabel {
    if (!kIsWeb && !Platform.isAndroid && totalCores == 0) {
      return 'iOS / Thiết bị cục bộ ($recommendedThreads luồng đề xuất)';
    }
    final chipPrefix = isQualcomm ? 'Qualcomm Snapdragon' : (socManufacturer.isNotEmpty ? socManufacturer : 'ARM64');
    final modelPart = socModel.isNotEmpty &&
            !socModel.toLowerCase().contains(chipPrefix.toLowerCase())
        ? ' $socModel'
        : (socModel.isNotEmpty && !isQualcomm ? ' $socModel' : '');
    final corePart = totalCores > 0
        ? ' • $totalCores nhân${performanceCores > 0 ? ' ($performanceCores hiệu năng)' : ''}'
        : '';
    final simdPart =
        instructionBadges.isNotEmpty ? ' • ${instructionBadges.join('+')}' : '';
    return '$chipPrefix$modelPart$corePart$simdPart';
  }

  factory DevicePerformanceInfo.fromMap(Map<Object?, Object?> map) {
    final total = (map['totalCores'] as num?)?.toInt() ?? 0;
    final perf = (map['performanceCores'] as num?)?.toInt() ?? 0;
    final freq = (map['maxFreqMhz'] as num?)?.toInt() ?? 0;
    final reportedRec = (map['recommendedThreads'] as num?)?.toInt() ?? 0;
    return DevicePerformanceInfo(
      socManufacturer: map['socManufacturer'] as String? ?? '',
      socModel: map['socModel'] as String? ?? '',
      platform: map['platform'] as String? ?? '',
      isQualcomm: map['isQualcomm'] as bool? ?? false,
      totalCores: total,
      performanceCores: perf,
      maxFreqMhz: freq,
      hasDotProd: map['hasDotProd'] as bool? ?? false,
      hasI8mm: map['hasI8mm'] as bool? ?? false,
      hasSme: map['hasSme'] as bool? ?? false,
      sdkInt: (map['sdkInt'] as num?)?.toInt() ?? 0,
      supportsNnapi: map['supportsNnapi'] as bool? ?? false,
      recommendedThreads: reportedRec > 0
          ? reportedRec.clamp(1, 8)
          : recommendThreads(
              totalCores: total,
              performanceCores: perf,
              maxFreqMhz: freq,
            ),
      recommendedProvider: map['recommendedProvider'] as String? ?? 'cpu',
    );
  }
}

/// Bridges Flutter recording state to Android 16/17 Promoted Ongoing
/// notifications (natively shown on Xiaomi HyperOS 4 Hyper Island) and
/// reads Android SoC topology info for on-device inference tuning.
class HyperIslandService {
  HyperIslandService({this.onStopRequested}) {
    if (_supported) {
      _channel.setMethodCallHandler(_handleNativeCall);
    }
  }

  static const MethodChannel _channel =
      MethodChannel('com.coherert.ameano/island');

  final VoidCallback? onStopRequested;
  DateTime _lastUpdateSent = DateTime.fromMillisecondsSinceEpoch(0);
  bool _active = false;

  bool get _supported => !kIsWeb && Platform.isAndroid;

  Future<void> _handleNativeCall(MethodCall call) async {
    if (call.method == 'onStopRequested') {
      onStopRequested?.call();
    }
  }

  Future<HyperIslandCapabilities> getCapabilities() async {
    if (!_supported) return const HyperIslandCapabilities();
    try {
      final map = await _channel.invokeMethod<Map<Object?, Object?>>(
        'getCapabilities',
      );
      if (map == null) return const HyperIslandCapabilities();
      return HyperIslandCapabilities.fromMap(map);
    } catch (_) {
      return const HyperIslandCapabilities();
    }
  }

  Future<DevicePerformanceInfo> getDeviceInfo() async {
    if (!_supported) return const DevicePerformanceInfo();
    try {
      final map = await _channel.invokeMethod<Map<Object?, Object?>>(
        'getDeviceInfo',
      );
      if (map == null) return const DevicePerformanceInfo();
      return DevicePerformanceInfo.fromMap(map);
    } catch (_) {
      return const DevicePerformanceInfo();
    }
  }

  Future<void> start({
    required DateTime startTime,
    required String chipText,
    required String title,
    required String preview,
  }) async {
    if (!_supported) return;
    _active = true;
    _lastUpdateSent = DateTime.now();
    try {
      await _channel.invokeMethod<bool>('start', {
        'startTimeMs': startTime.millisecondsSinceEpoch,
        'chipText': chipText,
        'title': title,
        'preview': preview,
      });
    } catch (_) {}
  }

  Future<void> update({
    required String chipText,
    required String title,
    required String preview,
    bool force = false,
  }) async {
    if (!_supported || !_active) return;
    final now = DateTime.now();
    if (!force && now.difference(_lastUpdateSent).inMilliseconds < 900) {
      return;
    }
    _lastUpdateSent = now;
    try {
      await _channel.invokeMethod<bool>('update', {
        'chipText': chipText,
        'title': title,
        'preview': preview,
      });
    } catch (_) {}
  }

  Future<void> finish({
    required String chipText,
    required String title,
    required String preview,
  }) async {
    if (!_supported) return;
    _active = false;
    try {
      await _channel.invokeMethod<bool>('finish', {
        'chipText': chipText,
        'title': title,
        'preview': preview,
      });
    } catch (_) {}
  }

  Future<void> stop() async {
    if (!_supported) return;
    _active = false;
    try {
      await _channel.invokeMethod<bool>('stop');
    } catch (_) {}
  }

  Future<void> openPromotionSettings() async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<bool>('openPromotionSettings');
    } catch (_) {}
  }

  Future<void> openAppNotificationSettings() async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<bool>('openAppNotificationSettings');
    } catch (_) {}
  }
}
