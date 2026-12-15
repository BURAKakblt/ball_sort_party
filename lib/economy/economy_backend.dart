import 'wallet.dart';

/// Reply to one economy request.
class EconomyReply {
  const EconomyReply({
    required this.wallet,
    this.result = const {},
    this.replayed = false,
  });

  final ServerWallet wallet;
  final Map<String, Object?> result;

  /// The server had already processed this request id (nothing charged again).
  final bool replayed;
}

/// Server verdict for one queued [EconomyOp].
enum OpStatus {
  ok,

  /// Final refusal (e.g. nothing left to consume, reward already paid).
  rejected,

  /// Not yet (progress not synced, rate limit): keep it queued.
  retry,

  /// The request id belongs to a different operation; drop it.
  conflict,
}

class SyncOpsReply {
  const SyncOpsReply({
    required this.wallet,
    required this.statuses,
    this.retryAfter,
  });

  final ServerWallet wallet;
  final Map<String, OpStatus> statuses;

  /// Earliest time a `retry` op may succeed (rate limit), when known.
  final Duration? retryAfter;
}

class WalletReply {
  const WalletReply({required this.wallet, required this.created});

  final ServerWallet wallet;

  /// True when this call created the wallet (one-time migration).
  final bool created;
}

/// A short-lived, server-issued binding for one rewarded-ad impression.
/// The client may pass it to AdMob only; it cannot create a grant itself.
class AdRewardSession {
  const AdRewardSession({
    required this.id,
    required this.customData,
    required this.userId,
  });

  final String id;
  final String customData;
  final String userId;
}

/// The server refused the operation; nothing was changed. [wallet] is the
/// server's current wallet when it sent one.
class EconomyRefused implements Exception {
  const EconomyRefused(this.reason, [this.wallet, this.retryAfter]);

  /// insufficient-coins, not-applicable, cooldown, already-claimed,
  /// out-of-stock, not-initialized, rate-limited, expired, …
  final String reason;
  final ServerWallet? wallet;

  /// For rate-limited: when to try again.
  final Duration? retryAfter;

  @override
  String toString() => 'EconomyRefused: $reason';
}

/// The economy functions are not deployed in this project (yet).
class EconomyUnavailable implements Exception {
  const EconomyUnavailable(this.message);
  final String message;
  @override
  String toString() => 'EconomyUnavailable: $message';
}

/// Server-authoritative economy (Cloud Functions, functions/src/index.ts).
/// The client only REQUESTS changes; prices and rewards are decided there.
///
/// Errors: [EconomyRefused], [EconomyUnavailable], and the cloud errors
/// `TransientCloudError` (offline, retry) / `PermanentCloudError`.
abstract interface class EconomyBackend {
  /// Returns the wallet, creating it on first use from [legacy] (the local
  /// pre-server save, imported once with server-side caps).
  Future<WalletReply> getEconomy({Map<String, Object?>? legacy});

  /// item: oneLife, lifeRefill, extraBottle, shuffle, undoPack.
  Future<EconomyReply> purchase(String item, String requestId);
  Future<EconomyReply> rescue(int level, String requestId);
  Future<EconomyReply> claimDaily(String requestId, int tzOffsetMinutes);
  Future<EconomyReply> openGift(String requestId);
  Future<AdRewardSession?> createAdRewardSession(String rewardType);

  /// True only after the SSV endpoint has verified Google's signature and
  /// applied the server-side wallet mutation.
  Future<bool> isAdRewardCredited(String sessionId);
  Future<SyncOpsReply> syncOps(List<EconomyOp> ops);
}
