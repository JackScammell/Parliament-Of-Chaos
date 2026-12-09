import { expect, mock, test } from 'claude-code/testing'
import type { Engine } from 'claude-code/testing'
import type { AgentInfo, AgentSpawnInput, AgentStatus, On } from 'claude-code'
import { VIEW_NEEDS_VERSION, VIEW_SINCE, predatesView, viewFailureMessage } from '../hooks/view'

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

/**
 * The engine beneath the mod: spawns hand out ids, panes always seat. The clock is
 * mocked so the pane's bookkeeping, which `agent.spawn` and `turn.complete` leave on
 * a detached queue raced against a timeout, runs when the test lets it (`afterBookkeeping`).
 */
function world(on: On, opens: { rows?: number }[] = [], toasts: string[] = []) {
  const clock = mock.clock(on)
  let next = 0
  const statuses: (string | undefined)[] = []
  on('agent.spawn', () => ({ model: 'test', agentId: `agent-${++next}` }))
  on('agent.list', () => ({ value: [] }))
  on('ui.open', ($, e) => {
    opens.push(e)
    return { value: { isPlaced: true } }
  })
  on('ui.toast', ($, e) => {
    toasts.push(JSON.stringify(e))
    return { value: undefined }
  })
  on('ui.status', ($, e) => {
    statuses.push(e.text)
    return { value: undefined }
  })
  on('turn.complete', ($, e) => ({ text: e.answer }))

  return { statuses, clock }
}

/** Lets the bookkeeping queued by a spawn, a finish or a press run before the test reads the pane. */
async function afterBookkeeping(clock: { advance: (ms: number) => Promise<unknown> }) {
  await clock.advance(0)
}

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

/** An `agent.list` row: the fields the mod reads, with fixed values for the rest of `AgentInfo`. */
function agentRow(row: Pick<AgentInfo, 'id' | 'type' | 'status' | 'description'>): AgentInfo {
  return { kind: 'local_agent', taskStatus: 'running', label: row.description, startTime: 0, cwd: '/', tokenCount: 0, tokenSamples: [], hasRow: true, ...row }
}

async function finish($: Engine, agentId: string, answer: string) {
  await $.turn.complete({ agentId, answer, reason: 'answer', durationMs: 4200, isAborted: false, turnId: agentId })
}

test('tallies a review run as members report, on every surface that docks a pane', async ($, on) => {
  const { statuses, clock } = world(on)

  await $.agent.spawn(spawnOf('chaos:grumpy-security-nag'))
  await $.agent.spawn(spawnOf('chaos:grumpy-code-reviewer'))
  await $.agent.spawn(spawnOf('general-purpose'))
  await afterBookkeeping(clock)
  // Every agent is shown, but a review run counts its Parliament members only:
  // the general-purpose agent beside them is neither tallied nor counted.
  expect(statuses[statuses.length - 1]).toBe('fan-out 0/2')

  await finish($, 'agent-1', '## Verdict\nAPPROVE-WITH-NOTES')
  await afterBookkeeping(clock)
  expect(statuses[statuses.length - 1]).toBe('fan-out 1/2 · worst so far APPROVE-WITH-NOTES')

  // The general-purpose agent is still working, and does not hold the verdict back.
  await finish($, 'agent-2', 'Verdict: REJECT')
  await afterBookkeeping(clock)
  expect(statuses[statuses.length - 1]).toBe('fan-out: REJECT')

  for (const surface of ['terminal', 'desktop'] as const) {
    const ui = await $.ui.mount({ ...PANE, surface })
    expect(await ui.find({ type: 'Text', text: 'REJECT' })).toBeDefined()
    expect(await ui.find({ type: 'Text', text: /Run 1 · main/ })).toBeDefined()
    expect(await ui.find({ type: 'Text', text: /grumpy-code-reviewer\s+floor/ })).toBeDefined()
    expect(await ui.find({ type: 'Text', text: /grumpy-security-nag\s+floor/ })).toBeDefined()
    expect(await ui.find({ type: 'Text', text: 'APPROVE-WITH-NOTES' })).toBeDefined()
    // Shown as itself, never floor, never a verdict: still working.
    expect(await ui.find({ type: 'Text', text: /general-purpose\s+ {5}/ })).toBeDefined()
    expect(await ui.find({ type: 'Text', text: /general-purpose\s+floor/ })).toBeUndefined()
    expect(await ui.find({ type: 'Text', text: /^working/ })).toBeDefined()
    // Ghosts are terminal pixels; the desktop gets the rows alone.
    const ghosts = await ui.find({ type: 'Raster', key: 'ghosts' })
    if (surface === 'terminal') expect(ghosts).toBeDefined()
    else expect(ghosts).toBeUndefined()
    await ui.unmount()
  }
})

