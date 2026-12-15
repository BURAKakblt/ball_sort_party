import 'package:cloud_functions/cloud_functions.dart';

import '../cloud/cloud_backend.dart';
import 'economy_backend.dart';
import 'wallet.dart';

/// [EconomyBackend] over callable Cloud Functions (functions/src/index.ts).
class FunctionsEconomyBackend implements EconomyBackend {
  FunctionsEconomyBackend(this._functions);

  /// Must match `setGlobalOptions({region})` in functions/src/index.ts.
  static const region = 'europe-west1';

  final FirebaseFunctions _functions;

  static const _transient = {
    'unavailable',
    'deadline-exceeded',
    'aborted',
    'internal',
    'resource-exhausted',
    'cancelled',
    'unknown',
  };

  Future<Map<String, Object?>> _call(
    String name,
    Map<String, Object?> data,
  ) async {
    try {
      final result = await _functions
          .httpsCallable(
            name,
            options: HttpsCallableOptions(timeout: const Duration(seconds: 20)),
          )
          .call<Object?>(data);
      final body = result.data;
      if (body is! Map) throw PermanentCloudError('$name: unexpected reply');
      return body.cast<String, Object?>();
    } on FirebaseFunctionsException catch (e) {
      final details = e.details is Map ? e.details as Map : const {};
      final reason = details['reason'];
      if ((e.code == 'failed-precondition' || e.code == 'resource-exhausted') &&
          reason is String) {
        final wait = details['retryAfterMs'];
        throw EconomyRefused(
          reason,
          ServerWallet.fromJson(details['wallet']),
          wait is num ? Duration(milliseconds: wait.toInt()) : null,
        );
      }
      if (e.code == 'not-found' || e.code == 'unimplemented') {
        throw EconomyUnavailable('$name: ${e.code}');
      }
      if (_transient.contains(e.code)) {
        throw TransientCloudError('functions/${e.code}');
      }
      throw PermanentCloudError(
        'functions/${e.code}${reason is String ? ' ($reason)' : ''}',
      );
    }
  }

  ServerWallet _wallet(Map<String, Object?> body) =>
      ServerWallet.fromJson(body['wallet']) ??
      (throw const PermanentCloudError('reply without wallet'));

  Future<EconomyReply> _op(String name, Map<String, Object?> data) async {
    // issuedAtMs isn't part of the request identity; it lets the server refuse
    // requests older than their idempotency record.
    final body = await _call(name, {
      ...data,
      'issuedAtMs': DateTime.now().millisecondsSinceEpoch,
    });
    return EconomyReply(
      wallet: _wallet(body),
      result: body['result'] is Map
          ? (body['result'] as Map).cast<String, Object?>()
          : const {},
      replayed: body['replayed'] == true,
    );
  }

  @override
  Future<WalletReply> getEconomy({Map<String, Object?>? legacy}) async {
    final body = await _call('getEconomy', {'legacy': ?legacy});
    return WalletReply(wallet: _wallet(body), created: body['created'] == true);
  }

  @override
  Future<EconomyReply> purchase(String item, String requestId) =>
      _op('purchaseWithCoins', {'requestId': requestId, 'item': item});

  @override
  Future<EconomyReply> rescue(int level, String requestId) =>
      _op('rescueWithCoins', {'requestId': requestId, 'level': level});

  @override
  Future<EconomyReply> claimDaily(String requestId, int tzOffsetMinutes) => _op(
    'claimDailyReward',
    {'requestId': requestId, 'tzOffsetMinutes': tzOffsetMinutes},
  );

  @override
  Future<EconomyReply> openGift(String requestId) =>
      _op('openGift', {'requestId': requestId});

  @override
  Future<AdRewardSession?> createAdRewardSession(String rewardType) async {
    final body = await _call('createAdRewardSession', {
      'rewardType': rewardType,
    });
    if (body['enabled'] != true) return null;
    final id = body['sessionId'];
    final customData = body['customData'];
    final userId = body['userId'];
    if (id is! String || customData is! String || userId is! String) {
      throw const PermanentCloudError('createAdRewardSession: malformed reply');
    }
    return AdRewardSession(id: id, customData: customData, userId: userId);
  }

  @override
  Future<bool> isAdRewardCredited(String sessionId) async {
    final body = await _call('getAdRewardSession', {'sessionId': sessionId});
    return body['credited'] == true;
  }

  @override
  Future<SyncOpsReply> syncOps(List<EconomyOp> ops) async {
    final body = await _call('syncEconomyOps', {
      'ops': [for (final o in ops) o.toRequest()],
    });
    final statuses = <String, OpStatus>{};
    int? waitMs;
    for (final r
        in (body['results'] is List ? body['results'] as List : const [])) {
      if (r is! Map || r['requestId'] is! String) continue;
      final s = OpStatus.values.where((v) => v.name == r['status']).firstOrNull;
      if (s != null) statuses[r['requestId'] as String] = s;
      final w = r['retryAfterMs'];
      if (w is num) {
        waitMs = waitMs == null
            ? w.toInt()
            : (w.toInt() < waitMs ? w.toInt() : waitMs);
      }
    }
    return SyncOpsReply(
      wallet: _wallet(body),
      statuses: statuses,
      retryAfter: waitMs == null ? null : Duration(milliseconds: waitMs),
    );
  }
}
