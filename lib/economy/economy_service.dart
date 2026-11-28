import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../cloud/cloud_backend.dart';
import '../cloud/sync_outbox.dart';
import '../data/gift_config.dart';
import '../data/player_progress.dart';
import 'economy_backend.dart';

/// Coin shop items (ids match functions/src/index.ts `SHOP_ITEMS`).
enum ShopItem { oneLife, lifeRefill, extraBottle, shuffle, undoPack }

enum EconomyOutcome {
  success,
  insufficientCoins,

  /// Not possible right now (lives full, inventory full, …); nothing charged.
  notApplicable,

  /// Daily reward / gift already taken (or still cooling down).
  notYet,

  /// The server couldn't be reached: NOTHING happened (no fake success).
  offline,

  /// Another economy request is still running (double tap); ignored.
  busy,
  failed,
}

enum EconomyStatus {
  /// Economy on the device (no server yet, or functions not deployed).
  local,
  connecting,
  online,

  /// Server economy, currently unreachable: play continues, uses are queued.
  offline,
  error,
}

/// Entry point for every economy action in the UI.
///
/// LOCAL economy: delegates to [PlayerProgress] exactly as before.
/// SERVER economy: purchases, daily rewards and gifts are requests to the
/// server (online only, no optimistic grants); item/life uses and level
/// rewards recorded offline are flushed by [flush] once connected.
class EconomyService extends ChangeNotifier {
  EconomyService({
    required this.progress,
    this.autoFlush = true,
    this.flushDelay = const Duration(seconds: 2),
    int Function()? tzOffsetMinutes,
  }) : _tzOffset = tzOffsetMinutes ?? (() => DateTime.now().timeZoneOffset.inMinutes) {
    progress.addListener(_onProgressChange);
  }

  final PlayerProgress progress;
  final bool autoFlush;
  final Duration flushDelay;
  final int Function() _tzOffset;

  EconomyBackend? _backend;
  String? _uid;
  EconomyStatus _status = EconomyStatus.local;
  String? _detail = 'Ekonomi bu cihazda';
  bool _deployed = true;
  bool _flushing = false;
  bool _requesting = false;
  int _failures = 0;
  Timer? _timer;

  bool get isServer => progress.serverEconomy;

  /// A server request is in flight (UI shows progress, ignores taps).
  bool get isBusy => _requesting;
  EconomyStatus get status => _status;
  String? get detail => _detail;
  int get pendingOps => progress.pendingEconomyOps.length;

  void _set(EconomyStatus s, [String? detail]) {
    if (_status == s && _detail == detail) return;
    _status = s;
    _detail = detail;
    if (kDebugMode) debugPrint('[economy] ${s.name}${detail == null ? '' : ' — $detail'}');
    notifyListeners();
  }

  // ---------------------------------------------------------------- connection

  /// Connects the server once the player is signed in. [progressSynced]:
  /// the first switch waits for a successful progress upload, because the
  /// server caps the imported balance by the levels it can see.
  Future<void> attach(EconomyBackend backend, String uid, {required bool progressSynced}) async {
    // Never send one account's queued ops (or purchases) to another account.
    if (isServer && progress.serverEconomyUid != uid) {
      _backend = null;
      _set(EconomyStatus.error, 'Kayıtlı ekonomi başka bir hesaba ait — işlemler gönderilmedi');
      return;
    }
    _backend = backend;
    _uid = uid;
    return connect(progressSynced: progressSynced);
  }

  Future<void> connect({required bool progressSynced}) async {
    final b = _backend, uid = _uid;
    if (b == null || uid == null || !_deployed) return;
    if (!isServer) {
      if (!progressSynced) return;
      _set(EconomyStatus.connecting, 'Sunucu ekonomisine bağlanıyor…');
      try {
        final reply = await b.getEconomy(legacy: progress.legacyWalletForMigration());
        progress.enterServerEconomy(uid, reply.wallet);
        _set(EconomyStatus.online, reply.created ? 'Bakiyen sunucuya taşındı' : null);
      } on EconomyUnavailable {
        // Functions not deployed: stay on the local economy, silently.
        _deployed = false;
        _set(EconomyStatus.local, 'Sunucu ekonomisi henüz etkin değil — ekonomi bu cihazda');
        return;
      } on TransientCloudError {
        _set(EconomyStatus.local, 'Sunucuya ulaşılamadı — ekonomi şimdilik bu cihazda');
        return; // retried on the next successful progress sync
      } catch (e) {
        debugPrint('[economy] connect failed: $e');
        _set(EconomyStatus.local, 'Sunucu ekonomisi başlatılamadı — ekonomi bu cihazda');
        return;
      }
    }
    await flush();
  }

