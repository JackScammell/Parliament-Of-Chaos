import { expect, mock, test } from 'claude-code/testing'
import type { Engine } from 'claude-code/testing'
import type { AgentSpawnInput, AgentStatus, On } from 'claude-code'

// The wiring between the hooks and the engine: how often the poll lists agents,
// how the usage sync queues and writes, how the burn-up keys its marks to a
// session, and what a refused placement leaves behind. Each test stands up its
// own engine beneath the mod (as fanout.test.tsx does), with a store it can
// count writes on and hold reads in.

const PANE = {
  plugin: 'parliament-fanout',
  component: 'Pane',
  requestId: 'parliament-fanout',
  props: {
    title: 'Fan-out',
    isFocused: false,
    bodyColumns: 80,
    placement: 'dock',
    scroll: { offset: 0, bodyRows: 30 },
    view: {},
  },
} as const

const BEAT_MS = 1000
const SYNC_TIMEOUT_MS = 10 * 1000
const DISPLAY_TIMEOUT_MS = 10 * 1000
const RESETS_AT = '2026-10-07T15:00:00.000Z'
/** Four hours before the reset: the pane's words read "resets in 4h…" at exactly this time. */
const START = Date.parse('2026-10-07T11:00:00.000Z')
const FOREVER = 24 * 60 * 60 * 1000

type Row = { id: string; status: AgentStatus; type: string; description: string; parentId?: string }

type RigOptions = {
  /** The five-hour reading `session.usage` and `session.measure` report; null for none (off a subscription). */
  percentUsed?: number | null
  /** What the store holds at the start. */
  entries?: Record<string, unknown>
  /** Holds `store.get('usage')` call n from the session's start; the hold can be changed later on the rig. */
  holdUsageGet?: (n: number, clock: { sleep: (ms: number) => Promise<void> }) => Promise<void>
  /** The session's `startedAt` as `session.usage` reports it; changeable later on the rig. */
  startedAt?: number
  /** Whether `command.register` call n (from 1) is refused; none is by default. */
  refusesRegister?: (n: number) => boolean
}

/** A hold on each `session.usage` read, set on the rig. */
type Hold = (() => Promise<void>) | null

function spawnOf(subagentType: string): AgentSpawnInput {
  return {
    tool_use_id: `toolu_${subagentType}`,
    prompt: 'review the diff',
    description: subagentType,
    subagentType,
    provider: { plugin: 'engine', tier: 'core' },
    parentModel: 'test',
    background: true,
    fork: false,
  }
}

/**
 * A session started on a mocked clock at START, with a store in memory whose
 * `usage` reads can be held (`holdUsageGet`) and whose writes are recorded, and
 * counts of the engine calls the tests pin.
 */
