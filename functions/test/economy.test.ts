// Pure rule tests (no emulator): prices, rewards, time, caps, migration.
import assert from 'node:assert/strict';
import { test } from 'node:test';

import * as eco from '../src/economy';
import { LEVEL_COUNT, replayProof, verifySolution, type LevelDef } from '../src/verify';
import solutionsFile from './solutions.json';
import vectorsFile from './proof_vectors.json';
import mechanicsFile from './mechanics_vectors.json';

const SOLUTIONS = solutionsFile.solutions as Record<string, string>;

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
  assert.equal(eco.levelReward(51), 50);
  assert.equal(eco.levelReward(200), 50);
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

test('verified rewarded ads use server daily limits and never exceed five lives', () => {
  let coins = fresh({ coins: 0 });
  for (var i = 0; i < 5; i++) {
    coins = eco.applyVerifiedAdReward(coins, 'coins50', T0 + i * 120_000).state;
  }
  assert.equal(coins.coins, 250);
  rejects(() => eco.applyVerifiedAdReward(coins, 'coins50', T0 + 5 * 120_000 + 1), 'already-claimed');

  const oneBelow = fresh({ lives: 4, nextLifeAtMs: T0 + 60_000 });
  const life = eco.applyVerifiedAdReward(oneBelow, 'extraLife', T0).state;
  assert.equal(life.lives, 5);
  assert.equal(life.nextLifeAtMs, null);
  rejects(() => eco.applyVerifiedAdReward(life, 'extraLife', T0 + 120_000), 'not-applicable');
});

test('verified rewarded ads enforce the two-minute cooldown', () => {
  const first = eco.applyVerifiedAdReward(fresh({ coins: 0 }), 'coins50', T0).state;
  rejects(() => eco.applyVerifiedAdReward(first, 'coins50', T0 + 119_999), 'cooldown');
  const second = eco.applyVerifiedAdReward(first, 'coins50', T0 + 120_000).state;
  assert.equal(second.coins, 100);
});

