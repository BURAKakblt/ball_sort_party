import 'dart:math';

/// The server's view of the player's wallet (functions/src/economy.ts
/// `WalletView`). Times are SERVER milliseconds.
class ServerWallet {
  const ServerWallet({
    required this.coins,
    required this.lives,
    required this.nextLifeAtMs,
    required this.shuffles,
    required this.extraBottles,
    required this.undos,
    required this.dailyDay,
    required this.dailyStreak,
    required this.giftAtMs,
    required this.giftId,
    required this.rewardedLevels,
    required this.rev,
    required this.serverNowMs,
    this.escrowCoins = 0,
  });

  final int coins;
  final int lives;
  final int? nextLifeAtMs;
  final int shuffles;
  final int extraBottles;
  final int undos;
  final String? dailyDay;
  final int dailyStreak;
  final int? giftAtMs;
  final String? giftId;
  final Set<int> rewardedLevels;

  /// Migrated coins the server holds back and releases with daily rewards.
  final int escrowCoins;
  final int rev;
  final int serverNowMs;

  /// Parses a reply defensively; null when it isn't a wallet.
  static ServerWallet? fromJson(Object? raw) {
    if (raw is! Map) return null;
    int? opt(String k) => raw[k] is num ? (raw[k] as num).toInt() : null;
    int req(String k) => max(0, opt(k) ?? 0);
    final coins = opt('coins'), rev = opt('rev'), now = opt('serverNowMs');
    if (coins == null || rev == null || now == null) return null;
    return ServerWallet(
      coins: max(0, coins),
      lives: req('lives'),
      nextLifeAtMs: opt('nextLifeAtMs'),
      shuffles: req('shuffles'),
      extraBottles: req('extraBottles'),
      undos: req('undos'),
      dailyDay: raw['dailyDay'] is String ? raw['dailyDay'] as String : null,
      dailyStreak: req('dailyStreak'),
      giftAtMs: opt('giftAtMs'),
      giftId: raw['giftId'] is String ? raw['giftId'] as String : null,
      rewardedLevels: {
        for (final v in (raw['rewardedLevels'] is List ? raw['rewardedLevels'] as List : const []))
          if (v is num) v.toInt(),
      },
      rev: rev,
      serverNowMs: now,
      escrowCoins: req('escrowCoins'),
    );
  }

  Map<String, Object?> toJson() => {
    'coins': coins,
    'lives': lives,
    'nextLifeAtMs': nextLifeAtMs,
    'shuffles': shuffles,
    'extraBottles': extraBottles,
    'undos': undos,
    'dailyDay': dailyDay,
    'dailyStreak': dailyStreak,
    'giftAtMs': giftAtMs,
    'giftId': giftId,
    'rewardedLevels': rewardedLevels.toList()..sort(),
    'rev': rev,
    'serverNowMs': serverNowMs,
    'escrowCoins': escrowCoins,
  };
}

/// Something used up during play (works offline; reported to the server).
enum Consumable { shuffle, extraBottle, undo, life }

/// An economy change recorded on the device and sent to the server later
/// (`syncEconomyOps`). Only things that are safe to do offline:
/// - [Consumable] use — the server refuses it if its balance is empty;
/// - a first-clear level reward — paid only after the server validates it.
/// Coin purchases are never queued: they need the server right away.
class EconomyOp {
  const EconomyOp.consume(this.requestId, Consumable this.kind, {this.issuedAtMs})
    : level = null,
      stars = null,
      reward = 0,
      proof = null;

  const EconomyOp.levelReward(this.requestId, int this.level, int this.stars, this.reward, {this.proof, this.issuedAtMs})
    : kind = null;

  final String requestId;
  final Consumable? kind;
  final int? level;
  final int? stars;

  /// Coins the app EXPECTS for a level reward (display only, never sent).
  final int reward;

  /// How the level was solved (re-played by the server before paying).
  final String? proof;

  /// Device time the op was recorded; the server refuses ops older than 30
  /// days (their idempotency record may have expired).
  final int? issuedAtMs;

  bool get isLevelReward => level != null;

  /// Payload for the server: no amounts.
  Map<String, Object?> toRequest() => {
    'requestId': requestId,
    if (isLevelReward) ...{
      'type': 'levelReward',
      'level': level,
      'stars': stars,
      'proof': proof ?? '',
    } else ...{
      'type': 'consume',
      'kind': kind!.name,
    },
    'issuedAtMs': ?issuedAtMs,
  };

  Map<String, Object?> toJson() => {...toRequest(), if (isLevelReward) 'reward': reward};

  static EconomyOp? fromJson(Object? raw) {
    if (raw is! Map || raw['requestId'] is! String) return null;
    final id = raw['requestId'] as String;
    final issued = raw['issuedAtMs'] is num ? (raw['issuedAtMs'] as num).toInt() : null;
    if (raw['type'] == 'consume') {
      final kind = Consumable.values.where((c) => c.name == raw['kind']).firstOrNull;
      return kind == null ? null : EconomyOp.consume(id, kind, issuedAtMs: issued);
    }
    if (raw['type'] == 'levelReward' && raw['level'] is num && raw['stars'] is num) {
      final proof = raw['proof'];
      return EconomyOp.levelReward(
        id,
        (raw['level'] as num).toInt(),
        (raw['stars'] as num).toInt(),
        raw['reward'] is num ? (raw['reward'] as num).toInt() : 0,
        proof: proof is String && proof.isNotEmpty ? proof : null,
        issuedAtMs: issued,
      );
    }
    return null;
  }
}
