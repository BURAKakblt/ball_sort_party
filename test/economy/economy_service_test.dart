import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:ball_sort_party/cloud/cloud_backend.dart';
import 'package:ball_sort_party/data/economy_config.dart';
import 'package:ball_sort_party/data/gift_config.dart';
import 'package:ball_sort_party/data/player_progress.dart';
import 'package:ball_sort_party/economy/economy_backend.dart';
import 'package:ball_sort_party/economy/economy_service.dart';
import 'package:ball_sort_party/economy/wallet.dart';
import 'package:ball_sort_party/game/levels/level_data.dart';
import 'package:flutter_test/flutter_test.dart';

import '../data/persistence_test.dart' show MemoryStore;

/// A small in-memory stand-in for functions/src (idempotent by request id,
/// prices decided here, never trusts the client). The real rules are tested
/// against the Emulator Suite in functions/test.
class FakeServer implements EconomyBackend {
  FakeServer(this.now);

  final DateTime Function() now;
  bool online = true;
  bool deployed = true;
  int transientFailures = 0;
  Map<String, Object?>? receivedLegacy;
  final cleared = <int>{};
  final processed = <String, String>{};
  final calls = <String>[];

  int coins = 0, lives = 5, shuffles = 0, extraBottles = 0, undos = 0, rev = 0;
  final rewarded = <int>{};
  bool created = false;

  ServerWallet get wallet => ServerWallet(
    coins: coins,
    lives: lives,
    nextLifeAtMs: null,
    shuffles: shuffles,
    extraBottles: extraBottles,
    undos: undos,
    dailyDay: null,
    dailyStreak: 0,
    giftAtMs: null,
    giftId: null,
    rewardedLevels: {...rewarded},
    rev: rev,
    serverNowMs: now().millisecondsSinceEpoch,
  );

  void _gate(String call) {
    calls.add(call);
    if (!deployed) throw const EconomyUnavailable('not deployed');
    if (!online) throw const TransientCloudError('offline');
    if (transientFailures > 0) {
      transientFailures--;
      throw const TransientCloudError('timeout');
    }
  }

  @override
  Future<WalletReply> getEconomy({Map<String, Object?>? legacy}) async {
    _gate('getEconomy');
    if (!created) {
      created = true;
      receivedLegacy = legacy;
      // Same cap idea as the server: never more than plausibly earned.
      final cap = 200 + 500 + cleared.fold<int>(0, (a, l) => a + EconomyConfig.levelReward(l, kLevels.length));
      coins = min((legacy?['coins'] as int?) ?? 200, cap);
      shuffles = min((legacy?['shuffles'] as int?) ?? 3, 10);
      extraBottles = min((legacy?['extraBottles'] as int?) ?? 2, 10);
      undos = min((legacy?['undos'] as int?) ?? 5, 10);
      lives = min((legacy?['lives'] as int?) ?? 5, 5);
      rewarded.addAll(cleared);
      rev = 1;
      return WalletReply(wallet: wallet, created: true);
    }
    return WalletReply(wallet: wallet, created: false);
  }

  Future<EconomyReply> _op(String id, String fp, void Function() apply) async {
    _gate(fp);
    if (processed[id] case final prior?) {
      if (prior != fp) throw const PermanentCloudError('request-conflict');
      return EconomyReply(wallet: wallet, replayed: true);
    }
    apply();
    rev++;
    processed[id] = fp;
    return EconomyReply(wallet: wallet);
  }

  void _charge(int cost) {
    if (coins < cost) throw EconomyRefused('insufficient-coins', wallet);
    coins -= cost;
  }

  @override
  Future<EconomyReply> purchase(String item, String requestId) => _op(requestId, 'buy:$item', () {
    switch (item) {
      case 'shuffle':
        _charge(EconomyConfig.shufflePrice);
        shuffles++;
      case 'extraBottle':
        _charge(EconomyConfig.extraBottlePrice);
        extraBottles++;
      case 'undoPack':
        _charge(EconomyConfig.undoPackPrice);
        undos += EconomyConfig.undoPackSize;
      case 'oneLife':
        if (lives >= 5) throw EconomyRefused('not-applicable', wallet);
        _charge(EconomyConfig.oneLifePrice);
        lives++;
      default:
        throw EconomyRefused('not-applicable', wallet);
    }
  });

