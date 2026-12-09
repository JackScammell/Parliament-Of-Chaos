import type { AgentInfo, Timer } from 'claude-code'

import type { Run } from '../types'
import { isTracked, printable } from './tally'

// The poll's and adoption's state, and the pure parts of both. The poll,
// `adopt` and `place` read and write through `$`, which the loader follows only
// into functions declared in the hooks module itself, so they stay in
// register.tsx and reach this state through the functions below.

export const POLL_MS = 1000
/** An agent seen in the list and then missing for this many polls has been dropped. */
const DROPPED_AFTER = 2
/**
 * List rows of a loop running, which the poll may adopt. Not `pending`: a forked
 * skill's loop starts running, so a pending row is almost always an Agent-tool
 * spawn queued behind the cap, whose `agent.spawn` has yet to answer.
 */
const LIVE_ROWS = new Set(['running', 'waiting'])
/** Spawn ids remembered against adoption; far more than can be live at once. */
const MAX_SPAWNED = 1000

// Module state, rebuilt on every reload (when the engine also drops this
// module's timers): the poll, and which live agents the list has shown.
let pollTimer: Timer | null = null
let isBeating = false
const presence = new Map<string, { isSeen: boolean; missed: number }>()
// Agents `agent.spawn` started, noted the moment it answers, so the poll never
// adopts one first and places a member as a plain agent; and the unspawned
// loops the last poll saw, adopted only when the next poll still lists them.
const spawned = new Set<string>()
let candidates = new Set<string>()
// Agents whose placement was refused (a full run, or a member out of attempts):
// placing them again cannot succeed, so the poll never offers them again.
const refused = new Set<string>()
/** While nothing of ours is live and no candidate waits, the poll lists agents only every this many beats. */
export const IDLE_LIST_EVERY = 5
// Idle beats since the last listing; it starts due, so the first beat of a session (or a reload) lists.
let idleBeats = IDLE_LIST_EVERY - 1

/** Notes an agent whose placement was refused, so the poll never re-adopts it. */
export function noteRefused(agentId: string): void {
  refused.add(agentId)
  if (refused.size > MAX_SPAWNED) refused.delete(refused.values().next().value as string)
}

/**
 * Whether this beat should list the engine's agents: every beat while anything
 * of ours is live or an adoption candidate waits, else every IDLE_LIST_EVERY-th.
 */
export function listDue(isLive: boolean): boolean {
  if (isLive || candidates.size > 0) {
    idleBeats = 0
    return true
  }
  idleBeats = (idleBeats + 1) % IDLE_LIST_EVERY

  return idleBeats === 0
}

/** Cancels the previous poll timer, if any (a reload or a second session start). */
export function cancelPoll(): void {
  pollTimer?.cancel()
}

/** Keeps the poll timer just started, so the next start can cancel it. */
export function keepPoll(timer: Timer): void {
  pollTimer = timer
}

/** Starts a beat unless one is already running: answers false when it is. */
export function beginBeat(): boolean {
  if (isBeating) return false
  isBeating = true
  return true
}

export function endBeat(): void {
  isBeating = false
}

/** Notes an agent `agent.spawn` started, so the poll never adopts it. */
export function noteSpawned(agentId: string): void {
  spawned.add(agentId)
  // Insertion order: the first id is the oldest, long since placed or gone.
  if (spawned.size > MAX_SPAWNED) spawned.delete(spawned.values().next().value as string)
}

/**
 * The listed loops to adopt now: running, placed by no `agent.spawn`, not yet
 * tracked, and already a candidate at the last poll. The rest of the fresh ones
 * become the next poll's candidates.
 */
export function readyToAdopt(list: readonly Run[], agents: readonly AgentInfo[]): AgentInfo[] {
  const fresh = agents.filter(a => LIVE_ROWS.has(a.status) && !spawned.has(a.id) && !refused.has(a.id) && !isTracked(list, a.id))
  const ready = fresh.filter(a => candidates.has(a.id))
  candidates = new Set(fresh.filter(a => !candidates.has(a.id)).map(a => a.id))

  return ready
}

