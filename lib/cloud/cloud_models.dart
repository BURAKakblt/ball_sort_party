import 'dart:convert';

import '../game/session/level_run.dart';

/// Best result for one level, as synced to the cloud.
class CloudLevelRecord {
  const CloudLevelRecord({
    required this.stars,
    required this.sig,
    this.completedAtMs,
  });

  /// 1..3
  final int stars;

  /// Layout signature the stars were earned on (`legacy` for old records).
  final String sig;

  /// Last completion time (device clock). Used to drop attempts that were
  /// finished elsewhere.
  final int? completedAtMs;

  Map<String, Object?> toJson() => {
    'stars': stars,
    'sig': sig,
    if (completedAtMs != null) 'at': completedAtMs,
  };

  static CloudLevelRecord? fromJson(Object? json) {
    if (json is! Map) return null;
    final stars = json['stars'], sig = json['sig'], at = json['at'];
    if (stars is! num || sig is! String) return null;
    final s = stars.toInt();
    if (s < 1 || s > 3) return null;
    return CloudLevelRecord(
      stars: s,
      sig: sig,
      completedAtMs: at is num ? at.toInt() : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is CloudLevelRecord &&
      other.stars == stars &&
      other.sig == sig &&
      other.completedAtMs == completedAtMs;

  @override
  int get hashCode => Object.hash(stars, sig, completedAtMs);
}

/// Player-owned progress that may be synced between devices.
///
/// Deliberately contains NO economy values (coins, lives, items, purchases):
/// those are server-authoritative and live in a separate, client-read-only
/// document (see docs/cloud/README.md).
class CloudProgress {
  const CloudProgress({
    required this.unlockedLevel,
    required this.levels,
    required this.runs,
    this.runDeletes = const {},
    this.updatedAtMs = 0,
    this.deviceId,
    this.foreign = const {},
  });

  static const schema = 1;

  /// Upper bound for level ids read from the cloud. Ids above the levels this
  /// app knows are NOT dropped (see [foreign]); this only rejects garbage.
  static const maxLevelId = 100000;

  /// Sections of the document that hold per-level entries.
  static const levelSections = ['levels', 'runs', 'runDeletes'];

  static const empty = CloudProgress(unlockedLevel: 1, levels: {}, runs: {});

  final int unlockedLevel;
  final Map<int, CloudLevelRecord> levels;

  /// Unfinished attempts (PLAYING / FAILED) per level.
  final Map<int, LevelRun> runs;

  /// Tombstones for explicitly abandoned attempts. A remote run at or before
  /// this timestamp must not resurrect after a menu exit or restart.
  final Map<int, int> runDeletes;
  final int updatedAtMs;
  final String? deviceId;

  /// Entries for levels this app version does not know yet (written by a
  /// newer version on another device), per section, kept VERBATIM and
  /// written back unchanged. An older app therefore never deletes progress
  /// made in levels added by a later content update.
  final Map<String, Map<String, Object?>> foreign;

  Map<String, Object?> toJson() {
    final json = _ownJson();
    for (final section in levelSections) {
      final extra = foreign[section];
      if (extra == null || extra.isEmpty) continue;
      json[section] = {...extra, ...?(json[section] as Map<String, Object?>?)};
    }
    return json;
  }

  /// Merges the [foreign] entries of two copies: union, and for an id present
  /// in both a deterministic choice (so the merge stays commutative).
  static Map<String, Map<String, Object?>> mergeForeign(
    Map<String, Map<String, Object?>> a,
    Map<String, Map<String, Object?>> b,
  ) {
    final out = <String, Map<String, Object?>>{};
    for (final section in {...a.keys, ...b.keys}) {
      final x = a[section] ?? const {}, y = b[section] ?? const {};
      final merged = <String, Object?>{};
      for (final id in {...x.keys, ...y.keys}) {
        if (!x.containsKey(id)) {
          merged[id] = y[id];
        } else if (!y.containsKey(id)) {
          merged[id] = x[id];
        } else {
          merged[id] = jsonEncode(x[id]).compareTo(jsonEncode(y[id])) >= 0 ? x[id] : y[id];
        }
      }
      if (merged.isNotEmpty) out[section] = merged;
    }
    return out;
  }

  Map<String, Object?> _ownJson() => {
    'schema': schema,
    'unlockedLevel': unlockedLevel,
    'levels': {for (final e in levels.entries) '${e.key}': e.value.toJson()},
    // Extra bottles are temporary, session-scoped rescue state. They remain
    // in the local save but are never written to Firestore.
    'runs': {
      for (final e in runs.entries)
        if (e.value.extraBottlesAdded == 0) '${e.key}': e.value.toJson(),
    },
    if (runDeletes.isNotEmpty)
      'runDeletes': {for (final e in runDeletes.entries) '${e.key}': e.value},
    'updatedAtMs': updatedAtMs,
    if (deviceId != null) 'deviceId': deviceId,
  };

  /// Lenient parser: anything malformed is skipped instead of throwing.
  ///
  /// [levelCount] is the number of levels this app knows. Entries for higher
  /// (future) level ids are preserved verbatim in [foreign]; the unlocked
  /// level is kept as stored so a sync can never lower it.
  static CloudProgress fromJson(Object? json, {required int levelCount}) {
    if (json is! Map) return empty;
    final foreign = <String, Map<String, Object?>>{};
    int? asLevel(String section, MapEntry<dynamic, dynamic> e) {
      final n = int.tryParse('${e.key}');
      if (n == null || n < 1 || n > maxLevelId || '$n' != '${e.key}') return null;
      if (n > levelCount) {
        (foreign[section] ??= {})['$n'] = e.value;
        return null;
      }
      return n;
    }

    final levels = <int, CloudLevelRecord>{};
    final rawLevels = json['levels'];
    if (rawLevels is Map) {
      for (final e in rawLevels.entries) {
        final n = asLevel('levels', e);
        final r = CloudLevelRecord.fromJson(e.value);
        if (n != null && r != null) levels[n] = r;
      }
    }
    final runs = <int, LevelRun>{};
    final rawRuns = json['runs'];
    if (rawRuns is Map) {
      for (final e in rawRuns.entries) {
        final n = asLevel('runs', e);
        final r = LevelRun.fromJson(e.value);
        if (n != null && r != null) runs[n] = r;
      }
    }
    final runDeletes = <int, int>{};
    final rawDeletes = json['runDeletes'];
    if (rawDeletes is Map) {
      for (final e in rawDeletes.entries) {
        final n = asLevel('runDeletes', e);
        final at = e.value;
        if (n != null && at is num && at.toInt() > 0) {
          runDeletes[n] = at.toInt();
        }
      }
    }
    final unlocked = json['unlockedLevel'];
    final at = json['updatedAtMs'];
    final device = json['deviceId'];
    return CloudProgress(
      unlockedLevel: unlocked is num
          ? unlocked.toInt().clamp(1, maxLevelId + 1)
          : 1,
      levels: levels,
      runs: runs,
      runDeletes: runDeletes,
      updatedAtMs: at is num ? at.toInt() : 0,
      deviceId: device is String ? device : null,
      foreign: foreign,
    );
  }
}
