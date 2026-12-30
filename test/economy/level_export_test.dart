import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:ball_sort_party/game/engine/game_engine.dart';
import 'package:ball_sort_party/game/engine/solution_proof.dart';
import 'package:ball_sort_party/game/levels/level_data.dart';
import 'package:ball_sort_party/game/session/level_run.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/export_levels.dart' as exporter;

Map<String, String> _solutions() =>
    ((jsonDecode(File('functions/test/solutions.json').readAsStringSync()) as Map)['solutions'] as Map)
        .cast<String, String>();

void main() {
  group('one source of level data', () {
    test('functions/src/levels.json is generated from level_data.dart (run tool/export_levels.dart)', () {
      expect(File('functions/src/levels.json').readAsStringSync(), '${exporter.levelsJson()}\n');
    });

    test('firestore.rules lists exactly the published levels (run tool/export_levels.dart)', () {
      final rules = File('firestore.rules').readAsStringSync();
      expect(rules, exporter.rulesWithLevels(rules));
      expect(rules, contains('return ${kLevels.length};'));
      expect(rules, contains("'${kLevels.length}']"));
      expect(rules, isNot(contains("'${kLevels.length + 1}'")));
    });

    test('the solution fixture is up to date and every solution solves its level here too', () {
      expect(File('functions/test/solutions.json').readAsStringSync(), '${exporter.solutionsJson()}\n');
      final solutions = _solutions();
      for (final level in kLevels) {
        expect(SolutionProof.solves(level, solutions['${level.number}']!), isTrue, reason: 'level ${level.number}');
      }
    });

    test('Dart and server verifiers agree on the shared cases', () {
      final solutions = _solutions();
      final cases = (jsonDecode(File('functions/test/proof_vectors.json').readAsStringSync()) as Map)['cases'] as List;
      for (final c in cases.cast<Map>()) {
        final proof = (c['proof'] as String).replaceAllMapped(RegExp(r'SOLUTION:(\d+)'), (m) => solutions[m[1]]!);
        expect(SolutionProof.solves(kLevels[(c['level'] as int) - 1], proof), c['ok'], reason: '$c');
      }
    });
  });

  group('the engine records a replayable solution', () {
    test('moves, undo and the extra bottle keep the record in step with the board', () {
      final level = kLevels[6];
      final e = GameEngine(level.createState());
      final solution = _solutions()['7']!;
      e.addExtraBottle();
      e.move(int.parse(solution[0]), int.parse(solution[1]));
      e.undo(); // the undone move leaves the record
      for (var i = 0; i < solution.length; i += 2) {
        e.move(int.parse(solution[i]), int.parse(solution[i + 1]));
      }
      expect(e.isSolved, isTrue);
      expect(e.proof, '+$solution');
      expect(SolutionProof.solves(level, e.proof!), isTrue);
    });

    test('a shuffle is recorded as a checkpoint the server accepts', () {
      final level = kLevels[9];
      final e = GameEngine(level.createState());
      expect(e.shuffle(Random(3)), isTrue);
      final after = SolutionProof.replay(level, e.proof!);
      expect(after?.toLayout(), e.state.toLayout());
    });

    test('reset clears the record', () {
      final e = GameEngine(kLevels[0].createState())..move(0, 2);
      e.reset();
      expect(e.proof, '');
    });

    test('the record survives saving and resuming an attempt', () {
      final level = kLevels[6];
      final solution = _solutions()['7']!;
      final e = GameEngine(level.createState())..addExtraBottle();
      for (var i = 0; i < 4; i += 2) {
        e.move(int.parse(solution[i]), int.parse(solution[i + 1]));
      }
      final run = LevelRun.fromJson(jsonDecode(jsonEncode(LevelRun.fromEngine(e, LevelStatus.playing).toJson())))!;
      final resumed = run.toEngine(level)..undo();
      expect(resumed.proof, '+${solution.substring(0, 2)}');
      for (var i = 0 + 2; i < solution.length; i += 2) {
        resumed.move(int.parse(solution[i]), int.parse(solution[i + 1]));
      }
      expect(SolutionProof.solves(level, resumed.proof!), isTrue);
    });

    test('older saves without a record: rebuilt from the move history when provable', () {
      final level = kLevels[6];
      final solution = _solutions()['7']!;
      final e = GameEngine(level.createState());
      for (var i = 0; i < 6; i += 2) {
        e.move(int.parse(solution[i]), int.parse(solution[i + 1]));
      }
      final json = LevelRun.fromEngine(e, LevelStatus.playing).toJson()..remove('proof');
      final old = LevelRun.fromJson(json)!;
      expect(old.proof, isNull);
      expect(old.proofFor(level), solution.substring(0, 6));
      // After a shuffle the history no longer leads from the start: unknown.
      final shuffled = GameEngine(level.createState())..shuffle(Random(1));
      final json2 = LevelRun.fromEngine(shuffled, LevelStatus.playing).toJson()..remove('proof');
      expect(LevelRun.fromJson(json2)!.proofFor(level), isNull);
    });

    test('a tampered saved record is not trusted', () {
      final level = kLevels[6];
      final e = GameEngine(level.createState())..move(0, 4);
      final json = LevelRun.fromEngine(e, LevelStatus.playing).toJson()..['proof'] = '01';
      expect(LevelRun.fromJson(json)!.proofFor(level), isNull);
    });
  });
}
