import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../game/levels/level_data.dart';
import '../game/session/level_run.dart';
import '../cloud/cloud_models.dart';
import '../cloud/progress_merge.dart';
import '../economy/wallet.dart';
import 'economy_config.dart';
import 'gift_config.dart';
import 'progress_store.dart';

/// Outcome of [PlayerProgress.purchase].
enum PurchaseResult {
  success,

  /// This request id was already completed; nothing was charged again.
  alreadyProcessed,
  insufficientCoins,

  /// The item could not be applied (e.g. extra bottle already used);
  /// nothing was charged.
  notApplicable,
}

/// Player economy, progress and settings, persisted locally (offline-first).
///
/// Every mutating method validates first and then applies all of its changes
/// in a single save, so a purchase or reward is never half-applied.
///
/// Economy modes:
/// - LOCAL (default, and whenever the economy server is unreachable before
///   the first switch): coins, lives and items live on the device. Not
///   tamper-proof — the device clock drives regeneration and gift timers.
/// - SERVER (after [enterServerEconomy]): balances are the last wallet the
///   server sent minus uses still waiting in [pendingEconomyOps]. Items and
///   lives can still be USED offline (queued, validated by the server
///   later); coin purchases, daily rewards and gifts only happen on the
///   server (see EconomyService); first-clear rewards are queued and paid
///   only after the server accepts them. The pre-switch local balances are
///   kept in the save as a backup.
class PlayerProgress extends ChangeNotifier {
  PlayerProgress(SharedPreferences prefs, {DateTime Function()? clock})
    : this.withStore(SharedPreferencesStore(prefs), clock: clock);

  PlayerProgress.withStore(this._store, {DateTime Function()? clock})
    : _now = clock ?? DateTime.now {
    _load();
  }

  static Future<PlayerProgress> load({DateTime Function()? clock}) async {
    final prefs = await SharedPreferences.getInstance();
    return PlayerProgress(prefs, clock: clock);
  }

  static const maxLives = EconomyConfig.maxLives;
  static const lifeRegen = EconomyConfig.lifeRegen;
  static const startingCoins = EconomyConfig.startingCoins;
  static const streakDays = 7;

  final ProgressStore _store;

  /// Ids of completed purchase requests (idempotency), newest last.
  late List<String> _processed;
  static const _processedLimit = 200;

  int _txDepth = 0;
  bool _txDirty = false;

  /// True when the last write failed; the next save retries the full state.
  bool _unsaved = false;
  bool get hasUnsavedChanges => _unsaved;
  final DateTime Function() _now;

  late int _coins;
  late int _lives;
  int? _nextLifeAtMs;
  late int _unlockedLevel;
  late Map<int, int> _stars;

  /// Layout signature each star record was earned on. Records from older
  /// versions (or levels whose layout changed since) don't match the current
  /// signature: they are kept as the player's history but count as "legacy"
  /// and the next completion replaces them.
  late Map<int, String> _starSigs;

  /// Last completion time per level (for cross-device sync).
  late Map<int, int> _completedAt;

  /// Random id of this installation (not personal data); tags cloud writes.
  late String deviceId;
  static const legacyStarSig = 'legacy';
  late int _shuffles;
  late int _extraBottles;
  late int _undos;
  String? _lastDailyClaim;
  late int _dailyStreak;
  int? _lastGiftAtMs;
  String? _lastGiftId;
  String? _adRewardDay;
  late int _adCoinsToday;
  late int _adLivesToday;
  late int _adRescuesToday;
  int? _lastAdCoinsAtMs;
  late Map<int, LevelRun> _runs;
  late Map<int, int> _runDeletes;
  Future<void> _writeQueue = Future<void>.value();
  Future<void> _platformWrites = Future<void>.value();

  // Server economy (null wallet = local economy).
  ServerWallet? _wallet;

  /// Server clock minus device clock when [_wallet] arrived.
  int _walletOffsetMs = 0;
  String? _walletUid;
  late List<EconomyOp> _pendingOps;

  /// Local balances at the moment of switching to the server (backup).
  Map<String, dynamic>? _legacyWallet;
  late List<Map<String, dynamic>> _archived;
  int _opCounter = 0;

  // Settings.
  late bool soundOn;
  late bool musicOn;
  late double sfxVolume;
  late double musicVolume;
  late bool hapticsOn;
  late bool reduceMotion;

  /// Mechanics whose tutorial card the player has already seen (by
  /// mechanic id, e.g. `mystery`, `ice`, `lock` — never by level number).
  late Set<String> _seenTutorials;

  bool hasSeenTutorial(String mechanic) => _seenTutorials.contains(mechanic);

  void markTutorialSeen(String mechanic) {
    if (_seenTutorials.contains(mechanic)) return;
    _set(() => _seenTutorials.add(mechanic));
  }

  int get coins => _coins;
  int get unlockedLevel => _unlockedLevel;
  int get shuffles => _shuffles;
  int get extraBottles => _extraBottles;
  int get undos => _undos;
  int starsFor(int level) => _stars[level] ?? 0;

  /// Whether the level was ever cleared (any version): first-clear coins
  /// are never paid again for it.
  bool isCleared(int level) => (_stars[level] ?? 0) > 0;

