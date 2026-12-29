import 'dart:convert';

import 'package:ball_sort_party/cloud/cloud_models.dart';
import 'package:ball_sort_party/cloud/progress_merge.dart';
import 'package:ball_sort_party/data/economy_config.dart';
import 'package:ball_sort_party/data/player_progress.dart';
import 'package:ball_sort_party/game/levels/level.dart';
import 'package:ball_sort_party/game/levels/level_data.dart';
import 'package:ball_sort_party/game/session/level_run.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/synthetic_catalog.dart';
import 'persistence_test.dart' show MemoryStore;

/// Content updates append level packs. These tests install synthetic
/// catalogs (250 and 1000 levels) to prove that saves, unlocks, rewards and
/// cloud progress survive the jump without any code change.
void main() {
  late MemoryStore store;
  final now = DateTime(2026, 12, 30, 12);
  PlayerProgress open() => PlayerProgress.withStore(store, clock: () => now);
  Future<void> settle() => Future<void>.delayed(Duration.zero);

  setUp(() => store = MemoryStore());
  tearDown(() => LevelCatalog.debugOverride(null));

  /// A player who cleared every level of the current catalog.
  Future<int> finishCampaign() async {
    final p = open();
    var coins = 0;
    for (var n = 1; n <= kLevels.length; n++) {
      coins += p.completeLevel(n, n.isEven ? 3 : 2);
    }
    await settle();
    return coins;
  }

  group('the catalog is the single source of the level count', () {
    test('published packs are contiguous and cover every level with bands', () {
      final c = LevelCatalog.instance;
      expect(c.count, kLevels.length);
      expect(c.packs.first.first, 1);
      for (var i = 1; i < c.packs.length; i++) {
        expect(c.packs[i].first, c.packs[i - 1].last + 1);
      }
      expect([for (final b in c.bands) for (var n = b.first; n <= b.last; n++) n], [
        for (final l in c.levels) l.number,
      ]);
    });

    test('a catalog with gaps or uncovered levels is rejected', () {
      const a = Level(number: 1, par: 3, layout: ['BBBF', 'FFFB', '']);
      const b = Level(number: 3, par: 3, layout: ['BBBF', 'FFFB', '']);
      expect(
        () => LevelCatalog([
          const LevelPack(id: 'x', bands: [LevelBand('x', 1, 2)], levels: [a, b]),
        ]),
        throwsStateError,
      );
      expect(
        () => LevelCatalog([
          const LevelPack(id: 'x', bands: [LevelBand('x', 1, 2)], levels: [a]),
        ]),
        throwsStateError,
      );
    });

    test('the campaign rhythm marks group finales, milestones and breathers', () {
      expect([for (var n = 1; n <= 30; n++) if (LevelRhythm.isGroupFinale(n)) n], [10, 20, 30]);
      expect([for (var n = 1; n <= 1000; n++) if (LevelRhythm.isMilestone(n)) n].length, 20);
      expect(LevelRhythm.isBreather(206), isTrue);
    });

    test('the band of a level beyond the shipped bands is the last band', () {
      LevelCatalog.debugOverride(syntheticCatalog(1000));
      expect(LevelBand.of(1000).last, 1000);
      expect(LevelBand.of(201).first, 201);
      expect(LevelBand.values.length, 8 + 16);
    });
  });

  for (final target in [250, 1000]) {
    group('200 → $target levels', () {
      test('a player who finished 200 continues at 201 with stars, coins and items intact', () async {
        await finishCampaign();
        final before = open();
        expect(before.unlockedLevel, 201);
        expect(before.currentLevel, 200); // nothing new yet
        final stars = before.totalStars, coins = before.coins;
        final items = (before.shuffles, before.extraBottles, before.undos, before.lives);

        LevelCatalog.debugOverride(syntheticCatalog(target));
        final after = open();
        expect(after.levelCount, target);
        expect(after.currentLevel, 201);
        expect(after.isUnlocked(201), isTrue);
        expect(after.isUnlocked(202), isFalse);
        expect(after.totalStars, stars);
        expect(after.coins, coins);
        expect((after.shuffles, after.extraBottles, after.undos, after.lives), items);
        for (var n = 1; n <= 200; n++) {
          expect(after.isCleared(n), isTrue, reason: 'level $n');
          expect(after.starsAreCurrent(n), isTrue, reason: 'level $n');
        }
      });

      test('rewards are paid once: replays pay nothing, new levels pay 50 once', () async {
        await finishCampaign();
        LevelCatalog.debugOverride(syntheticCatalog(target));
        final p = open();
        expect(p.completeLevel(200, 3), 0);
        expect(p.completeLevel(1, 3), 0);
        expect(p.completeLevel(201, 3), EconomyConfig.levelRewardMax);
        expect(p.completeLevel(201, 3), 0);
        await settle();
        expect(open().completeLevel(201, 1), 0);
        expect(open().currentLevel, 202);
      });

      test('the last level of the new catalog never unlocks past the end', () async {
        LevelCatalog.debugOverride(syntheticCatalog(target));
        final p = open();
        for (var n = 1; n <= target; n++) {
          p.completeLevel(n, 1);
        }
        expect(p.unlockedLevel, target + 1);
        expect(p.currentLevel, target);
        await settle();
        expect(open().unlockedLevel, target + 1);
      });

      test('an attempt saved in the last published level resumes after the update', () async {
        final p = open();
        for (var n = 1; n < 200; n++) {
          p.completeLevel(n, 3);
        }
        final level = kLevels[199];
        final engine = level.createState();
        expect(engine.bottleCount, greaterThan(0));
        p.saveRun(
          200,
          LevelRun(
            status: LevelStatus.playing,
            layout: level.layout,
            history: const [],
            moveCount: 0,
            extraBottlesAdded: 0,
            levelSig: LevelRun.signatureOf(level.layout),
          ),
        );
        await settle();
        LevelCatalog.debugOverride(syntheticCatalog(target));
        expect(open().runFor(200), isNotNull);
      });
    });
  }

  group('cloud progress across app versions', () {
    test('an older app keeps unknown future levels verbatim and never lowers the unlock marker', () {
      // Written by a newer app with 250 levels.
      final newer = {
        'schema': 1,
        'unlockedLevel': 231,
        'levels': {
          '1': {'stars': 3, 'sig': LevelRun.signatureOf(kLevels[0].layout)},
          '230': {'stars': 2, 'sig': 'future-layout', 'at': 5, 'futureField': true},
        },
        'runs': {
          '231': {'status': 'playing', 'unknownMechanic': 'kept'},
        },
        'runDeletes': {'229': 77},
      };
      final remote = CloudProgress.fromJson(newer, levelCount: 200);
      expect(remote.unlockedLevel, 231);
      expect(remote.levels.keys, [1]);
      final local = open().exportCloudProgress();
      final merged = ProgressMerge(PlayerProgress.currentLevelSigs).merge(local, remote);
      final written = jsonDecode(jsonEncode(merged.toJson())) as Map<String, dynamic>;
      expect(written['unlockedLevel'], 231);
      expect((written['levels'] as Map)['230'], (newer['levels'] as Map)['230']);
      expect((written['runs'] as Map)['231'], (newer['runs'] as Map)['231']);
      expect((written['runDeletes'] as Map)['229'], 77);

      // The older device itself stays inside its own catalog.
      final p = open()..applyCloudProgress(remote);
      expect(p.unlockedLevel, 201);
      expect(p.isCleared(1), isTrue);
    });

    test('foreign entries merge commutatively', () {
      final a = CloudProgress.fromJson({
        'levels': {'300': {'stars': 1, 'sig': 'a'}},
      }, levelCount: 200);
      final b = CloudProgress.fromJson({
        'levels': {
          '300': {'stars': 3, 'sig': 'b'},
          '301': {'stars': 2, 'sig': 'c'},
        },
      }, levelCount: 200);
      const merge = ProgressMerge({});
      expect(jsonEncode(merge.merge(a, b).toJson()), jsonEncode(merge.merge(b, a).toJson()));
      expect((merge.merge(a, b).toJson()['levels'] as Map).keys, containsAll(['300', '301']));
    });

    test('garbage ids are still rejected', () {
      final junk = CloudProgress.fromJson({
        'unlockedLevel': 10000000,
        'levels': {
          '0': {'stars': 3, 'sig': 'x'},
          '-4': {'stars': 3, 'sig': 'x'},
          '007': {'stars': 3, 'sig': 'x'},
          '${CloudProgress.maxLevelId + 1}': {'stars': 3, 'sig': 'x'},
        },
      }, levelCount: 200);
      expect(junk.levels, isEmpty);
      expect(junk.foreign, isEmpty);
      expect(junk.unlockedLevel, CloudProgress.maxLevelId + 1);
    });
  });
}
