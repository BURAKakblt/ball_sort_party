import 'dart:convert';
import 'dart:io';

import 'package:ball_sort_party/game/engine/mechanics.dart';
import 'package:ball_sort_party/game/engine/solution_proof.dart';
import 'package:ball_sort_party/game/levels/level.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/mechanics_vectors.dart';

/// The same file drives functions/test/economy.test.ts: verify.ts must reach
/// the result recorded here for every case (Dart ↔ TypeScript parity).
void main() {
  final file = File('functions/test/mechanics_vectors.json');

  test('functions/test/mechanics_vectors.json is current (run tool/export_levels.dart)', () {
    expect(file.readAsStringSync(), '${mechanicsVectorsJson()}\n');
  });

  test('every shared case replays here to the recorded result', () {
    final data = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    final levels = {
      for (final l in (data['levels'] as List).cast<Map>())
        l['number'] as int: Level(
          number: l['number'] as int,
          par: l['par'] as int,
          layout: (l['layout'] as List).cast<String>(),
          mechanics: LevelMechanics.decode(l['mechanics'] as String),
        ),
    };
    final cases = (data['cases'] as List).cast<Map>();
    expect(cases.where((c) => (c['expect'] as Map)['ok'] == false), isNotEmpty);
    expect(cases.where((c) => (c['expect'] as Map)['solved'] == true).length, greaterThanOrEqualTo(levels.length));
    for (final c in cases) {
      final end = SolutionProof.replay(levels[c['level']]!, c['proof'] as String);
      final e = c['expect'] as Map;
      expect(end != null, e['ok'], reason: '${c['level']} ${c['name']}');
      if (end == null) continue;
      expect(end.toLayout(), e['board']);
      expect(end.transfers, e['transfers']);
      expect([for (final (b, k) in end.hidden) '$b.$k']..sort(), e['hidden']);
    }
  });
}