test('verified coin rewards respect the server coin cap', () => {
  const nearCap = fresh({ coins: eco.LIMITS.coinCap - 25 });
  const credited = eco.applyVerifiedAdReward(nearCap, 'coins50', T0).state;
  assert.equal(credited.coins, eco.LIMITS.coinCap);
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

// ------------------------------------------------------------------ solutions

test('every level in levels.json is solved by its fixture solution', () => {
  for (let level = 1; level <= LEVEL_COUNT; level++) {
    const r = verifySolution(level, SOLUTIONS[String(level)]);
    assert.ok(r.ok, `level ${level}: ${JSON.stringify(r)}`);
  }
});

test('fake completions are refused: empty, partial, wrong level, garbage', () => {
  const sol = SOLUTIONS['3'];
  assert.deepEqual(verifySolution(3, ''), { ok: false, reason: 'missing-proof' });
  assert.deepEqual(verifySolution(3, undefined), { ok: false, reason: 'missing-proof' });
  assert.deepEqual(verifySolution(3, sol.slice(0, -2)), { ok: false, reason: 'not-solved' });
  assert.equal(verifySolution(4, sol).ok, false, 'a solution of another level');
  assert.deepEqual(verifySolution(3, 'xx'), { ok: false, reason: 'malformed' });
  assert.deepEqual(verifySolution(3, '0'), { ok: false, reason: 'malformed' });
  assert.deepEqual(verifySolution(201, sol), { ok: false, reason: 'unknown-level' });
});

test('illegal moves are refused (same bottle, empty source, full target, colour mismatch)', () => {
  // Level 1: ['BBBF', 'FFFB', '']
  assert.deepEqual(verifySolution(1, '00'), { ok: false, reason: 'illegal-move' });
  assert.deepEqual(verifySolution(1, '20'), { ok: false, reason: 'illegal-move' });
  assert.deepEqual(verifySolution(1, '01'), { ok: false, reason: 'illegal-move' }, 'target full');
  assert.deepEqual(verifySolution(1, '0212'), { ok: false, reason: 'illegal-move' }, 'B onto F');
  assert.deepEqual(verifySolution(1, '07'), { ok: false, reason: 'illegal-move' }, 'no bottle 7');
});

test('power-ups in a proof: one extra bottle, legal shuffles only', () => {
  const sol = SOLUTIONS['1'];
  assert.ok(verifySolution(1, `+${sol}`).ok, 'an unused extra bottle is fine');
  assert.deepEqual(verifySolution(1, `++${sol}`), { ok: false, reason: 'too-many-extra-bottles' });
  // Shuffle of level 1 start: unfinished bottles keep their fill level.
  assert.deepEqual(verifySolution(1, '~BBFB.FFFB.;'), { ok: false, reason: 'not-solved' }, 'legal shuffle accepted');
  assert.equal(verifySolution(1, '~BBFB.FBFB.;').ok, false, 'shuffle may not create balls');
  assert.deepEqual(verifySolution(1, '~BBBB.FFFF.;'), { ok: false, reason: 'illegal-shuffle' }, 'shuffle into a solved board');
  assert.deepEqual(verifySolution(1, '~BBB.FFFBF.;'), { ok: false, reason: 'illegal-shuffle' }, 'fill level changed');
  assert.deepEqual(verifySolution(1, '~BBBF.FFFB'), { ok: false, reason: 'malformed' });
});

test('proof size and move count are bounded', () => {
  assert.deepEqual(verifySolution(1, '02'.repeat(5000)), { ok: false, reason: 'proof-too-long' });
  // Level 2 ['FFBB','FBBF','',''] allows a legal 0→2, 2→0 ping-pong forever.
  assert.deepEqual(verifySolution(2, '0220'.repeat(751)), { ok: false, reason: 'too-many-moves' });
});

test('level reward: valid proof once, invalid proof refused, amount by the server', () => {
  const o = eco.claimLevelReward(fresh(), 2, 3, SOLUTIONS['2'], T0);
  assert.equal(o.state.coins, 200 + eco.levelReward(2));
  rejects(() => eco.claimLevelReward(o.state, 2, 3, SOLUTIONS['2'], T0), 'already-claimed');
  rejects(() => eco.claimLevelReward(fresh(), 3, 3, SOLUTIONS['2'], T0), 'invalid-solution');
  rejects(() => eco.claimLevelReward(fresh(), 3, 3, '', T0), 'invalid-solution');
  rejects(() => eco.claimLevelReward(fresh(), 201, 3, SOLUTIONS['2'], T0), 'invalid');
  rejects(() => eco.claimLevelReward(fresh(), 1, 4, SOLUTIONS['1'], T0), 'invalid');
});

// ------------------------------------------------------------------ rate limits

test('level rewards: 30 per hour and 60 per day, retryable with a wait time', () => {
  let s = fresh();
  for (let l = 1; l <= 30; l++) s = eco.claimLevelReward(s, l, 1, SOLUTIONS[String(l)], T0 + l).state;
  assert.throws(
    () => eco.claimLevelReward(s, 31, 1, SOLUTIONS['31'], T0 + 31),
    (e: unknown) =>
      e instanceof eco.EconomyError && e.reason === 'rate-limited' && e.retryable && (e.retryAfterMs ?? 0) > 3_500_000,
  );
  s = eco.claimLevelReward(s, 31, 1, SOLUTIONS['31'], T0 + H + 1).state;
  assert.ok(s.rewardedLevels['31']);
});

test('purchases: 20 per minute per player', () => {
  let s = fresh({ coins: 100_000 });
  for (let k = 0; k < 20; k++) s = eco.purchase(s, 'shuffle', T0 + k).state;
  rejects(() => eco.purchase(s, 'extraBottle', T0 + 30_000), 'rate-limited');
  assert.equal(eco.purchase(s, 'extraBottle', T0 + 60_001).state.extraBottles, 3);
});

test('a refused purchase does not use up the limit', () => {
  let s = fresh({ coins: 0 });
  for (let k = 0; k < 50; k++) rejects(() => eco.purchase(s, 'shuffle', T0), 'insufficient-coins');
  s = { ...s, coins: 1000 };
  assert.equal(eco.purchase(s, 'shuffle', T0).state.coins, 850);
});

test('offline item use: 600 per hour', () => {
  let s = fresh({ undos: 99 });
  for (let k = 0; k < 99; k++) s = eco.consume(s, 'undo', T0).state;
  assert.equal(s.rate[`consume:${H}`][1], 99);
});

test('requests older than 30 days are refused (they may have outlived their record)', () => {
  assert.doesNotThrow(() => eco.checkIssuedAt(T0 - 29 * 24 * H, T0));
  assert.doesNotThrow(() => eco.checkIssuedAt(undefined, T0));
  rejects(() => eco.checkIssuedAt(T0 - 31 * 24 * H, T0), 'expired');
});

// ------------------------------------------------------------------ migration

test('migration: instant cap, escrow for the rest, excess recorded (not silently dropped)', () => {
  const cleared = new Map([['1', 3], ['2', 2]]);
  const { state, report } = eco.migrate({ coins: 999_999, lives: 50, shuffles: 500, undos: -4 }, cleared, T0);
  const cap = 200 + eco.LIMITS.migrationCoinGrace + eco.levelReward(1) + eco.levelReward(2);
  assert.equal(state.coins, cap);
  assert.equal(state.escrowCoins, eco.LIMITS.migrationEscrowCap);
  assert.equal(report.escrowed, eco.LIMITS.migrationEscrowCap);
  assert.equal(report.rejected.coins, 999_999 - cap - eco.LIMITS.migrationEscrowCap);
  assert.equal(report.rejected.shuffles, 500 - eco.LIMITS.migrationItemCap);
  assert.equal(state.shuffles, eco.LIMITS.migrationItemCap);
  assert.equal(state.lives, 5);
  assert.equal(state.undos, 0);
  assert.deepEqual(state.rewardedLevels, { 1: 3, 2: 2 }, 'cleared levels never pay again');
  assert.equal(report.claimed?.coins, 999_999);
});

test('migration: a long-time honest player loses nothing — escrow is paid out by daily rewards', () => {
  // e.g. weeks of daily rewards and gifts: 2,000 coins over the instant cap.
  const cap = 200 + eco.LIMITS.migrationCoinGrace;
  let s = eco.migrate({ coins: cap + 2_000 }, new Map(), T0).state;
  assert.equal(s.coins + s.escrowCoins, cap + 2_000, 'nothing lost');
  let day = 0;
  while (s.escrowCoins > 0) {
    const o = eco.claimDaily(s, T0 + ++day * 24 * H, 0);
    assert.equal(o.result.amount, 50 + Math.min(100, s.escrowCoins));
    s = o.state;
  }
  assert.equal(day, 20);
  assert.equal(s.coins, cap + 2_000 + 20 * 50);
});

test('migration: honest small balances are kept exactly', () => {
  const { state, report } = eco.migrate({ coins: 335, lives: 3, shuffles: 2, extraBottles: 1, undos: 5 }, new Map(), T0);
  assert.deepEqual([state.coins, state.lives, state.shuffles, state.extraBottles, state.undos], [335, 3, 2, 1, 5]);
  assert.equal(state.escrowCoins, 0);
  assert.deepEqual(report.rejected, {});
  assert.equal(state.nextLifeAtMs, T0 + 20 * 60_000);
});

test('server and Dart verifiers agree on the shared cases (proof_vectors.json)', () => {
  for (const c of vectorsFile.cases) {
    const proof = c.proof.replace(/SOLUTION:(\d+)/g, (_, n: string) => SOLUTIONS[n]);
    assert.equal(verifySolution(c.level, proof).ok, c.ok, JSON.stringify(c));
  }
});

// Shared with the Dart engine (tool/mechanics_vectors.dart → mechanics_vectors.json):
// every case must end on exactly the board, ice progress and hidden balls the
// Dart replay reached, or be refused by both.
test('mechanics: verify.ts reaches the same result as the Dart engine on every shared case', () => {
  const levels = new Map((mechanicsFile.levels as LevelDef[]).map((l) => [l.number, l]));
  assert.ok(mechanicsFile.cases.length > 50);
  for (const c of mechanicsFile.cases) {
    const def = levels.get(c.level)!;
    const r = replayProof(def, c.proof);
    const e = c.expect as { ok: boolean; board?: string[]; transfers?: number; hidden?: string[]; solved?: boolean };
    assert.equal(r.ok, e.ok, `${c.level} ${c.name}: ${JSON.stringify(r)}`);
    if (r.ok) {
      assert.deepEqual(r.board, e.board, `${c.level} ${c.name}`);
      assert.equal(r.transfers, e.transfers, `${c.level} ${c.name}`);
      assert.deepEqual(r.hidden, e.hidden, `${c.level} ${c.name}`);
    }
  }
});

test('mechanics: a locked or frozen bottle can not be used and a shuffle can not bypass them', () => {
  const lock: LevelDef = { number: 1, capacity: 4, par: 0, layout: ['FBFB', 'BFBF', '', 'SS', 'SS'], mechanics: 'M2=L:S' };
  assert.deepEqual(replayProof(lock, '02'), { ok: false, reason: 'illegal-move' });
  assert.equal(replayProof(lock, '343402').ok, true);
  const ice: LevelDef = { number: 1, capacity: 4, par: 0, layout: ['FBF', 'BFBF', '', 'B', 'SS', 'SS', ''], mechanics: 'M2=I:3,3=I:6' };
  assert.deepEqual(replayProof(ice, '455402'), { ok: false, reason: 'illegal-move' });
  assert.equal(replayProof(ice, '45544502').ok, true);
  assert.deepEqual(replayProof(ice, '~BBF.BFBF..F.SS.SS.;'), { ok: false, reason: 'illegal-shuffle' });
  const bad: LevelDef = { number: 1, capacity: 4, par: 0, layout: ['B'], mechanics: 'M0=X:1' };
  assert.deepEqual(replayProof(bad, ''), { ok: false, reason: 'bad-level' });
});
