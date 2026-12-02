// The usage store: the five-hour readings this mod recorded (no usage
// history API exists) and each fan-out run's mark, its format and defensive
// read-back, the merge of records written by sessions that share it, and the
// run-mark lifecycle. Pure: every function takes `now`.

import type { Run, RunMark, UsageLog, UsageSample } from '../types'
import { runState } from './tally'

export const WINDOW_MS = 5 * 60 * 60 * 1000
export const MINUTE_MS = 60 * 1000

/** A reset time that moves by less than this is the same window, re-reported. */
const SAME_WINDOW_MS = 10 * MINUTE_MS
/** Bounds on what the store holds for one window. */
const MAX_SAMPLES = 600
const MAX_MARKS = 40

/** An open mark of another session not seen live for this long is drawn as ended: its session went away. */
export const STALE_MARK_MS = 10 * MINUTE_MS
/** A live run's `seenAt` is refreshed at most this often, so a quiet run does not rewrite the store on every call. */
export const SEEN_EVERY_MS = MINUTE_MS
/** The longest run label kept, in characters (printable ASCII only). */
export const LABEL_MAX = 60
/** The longest session key accepted from the store. */
const SESSION_MAX = 128

/** The five-hour reading among the rate-limit windows, or null off a subscription. */
export function fiveHour(limits: readonly { kind: string; percentUsed: number; resetsAt?: string }[]): { pct: number; resetsAt: number } | null {
  const limit = limits.find(l => l.kind === 'five_hour')
  if (limit === undefined || limit.resetsAt === undefined) return null
  const resetsAt = Date.parse(limit.resetsAt)
  if (!Number.isFinite(resetsAt) || !Number.isFinite(limit.percentUsed)) return null

  return { pct: Math.min(100, Math.max(0, limit.percentUsed)), resetsAt }
}

function isSameWindow(a: number, b: number): boolean {
  return Math.abs(a - b) < SAME_WINDOW_MS
}

/**
 * Adds a reading. A new reset time starts a new window's log; within one, a
 * sample is kept only when the reading moved, as the line is flat between them.
 */
export function record(log: UsageLog | null, reading: { pct: number; resetsAt: number }, now: number): UsageLog {
  if (log === null || !isSameWindow(log.resetsAt, reading.resetsAt)) {
    return { resetsAt: reading.resetsAt, samples: [{ t: now, pct: reading.pct }], marks: [] }
  }
  const last = log.samples[log.samples.length - 1]
  if (last !== undefined && last.pct === reading.pct) return log

  return { ...log, samples: [...log.samples, { t: now, pct: reading.pct }].slice(-MAX_SAMPLES) }
}

/** The latest reading, or null before the first. */
export function current(log: UsageLog): number | null {
  return log.samples[log.samples.length - 1]?.pct ?? null
}

/** Adds or replaces a run's mark; one that ended keeps its end. */
export function upsertMark(log: UsageLog, mark: RunMark): UsageLog {
  const old = log.marks.find(m => m.id === mark.id)
  const merged = old === undefined ? mark : mergeMark(old, mark)
  const marks = [...log.marks.filter(m => m.id !== mark.id), merged].sort((a, b) => a.startedAt - b.startedAt)

  return { ...log, marks: marks.slice(-MAX_MARKS) }
}

function mergeMark(a: RunMark, b: RunMark): RunMark {
  const ended = a.endedAt !== null ? a : b
  const merged: RunMark = { ...b, startPct: a.startPct ?? b.startPct, endedAt: ended.endedAt, endPct: ended.endPct, verdict: ended.verdict ?? b.verdict }
  const session = b.session ?? a.session
  if (session !== undefined) merged.session = session
  const seenAt = Math.max(a.seenAt ?? -Infinity, b.seenAt ?? -Infinity)
  if (Number.isFinite(seenAt)) merged.seenAt = seenAt

  return merged
}

/**
 * Two records of one store, written by sessions that share it: the later
 * window wins outright; within one window, samples and marks are unioned.
 */