async function rig($: Engine, on: On, options: RigOptions = {}) {
  const clock = mock.clock(on, { now: START })
  const store: Record<string, unknown> = { ...(options.entries ?? {}) }
  const writes: { key: string; value: unknown }[] = []
  const calls = { list: 0, usage: 0, usageGets: 0, registers: 0, statuses: 0 }
  const toasts: string[] = []
  const rig = {
    clock,
    store,
    writes,
    calls,
    toasts,
    listed: [] as Row[],
    /** When set, each `store.get('usage')` waits on this before answering. */
    holdUsageGet: (options.holdUsageGet === undefined ? null : (n: number) => options.holdUsageGet!(n, clock)) as ((n: number) => Promise<void>) | null,
    holdSessionUsage: null as Hold,
    /** When set, each `agent.list` waits on this before answering. */
    holdList: null as Hold,
    startedAt: (options.startedAt ?? START) as number | undefined,
    reading: { percentUsed: options.percentUsed === undefined ? 20 : options.percentUsed, resetsAt: RESETS_AT },
    usageWrites: () => writes.filter(w => w.key === 'usage'),
  }
  const limits = () => (rig.reading.percentUsed === null ? [] : [{ kind: 'five_hour', percentUsed: rig.reading.percentUsed, resetsAt: rig.reading.resetsAt }])
  const usage = () => ({ startedAt: rig.startedAt, context: {}, rateLimits: limits() })

  let next = 0
  on('store.get', async ($, e) => {
    if (e.key === 'usage') {
      const n = ++calls.usageGets
      if (rig.holdUsageGet !== null) await rig.holdUsageGet(n)
    }
    return { value: store[e.key] as never }
  })
  on('store.set', ($, e) => {
    writes.push({ key: e.key, value: e.value })
    store[e.key] = e.value
    return { value: undefined }
  })
  on('session.usage', async () => {
    calls.usage++
    if (rig.holdSessionUsage !== null) await rig.holdSessionUsage()
    return { value: usage() as never }
  })
  on('agent.spawn', () => ({ model: 'test', agentId: `agent-${++next}` }))
  on('agent.list', async () => {
    calls.list++
    if (rig.holdList !== null) await rig.holdList()
    return { value: rig.listed.map(r => ({ ...r })) as never }
  })
  on('ui.open', () => ({ value: { isPlaced: true } }))
  on('ui.toast', ($, e) => {
    toasts.push(JSON.stringify(e))
    return { value: undefined }
  })
  on('ui.status', () => {
    calls.statuses++
    return { value: undefined }
  })
  on('command.register', () => {
    const n = ++calls.registers
    if (options.refusesRegister?.(n) === true) throw new Error('/fanout refused: the plugin other registered it already')
    return { value: { command: 'fanout' } }
  })
  on('session.start', ($, e) => ({ cwd: e.cwd }))
  on('session.measure', ($, e) => ({ changed: e.changed }))
  on('turn.complete', ($, e) => ({ text: e.answer }))

  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })

  // The same object the hooks above read, so a test's `listed` and holds reach them.
  return Object.assign(rig, {
    /** The engine pushes the current reading, unchanged or not. */
    async measure() {
      await $.session.measure({ ...usage(), context: {} as never, changed: ['rateLimits'] } as never)
    },
    async beats(n: number) {
      for (let i = 0; i < n; i++) await clock.advance(BEAT_MS)
    },
  })
}

async function finish($: Engine, agentId: string, answer: string) {
  await $.turn.complete({ agentId, answer, reason: 'answer', durationMs: 4200, isAborted: false, turnId: agentId })
}

type StoredLog = { marks: { runId: number; session?: string; verdict: string | null; endedAt: number | null }[] }

/** The pane's usage words: the "5-hour window" line, its burn line and its run lines. */
async function usageWords($: Engine): Promise<string[]> {
  const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
  const words: string[] = []
  for (const pattern of [/^5-hour window/, /^Burn|^No burn/, /^Run \d+ · .*: /]) {
    const found = await ui.find({ type: 'Text', text: pattern })
    if (found !== undefined) words.push(JSON.stringify(found))
  }
  await ui.unmount()
  return words
}

// 1. Idle poll

test('idle, the poll lists agents once every five beats; with a member live, every beat', async ($, on) => {
  const r = await rig($, on, { percentUsed: null })
  await r.clock.settle()

  // Any ten consecutive idle beats hold exactly two listings, whatever the phase.
  const idleFrom = r.calls.list
  await r.beats(10)
  expect(r.calls.list - idleFrom).toBe(2)

  await $.agent.spawn(spawnOf('chaos:grumpy-security-nag'))
  r.listed = [{ id: 'agent-1', status: 'running', type: 'chaos:grumpy-security-nag', description: '' }]
  const liveFrom = r.calls.list
  await r.beats(5)
  expect(r.calls.list - liveFrom).toBe(5)

  // Finished, nothing of ours is live again: back to the idle rate.
  r.listed = []
  await finish($, 'agent-1', 'Verdict: APPROVE')
  await r.beats(1)
  const backFrom = r.calls.list
  await r.beats(10)
  expect(r.calls.list - backFrom).toBe(2)
})

// 2. Usage sync queue