test('the clear button empties the pane', async ($, on) => {
  const { clock } = world(on)
  await $.agent.spawn(spawnOf('chaos:grumpy-security-nag'))
  await afterBookkeeping(clock)

  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  expect(await ui.find({ type: 'Text', text: /grumpy-security-nag/ })).toBeDefined()
  await ui.press({ key: 'clear' })
  await afterBookkeeping(clock)
  expect(await ui.find({ type: 'Text', text: /No agents yet in this session/ })).toBeDefined()
  expect(await ui.find({ type: 'Text', text: /grumpy-security-nag/ })).toBeUndefined()
  await ui.unmount()
})

test('a pane narrower than one ghost draws the rows alone', async ($, on) => {
  const { clock } = world(on)
  await $.agent.spawn(spawnOf('chaos:grumpy-security-nag'))
  await afterBookkeeping(clock)
  const ui = await $.ui.mount({ ...PANE, props: { ...PANE.props, bodyColumns: 10 }, surface: 'terminal' })
  expect(await ui.find({ type: 'Raster' })).toBeUndefined()
  expect(await ui.find({ type: 'Text', text: /grumpy-security-nag/ })).toBeDefined()
  await ui.unmount()
})

test('/fanout plain hides the ghosts and is kept for later sessions', async ($, on) => {
  const { clock } = world(on)
  const kept: Record<string, unknown> = {}
  on('store.set', ($, e) => {
    kept[e.key] = e.value
    return { value: undefined }
  })
  await $.agent.spawn(spawnOf('chaos:grumpy-security-nag'))
  await afterBookkeeping(clock)

  const answer = await $.command.run({
    command: 'fanout',
    args: 'plain',
    origin: { kind: 'composer' },
    presentation: { isFullscreen: true, columns: 200 },
  })
  expect(answer.text).toContain('hidden')
  expect(kept.prefs).toEqual({ isStill: false, isPlain: true })

  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  expect(await ui.find({ type: 'Raster' })).toBeUndefined()
  await ui.unmount()
})

test('the poll marks a member queued behind the cap, then working', async ($, on) => {
  const clock = mock.clock(on)
  mock.store(on)
  let next = 0
  let listed: { id: string; status: AgentStatus }[] = []
  on('agent.spawn', () => ({ model: 'test', agentId: `agent-${++next}` }))
  on('agent.list', () => ({ value: listed.map(row => agentRow({ ...row, description: '', type: 'chaos:x' })) }))
  on('ui.open', () => ({ value: { isPlaced: true } }))
  on('ui.toast', () => ({ value: undefined }))
  on('ui.status', () => ({ value: undefined }))
  on('command.register', () => ({ value: { command: 'fanout' } }))
  on('session.start', ($, e) => ({ cwd: e.cwd }))

  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await $.agent.spawn(spawnOf('chaos:grumpy-security-nag'))
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })

  listed = [{ id: 'agent-1', status: 'pending' }]
  await clock.advance(1000)
  expect(await ui.find({ type: 'Text', text: /queued/ })).toBeDefined()

  listed = [{ id: 'agent-1', status: 'running' }]
  await clock.advance(1000)
  expect(await ui.find({ type: 'Text', text: /working/ })).toBeDefined()
  await ui.unmount()
})

/** A session on a subscription: the clock, the store and a five-hour reading the test moves. */
async function usageWorld($: Engine, on: On, startAt: number) {
  const clock = mock.clock(on, { now: startAt })
  mock.store(on)
  let next = 0
  const reading = { percentUsed: 20, resetsAt: '2026-10-07T15:00:00.000Z' }
  const usage = () => ({ startedAt: startAt, context: {}, rateLimits: [{ kind: 'five_hour', ...reading }] })
  on('session.usage', () => ({ value: usage() as never }))
  on('agent.spawn', () => ({ model: 'test', agentId: `agent-${++next}` }))
  on('agent.list', () => ({ value: [] }))
  on('ui.open', () => ({ value: { isPlaced: true } }))
  on('ui.toast', () => ({ value: undefined }))
  on('ui.status', () => ({ value: undefined }))
  on('command.register', () => ({ value: { command: 'fanout' } }))
  on('session.start', ($, e) => ({ cwd: e.cwd }))
  on('session.measure', ($, e) => ({ changed: e.changed }))
  on('turn.complete', ($, e) => ({ text: e.answer }))
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })

  return {
    clock,
    /** The account burns to `pct`; the engine pushes the moved window. */
    async burnTo(pct: number) {
      reading.percentUsed = pct
      await $.session.measure({ ...usage(), context: {} as never, changed: ['rateLimits'] })
    },
  }
}

const WINDOW_START = Date.parse('2026-10-07T10:00:00.000Z')

