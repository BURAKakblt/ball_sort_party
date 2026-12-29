import 'dart:async';

import 'package:app_tracking_transparency/app_tracking_transparency.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

class AdConsentService extends ChangeNotifier {
  bool _ready = false;
  bool _canRequestAds = false;
  bool _privacyOptionsRequired = false;
  Future<void>? _pending;
  bool _disposed = false;
  Completer<void>? _resumeWait;

  bool get isReady => _ready;
  bool get canRequestAds => _canRequestAds;
  bool get privacyOptionsRequired => _privacyOptionsRequired;

  @override
  void dispose() {
    _disposed = true;
    final wait = _resumeWait;
    if (wait != null && !wait.isCompleted) wait.complete();
    super.dispose();
  }

  Future<void> initialize() =>
      _pending ??= _initialize().whenComplete(() {
        _pending = null;
      });

  Future<void> _foreground() async {
    final binding = WidgetsBinding.instance;
    while (!_disposed) {
      if (binding.lifecycleState == AppLifecycleState.resumed) {
        await binding.endOfFrame;
        if (binding.lifecycleState == AppLifecycleState.resumed) return;
      } else {
        final resumed = Completer<void>();
        _resumeWait = resumed;
        final listener = AppLifecycleListener(onResume: () {
          if (!resumed.isCompleted) resumed.complete();
        });
        try {
          await resumed.future;
        } finally {
          _resumeWait = null;
          listener.dispose();
        }
      }
    }
  }

  @visibleForTesting
  Future<bool> resolveTracking({
    required Future<TrackingStatus> Function() read,
    required Future<TrackingStatus> Function() request,
  }) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      await _foreground();
      if (_disposed) return false;
      final status = await read();
      if (kDebugMode) debugPrint('[ATT] before: $status');
      if (status != TrackingStatus.notDetermined) return true;
      await _foreground();
      if (_disposed) return false;
      final result = await request();
      if (kDebugMode) debugPrint('[ATT] after: $result');
      if (result != TrackingStatus.notDetermined) return true;
      if (attempt == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    }
    return false;
  }

  Future<void> _initialize() async {
    _ready = false;
    _canRequestAds = false;
    try {
      // A resolved ATT decision (including denial) is not UMP consent.
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
        final resolved = await resolveTracking(
          read: () => AppTrackingTransparency.trackingAuthorizationStatus,
          request: () => AppTrackingTransparency.requestTrackingAuthorization(),
        );
        if (!resolved || _disposed) return;
        await _foreground();
      }
      if (_disposed) return;
      final info = ConsentInformation.instance;
      final update = Completer<bool>();
      info.requestConsentInfoUpdate(
        ConsentRequestParameters(),
        () => update.complete(true),
        (_) => update.complete(false),
      );
      final updated = await update.future;
      if (updated && !_disposed) {
        final dismissed = Completer<void>();
        await ConsentForm.loadAndShowConsentFormIfRequired((_) {
          if (!dismissed.isCompleted) dismissed.complete();
        });
        await dismissed.future;
      }
      if (_disposed) return;
      _privacyOptionsRequired =
          await info.getPrivacyOptionsRequirementStatus() ==
          PrivacyOptionsRequirementStatus.required;
      _canRequestAds = await info.canRequestAds();
    } catch (error) {
      _canRequestAds = false;
      if (kDebugMode) debugPrint('[consent] ${error.runtimeType}');
    } finally {
      _ready = true;
      if (!_disposed) notifyListeners();
    }
  }

  Future<bool> showPrivacyOptions() async {
    if (_disposed || !_ready || !_privacyOptionsRequired) return false;
    final done = Completer<void>();
    await ConsentForm.showPrivacyOptionsForm((_) => done.complete());
    await done.future;
    _canRequestAds = await ConsentInformation.instance.canRequestAds();
    if (!_disposed) notifyListeners();
    return true;
  }
}