  /// True when the stars were earned on the level's CURRENT layout.
  bool starsAreCurrent(int level) =>
      isCleared(level) && _starSigs[level] == _currentSig(level);

  static String? _currentSig(int level) => level >= 1 && level <= kLevels.length
      ? kLevels[level - 1].signature
      : null;
  int get totalStars => _stars.values.fold(0, (a, b) => a + b);
  int get levelCount => kLevels.length;

  /// Level the PLAY button opens: first unbeaten level, or the last one.
  int get currentLevel => min(_unlockedLevel, levelCount);
  bool isUnlocked(int level) => level <= _unlockedLevel;

  // ---------------------------------------------------------------- lives

  /// Current lives, always clamped to [maxLives].
  int get lives {
    _regenerate();
    return _lives;
  }

  bool get hasLives => lives > 0;

  /// Central entry rule for home and level selection. A saved attempt may be
  /// reopened while it is FAILED (for rescue); a new or ACTIVE attempt
  /// requires at least one current life.
  bool canStartLevel(int level) {
    if (level < 1 || level > levelCount) return false;
    final run = runFor(level);
    return hasLives || run?.isFailed == true;
  }

  /// Time until the next life regenerates, or null when full.
  Duration? get timeToNextLife {
    _regenerate();
    if (_lives >= maxLives || _nextLifeAtMs == null) return null;
    final ms = _nextLifeAtMs! - _now().millisecondsSinceEpoch;
    return Duration(milliseconds: ms.clamp(0, lifeRegen.inMilliseconds));
  }

  void _regenerate() {
    if (_lives > maxLives) {
      _lives = maxLives;
      _nextLifeAtMs = null;
      _persist();
    }
    if (_lives >= maxLives) {
      _nextLifeAtMs = null;
      return;
    }
    final now = _now().millisecondsSinceEpoch;
    final next = _nextLifeAtMs;
    // Missing timer, or clock moved backwards past one full period.
    if (next == null || next - now > lifeRegen.inMilliseconds) {
      _nextLifeAtMs = now + lifeRegen.inMilliseconds;
      _persist();
      return;
    }
    if (now < next) return;
    final gained = 1 + (now - next) ~/ lifeRegen.inMilliseconds;
    _lives = min(maxLives, _lives + gained);
    _nextLifeAtMs = _lives >= maxLives
        ? null
        : next + gained * lifeRegen.inMilliseconds;
    _persist();
  }

  /// Call periodically (e.g. every second) so listeners see regenerated lives.
  void tick() {
    final before = _lives;
    _regenerate();
    if (_lives != before) notifyListeners();
  }

  /// Uses one life. Only called when retrying a failed level.
  /// Returns false when there was no life to use.
  bool loseLife() {
    _regenerate();
    if (_lives <= 0) return false;
    if (_lives == maxLives) {
      _nextLifeAtMs = _now().add(lifeRegen).millisecondsSinceEpoch;
    }
    _lives--;
    _consumed(Consumable.life);
    _commit();
    return true;
  }

  /// Grants lives (gifts, future rewarded ads), capped at [maxLives].
  /// Local economy only: on the server economy grants come from the server.
  void addLives(int amount) {
    if (amount <= 0 || serverEconomy) return;
    _regenerate();
    _lives = min(maxLives, _lives + amount);
    if (_lives >= maxLives) _nextLifeAtMs = null;
    _commit();
  }

  int get refillPrice => EconomyConfig.refillPrice(lives);
  bool get canBuyLife => lives < maxLives;

  bool buyOneLife() => spend(EconomyConfig.oneLifePrice, () {
    if (_lives >= maxLives) return false;
    _lives++;
    if (_lives >= maxLives) _nextLifeAtMs = null;
    return true;
  });

  bool buyLifeRefill() => spend(refillPrice, () {
    if (_lives >= maxLives) return false;
    _lives = maxLives;
    _nextLifeAtMs = null;
    return true;
  });

  // ---------------------------------------------------------------- coins & items

  /// Runs [body] as one unit: every change made inside (coins, items, saved
  /// board via [saveRun], …) is written in a SINGLE save at the end. If
  /// [body] throws, the in-memory state is rolled back and nothing is saved.
  T transaction<T>(T Function() body) {
    final snapshot = _txDepth == 0 ? _toJson() : null;
    _txDepth++;
    try {
      return body();
    } catch (_) {
      if (snapshot != null) {
        _fromJson(snapshot);
        _txDirty = false;
      }
      rethrow;
    } finally {
      _txDepth--;
      if (_txDepth == 0 && _txDirty) {
        _txDirty = false;
        _save();
        notifyListeners();
      }
    }
  }

  /// Atomic, idempotent purchase. Coins are deducted only if the player can
  /// afford [cost] AND [apply] succeeds; both changes are saved together.
  /// A repeated [requestId] is never charged or applied twice.
  PurchaseResult purchase(
    int cost,
    bool Function() apply, {
    String? requestId,
  }) {
    // On the server economy coins are only spent by the server.
    if (serverEconomy) return PurchaseResult.notApplicable;
    if (requestId != null && _processed.contains(requestId)) {
      return PurchaseResult.alreadyProcessed;
    }
    _regenerate();
    if (cost < 0 || _coins < cost) return PurchaseResult.insufficientCoins;
    return transaction(() {
      if (!apply()) return PurchaseResult.notApplicable;
      _coins -= cost;
      if (requestId != null) {
        _processed.add(requestId);
        if (_processed.length > _processedLimit) _processed.removeAt(0);
      }
      _commit();
      return PurchaseResult.success;
    });
  }