test('the burn-up charts the five-hour window and each run’s share of it', async ($, on) => {
  const { clock, burnTo } = await usageWorld($, on, WINDOW_START + 60 * 60 * 1000)

  await clock.advance(10 * 60 * 1000)
  await $.agent.spawn(spawnOf('chaos:grumpy-security-nag'))
  await $.agent.spawn(spawnOf('chaos:grumpy-code-reviewer'))
  await clock.advance(10 * 60 * 1000)
  await burnTo(31)
  await finish($, 'agent-1', 'Verdict: APPROVE')
  await finish($, 'agent-2', 'Verdict: APPROVE-WITH-NOTES')
  // The usage sync runs behind the hooks, never holding them up.
  await clock.settle()

  const terminal = await $.ui.mount({ ...PANE, surface: 'terminal' })
  expect(await terminal.find({ type: 'Raster', key: 'burnup' })).toBeDefined()
  expect(await terminal.find({ type: 'Text', text: /5-hour window: 31% used, resets in 3h 40m/ })).toBeDefined()
  expect(await terminal.find({ type: 'Text', text: /Run 1 · main: 20% → 31% \(\+11 points\) over 10m, APPROVE-WITH-NOTES/ })).toBeDefined()
  await terminal.unmount()

  // The desktop has no Raster: a sparkline and the same words.
  const desktop = await $.ui.mount({ ...PANE, surface: 'desktop' })
  expect(await desktop.find({ type: 'Raster' })).toBeUndefined()
  expect(await desktop.find({ type: 'Text', text: /[▁▂▃▄▅▆▇█]+·+ 5h/ })).toBeDefined()
  expect(await desktop.find({ type: 'Text', text: /Burning .* points\/h/ })).toBeDefined()
  await desktop.unmount()
})

test('/fanout plain drops the chart but keeps the words', async ($, on) => {
  const { clock } = await usageWorld($, on, WINDOW_START + 60 * 60 * 1000)
  await clock.settle()
  await $.command.run({ command: 'fanout', args: 'plain', origin: { kind: 'composer' }, presentation: { isFullscreen: false, columns: 120 } })

  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  expect(await ui.find({ type: 'Raster' })).toBeUndefined()
  expect(await ui.find({ type: 'Text', text: /5-hour window: 20% used/ })).toBeDefined()
  await ui.unmount()
})

test('off a subscription the pane says there is no reading, and draws no chart', async ($, on) => {
  world(on)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  expect(await ui.find({ type: 'Raster', key: 'burnup' })).toBeUndefined()
  expect(await ui.find({ type: 'Text', text: /No 5-hour usage reading/ })).toBeDefined()
  await ui.unmount()
})

test('a workflow agent shows under its run label and is never tallied as a Parliament member', async ($, on) => {
  const { statuses, clock } = world(on)

  await $.agent.spawn({ ...spawnOf('chaos:grumpy-security-nag'), workflow: { runId: 'wf_abc123def', agentIndex: 1 } })
  await finish($, 'agent-1', 'Verdict: REJECT')
  await afterBookkeeping(clock)

  // A Parliament reviewer's type inside a workflow is still not a member: no verdict, no floor.
  for (const text of statuses) expect(text ?? '').not.toMatch(/REJECT|INCOMPLETE|floor/)

  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  expect(await ui.find({ type: 'Text', text: /workflow abc123de/ })).toBeDefined()
  expect(await ui.find({ type: 'Text', text: /grumpy-security-nag/ })).toBeDefined()
  expect(await ui.find({ type: 'Text', text: /grumpy-security-nag\s+floor/ })).toBeUndefined()
  expect(await ui.find({ type: 'Text', text: 'REJECT' })).toBeUndefined()
  expect(await ui.find({ type: 'Text', text: /INCOMPLETE/ })).toBeUndefined()
  expect(await ui.find({ type: 'Text', text: /floor never reported|floor not dispatched/ })).toBeUndefined()
  expect(await ui.find({ type: 'Text', text: /cannot stand in for the floor/ })).toBeUndefined()
  await ui.unmount()
})

test('the poll adopts a forked loop that no spawn placed', async ($, on) => {
  const clock = mock.clock(on)
  mock.store(on)
  const row = { id: 'fork-1', type: 'general-purpose', status: 'running' as AgentStatus, description: 'council' }
  on('agent.spawn', () => ({ model: 'test', agentId: 'never' }))
  on('agent.list', () => ({ value: [agentRow(row)] }))
  on('ui.open', () => ({ value: { isPlaced: true } }))
  on('ui.toast', () => ({ value: undefined }))
  on('ui.status', () => ({ value: undefined }))
  on('command.register', () => ({ value: { command: 'fanout' } }))
  on('session.start', ($, e) => ({ cwd: e.cwd }))

  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })

  // One poll may land between a spawn starting its agent and its hook noting it:
  // a loop is adopted only when the next poll still lists it running.
  await clock.advance(1000)
  expect(await ui.find({ type: 'Text', text: /general-purpose/ })).toBeUndefined()
  await clock.advance(1000)
  expect(await ui.find({ type: 'Text', text: /general-purpose/ })).toBeDefined()
  expect(await ui.find({ type: 'Text', text: /No agents yet in this session/ })).toBeUndefined()
  await ui.unmount()
})

