// Pure rule tests (no emulator): prices, rewards, time, caps, migration.
import assert from 'node:assert/strict';
import { test } from 'node:test';

import * as eco from '../src/economy';

const T0 = Date.UTC(2026, 10, 29, 12, 0, 0);
const H = 3_600_000;
const fresh = (over: Partial<eco.EconomyState> = {}) => ({ ...eco.newState(T0), ...over });
const rejects = (fn: () => unknown, reason: string) =>
  assert.throws(fn, (e: unknown) => e instanceof eco.EconomyError && e.reason === reason);

test('new wallet matches the shared starting values', () => {
  const s = eco.newState(T0);
  assert.equal(s.coins, eco.cfg.startingCoins);
  assert.equal(s.lives, eco.cfg.maxLives);
  assert.deepEqual([s.shuffles, s.extraBottles, s.undos], [3, 2, 5]);
});

test('level reward scales 20 → 50 like the app', () => {
  assert.equal(eco.levelReward(1), 20);
  assert.equal(eco.levelReward(50), 50);
  assert.equal(eco.levelReward(25), Math.round(20 + 30 * (24 / 49)));
});

test('prices come from the server config, never from the request', () => {
  const o = eco.purchase(fresh({ coins: 1000 }), 'extraBottle', T0);
  assert.equal(o.state.coins, 800);
  assert.equal(o.state.extraBottles, 3);
  assert.deepEqual(o.delta, { coins: -200, extraBottles: 1 });
  assert.equal(eco.purchase(fresh({ coins: 1000 }), 'undoPack', T0).state.undos, 10);
  assert.equal(eco.purchase(fresh({ coins: 1000 }), 'rescue', T0).state.coins, 800);
});

test('cannot spend more coins than owned', () => {
  rejects(() => eco.purchase(fresh({ coins: 149 }), 'shuffle', T0), 'insufficient-coins');
  rejects(() => eco.purchase(fresh({ coins: 0 }), 'rescue', T0), 'insufficient-coins');
});

test('buying lives: not when full, refill price is capped', () => {
  rejects(() => eco.purchase(fresh({ coins: 999 }), 'oneLife', T0), 'not-applicable');
  const s = fresh({ coins: 1000, lives: 0, nextLifeAtMs: T0 + 10 * 60_000 });
  const o = eco.purchase(s, 'lifeRefill', T0);
  assert.equal(o.state.lives, 5);
  assert.equal(o.state.coins, 1000 - 600);
  assert.equal(o.state.nextLifeAtMs, null);
  assert.equal(eco.refillPrice(4), 150);
});

test('inventory is capped (no infinite farming)', () => {
  rejects(() => eco.purchase(fresh({ coins: 10_000, shuffles: 99 }), 'shuffle', T0), 'not-applicable');
});

test('lives regenerate on server time: 1 per 20 min, never above max', () => {
  const s = fresh({ lives: 1, nextLifeAtMs: T0 + 20 * 60_000 });
  assert.equal(eco.regen(s, T0 + 19 * 60_000).lives, 1);
  assert.equal(eco.regen(s, T0 + 20 * 60_000).lives, 2);
  const later = eco.regen(s, T0 + 61 * 60_000);
  assert.equal(later.lives, 4);
  assert.equal(later.nextLifeAtMs, T0 + 80 * 60_000);
  assert.equal(eco.regen(s, T0 + 10 * H).lives, 5);
  assert.equal(eco.regen(s, T0 + 10 * H).nextLifeAtMs, null);
});

test('a future regen timer (tampered / skewed) is reset to one period', () => {
  const s = fresh({ lives: 2, nextLifeAtMs: T0 + 50 * H });
  assert.equal(eco.regen(s, T0).nextLifeAtMs, T0 + 20 * 60_000);
});

test('consuming: never below zero; using the 5th life starts the timer', () => {
  rejects(() => eco.consume(fresh({ shuffles: 0 }), 'shuffle', T0), 'out-of-stock');
  rejects(() => eco.consume(fresh({ lives: 0, nextLifeAtMs: T0 + 60_000 }), 'life', T0), 'out-of-stock');
  const o = eco.consume(fresh(), 'life', T0);
  assert.equal(o.state.lives, 4);
  assert.equal(o.state.nextLifeAtMs, T0 + 20 * 60_000);
});

test('level reward: once per level, only for cleared levels, amount by server', () => {
  const cleared = new Set(['1', '2']);
  const o = eco.claimLevelReward(fresh(), 2, 3, cleared, T0);
  assert.equal(o.state.coins, 200 + eco.levelReward(2));
  rejects(() => eco.claimLevelReward(o.state, 2, 3, cleared, T0), 'already-claimed');
  rejects(() => eco.claimLevelReward(fresh(), 3, 3, cleared, T0), 'not-cleared');
  rejects(() => eco.claimLevelReward(fresh(), 51, 3, cleared, T0), 'invalid');
  rejects(() => eco.claimLevelReward(fresh(), 1, 4, cleared, T0), 'invalid');
});

