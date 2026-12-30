// The real game screen with 6–9 bottles (and 10 with the extra bottle) and
// all three mechanics, on the supported phone and iPad sizes: bottles,
// padlocks and ice badges stay inside the board, never under the HUD or the
// power-up bar, and balls stay a playable size.
import 'dart:math' as math;

import 'package:ball_sort_party/app.dart';
import 'package:ball_sort_party/data/player_progress.dart';
import 'package:ball_sort_party/game/engine/ball_type.dart';
import 'package:ball_sort_party/game/engine/mechanics.dart';
import 'package:ball_sort_party/game/flame/ball_sort_game.dart';
import 'package:ball_sort_party/game/levels/level.dart';
import 'package:ball_sort_party/game/levels/level_data.dart';
import 'package:ball_sort_party/screens/game/game_screen.dart';
import 'package:flame/game.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// [bottles] bottles: bottles − 2 types of 4 balls, two empty bottles,
/// mystery balls, a lock and an ice bottle.
Level mechanicsLevel(int bottles) {
  final types = BallType.values.take(bottles - 2).toList();
  final balls = [for (final t in types) for (var i = 0; i < 4; i++) t]..shuffle(math.Random(bottles));
  final layout = [
    for (var b = 0; b < bottles - 2; b++) balls.sublist(b * 4, b * 4 + 4).map((t) => t.code).join(),
    '',
    '',
  ];
  final key = types.last;
  final locked = [for (var b = 2; b < bottles - 2; b++) b].firstWhere((b) => !layout[b].contains(key.code));
  return Level(
    number: 1,
    par: 40,
    layout: layout,
    mechanics: LevelMechanics(
      hidden: const [(0, 0), (0, 1), (1, 0)],
      modifiers: {locked: LockModifier(key), bottles - 1: const IceModifier(3)},
    ),
  );
}

const sizes = {
  'iPhone SE': Size(375, 667),
  'iPhone 13': Size(390, 844),
  'iPhone 17 Pro Max': Size(440, 956),
  'iPad 11': Size(834, 1194),
  'iPad 13': Size(1032, 1376),
};

// Safe-area insets of those devices (status bar / home indicator).
const insets = {
  'iPhone SE': EdgeInsets.only(top: 20),
  'iPhone 13': EdgeInsets.only(top: 47, bottom: 34),
  'iPhone 17 Pro Max': EdgeInsets.only(top: 62, bottom: 34),
  'iPad 11': EdgeInsets.only(top: 24, bottom: 20),
  'iPad 13': EdgeInsets.only(top: 24, bottom: 20),
};

Finder _private(String name) => find.byWidgetPredicate((w) => w.runtimeType.toString() == name);

void main() {
  tearDown(() => LevelCatalog.debugOverride(null));

  test('the synthetic boards are valid levels', () {
    for (final n in [8, 9]) {
      final level = mechanicsLevel(n);
      expect(level.mechanics.validate(level.layout), isEmpty, reason: '$n bottles');
    }
  });

  for (final device in sizes.keys) {
    for (final (bottles, withExtra) in const [(6, false), (7, false), (8, false), (9, false), (9, true)]) {
      testWidgets('$device, $bottles bottles${withExtra ? ' + extra = 10' : ''}: board fits between HUD and power-ups', (
        tester,
      ) async {
        final size = sizes[device]!;
        tester.view.devicePixelRatio = 3;
        tester.view.physicalSize = size * 3;
        tester.view.padding = FakeViewPadding(
          top: insets[device]!.top * 3,
          bottom: insets[device]!.bottom * 3,
        );
        addTearDown(tester.view.reset);
        final level = bottles <= 7
            ? () {
                // Real catalog boards, with mechanics added.
                final base = kLevels.lastWhere((l) => l.layout.length == bottles);
                final empty = base.layout.lastIndexOf('');
                return Level(
                  number: 1,
                  par: base.par,
                  layout: base.layout,
                  mechanics: LevelMechanics(hidden: const [(0, 0), (1, 0)], modifiers: {empty: const IceModifier(3)}),
                );
              }()
            : mechanicsLevel(bottles);
        LevelCatalog.debugOverride(
          LevelCatalog([
            LevelPack(id: 'fit', bands: [const LevelBand('Fit', 1, 1)], levels: [level]),
          ]),
        );
        SharedPreferences.setMockInitialValues({});
        final p = await PlayerProgress.load();
        for (final kind in ['mystery', 'ice', 'lock']) {
          p.markTutorialSeen(kind);
        }
        await tester.pumpWidget(AppScope(progress: p, child: MaterialApp(home: GameScreen(level: level))));
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        final game = tester.widget<GameWidget<BallSortGame>>(find.byType(GameWidget<BallSortGame>)).game!;
        if (withExtra) {
          expect(game.addExtraBottle(), isTrue);
          for (var i = 0; i < 12; i++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
        }
        final st = game.engine.state;
        expect(st.bottleCount, bottles + (withExtra ? 1 : 0));

        final board = tester.getRect(find.byType(GameWidget<BallSortGame>));
        final hud = tester.getRect(_private('_Hud'));
        final bar = tester.getRect(_private('_PowerUpBar'));
        expect(board.top, greaterThanOrEqualTo(hud.bottom - 0.5));
        expect(board.bottom, lessThanOrEqualTo(bar.top + 0.5));
        final d = game.ballDiameter;
        for (var i = 0; i < st.bottleCount; i++) {
          final r = game.bottleRect(i).shift(board.topLeft);
          // Room above for the padlock shackle and ice badge.
          expect(r.top - d * 0.3, greaterThanOrEqualTo(board.top), reason: 'bottle $i top');
          expect(r.bottom + d * 0.2, lessThanOrEqualTo(bar.top), reason: 'bottle $i bottom');
          expect(r.left, greaterThanOrEqualTo(0));
          expect(r.right, lessThanOrEqualTo(size.width));
          for (var k = 0; k < st.bottles[i].length; k++) {
            final ball = game.ballAt(i, k);
            expect(ball.position.y + d / 2, lessThanOrEqualTo(game.bottleRect(i).bottom + 0.01));
          }
        }
        // Playable: never below the crowded size the ball art is checked at
        // (mechanics_golden_test: all balls distinguishable at 22 px).
        expect(d, greaterThanOrEqualTo(22), reason: 'ball diameter');
        // ignore: avoid_print
        print('$device ${st.bottleCount} bottles: ball ${d.toStringAsFixed(1)} px, board ${board.size}');
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 1));
      });
    }
  }
}