/** The drawn tree in document order, as `Text:<words>` and `Raster:<key>` marks. */
function marks(node: unknown, out: string[] = []): string[] {
  if (node === null || typeof node !== 'object') return out
  if (Array.isArray(node)) {
    for (const child of node) marks(child, out)
    return out
  }
  const el = node as { type?: unknown; key?: unknown; props?: { key?: unknown }; children?: unknown }
  if (el.type === 'Raster') out.push(`Raster:${String(el.key ?? el.props?.key)}`)
  else if (el.type === 'Text') out.push(`Text:${textOf(el.children)}`)
  else marks(el.children, out)
  return out
}

function textOf(node: unknown): string {
  if (typeof node === 'string' || typeof node === 'number') return String(node)
  if (Array.isArray(node)) return node.map(textOf).join('')
  if (node !== null && typeof node === 'object') return textOf((node as { children?: unknown }).children)
  return ''
}

test('the burn-up draws its heading, then the chart, then the words', async ($, on) => {
  const { clock } = await usageWorld($, on, WINDOW_START + 60 * 60 * 1000)
  await clock.settle()

  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  const drawn = marks(await ui.drawn())
  const heading = drawn.indexOf('Text:Usage · 5-hour window')
  const chart = drawn.indexOf('Raster:burnup')
  const words = drawn.findIndex(m => /^Text:5-hour window: 20% used/.test(m))
  expect(heading).toBeGreaterThanOrEqual(0)
  expect(chart).toBeGreaterThan(heading)
  expect(words).toBeGreaterThan(chart)
  await ui.unmount()
})

test('a pane too short for the smallest chart keeps the words and drops the chart', async ($, on) => {
  const { clock } = await usageWorld($, on, WINDOW_START + 60 * 60 * 1000)
  await clock.settle()

  const ui = await $.ui.mount({ ...PANE, props: { ...PANE.props, scroll: { offset: 0, bodyRows: 4 } }, surface: 'terminal' })
  expect(await ui.find({ type: 'Raster', key: 'burnup' })).toBeUndefined()
  expect(await ui.find({ type: 'Text', text: 'Usage · 5-hour window' })).toBeDefined()
  expect(await ui.find({ type: 'Text', text: /5-hour window: 20% used/ })).toBeDefined()
  await ui.unmount()
})

test('the clear button keeps run ids unique: the next run is not Run 1 again', async ($, on) => {
  const { clock } = world(on)
  await $.agent.spawn(spawnOf('chaos:grumpy-security-nag'))
  await afterBookkeeping(clock)

  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  expect(await ui.find({ type: 'Text', text: /Run 1 · main/ })).toBeDefined()
  await ui.press({ key: 'clear' })
  await afterBookkeeping(clock)
  expect(await ui.find({ type: 'Text', text: /No agents yet in this session/ })).toBeDefined()

  await $.agent.spawn(spawnOf('chaos:grumpy-security-nag'))
  await afterBookkeeping(clock)
  expect(await ui.find({ type: 'Text', text: /Run 2 · main/ })).toBeDefined()
  expect(await ui.find({ type: 'Text', text: /Run 1 · / })).toBeUndefined()
  await ui.unmount()
})

test('/fanout clear keeps run ids unique: the next run is not Run 1 again', async ($, on) => {
  const { clock } = world(on)
  await $.agent.spawn(spawnOf('chaos:grumpy-security-nag'))
  await afterBookkeeping(clock)
  const cleared = await $.command.run({
    command: 'fanout',
    args: 'clear',
    origin: { kind: 'composer' },
    presentation: { isFullscreen: false, columns: 120 },
  })
  expect(cleared.text).toContain('cleared')
  await afterBookkeeping(clock)

  await $.agent.spawn(spawnOf('chaos:grumpy-security-nag'))
  await afterBookkeeping(clock)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  expect(await ui.find({ type: 'Text', text: /Run 2 · main/ })).toBeDefined()
  expect(await ui.find({ type: 'Text', text: /Run 1 · / })).toBeUndefined()
  await ui.unmount()
})

test('a new run of other agents alone never opens the pane by itself', async ($, on) => {
  const opens: { rows?: number }[] = []
  const { clock } = world(on, opens)
  await $.agent.spawn(spawnOf('general-purpose'))
  await afterBookkeeping(clock)
  expect(opens).toHaveLength(0)
})

test('a new run with a Parliament member opens the pane by itself, once', async ($, on) => {
  const opens: { rows?: number }[] = []
  const { clock } = world(on, opens)
  await $.agent.spawn(spawnOf('chaos:grumpy-security-nag'))
  await afterBookkeeping(clock)
  expect(opens).toHaveLength(1)
  // A second member joins the same run: no second open.
  await $.agent.spawn(spawnOf('chaos:grumpy-code-reviewer'))
  await afterBookkeeping(clock)
  expect(opens).toHaveLength(1)
})

