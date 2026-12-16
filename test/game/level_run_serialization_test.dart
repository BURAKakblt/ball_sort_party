import 'package:flutter_test/flutter_test.dart';

import 'package:ball_sort_party/game/engine/game_state.dart';
import 'package:ball_sort_party/game/session/level_run.dart';

void main() {
  test('serializes history without nested arrays for Firestore', () {
    const run = LevelRun(
      status: LevelStatus.playing,
      layout: ['A', ''],
      history: [Move(0, 1)],
      moveCount: 1,
      extraBottlesAdded: 0,
    );

    final json = run.toJson();
    expect(json['history'], [
      {'from': 0, 'to': 1},
    ]);
    final decoded = LevelRun.fromJson(json);
    expect(decoded?.history, [const Move(0, 1)]);
    expect(decoded?.layout, run.layout);
    expect(decoded?.moveCount, run.moveCount);
  });

  test('reads legacy nested-array history from existing local saves', () {
    final run = LevelRun.fromJson({
      'status': 'playing',
      'layout': ['A', ''],
      'history': [
        [0, 1],
      ],
      'moves': 1,
      'extra': 0,
    });

    expect(run?.history.single, const Move(0, 1));
  });

  test('persists the one-life failure charge marker', () {
    const run = LevelRun(
      status: LevelStatus.failed,
      layout: ['A', ''],
      history: [Move(0, 1)],
      moveCount: 1,
      extraBottlesAdded: 0,
      failId: 'failure-1',
      failureLifeCharged: true,
    );
    final decoded = LevelRun.fromJson(run.toJson());
    expect(decoded?.failureLifeCharged, isTrue);
    expect(decoded?.failId, 'failure-1');
  });
}