  /// [purchase] without a request id; true on success.
  bool spend(int cost, bool Function() apply) =>
      purchase(cost, apply) == PurchaseResult.success;

  bool wasProcessed(String requestId) => _processed.contains(requestId);

  bool canAfford(int cost) => _coins >= cost;

  void addCoins(int amount) {
    if (amount <= 0 || serverEconomy) return;
    _coins += amount;
    _commit();
  }

  /// Adds a locally earned rescue bottle. Server wallets never use this path.
  void addExtraBottle() {
    if (serverEconomy) return;
    _extraBottles++;
    _commit();
  }

  String _adDay() {
    final now = _now().toUtc();
    return '${now.year.toString().padLeft(4, '0')}-'
        '${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';
  }

  void _prepareAdRewardDay() {
    final today = _adDay();
    if (_adRewardDay == today) return;
    _adRewardDay = today;
    _adCoinsToday = 0;
    _adLivesToday = 0;
    _adRescuesToday = 0;
    _lastAdCoinsAtMs = null;
    _persist();
  }

  /// Whether a local rewarded-ad grant can be applied right now.
  bool canClaimLocalAdReward(String type) {
    if (serverEconomy) return false;
    _prepareAdRewardDay();
    return switch (type) {
      'coins50' =>
        _adCoinsToday < EconomyConfig.adCoinsDailyLimit &&
            (_lastAdCoinsAtMs == null ||
                _now().millisecondsSinceEpoch - _lastAdCoinsAtMs! >=
                    EconomyConfig.adCoinsCooldown.inMilliseconds),
      'extraLife' =>
        _adLivesToday < EconomyConfig.adLivesDailyLimit && lives < maxLives,
      'rescue' => _adRescuesToday < EconomyConfig.adRescueDailyLimit,
      _ => false,
    };
  }

  /// Remaining local rewarded-ad grants for the current UTC day.
  ///
  /// This is presentation data only; [grantLocalAdReward] still performs the
  /// authoritative check inside one transaction immediately after the SDK
  /// earned-reward callback.
  int localAdRewardsRemaining(String type) {
    if (serverEconomy) return 0;
    _prepareAdRewardDay();
    final remaining = switch (type) {
      'coins50' => EconomyConfig.adCoinsDailyLimit - _adCoinsToday,
      'extraLife' => EconomyConfig.adLivesDailyLimit - _adLivesToday,
      'rescue' => EconomyConfig.adRescueDailyLimit - _adRescuesToday,
      _ => 0,
    };
    return max(0, remaining);
  }

  /// Remaining local cooldown for a coin ad, or null when no timed retry is
  /// useful (daily cap reached, another reward type, or server economy).
  Duration? localAdRewardWait(String type) {
    if (serverEconomy || type != 'coins50') return null;
    _prepareAdRewardDay();
    if (_adCoinsToday >= EconomyConfig.adCoinsDailyLimit ||
        _lastAdCoinsAtMs == null) {
      return null;
    }
    final remaining =
        EconomyConfig.adCoinsCooldown.inMilliseconds -
        (_now().millisecondsSinceEpoch - _lastAdCoinsAtMs!);
    return remaining > 0 ? Duration(milliseconds: remaining) : Duration.zero;
  }

  /// Applies exactly one local rewarded-ad grant. The caller must invoke this
  /// only after the Mobile Ads earned-reward callback has fired.
  bool grantLocalAdReward(String type) {
    if (!canClaimLocalAdReward(type)) return false;
    return transaction(() {
      switch (type) {
        case 'coins50':
          _coins += 50;
          _adCoinsToday++;
          _lastAdCoinsAtMs = _now().millisecondsSinceEpoch;
        case 'extraLife':
          _regenerate();
          if (_lives >= maxLives) return false;
          _lives++;
          _adLivesToday++;
          if (_lives >= maxLives) _nextLifeAtMs = null;
        case 'rescue':
          // Rescue is a session-scoped board change, not a transferable
          // inventory item. The caller applies the bottle to the FAILED
          // session only after this callback is accepted.
          _adRescuesToday++;
        default:
          return false;
      }
      _commit();
      return true;
    });
  }

  bool buyShuffle() => spend(EconomyConfig.shufflePrice, () {
    _shuffles++;
    return true;
  });

  bool buyExtraBottle() => spend(EconomyConfig.extraBottlePrice, () {
    _extraBottles++;
    return true;
  });

  bool buyUndoPack() => spend(EconomyConfig.undoPackPrice, () {
    _undos += EconomyConfig.undoPackSize;
    return true;
  });

  bool useShuffle() {
    if (_shuffles <= 0) return false;
    _shuffles--;
    _consumed(Consumable.shuffle);
    _commit();
    return true;
  }

  bool useExtraBottle() {
    if (_extraBottles <= 0) return false;
    _extraBottles--;
    _consumed(Consumable.extraBottle);
    _commit();
    return true;
  }

