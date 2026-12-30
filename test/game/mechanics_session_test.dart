import 'dart:convert';
import 'dart:math';

import 'package:ball_sort_party/data/economy_config.dart';
import 'package:ball_sort_party/data/player_progress.dart';
import 'package:ball_sort_party/game/engine/failure_monitor.dart';
import 'package:ball_sort_party/game/engine/game_engine.dart';
import 'package:ball_sort_party/game/engine/mechanics.dart';
import 'package:ball_sort_party/game/engine/solution_proof.dart';
import 'package:ball_sort_party/game/levels/level.dart';
import 'package:ball_sort_party/game/levels/level_data.dart';
import 'package:ball_sort_party/game/levels/level_variant.dart';
import 'package:ball_sort_party/game/session/level_run.dart';
import 'package:ball_sort_party/game/session/level_session.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/mechanics_vectors.dart' show mechanicsLevels;
import '../data/persistence_test.dart' show MemoryStore;

/// The synthetic mechanics levels installed as levels 1..7 of a catalog, so
/// sessions, saves and rescues run through the real PlayerProgress paths.
LevelCatalog _mechanicsCatalog() => LevelCatalog([
  LevelPack(
    id: 'mechanics',
    bands: [LevelBand('Mekanik', 1, mechanicsLevels.length)],
    levels: [
      for (var i = 0; i < mechanicsLevels.length; i++)
        Level(
          number: i + 1,
          par: 20,
          layout: mechanicsLevels[i].layout,
          mechanics: mechanicsLevels[i].mechanics,
        ),
    ],
  ),
]);