test('a burst of sync requests runs one sync and folds the rest into one pending', async ($, on) => {
  const r = await rig($, on)
  await r.clock.settle()
  const usageCallsBefore = r.calls.usage
  const writesBefore = r.usageWrites().length

  // Every usage read takes 100 ms, so the first sync is still out through the burst
  // (unheld, each awaited spawn would let its own sync finish before the next).
  // The members are spawned in the burst but finished only after it, so run 1 is
  // live when the syncs read it: a run first seen already over gets no mark (see
  // the next test).
  r.holdSessionUsage = () => r.clock.sleep(100)
  await $.agent.spawn(spawnOf('chaos:grumpy-security-nag'))
  await $.agent.spawn(spawnOf('chaos:grumpy-code-reviewer'))
  for (let i = 0; i < 4; i++) await $.agent.spawn(spawnOf('general-purpose'))

  // Six requests: one sync running, none finished.
  expect(r.calls.usage - usageCallsBefore).toBe(1)
  expect(r.usageWrites().length - writesBefore).toBe(0)

  await r.clock.advance(100)
  await r.clock.advance(100)
  await r.clock.advance(100)

  // Exactly two syncs ran: the first, and one that folded in the other five.
  expect(r.calls.usage - usageCallsBefore).toBe(2)
  const burst = r.usageWrites().slice(writesBefore)
  expect(burst.length).toBeGreaterThan(0)
  expect(burst.length).toBeLessThanOrEqual(2)
  // The last write saw the burst's end: run 1 marked, still open.
  const open = (burst[burst.length - 1]?.value as StoredLog).marks.find(m => m.runId === 1)
  expect(open).toBeDefined()
  expect(open?.endedAt).toBeNull()
  expect(open?.verdict).toBeNull()

  // The floor members finish; the next sync closes the mark with the run's verdict.
  const afterBurst = r.usageWrites().length
  await finish($, 'agent-1', 'Verdict: APPROVE')
  await finish($, 'agent-2', 'Verdict: REJECT')
  await r.clock.advance(100)
  await r.clock.advance(100)
  await r.clock.advance(100)
  await r.clock.settle()

  const closing = r.usageWrites().slice(afterBurst)
  expect(closing.length).toBeGreaterThan(0)
  const closed = (closing[closing.length - 1]?.value as StoredLog).marks.find(m => m.runId === 1)
  expect(closed?.endedAt).not.toBeNull()
  expect(closed?.verdict).toBe('REJECT')
})

test('a run that starts and ends before any sync reads it gets no mark', async ($, on) => {
  const r = await rig($, on)
  await r.clock.settle()
  const usageCallsBefore = r.calls.usage
  const writesBefore = r.usageWrites().length

  // The spawn's sync is held on its usage read while the run starts and goes final,
  // so the first sync to read the runs finds run 1 already over: its start reading
  // is gone, and markRuns leaves it out.
  r.holdSessionUsage = () => r.clock.sleep(100)
  await $.agent.spawn(spawnOf('chaos:grumpy-security-nag'))
  await finish($, 'agent-1', 'Verdict: APPROVE')
  await r.clock.advance(100)
  await r.clock.advance(100)
  await r.clock.advance(100)
  await r.clock.settle()

  // The syncs did run; they found nothing to write.
  expect(r.calls.usage - usageCallsBefore).toBe(2)
  expect(r.usageWrites().length).toBe(writesBefore)
  expect(((r.store.usage as StoredLog | undefined)?.marks ?? []).find(m => m.runId === 1)).toBeUndefined()
})

test('a sync whose store read never answers frees the queue after SYNC_TIMEOUT_MS', async ($, on) => {
  // The session's first sync reads the log and hangs there; every later read answers.
  const r = await rig($, on, { holdUsageGet: (n, clock) => (n === 1 ? clock.sleep(FOREVER) : Promise.resolve()) })
  await r.clock.settle()
  expect(r.usageWrites().length).toBe(0)
  const hung = r.calls.usageGets
  const writesBefore = r.usageWrites().length

  await $.agent.spawn(spawnOf('chaos:grumpy-security-nag'))
  await r.clock.advance(SYNC_TIMEOUT_MS - 1000)
  // Still held behind the hung sync.
  expect(r.usageWrites().length).toBe(writesBefore)

  await r.clock.advance(1000)
  await r.clock.settle()
  expect(r.calls.usageGets).toBeGreaterThan(hung)
  const writes = r.usageWrites().slice(writesBefore)
  expect(writes.length).toBe(1)
  expect((writes[0]?.value as StoredLog).marks.map(m => m.runId)).toEqual([1])
})

