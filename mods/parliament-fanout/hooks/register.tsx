import { atom, read, update } from 'claude-code'
import type { AgentInfo, EngineInterface, Register, SessionRateLimit } from 'claude-code'

import type { Attempt, Member, Prefs, Role, Run, UsageLog, Verdict } from '../types'
import {
  DISPLAY_TIMEOUT_MS,
  POLL_MS,
  beginBeat,
  cancelPoll,
  droppedAgents,
  endBeat,
  isWorkflowParent,
  keepLabel,
  keepPoll,
  knownLabel,
  labelOf,
  listDue,
  noteRefused,
  noteSpawned,
  queueDisplay,
  readyToAdopt,
  withRunIds,
  workflowParent,
} from './adoption'
import { chartFits, chartFrame, fiveHour, markRuns, mergeLogs, parseLog, plotRowsFor, record, sparkline, summaryLines } from './burnup'
import { SLOT_COLUMNS } from './ghosts'
import { EMPTY_LINES, FOOTER, NEW_RUN_MEMBERS, halfWidth, paneRows, wantedRowsFor, warningsFor } from './layout'
import {
  FRAME_MS,
  beginFrame,
  endFrame,
  ghostsFor,
  hasFrames,
  isDrawn,
  isMoving,
  keepFrames,
  lastTerminalColumns,
  nextFrame,
  noteEnded,
  noteFrameDenied,
  noteTerminalColumns,
  stopFrames,
} from './motion'
import { BURNUP, GHOSTS, PANE, PREFS_KEY, TITLE, USAGE_KEY } from './state'
import {
  REASON,
  addSpawn,
  announces,
  applyAgentList,
  applyCompletion,
  classify,
  hasLive,
  isTracked,
  memberKey,
  memberVerdict,
  outcome,
  printable,
  runState,
  statusLine,
} from './tally'
import type { Placed } from './tally'
import {
  SYNC_TIMEOUT_MS,
  USAGE_MS,
  cancelUsageTimer,
  isCurrentSync,
  keepSessionKey,
  keepSessionStart,
  keepUsageTimer,
  queueSync,
  sessionKey,
} from './usage'
import { viewFailureMessage } from './view'

// Observe only: every hook passes its event on unchanged and never refuses,
// and the mod's own work runs after the event has gone on, inside try/catch.
//
// Every agent shows: `agent.spawn` places what the Agent tool and workflows
// start (a workflow's in a run of its own); the poll adopts loops the engine
// lists with no spawn (a forked skill or command), which a later spawn of the
// same agent replaces; `turn.complete` ends each. Only Parliament members are tallied.
//
// This module keeps the hooks, the command, the pane's render, and every helper
// that takes `$`: the loader follows `$` only into functions declared in this
// file, never across an import, and it keeps the atoms for the same reason. The
// state those helpers use lives in state.ts (constants), adoption.ts (the poll), motion.ts (the animation), usage.ts (the
// burn-up sync) and layout.ts (row arithmetic), reached only through their exports.

// The shared atoms stay here: the loader reads a `read`/`update` source only
// from an atom declared in the hooks module itself. Atoms survive a hot reload.
const runs = atom({ plugin: 'parliament-fanout', key: 'runs' } as const, [])
const prefs = atom({ plugin: 'parliament-fanout', key: 'prefs' } as const, { isStill: false, isPlain: false })
const usage = atom({ plugin: 'parliament-fanout', key: 'usage' } as const, { log: null, checkedAt: 0 })
// The highest run id used this session, kept through a clear so run ids never repeat.
const lastRunId = atom({ plugin: 'parliament-fanout', key: 'lastRunId' } as const, 0)

/** A reading's `checkedAt` is written again once it is this close to a minute old, so the minute timer's jitter cannot skip one. */
const CHECKED_SLACK_MS = 5 * 1000

async function refreshStatus($: EngineInterface): Promise<void> {
  const list = await read($, runs)
  $.ui.status(statusLine(list[list.length - 1]))
}

