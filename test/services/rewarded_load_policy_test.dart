import 'package:ball_sort_party/services/ad_config.dart';
import 'package:ball_sort_party/services/rewarded_ad_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('same rewarded unit IDs are serialized for iOS sample ads', () {
    expect(
      shouldSerializeRewardedLoads([
        AdConfig.iosSampleRewarded,
        AdConfig.iosSampleRewarded,
        AdConfig.iosSampleRewarded,
      ]),
      isTrue,
    );
  });

  test('distinct production unit IDs can preload in parallel', () {
    expect(
      shouldSerializeRewardedLoads([
        'ca-app-pub-6834002812730182/1238054181',
        'ca-app-pub-6834002812730182/7230736565',
      ]),
      isFalse,
    );
  });
}