/** A clocked session: `state.listed` is what `agent.list` answers, `state.blits` counts ghost frames. */
async function clockWorld($: Engine, on: On, spawnId: (n: number) => string = n => `agent-${n}`) {
  const clock = mock.clock(on)
  mock.store(on)
  const state = { listed: [] as { id: string; type: string; status: AgentStatus; description: string }[], blits: 0 }
  const statuses: (string | undefined)[] = []
  let next = 0
  on('agent.spawn', () => ({ model: 'test', agentId: spawnId(++next) }))
  on('agent.list', () => ({ value: state.listed.map(agentRow) }))
  on('ui.open', () => ({ value: { isPlaced: true } }))
  on('ui.toast', () => ({ value: undefined }))
  on('ui.status', ($, e) => {
    statuses.push(e.text)
    return { value: undefined }
  })
  on('ui.blit', () => {
    state.blits += 1
    return { value: {} }
  })
  on('command.register', () => ({ value: { command: 'fanout' } }))
  on('session.start', ($, e) => ({ cwd: e.cwd }))
  on('turn.complete', ($, e) => ({ text: e.answer }))
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })

  return { clock, state, statuses }
}

test('an adopted forked loop later placed by a spawn of the same id is one tallied floor row', async ($, on) => {
  const { clock, state, statuses } = await clockWorld($, on, () => 'fork-1')
  state.listed = [{ id: 'fork-1', type: 'general-purpose', status: 'running', description: 'council' }]
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })

  // Two polls listing it running: adopted as an agent.
  await clock.advance(1000)
  await clock.advance(1000)
  expect(await ui.find({ type: 'Text', text: /general-purpose/ })).toBeDefined()

  // The real spawn of that id answers: the adopted row is replaced, not doubled.
  await $.agent.spawn(spawnOf('chaos:grumpy-security-nag'))
  await clock.advance(1000)
  expect(await ui.find({ type: 'Text', text: /grumpy-security-nag\s+floor/ })).toBeDefined()
  expect(await ui.findAll({ type: 'Text', text: /grumpy-security-nag/ })).toHaveLength(1)
  expect(await ui.find({ type: 'Text', text: /general-purpose/ })).toBeUndefined()
  // Tallied as one member: the run counts 1, not 2.
  expect(statuses[statuses.length - 1]).toBe('fan-out 0/1')

  await finish($, 'fork-1', 'Verdict: APPROVE')
  await afterBookkeeping(clock)
  expect(await ui.find({ type: 'Text', text: 'APPROVE' })).toBeDefined()
  await ui.unmount()
})

test('ghost frames run while a member works, through a failed member’s death, then stop', async ($, on) => {
  const { clock, state } = await clockWorld($, on)
  await $.agent.spawn(spawnOf('chaos:grumpy-security-nag'))
  await afterBookkeeping(clock)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  expect(await ui.find({ type: 'Raster', key: 'ghosts' })).toBeDefined()

  // Working: the poll starts the frame timer and frames are blitted.
  await clock.advance(2000)
  const working = state.blits
  expect(working).toBeGreaterThan(0)
  await clock.advance(1000)
  expect(state.blits).toBeGreaterThan(working)

  // The member dies; the run is over, but its death still plays.
  await $.turn.complete({ agentId: 'agent-1', answer: '', reason: 'error', durationMs: 4200, isAborted: false, turnId: 'agent-1' })
  await afterBookkeeping(clock)
  await clock.advance(1000)
  const dying = state.blits
  await clock.advance(450)
  expect(state.blits).toBeGreaterThan(dying)

  // Settled: the timer stops and no more frames come.
  await clock.advance(60 * 1000)
  const settled = state.blits
  await clock.advance(5000)
  expect(state.blits).toBe(settled)
  await ui.unmount()
})

test('/fanout still stops the ghost frames at once while a member works', async ($, on) => {
  const { clock, state } = await clockWorld($, on)
  await $.agent.spawn(spawnOf('chaos:grumpy-security-nag'))
  await afterBookkeeping(clock)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  await clock.advance(2000)
  expect(state.blits).toBeGreaterThan(0)

  await $.command.run({ command: 'fanout', args: 'still', origin: { kind: 'composer' }, presentation: { isFullscreen: false, columns: 120 } })
  const stilled = state.blits
  await clock.advance(5000)
  expect(state.blits).toBe(stilled)
  await ui.unmount()
})

