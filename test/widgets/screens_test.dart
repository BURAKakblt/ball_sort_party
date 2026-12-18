import 'package:ball_sort_party/app.dart';
import 'package:ball_sort_party/data/player_progress.dart';
import 'package:ball_sort_party/game/levels/level_data.dart';
import 'package:ball_sort_party/game/engine/failure_monitor.dart';
import 'package:ball_sort_party/screens/game/game_screen.dart';
import 'package:ball_sort_party/screens/game/launch.dart';
import 'package:ball_sort_party/screens/game/level_complete_overlay.dart';
import 'package:ball_sort_party/screens/game/rescue_overlay.dart';
import 'package:ball_sort_party/screens/game/out_of_lives_screen.dart';
import 'package:ball_sort_party/screens/settings/settings_screen.dart';
import 'package:ball_sort_party/screens/home/home_tab.dart';
import 'package:ball_sort_party/services/rewarded_ad_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Screen sizes: iPhone SE (1st gen) and a large phone.
const _sizes = [Size(320, 568), Size(430, 932)];

Future<PlayerProgress> _progress() async {
  SharedPreferences.setMockInitialValues({});
  return PlayerProgress.load();
}

Future<void> _pump(
  WidgetTester tester,
  Size size,
  Widget home,
  PlayerProgress p,
) async {
  tester.view.physicalSize = size * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    AppScope(
      progress: p,
      child: MaterialApp(home: home),
    ),
  );
  await tester.pump(const Duration(milliseconds: 600));
}

class _MutableAds extends RewardedAdService {
  bool ready = false;

  @override
  bool isReady(AdPlacement placement) => ready;

  @override
  String disabledReason(AdPlacement placement) =>
      ready ? '' : 'REKLAM YÜKLENİYOR';

  @override
  Future<AdResult> show(AdPlacement placement) async => AdResult.completed;
}

void main() {
  for (final size in _sizes) {
    final tag = '${size.width.toInt()}x${size.height.toInt()}';

    testWidgets('main shell and all tabs render without overflow @$tag', (
      tester,
    ) async {
      final p = await _progress();
      tester.view.physicalSize = size * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(BallSortPartyApp(progress: p));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('OYNA'), findsOneWidget);

      for (final tab in ['Mağaza', 'Seviyeler', 'Ana Sayfa']) {
        await tester.tap(find.text(tab).last);
        await tester.pump(const Duration(milliseconds: 400));
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('game screen renders @$tag', (tester) async {
      final p = await _progress();
      await _pump(tester, size, GameScreen(level: kLevels.last), p);
      expect(find.text('BÖLÜM ${kLevels.last.number}'), findsOneWidget);
      expect(find.text('Geri Al'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('settings and out-of-lives render @$tag', (tester) async {
      final p = await _progress();
      for (var i = 0; i < PlayerProgress.maxLives; i++) {
        p.loseLife();
      }
      await _pump(tester, size, const OutOfLivesScreen(), p);
      expect(find.text('CANIN BİTTİ!'), findsOneWidget);
      await _pump(tester, size, const SettingsScreen(), p);
      expect(find.text('Ayarlar'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('daily reward can be claimed from the home tab', (tester) async {
    final p = await _progress();
    tester.view.physicalSize = const Size(430, 932) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(BallSortPartyApp(progress: p));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('AL'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('GÜNLÜK ÖDÜL!'), findsOneWidget);
    expect(p.coins, PlayerProgress.startingCoins + 50);
  });

  testWidgets(
    'home rewarded button follows the same service after a late ad load',
    (tester) async {
      final p = await _progress();
      final ads = _MutableAds();
      tester.view.physicalSize = const Size(430, 932) * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        AppScope(
          progress: p,
          ads: ads,
          child: const MaterialApp(home: Scaffold(body: HomeTab())),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('REKLAM YÜKLENİYOR'), findsOneWidget);

      ads.ready = true;
      ads.notifyListeners();
      await tester.pump();
      expect(find.text('REKLAM YÜKLENİYOR'), findsNothing);
      expect(find.text('REKLAM İZLE  +50 ALTIN'), findsOneWidget);
    },
  );

  testWidgets('a level starts with every nonzero life count', (tester) async {
    final p = await _progress();
    for (var lives = PlayerProgress.maxLives; lives >= 1; lives--) {
      while (p.lives > lives) {
        expect(p.loseLife(), isTrue);
      }
      expect(p.canStartLevel(1), isTrue, reason: '$lives/5 must start');
    }
    while (p.lives > 0) {
      expect(p.loseLife(), isTrue);
    }
    expect(p.canStartLevel(1), isFalse, reason: '0/5 must block a new start');
  });

  testWidgets('the two-life route opens the game instead of the empty screen', (
    tester,
  ) async {
    final p = await _progress();
    for (var i = 0; i < 3; i++) {
      p.loseLife();
    }
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      AppScope(
        progress: p,
        child: MaterialApp(
          navigatorKey: nav,
          home: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => startLevel(context, 1),
              child: const Text('start'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('start'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(GameScreen, skipOffstage: false), findsOneWidget);
    expect(find.byType(OutOfLivesScreen, skipOffstage: false), findsNothing);
  });

  testWidgets('settings switches change and persist audio preferences', (
    tester,
  ) async {
    final p = await _progress();
    await _pump(tester, const Size(430, 932), const SettingsScreen(), p);
    expect(find.text('Arka Plan Müziği'), findsOneWidget);
    expect(find.byType(Slider), findsNWidgets(2));
    await tester.tap(find.byType(Switch).at(0)); // music
    await tester.tap(find.byType(Switch).at(1)); // effects
    await tester.pump();
    expect(p.musicOn, isFalse);
    expect(p.soundOn, isFalse);
    final reloaded = await PlayerProgress.load();
    expect(reloaded.musicOn, isFalse);
    expect(reloaded.soundOn, isFalse);
  });

  testWidgets('unavailable extra-life ad is not presented as coming soon', (
    tester,
  ) async {
    final p = await _progress();
    p.loseLife();
    await _pump(tester, const Size(430, 932), const OutOfLivesScreen(), p);
    expect(find.text('YAKINDA'), findsNothing);
    expect(find.text('REKLAM ŞU AN HAZIR DEĞİL'), findsOneWidget);
  });

  testWidgets('tutorial, rescue and win overlays fit a 320x568 screen', (
    tester,
  ) async {
    final p = await _progress();
    await _pump(
      tester,
      const Size(320, 568),
      GameScreen(level: kLevels.first),
      p,
    );
    expect(find.textContaining('futbol topu'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await _pump(
      tester,
      const Size(320, 568),
      Scaffold(
        body: RescueOverlay(
          status: BoardStatus.unsolvable,
          canAddBottle: true,
          adReady: false,
          onCoinRescue: () {},
          onAdRescue: () {},
          onRetry: () {},
          onOutOfLives: () {},
          onHome: () {},
        ),
      ),
      p,
    );
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('ÇÖZÜM KALMADI!'), findsOneWidget);
    expect(find.text('YAKINDA'), findsNothing);
    expect(find.text('REKLAM ŞU AN HAZIR DEĞİL'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await _pump(
      tester,
      const Size(320, 568),
      Scaffold(
        body: LevelCompleteOverlay(
          level: kLevels.last,
          stars: 3,
          coins: 50,
          moves: 15,
          onReplay: () {},
        ),
      ),
      p,
    );
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('TEBRİKLER!'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