  bool useUndo() {
    if (_undos <= 0) return false;
    _undos--;
    _consumed(Consumable.undo);
    _commit();
    return true;
  }

  // ---------------------------------------------------------------- levels

  /// Records a win. Coins are paid only on the first clear of a level.
  /// Clears any saved / FAILED attempt for it. Returns the coins awarded.
  int completeLevel(int level, int stars, {String? proof}) {
    stars = stars.clamp(1, 3);
    final firstClear = !isCleared(level);
    // Legacy records (earned on an older layout) are replaced; current ones
    // only improve.
    if (!starsAreCurrent(level) || stars > starsFor(level)) {
      _stars[level] = stars;
      _starSigs[level] = _currentSig(level) ?? legacyStarSig;
    }
    _completedAt[level] = _now().millisecondsSinceEpoch;
    if (level >= _unlockedLevel) {
      _unlockedLevel = min(level + 1, levelCount + 1);
    }
    var reward = firstClear ? EconomyConfig.levelReward(level, levelCount) : 0;
    if (serverEconomy) {
      // Paid by the server once it validates the clear (queued; works offline).
      if (reward > 0 &&
          !_wallet!.rewardedLevels.contains(level) &&
          !isRewardPending(level)) {
        _pendingOps.add(
          EconomyOp.levelReward(
            newRequestId('lvl$level'),
            level,
            stars,
            reward,
            proof: proof,
            issuedAtMs: _now().millisecondsSinceEpoch,
          ),
        );
      } else {
        reward = 0;
      }
    } else {
      _coins += reward;
    }
    _runs.remove(level);
    _commit();
    return reward;
  }

  // ---------------------------------------------------------------- attempts
  // Unfinished attempts are saved per level, so failing level A and then
  // playing level B never clears A's FAILED state.

  LevelRun? runFor(int level) => _runs[level];

  bool isLevelFailed(int level) => _runs[level]?.isFailed ?? false;

  /// Saves an in-progress attempt. A FAILED attempt can't be overwritten by a
  /// PLAYING one here (use [recoverLevel]). Returns false if rejected.
  bool saveRun(int level, LevelRun run) {
    if (isLevelFailed(level) && !run.isFailed) return false;
    _runs[level] = _stamp(level, run);
    _commit();
    return true;
  }

  /// FAILED → PLAYING after a successful rescue (undo / coins / ad).
  bool recoverLevel(int level, LevelRun run) {
    if (!isLevelFailed(level) || run.isFailed) return false;
    _runs[level] = _stamp(level, run);
    _commit();
    return true;
  }

  /// Every save of a level's attempt gets the next revision number.
  LevelRun _stamp(int level, LevelRun run) {
    final now = _now().millisecondsSinceEpoch;
    final deletedAt = _runDeletes[level];
    // A new attempt created in the same millisecond as the menu action must
    // still be newer than its tombstone, otherwise a stale remote run could
    // suppress the fresh attempt.
    final at = deletedAt == null ? now : max(now, deletedAt + 1);
    return run.stamped((_runs[level]?.rev ?? 0) + 1, at);
  }

  /// Manual restart during normal play: free. Not allowed while FAILED.
  bool discardRun(int level) {
    if (isLevelFailed(level)) return false;
    if (_runs.remove(level) != null) _commit();
    return true;
  }

  /// Explicitly abandons a temporary attempt when the player chooses the
  /// main menu. This does not charge a life and never touches stars, unlocks,
  /// coins or other permanent progress. An unexpected app close does not call
  /// this method, so its in-progress attempt remains resumable.
  bool abandonRun(int level) {
    final existed = _runs.remove(level) != null;
    final now = _now().millisecondsSinceEpoch;
    _runDeletes[level] = max(_runDeletes[level] ?? 0, now);
    _commit();
    return existed;
  }

  /// Restarting a FAILED level: costs exactly one life and clears the
  /// attempt, in a single save. Returns false (and changes nothing) when the
  /// level isn't failed or there is no life left.
  bool payRetry(int level) {
    if (!isLevelFailed(level)) return false;
    _regenerate();
    if (_lives <= 0) return false;
    if (_lives == maxLives) {
      _nextLifeAtMs = _now().add(lifeRegen).millisecondsSinceEpoch;
    }
    _lives--;
    _consumed(Consumable.life);
    _runs.remove(level);
    _commit();
    return true;
  }

  /// Clears a FAILED attempt whose life was already charged when failure was
  /// entered. This keeps retry idempotent and never spends a second life.
  bool clearChargedFailure(int level) {
    final run = _runs[level];
    if (run == null || !run.isFailed || !run.failureLifeCharged) return false;
    _runs.remove(level);
    _commit();
    return true;
  }

  // ---------------------------------------------------------------- cloud sync