/** A session started with `env` set and `stored` as the kept prefs (undefined: none kept yet). */
async function envWorld($: Engine, on: On, env: Record<string, string>, stored?: { isStill: boolean; isPlain: boolean }) {
  mock.env(on, env)
  const clock = mock.clock(on)
  const kept: Record<string, unknown> = stored === undefined ? {} : { prefs: stored }
  on('store.get', ($, e) => ({ value: kept[e.key] as never }))
  on('store.set', ($, e) => {
    kept[e.key] = e.value
    return { value: undefined }
  })
  on('agent.spawn', () => ({ model: 'test', agentId: 'agent-1' }))
  on('agent.list', () => ({ value: [] }))
  on('ui.open', () => ({ value: { isPlaced: true } }))
  on('ui.toast', () => ({ value: undefined }))
  on('ui.status', () => ({ value: undefined }))
  on('command.register', () => ({ value: { command: 'fanout' } }))
  on('session.start', ($, e) => ({ cwd: e.cwd }))
  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })
  await clock.settle()
  return { clock }
}

async function toggleStill($: Engine): Promise<string> {
  const answer = await $.command.run({ command: 'fanout', args: 'still', origin: { kind: 'composer' }, presentation: { isFullscreen: false, columns: 120 } })
  return answer.text ?? ''
}

test('REDUCE_MOTION starts the ghosts still when nothing is kept', async ($, on) => {
  await envWorld($, on, { REDUCE_MOTION: '1' })
  // Already still, so the toggle sets them moving.
  expect(await toggleStill($)).toContain('Ghosts move again.')
})

test('NO_MOTION starts the ghosts still; an empty REDUCE_MOTION beside it changes nothing', async ($, on) => {
  await envWorld($, on, { NO_MOTION: 'yes', REDUCE_MOTION: '' })
  expect(await toggleStill($)).toContain('Ghosts move again.')
})

test('an empty REDUCE_MOTION leaves the ghosts moving', async ($, on) => {
  await envWorld($, on, { REDUCE_MOTION: '' })
  expect(await toggleStill($)).toContain('Ghosts hold still.')
})

test('NO_COLOR starts plain when nothing is kept: no ghosts, no chart', async ($, on) => {
  const { clock } = await envWorld($, on, { NO_COLOR: '1' })
  await $.agent.spawn(spawnOf('chaos:grumpy-security-nag'))
  await afterBookkeeping(clock)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  expect(await ui.find({ type: 'Raster' })).toBeUndefined()
  expect(await ui.find({ type: 'Text', text: /grumpy-security-nag/ })).toBeDefined()
  await ui.unmount()
})

test('stored prefs override the environment', async ($, on) => {
  const { clock } = await envWorld($, on, { NO_COLOR: '1', NO_MOTION: '1' }, { isStill: false, isPlain: false })
  await $.agent.spawn(spawnOf('chaos:grumpy-security-nag'))
  await afterBookkeeping(clock)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  expect(await ui.find({ type: 'Raster', key: 'ghosts' })).toBeDefined()
  await ui.unmount()
  expect(await toggleStill($)).toContain('Ghosts hold still.')
})

test('the empty pane says how to stop the motion', async ($, on) => {
  world(on)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  expect(await ui.find({ type: 'Text', text: /\/fanout still/ })).toBeDefined()
  await ui.unmount()
})

test('the new-run toast says how to stop the motion', async ($, on) => {
  const toasts: string[] = []
  const clock = mock.clock(on)
  on('agent.spawn', () => ({ model: 'test', agentId: 'agent-1' }))
  on('agent.list', () => ({ value: [] }))
  on('ui.open', () => ({ value: { isPlaced: false, reason: 'no room' } }))
  on('ui.toast', ($, e) => {
    toasts.push(JSON.stringify(e))
    return { value: undefined }
  })
  on('ui.status', () => ({ value: undefined }))
  await $.agent.spawn(spawnOf('chaos:grumpy-security-nag'))
  await afterBookkeeping(clock)
  expect(toasts).toHaveLength(1)
  expect(toasts[0]).toContain('/fanout still')
})

test('the clear button swallows a failed write instead of throwing', async ($, on) => {
  const { clock } = world(on)
  let isFailing = false
  on('state.set', async ($, e, next) => {
    // A refused write: the engine skips a hook that throws, so refuse instead.
    if (isFailing) return { deny: 'disk full' } as never
    return next(e)
  })
  await $.agent.spawn(spawnOf('chaos:grumpy-security-nag'))
  await afterBookkeeping(clock)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  isFailing = true
  // The press settles without throwing, and the pane still draws.
  await expect(ui.press({ key: 'clear' })).resolves.toBeDefined()
  expect(await ui.find({ type: 'Text', text: /grumpy-security-nag|No agents yet/ })).toBeDefined()
  await ui.unmount()
})

test('an earlier run is listed with its outcome', async ($, on) => {
  const { clock } = world(on)
  await $.agent.spawn(spawnOf('chaos:grumpy-security-nag'))
  await afterBookkeeping(clock)
  await finish($, 'agent-1', 'Verdict: APPROVE')
  await afterBookkeeping(clock)
  await $.agent.spawn({ ...spawnOf('chaos:grumpy-code-reviewer'), workflow: { runId: 'wf_second01', agentIndex: 1 } })
  await afterBookkeeping(clock)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  expect(await ui.findAll({ type: 'Text', text: /^Run 1 · main · / })).toHaveLength(1)
  await ui.unmount()
})

