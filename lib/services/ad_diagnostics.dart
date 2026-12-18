import 'package:flutter/foundation.dart';

import '../build_identity.dart';

/// One ad load outcome as reported by the SDK. Only public, non-identifying
/// fields: no user ID, advertising ID, token or request payload.
class AdLoadEvent {
  const AdLoadEvent.loaded(this.at)
    : code = null,
      domain = null,
      message = null;
  const AdLoadEvent.failed(this.at, this.code, this.domain, this.message);

  final DateTime at;
  final int? code;
  final String? domain;
  final String? message;

  bool get ok => code == null && message == null;

  @override
  String toString() {
    final time =
        '${at.hour.toString().padLeft(2, '0')}:'
        '${at.minute.toString().padLeft(2, '0')}:'
        '${at.second.toString().padLeft(2, '0')}';
    return ok ? 'yüklendi $time' : 'hata $code ($domain) $time — $message';
  }
}

class AdShowEvent {
  const AdShowEvent(
    this.at,
    this.event, {
    this.state = 'ready',
    this.elapsed,
    this.code,
    this.domain,
    this.message,
  });

  final DateTime at;
  final String event;
  final String state;
  final Duration? elapsed;
  final int? code;
  final String? domain;
  final String? message;

  @override
  String toString() {
    final time =
        '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}:${at.second.toString().padLeft(2, '0')}';
    final elapsedText = elapsed == null ? '' : ' +${elapsed!.inMilliseconds}ms';
    final errorText = code == null && domain == null && message == null
        ? ''
        : ' [$code $domain ${message ?? ''}]';
    return '$event [$state] $time$elapsedText$errorText';
  }
}

/// Ad pipeline state for the isolated test app's diagnostics card and its
/// device log. Normal builds keep the values in memory and never print.
class AdDiagnostics extends ChangeNotifier {
  String environment = '-';
  bool adsDisabled = false;
  bool? consentReady;
  bool? canRequestAds;
  bool? privacyOptionsRequired;
  String initResult = 'başlatılmadı';
  AdLoadEvent? banner;
  final Map<String, AdLoadEvent> rewarded = {};
  final Map<String, AdShowEvent> rewardedShows = {};
  final Map<String, List<AdShowEvent>> rewardedHistory = {};

  /// Device-log output is limited to non-release builds and the isolated test
  /// app, whose build is compile-time gated by [BuildIdentity].
  static bool get logEnabled =>
      !kReleaseMode || BuildIdentity.isIsolatedTestApp;

  void update(String event, void Function() change) {
    change();
    if (logEnabled) debugPrint('[ads] $event');
    notifyListeners();
  }
}
