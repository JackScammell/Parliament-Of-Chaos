#!/usr/bin/env node
// Parliament of Chaos: the batch schedule of /chaos:quest (#171).
//
// The command (main session) runs each issue of a batch as its own workflow (quest.js, one issue
// for each workflow). This helper holds the schedule as pure functions, so a fixture tests it without a
// live run. The shared-path rule is the real one: it is loaded from the pure part of quest.js
// (sharedPaths), the same way scripts/ci/quest_harness.mjs loads its helpers.
//
// Usage:
//   node quest_batch.mjs order --files <json> [--append-only <json list>] [--mode default|parallel]
//   node quest_batch.mjs next --state <file> [--started-at <iso>] [--now <iso>] [--plan-only]
//
// --plan-only (#345): refuse a state whose mode is not exactly 'plan', so a wrong state file never builds.
// order prints one JSON line for each issue: { n, parents, stack_on, waits_for, after }.
//   parents    the earlier issues that share a non-append-only path with the issue
//   stack_on   the one parent that the issue builds on (after the reduction), or null
//   waits_for  two or more unrelated parents: the issue is not stacked and waits for all of them
//   after      a plan with no file list: the issue runs after the issue before it, from the run base
// next prints { single, start, waits, done } for the state of the batch (see nextStep).
// Exit 0 on success, 2 on bad input (one line on stderr).
import { readFileSync, realpathSync } from 'node:fs'
import { fileURLToPath } from 'node:url'

const SCRIPT = fileURLToPath(new URL('./quest.js', import.meta.url))
const MARKER = '// ---- quest main ----'

let helpers = null
function load() {
  if (helpers) return helpers
  const text = readFileSync(SCRIPT, 'utf8')
  const at = text.indexOf(MARKER)
  if (at < 0) throw new Error('quest.js has no quest main marker')
  const above = text.slice(0, at).replace('export const meta', 'const meta')
  helpers = new Function(`${above}\nreturn { sharedPaths, isSafeRelPath }`)()
  return helpers
}

const hasFiles = i => Array.isArray(i.files) && i.files.length > 0

// issues: [{ n, files }] in run order (only the issues that have a plan). mode: 'default' or 'parallel'.
// Returns one entry for each issue, in the order that the builds start.
export function orderPlan(issues, { appendOnly = [], mode = 'default' } = {}) {
  const { sharedPaths } = load()
  if (mode === 'parallel') return issues.map(i => ({ n: i.n, parents: [], stack_on: null, waits_for: [], after: null }))
  // A plan with no file list: every issue runs after the one before, from the run base. The order is the order of
  // groupQuests: issues with a file list first, in the order given, then the issues with none.
  if (issues.some(i => !hasFiles(i))) {
    const g = issues.filter(hasFiles).concat(issues.filter(i => !hasFiles(i)))
    return g.map((i, k) => ({ n: i.n, parents: [], stack_on: null, waits_for: [], after: k ? g[k - 1].n : null }))
  }
  const out = []
  const stackOf = n => (out.find(o => o.n === n) || {}).stack_on || null
  // The ancestors of an issue through the stack chain.
  const anc = n => { const a = []; let c = stackOf(n); while (c !== null && !a.includes(c)) { a.push(c); c = stackOf(c) } return a }
  issues.forEach((i, k) => {
    const parents = issues.slice(0, k).filter(e => sharedPaths(e, i, appendOnly).length).map(e => e.n)
    // Drop each parent that is an ancestor of another parent: the child then stacks on the one that holds the other.
    const left = parents.filter(p => !parents.some(o => o !== p && anc(o).includes(p)))
    const stack = left.length === 1 ? left[0] : null
    out.push({ n: i.n, parents, stack_on: stack, waits_for: left.length >= 2 ? left : [], after: null })
  })
  return out
}

const lastDone = (flows, n) => flows.filter(f => f.n === n).every(f => f.status === 'done')
const started = (flows, n, kind) => flows.some(f => f.n === n && f.kind === kind)
const flowOf = (flows, n, kind) => flows.find(f => f.n === n && f.kind === kind)
// #165: the whole minutes between two ISO times (UTC), or null when either is not a time.
function minutesBetween(a, b) {
  const x = Date.parse(a)
  const y = Date.parse(b)
  return Number.isNaN(x) || Number.isNaN(y) ? null : Math.max(0, Math.floor((y - x) / 60000))
}
const money = v => (typeof v === 'number' && Number.isFinite(v) ? v : 0)

