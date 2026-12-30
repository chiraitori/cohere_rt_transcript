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

/// Bridges Flutter recording state to Android 16/17 Promoted Ongoing
/// notifications (natively shown on Xiaomi HyperOS 4 Hyper Island).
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
