// Server-side replay of a level solution (mirror of
// lib/game/engine/solution_proof.dart + GameState rules + mechanics.dart).
//
// Proof steps, concatenated:
//   `ft`   move from bottle f to bottle t (single digits)
//   `+`    one extra empty bottle (at most one)
//   `~L;`  shuffle checkpoint: resulting layout L, bottles joined by `.`
//
// The server starts from ITS copy of the level (levels.json, generated from
// the app's level data) and applies every step with the game rules.
//
// Mechanics come from the level definition (`mechanics`, the same encoding
// as LevelMechanics.encode in Dart), never from the proof:
//   H<b>.<s>,…     mystery balls (bottle, slot from bottom); revealed once
//                  uncovered or in a complete bottle; rules ignore them
//   M<b>=L:<code>  bottle b locked until a <code> bottle is complete
//   M<b>=I:<n>     bottle b frozen until n successful transfers were made
// A locked or frozen bottle can neither give nor take balls; a shuffle may
// not touch it, may not move a mystery ball and may not reveal one.
import levelsFile from './levels.json';

export const PROOF_LIMITS = { maxLength: 8192, maxMoves: 1500, maxShuffles: 10, maxExtraBottles: 1 } as const;

export interface LevelDef {
  number: number;
  capacity: number;
  par: number;
  layout: string[];
  mechanics?: string;
}

const LEVELS: ReadonlyMap<number, LevelDef> = new Map(
  (levelsFile.levels as LevelDef[]).map((l) => [l.number, l]),
);
export const LEVEL_COUNT = LEVELS.size;
// Every BallType code (lib/game/engine/ball_type.dart).
const BALLS = /^[BFSTVWGPA]*$/;

type Board = string[]; // bottom → top
type Modifier = { kind: 'L'; key: string } | { kind: 'I'; thaw: number };

interface Mechanics {
  hidden: string[]; // "b.s"
  modifiers: Map<number, Modifier>;
}

interface State {
  board: Board;
  transfers: number;
  hidden: Set<string>;
}

/** Decodes LevelMechanics.encode() output; throws on anything unknown. */
export function decodeMechanics(text: string | undefined): Mechanics {
  const out: Mechanics = { hidden: [], modifiers: new Map() };
  if (!text) return out;
  for (const part of text.split(';')) {
    if (part.startsWith('H')) {
      for (const p of part.slice(1).split(',')) {
        if (!/^\d+\.\d+$/.test(p)) throw new Error(`bad hidden ${p}`);
        out.hidden.push(p);
      }
    } else if (part.startsWith('M')) {
      for (const p of part.slice(1).split(',')) {
        const m = /^(\d+)=(L:([A-Z])|I:(\d+))$/.exec(p);
        if (!m) throw new Error(`bad modifier ${p}`);
        out.modifiers.set(Number(m[1]), m[3] ? { kind: 'L', key: m[3] } : { kind: 'I', thaw: Number(m[4]) });
      }
    } else {
      throw new Error(`bad mechanics part ${part}`);
    }
  }
  return out;
}

const isComplete = (b: string, cap: number) => b.length === cap && [...b].every((c) => c === b[0]);
const isSolved = (s: Board, cap: number) => s.every((b) => b.length === 0 || isComplete(b, cap));
const hasCompleted = (s: Board, cap: number, key: string) => s.some((b) => b[0] === key && isComplete(b, cap));

function isBlocked(st: State, mech: Mechanics, cap: number, i: number): boolean {
  const m = mech.modifiers.get(i);
  if (!m) return false;
  return m.kind === 'L' ? !hasCompleted(st.board, cap, m.key) : st.transfers < m.thaw;
}

/** Positions still covered by a ball and not in a complete bottle. */
function stillHidden(board: Board, cap: number, hidden: Iterable<string>): Set<string> {
  const out = new Set<string>();
  for (const p of hidden) {
    const [b, s] = p.split('.').map(Number);
    if (b < board.length && s < board[b].length - 1 && !isComplete(board[b], cap)) out.add(p);
  }
  return out;
}

function canMove(st: State, mech: Mechanics, cap: number, f: number, t: number): boolean {
  const s = st.board;
  if (f === t || f < 0 || t < 0 || f >= s.length || t >= s.length) return false;
  if (s[f].length === 0 || isComplete(s[f], cap)) return false;
  if (s[t].length >= cap) return false;
  if (isBlocked(st, mech, cap, f) || isBlocked(st, mech, cap, t)) return false;
  return s[t].length === 0 || s[t][s[t].length - 1] === s[f][s[f].length - 1];
}