test('level rewards are rate limited per hour (retryable)', () => {
  const all = new Set(Array.from({ length: 50 }, (_, i) => String(i + 1)));
  let s = fresh();
  for (let l = 1; l <= eco.LIMITS.levelRewardsPerHour; l++) s = eco.claimLevelReward(s, l, 1, all, T0 + l).state;
  assert.throws(
    () => eco.claimLevelReward(s, 31, 1, all, T0 + 31),
    (e: unknown) => e instanceof eco.EconomyError && e.reason === 'rate-limited' && e.retryable,
  );
  assert.ok(eco.claimLevelReward(s, 31, 1, all, T0 + H + 1).state.rewardedLevels['31']);
});

test('daily reward: once per day, 20 h minimum gap, streak continues', () => {
  const day1 = eco.claimDaily(fresh(), T0, 180);
  assert.equal(day1.state.coins, 250);
  assert.equal(day1.state.dailyStreak, 1);
  rejects(() => eco.claimDaily(day1.state, T0 + 2 * H, 180), 'already-claimed');
  // Changing the reported time zone can't buy a second claim right away.
  rejects(() => eco.claimDaily(day1.state, T0 + 2 * H, 840), 'cooldown');
  const day2 = eco.claimDaily(day1.state, T0 + 24 * H, 180);
  assert.equal(day2.state.dailyStreak, 2);
  const gap = eco.claimDaily(day2.state, T0 + 72 * H, 180);
  assert.equal(gap.state.dailyStreak, 1);
});

test('gift: server cooldown 48 h, weighted pick, granted once', () => {
  const g = eco.openGift(fresh(), T0, () => 0);
  assert.equal(g.result.giftId, 'coins100');
  assert.equal(g.state.coins, 300);
  rejects(() => eco.openGift(g.state, T0 + 47 * H, () => 0), 'cooldown');
  const total = eco.cfg.giftPool.reduce((a, x) => a + x.weight, 0);
  assert.equal(eco.openGift(g.state, T0 + 48 * H, () => total - 1).result.giftId, 'shuffle2');
  // Lives from gifts may exceed the max (as in the app).
  const lives = eco.openGift(fresh(), T0, () => 30 + 25 + 10);
  assert.equal(lives.result.giftId, 'lives2');
  assert.equal(lives.state.lives, 7);
});

test('migration: legacy coins capped by what could have been earned', () => {
  const cleared = new Map([['1', 3], ['2', 2]]);
  const { state, report } = eco.migrate({ coins: 999_999, lives: 50, shuffles: 500, undos: -4 }, cleared, T0);
  const cap = 200 + eco.LIMITS.migrationCoinGrace + eco.levelReward(1) + eco.levelReward(2);
  assert.equal(state.coins, cap);
  assert.equal(report.coinsCap, cap);
  assert.equal(state.lives, 5);
  assert.equal(state.shuffles, eco.LIMITS.migrationItemCap);
  assert.equal(state.undos, 0);
  assert.deepEqual(state.rewardedLevels, { 1: 3, 2: 2 }, 'cleared levels never pay again');
  assert.equal(report.claimed?.coins, 999_999);
});

test('migration: honest small balances are kept exactly', () => {
  const { state } = eco.migrate({ coins: 335, lives: 3, shuffles: 2, extraBottles: 1, undos: 5 }, new Map(), T0);
  assert.deepEqual([state.coins, state.lives, state.shuffles, state.extraBottles, state.undos], [335, 3, 2, 1, 5]);
  assert.equal(state.nextLifeAtMs, T0 + 20 * 60_000);
});

test('migration: daily day and recent gift cooldown carry over, old ones do not', () => {
  const { state } = eco.migrate({ dailyDay: '2026-11-29', dailyStreak: 4, giftAtMs: T0 - H }, new Map(), T0);
  assert.equal(state.dailyDay, '2026-11-29');
  assert.equal(state.giftAtMs, T0 - H);
  const old = eco.migrate({ giftAtMs: T0 - 100 * H }, new Map(), T0).state;
  assert.equal(old.giftAtMs, null);
  const future = eco.migrate({ giftAtMs: T0 + 100 * H }, new Map(), T0).state;
  assert.equal(future.giftAtMs, T0, 'a future timestamp is clamped to now');
});

test('no legacy save → normal starting wallet', () => {
  assert.equal(eco.migrate(null, new Map(), T0).state.coins, 200);
});

test('damaged stored documents are read safely', () => {
  const s = eco.parseState({ coins: -5, lives: 'x', rewardedLevels: { 3: 9, bad: 1 }, rev: 4 }, T0);
  assert.equal(s.coins, 0);
  assert.equal(s.lives, 5);
  assert.deepEqual(s.rewardedLevels, { 3: 3 });
  assert.equal(s.rev, 4);
});
