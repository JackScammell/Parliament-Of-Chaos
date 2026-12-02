// Pure fan-out bookkeeping, mirroring .claude/rules/fan-out-policy.md.
// Display only: the orchestrator's tally is the record, this is a window on it.
// Every agent is shown; only Parliament members (role `member`) are tallied.
// Any other agent (role `agent`) is working, done or failed, never a verdict.

import type { Attempt, AttemptKind, AttemptStatus, Member, Role, Run, Verdict } from '../types'

/**
 * The four-token verdict vocabulary, most severe first, as
 * .claude/rules/output-standards.md (Review Output Format, item 4) orders it
 * and .claude/rules/fan-out-policy.md (B6) mandates it.
 */
export const VERDICTS: readonly Verdict[] = ['REJECT', 'APPROVE-WITH-NOTES', 'APPROVE', 'NO-FINDINGS']

/**
 * The floor, per .claude/rules/fan-out-policy.md ("The floor as a LIVENESS
 * guarantee"): floor members are tagged in the enumerated set, never dropped,
 * and a non-reporting floor member forces INCOMPLETE. privacy-paranoid is
 * floor only when PII is present, so it is dispatched only then.
 */
const FLOOR = new Set(['grumpy-security-nag', 'grumpy-code-reviewer', 'grumpy-privacy-paranoid'])

/** The floor every review run needs regardless of PII (.claude/rules/fan-out-policy.md, the floor). */
export const CORE_FLOOR = ['grumpy-security-nag', 'grumpy-code-reviewer'] as const

/**
 * Orchestrators spawn the fan-out; they are not members of it
 * (.claude/rules/fan-out-policy.md; .claude/rules/governance.md, Agent Hierarchy).
 */
const ORCHESTRATORS = new Set(['senior-council', 'deliberation-conductor'])

const PREFIX = 'chaos:'
/** Finished runs kept; live runs are kept beyond these, up to MAX_RUNS, so a burst of short runs never evicts one still running. */
const KEPT_RUNS = 5
const MAX_RUNS = 12
/** Bounds on what a runaway orchestrator can make the pane hold. */
const MAX_MEMBERS = 32
const MAX_ATTEMPTS = 3
const MAX_DESCRIPTION = 60

// Longest token first, and no letter or hyphen either side, so APPROVE never
// matches inside APPROVE-WITH-NOTES and REJECT never inside REJECTED.
const TOKEN = /(^|[^A-Za-z-])(APPROVE-WITH-NOTES|NO-FINDINGS|REJECT|APPROVE)(?=$|[^A-Za-z-])/g

/** The member type for a Parliament fan-out member, or null for anything else. */
export function memberType(subagentType: string): string | null {
  if (!subagentType.startsWith(PREFIX)) return null
  // Cleaned and capped as any other agent's type is: the text after the prefix is the engine's, not ours.
  const type = printable(subagentType.slice(PREFIX.length))

  return type === '' || ORCHESTRATORS.has(type) ? null : type
}

/**
 * How a spawn is shown: a Parliament member when it is one and the Agent tool
 * dispatched it; any other agent, a workflow's included, as itself.
 */
export function classify(subagentType: string, isWorkflow = false): { type: string; role: Role } {
  const type = isWorkflow ? null : memberType(subagentType)

  return type === null ? { type: printable(subagentType), role: 'agent' } : { type, role: 'member' }
}

/** One line of printable ASCII, for text the engine or a model wrote. */
export function printable(text: string, max = MAX_DESCRIPTION): string {
  const line = text.replace(/[^\x20-\x7e]+/g, ' ').trim()

  return line.length > max ? `${line.slice(0, max - 3)}...` : line
}

/** Whether a member's verdict is tallied: runs kept from before every agent was shown hold members only. */
export function isTallied(member: Member): boolean {
  return member.role !== 'agent'
}

/** Whether a placement is a Parliament member: `role` absent counts as `member`, as on runs kept from before roles. */
export function isMemberRole(role: Role | undefined): boolean {
  return role !== 'agent'
}

/**
 * Whether a placement or a run involves a Parliament member, so is worth
 * announcing (a toast, the pane opening itself): other agents start too often.
 */
export function announces(target: { role?: Role } | Run): boolean {
  return 'members' in target ? target.members.some(isTallied) : isMemberRole(target.role)
}

