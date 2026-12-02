import type { Run, UsageLog } from '../types'
import { CHART_EXTRA_ROWS, PLOT_ROWS, chartFits, summaryLines } from './burnup'
import { SLOT_COLUMNS, gridSize } from './ghosts'
import { missingFloor, runState } from './tally'
import { sessionKey } from './usage'

// Row and column arithmetic for the pane. One row budget, `paneRows`, serves
// both what the pane asks `$.ui.open` for (`wantedRowsFor`) and what the render
// reserves before sizing the chart from the rows it is given.

const MIN_DOCK = 30
/** The footer's words, measured for the room as well as drawn. */
export const FOOTER =
  "Verdicts read from each member's final verdict line; the orchestrator's tally is the record. /fanout still, /fanout plain, /fanout clear or "
/** Cells the footer's Clear button takes after the words. */
const FOOTER_BUTTON = 8
/** Members assumed for a run that has only just started: the rest are still being dispatched. */
export const NEW_RUN_MEMBERS = 5
/** The most body rows the pane asks for inline; the engine caps it to what the layout spares. */
const MAX_WANTED_ROWS = 60
/** Cells the inline frame's border takes from the terminal's width. */
const FRAME_COLUMNS = 4
/** What the pane says before any agent has run. */
export const EMPTY_LINES: readonly string[] = [
  'No agents yet in this session.',
  'Every subagent shows here as it runs; Parliament reviewers also have their verdicts tallied.',
  '/fanout still stops the ghosts moving; /fanout plain hides them.',
]

/** Rows `text` takes wrapped at `columns`. */
export function wrappedRows(text: string, columns: number): number {
  return Math.max(1, Math.ceil(text.length / Math.max(1, columns)))
}

/** Rows the burn-up's words take: the gap above, the heading and the summary lines. */
export function burnupWordRows(lines: readonly string[], columns: number): number {
  return 2 + lines.reduce((n, l) => n + wrappedRows(l, columns), 0)
}

/** The warning lines the pane draws under a run's members. */
export function warningsFor(run: Run): string[] {
  const state = runState(run)
  const missing = missingFloor(run)
  const warnings: string[] = []
  if (state.kind === 'awaiting-redispatch') {
    warnings.push(`No verdict yet from ${state.members.join(', ')}: each is owed one fresh, full-context re-dispatch (B2).`)
  }
  if (state.kind === 'final' && state.reason !== null && state.worstMember !== null) {
    warnings.push(`The members that did report: worst ${state.worstMember}. It cannot stand in for the floor.`)
  }
  if (state.kind === 'final' && state.dropped.length > 0) warnings.push(`Dropped after re-dispatch: ${state.dropped.join(', ')}`)
  if (missing.length > 0) warnings.push(`Floor not dispatched: ${missing.join(', ')}.`)
  return warnings
}

/**
 * The pane's one row budget: every row it draws except the burn-up chart
 * itself. With no run (`members` null), the empty lines; with one, the header,
 * the ghost grid, the member rows, the warning lines, the earlier-runs block
 * with its margin and the footer with its margin. Then, unless `words` is null
 * (the burn-up failed and is not drawn), the burn-up's margin, heading and
 * words. The chart takes whatever the pane has left.
 */
export function paneRows(parts: {
  members: number | null
  ghostRows: number
  warnings: readonly string[]
  earlier: number
  words: readonly string[] | null
  columns: number
}): number {
  const { members, ghostRows, warnings, earlier, words, columns } = parts
  const burnup = words === null ? 0 : burnupWordRows(words, columns)
  if (members === null) return EMPTY_LINES.reduce((n, l) => n + wrappedRows(l, columns), 0) + burnup
  return (
    1 +
    ghostRows +
    members +
    warnings.reduce((n, w) => n + wrappedRows(w, columns), 0) +
    (earlier > 0 ? 1 + earlier : 0) +
    burnup +
    1 +
    wrappedRows(FOOTER, columns - FOOTER_BUTTON)
  )
}

/**
 * The body rows the pane wants inline, as a `$.ui.open` request: every row it
 * would draw now (`paneRows`), with at least `minMembers` members for a run
 * still filling, and the chart at its full height. A request the engine may
 * cap. The caller reads the stores (the loader follows `$` only within the
 * hooks module) and asks for nothing when they cannot be read.
 */
export function wantedRowsFor(
  stores: { list: readonly Run[]; isPlain: boolean; log: UsageLog | null; checkedAt: number },
  terminal: number | null,
  minMembers: number,
): { rows: number } {
  const { list, isPlain, log, checkedAt } = stores
  const columns = Math.max(SLOT_COLUMNS, (terminal ?? 80) - FRAME_COLUMNS)
  const run = list[list.length - 1]
  const members = run === undefined ? null : Math.max(run.members.length, minMembers)
  let total = paneRows({
    members,
    ghostRows: members !== null && !isPlain ? gridSize(members, columns).rows : 0,
    warnings: run === undefined ? [] : warningsFor(run),
    earlier: Math.max(0, list.length - 1),
    words: summaryLines(log, checkedAt, 3, sessionKey()),
    columns,
  })
  if (log !== null && !isPlain && log.samples.length > 0 && chartFits(columns)) total += PLOT_ROWS + CHART_EXTRA_ROWS

  return { rows: Math.min(MAX_WANTED_ROWS, total) }
}

/** Half the terminal when the fullscreen layout docks the pane beside the transcript. */
export function halfWidth(columns: number | null): { columns?: number } {
  return columns === null ? {} : { columns: Math.max(MIN_DOCK, Math.floor(columns / 2)) }
}
