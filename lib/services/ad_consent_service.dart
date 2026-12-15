import 'dart:async';

import 'package:app_tracking_transparency/app_tracking_transparency.dart';
import 'package:flutter/foundation.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

/// UMP is the source of truth for whether ads may be requested. ATT is asked
/// only on iOS after UMP is settled; a denial never gets treated as consent.
class AdConsentService extends ChangeNotifier {
  bool _ready = false;
  bool _canRequestAds = false;
  bool _privacyOptionsRequired = false;

  bool get isReady => _ready;
  bool get canRequestAds => _canRequestAds;
  bool get privacyOptionsRequired => _privacyOptionsRequired;

  Future<void> initialize() async {
    final info = ConsentInformation.instance;
    final settled = Completer<void>();
    info.requestConsentInfoUpdate(
      ConsentRequestParameters(),
      () async {
        try {
          await ConsentForm.loadAndShowConsentFormIfRequired((_) {});
          _canRequestAds = await info.canRequestAds();
          _privacyOptionsRequired =
              await info.getPrivacyOptionsRequirementStatus() ==
              PrivacyOptionsRequirementStatus.required;
          // ATT is not a replacement for UMP. It is requested after UMP only
          // when the SDK is permitted to request ads.
          if (_canRequestAds && defaultTargetPlatform == TargetPlatform.iOS) {
            final status =
                await AppTrackingTransparency.trackingAuthorizationStatus;
            if (status == TrackingStatus.notDetermined) {
              await AppTrackingTransparency.requestTrackingAuthorization();
            }
          }
        } finally {
          _ready = true;
          notifyListeners();
          settled.complete();
        }
      },
      (_) {
        // A stored consent signal may still allow non-personalised ads. Do not
        // assume consent on error; ask the SDK for its explicit decision.
        info
            .canRequestAds()
            .then((value) {
              _canRequestAds = value;
              _ready = true;
              notifyListeners();
              settled.complete();
            })
            .catchError((_) {
              _ready = true;
              notifyListeners();
              settled.complete();
            });
      },
    );
    await settled.future;
  }

  Future<bool> showPrivacyOptions() async {
    if (!_privacyOptionsRequired) return false;
    final done = Completer<void>();
    await ConsentForm.showPrivacyOptionsForm((_) => done.complete());
    await done.future;
    _canRequestAds = await ConsentInformation.instance.canRequestAds();
    notifyListeners();
    return true;
  }
}
