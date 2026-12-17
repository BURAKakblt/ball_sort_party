import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('app-ads.txt stays the exact AdMob seller declaration', () {
    final ads = File('hosting/app-ads.txt').readAsStringSync();
    expect(ads, 'google.com, pub-6834002812730182, DIRECT, f08c47fec0942fa0\n');
  });

  test('landing page links only to the prepared public pages', () {
    final home = File('hosting/index.html').readAsStringSync();
    expect(home, contains('href="/privacy"'));
    expect(home, contains('href="/support"'));
    expect(File('hosting/privacy/index.html').existsSync(), isTrue);
    expect(File('hosting/support/index.html').existsSync(), isTrue);
  });

  test('privacy/support pages publish only the official support address', () {
    final privacy = File('hosting/privacy/index.html').readAsStringSync();
    final support = File('hosting/support/index.html').readAsStringSync();
    final home = File('hosting/index.html').readAsStringSync();
    for (final page in [home, privacy, support]) {
      expect(page, contains('mailto:ballsortparty.destek@gmail.com'));
      expect(page, isNot(contains('@example.')));
      expect(page, isNot(contains('TODO')));
    }
    expect(privacy, contains('Google Gizlilik Politikası'));
    expect(privacy, contains('Apple Gizlilik Politikası'));
    expect(support, contains('Resmî destek'));
    expect(
      privacy,
      contains('izole bir test hesabında başarıyla doğrulanmıştır'),
    );
    expect(support, contains('izole bir test hesabında doğrulanmıştır'));
    expect(home, isNot(contains('Gizlilik politikası yakında')));
    expect(home, isNot(contains('henüz yayınlanmadı')));
  });
}