// The parent is green when its build workflow shipped, no round limit stopped it, and its trial passed on the
// shipped head or was skipped for no-checks / no-user-paths (an inactive trial counts as skipped).
export function parentGreen(res) {
  if (!res || res.result !== 'shipped') return false
  if (res.round_limit === true) return false
  const t = res.trial
  if (!t) return false
  if (t.status === 'skipped') return ['no-checks', 'no-user-paths'].includes(t.skip_reason)
  return t.status === 'pass' && typeof t.head === 'string' && typeof res.head === 'string' && t.head.slice(0, 7) === res.head.slice(0, 7)
}

// state = {
//   mode: 'default' | 'parallel' | 'sequential' | 'plan' (plan only: no build or bot start), append_only: [paths],
//   budget: { max_usd: number|null, max_agents: int, max_minutes: int|null },
//   started_at, now: ISO times (the command's Step 5 started_at and the date now) for budget_share.minutes (#165)
//   issues: [{ n, start }]                       in run order; start is plan, capture, review or bot
//   flows: [{ n, kind: 'plan'|'resumed'|'full'|'build'|'bot', status: 'running'|'done', result, share }]
//        result = the quest entry that the workflow returned ({ result, files, head, round_limit, pr, branch, trial, use, ... })
//        share = the budget_share { usd, agents } that the workflow got at its start; a running workflow with no share (or a field that is
//                not a number) counts as one equal part of the limit (max / number of issues)
// }
// Returns { single, start: [{ n, kind, stop_after, base, stack_on, trial_in, sync_resolved, used, budget_share, sweep }], waits: [{ n, line }], done }.
// With --sequential, single is true and nothing else is set: the command runs the one batch workflow.
export function nextStep(state) {
  const flows = state.flows || []
  const issues = state.issues || []
  const mode = state.mode || 'default'
  // #345: an unknown mode must not run the default schedule, which builds.
  if (!['default', 'parallel', 'sequential', 'plan'].includes(mode)) throw new Error('state.mode must be default, parallel, sequential or plan')
  if (mode === 'plan' && issues.some(i => i.start === 'review' || i.start === 'bot')) throw new Error('mode plan cannot resume an open pull request or a branch')
  if (mode === 'sequential') return { single: true, start: [], waits: [], done: false }
  const start = []
  const waits = []
  const budget = state.budget || { max_usd: null, max_agents: 500 }
  const add = (n, kind, stop_after, extra) => start.push(Object.assign({ n, kind, stop_after, base: null, stack_on: null, trial_in: null, sync_resolved: [] }, extra || {}))

  for (const i of issues) {
    if (flows.some(f => f.n === i.n)) continue
    if (i.start === 'review' || i.start === 'bot') add(i.n, 'resumed', null)
    else if (mode === 'parallel') add(i.n, 'full', null)
    else add(i.n, 'plan', 'plan')
  }

  const plans = flows.filter(f => f.kind === 'plan')
  const barrier = plans.some(f => f.status !== 'done') || start.some(s => s.kind === 'plan')
  let pendingBuilds = 0
  if (!barrier && plans.length && mode !== 'plan') {
    const planned = plans.filter(f => f.result && f.result.result === 'planned')
    const ord = orderPlan(planned.map(f => ({ n: f.n, files: f.result.files })), { appendOnly: state.append_only || [] })
    const stackedOn = new Set(ord.map(o => o.stack_on).filter(n => n !== null))
    // A shipped build whose bot workflow has not started yet is not ended: the bot workflow starts in this call.
    const botDue = n => {
      const b = flowOf(flows, n, 'build')
      return !!b && b.status === 'done' && !!b.result && b.result.result === 'shipped' && b.result.round_limit !== true && !started(flows, n, 'bot')
    }
    const lastEnded = n => lastDone(flows, n) && flows.some(f => f.n === n && f.kind !== 'plan') && !botDue(n)
    // An issue that never starts (its parent stopped before a green build, or is itself blocked) is blocked: it gets
    // a waits line and its children are blocked too. ord lists a parent before its child.
    const blocked = new Map() // issue -> the root issue that has to be fixed
    const block = (o, why, root) => { blocked.set(o.n, root); waits.push({ n: o.n, line: `#${o.n} → waits: ${why}; run /chaos:quest #${o.n} again after #${root} is fixed` }) }
    // The stack of an issue that is itself stacked: its bot workflow syncs from the branch of its own parent.
    const stackFor = n => {
      const me = ord.find(x => x.n === n)
      if (!me || me.stack_on === null) return {}
      const pf = flowOf(flows, me.stack_on, 'build')
      if (!pf || pf.status !== 'done' || !pf.result) return {}
      const r = pf.result
      return { base: r.branch, stack_on: { n: me.stack_on, pr: r.pr, branch: r.branch, head: r.head, shared: sharedList(planned, me, state.append_only) } }
    }
    // The bot workflow of a shipped issue: the PR, the trial result and the protected files that a stack merge resolved (#319).
    const addBot = (n, res) => add(n, 'bot', null, Object.assign({ pr: res.pr, branch: res.branch, trial_in: res.trial || null, sync_resolved: res.sync_resolved || [] }, res.defaults_unconfirmed === true ? { defaults_unconfirmed: true } : {}, stackFor(n)))
    for (const o of ord) {
      const planRes = plans.filter(f => f.n === o.n && f.result && f.result.result === 'planned').pop().result
      if (started(flows, o.n, 'build')) continue
      const launch = extra => add(o.n, 'build', stackedOn.has(o.n) ? 'ship' : null, Object.assign({ plan_comment_ids: planRes.plan_comment_ids || [], overlaps: null, fetch_base: false }, extra))
      // An issue that waits for earlier issues builds from the run base: the hint names an earlier issue that did not merge (as today).
      const merged = n => { const l = flows.filter(f => f.n === n).pop(); return !!l && l.result && ['merged', 'already-merged'].includes(l.result.result) }
      const hint = ps => { const open = ps.filter(p => !merged(p)); return { overlaps: open.length ? open[open.length - 1] : null, fetch_base: ps.some(merged) } }
      if (o.after !== null) {
        if (blocked.has(o.after)) block(o, `#${o.after} did not start`, blocked.get(o.after))
        else if (lastEnded(o.after)) launch(hint([o.after]))
        else pendingBuilds++
      } else if (o.waits_for.length) {
        // A blocked parent never runs, so it counts as ended: the issue builds from the run base with the overlaps hint.
        if (o.waits_for.every(p => blocked.has(p) || lastEnded(p))) launch(hint(o.waits_for))
        else pendingBuilds++
      } else if (o.stack_on !== null) {
        if (blocked.has(o.stack_on)) { block(o, `#${o.stack_on} did not start`, blocked.get(o.stack_on)); continue }
        const pf = flowOf(flows, o.stack_on, 'build')
        if (!pf || pf.status !== 'done') { pendingBuilds++; continue }
        const res = pf.result
        if (!parentGreen(res)) {
          block(o, `#${o.stack_on} stopped before a green build`, o.stack_on)
          continue
        }
        const stack = { n: o.stack_on, pr: res.pr, branch: res.branch, head: res.head, shared: sharedList(planned, o, state.append_only) }
        launch({ base: res.branch, stack_on: stack })
        // The parent goes on to its bot stage at once, with the trial result of its build workflow.
        if (!started(flows, o.stack_on, 'bot') && !start.some(s => s.n === o.stack_on && s.kind === 'bot')) {
          addBot(o.stack_on, res)
        }
      } else {
        launch({})
      }
    }
    // A shipped parent that no child stacks on goes on to the bot stage too (it shipped with stop_after ship only when a child needs it).
    for (const f of flows) {
      if (f.kind === 'build' && f.status === 'done' && f.result && f.result.result === 'shipped' && f.result.round_limit !== true &&
        !started(flows, f.n, 'bot') && !start.some(s => s.n === f.n && s.kind === 'bot')) {
        addBot(f.n, f.result)
      }
    }
  }

  // Limits across the workflows of the run (the charter max_usd and max_agents are kept by the command).
  const doneUse = flows.filter(f => f.status === 'done' && f.result && f.result.use)
  const usedUsd = doneUse.reduce((a, f) => a + money(f.result.use.usd), 0)
  const usedCalls = doneUse.reduce((a, f) => a + (f.result.use.calls || 0), 0)
  // A running workflow without a recorded share (or with a field that is not a number) still holds budget: it counts as one equal
  // part of the limit, so a missed record no longer counts as zero. This is an estimate: the real share can be larger when some
  // issues have stopped, so the command must record every share.
  const maxUsd = budget.max_usd === undefined ? null : budget.max_usd
  const maxAgents = budget.max_agents === undefined ? 500 : budget.max_agents
  // #165: the time left of the run is not split between workflows: each workflow gets the whole time left. The minutes of the issue
  // that earlier workflows used (use.minutes of each result, null counts as 0) are carried in used.quest.minutes.
  const maxMinutes = budget.max_minutes === undefined ? null : budget.max_minutes
  const gone = maxMinutes === null ? null : minutesBetween(state.started_at, state.now)
  if (maxMinutes !== null && gone === null) throw new Error('next needs valid --started-at and --now when budget.max_minutes is set')
  const leftMinutes = maxMinutes === null || gone === null ? null : Math.max(0, maxMinutes - gone)
  const parts = Math.max(1, issues.length)
  const equal = { usd: maxUsd === null ? null : maxUsd / parts, agents: Math.floor(maxAgents / parts) }
  const running = flows.filter(f => f.status === 'running').map(f => {
    const s = f.share || {}
    return { usd: Number.isFinite(s.usd) ? s.usd : equal.usd, agents: Number.isFinite(s.agents) ? s.agents : equal.agents }
  })
  const heldUsd = running.reduce((a, s) => a + money(s.usd), 0)
  const heldAgents = running.reduce((a, s) => a + (s.agents || 0), 0)
  // The workflows that still need a share: these starts and the issues that wait for a start.
  const needing = Math.max(1, start.length + pendingBuilds)
  const leftUsd = maxUsd === null ? null : Math.max(0, maxUsd - usedUsd - heldUsd)
  const leftAgents = Math.max(0, maxAgents - usedCalls - heldAgents)
  const runUse = { calls: usedCalls, usd: doneUse.length ? usedUsd : null }
  start.forEach((s, k) => {
    s.budget_share = { usd: leftUsd === null ? null : leftUsd / needing, agents: Math.floor(leftAgents / needing), minutes: leftMinutes }
    // The use of the earlier workflows of the same issue (each a delta, so the sum is the real count).
    const mine = doneUse.filter(f => f.n === s.n)
    s.used = { quest: { calls: mine.reduce((a, f) => a + (f.result.use.calls || 0), 0), usd: mine.length ? mine.reduce((a, f) => a + money(f.result.use.usd), 0) : null, minutes: mine.reduce((a, f) => a + (Number.isInteger(f.result.use.minutes) ? f.result.use.minutes : 0), 0) }, run: runUse }
    s.sweep = k === 0 && !flows.length
    s.trial_in = s.trial_in || null
  })

  const allDone = flows.length > 0 && flows.every(f => f.status === 'done')
  return { single: false, start, waits, done: allDone && start.length === 0 && pendingBuilds === 0 }
}