test('a spawn is answered at once even when the agent list never answers; the pane catches up after the timeout', async ($, on) => {
  const r = await rig($, on, { percentUsed: null })
  await r.clock.settle()
  r.holdList = () => r.clock.sleep(FOREVER)

  // A spawn inside a parent needs the parent's label, which lists the agents: that list hangs.
  const started = await $.agent.spawn({ ...spawnOf('chaos:grumpy-security-nag'), parentAgentId: 'agent-parent' })
  expect(started.agentId).toBe('agent-1')

  // The hung placement holds the display queue only until its timeout; the next spawn is then placed.
  await r.clock.advance(DISPLAY_TIMEOUT_MS)
  await $.agent.spawn(spawnOf('chaos:grumpy-code-reviewer'))
  await r.clock.settle()
  const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
  expect(await ui.find({ type: 'Text', text: /grumpy-code-reviewer/ })).toBeDefined()
  await ui.unmount()
})

test('a sync whose store read answers after its timeout writes nothing over the newer sync', async ($, on) => {
  // The session's first sync reads 20% and then waits on the log for SYNC_TIMEOUT_MS + 3 s.
  const r = await rig($, on, { holdUsageGet: (n, clock) => (n === 1 ? clock.sleep(SYNC_TIMEOUT_MS + 3000) : Promise.resolve()) })
  await r.clock.settle()
  expect(r.usageWrites().length).toBe(0)

  // A newer reading, and a spawn whose sync runs once the hung one times out.
  r.reading.percentUsed = 50
  await $.agent.spawn(spawnOf('chaos:grumpy-security-nag'))
  await r.clock.advance(SYNC_TIMEOUT_MS)
  await r.clock.settle()
  const newer = r.usageWrites().length
  expect(newer).toBeGreaterThan(0)
  const fresh = r.store.usage

  // The stale sync's read answers now: it must not write its 20% over the 50% log.
  await r.clock.advance(5000)
  await r.clock.settle()
  expect(r.usageWrites().length).toBe(newer)
  expect(r.store.usage).toEqual(fresh)
  const words = await usageWords($)
  expect(words.join(' ')).not.toMatch(/20%/)
})

// 3. Unchanged reading

test('an unchanged reading within the minute rewrites neither the usage words nor the store', async ($, on) => {
  const r = await rig($, on)
  await r.clock.settle()
  const words = await usageWords($)
  expect(words[0]).toMatch(/resets in 4h/)
  const writesBefore = r.usageWrites().length

  // Three pushes of the same reading, 40 s in all: inside the minute (and its 5 s slack).
  for (const step of [10_000, 10_000, 20_000]) {
    await r.clock.advance(step)
    await r.measure()
    await r.clock.settle()
  }

  expect(r.usageWrites().length).toBe(writesBefore)
  // Rewritten at 40 s, the reset would read 3h 59m.
  expect(await usageWords($)).toEqual(words)
})

// 4. Session marks

test('a run of this session is marked with the session; another session’s mark reads "other session"', async ($, on) => {
  const foreign = {
    resetsAt: Date.parse(RESETS_AT),
    samples: [{ t: Date.parse('2026-10-07T10:30:00.000Z'), pct: 10 }],
    marks: [
      {
        id: `${Date.parse('2026-10-07T10:30:00.000Z')}:7`,
        runId: 7,
        label: 'main',
        startedAt: Date.parse('2026-10-07T10:30:00.000Z'),
        startPct: 10,
        endedAt: Date.parse('2026-10-07T10:40:00.000Z'),
        endPct: 15,
        verdict: 'APPROVE',
        session: 'another-session',
      },
    ],
  }
  const r = await rig($, on, { entries: { usage: foreign } })
  await r.clock.settle()

  await $.agent.spawn(spawnOf('chaos:grumpy-security-nag'))
  await r.clock.settle()

  const stored = r.store.usage as StoredLog
  expect(stored.marks.find(m => m.runId === 1)?.session).toBe(String(START))
  expect(stored.marks.find(m => m.runId === 7)?.session).toBe('another-session')

  const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
  expect(await ui.find({ type: 'Text', text: /Run 7 · main \(other session\)/ })).toBeDefined()
  expect(await ui.find({ type: 'Text', text: /Run 1 · main: running/ })).toBeDefined()
  expect(await ui.find({ type: 'Text', text: /Run 1 · main \(other session\)/ })).toBeUndefined()
  await ui.unmount()
})