  @override
  Future<EconomyReply> rescue(int level, String requestId) =>
      _op(requestId, 'rescue:$level', () => _charge(EconomyConfig.rescueWithCoinsPrice));

  @override
  Future<EconomyReply> claimDaily(String requestId, int tz) async {
    final r = await _op(requestId, 'daily', () => coins += 50);
    return EconomyReply(wallet: r.wallet, result: {'amount': 50}, replayed: r.replayed);
  }

  @override
  Future<EconomyReply> openGift(String requestId) async {
    final r = await _op(requestId, 'gift', () => coins += 100);
    return EconomyReply(wallet: r.wallet, result: {'giftId': 'coins100'}, replayed: r.replayed);
  }

  @override
  Future<SyncOpsReply> syncOps(List<EconomyOp> ops) async {
    _gate('syncOps');
    final statuses = <String, OpStatus>{};
    for (final op in ops) {
      if (processed.containsKey(op.requestId)) {
        statuses[op.requestId] = OpStatus.ok;
        continue;
      }
      if (op.isLevelReward) {
        if (rewarded.contains(op.level)) {
          statuses[op.requestId] = OpStatus.rejected;
        } else if (!cleared.contains(op.level)) {
          statuses[op.requestId] = OpStatus.retry;
          continue;
        } else {
          rewarded.add(op.level!);
          coins += EconomyConfig.levelReward(op.level!, kLevels.length); // amount decided here
          statuses[op.requestId] = OpStatus.ok;
        }
      } else {
        final ok = switch (op.kind!) {
          Consumable.shuffle => shuffles > 0 && (shuffles-- > 0),
          Consumable.extraBottle => extraBottles > 0 && (extraBottles-- > 0),
          Consumable.undo => undos > 0 && (undos-- > 0),
          Consumable.life => lives > 0 && (lives-- > 0),
        };
        statuses[op.requestId] = ok ? OpStatus.ok : OpStatus.rejected;
      }
      processed[op.requestId] = 'op';
      rev++;
    }
    return SyncOpsReply(wallet: wallet, statuses: statuses);
  }
}