  /// Refreshes the wallet from the server (e.g. when the app resumes).
  Future<void> refresh() async {
    final b = _backend;
    if (b == null || !isServer) return;
    try {
      progress.applyServerWallet((await b.getEconomy()).wallet);
      _set(EconomyStatus.online);
    } on TransientCloudError {
      _set(EconomyStatus.offline, 'Çevrimdışı — kullanımlar cihazda bekliyor');
    } catch (e) {
      debugPrint('[economy] refresh failed: $e');
    }
  }

  void _onProgressChange() {
    if (!autoFlush || !isServer || _backend == null || _flushing) return;
    if (progress.pendingEconomyOps.isEmpty) return;
    _schedule(flushDelay);
  }

  void _schedule(Duration delay) {
    _timer?.cancel();
    _timer = Timer(delay, flush);
  }

  /// Sends queued offline ops (in order). Never throws.
  Future<void> flush() async {
    final b = _backend;
    if (b == null || !isServer || _flushing) return;
    final ops = progress.pendingEconomyOps;
    if (ops.isEmpty) {
      if (_status != EconomyStatus.online) _set(EconomyStatus.online);
      return;
    }
    _flushing = true;
    var waiting = false;
    try {
      for (var i = 0; i < ops.length; i += 50) {
        final chunk = ops.sublist(i, min(ops.length, i + 50));
        final reply = await b.syncOps(chunk);
        final resolved = {
          for (final op in chunk)
            if (reply.statuses[op.requestId] case final s? when s != OpStatus.retry) op.requestId,
        };
        waiting |= resolved.length < chunk.length;
        progress.applyServerWallet(reply.wallet, resolved: resolved);
      }
      _failures = 0;
      _set(EconomyStatus.online, waiting ? 'Bazı ödüller ilerleme eşitlenince onaylanacak' : null);
      // Rewards waiting for the progress upload are retried after the next
      // sync (onProgressSynced) or, at the latest, after this delay.
      if (waiting && autoFlush) _schedule(const Duration(seconds: 30));
    } on TransientCloudError {
      _failures++;
      _set(EconomyStatus.offline, 'Çevrimdışı — kullanımlar ve ödüller cihazda bekliyor');
      if (autoFlush) _schedule(SyncOutbox.backoff(_failures));
    } on EconomyRefused catch (e) {
      if (e.wallet != null) progress.applyServerWallet(e.wallet!);
      _set(EconomyStatus.error, 'Sunucu işlemi reddetti (${e.reason})');
    } catch (e) {
      _failures++;
      debugPrint('[economy] flush failed: $e');
      _set(EconomyStatus.error, 'Eşitleme hatası — işlemler cihazda bekliyor');
      if (autoFlush) _schedule(SyncOutbox.backoff(_failures));
    } finally {
      _flushing = false;
    }
  }

  // ---------------------------------------------------------------- actions

  Future<EconomyOutcome> _server(Future<EconomyReply> Function(String id) send, String id,
      {void Function(EconomyReply r)? onOk}) async {
    final b = _backend;
    if (b == null) return EconomyOutcome.offline;
    if (_requesting) return EconomyOutcome.busy;
    _requesting = true;
    notifyListeners();
    try {
      return await _send(send, id, onOk: onOk);
    } finally {
      _requesting = false;
      notifyListeners();
    }
  }

