import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('app-ads.txt stays the exact AdMob seller declaration', () {
    final ads = File('hosting/app-ads.txt').readAsStringSync();
    expect(
      ads,
      'google.com, pub-6834002812730182, DIRECT, f08c47fec0942fa0\n',
    );
  });

  test('landing page links only to the prepared public pages', () {
    final home = File('hosting/index.html').readAsStringSync();
    expect(home, contains('href="/privacy"'));
    expect(home, contains('href="/support"'));
    expect(File('hosting/privacy/index.html').existsSync(), isTrue);
    expect(File('hosting/support/index.html').existsSync(), isTrue);
  });

  test('privacy/support drafts do not publish fake contact details', () {
    final privacy = File('hosting/privacy/index.html').readAsStringSync();
    final support = File('hosting/support/index.html').readAsStringSync();
    for (final page in [privacy, support]) {
      expect(page, isNot(contains('mailto:')));
      expect(page, isNot(contains('@example.')));
      expect(page, isNot(contains('TODO')));
    }
    expect(privacy, contains('Google Gizlilik Politikası'));
    expect(privacy, contains('Apple Gizlilik Politikası'));
    expect(support, contains('Gerçek destek e-postası'));
  });
}