function legalShuffle(before: State, after: Board, mech: Mechanics, cap: number): boolean {
  const s = before.board;
  if (after.length !== s.length) return false;
  const a: string[] = [];
  const b: string[] = [];
  for (let i = 0; i < s.length; i++) {
    if (after[i].length !== s[i].length || !BALLS.test(after[i])) return false;
    if (isComplete(s[i], cap) || isBlocked(before, mech, cap, i)) {
      if (after[i] !== s[i]) return false;
      continue;
    }
    for (let k = 0; k < s[i].length; k++) {
      if (before.hidden.has(`${i}.${k}`)) {
        if (after[i][k] !== s[i][k]) return false;
      } else {
        a.push(s[i][k]);
        b.push(after[i][k]);
      }
    }
  }
  return (
    a.sort().join('') === b.sort().join('') &&
    !isSolved(after, cap) &&
    stillHidden(after, cap, before.hidden).size === before.hidden.size
  );
}

export type ReplayResult =
  | { ok: true; board: Board; transfers: number; hidden: string[]; moves: number }
  | { ok: false; reason: string };

/** Replays [proof] from [def]'s start; the final board or why it is illegal. */
export function replayProof(def: LevelDef, proof: string): ReplayResult {
  if (proof.length > PROOF_LIMITS.maxLength) return { ok: false, reason: 'proof-too-long' };
  let mech: Mechanics;
  try {
    mech = decodeMechanics(def.mechanics);
  } catch {
    return { ok: false, reason: 'bad-level' };
  }
  const cap = def.capacity;
  let st: State = { board: [...def.layout], transfers: 0, hidden: stillHidden(def.layout, cap, mech.hidden) };
  let moves = 0;
  let extras = 0;
  let shuffles = 0;
  let i = 0;
  while (i < proof.length) {
    const c = proof[i];
    if (c === '+') {
      if (++extras > PROOF_LIMITS.maxExtraBottles) return { ok: false, reason: 'too-many-extra-bottles' };
      st = { ...st, board: [...st.board, ''] };
      i++;
    } else if (c === '~') {
      const end = proof.indexOf(';', i);
      if (end < 0) return { ok: false, reason: 'malformed' };
      if (++shuffles > PROOF_LIMITS.maxShuffles) return { ok: false, reason: 'too-many-shuffles' };
      const next = proof.slice(i + 1, end).split('.');
      if (next.some((b) => b.length > cap) || !legalShuffle(st, next, mech, cap)) {
        return { ok: false, reason: 'illegal-shuffle' };
      }
      st = { ...st, board: next };
      i = end + 1;
    } else {
      const f = proof.charCodeAt(i) - 48;
      const t = proof.charCodeAt(i + 1) - 48;
      if (!(f >= 0 && f <= 9 && t >= 0 && t <= 9)) return { ok: false, reason: 'malformed' };
      if (!canMove(st, mech, cap, f, t)) return { ok: false, reason: 'illegal-move' };
      if (++moves > PROOF_LIMITS.maxMoves) return { ok: false, reason: 'too-many-moves' };
      const s = st.board;
      const board = s.map((b, k) => (k === f ? b.slice(0, -1) : k === t ? b + s[f][s[f].length - 1] : b));
      st = { board, transfers: st.transfers + 1, hidden: stillHidden(board, cap, st.hidden) };
      i += 2;
    }
  }
  return { ok: true, board: st.board, transfers: st.transfers, hidden: [...st.hidden].sort(), moves };
}

export type VerifyResult = { ok: true; moves: number } | { ok: false; reason: string };

/** Replays [proof] for [level]; ok only if every step is legal AND the board ends solved. */
export function verifySolution(level: number, proof: unknown): VerifyResult {
  const def = LEVELS.get(level);
  if (!def) return { ok: false, reason: 'unknown-level' };
  if (typeof proof !== 'string' || proof.length === 0) return { ok: false, reason: 'missing-proof' };
  const r = replayProof(def, proof);
  if (!r.ok) return r;
  return isSolved(r.board, def.capacity) ? { ok: true, moves: r.moves } : { ok: false, reason: 'not-solved' };
}
