// Server-side replay of a level solution (mirror of
// lib/game/engine/solution_proof.dart + GameState rules).
//
// Proof steps, concatenated:
//   `ft`   move from bottle f to bottle t (single digits)
//   `+`    one extra empty bottle (at most one)
//   `~L;`  shuffle checkpoint: resulting layout L, bottles joined by `.`
//
// The server starts from ITS copy of the level (levels.json, generated from
// the app's level data) and applies every step with the game rules.
import levelsFile from './levels.json';

export const PROOF_LIMITS = { maxLength: 8192, maxMoves: 1500, maxShuffles: 10, maxExtraBottles: 1 } as const;

interface LevelDef {
  number: number;
  capacity: number;
  par: number;
  layout: string[];
}

const LEVELS: ReadonlyMap<number, LevelDef> = new Map(
  (levelsFile.levels as LevelDef[]).map((l) => [l.number, l]),
);
export const LEVEL_COUNT = LEVELS.size;
const BALLS = /^[BFSTV]*$/;

type Board = string[]; // bottom → top

const isComplete = (b: string, cap: number) => b.length === cap && [...b].every((c) => c === b[0]);
const isSolved = (s: Board, cap: number) => s.every((b) => b.length === 0 || isComplete(b, cap));

function canMove(s: Board, cap: number, f: number, t: number): boolean {
  if (f === t || f < 0 || t < 0 || f >= s.length || t >= s.length) return false;
  if (s[f].length === 0 || isComplete(s[f], cap)) return false;
  if (s[t].length >= cap) return false;
  return s[t].length === 0 || s[t][s[t].length - 1] === s[f][s[f].length - 1];
}

function legalShuffle(before: Board, after: Board, cap: number): boolean {
  if (after.length !== before.length) return false;
  const a: string[] = [];
  const b: string[] = [];
  for (let i = 0; i < before.length; i++) {
    if (after[i].length !== before[i].length || !BALLS.test(after[i])) return false;
    if (isComplete(before[i], cap)) {
      if (after[i] !== before[i]) return false;
    } else {
      a.push(...before[i]);
      b.push(...after[i]);
    }
  }
  return a.sort().join('') === b.sort().join('') && !isSolved(after, cap);
}

export type VerifyResult = { ok: true; moves: number } | { ok: false; reason: string };

/** Replays [proof] for [level]; ok only if every step is legal AND the board ends solved. */
export function verifySolution(level: number, proof: unknown): VerifyResult {
  const def = LEVELS.get(level);
  if (!def) return { ok: false, reason: 'unknown-level' };
  if (typeof proof !== 'string' || proof.length === 0) return { ok: false, reason: 'missing-proof' };
  if (proof.length > PROOF_LIMITS.maxLength) return { ok: false, reason: 'proof-too-long' };
  const cap = def.capacity;
  let s: Board = [...def.layout];
  let moves = 0;
  let extras = 0;
  let shuffles = 0;
  let i = 0;
  while (i < proof.length) {
    const c = proof[i];
    if (c === '+') {
      if (++extras > PROOF_LIMITS.maxExtraBottles) return { ok: false, reason: 'too-many-extra-bottles' };
      s = [...s, ''];
      i++;
    } else if (c === '~') {
      const end = proof.indexOf(';', i);
      if (end < 0) return { ok: false, reason: 'malformed' };
      if (++shuffles > PROOF_LIMITS.maxShuffles) return { ok: false, reason: 'too-many-shuffles' };
      const next = proof.slice(i + 1, end).split('.');
      if (!legalShuffle(s, next, cap)) return { ok: false, reason: 'illegal-shuffle' };
      s = next;
      i = end + 1;
    } else {
      const f = proof.charCodeAt(i) - 48;
      const t = proof.charCodeAt(i + 1) - 48;
      if (!(f >= 0 && f <= 9 && t >= 0 && t <= 9)) return { ok: false, reason: 'malformed' };
      if (!canMove(s, cap, f, t)) return { ok: false, reason: 'illegal-move' };
      if (++moves > PROOF_LIMITS.maxMoves) return { ok: false, reason: 'too-many-moves' };
      s = s.map((b, k) => (k === f ? b.slice(0, -1) : k === t ? b + s[f][s[f].length - 1] : b));
      i += 2;
    }
  }
  return isSolved(s, cap) ? { ok: true, moves } : { ok: false, reason: 'not-solved' };
}