/** A stable row key: members are one per type in a run; other agents of one type are told apart by agent id. */
export function memberKey(member: Member): string {
  return isTallied(member) ? member.type : (member.attempts[0]?.agentId ?? member.type)
}

/**
 * Whether a placement keeps its task description: only other agents, which
 * several of one type can share; a member is one per type, its type says enough.
 */
export function keepsDescription(role: Role | undefined, description: string | undefined): description is string {
  return !isMemberRole(role) && description !== undefined && description !== ''
}
// A labelled verdict line: markdown, then `Verdict:` ("Final verdict —" too),
// then the token first. The label is the strong signal; what follows is free.
// No `>` in the prefix: a blockquote is quoted content, never the member's own line.
const LABELLED = /^[\s#*_`~-]*(?:(?:final|run|overall|my)\s+)?verdict[\s*_`]*[:—–-]?[\s*_`]*/i
// A bare verdict line: no list bullet, markdown, the token, then nothing but
// closing markdown or a dash-led reason ("**REJECT** — two Highs").
const BULLET = /^\s*(?:[-*+]|\d+[.)])\s/
const MARKUP = /^[\s#*_`~]*/
const BARE_TAIL = /^[\s*_`.!]*(?:$|[—–]|--?\s)/
const HEAD = /^(APPROVE-WITH-NOTES|NO-FINDINGS|REJECT|APPROVE)(?![A-Za-z-])/
const QUOTED = /^\s*>/
// A CommonMark fence opener or closer: up to three spaces, then three or more ` or ~.
const FENCE = /^ {0,3}(`{3,}|~{3,})/
/** How many of the final non-blank lines outside fences are candidates. */
const VERDICT_WINDOW = 3
/** Longer lines are never matched: no verdict line is this long, and it bounds regex work. */
const MAX_VERDICT_LINE = 500

function namesOneToken(line: string): boolean {
  const found = new Set<string>()
  for (const match of line.matchAll(TOKEN)) found.add(match[2] as string)

  return found.size === 1
}

function labelled(line: string): Verdict | null {
  const prefix = LABELLED.exec(line)
  if (prefix === null || !/verdict/i.test(prefix[0])) return null
  const head = HEAD.exec(line.slice(prefix[0].length))

  return head !== null && namesOneToken(line) ? (head[1] as Verdict) : null
}

function bare(line: string): Verdict | null {
  if (BULLET.test(line)) return null
  const rest = line.replace(MARKUP, '')
  const head = HEAD.exec(rest)
  if (head === null || !BARE_TAIL.test(rest.slice(head[0].length))) return null

  return namesOneToken(line) ? (head[1] as Verdict) : null
}

/** The non-blank lines outside any fenced code block, in order. Fence delimiters are inside. */
function unfencedLines(answer: string): string[] {
  const kept: string[] = []
  let fence: string | null = null
  for (const line of answer.split(/\r\n|\r|\n/)) {
    const marker = FENCE.exec(line)
    const run = marker === null ? '' : (marker[1] as string)
    if (fence === null) {
      if (marker !== null) fence = run
      else if (line.trim() !== '') kept.push(line)
    } else if (
      marker !== null &&
      run[0] === fence[0] &&
      run.length >= fence.length &&
      line.slice(marker[0].length).trim() === ''
    ) {
      fence = null
    }
  }

  return kept
}

/**
 * B6 (.claude/rules/fan-out-policy.md): the verdict is read only from the final
 * verdict line of the member's own output, never from quoted content, reviewed
 * diffs or policy text it echoes. Candidates are the last VERDICT_WINDOW
 * non-blank lines outside fenced code blocks; of those, the last that is either
 * labelled (`Verdict: REJECT`) or a token alone (`**REJECT** — two Highs`)
 * wins. A blockquoted (`>`) line or one over MAX_VERDICT_LINE characters takes
 * a place in the window but is never read. Prose that mentions a token
 * ("APPROVE once the fix lands", "- REJECT: n/a") is never read, so a member
 * with no verdict line is Non-reporting, as the orchestrator counts it.
 */
export function parseVerdict(answer: string): Verdict | null {
  const window = unfencedLines(answer).slice(-VERDICT_WINDOW).reverse()
  for (const line of window) {
    if (line.length > MAX_VERDICT_LINE || QUOTED.test(line)) continue
    const verdict = labelled(line) ?? bare(line)
    if (verdict !== null) return verdict
  }

  return null
}

export function isLive(status: AttemptStatus): boolean {
  return status === 'queued' || status === 'working'
}

export function worst(verdicts: readonly Verdict[]): Verdict | null {
  return VERDICTS.find(v => verdicts.includes(v)) ?? null
}

/** B2.4 (.claude/rules/fan-out-policy.md, Graceful degradation): when more than one attempt delivered, the more severe verdict is tallied. */
export function memberVerdict(member: Member): Verdict | null {
  return worst(member.attempts.flatMap(a => (a.verdict === null ? [] : [a.verdict])))
}

export function hasLiveAttempt(member: Member): boolean {
  return member.attempts.some(a => isLive(a.status))
}

/** Terminal with no verdict: owed its one re-dispatch, or exhausted. */
function isUnreported(member: Member): boolean {
  return !hasLiveAttempt(member) && memberVerdict(member) === null
}

function hasRedispatch(member: Member): boolean {
  return member.attempts.some(a => a.kind === 'redispatch')
}

/** An agent that is not a member ended without an answer: interrupted, an error, killed, or dropped. */
function hasFailed(member: Member): boolean {
  const last = member.attempts[member.attempts.length - 1]

  return last !== undefined && (last.status === 'failed' || last.status === 'non-reporting')
}

export type RunState =
  | { kind: 'live'; finished: number; total: number; worstSoFar: Verdict | null }
  | { kind: 'awaiting-redispatch'; members: string[]; worstSoFar: Verdict | null }
  | {
      kind: 'final'
      verdict: Verdict | 'INCOMPLETE'
      /** Why the run is INCOMPLETE, when it is. */
      reason: 'floor-silent' | 'floor-missing' | null
      worstMember: Verdict | null
      dropped: string[]
    }
  /** Every agent has finished, and none was a Parliament member: there is no verdict to synthesise. */
  | { kind: 'ended'; total: number; failed: number }

export function runState(run: Run): RunState {
  const tallied = run.members.filter(isTallied)
  const verdicts = tallied.flatMap(m => {
    const v = memberVerdict(m)
    return v === null ? [] : [v]
  })
  const worstSoFar = worst(verdicts)

  // Only members decide a review run's state: an agent that is not one never
  // holds its verdict back, however long it runs. A run of other agents alone
  // is open while any of them is. The count is of the deciders too, so a
  // review run never reads "3/7 finished" while every member is still live.
  const deciders = tallied.length > 0 ? tallied : run.members
  if (deciders.some(hasLiveAttempt)) {
    const finished = deciders.filter(m => !hasLiveAttempt(m)).length
    return { kind: 'live', finished, total: deciders.length, worstSoFar }
  }

  if (tallied.length === 0) {
    return { kind: 'ended', total: run.members.length, failed: run.members.filter(hasFailed).length }
  }

  const owed = tallied.filter(m => isUnreported(m) && !hasRedispatch(m))
  if (owed.length > 0) {
    return { kind: 'awaiting-redispatch', members: owed.map(m => m.type), worstSoFar }
  }

  // The floor is a liveness guarantee: a floor member silent after its
  // re-dispatch, or never dispatched, means security/correctness did not run,
  // and the run is INCOMPLETE, never a verdict synthesised from the survivors.
  const exhausted = tallied.filter(isUnreported)
  const final = { kind: 'final', worstMember: worstSoFar } as const
  if (exhausted.some(m => m.isFloor)) {
    const dropped = exhausted.filter(m => !m.isFloor).map(m => m.type)
    return { ...final, verdict: 'INCOMPLETE', reason: 'floor-silent', dropped }
  }
  const dropped = exhausted.map(m => m.type)
  if (missingFloor(run).length > 0) {
    return { ...final, verdict: 'INCOMPLETE', reason: 'floor-missing', dropped }
  }

  return { ...final, verdict: worstSoFar ?? 'NO-FINDINGS', reason: null, dropped }
}

/** Core floor members a review run never dispatched; empty for a run with no reviewers. */
export function missingFloor(run: Run): string[] {
  const tallied = run.members.filter(isTallied)
  if (!tallied.some(m => m.type.startsWith('grumpy-'))) return []

  return CORE_FLOOR.filter(type => !tallied.some(m => m.type === type))
}

/** How an attempt the poll adopted had already ended, carried onto the spawn that replaces it. */
type End = Pick<Attempt, 'status' | 'verdict' | 'durationMs'>

function attempt(agentId: string, kind: AttemptKind, end?: End): Attempt {
  return { agentId, kind, status: end?.status ?? 'working', verdict: end?.verdict ?? null, durationMs: end?.durationMs ?? null }
}

/**
 * An adopted attempt's end as the replacing placement should hold it. Adopted
 * agents are never tallied, so one that ended `done` carries no verdict: as a
 * member it is Non-reporting (completed, no readable verdict) until a
 * `turn.complete` for it, which `applyCompletion` always applies, says otherwise.
 */
function carried(end: End | undefined, role: Role | undefined): End | undefined {
  if (end === undefined || !isMemberRole(role) || end.status !== 'done' || end.verdict !== null) return end
  return { ...end, status: 'non-reporting' }
}

function member(spawn: Spawn, end?: End): Member {
  const role = spawn.role ?? 'member'
  const made: Member = {
    type: spawn.type,
    role,
    isFloor: role === 'member' && FLOOR.has(spawn.type),
    attempts: [attempt(spawn.agentId, 'first', carried(end, role))],
    isDoubleDispatched: false,
  }
  if (keepsDescription(role, spawn.description)) made.description = spawn.description
  if (spawn.isAdopted === true) made.isAdopted = true

  return made
}

/**
 * The newest KEPT_RUNS runs, and older runs with a live agent up to MAX_RUNS in
 * all, oldest first: a finished review can still hold a live agent that is not a member.
 */
function trim(runs: readonly Run[]): Run[] {
  const sorted = [...runs].sort((a, b) => a.id - b.id)
  if (sorted.length <= KEPT_RUNS) return sorted
  const keep = new Set(sorted.slice(-KEPT_RUNS).map(r => r.id))
  for (const run of [...sorted].reverse()) {
    if (keep.size >= MAX_RUNS) break
    if (run.members.some(hasLiveAttempt)) keep.add(run.id)
  }

  return sorted.filter(r => keep.has(r.id))
}

function withRun(runs: readonly Run[], run: Run): Run[] {
  return trim([...runs.filter(r => r.id !== run.id), run])
}

export type Spawn = {
  agentId: string
  type: string
  /** `member` when absent. */
  role?: Role
  description?: string
  parentId: string | null
  parentLabel: string
  at?: number
  /** Placed by the poll from the engine's list, not by `agent.spawn`: a spawn of the same id replaces it. */
  isAdopted?: true
}

/** Whether a dispatch belongs to `run` rather than starting the next one. */
function isJoinable(run: Run, spawn: Spawn): boolean {
  const state = runState(run)
  if (state.kind === 'live' || state.kind === 'awaiting-redispatch') return true
  if (state.kind === 'ended') return false
  // A review run that finished without its floor may be the first wave of a
  // batched fan-out (B1): a member type it has not seen yet is the next wave.
  return (
    (spawn.role ?? 'member') === 'member' &&
    state.reason === 'floor-missing' &&
    !run.members.some(m => isTallied(m) && m.type === spawn.type)
  )
}

/**
 * Places a dispatch. While the parent's current run is open, a dispatch joins
 * it: a member owed its re-dispatch gets that attempt; a member that is still
 * live, has already reported, or has had its re-dispatch gets an extra
 * attempt, flagged (never hidden in a run of its own); any other type, and
 * every agent that is not a member, is a new member of the run. Once the
 * current run is over, the dispatch starts the parent's next. An agent already
 * placed is never placed again, but for one the poll adopted: the spawn is
 * authoritative, since a member queued behind the cap can be listed before its
 * spawn answers, and adopted it would be shown untallied.
 */
export function addSpawn(runs: readonly Run[], spawn: Spawn, options: PlaceOptions = {}): Placed {
  const high = Math.max(options.lastRunId ?? 0, maxRunId(runs))
  const result = (placed: Placing): Placed => ({ ...placed, lastRunId: placed.isNewRun ? high + 1 : high })

  if (!isTracked(runs, spawn.agentId)) return result(place(runs, spawn, high + 1))
  if (spawn.isAdopted === true || !isAdoptedOnly(runs, spawn.agentId)) return result({ runs: [...runs], isNewRun: false })

  // Placed afresh, working unless the adopted attempt had already ended, whose
  // end it carries; the poll and `turn.complete` refine it from there. The next
  // run id is taken before the adopted run goes, so no id is reused. A refused
  // placement keeps the adopted row: dropping it would lose the agent outright.
  const placed = place(withoutAdopted(runs, spawn.agentId), spawn, high + 1, adoptedEnd(runs, spawn.agentId))
  return result(placed.isRefused === true ? { runs: [...runs], isNewRun: false, isRefused: true } : placed)
}

type Placing = { runs: Run[]; isNewRun: boolean; isRefused?: true }

export type Placed = Placing & {
  /**
   * `isRefused`: nothing was placed and retrying will not change that (the run
   * already holds MAX_MEMBERS, or the member already has MAX_ATTEMPTS). The
   * caller should stop offering this agent; the poll should not re-adopt it.
   */
  isRefused?: true
  /** The highest run id this session has used, a new run's included: keep it as PluginState's `lastRunId`. */
  lastRunId: number
}

export type PlaceOptions = {
  /** The session's high-water run id (PluginState `lastRunId`): a new run's id is above it, so ids never repeat after a clear. */
  lastRunId?: number
}

function maxRunId(runs: readonly Run[]): number {
  return runs.reduce((max, r) => Math.max(max, r.id), 0)
}

/** How the adopted attempt for `agentId` ended, or undefined while it is live. */
function adoptedEnd(runs: readonly Run[], agentId: string): End | undefined {
  for (const r of runs) {
    for (const m of r.members) {
      const a = m.attempts.find(x => x.agentId === agentId)
      if (a !== undefined && !isLive(a.status)) return { status: a.status, verdict: a.verdict, durationMs: a.durationMs }
    }
  }
  return undefined
}

function holds(m: Member, agentId: string): boolean {
  return m.attempts.some(a => a.agentId === agentId)
}

/** Whether every member holding `agentId` is one the poll adopted. */
function isAdoptedOnly(runs: readonly Run[], agentId: string): boolean {
  return runs.every(r => r.members.every(m => !holds(m, agentId) || m.isAdopted === true))
}

/** The runs without the adopted member holding `agentId`, and without a run it leaves empty. */
function withoutAdopted(runs: readonly Run[], agentId: string): Run[] {
  return runs.flatMap(r => {
    if (!r.members.some(m => holds(m, agentId))) return [r]
    const members = r.members.filter(m => !holds(m, agentId))
    return members.length === 0 ? [] : [{ ...r, members }]
  })
}

function place(runs: readonly Run[], spawn: Spawn, id: number, end?: End): Placing {
  const refused: Placing = { runs: [...runs], isNewRun: false, isRefused: true }
  const current = [...runs].reverse().find(r => r.parentId === spawn.parentId)

  if (current !== undefined && isJoinable(current, spawn)) {
    const existing = isMemberRole(spawn.role) ? current.members.find(m => isTallied(m) && m.type === spawn.type) : undefined
    if (existing !== undefined) {
      if (existing.attempts.length >= MAX_ATTEMPTS) return refused
      const isOwed = !hasLiveAttempt(existing) && memberVerdict(existing) === null && !hasRedispatch(existing)
      const updated: Member = {
        ...existing,
        attempts: [...existing.attempts, attempt(spawn.agentId, isOwed ? 'redispatch' : 'extra', carried(end, spawn.role))],
        isDoubleDispatched: existing.isDoubleDispatched || !isOwed,
      }
      const members = current.members.map(m => (m === existing ? updated : m))
      return { runs: withRun(runs, { ...current, members }), isNewRun: false }
    }
    if (current.members.length >= MAX_MEMBERS) return refused

    return { runs: withRun(runs, { ...current, members: [...current.members, member(spawn, end)] }), isNewRun: false }
  }

  const run: Run = { id, parentId: spawn.parentId, parentLabel: spawn.parentLabel, members: [member(spawn, end)] }
  if (spawn.at !== undefined) run.startedAt = spawn.at

  return { runs: withRun(runs, run), isNewRun: true }
}

export function isTracked(runs: readonly Run[], agentId: string): boolean {
  return runs.some(r => r.members.some(m => m.attempts.some(a => a.agentId === agentId)))
}

export type Completion = { agentId: string; reason: string; answer: string; durationMs: number }

/**
 * An agent's turn ended. A member is classified per the detection table; any
 * other agent is done when it answered and failed when it did not.
 */
export function applyCompletion(runs: readonly Run[], done: Completion): Run[] {
  const isAnswer = done.reason === 'answer'

  return runs.map(run => ({
    ...run,
    members: run.members.map(m => {
      if (!m.attempts.some(a => a.agentId === done.agentId)) return m
      const parsed = isAnswer && isTallied(m) ? parseVerdict(done.answer) : null
      const end = (a: Attempt): Attempt => {
        // B2.4: a member resumed and reporting again keeps the more severe verdict; no verdict never erases one.
        const verdict = worst([a.verdict, parsed].filter((v): v is Verdict => v !== null))
        const status: AttemptStatus = verdict !== null ? 'done' : !isAnswer ? 'failed' : isTallied(m) ? 'non-reporting' : 'done'
        // Known limit: the duration is the latest turn's, not the sum of the turns.
        return { ...a, status, verdict, durationMs: done.durationMs }
      }
      return { ...m, attempts: m.attempts.map(a => (a.agentId === done.agentId ? end(a) : a)) }
    }),
  }))
}

export type AgentRow = { id: string; status: string }

/**
 * Refines live attempts from `$.agent.list()`: pending is queued behind the
 * cap; failed or killed failed. A member listed completed waits for its
 * answer, where its verdict is; any other agent listed completed is done. An
 * agent in `ended` (seen in the list, then dropped by the engine with no
 * answer delivered) is terminal: a member Non-reporting, as the detection
 * table classifies it; any other agent failed. Answers the very same `runs`
 * when nothing changed, so the caller writes nothing.
 */
export function applyAgentList(runs: Run[], rows: readonly AgentRow[], ended: ReadonlySet<string> = new Set()): Run[] {
  const byId = new Map(rows.map(row => [row.id, row.status]))
  let isChanged = false
  const refine = (m: Member) => (a: Attempt): Attempt => {
    if (!isLive(a.status)) return a
    const listed = byId.get(a.agentId)
    const isMember = isTallied(m)
    const status: AttemptStatus =
      listed === undefined ? (ended.has(a.agentId) ? (isMember ? 'non-reporting' : 'failed') : a.status)
      : listed === 'pending' ? 'queued'
      : listed === 'failed' || listed === 'killed' ? 'failed'
      : listed === 'completed' ? (isMember ? a.status : 'done')
      : 'working'
    if (status === a.status) return a
    isChanged = true
    return { ...a, status }
  }
  const next = runs.map(run => ({
    ...run,
    members: run.members.map(m => ({ ...m, attempts: m.attempts.map(refine(m)) })),
  }))

  return isChanged ? next : runs
}

export function hasLive(runs: readonly Run[]): boolean {
  return runs.some(r => r.members.some(hasLiveAttempt))
}

/** A finished run in a word or two: its verdict, or for a run of other agents how they ended. */
export function outcome(state: RunState): string {
  if (state.kind === 'final') return state.verdict
  if (state.kind === 'ended') return state.failed === 0 ? 'done' : `done, ${state.failed} failed`

  return state.kind
}

/** One line for the status bar about the newest run. */
export function statusLine(run: Run | undefined): string | undefined {
  if (run === undefined) return undefined
  const state = runState(run)
  if (state.kind === 'live') {
    const so = state.worstSoFar === null ? '' : ` · worst so far ${state.worstSoFar}`
    return `fan-out ${state.finished}/${state.total}${so}`
  }
  if (state.kind === 'awaiting-redispatch') return `fan-out: re-dispatch owed (${state.members.join(', ')})`
  if (state.kind === 'ended') return `fan-out: ${outcome(state)}`

  return state.reason === null ? `fan-out: ${state.verdict}` : `fan-out: ${state.verdict} (${REASON[state.reason]})`
}

export const REASON = { 'floor-silent': 'floor never reported', 'floor-missing': 'floor not dispatched' } as const