/**
 * Empties the pane's runs (`/fanout clear`, the pane's Clear button), first
 * raising `lastRunId` to the highest id cleared, so the next run's id is new.
 */
async function clearRuns($: EngineInterface): Promise<void> {
  // One run-id step: no placement reads `lastRunId` between the raise and the clear.
  await withRunIds(async () => {
    const list = await read($, runs)
    const high = list.reduce((max, r) => Math.max(max, r.id), 0)
    await update($, lastRunId, current => Math.max(current ?? 0, high))
    await update($, runs, () => [])
  })
  $.ui.status(undefined)
}

/** The engine's release (`2.1.300`), or undefined where the engine cannot say. */
async function engineRelease($: EngineInterface): Promise<string | undefined> {
  try {
    return (await $.session.version()).base
  } catch {
    return undefined
  }
}

/**
 * Puts one agent's transcript in the main view (a row's view button), as the
 * tasks list does. A refusal toasts its reason; a call that throws on an
 * engine older than Claude Code 2.1.300 (no `$.ui.view`) toasts the version it
 * needs, and any other throw toasts its own message. The engine's release
 * decides first; the error's wording is only the fallback.
 * Display only: nothing here changes a run, a member or a verdict.
 */
async function viewAgent($: EngineInterface, agentId: string): Promise<void> {
  let message: string | undefined
  try {
    const shown = await $.ui.view({ agentId })
    if (shown.deny !== undefined) message = `Cannot show that agent's transcript: ${printable(shown.deny)}`
  } catch (error) {
    message = viewFailureMessage(error, await engineRelease($))
  }
  if (message === undefined) return
  try {
    await $.ui.toast(message)
  } catch {
    // A toast that fails changes nothing.
  }
}

/**
 * Blits the next ghost frame. One at a time: a timer tick that lands while a
 * slow blit is still out is skipped, not queued, so frames never pile up and
 * deaths never speed along.
 */
async function frame($: EngineInterface): Promise<void> {
  if (!beginFrame()) return
  try {
    if (!isDrawn()) return
    const list = await read($, runs)
    const run = list[list.length - 1]
    if (run === undefined) return
    const { isStill, isPlain } = await read($, prefs)
    // Null when the pane stopped drawing ghosts during the awaits above.
    const next = nextFrame(run.members, { isStill, isPlain })
    if (next === null) return
    const blitted = await $.ui.blit({ requestId: PANE, key: GHOSTS, ...next })
    // Closed, or resized since the last draw: stop until the pane draws again.
    if (blitted.deny !== undefined) noteFrameDenied()
  } finally {
    endFrame()
  }
}

/** A parent's printable label, listing the engine's agents once per parent id. */
async function parentLabel($: EngineInterface, parentId: string | undefined): Promise<string> {
  if (parentId === undefined) return 'main'
  const known = knownLabel(parentId)
  if (known !== undefined) return known
  const label = printable(labelOf(await $.agent.list(), parentId))
  keepLabel(parentId, label)

  return label
}

type Placement = {
  agentId: string
  type: string
  role: Role
  description: string
  parentId: string | null
  parentLabel: string
  isAdopted?: true
}

/**
 * Places one agent, and on a new Parliament run opens the pane and toasts;
 * answers whether that run is new. A refused placement writes nothing, and
 * the poll is told never to offer that agent again.
 */