export function mergeLogs(a: UsageLog | null, b: UsageLog | null): UsageLog | null {
  if (a === null || b === null) return a ?? b
  if (!isSameWindow(a.resetsAt, b.resetsAt)) return a.resetsAt > b.resetsAt ? a : b
  const byTime = new Map<number, UsageSample>()
  for (const s of [...a.samples, ...b.samples]) byTime.set(s.t, s)
  const samples = [...byTime.values()].sort((x, y) => x.t - y.t).slice(-MAX_SAMPLES)

  return b.marks.reduce(upsertMark, { resetsAt: Math.max(a.resetsAt, b.resetsAt), samples, marks: a.marks })
}

const VERDICTS: ReadonlySet<string> = new Set(['REJECT', 'APPROVE-WITH-NOTES', 'APPROVE', 'NO-FINDINGS', 'INCOMPLETE'])

function isFiniteNumber(v: unknown): v is number {
  return typeof v === 'number' && Number.isFinite(v)
}

function isNullOrFinite(v: unknown): v is number | null {
  return v === null || isFiniteNumber(v)
}

function clampPct(pct: number): number {
  return Math.min(100, Math.max(0, pct))
}

/** A label as the chart can draw it: printable ASCII (anything else becomes `?`), at most `LABEL_MAX` long. */
export function cleanLabel(label: string): string {
  return [...label].map(ch => (/^[\x20-\x7e]$/.test(ch) ? ch : '?')).join('').slice(0, LABEL_MAX)
}

function parseSample(v: unknown): UsageSample | null {
  if (typeof v !== 'object' || v === null) return null
  const s = v as Record<string, unknown>
  if (!isFiniteNumber(s.t) || !isFiniteNumber(s.pct)) return null

  return { t: s.t, pct: clampPct(s.pct) }
}

function parseMark(v: unknown): RunMark | null {
  if (typeof v !== 'object' || v === null) return null
  const m = v as Record<string, unknown>
  if (typeof m.id !== 'string' || !isFiniteNumber(m.startedAt)) return null
  if (typeof m.runId !== 'number' || !Number.isSafeInteger(m.runId) || m.runId < 0) return null
  if (!isNullOrFinite(m.endedAt) || !isNullOrFinite(m.startPct) || !isNullOrFinite(m.endPct)) return null
  if (m.verdict !== null && !(typeof m.verdict === 'string' && VERDICTS.has(m.verdict))) return null
  if (m.label !== undefined && typeof m.label !== 'string') return null
  if (m.session !== undefined && !(typeof m.session === 'string' && m.session.length <= SESSION_MAX)) return null
  if (m.seenAt !== undefined && !isFiniteNumber(m.seenAt)) return null
  const mark: RunMark = {
    id: m.id,
    runId: m.runId,
    label: cleanLabel(m.label ?? ''),
    startedAt: m.startedAt,
    startPct: m.startPct === null ? null : clampPct(m.startPct),
    endedAt: m.endedAt,
    endPct: m.endPct === null ? null : clampPct(m.endPct),
    verdict: m.verdict as RunMark['verdict'],
  }
  if (m.session !== undefined) mark.session = m.session
  if (m.seenAt !== undefined) mark.seenAt = m.seenAt

  return mark
}

/**
 * A stored value read back defensively: a malformed log is no log, and a
 * malformed sample or mark is dropped. Percentages are clamped to 0-100,
 * labels made drawable, and samples put in time order.
 */
export function parseLog(value: unknown): UsageLog | null {
  if (typeof value !== 'object' || value === null) return null
  const v = value as Record<string, unknown>
  if (!isFiniteNumber(v.resetsAt) || !Array.isArray(v.samples) || !Array.isArray(v.marks)) return null
  const samples = v.samples.flatMap(x => parseSample(x) ?? []).sort((a, b) => a.t - b.t).slice(-MAX_SAMPLES)
  const marks = v.marks.flatMap(x => parseMark(x) ?? []).slice(-MAX_MARKS)

  return { resetsAt: v.resetsAt, samples, marks }
}