void main() {
  late MemoryStore store;
  late DateTime now;
  late FakeServer server;
  DateTime clock() => now;
  PlayerProgress open() => PlayerProgress.withStore(store, clock: clock);
  EconomyService service(PlayerProgress p) => EconomyService(progress: p, autoFlush: false, tzOffsetMinutes: () => 180);
  Future<void> settle() => Future<void>.delayed(Duration.zero);

  setUp(() {
    store = MemoryStore();
    now = DateTime(2026, 11, 29, 12);
    server = FakeServer(clock);
  });

  Future<(PlayerProgress, EconomyService)> online({void Function(PlayerProgress p)? before}) async {
    final p = open();
    before?.call(p);
    final e = service(p);
    await e.attach(server, 'uid-1', progressSynced: true);
    return (p, e);
  }

  group('shared config', () {
    test('functions/src/economy.json matches the app economy', () {
      final json = jsonDecode(File('functions/src/economy.json').readAsStringSync()) as Map<String, dynamic>;
      expect(json['startingCoins'], EconomyConfig.startingCoins);
      expect(json['startingShuffles'], EconomyConfig.startingShuffles);
      expect(json['startingExtraBottles'], EconomyConfig.startingExtraBottles);
      expect(json['startingUndos'], EconomyConfig.startingUndos);
      expect(json['maxLives'], EconomyConfig.maxLives);
      expect(json['lifeRegenMinutes'], EconomyConfig.lifeRegen.inMinutes);
      expect(json['levelCount'], kLevels.length);
      expect(json['levelRewardMin'], EconomyConfig.levelRewardMin);
      expect(json['levelRewardMax'], EconomyConfig.levelRewardMax);
      expect(json['dailyLoginReward'], EconomyConfig.dailyLoginReward);
      expect(json['undoPackSize'], EconomyConfig.undoPackSize);
      expect(json['giftCooldownHours'], EconomyConfig.giftCooldown.inHours);
      final prices = json['prices'] as Map<String, dynamic>;
      expect(prices['oneLife'], EconomyConfig.oneLifePrice);
      expect(prices['fullLives'], EconomyConfig.fullLivesPrice);
      expect(prices['extraBottle'], EconomyConfig.extraBottlePrice);
      expect(prices['shuffle'], EconomyConfig.shufflePrice);
      expect(prices['undoPack'], EconomyConfig.undoPackPrice);
      expect(prices['rescueWithCoins'], EconomyConfig.rescueWithCoinsPrice);
      expect(
        [for (final g in json['giftPool'] as List) '${g['id']}/${g['kind']}/${g['amount']}/${g['weight']}'],
        [for (final g in GiftConfig.pool) '${g.id}/${g.kind.name}/${g.amount}/${g.weight}'],
      );
    });
  });

  group('local economy (no server)', () {
    test('without a backend everything works on the device as before', () async {
      final p = open();
      final e = service(p);
      expect(await e.buy(ShopItem.shuffle), EconomyOutcome.success);
      expect(p.coins, 50);
      expect(p.shuffles, 4);
      expect((await e.claimDaily()).$2, 50);
      expect(p.serverEconomy, isFalse);
    });

    test('functions not deployed → stays local, nothing changes', () async {
      server.deployed = false;
      final (p, e) = await online();
      expect(p.serverEconomy, isFalse);
      expect(e.status, EconomyStatus.local);
      expect(p.coins, 200);
      expect(await e.buy(ShopItem.undoPack), EconomyOutcome.success, reason: 'local shop still works');
    });

    test('waits for the first progress upload before switching', () async {
      final p = open();
      final e = service(p);
      await e.attach(server, 'uid-1', progressSynced: false);
      expect(server.calls, isEmpty);
      expect(p.serverEconomy, isFalse);
    });
  });

  group('migration', () {
    test('local balances are offered once; the server decides; backup kept', () async {
      final (p, e) = await online(before: (p) {
        p.completeLevel(1, 3); // +20 → 220
        p.useShuffle(); // 2
      });
      expect(server.receivedLegacy?['coins'], 220);
      expect(server.receivedLegacy?['shuffles'], 2);
      expect(p.serverEconomy, isTrue);
      expect(p.coins, 220);
      expect(p.legacyWalletBackup?['coins'], 220, reason: 'old local values kept');
      expect(e.status, EconomyStatus.online);
    });

    test('an inflated local balance is capped by the server', () async {
      store.data['player_progress'] = jsonEncode({'schema': 3, 'coins': 999999, 'shuffles': 500});
      final (p, _) = await online();
      expect(p.coins, 700);
      expect(p.shuffles, 10);
      expect(p.legacyWalletBackup?['coins'], 999999);
    });

    test('server mode survives an app restart', () async {
      await online();
      await settle();
      final again = open();
      expect(again.serverEconomy, isTrue);
      expect(again.coins, 200);
    });
  });

  group('server economy: purchases need the server', () {
    test('success only after the server confirmed; amounts from the server', () async {
      final (p, e) = await online();
      expect(await e.buy(ShopItem.extraBottle), EconomyOutcome.success);
      expect(p.coins, 0);
      expect(p.extraBottles, 3);
    });

    test('offline: nothing is bought, nothing is charged', () async {
      final (p, e) = await online();
      server.online = false;
      expect(await e.buy(ShopItem.shuffle), EconomyOutcome.offline);
      expect(p.coins, 200);
      expect(p.shuffles, 3);
      expect((await e.claimDaily()).$1, EconomyOutcome.offline);
      expect((await e.openGift(Random(1))).$2, isNull);
      expect(p.coins, 200, reason: 'no optimistic daily reward or gift');
    });

    test('a timeout is retried once with the SAME request id (charged once)', () async {
      final (p, e) = await online();
      server.transientFailures = 1;
      expect(await e.buy(ShopItem.shuffle), EconomyOutcome.success);
      expect(p.coins, 50);
      expect(server.processed.length, 1);
    });

    test('insufficient coins → refused, the real wallet is shown', () async {
      final (p, e) = await online();
      server.coins = 10;
      expect(await e.buy(ShopItem.shuffle), EconomyOutcome.insufficientCoins);
      expect(p.coins, 10);
    });

    test('local-only grants are disabled on the server economy', () async {
      final (p, _) = await online();
      p.addCoins(1000);
      p.addLives(3);
      expect(p.claimDaily(), 0);
      expect(p.openGift(Random(1)), isNull);
      expect(p.spend(10, () => true), isFalse);
      expect(p.coins, 200);
    });

    test('a double tap while a request runs is ignored', () async {
      final (_, e) = await online();
      final first = e.buy(ShopItem.undoPack);
      expect(await e.buy(ShopItem.undoPack), EconomyOutcome.busy);
      expect(await first, EconomyOutcome.success);
      expect(server.processed.length, 1);
    });

    test('rescue: paid once per failure id', () async {
      final (p, e) = await online();
      expect(await e.payRescue(3, 'rescue:3:abc'), EconomyOutcome.success);
      expect(await e.payRescue(3, 'rescue:3:abc'), EconomyOutcome.success);
      expect(p.coins, 0);
    });
  });

  group('server economy: offline play', () {
    test('items and lives are usable offline, queued, and survive a restart', () async {
      final (p, e) = await online();
      server.online = false;
      expect(p.useShuffle(), isTrue);
      expect(p.useUndo(), isTrue);
      expect(p.loseLife(), isTrue);
      expect(p.shuffles, 2);
      expect(p.lives, 4);
      expect(p.pendingEconomyOps, hasLength(3));
      await e.flush();
      expect(e.status, EconomyStatus.offline);
      expect(p.pendingEconomyOps, hasLength(3), reason: 'kept for later');
      await settle();

      // App restarted, connection back.
      final p2 = open();
      expect(p2.pendingEconomyOps, hasLength(3));
      expect(p2.shuffles, 2);
      server.online = true;
      final e2 = service(p2);
      await e2.attach(server, 'uid-1', progressSynced: true);
      expect(p2.pendingEconomyOps, isEmpty);
      expect([server.shuffles, server.undos, server.lives], [2, 4, 4]);
      expect(p2.shuffles, 2);
    });

    test('a use the server can not cover is dropped and the view follows the server', () async {
      final (p, e) = await online();
      server.online = false;
      p.useShuffle();
      server
        ..online = true
        ..shuffles = 0; // e.g. used up on another device meanwhile
      await e.flush();
      expect(p.pendingEconomyOps, isEmpty);
      expect(p.shuffles, 0);
    });

    test('offline level reward: pending, never added locally, paid once after validation', () async {
      final (p, e) = await online();
      server.online = false;
      expect(p.completeLevel(1, 3), 20);
      expect(p.coins, 200, reason: 'not credited before the server accepts it');
      expect(p.pendingRewardCoins, 20);
      expect(p.isRewardPending(1), isTrue);

      server.online = true;
      await e.flush();
      expect(p.isRewardPending(1), isTrue, reason: 'progress not uploaded yet → retry');

      server.cleared.add(1); // progress sync uploaded the clear
      await e.flush();
      expect(p.isRewardPending(1), isFalse);
      expect(p.coins, 220);

      // Replaying the level never queues it again.
      expect(p.completeLevel(1, 3), 0);
      expect(p.pendingEconomyOps, isEmpty);
    });

    test('a level already paid on another device is not queued', () async {
      final (p, e) = await online();
      server
        ..cleared.add(2)
        ..rewarded.add(2)
        ..rev += 1;
      await e.refresh();
      expect(p.completeLevel(2, 3), 0);
      expect(p.pendingEconomyOps, isEmpty);
    });

    test('queued ops are never sent to a different account', () async {
      final (p, _) = await online();
      server.online = false;
      p.useShuffle();
      server.online = true;
      final other = service(p);
      await other.attach(server, 'uid-2', progressSynced: true);
      expect(other.status, EconomyStatus.error);
      expect(p.pendingEconomyOps, hasLength(1));
      expect(await other.buy(ShopItem.shuffle), EconomyOutcome.offline);
      expect(server.shuffles, 3);
    });

    test('an older wallet never overwrites a newer one', () async {
      final (p, e) = await online();
      await e.buy(ShopItem.shuffle); // rev 2, coins 50
      final stale = ServerWallet.fromJson({...server.wallet.toJson(), 'coins': 999, 'rev': 1})!;
      p.applyServerWallet(stale);
      expect(p.coins, 50);
    });
  });
}