test('with no session key read yet (as after a reload), a session.measure sync tags the run’s mark', async ($, on) => {
  // No sync so far could read a key: the session reported no start time.
  const r = await rig($, on, { startedAt: Number.NaN })
  await r.clock.settle()
  await $.agent.spawn(spawnOf('chaos:grumpy-security-nag'))
  await r.clock.settle()
  const untagged = (r.store.usage as StoredLog).marks.find(m => m.runId === 1)
  expect(untagged).toBeDefined()
  expect(untagged?.session).toBeUndefined()

  // The start time is readable now; a pushed reading (limits in hand) still reads the key, and tags the mark.
  r.startedAt = START
  await r.measure()
  await r.clock.settle()
  expect((r.store.usage as StoredLog).marks.find(m => m.runId === 1)?.session).toBe(String(START))
})

// 5. Refused placement

test('a loop refused a place (the run is full) is never adopted, even once the pane is cleared', async ($, on) => {
  const r = await rig($, on, { percentUsed: null })
  for (let i = 0; i < 32; i++) await $.agent.spawn(spawnOf('general-purpose'))
  r.listed = [{ id: 'fork-1', status: 'running', type: 'chaos:forked-council', description: 'refused' }]

  // Two listings make it a candidate, then offer it: the full run refuses it.
  await r.beats(3)
  const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
  expect(await ui.find({ type: 'Text', text: /forked-council/ })).toBeUndefined()
  await ui.unmount()

  // Cleared, there is room again; a fresh loop is adopted, the refused one is not.
  await $.command.run({ command: 'fanout', args: 'clear', origin: { kind: 'composer' }, presentation: { isFullscreen: false, columns: 120 } })
  r.listed = [...r.listed, { id: 'fork-2', status: 'running', type: 'chaos:fresh-loop', description: 'control' }]
  await r.beats(12)
  const after = await $.ui.mount({ ...PANE, surface: 'desktop' })
  expect(await after.find({ type: 'Text', text: /fresh-loop/ })).toBeDefined()
  expect(await after.find({ type: 'Text', text: /forked-council/ })).toBeUndefined()
  await after.unmount()
})

// 6. A refused command

test('a second session start whose command is refused still resets the prefs, the status and the poll', async ($, on) => {
  const r = await rig($, on, { percentUsed: null, refusesRegister: n => n > 1 })
  await r.clock.settle()
  expect(r.toasts).toEqual([])
  r.store.prefs = { isStill: true, isPlain: false }
  const statusesBefore = r.calls.statuses
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await r.clock.settle()
  expect(r.calls.registers).toBe(2)
  // One toast in the mod's own words, never the engine's error text.
  expect(r.toasts).toEqual([JSON.stringify({ text: '/fanout is not available in this session. The pane still opens by itself for a review run.' })])
  // The status line was set again.
  expect(r.calls.statuses).toBeGreaterThan(statusesBefore)
  // The poll was started again: idle, ten beats hold two listings.
  const listFrom = r.calls.list
  await r.beats(10)
  expect(r.calls.list - listFrom).toBe(2)
  // The second start read the kept prefs: already still, so the toggle sets them moving and keeps that.
  const answer = await $.command.run({ command: 'fanout', args: 'still', origin: { kind: 'composer' }, presentation: { isFullscreen: false, columns: 120 } })
  expect(answer.text ?? '').toContain('Ghosts move again.')
  expect(r.writes.filter(w => w.key === 'prefs').at(-1)?.value).toEqual({ isStill: false, isPlain: false })
})