/** Live agents the engine has dropped from its list after it had shown them. */
export function droppedAgents(list: readonly Run[], listed: ReadonlySet<string>): Set<string> {
  const live = list.flatMap(r => r.members.flatMap(m => m.attempts.filter(a => a.status === 'queued' || a.status === 'working')))
  const dropped = new Set<string>()
  for (const { agentId } of live) {
    const seen = presence.get(agentId) ?? { isSeen: false, missed: 0 }
    const now = listed.has(agentId) ? { isSeen: true, missed: 0 } : { ...seen, missed: seen.isSeen ? seen.missed + 1 : 0 }
    presence.set(agentId, now)
    if (now.missed >= DROPPED_AFTER) dropped.add(agentId)
  }
  // Forget agents no longer live, so presence holds only the current attempts.
  const liveIds = new Set(live.map(a => a.agentId))
  for (const id of presence.keys()) if (!liveIds.has(id)) presence.delete(id)

  return dropped
}

// Parent labels already read, by parent id: one `$.agent.list()` per parent, not per spawn.
const labels = new Map<string, string>()

/** The label kept for a parent id, if one was read. */
export function knownLabel(parentId: string): string | undefined {
  return labels.get(parentId)
}

/** Keeps a parent's label, oldest forgotten first past MAX_SPAWNED. */
export function keepLabel(parentId: string, label: string): void {
  labels.set(parentId, label)
  if (labels.size > MAX_SPAWNED) labels.delete(labels.keys().next().value as string)
}

/** A display step not settled by then is given up on, so a hung engine call cannot hold up the steps after it. */
export const DISPLAY_TIMEOUT_MS = 10 * 1000

// The spawn and turn hooks' display work, one step at a time in arrival order,
// so a member's placement always lands before its completion.
let display: Promise<void> = Promise.resolve()

/**
 * Runs `work` after every display step queued before it, never awaited by the
 * caller: the hook returns its event's result at once, and a slow or hung
 * engine call stalls only the pane. Each step is raced against `timeout`, so a
 * hung one frees the steps after it (which may then overtake it: order is
 * kept for every step that settles in time). Failures are swallowed here.
 */
export function queueDisplay(work: () => Promise<void>, timeout: () => Promise<void>): void {
  display = display
    .then(() => Promise.race([work().catch(() => {}), timeout().catch(() => {})]))
    .catch(() => {})
}

// Run-id allocation: placing a new run and clearing the runs each read and
// raise `lastRunId` inside one step of this chain, so a clear can never land
// between a placement's read of the high-water mark and its write.
let runIds: Promise<unknown> = Promise.resolve()

/** Runs `work` once every run-id step queued before it has settled; answers its result. */
export function withRunIds<T>(work: () => Promise<T>): Promise<T> {
  const done = runIds.then(work)
  runIds = done.catch(() => {})
  return done
}

export function labelOf(agents: readonly AgentInfo[], parentId: string | undefined): string {
  if (parentId === undefined) return 'main'
  const parent = agents.find(a => a.id === parentId)

  const label = parent === undefined ? parentId.slice(0, 8) : parent.type.replace(/^chaos:/, '')

  return label.replace(/[^\x20-\x7e]/g, '?')
}

/** The prefix of a workflow run's parent id; `workflowParent` writes it and `isWorkflowParent` reads it. */
const WORKFLOW_PREFIX = 'workflow:'

/** A workflow run's own parent: `workflow:<runId>`, labelled with the id's first few characters. */
export function workflowParent(runId: string): { parentId: string; parentLabel: string } {
  const id = printable(runId, 64)
  const short = id.replace(/^wf_/, '').slice(0, 8)

  return { parentId: `${WORKFLOW_PREFIX}${id}`, parentLabel: short === '' ? 'workflow' : `workflow ${short}` }
}

/** Whether a run's parent id is one `workflowParent` wrote: the run belongs to a workflow. */
export function isWorkflowParent(parentId: string | null | undefined): boolean {
  return (parentId ?? '').startsWith(WORKFLOW_PREFIX)
}