/**
 * Brings the runs' marks up to date: a run seen live gets a mark at its start
 * with the reading then; one that has gone final gets its end, reading and
 * verdict, and one of other agents alone that has ended gets its end and
 * reading with no verdict. Runs first seen already over, or begun before this
 * window, are left out: their start reading is gone. Every open mark of a run
 * still live gets `seenAt = now` (refreshed at most every `SEEN_EVERY_MS`).
 *
 * `session` is this session's key, the same string on every call from one
 * session. With it, the marks this call writes carry it; a mark of another
 * session is never written; and this session's open marks whose run is gone
 * from `runs` (cleared, or lost to a reload) are closed at `now` with no
 * verdict. Without it, behaviour is as before, plus `seenAt`.
 * Answers `log` itself when nothing moved.
 */
export function markRuns(log: UsageLog, runs: readonly Run[], now: number, session?: string): UsageLog {
  let next = log
  const present = new Set<string>()
  const own = session === undefined ? {} : { session }
  for (const run of runs) {
    if (run.startedAt === undefined) continue
    const id = `${run.startedAt}:${run.id}`
    present.add(id)
    const mark = next.marks.find(m => m.id === id)
    if (mark !== undefined && session !== undefined && mark.session !== undefined && mark.session !== session) continue
    const state = runState(run)
    const isOver = state.kind === 'final' || state.kind === 'ended'
    if (mark === undefined) {
      if (isOver || run.startedAt < log.resetsAt - WINDOW_MS) continue
      const at = current(next)
      next = upsertMark(next, { id, runId: run.id, label: cleanLabel(run.parentLabel), startedAt: run.startedAt, startPct: at, endedAt: null, endPct: null, verdict: null, seenAt: now, ...own })
    } else if (mark.endedAt !== null) {
      continue
    } else if (isOver) {
      const verdict = state.kind === 'final' ? state.verdict : null
      next = upsertMark(next, { ...mark, ...own, endedAt: Math.max(now, mark.startedAt), endPct: current(next), verdict })
    } else if (mark.seenAt === undefined || now - mark.seenAt >= SEEN_EVERY_MS || (session !== undefined && mark.session === undefined)) {
      next = upsertMark(next, { ...mark, ...own, seenAt: now })
    }
  }
  if (session === undefined) return next
  for (const m of next.marks) {
    if (m.session === session && m.endedAt === null && !present.has(m.id)) {
      next = upsertMark(next, { ...m, endedAt: Math.max(now, m.startedAt), endPct: current(next), verdict: null })
    }
  }

  return next
}

/** The marks of runs that overlap the window. */
export function marksInWindow(log: UsageLog): RunMark[] {
  const start = log.resetsAt - WINDOW_MS

  return log.marks.filter(m => (m.endedAt ?? m.startedAt) >= start && m.startedAt <= log.resetsAt)
}

/** A mark as shown: never written back to the store. */
export type DisplayMark = RunMark & {
  /** Open in the store but not seen live for `STALE_MARK_MS`: shown ended at its `seenAt` (or start), with no end reading or verdict. */
  isStale: boolean
  /** Written by a session other than the one given. */
  isForeign: boolean
}

/**
 * The marks in the window as shown at `now`: an open mark not seen live (its
 * `seenAt`, else its start) for `STALE_MARK_MS` is shown ended, unless it is
 * `session`'s own (that session closes its own in `markRuns`). Without
 * `session`, no mark is foreign.
 */
export function marksForDisplay(log: UsageLog, now: number, session?: string): DisplayMark[] {
  return marksInWindow(log).map(m => {
    const isForeign = session !== undefined && m.session !== undefined && m.session !== session
    const isOwn = session !== undefined && m.session === session
    const seen = m.seenAt ?? m.startedAt
    if (m.endedAt === null && !isOwn && now - seen > STALE_MARK_MS) {
      return { ...m, endedAt: Math.max(m.startedAt, seen), endPct: null, verdict: null, isStale: true, isForeign }
    }
    return { ...m, isStale: false, isForeign }
  })
}