  Future<EconomyOutcome> _send(Future<EconomyReply> Function(String id) send, String id,
      {void Function(EconomyReply r)? onOk}) async {
    // One automatic retry with the SAME id: safe, the server is idempotent.
    for (var attempt = 0;; attempt++) {
      try {
        final reply = await send(id);
        progress.applyServerWallet(reply.wallet);
        onOk?.call(reply);
        if (_status != EconomyStatus.online) _set(EconomyStatus.online);
        return EconomyOutcome.success;
      } on EconomyRefused catch (e) {
        if (e.wallet != null) progress.applyServerWallet(e.wallet!);
        return switch (e.reason) {
          'insufficient-coins' => EconomyOutcome.insufficientCoins,
          'not-applicable' || 'out-of-stock' => EconomyOutcome.notApplicable,
          'cooldown' || 'already-claimed' => EconomyOutcome.notYet,
          _ => EconomyOutcome.failed,
        };
      } on TransientCloudError {
        if (attempt == 0) continue;
        _set(EconomyStatus.offline, 'Çevrimdışı — satın alma için bağlantı gerekli');
        return EconomyOutcome.offline;
      } on EconomyUnavailable {
        return EconomyOutcome.offline;
      } catch (e) {
        debugPrint('[economy] request failed: $e');
        return EconomyOutcome.failed;
      }
    }
  }

  /// Buys a shop item with coins.
  Future<EconomyOutcome> buy(ShopItem item) async {
    if (isServer) return _server((id) => _backend!.purchase(item.name, id), progress.newRequestId('buy'));
    if ((item == ShopItem.oneLife || item == ShopItem.lifeRefill) && !progress.canBuyLife) {
      return EconomyOutcome.notApplicable;
    }
    final ok = switch (item) {
      ShopItem.oneLife => progress.buyOneLife(),
      ShopItem.lifeRefill => progress.buyLifeRefill(),
      ShopItem.extraBottle => progress.buyExtraBottle(),
      ShopItem.shuffle => progress.buyShuffle(),
      ShopItem.undoPack => progress.buyUndoPack(),
    };
    return ok ? EconomyOutcome.success : EconomyOutcome.insufficientCoins;
  }

  /// Server economy only: pays the coin rescue for one failure. [requestId]
  /// identifies the failure, so a retry (or a crash before the board was
  /// updated) is never charged twice.
  Future<EconomyOutcome> payRescue(int level, String requestId) {
    if (!isServer) return Future.value(EconomyOutcome.failed);
    return _server((id) => _backend!.rescue(level, id), requestId);
  }

  /// Returns the coins granted (0 when not granted) and the outcome.
  Future<(EconomyOutcome, int)> claimDaily() async {
    if (!isServer) {
      final amount = progress.claimDaily();
      return (amount > 0 ? EconomyOutcome.success : EconomyOutcome.notYet, amount);
    }
    var amount = 0;
    final outcome = await _server(
      (id) => _backend!.claimDaily(id, _tzOffset()),
      progress.newRequestId('daily'),
      onOk: (r) => amount = (r.result['amount'] as num?)?.toInt() ?? 0,
    );
    return (outcome, amount);
  }

  Future<(EconomyOutcome, GiftReward?)> openGift(Random random) async {
    if (!isServer) {
      final gift = progress.openGift(random);
      return (gift == null ? EconomyOutcome.notYet : EconomyOutcome.success, gift);
    }
    GiftReward? gift;
    final outcome = await _server(
      (id) => _backend!.openGift(id),
      progress.newRequestId('gift'),
      onOk: (r) => gift = GiftConfig.byId(r.result['giftId'] as String?),
    );
    return (outcome, gift);
  }

  @override
  void dispose() {
    _timer?.cancel();
    progress.removeListener(_onProgressChange);
    super.dispose();
  }
}

/// Turkish message for an outcome that isn't a success.
String economyMessage(EconomyOutcome o) => switch (o) {
  EconomyOutcome.success => 'Tamam',
  EconomyOutcome.insufficientCoins => 'Yeterli altının yok',
  EconomyOutcome.notApplicable => 'Şu an alınamıyor — altın harcanmadı',
  EconomyOutcome.notYet => 'Henüz hazır değil',
  EconomyOutcome.offline => 'Bağlantı yok — işlem yapılmadı, altın harcanmadı',
  EconomyOutcome.busy => 'İşlem sürüyor…',
  EconomyOutcome.failed => 'İşlem tamamlanamadı — altın harcanmadı',
};