  static String _newDeviceId() {
    final r = Random.secure();
    return List.generate(
      16,
      (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  /// Signature of each level's current layout.
  static Map<int, String> get currentLevelSigs => {
    for (final l in kLevels) l.number: l.signature,
  };

  /// Progress that may be synced (no economy values).
  CloudProgress exportCloudProgress() => CloudProgress(
    unlockedLevel: _unlockedLevel,
    levels: {
      for (final e in _stars.entries)
        e.key: CloudLevelRecord(
          stars: e.value,
          sig: _starSigs[e.key] ?? legacyStarSig,
          completedAtMs: _completedAt[e.key],
        ),
    },
    runs: Map.of(_runs),
    runDeletes: Map.of(_runDeletes),
    updatedAtMs: _now().millisecondsSinceEpoch,
    deviceId: deviceId,
  );

  /// Applies merged cloud progress. Only ever moves progress FORWARD (more
  /// unlocks, better or current-layout stars, newer attempts, FAILED kept)
  /// and never changes coins, lives, items or rewards: levels cleared on
  /// another device are marked cleared here without paying coins again.
  /// Returns true if anything changed.
  bool applyCloudProgress(CloudProgress cloud) {
    final merged = ProgressMerge(currentLevelSigs)
        .merge(exportCloudProgress(), cloud);
    var changed = false;
    return transaction(() {
      if (merged.unlockedLevel > _unlockedLevel) {
        _unlockedLevel = min(merged.unlockedLevel, levelCount + 1);
        changed = true;
      }
      for (final e in merged.levels.entries) {
        final n = e.key, r = e.value;
        if (n < 1 || n > levelCount) continue;
        if (_stars[n] != r.stars || _starSigs[n] != r.sig) {
          _stars[n] = r.stars;
          _starSigs[n] = r.sig;
          changed = true;
        }
        if (r.completedAtMs != null && _completedAt[n] != r.completedAtMs) {
          _completedAt[n] = r.completedAtMs!;
          changed = true;
        }
      }
      for (final n in {..._runs.keys, ...merged.runs.keys}) {
        final run = merged.runs[n];
        if (run == null) {
          if (_runs.remove(n) != null) {
            changed = true; // finished on another device
          }
        } else if (run.isValidFor(kLevels[n - 1]) &&
            !identical(run, _runs[n])) {
          final local = _runs[n];
          if (local == null ||
              local.rev != run.rev ||
              local.isFailed != run.isFailed) {
            _runs[n] = run;
            changed = true;
          }
        }
      }
      for (final e in merged.runDeletes.entries) {
        if ((_runDeletes[e.key] ?? 0) < e.value) {
          _runDeletes[e.key] = e.value;
          changed = true;
        }
        final local = _runs[e.key];
        if (local != null && (local.updatedAtMs ?? 0) <= e.value) {
          _runs.remove(e.key);
          changed = true;
        }
      }
      if (changed) _commit();
      return changed;
    });
  }

  // ---------------------------------------------------------------- daily reward

  static String _day(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  bool get canClaimDaily => _lastDailyClaim != _day(_now());

  /// Streak day index (0-6) shown in the UI.
  int get dailyIndex {
    if (!canClaimDaily) return (_dailyStreak - 1) % streakDays;
    final yesterday = _day(_now().subtract(const Duration(days: 1)));
    final continues = _lastDailyClaim == yesterday;
    return continues ? _dailyStreak % streakDays : 0;
  }

  int get dailyAmount => EconomyConfig.dailyLoginReward;

  /// Returns the coins granted, or 0 if already claimed today.
  int claimDaily() {
    if (!canClaimDaily || serverEconomy) return 0;
    _dailyStreak = dailyIndex + 1;
    _lastDailyClaim = _day(_now());
    _coins += dailyAmount;
    _commit();
    return dailyAmount;
  }

  Duration get timeUntilNextDaily {
    final n = _now();
    final tomorrow = DateTime(n.year, n.month, n.day + 1);
    return tomorrow.difference(n);
  }

  // ---------------------------------------------------------------- surprise gifts

  GiftReward? get lastGift => GiftConfig.byId(_lastGiftId);

  Duration get timeUntilGift {
    final last = _lastGiftAtMs;
    if (last == null) return Duration.zero;
    final remaining =
        last +
        EconomyConfig.giftCooldown.inMilliseconds -
        _now().millisecondsSinceEpoch;
    // A clock moved backwards never shows more than one full cooldown.
    return Duration(
      milliseconds: remaining.clamp(
        0,
        EconomyConfig.giftCooldown.inMilliseconds,
      ),
    );
  }

  bool get canOpenGift => timeUntilGift == Duration.zero;

  /// Opens today's gift: picks a reward, grants it and starts the cooldown in
  /// one save. Returns null if the gift is not available yet.
  GiftReward? openGift(Random random) {
    if (!canOpenGift || serverEconomy) return null;
    final gift = GiftConfig.pick(random);
    switch (gift.kind) {
      case GiftKind.coins:
        _coins += gift.amount;
      case GiftKind.lives:
        _regenerate();
        _lives = min(maxLives, _lives + gift.amount);
        if (_lives >= maxLives) _nextLifeAtMs = null;
      case GiftKind.extraBottles:
        _extraBottles += gift.amount;
      case GiftKind.shuffles:
        _shuffles += gift.amount;
    }
    _lastGiftAtMs = _now().millisecondsSinceEpoch;
    _lastGiftId = gift.id;
    _commit();
    return gift;
  }

  // ---------------------------------------------------------------- server economy

  bool get serverEconomy => _wallet != null;
  ServerWallet? get serverWallet => _wallet;
  String? get serverEconomyUid => _walletUid;
  List<EconomyOp> get pendingEconomyOps => List.unmodifiable(_pendingOps);

  /// First-clear coins earned but not yet confirmed by the server.
  int get pendingRewardCoins => _pendingOps.fold(0, (a, o) => a + o.reward);
  bool isRewardPending(int level) => _pendingOps.any((o) => o.level == level);

  /// The pre-server local balances, kept as a backup after the switch.
  Map<String, dynamic>? get legacyWalletBackup => _legacyWallet;

  /// The local balances may be imported by the server at most ONCE, into
  /// the first account; never again (e.g. into a replacement account).
  bool get legacyImportUsed => _legacyWallet != null;

  /// Server economies of accounts this device can no longer use (deleted or
  /// replaced guest accounts), kept for a future recovery — newest last.
  List<Map<String, dynamic>> get archivedEconomies =>
      List.unmodifiable(_archived);

  /// Moves the current server economy (uid, last wallet, ops never sent) to
  /// [archivedEconomies] and switches to [wallet] of account [uid]. Nothing
  /// from the old account is transferred: that would need the server to
  /// verify ownership (see docs: account recovery).
  void replaceServerAccount(
    String uid,
    ServerWallet wallet, {
    required String reason,
  }) {
    transaction(() {
      if (_wallet != null) {
        _archived.add({
          'uid': _walletUid,
          'wallet': _wallet!.toJson(),
          'pending': [for (final o in _pendingOps) o.toJson()],
          'reason': reason,
          'archivedAtMs': _now().millisecondsSinceEpoch,
        });
        if (_archived.length > 5) _archived.removeAt(0);
      }
      _pendingOps.clear();
      _walletUid = uid;
      _wallet = wallet;
      _walletOffsetMs = wallet.serverNowMs - _now().millisecondsSinceEpoch;
      _recomputeFromWallet();
      _commit();
    });
  }

  /// Unique, server-safe id ([A-Za-z0-9_.:-]) for an economy request.
  String newRequestId(String prefix) {
    final r = Random.secure().nextInt(1 << 32).toRadixString(16);
    return '$prefix-${deviceId.substring(0, min(8, deviceId.length))}-${_now().microsecondsSinceEpoch}-${_opCounter++}-$r';
  }

  /// Local balances offered to the server for its one-time import (the
  /// server caps them; see functions/src/economy.ts `migrate`).
  Map<String, Object?> legacyWalletForMigration() {
    _regenerate();
    return {
      'coins': _coins,
      'lives': _lives,
      'shuffles': _shuffles,
      'extraBottles': _extraBottles,
      'undos': _undos,
      'dailyDay': ?_lastDailyClaim,
      'dailyStreak': _dailyStreak,
      'giftAtMs': ?_lastGiftAtMs,
    };
  }

  /// Switches to the server economy with [wallet] as the source of truth.
  /// The current local balances are kept in the save as a backup.
  void enterServerEconomy(String uid, ServerWallet wallet) {
    transaction(() {
      _legacyWallet ??= {
        ...legacyWalletForMigration(),
        'savedAtMs': _now().millisecondsSinceEpoch,
      };
      _walletUid = uid;
      _wallet = wallet;
      _walletOffsetMs = wallet.serverNowMs - _now().millisecondsSinceEpoch;
      _recomputeFromWallet();
      _commit();
    });
  }

  /// Applies a wallet from the server and drops the queued ops it has
  /// [resolved] (accepted or finally refused). Older wallets (lower rev)
  /// than the one already held are ignored.
  void applyServerWallet(
    ServerWallet wallet, {
    Set<String> resolved = const {},
  }) {
    if (_wallet == null) return;
    transaction(() {
      _pendingOps.removeWhere((o) => resolved.contains(o.requestId));
      if (wallet.rev >= _wallet!.rev) {
        _wallet = wallet;
        _walletOffsetMs = wallet.serverNowMs - _now().millisecondsSinceEpoch;
      }
      _recomputeFromWallet();
      _commit();
    });
  }

  void _consumed(Consumable kind) {
    if (serverEconomy) {
      _pendingOps.add(
        EconomyOp.consume(
          newRequestId('use'),
          kind,
          issuedAtMs: _now().millisecondsSinceEpoch,
        ),
      );
    }
  }

  /// Visible balances = server wallet − uses the server hasn't seen yet.
  void _recomputeFromWallet() {
    final w = _wallet!;
    int pending(Consumable c) => _pendingOps.where((o) => o.kind == c).length;
    int? toLocal(int? serverMs) =>
        serverMs == null ? null : serverMs - _walletOffsetMs;
    _coins = w.coins;
    _shuffles = max(0, w.shuffles - pending(Consumable.shuffle));
    _extraBottles = max(0, w.extraBottles - pending(Consumable.extraBottle));
    _undos = max(0, w.undos - pending(Consumable.undo));
    _lives = w.lives.clamp(0, maxLives);
    _nextLifeAtMs = toLocal(w.nextLifeAtMs);
    for (var i = pending(Consumable.life); i > 0; i--) {
      _regenerate();
      if (_lives <= 0) break;
      if (_lives == maxLives) {
        _nextLifeAtMs = _now().add(lifeRegen).millisecondsSinceEpoch;
      }
      _lives--;
    }
    _lastDailyClaim = w.dailyDay;
    _dailyStreak = w.dailyStreak;
    _lastGiftAtMs = toLocal(w.giftAtMs);
    _lastGiftId = w.giftId;
  }

  // ---------------------------------------------------------------- settings

  void setSound(bool v) => _set(() => soundOn = v);
  void setMusic(bool v) => _set(() => musicOn = v);
  void setSfxVolume(double v) => _set(() => sfxVolume = v.clamp(0, 1));
  void setMusicVolume(double v) => _set(() => musicVolume = v.clamp(0, 1));
  void setHaptics(bool v) => _set(() => hapticsOn = v);
  void setReduceMotion(bool v) => _set(() => reduceMotion = v);

  void _set(void Function() f) {
    f();
    _commit();
  }

  Future<void> resetAll() async {
    await _writeQueue;
    await _platformWrites;
    await _store.remove(SaveSchema.key);
    await _store.remove(SaveSchema.legacyKey);
    _load();
    notifyListeners();
  }

  // ---------------------------------------------------------------- persistence

  /// Never throws: an unreadable save must not crash every app launch. The
  /// original document is preserved under [SaveSchema.unreadableKey] before
  /// the next write replaces it, and the game starts with defaults.
  void _load() {
    final raw = _store.read(SaveSchema.key);
    Map<String, dynamic>? data;
    try {
      data = SaveSchema.load(_store);
      _fromJson(data ?? {});
    } catch (_) {
      data = null;
      _fromJson({});
    }
    if (raw != null &&
        data == null &&
        _store.read(SaveSchema.unreadableKey) == null) {
      _store.write(SaveSchema.unreadableKey, raw).ignore();
    }
  }

  /// Type-checked reads: a damaged field falls back to its default instead
  /// of crashing the game.
  void _fromJson(Map<String, dynamic> m) {
    T? pick<T>(String k) => m[k] is T ? m[k] as T : null;
    int readInt(String k, int fallback) =>
        max(0, pick<num>(k)?.toInt() ?? fallback);
    double readVol(String k) =>
        (pick<num>(k)?.toDouble() ?? 0.8).clamp(0, 1).toDouble();

    _coins = readInt('coins', EconomyConfig.startingCoins);
    _lives = readInt('lives', maxLives).clamp(0, maxLives);
    _nextLifeAtMs = pick<num>('nextLifeAt')?.toInt();
    _unlockedLevel = readInt('unlocked', 1).clamp(1, kLevels.length + 1);
    _stars = {};
    _starSigs = {};
    final sigs = pick<Map>('starSigs') ?? const {};
    for (final e in (pick<Map>('stars') ?? const {}).entries) {
      final level = int.tryParse('${e.key}');
      final value = e.value is num ? (e.value as num).toInt() : null;
      if (level == null ||
          value == null ||
          level < 1 ||
          level > kLevels.length ||
          value < 1) {
        continue;
      }
      _stars[level] = value.clamp(1, 3);
      final sig = sigs['$level'];
      _starSigs[level] = sig is String ? sig : legacyStarSig;
    }
    _completedAt = {};
    final completed = pick<Map>('completedAt') ?? const {};
    for (final e in completed.entries) {
      final level = int.tryParse('${e.key}');
      if (level != null && _stars.containsKey(level) && e.value is num) {
        _completedAt[level] = (e.value as num).toInt();
      }
    }
    deviceId = pick<String>('deviceId') ?? _newDeviceId();
    // Never lock a level the player has already cleared.
    for (final level in _stars.keys) {
      if (level >= _unlockedLevel) {
        _unlockedLevel = min(level + 1, kLevels.length + 1);
      }
    }
    _shuffles = readInt('shuffles', EconomyConfig.startingShuffles);
    _extraBottles = readInt('extraBottles', EconomyConfig.startingExtraBottles);
    _undos = readInt('undos', EconomyConfig.startingUndos);
    _lastDailyClaim = pick<String>('dailyClaim');
    _dailyStreak = readInt('dailyStreak', 0);
    _lastGiftAtMs = pick<num>('giftAt')?.toInt();
    _lastGiftId = pick<String>('giftId');
    _adRewardDay = pick<String>('adRewardDay');
    _adCoinsToday = readInt('adCoinsToday', 0);
    _adLivesToday = readInt('adLivesToday', 0);
    _adRescuesToday = readInt('adRescuesToday', 0);
    _lastAdCoinsAtMs = pick<num>('lastAdCoinsAt')?.toInt();
    _runs = {};
    final runs = m['runs'];
    if (runs is Map) {
      for (final e in runs.entries) {
        final level = int.tryParse('${e.key}');
        final run = LevelRun.fromJson(e.value);
        if (level == null ||
            run == null ||
            level < 1 ||
            level > kLevels.length) {
          continue;
        }
        if (!run.isValidFor(kLevels[level - 1])) continue;
        _runs[level] = run;
      }
    }
    _runDeletes = {};
    final runDeletes = m['runDeletes'];
    if (runDeletes is Map) {
      for (final e in runDeletes.entries) {
        final level = int.tryParse('${e.key}');
        if (level != null &&
            level >= 1 &&
            level <= kLevels.length &&
            e.value is num) {
          final at = (e.value as num).toInt();
          if (at > 0) _runDeletes[level] = at;
        }
      }
    }
    _processed = [
      for (final id in (pick<List>('processed') ?? const [])) '$id',
    ];
    final econ = pick<Map>('econ');
    _wallet = ServerWallet.fromJson(econ?['wallet']);
    _walletUid = econ?['uid'] is String ? econ!['uid'] as String : null;
    _walletOffsetMs = econ?['offsetMs'] is num
        ? (econ!['offsetMs'] as num).toInt()
        : 0;
    _pendingOps = [
      if (_wallet != null)
        for (final o
            in (econ?['pending'] is List ? econ!['pending'] as List : const []))
          ?EconomyOp.fromJson(o),
    ];
    _legacyWallet = econ?['legacy'] is Map
        ? Map<String, dynamic>.from(econ!['legacy'] as Map)
        : null;
    _archived = [
      for (final a
          in (econ?['archived'] is List ? econ!['archived'] as List : const []))
        if (a is Map) Map<String, dynamic>.from(a),
    ];
    soundOn = pick<bool>('sound') ?? true;
    musicOn = pick<bool>('music') ?? true;
    sfxVolume = readVol('sfxVolume');
    musicVolume = readVol('musicVolume');
    hapticsOn = pick<bool>('haptics') ?? true;
    reduceMotion = pick<bool>('reduceMotion') ?? false;
    _seenTutorials = {
      for (final t in pick<List>('tutorials') ?? const [])
        if (t is String) t,
    };
  }

  /// Writes the whole save as one document (one key, one write).
  void _save() {
    final json = jsonEncode(_toJson());
    _unsaved = true;
    _lastWritten = json;
    // The platform SharedPreferences implementation updates its in-memory
    // cache synchronously. Preserve that behavior for fast app reloads; the
    // ordered queue below is used by stores whose writes may complete out of
    // order (and is covered by the persistence regression test).
    if (_store is SharedPreferencesStore) {
      final write = _store.write(SaveSchema.key, json).then((ok) {
        if (ok && _lastWritten == json) _unsaved = false;
      }, onError: (Object _) {});
      _platformWrites = Future.wait([_platformWrites, write]).then((_) {});
      return;
    }
    final operation = _writeQueue.then((_) async {
      try {
        final ok = await _store.write(SaveSchema.key, json);
        if (ok && _lastWritten == json) _unsaved = false;
      } catch (_) {
        // The next mutation/flush retries the complete current document.
      }
    });
    _writeQueue = operation;
  }

  String? _lastWritten;

  /// Retries persisting the current state (e.g. after a failed write).
  Future<bool> flush() async {
    await _writeQueue;
    await _platformWrites;
    final json = jsonEncode(_toJson());
    _lastWritten = json;
    try {
      final ok = await _store.write(SaveSchema.key, json);
      if (ok) _unsaved = false;
      return ok;
    } catch (_) {
      return false;
    }
  }

  Map<String, dynamic> _toJson() => {
    'schema': SaveSchema.current,
    'coins': _coins,
    'lives': _lives,
    'nextLifeAt': _nextLifeAtMs,
    'unlocked': _unlockedLevel,
    'stars': {for (final e in _stars.entries) '${e.key}': e.value},
    'starSigs': {for (final e in _starSigs.entries) '${e.key}': e.value},
    'completedAt': {for (final e in _completedAt.entries) '${e.key}': e.value},
    'deviceId': deviceId,
    'shuffles': _shuffles,
    'extraBottles': _extraBottles,
    'undos': _undos,
    'dailyClaim': _lastDailyClaim,
    'dailyStreak': _dailyStreak,
    'giftAt': _lastGiftAtMs,
    'giftId': _lastGiftId,
    'adRewardDay': _adRewardDay,
    'adCoinsToday': _adCoinsToday,
    'adLivesToday': _adLivesToday,
    'adRescuesToday': _adRescuesToday,
    'lastAdCoinsAt': _lastAdCoinsAtMs,
    'runs': {for (final e in _runs.entries) '${e.key}': e.value.toJson()},
    if (_runDeletes.isNotEmpty)
      'runDeletes': {for (final e in _runDeletes.entries) '${e.key}': e.value},
    'sound': soundOn,
    'music': musicOn,
    'sfxVolume': sfxVolume,
    'musicVolume': musicVolume,
    'haptics': hapticsOn,
    'reduceMotion': reduceMotion,
    if (_seenTutorials.isNotEmpty) 'tutorials': (_seenTutorials.toList()..sort()),
    'processed': _processed,
    if (_wallet != null || _legacyWallet != null)
      'econ': {
        'uid': _walletUid,
        'wallet': _wallet?.toJson(),
        'offsetMs': _walletOffsetMs,
        'pending': [for (final o in _pendingOps) o.toJson()],
        'legacy': _legacyWallet,
        if (_archived.isNotEmpty) 'archived': _archived,
      },
  };

  /// Save without notifying (inside a transaction: deferred).
  void _persist() {
    if (_txDepth > 0) {
      _txDirty = true;
    } else {
      _save();
    }
  }

  /// Save and notify listeners (inside a transaction: deferred to its end).
  void _commit() {
    if (_txDepth > 0) {
      _txDirty = true;
      return;
    }
    _save();
    notifyListeners();
  }
}
