/** The four-token vocabulary of fan-out-policy.md B6, most severe first. */
export type Verdict = 'REJECT' | 'APPROVE-WITH-NOTES' | 'APPROVE' | 'NO-FINDINGS'

/**
 * One dispatch of a member, per the detection table: live (`queued`, `working`)
 * or terminal (`done` with a verdict, `non-reporting` without one, `failed`).
 */
export type AttemptStatus = 'queued' | 'working' | 'done' | 'non-reporting' | 'failed'

/**
 * Why a dispatch happened: the member's first, its one B2 re-dispatch (owed
 * because it ended with no verdict), or an extra beyond those (flagged).
 */
export type AttemptKind = 'first' | 'redispatch' | 'extra'

export type Attempt = {
  agentId: string
  kind: AttemptKind
  status: AttemptStatus
  verdict: Verdict | null
  durationMs: number | null
}

/**
 * `member`: a Parliament fan-out member (a `chaos:` agent other than the
 * orchestrators, dispatched by the Agent tool), whose verdict is tallied under
 * the B2/B6 and floor rules. `agent`: any other agent (general-purpose,
 * Explore, Plan, a workflow's, a forked skill or command, an orchestrator),
 * shown as working, done or failed and never tallied.
 */
export type Role = 'member' | 'agent'

/** A member of one run: its first dispatch and, at most, its one re-dispatch. */
export type Member = {
  /** A Parliament member's type without the `chaos:` prefix; any other agent's type as the engine gave it. */
  type: string
  /** Absent on runs kept from before other agents were shown: those are all `member`. */
  role?: Role
  /** An `agent`'s short task description, to tell apart several of one type. */
  description?: string
  isFloor: boolean
  attempts: Attempt[]
  /** Set when a dispatch arrived while an earlier one was still live. */
  isDoubleDispatched: boolean
  /** Placed by the poll from the engine's list with no `agent.spawn`; a later spawn of the same id replaces it. */
  isAdopted?: true
}

/** One fan-out: the agents one loop (an orchestrator's, or main) had running together. */
export type Run = {
  id: number
  /** The spawning loop's agent id; null for the main loop. */
  parentId: string | null
  parentLabel: string
  members: Member[]
  /** When the run's first member was dispatched (`$.clock.now()` ms); absent on runs kept from before it was recorded. */
  startedAt?: number
}

/** The viewer's display choices, kept across sessions in `$.store`. */
export type Prefs = {
  /** No animation: the ghosts hold still. */
  isStill: boolean
  /** No ghosts at all: the text rows alone (screen readers, copy and paste). */
  isPlain: boolean
}

/** One reading of the five-hour window: when (`t`, ms since the Unix epoch, the `Date.now()` clock) and how much of it was used (`pct`, percent, 0-100). */
export type UsageSample = { t: number; pct: number }

/** A fan-out run's footprint in the window, so its share of it can be read off. */
export type RunMark = {
  /** `<run startedAt>:<run id>`: unique across sessions sharing one window. */
  id: string
  runId: number
  label: string
  startedAt: number
  /** The window's reading when the run started and ended; null with no reading yet. */
  startPct: number | null
  endedAt: number | null
  endPct: number | null
  verdict: Verdict | 'INCOMPLETE' | null
  /** The key of the session that wrote the mark; absent on marks written before sessions were recorded. Only that session writes it. */
  session?: string
  /** When the run was last seen live (ms since the Unix epoch); an open mark unseen for 10 minutes is shown as ended. */
  seenAt?: number
}

/**
 * One five-hour window's record, kept across sessions in `$.store`; the mod's own, as no usage history API exists.
 * `resetsAt` is when the window resets, in ms since the Unix epoch (the `Date.now()` clock, as parsed from the API's reset time).
 */
export type UsageLog = { resetsAt: number; samples: UsageSample[]; marks: RunMark[] }

/** What the pane draws the burn-up from: the window's log, and when it was last checked (`checkedAt`, ms since the Unix epoch, the `Date.now()` clock). */
export type UsageView = { log: UsageLog | null; checkedAt: number }

declare module 'claude-code' {
  interface PluginState {
    'parliament-fanout': {
      runs: Run[]
      prefs: Prefs
      usage: UsageView
      /** The highest run id used this session, kept through `/fanout clear` so run ids never repeat; pass it to `addSpawn`. */
      lastRunId: number
    }
  }
}