async function place($: EngineInterface, placement: Placement): Promise<boolean> {
  const at = await $.clock.now().catch(() => undefined)
  // Reading `lastRunId`, placing and raising it are one run-id step, so a
  // `/fanout clear` cannot land in between and hand a new run a used id.
  const placed = await withRunIds(async () => {
    const high = (await read($, lastRunId)) ?? 0
    // A cast, not an annotation: TypeScript would narrow a plain `undefined` past the callback.
    let result = undefined as Placed | undefined
    await update($, runs, list => {
      result = addSpawn(list, { ...placement, ...(at === undefined ? {} : { at }) }, { lastRunId: high })
      return result.isRefused === true ? list : result.runs
    })
    const done = result as Placed | undefined
    if (done !== undefined && done.isRefused !== true) {
      const raised = done.lastRunId
      await update($, lastRunId, current => Math.max(current ?? 0, raised))
    }
    return done
  })
  if (placed === undefined) return false
  if (placed.isRefused === true) {
    noteRefused(placement.agentId)
    return false
  }
  const kept = placed.lastRunId
  if (!placed.isNewRun) return false

  // Announce a Parliament run only: other agents start too often to announce each.
  const run = placed.runs.find(r => r.id === kept)
  if (announces(placement) || (run !== undefined && announces(run))) {
    const terminalColumns = lastTerminalColumns()
    const wanted = await wantedRows($, terminalColumns, NEW_RUN_MEMBERS)
    const opened = await $.ui.open({ id: PANE, title: TITLE, ...halfWidth(terminalColumns), ...wanted })
    if (!opened.isPlaced) $.ui.toast('Parliament fan-out started: /fanout to watch it, /fanout still to stop the motion')
  }

  return true
}

/**
 * Adopts loops the engine lists that no `agent.spawn` placed (a forked skill or
 * command), once two polls in a row have listed them still running: one poll
 * can land between a spawn starting its agent and the spawn hook noting it.
 */
async function adopt($: EngineInterface, agents: readonly AgentInfo[]): Promise<boolean> {
  const ready = readyToAdopt(await read($, runs), agents)
  for (const agent of ready) {
    await place($, {
      agentId: agent.id,
      type: printable(agent.type),
      role: 'agent',
      description: printable(agent.description),
      parentId: agent.parentId ?? null,
      parentLabel: printable(labelOf(agents, agent.parentId)),
      isAdopted: true,
    })
  }

  return ready.length > 0
}

/** Refreshes live members from the agent list, writing only on a change; answers whether any is live. */
async function poll($: EngineInterface): Promise<boolean> {
  // Idle (nothing of ours live, no candidate waiting), the list is read only every few beats.
  if (listDue(hasLive(await read($, runs)))) {
    const agents = await $.agent.list()
    if (await adopt($, agents)) {
      await refreshStatus($)
      syncUsage($)
    }
    const list = await read($, runs)
    // Called on every listing, live or not, so presence forgets agents no longer live.
    const dropped = droppedAgents(list, new Set(agents.map(a => a.id)))
    if (hasLive(list) && applyAgentList(list, agents, dropped) !== list) {
      await update($, runs, current => applyAgentList(current, agents, dropped))
      await refreshStatus($)
      syncUsage($)
    }
  }
  const now = await read($, runs)
  const run = now[now.length - 1]
  if (run === undefined) return false
  // A death sequence keeps the frames going after the run has finished, until it settles.
  const { isStill, isPlain } = await read($, prefs)
  noteEnded(run.members, isStill || isPlain)

  return isMoving(run.members)
}

/**
 * Records the five-hour reading and the runs' marks into the window's log,
 * persisting to `$.store` (merged with what other sessions wrote there) when
 * either moved. One at a time, so two syncs never write over each other;
 * and never awaited, so a slow store or usage read cannot hold up the spawn,
 * the turn or the poll that asked for it.
 */
function syncUsage($: EngineInterface, limits?: readonly SessionRateLimit[]): void {
  queueSync(
    job => doSyncUsage($, job, limits),
    () => $.clock.sleep(SYNC_TIMEOUT_MS),
  )
}

/**
 * The minute timer runs this whatever moved, so `markRuns` refreshes a live
 * run's `seenAt` at least once a minute. The `usage` atom is written only when
 * the log changed or `checkedAt` is about a minute old, so the pane redraws no
 * more than that. `job` is the queue's number for this sync: one that has
 * timed out (or been overtaken) writes nothing, so a store read that answers
 * late cannot put a stale log over the newer one.
 */