void main() {
  late MemoryStore store;
  final now = DateTime(2026, 12, 30, 12);
  PlayerProgress open() => PlayerProgress.withStore(store, clock: () => now);
  Future<void> settle() => Future<void>.delayed(Duration.zero);
  Level level(int n) => kLevels[n - 1];
  const lock = 1, ice = 2, mystery = 3, lockIce = 6, all = 7;

  setUp(() {
    store = MemoryStore();
    LevelCatalog.debugOverride(_mechanicsCatalog());
  });
  tearDown(() => LevelCatalog.debugOverride(null));

  IceModifier iceOf(GameEngine e, int bottle) => e.state.modifiers[bottle]! as IceModifier;

  test('ice progress survives saving, closing the app and resuming', () async {
    final p = open();
    final s = LevelSession(level(ice), p);
    s.engine.move(4, 5);
    s.save();
    s.engine.move(5, 4);
    s.save();
    await settle();

    final resumed = LevelSession(level(ice), open());
    expect(resumed.engine.state.transfers, 2);
    expect(iceOf(resumed.engine, 2).remaining(resumed.engine.state), 1);
    expect(resumed.engine.state.isBlocked(2), isTrue);
    resumed.engine.move(4, 5);
    expect(resumed.engine.state.isBlocked(2), isFalse);
    expect(resumed.engine.move(0, 2), isNotNull);
    // Undo after resuming takes back exactly one transfer.
    resumed.undo();
    expect(resumed.engine.state.transfers, 3);
    expect(SolutionProof.replay(level(ice), resumed.engine.proof!)?.transfers, 3);
  });

  test('a revealed mystery ball stays revealed after undo, save and resume', () async {
    final p = open();
    final s = LevelSession(level(mystery), p);
    s.engine.move(0, 3);
    s.engine.move(0, 4);
    s.undo();
    expect(s.engine.state.isHidden(0, 1), isFalse);
    s.save();
    await settle();
    final json = jsonDecode(store.data.values.first) as Map<String, dynamic>;
    final saved = (json['runs'] as Map)['$mystery'] as Map;
    expect(saved['hidden'], [
      [0, 0],
      [1, 0],
      [2, 1],
    ]..sort((a, b) => '$a'.compareTo('$b')));

    final resumed = LevelSession(level(mystery), open());
    expect(resumed.engine.state.isHidden(0, 1), isFalse);
    expect(resumed.engine.state.isHidden(0, 0), isTrue);
    expect(resumed.engine.state.hidden, hasLength(3));
  });

  test('a saved run that claims a mystery ball moved is rejected as corrupt', () {
    final run = LevelRun.fromEngine(GameEngine(level(mystery).createState()), LevelStatus.playing);
    final json = run.toJson()..['hidden'] = [[4, 0]];
    expect(LevelRun.fromJson(json)!.isValidFor(level(mystery)), isFalse);
    final ok = run.toJson()..['moves'] = 1;
    expect(LevelRun.fromJson(ok)!.isValidFor(level(mystery)), isTrue);
  });

  test('an invalid move on a locked or frozen bottle costs no life and no move', () {
    final p = open();
    final lives = p.lives;
    final s = LevelSession(level(lock), p);
    s.engine.tap(0);
    expect(s.engine.tap(2), isA<MoveRejected>());
    final s2 = LevelSession(level(ice), p);
    expect(s2.engine.tap(3), isA<MoveRejected>());
    expect(s.engine.moveCount + s2.engine.moveCount, 0);
    expect(p.lives, lives);
    expect(p.runFor(lock), isNull);
  });

  test('coin rescue after a failure adds a plain bottle and keeps every mechanic state', () async {
    final p = open()..addCoins(1000);
    final s = LevelSession(level(all), p);
    s.engine.move(0, 7);
    final before = s.engine.state;
    s.fail(BoardStatus.deadlock);
    final coins = p.coins;
    expect(s.paidRescue(EconomyConfig.rescueWithCoinsPrice, s.engine.addExtraBottle, recoverAfter: true), PurchaseResult.success);
    expect(p.coins, coins - EconomyConfig.rescueWithCoinsPrice);
    final st = s.engine.state;
    expect(st.bottleCount, before.bottleCount + 1);
    expect(st.isBlocked(st.bottleCount - 1), isFalse);
    expect(st.transfers, before.transfers);
    expect(st.hidden, before.hidden);
    expect(st.isBlocked(4), before.isBlocked(4));
    expect(st.isBlocked(6), before.isBlocked(6));
    expect(s.isFailed, isFalse);
    await settle();
    final resumed = LevelSession(level(all), open());
    expect(resumed.engine.state.bottleCount, st.bottleCount);
    expect(resumed.engine.state.transfers, st.transfers);
    expect(SolutionProof.replay(level(all), resumed.engine.proof!)?.toLayout(), resumed.engine.state.toLayout());
    // A second rescue for the same failure is not charged again.
    expect(resumed.engine.canAddBottle, isFalse);
  });

  test('ad rescue uses the same board change and does not thaw or unlock anything', () {
    final s = LevelSession(level(lockIce), open());
    final st = s.engine.state;
    expect(s.engine.addExtraBottle(), isTrue); // what the rewarded ad grants
    expect(s.engine.state.transfers, st.transfers);
    expect(s.engine.state.isBlocked(3), isTrue);
    expect(s.engine.state.isBlocked(5), isTrue);
  });

  test('restart resets ice, locks and mystery balls to the level start', () {
    final p = open();
    final s = LevelSession(level(all), p);
    final start = level(all).createState();
    s.engine.move(0, 7);
    s.engine.move(1, 7);
    s.save();
    expect(s.restart(), RestartResult.restartedFree);
    expect(s.engine.state.transfers, 0);
    expect(s.engine.state.hidden, start.hidden);
    expect(s.engine.state.toLayout(), start.toLayout());
    expect(p.runFor(all), isNull);
  });

  test('a shuffle in a session keeps mechanics and the saved record valid', () async {
    final p = open();
    final s = LevelSession(level(lockIce), p);
    s.engine.move(0, 6);
    expect(s.engine.shuffle(Random(2)), isTrue);
    s.save();
    await settle();
    final resumed = LevelSession(level(lockIce), open());
    expect(resumed.engine.state.toLayout(), s.engine.state.toLayout());
    expect(resumed.engine.state.transfers, 1);
    expect(resumed.engine.state.bottles[5], s.engine.state.bottles[5]); // locked, untouched
    expect(resumed.engine.proof, s.engine.proof);
  });

  test('stars allow one extra move per mystery ball; other levels are unchanged', () {
    const plain = Level(number: 1, par: 10, layout: ['BBBF', 'FFFB', '']);
    const hidden = Level(
      number: 1,
      par: 10,
      layout: ['BFBS', 'FSFB', 'SBSF', '', ''],
      mechanics: LevelMechanics(hidden: [(0, 0), (1, 0)]),
    );
    expect([for (final m in [12, 13, 14, 18, 19]) plain.starsFor(m)], [3, 2, 2, 2, 1]);
    expect([for (final m in [14, 15, 20, 21]) hidden.starsFor(m)], [3, 2, 2, 1]);
  });

  test('levels with mechanics are never randomized for a new attempt', () {
    // Number 10 would normally get a shuffled variant (levels 6–50).
    final l = Level(number: 10, par: 20, layout: level(all).layout, mechanics: level(all).mechanics);
    for (var seed = 0; seed < 5; seed++) {
      expect(LevelVariantFactory.forNewAttempt(l, random: Random(seed)), same(l));
    }
    final sig = level(all).signature;
    expect(sig, contains('#'));
    expect(sig, endsWith(level(all).mechanics.encode()));
  });
}
