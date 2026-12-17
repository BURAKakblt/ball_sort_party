import 'dart:convert';

import 'package:ball_sort_party/data/economy_config.dart';
import 'package:ball_sort_party/data/player_progress.dart';
import 'package:ball_sort_party/data/progress_store.dart';
import 'package:flutter_test/flutter_test.dart';

class _Store implements ProgressStore {
  _Store(this.data);

  final Map<String, String> data;

  @override
  String? read(String key) => data[key];

  @override
  Future<bool> write(String key, String value) async {
    data[key] = value;
    return true;
  }

  @override
  Future<void> remove(String key) async => data.remove(key);
}

void main() {
  test('a save with a wrongly typed schema field does not crash startup', () {
    final store = _Store({
      SaveSchema.key: jsonEncode({'schema': 'x', 'coins': 777, 'lives': 2}),
    });
    final p = PlayerProgress.withStore(store);
    expect(p.coins, 777, reason: 'readable fields are kept');
    expect(p.lives, 2);
  });

  test(
    'an unreadable save starts fresh but keeps the original for support',
    () async {
      const raw = '{"coins": 900, "lives": 3, "stars": {"1": 3'; // truncated
      final store = _Store({SaveSchema.key: raw});
      final p = PlayerProgress.withStore(store);
      expect(p.coins, EconomyConfig.startingCoins);
      await p.flush();
      expect(store.data[SaveSchema.unreadableKey], raw);
      expect(store.data[SaveSchema.key], isNot(raw));
    },
  );

  test('a second unreadable save never overwrites the first backup', () async {
    final store = _Store({
      SaveSchema.key: 'garbage-2',
      SaveSchema.unreadableKey: 'garbage-1',
    });
    PlayerProgress.withStore(store);
    await Future<void>.delayed(Duration.zero);
    expect(store.data[SaveSchema.unreadableKey], 'garbage-1');
  });
}
