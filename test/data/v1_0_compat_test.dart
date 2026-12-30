import 'dart:convert';
import 'dart:io';

import 'package:ball_sort_party/data/economy_config.dart';
import 'package:ball_sort_party/data/player_progress.dart';
import 'package:ball_sort_party/data/progress_store.dart';
import 'package:ball_sort_party/game/engine/solution_proof.dart';
import 'package:ball_sort_party/game/levels/level.dart';
import 'package:ball_sort_party/game/levels/level_data.dart';
import 'package:ball_sort_party/game/levels/level_variant.dart';
import 'package:ball_sort_party/game/session/level_run.dart';
import 'package:ball_sort_party/game/session/level_session.dart';
import 'package:flutter_test/flutter_test.dart';

import 'persistence_test.dart' show MemoryStore;

/// test/fixtures/v1_0_build5_save.json was WRITTEN BY THE 1.0 (Build 5) CODE
/// (tag v1.0.0-build5): 37 cleared levels, a daily reward, a gift, extra
/// coins, an unfinished level-38 attempt with an undo and a shuffle, and a
/// FAILED level-12 attempt whose life was already charged.
Map<String, dynamic> _v10Save() =>
    jsonDecode(File('test/fixtures/v1_0_build5_save.json').readAsStringSync()) as Map<String, dynamic>;

void main() {
  late MemoryStore store;
  // Five minutes after the 1.0 save was written (2026-12-20 18:00).
  var now = DateTime(2026, 12, 20, 18, 5);
  PlayerProgress open() => PlayerProgress.withStore(store, clock: () => now);

  setUp(() {
    now = DateTime(2026, 12, 20, 18, 5);
    store = MemoryStore()..data[SaveSchema.key] = jsonEncode(_v10Save());
  });

  group('a real 1.0 save loads in 1.1 without losing anything', () {
    test('stars, unlocks, coins, lives, items, gift and daily state are kept', () {
      final raw = _v10Save();
      expect(raw['schema'], SaveSchema.current);
      final p = open();
      expect(p.unlockedLevel, raw['unlocked']);
      expect(p.totalStars, (raw['stars'] as Map).values.fold<int>(0, (a, b) => a + (b as int)));
      for (final n in (raw['stars'] as Map).keys) {
        expect(p.starsAreCurrent(int.parse(n)), isTrue, reason: 'level $n keeps current-layout stars');
      }
      expect(p.coins, raw['coins']);
      expect(p.lives, raw['lives']);
      expect((p.shuffles, p.extraBottles, p.undos), (raw['shuffles'], raw['extraBottles'], raw['undos']));
      expect(p.canClaimDaily, isFalse); // already claimed in 1.0 today
      expect(p.canOpenGift, isFalse); // 48 h cooldown from the 1.0 gift
    });

    test('timers saved by 1.0 keep running: lives regenerate, daily and gift return', () {
      now = DateTime(2026, 12, 30, 12);
      final p = open();
      expect(p.lives, PlayerProgress.maxLives);
      expect(p.canClaimDaily, isTrue);
      expect(p.canOpenGift, isTrue);
      expect(p.coins, _v10Save()['coins']);
    });

    test('the unfinished attempt resumes exactly, with a record the server accepts', () {
      final raw = (_v10Save()['runs'] as Map)['38'] as Map;
      final s = LevelSession(kLevels[37], open());
      expect(s.status, LevelStatus.playing);
      expect(s.engine.state.toLayout(), raw['layout']);
      expect(s.engine.moveCount, raw['moves']);
      final start = LevelRun.fromJson(raw)!.startLayout;
      final attempt = start == null ? kLevels[37] : Level(number: 38, par: kLevels[37].par, layout: start);
      final end = SolutionProof.replay(attempt, s.engine.proof!);
      expect(end?.toLayout(), raw['layout']);
    });

    test('the FAILED attempt stays failed and its life is not charged twice', () {
      final p = open();
      final lives = p.lives;
      final s = LevelSession(kLevels[11], p);
      expect(s.isFailed, isTrue);
      expect(s.ensureFailedLifeCharged(), isTrue);
      expect(p.lives, lives);
    });

    test('first-clear rewards are not paid again for cleared levels', () {
      final p = open();
      expect(p.completeLevel(1, 3), 0);
      expect(p.completeLevel(37, 3), 0);
      expect(p.completeLevel(38, 3), EconomyConfig.levelReward(38, kLevels.length));
    });

    test('a 1.0 player who finished all 50 levels continues at 51', () {
      final raw = _v10Save()
        ..['unlocked'] = 51
        ..['stars'] = {for (var n = 1; n <= 50; n++) '$n': 3}
        ..['starSigs'] = {for (var n = 1; n <= 50; n++) '$n': kLevels[n - 1].signature};
      store.data[SaveSchema.key] = jsonEncode(raw);
      final p = open();
      expect(p.currentLevel, 51);
      expect(p.isUnlocked(51), isTrue);
      expect(p.totalStars, 150);
      expect(p.completeLevel(51, 3), EconomyConfig.levelRewardMax);
    });

    test('saving in 1.1 keeps the 1.0 fields and stays schema 4', () async {
      final p = open()..completeLevel(38, 2);
      await Future<void>.delayed(Duration.zero);
      final json = jsonDecode(store.data[SaveSchema.key]!) as Map<String, dynamic>;
      expect(json['schema'], 4);
      for (final key in _v10Save().keys) {
        expect(json.containsKey(key), isTrue, reason: key);
      }
      expect(p.isCleared(38), isTrue);
    });
  });

  group('levels 1–50 are exactly the 1.0 levels', () {
    final shipped = (jsonDecode(File('test/fixtures/v1_0_levels_1_50.json').readAsStringSync()) as Map)['levels'] as List;

    test('layout, par, signature and star thresholds are unchanged', () {
      expect(shipped, hasLength(50));
      for (final s in shipped.cast<Map>()) {
        final l = kLevels[(s['number'] as int) - 1];
        expect(l.layout, s['layout'], reason: 'level ${l.number}');
        expect(l.par, s['par'], reason: 'level ${l.number}');
        expect(l.mechanics.isEmpty, isTrue);
        expect(l.signature, (s['layout'] as List).join('|'));
        expect([for (var m = 0; m < 60; m += 5) l.starsFor(m)], [
          for (var m = 0; m < 60; m += 5)
            m <= l.par + 2
                ? 3
                : m <= (l.par * 1.5).ceil() + 3
                ? 2
                : 1,
        ]);
      }
    });

    test('randomized attempts of levels 6–50 still use the same balls and fill levels', () {
      LevelVariantFactory.resetForTests();
      for (final l in kLevels.take(50).skip(5)) {
        final v = LevelVariantFactory.forNewAttempt(l);
        expect([for (final b in v.layout) b.length], [for (final b in l.layout) b.length]);
        expect((v.layout.join().split('')..sort()).join(), (l.layout.join().split('')..sort()).join());
        expect(v.sourceSignature ?? l.signature, l.signature);
      }
    });
  });
}