test('after a spawn returns, the pane shows the agent once the bookkeeping queue has run', async ($, on) => {
  const { statuses, clock } = world(on)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })

  await $.agent.spawn(spawnOf('chaos:grumpy-security-nag'))
  // The hook answered at once. Whether the queued bookkeeping has already run here is
  // not part of the contract (its first step may land in the same microtasks), so the
  // pane is read only once the queue has been let run. That it never holds the spawn
  // up is pinned in wiring.test.tsx ("a spawn is answered at once ...").
  await afterBookkeeping(clock)
  expect(await ui.find({ type: 'Text', text: /grumpy-security-nag\s+floor/ })).toBeDefined()
  expect(statuses[statuses.length - 1]).toBe('fan-out 0/1')
  await ui.unmount()
})

/** The engine beneath the mod, recording each `ui.view` ask and each toast; `answer` decides what the view says back. */
function viewWorld(on: On, answer: () => { deny?: string }) {
  // Stubs `ui.view`, an event the test engine has only from Claude Code 2.1.300:
  // the tests that call this fail on the 2.1.290 floor, and the kit has no way to skip them.

  const toasts: string[] = []
  const { clock } = world(on, [], toasts)
  const asked: (string | undefined)[] = []
  on('ui.view', ($, e) => {
    asked.push(e.agentId)
    return { value: answer() }
  })
  return { asked, toasts, clock }
}

test("a row's view button shows that agent's transcript", async ($, on) => {
  const { asked, toasts, clock } = viewWorld(on, () => ({}))
  await $.agent.spawn(spawnOf('chaos:grumpy-security-nag'))
  await afterBookkeeping(clock)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  await ui.press({ key: 'view-grumpy-security-nag' })
  await afterBookkeeping(clock)
  expect(asked).toEqual(['agent-1'])
  expect(toasts).toHaveLength(0)
  await ui.unmount()
})

test('unit: viewFailureMessage names the version only for a missing ui.view', () => {
  // What each engine throws when it has no `ui.view`: 2.1.290's call on a missing noun,
  // and the test engine's answer when nothing beneath the plugin answers.
  expect(viewFailureMessage(new TypeError('$.ui.view is not a function'))).toBe(VIEW_NEEDS_VERSION)
  expect(viewFailureMessage(new Error('no implementation for ui.view'))).toBe(VIEW_NEEDS_VERSION)
  // A failure for another reason says what it is: an upgrade would not help.
  const other = viewFailureMessage(new Error('the transcript file is gone'))
  expect(other).toContain('the transcript file is gone')
  expect(other).not.toContain('2.1.300')
  expect(viewFailureMessage(new TypeError('cannot read the agent list'))).not.toContain('2.1.300')
  expect(viewFailureMessage('timed out')).toContain('timed out')
})

test('unit: the engine release decides the version note before the error wording does', () => {
  expect(predatesView('2.1.290')).toBe(true)
  expect(predatesView('2.1.299-dev')).toBe(true)
  expect(predatesView('2.1.300')).toBe(false)
  expect(predatesView('2.1.340-dev')).toBe(false)
  expect(predatesView('2.2.0')).toBe(false)
  expect(predatesView('1.9.999')).toBe(true)
  expect(predatesView('3.0.0')).toBe(false)
  expect(predatesView(undefined)).toBeNull()
  expect(predatesView('nightly')).toBeNull()
  // The check and the toast both come from one constant.
  expect(VIEW_SINCE).toBe('2.1.300')
  expect(VIEW_NEEDS_VERSION).toContain(`${VIEW_SINCE} or later`)
  expect(predatesView('2.0.999')).toBe(true)
  expect(predatesView('2.1.301')).toBe(false)
  // An old engine gets the upgrade note however it words the error.
  expect(viewFailureMessage(new Error('event missing: view'), '2.1.290')).toBe(VIEW_NEEDS_VERSION)
  // A new engine with a failure for another reason gets that reason.
  expect(viewFailureMessage(new Error('event missing: view'), '2.1.300')).toContain('event missing: view')
})

test('each view button names its agent, so screen readers tell the buttons apart', async ($, on) => {
  // No `ui.view` stub: the label is drawn on every engine, the 2.1.290 floor too.
  const { clock } = world(on)
  await $.agent.spawn(spawnOf('chaos:grumpy-security-nag'))
  await $.agent.spawn(spawnOf('chaos:grumpy-perf-hawk'))
  await afterBookkeeping(clock)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  const nag = await ui.find({ type: 'Button', key: 'view-grumpy-security-nag' })
  const hawk = await ui.find({ type: 'Button', key: 'view-grumpy-perf-hawk' })
  expect(nag?.props.label).toBe('view grumpy-security-nag')
  expect(hawk?.props.label).toBe('view grumpy-perf-hawk')
  await ui.unmount()
})