async function doSyncUsage($: EngineInterface, job: number, limits?: readonly SessionRateLimit[]): Promise<void> {
  const now = await $.clock.now()
  // Every path, `session.measure`'s included, reads the key while it is unknown (after a reload, say).
  const known = sessionKey()
  const session = limits === undefined || known === undefined ? await $.session.usage() : undefined
  if (known === undefined && session !== undefined) keepSessionStart(session.startedAt)
  const reading = fiveHour(limits ?? session?.rateLimits ?? [])
  const view = await read($, usage)
  const before: UsageLog | null = view.log ?? parseLog(await $.store.get(USAGE_KEY))
  const recorded = reading === null ? before : record(before, reading, now)
  const marked = recorded === null ? null : markRuns(recorded, await read($, runs), now, sessionKey())
  let log = marked
  if (marked !== before) {
    log = mergeLogs(parseLog(await $.store.get(USAGE_KEY)), marked)
    if (!isCurrentSync(job)) return
    await $.store.set(USAGE_KEY, log)
  }
  if (log !== view.log || now - view.checkedAt >= USAGE_MS - CHECKED_SLACK_MS) {
    if (!isCurrentSync(job)) return
    await update($, usage, () => ({ log, checkedAt: now }))
  }
}

/**
 * The body rows the pane wants inline (see `wantedRowsFor`); empty when the
 * stores cannot be read.
 */
async function wantedRows($: EngineInterface, terminal: number | null, minMembers: number): Promise<{ rows?: number }> {
  try {
    const list: Run[] = await read($, runs)
    const { isPlain } = await read($, prefs)
    const { log, checkedAt } = await read($, usage)

    return wantedRowsFor({ list, isPlain, log, checkedAt }, terminal, minMembers)
  } catch {
    return {}
  }
}

const VERDICT_COLOR: Record<Verdict | 'INCOMPLETE', string> = {
  REJECT: 'error',
  INCOMPLETE: 'warning',
  'APPROVE-WITH-NOTES': 'suggestion',
  APPROVE: 'success',
  'NO-FINDINGS': 'success',
}

const GLYPH: Record<Attempt['status'], string> = {
  queued: '○',
  working: '◐',
  done: '●',
  'non-reporting': '✗',
  failed: '✗',
}

function latest(member: Member): Attempt {
  // A member is created with its first attempt, so there is always one.
  return member.attempts[member.attempts.length - 1] as Attempt
}