function sharedList(planned, o, appendOnly) {
  const { sharedPaths, isSafeRelPath } = load()
  const me = planned.find(f => f.n === o.n)
  const par = planned.find(f => f.n === o.stack_on)
  if (!me || !par) return []
  return sharedPaths({ files: par.result.files }, { files: me.result.files }, appendOnly || []).filter(isSafeRelPath)
}

function readJson(arg, what) {
  try { return JSON.parse(arg.trim().startsWith('[') || arg.trim().startsWith('{') ? arg : readFileSync(arg, 'utf8')) } catch (e) { throw new Error(`${what} is not JSON or a readable JSON file`) }
}
function flagValue(argv, name) { const k = argv.indexOf(name); return k >= 0 ? argv[k + 1] : undefined }

function main(argv) {
  const cmd = argv[0]
  try {
    if (cmd === 'order') {
      const raw = flagValue(argv, '--files')
      if (raw === undefined) throw new Error('order needs --files <json>')
      const list = readJson(raw, '--files')
      if (!Array.isArray(list)) throw new Error('--files must be a list')
      const issues = list.map((x, k) => (Array.isArray(x) || x === null ? { n: k + 1, files: x } : { n: x.n, files: x.files }))
      const ap = flagValue(argv, '--append-only')
      const appendOnly = ap === undefined ? [] : readJson(ap, '--append-only')
      const mode = flagValue(argv, '--mode') || 'default'
      for (const o of orderPlan(issues, { appendOnly, mode })) console.log(JSON.stringify(o))
      return 0
    }
    if (cmd === 'next') {
      const raw = flagValue(argv, '--state')
      if (raw === undefined) throw new Error('next needs --state <file>')
      const st = readJson(raw, '--state')
      const sa = flagValue(argv, '--started-at')
      const nw = flagValue(argv, '--now')
      if (sa !== undefined) st.started_at = sa
      if (nw !== undefined) st.now = nw
      if (argv.includes('--plan-only') && st.mode !== 'plan') throw new Error('--plan-only needs a state file with mode plan')
      console.log(JSON.stringify(nextStep(st)))
      return 0
    }
    throw new Error('usage: quest_batch.mjs order --files <json> | next --state <file> [--started-at <iso>] [--now <iso>] [--plan-only]')
  } catch (e) {
    console.error(e.message)
    return 2
  }
}

// Compare real paths: node resolves symlinks in import.meta.url but not in argv[1].
function isMain() {
  try { return !!process.argv[1] && fileURLToPath(import.meta.url) === realpathSync(process.argv[1]) } catch (e) { return false }
}
if (isMain()) process.exit(main(process.argv.slice(2)))