test('after a re-dispatch, the view button shows the new dispatch', async ($, on) => {
  const { asked, clock } = viewWorld(on, () => ({}))
  await $.agent.spawn(spawnOf('chaos:grumpy-security-nag'))
  await afterBookkeeping(clock)
  // No verdict line: the member is owed its one re-dispatch.
  await finish($, 'agent-1', 'I ran out of time.')
  await afterBookkeeping(clock)
  await $.agent.spawn(spawnOf('chaos:grumpy-security-nag'))
  await afterBookkeeping(clock)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  expect(await ui.find({ type: 'Text', text: /dispatch 2/ })).toBeDefined()
  await ui.press({ key: 'view-grumpy-security-nag' })
  await afterBookkeeping(clock)
  expect(asked).toEqual(['agent-2'])
  await ui.unmount()
})

test('a refused view toasts the reason and the pane still draws', async ($, on) => {
  const { toasts, clock } = viewWorld(on, () => ({ deny: 'no agent holds the id' }))
  await $.agent.spawn(spawnOf('chaos:grumpy-security-nag'))
  await afterBookkeeping(clock)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  await ui.press({ key: 'view-grumpy-security-nag' })
  await afterBookkeeping(clock)
  expect(toasts).toHaveLength(1)
  expect(toasts[0]).toContain('no agent holds the id')
  expect(await ui.find({ type: 'Text', text: /grumpy-security-nag\s+floor/ })).toBeDefined()
  await ui.unmount()
})

test('a view call that throws toasts the version it needs, and the press settles', async ($, on) => {
  // No `ui.view` hook: the call fails, as it does on Claude Code older than 2.1.300.
  // With no stub, this test also runs on the 2.1.290 floor, whose test engine has no `ui.view` event.
  const toasts: string[] = []
  const { clock } = world(on, [], toasts)
  await $.agent.spawn(spawnOf('chaos:grumpy-security-nag'))
  await afterBookkeeping(clock)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  await expect(ui.press({ key: 'view-grumpy-security-nag' })).resolves.toBeDefined()
  await afterBookkeeping(clock)
  expect(toasts.some(t => t.includes('2.1.300 or later'))).toBe(true)
  expect(await ui.find({ type: 'Text', text: /grumpy-security-nag\s+floor/ })).toBeDefined()
  await ui.unmount()
})

test('a view call that fails for another reason toasts that reason, not the version', async ($, on) => {
  // An answer with no value makes the call fail inside the try (`shown` is undefined).
  // A stub that throws does not do this: the engine skips a hook that throws.
  const { toasts, clock } = viewWorld(on, () => undefined as never)
  await $.agent.spawn(spawnOf('chaos:grumpy-security-nag'))
  await afterBookkeeping(clock)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  await expect(ui.press({ key: 'view-grumpy-security-nag' })).resolves.toBeDefined()
  await afterBookkeeping(clock)
  expect(toasts).toHaveLength(1)
  expect(toasts[0]).toContain("Cannot show that agent's transcript")
  expect(toasts[0]).not.toContain('2.1.300')
  await ui.unmount()
})

test('on an engine older than 2.1.300, any failed view call toasts the version note', async ($, on) => {
  // The engine's release decides first, whatever the error says.
  on('session.version', () => ({ value: { base: '2.1.290' } as never }))
  const { toasts, clock } = viewWorld(on, () => undefined as never)
  await $.agent.spawn(spawnOf('chaos:grumpy-security-nag'))
  await afterBookkeeping(clock)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  await ui.press({ key: 'view-grumpy-security-nag' })
  await afterBookkeeping(clock)
  expect(toasts).toHaveLength(1)
  expect(toasts[0]).toContain(VIEW_NEEDS_VERSION)
  await ui.unmount()
})

test("a workflow run's rows have no view button; a main-loop run's rows have one", async ($, on) => {
  const { clock } = world(on)
  await $.agent.spawn({ ...spawnOf('general-purpose'), workflow: { runId: 'wf_abc123def', agentIndex: 1 } })
  await afterBookkeeping(clock)
  let ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  expect(await ui.find({ type: 'Text', text: /workflow abc123de/ })).toBeDefined()
  // A workflow agent's member key is its own id.
  expect(await ui.find({ type: 'Button', key: 'view-agent-1' })).toBeUndefined()
  expect(await ui.find({ type: 'Button', key: 'clear' })).toBeDefined()
  await ui.unmount()

  await $.agent.spawn(spawnOf('chaos:grumpy-security-nag'))
  await afterBookkeeping(clock)
  ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  expect(await ui.find({ type: 'Button', key: 'view-grumpy-security-nag' })).toBeDefined()
  await ui.unmount()
})