function seconds(ms: number | null): string {
  return ms === null ? '' : `${Math.round(ms / 1000)}s`
}

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    const result = await next(e)
    try {
      await $.command.register({
        name: 'fanout',
        description: 'Show the live agent pane (Parliament verdicts tallied): `clear` empties it, `still` stops the animation, `plain` hides the ghosts and the usage chart',
        argumentHint: '[clear|still|plain]',
      })
    } catch {
      // A refused /fanout still leaves the prefs, poll and status to run. Say so once, in our words.
      try {
        await $.ui.toast('/fanout is not available in this session. The pane still opens by itself for a review run.')
      } catch {
        // A toast that fails changes nothing.
      }
    }
    try {
      const kept = (await $.store.get(PREFS_KEY)) as Partial<Prefs> | undefined
      // With nothing stored yet, the viewer's environment decides: a non-empty
      // NO_MOTION or REDUCE_MOTION starts the ghosts still (WCAG 2.2.2, 2.3.3) and
      // a non-empty NO_COLOR starts plain (no-color.org). A stored choice wins.
      const isSet = (value: string | undefined) => value !== undefined && value !== ''
      let reducesMotion = false
      let isNoColor = false
      try {
        reducesMotion = isSet(await $.env.get('NO_MOTION')) || isSet(await $.env.get('REDUCE_MOTION'))
        isNoColor = isSet(await $.env.get('NO_COLOR'))
      } catch {
        // An unreadable environment leaves the defaults: moving, in colour.
      }
      await update($, prefs, () => ({
        isStill: typeof kept?.isStill === 'boolean' ? kept.isStill : reducesMotion,
        isPlain: typeof kept?.isPlain === 'boolean' ? kept.isPlain : isNoColor,
      }))

      // The poll owns the animation: frames run only while a member is live or
      // its death sequence is still playing (poll answers `isAnimated`), the
      // pane has drawn its ghosts, and the viewer has not stilled or hidden them.
      // One beat at a time, so two can never both start a frame timer.
      const beat = async () => {
        if (!beginBeat()) return
        try {
          const isLiveNow = await poll($)
          const { isStill, isPlain } = await read($, prefs)
          const isMovingNow = isLiveNow && isDrawn() && !isStill && !isPlain
          if (isMovingNow && !hasFrames()) keepFrames($.clock.every(FRAME_MS, () => void frame($).catch(() => {})))
          if (!isMovingNow) stopFrames()
        } catch {
          stopFrames()
        } finally {
          endBeat()
        }
      }
      cancelPoll()
      keepPoll($.clock.every(POLL_MS, () => void beat()))
      await refreshStatus($)
    } catch {
      // The pane is optional; the session is not.
    }
    try {
      // A new session: its key is read afresh by the first sync.
      keepSessionKey(undefined)
      cancelUsageTimer()
      keepUsageTimer($.clock.every(USAGE_MS, () => syncUsage($)))
      syncUsage($)
    } catch {
      // The burn-up is optional too, and apart from the fan-out.
    }

    return result
  })

  on('command.run', { command: 'fanout' }, async ($, e) => {
    const arg = e.args.trim()
    if (arg === 'clear') {
      await clearRuns($)
      return { text: 'Fan-out pane cleared.' }
    }
    if (arg === 'still' || arg === 'plain') {
      const field = arg === 'still' ? 'isStill' : 'isPlain'
      const next = await update($, prefs, current => ({ ...current, [field]: !current[field] }))
      await $.store.set(PREFS_KEY, next)
      if (next.isStill || next.isPlain) stopFrames()
      const said =
        arg === 'still' ? (next.isStill ? 'Ghosts hold still.' : 'Ghosts move again.')
        : next.isPlain ? 'Ghosts and usage chart hidden: text rows only.' : 'Ghosts and usage chart shown.'
      return { text: `${said} (Kept for later sessions.)` }
    }
    const docked = e.presentation.isFullscreen ? halfWidth(e.presentation.columns) : {}
    const wanted = await wantedRows($, e.presentation.columns, 0)
    await $.ui.open({ id: PANE, title: TITLE, ...docked, ...wanted })

    return { text: 'Fan-out pane opened.' }
  })

  on('session.measure', async ($, e, next) => {
    const measured = await next(e)
    try {
      if (e.changed.includes('rateLimits')) syncUsage($, e.rateLimits)
    } catch {
      // Only the burn-up missed the reading.
    }

    return measured
  })

  on('agent.spawn', async ($, e, next) => {
    const started = await next(e)
    const agentId = started.agentId
    if (agentId === undefined) return started
    noteSpawned(agentId)

    try {
      // A workflow's agents are shown, but never tallied as Parliament members,
      // and run apart from the loop that called the Workflow tool, one run per
      // workflow run: the engine never lists them, so a stuck one is never seen
      // dropped, and it must not sit inside a review run.
      const { type, role } = classify(e.subagentType, e.workflow !== undefined)
      const workflow = e.workflow
      const parentId = e.parentAgentId
      const description = printable(e.description)
      // Detached and in order with the completions: the spawn is answered now,
      // whatever the list, the store or the pane are doing.
      queueDisplay(
        async () => {
          const parent =
            workflow !== undefined ? workflowParent(workflow.runId)
            : { parentId: parentId ?? null, parentLabel: await parentLabel($, parentId) }
          await place($, { agentId, type, role, description, ...parent })
          await refreshStatus($)
          syncUsage($)
        },
        () => $.clock.sleep(DISPLAY_TIMEOUT_MS),
      )
    } catch {
      // A display failure must never touch the spawn, which has already happened.
    }

    return started
  })

  on('turn.complete', async ($, e, next) => {
    const ended = await next(e)
    const agentId = e.agentId
    try {
      if (agentId !== undefined) {
        const completion = { agentId, reason: e.reason, answer: e.answer, durationMs: e.durationMs }
        // Behind the spawn's placement on the same queue, and never awaited here.
        queueDisplay(
          async () => {
            if (!isTracked(await read($, runs), agentId)) return
            await update($, runs, list => applyCompletion(list, completion))
            await refreshStatus($)
            syncUsage($)
          },
          () => $.clock.sleep(DISPLAY_TIMEOUT_MS),
        )
      }
    } catch {
      // The member's answer has already gone on; only the display missed it.
    }

    return ended
  })

  on('ui.render', { component: 'Pane', requestId: PANE }, async ($, e) => {
    const { Box, Text, Button } = $.ui.resolve(e)
    const list: Run[] = await read($, runs)
    const run = list[list.length - 1]
    const { isPlain, isStill } = await read($, prefs)

    // The burn-up of the five-hour window: the heading, then a braille chart
    // where the terminal fits one and the viewer has not asked for plain rows
    // (a one-line sparkline elsewhere), then the words. The chart is sized to
    // the rows left after the words are reserved, so the words below it are
    // never what the room cuts off. A bad stored log must never cost the
    // fan-out rows: any failure here drops the burn-up and keeps the rest.
    const columns = e.props.bodyColumns
    const session = sessionKey()
    let reading: { log: UsageLog | null; checkedAt: number; words: string[] } | null = null
    try {
      const { log, checkedAt } = await read($, usage)
      reading = { log, checkedAt, words: summaryLines(log, checkedAt, 3, session) }
    } catch {
      reading = null
    }
    const burn = reading
    // `budget` is every row the pane draws but the chart (`paneRows`).
    const burnup = (budget: number) => {
      if (burn === null) return null
      try {
        const { log, checkedAt, words } = burn
        let chart = null
        if (log !== null && !isPlain && log.samples.length > 0) {
          if (e.surface === 'terminal') {
            const { Raster } = $.ui.resolve(e)
            const plotRows = plotRowsFor(e.props.scroll.bodyRows - budget)
            if (chartFits(columns) && plotRows !== null) {
              chart = <Raster key={BURNUP} {...chartFrame(log, checkedAt, columns, plotRows, session)} />
            }
          } else {
            chart = <Text key="spark">{sparkline(log, checkedAt)} 5h</Text>
          }
        }
        return (
          <Box flexDirection="column" marginTop={1}>
            <Text bold>Usage · 5-hour window</Text>
            {chart}
            {words.map((line, i) => (
              <Text key={`words-${i}`} wrap="wrap">
                {line}
              </Text>
            ))}
          </Box>
        )
      } catch {
        return null
      }
    }
    const words = burn === null ? null : burn.words

    if (run === undefined) {
      return (
        <Box flexDirection="column">
          {EMPTY_LINES.map((line, i) => (
            <Text key={`empty-${i}`} dimColor>
              {line}
            </Text>
          ))}
          {burnup(paneRows({ members: null, ghostRows: 0, warnings: [], earlier: 0, words, columns }))}
        </Box>
      )
    }

    // The terminal draws the ghosts, when one slot fits and the viewer has not
    // asked for plain rows; other surfaces have the rows alone.
    let ghosts = null
    let ghostRows = 0
    if (e.surface === 'terminal') {
      noteTerminalColumns(e.viewport?.columns)
      const { Raster } = $.ui.resolve(e)
      const fits = e.props.bodyColumns >= SLOT_COLUMNS
      const frame = ghostsFor(run.members, fits && !isPlain ? e.props.bodyColumns : null, { isStill, isPlain })
      if (frame !== null) {
        ghostRows = frame.rows
        ghosts = <Raster key={GHOSTS} {...frame} />
      }
    }

    const state = runState(run)
    const name = Math.min(Math.max(...run.members.map(m => m.type.length), 12), 36)
    const earlier = list.slice(0, -1).reverse()
    const warnings = warningsFor(run)
    // A workflow's agents carry ids the tasks list never names, so `$.ui.view`
    // could never show one: their rows get no view button.
    const canView = !isWorkflowParent(run.parentId)
    // The pane's one row budget, the same `wantedRowsFor` asks for: every row
    // but the chart's, which takes what is left.
    const budget = paneRows({ members: run.members.length, ghostRows, warnings, earlier: earlier.length, words, columns })

    return (
      <Box flexDirection="column">
        <Box>
          <Text bold wrap="truncate">
            Run {run.id} · {run.parentLabel}
            {'  '}
          </Text>
          {state.kind === 'live' && (
            <Text color="claude">
              {state.finished}/{state.total} finished
              {state.worstSoFar !== null ? ` · worst so far ${state.worstSoFar}` : ''}
            </Text>
          )}
          {state.kind === 'awaiting-redispatch' && <Text color="warning">re-dispatch owed</Text>}
          {state.kind === 'final' && (
            <Text bold color={VERDICT_COLOR[state.verdict]}>
              {state.verdict}
              {state.reason !== null ? ` (${REASON[state.reason]})` : ''}
            </Text>
          )}
          {state.kind === 'ended' && <Text color={state.failed === 0 ? 'success' : 'warning'}>{outcome(state)}</Text>}
        </Box>

        {ghosts}

        {run.members.map(member => {
          // The latest attempt: after a re-dispatch, the button opens the new dispatch.
          const last = latest(member)
          const verdict = memberVerdict(member)
          const retry = member.attempts.length > 1 ? ` (dispatch ${member.attempts.length})` : ''
          const key = memberKey(member)
          const statusColor =
            last.status === 'queued' ? 'inactive'
            : last.status === 'working' ? 'claude'
            : last.status === 'done' ? 'success'
            : 'error'
          return (
            <Box key={key}>
              <Text wrap="truncate">
                {GLYPH[last.status]} {member.type.padEnd(name)} {member.isFloor ? 'floor' : '     '}{' '}
              </Text>
              {verdict !== null ? (
                <Text color={VERDICT_COLOR[verdict]}>{verdict.padEnd(19)}</Text>
              ) : (
                <Text color={statusColor}>{last.status.padEnd(19)}</Text>
              )}
              {canView && (
                <Button key={`view-${key}`} label={`view ${member.type}`} plain onPress={() => void viewAgent($, last.agentId).catch(() => {})} />
              )}
              <Text wrap="truncate">
                {seconds(last.durationMs)}
                {retry}
                {member.isDoubleDispatched ? ' · extra dispatch' : ''}
                {member.description !== undefined ? ` ${member.description}` : ''}
              </Text>
            </Box>
          )
        })}

        {warnings.map(w => (
          <Text key={w} color="warning" wrap="wrap">
            {w}
          </Text>
        ))}

        {burnup(budget)}

        {earlier.length > 0 && (
          <Box flexDirection="column" marginTop={1}>
            {earlier.map(r => {
              const s = runState(r)
              return (
                <Box key={`run-${r.id}`}>
                  <Text wrap="truncate">
                    Run {r.id} · {r.parentLabel} · {outcome(s)}
                  </Text>
                </Box>
              )
            })}
          </Box>
        )}

        <Box marginTop={1}>
          <Text dimColor>{FOOTER}</Text>
          <Button key="clear" label="Clear" plain onPress={() => void clearRuns($).catch(() => {})} />
        </Box>
      </Box>
    )
  })
}
