#!/usr/bin/env node
// Parliament of Chaos: the batch schedule of /chaos:quest (#171).
//
// The command (main session) runs each issue of a batch as its own workflow (quest.js, one issue
// for each workflow). This helper holds the schedule as pure functions, so a fixture tests it without a
// live run. The shared-path rule is the real one: it is loaded from the pure part of quest.js
// (sharedPaths), the same way scripts/ci/quest_harness.mjs loads its helpers.
//
// Usage (#346: start, record and relaunch hold the data work that the session did by hand):
//   node quest_batch.mjs order --files <json> [--append-only <json list>] [--mode default|parallel]
//   node quest_batch.mjs next --state <file> [--started-at <iso>] [--now <iso>] [--plan-only]
//   node quest_batch.mjs start --state <file> --launch-dir <dir> --now <iso> [--started-at <iso>] [--plan-only]
//   node quest_batch.mjs record --state <file> --n <n> (--output <file> | --error | --closed)
//   node quest_batch.mjs relaunch --state <file> --n <n> --run-stamp <stamp> --started-at <iso> --now <iso>
//                        --plan-sha <hex> --answers defaults|none --launch-dir <dir>
//
// order and next only read. start and relaunch write one launcher for each started workflow into --launch-dir,
// the state file, and (start) <work_dir>/issue-<n>/stack.json of a stacked child. record writes only the state file.
// Bad input stops before any write, and a failed write of start or relaunch removes what the call wrote.
// --plan-only (#345): refuse a state whose mode is not exactly 'plan', so a wrong state file never builds.
// order prints one JSON line for each issue: { n, parents, stack_on, waits_for, after }.
//   parents    the earlier issues that share a non-append-only path with the issue
//   stack_on   the one parent that the issue builds on (after the reduction), or null
//   waits_for  two or more unrelated parents: the issue is not stacked and waits for all of them
//   after      a plan with no file list: the issue runs after the issue before it, from the run base
// next prints { single, start, waits, done } for the state of the batch (see nextStep).
// start prints { single, start: [{ n, kind, stop_after, launcher }], waits, done }.
// record prints { n, kind, result, line, pr, early, output }, or { n, kind, closed } with --closed.
// relaunch prints { n, kind, stop_after, launcher }.
// Exit 0 on success, 2 on bad input or a failed write (one line on stderr).
import { closeSync, existsSync, lstatSync, openSync, readFileSync, realpathSync, renameSync, rmSync, writeFileSync } from 'node:fs'
import { basename, dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const SCRIPT = fileURLToPath(new URL('./quest.js', import.meta.url))
const MARKER = '// ---- quest main ----'
// quest.js is at <plugin root>/src/workflows/quest.js.
const PLUGIN_ROOT = dirname(dirname(dirname(SCRIPT)))

let helpers = null
function load() {
  if (helpers) return helpers
  const text = readFileSync(SCRIPT, 'utf8')
  const at = text.indexOf(MARKER)
  if (at < 0) throw new Error('quest.js has no quest main marker')
  const above = text.slice(0, at).replace('export const meta', 'const meta')
  helpers = new Function(`${above}\nreturn { sharedPaths, isSafeRelPath, resolveCharter, resolveContracts, safeRef, schedArgsError }`)()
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

// The state file of a batch. nextStep reads it; start, record and relaunch also write it.
// state = {
//   run: { repo, repo_path, base, work_dir, run_stamp, started_at, plan_base_sha, ask_early, accept_defaults, call_usd, charter_file,
//          contracts_file }   the constant args of the run (start, record and relaunch need it; next does not)
//   mode: 'default' | 'parallel' | 'sequential' | 'plan' (plan only: no build or bot start), append_only: [paths],
//   budget: { max_usd: number|null, max_agents: int, max_minutes: int|null },
//   started_at, now: ISO times (the command's Step 5 started_at and the date now) for budget_share.minutes (#165)
//   budget and append_only may be left out of the file: start and relaunch then take them from the charter file
//   issues: [{ n, start, ... }]                  in run order; start is plan, capture, review or bot. The other keys are the
//        args of the issue (title, url, plan_comment_ids, plan_rev, plan_parts, branch, pr, pr_state, answers, base, stack_on,
//        external, accepted_defaults, ...) and, after a relaunch, its own run_stamp, started_at and ask_early
//   flows: [{ n, kind: 'plan'|'resumed'|'full'|'build'|'bot', status: 'running'|'done', result, share, stop_after, launcher, output, closed }]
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

// ---- #346: start, record and relaunch ----

const KINDS = ['plan', 'resumed', 'full', 'build', 'bot']
const STAMP_RE = /^[0-9]{8}T[0-9]{4}$/
const SHA_RE = /^([0-9a-f]{40}|[0-9a-f]{64})$/
// The keys of a quest entry that next, start, relaunch and step 9 of the command need. The rest stays in the output file.
const RESULT_KEYS = ['n', 'result', 'stop_reason', 'line', 'pr', 'url', 'branch', 'head', 'files', 'round_limit', 'sync_resolved', 'plan_comment_ids', 'plan_urls', 'use', 'trial', 'stack_on', 'overlaps', 'lock', 'detail', 'answers_body', 'defaults_unconfirmed']

const isNum = n => Number.isInteger(n) && n > 0
const set = v => v !== undefined && v !== null
const isEarly = f => !!f && f.status === 'done' && !!f.result && f.result.result === 'needs-answers' && !!f.result.detail && f.result.detail.early === true
const lastFlow = (state, n) => (state.flows || []).filter(f => f.n === n).pop()

// The args object of the workflow of one start entry (version 2, the args block of commands/quest.md step 8).
export function buildArgs(state, entry, charter, contracts, pluginRoot) {
  const { safeRef } = load()
  const run = state.run
  const flows = state.flows || []
  const issue = (state.issues || []).find(i => i.n === entry.n) || { n: entry.n }
  const own = (k, fallback) => (set(entry[k]) ? entry[k] : set(issue[k]) ? issue[k] : fallback)
  const lastPlan = flows.filter(f => f.n === entry.n && f.result && f.result.result === 'planned').pop()
  const ids = [entry.plan_comment_ids, lastPlan && lastPlan.result.plan_comment_ids, issue.plan_comment_ids].find(x => Array.isArray(x) && x.length) || []
  const external = issue.external === true
  const branches = (state.issues || []).filter(i => i.n !== entry.n).map(i => i.branch)
    .concat(flows.filter(f => f.n !== entry.n && f.result).map(f => f.result.branch))
  return {
    version: 2,
    repo: run.repo, repo_path: run.repo_path, base: run.base,
    work_dir: run.work_dir,
    run_stamp: issue.run_stamp || run.run_stamp,
    plan_base_sha: run.plan_base_sha === undefined ? null : run.plan_base_sha,
    plugin_root: pluginRoot,
    charter_raw: charter,
    contracts,
    ask_early: (issue.ask_early === undefined ? run.ask_early : issue.ask_early) === true,
    sequential: false,
    parallel: state.mode === 'parallel',
    accept_defaults: run.accept_defaults === true && entry.stop_after === 'plan' && !external,
    sync_only: false,
    call_usd: run.call_usd === undefined ? null : run.call_usd,
    issues: [{
      n: entry.n, title: issue.title || '', url: issue.url || '',
      plan_comment_ids: ids, plan_rev: own('plan_rev', null), plan_parts: own('plan_parts', null),
      branch: own('branch', null), pr: own('pr', null), pr_state: set(entry.pr) ? 'OPEN' : issue.pr_state || null,
      answers: Array.isArray(issue.answers) ? issue.answers : [],
      plan_ready: entry.plan_ready || null,
      base: own('base', null), stack_on: own('stack_on', null),
      overlaps: own('overlaps', null), fetch_base: own('fetch_base', false) === true,
      sync_resolved: own('sync_resolved', []),
      external,
      // #345: a missing value means unreadable, so the merge stays with a person.
      accepted_defaults: issue.accepted_defaults === undefined ? null : issue.accepted_defaults,
      defaults_unconfirmed: entry.defaults_unconfirmed === true || issue.defaults_unconfirmed === true,
    }],
    stop_after: entry.stop_after === undefined ? null : entry.stop_after,
    used: entry.used,
    budget_share: entry.budget_share,
    trial_in: entry.trial_in || null,
    sweep: entry.sweep === true,
    batch_branches: [...new Set(branches.filter(safeRef))],
  }
}

// The launcher: a small script that starts quest.js with its args, so no one writes the args by hand. Every value
// goes through JSON.stringify, and meta holds only the issue number and the kind.
export function launcherText(n, kind, args) {
  return [
    `export const meta = { name: 'quest-${n}-${kind}', description: 'Run the ${kind} workflow of quest #${n}', phases: [{ title: 'Quest' }] }`,
    `const QUEST_ARGS = JSON.parse(${JSON.stringify(JSON.stringify(args))})`,
    `return await workflow({ scriptPath: ${JSON.stringify(SCRIPT)} }, QUEST_ARGS)`,
    '',
  ].join('\n')
}

// A folder or a file that only this user can change. A symlink never passes.
function checkOwn(path, what, kind) {
  let s
  try { s = lstatSync(path) } catch (e) { throw new Error(`${what} is missing: ${path}`) }
  const right = kind === 'dir' ? s.isDirectory() : s.isFile()
  if (!right || (process.getuid && s.uid !== process.getuid()) || (s.mode & 0o022) !== 0) throw new Error(`${what} is not private: ${path}`)
}
const real = p => { try { return realpathSync(p) } catch (e) { return null } }

// Read the state of a batch for a subcommand that writes. Each check runs before the content of a file is read.
function openState(file, { files = false } = {}) {
  const folder = dirname(resolve(file))
  checkOwn(folder, 'the folder of the state file', 'dir')
  checkOwn(resolve(file), 'the state file', 'file')
  const state = readJson(resolve(file), '--state')
  const run = state && state.run
  if (!run || typeof run !== 'object' || typeof run.work_dir !== 'string') throw new Error('the state file needs run.work_dir')
  if (real(run.work_dir) !== real(folder)) throw new Error('run.work_dir is not the folder of the state file')
  if (files) {
    for (const k of ['charter_file', 'contracts_file']) {
      if (typeof run[k] !== 'string' || real(dirname(resolve(run[k]))) !== real(folder)) throw new Error(`run.${k} must be a file in the folder of the state file`)
      checkOwn(resolve(run[k]), `run.${k}`, 'file')
    }
  }
  const root = state.plugin_root === undefined ? run.plugin_root : state.plugin_root
  if (root !== undefined && real(root) !== real(PLUGIN_ROOT)) throw new Error('the state file names another plugin_root than the one of this helper')
  if (!Array.isArray(state.issues) || !state.issues.every(i => i && isNum(i.n))) throw new Error('state.issues needs a positive whole number n in each entry')
  if (!Array.isArray(state.flows)) state.flows = []
  if (!state.flows.every(f => f && isNum(f.n) && KINDS.includes(f.kind))) throw new Error('each entry of state.flows needs a whole number n and a known kind')
  const stamps = [run.run_stamp].concat(state.issues.map(i => i.run_stamp).filter(x => x !== undefined))
  if (!stamps.every(s => typeof s === 'string' && STAMP_RE.test(s))) throw new Error('run_stamp must look like 20260101T0900')
  return state
}

// Write through a temporary file in the same folder, so a stopped call never leaves half a file.
function writeAtomic(file, text) {
  const tmp = join(dirname(file), `.${basename(file)}.${process.pid}.tmp`)
  rmSync(tmp, { force: true })
  try {
    writeFileSync(tmp, text, { flag: 'wx', mode: 0o600 })
    renameSync(tmp, file)
  } finally { rmSync(tmp, { force: true }) }
}
const saveState = (file, state) => writeAtomic(resolve(file), JSON.stringify(state, null, 1) + '\n')

// The state with the keys that next needs: budget and append_only come from the charter when the file has none.
function scheduleState(state, charterRaw, times) {
  const c = load().resolveCharter(charterRaw).charter
  return Object.assign({}, state, {
    budget: state.budget === undefined ? { max_usd: c.budget.max_usd, max_agents: c.budget.max_agents, max_minutes: c.budget.max_minutes } : state.budget,
    append_only: state.append_only === undefined ? c.batch.append_only : state.append_only,
    started_at: times.startedAt === undefined ? state.run.started_at : times.startedAt,
    now: times.now,
  })
}

function runFiles(state) {
  return { charter: readJson(resolve(state.run.charter_file), 'run.charter_file'), contracts: readJson(resolve(state.run.contracts_file), 'run.contracts_file') }
}

// Check the args, write the launchers and the stack files, add the running flows and save the state.
function launch(file, state, entries, { charter, contracts }, launchDir) {
  const { resolveContracts, schedArgsError } = load()
  const bad = resolveContracts(contracts).errors
  if (bad.length) throw new Error(`the contracts file is not valid: ${bad[0]}`)
  const all = entries.map(entry => ({ entry, args: buildArgs(state, entry, charter, contracts, PLUGIN_ROOT) }))
  for (const { entry, args } of all) {
    const e = schedArgsError(args)
    if (e) throw new Error(`#${entry.n}: ${e}`)
  }
  const dir = resolve(launchDir)
  checkOwn(dir, 'the launch folder', 'dir')
  const made = [] // [path, the content before the call, or null]
  const flows = []
  try {
    for (const { entry, args } of all) {
      const index = state.flows.length + flows.length
      const path = join(dir, `quest-${args.run_stamp}-${entry.n}-${entry.kind}-${index}.js`)
      if (state.flows.some(f => f.launcher === path)) throw new Error(`a flow of the state already names the launcher ${path}`)
      rmSync(path, { force: true }) // a stopped call left it
      const fd = openSync(path, 'wx', 0o600)
      made.push([path, null])
      try { writeFileSync(fd, launcherText(entry.n, entry.kind, args)) } finally { closeSync(fd) }
      const so = args.issues[0].stack_on
      if (entry.kind === 'build' && so) {
        const stack = join(state.run.work_dir, `issue-${entry.n}`, 'stack.json')
        const before = existsSync(stack) && lstatSync(stack).isFile() ? readFileSync(stack, 'utf8') : null
        writeAtomic(stack, JSON.stringify({ n: so.n, pr: so.pr, branch: so.branch, head: so.head }) + '\n')
        made.push([stack, before])
      }
      flows.push({ n: entry.n, kind: entry.kind, status: 'running', share: entry.budget_share, stop_after: args.stop_after, launcher: path })
    }
    state.flows.push(...flows)
    saveState(file, state)
  } catch (e) {
    for (const [path, before] of made) {
      if (before === null) rmSync(path, { force: true })
      else writeAtomic(path, before)
    }
    throw e
  }
  return flows.map(f => ({ n: f.n, kind: f.kind, stop_after: f.stop_after, launcher: f.launcher }))
}

function startCmd(file, { launchDir, now, startedAt, planOnly }) {
  const state = openState(file, { files: true })
  if (planOnly && state.mode !== 'plan') throw new Error('--plan-only needs a state file with mode plan')
  const open = state.issues.find(i => { const f = lastFlow(state, i.n); return isEarly(f) && f.closed !== true })
  if (open) throw new Error(`#${open.n} has early questions: run relaunch, or record --closed`)
  const files = runFiles(state)
  const step = nextStep(scheduleState(state, files.charter, { now, startedAt }))
  if (planOnly && step.start.some(s => s.kind !== 'plan' || s.stop_after !== 'plan')) throw new Error('--plan-only got a build entry: nothing more started')
  const start = step.single ? [] : launch(file, state, step.start, files, launchDir)
  return { single: step.single, start, waits: step.waits, done: step.done }
}

function recordCmd(file, n, { output, error, closed }) {
  const state = openState(file)
  if ([output !== undefined, error, closed].filter(Boolean).length !== 1) throw new Error('record needs one of --output <file>, --error or --closed')
  if (closed) {
    const f = lastFlow(state, n)
    if (!isEarly(f) || f.closed === true) throw new Error(`#${n}: --closed needs a last flow that is done with early questions`)
    f.closed = true
    saveState(file, state)
    return { n, kind: f.kind, closed: true }
  }
  const running = state.flows.filter(f => f.n === n && f.status === 'running')
  if (running.length !== 1) throw new Error(`#${n}: ${running.length ? 'more than one' : 'no'} running flow`)
  const flow = running[0]
  let result = { result: 'error' }
  if (!error) {
    const path = resolve(output)
    if (state.flows.some(f => f.output !== undefined && real(f.output) === real(path))) throw new Error('--output is a file that another flow already names')
    let data = readJson(path, '--output')
    if (data && data.result && typeof data.result === 'object') data = data.result
    if (!data || typeof data !== 'object') throw new Error('--output holds no workflow result')
    if (!data.error) {
      const q = (Array.isArray(data.quests) ? data.quests : []).find(x => x && x.n === n)
      if (!q) throw new Error(`--output holds no quest #${n}`)
      if (q.result === 'planned' && flow.kind !== 'plan') throw new Error(`--output is a plan result, and the running flow of #${n} is ${flow.kind}`)
      result = Object.fromEntries(RESULT_KEYS.filter(k => q[k] !== undefined).map(k => [k, q[k]]))
    }
    flow.output = path
  }
  flow.status = 'done'
  flow.result = result
  saveState(file, state)
  return { n, kind: flow.kind, result: result.result, line: result.line || null, pr: result.pr || null, early: isEarly(flow), output: flow.output || null }
}

// The data work of step 9 item 0, sub-items 5 to 7a, of the command: a new workflow for an issue that stopped with
// early questions. The lock check, the plan check and the comment on the issue stay in the command.
function relaunchCmd(file, n, { runStamp, startedAt, now, planSha, answers, launchDir }) {
  const state = openState(file, { files: true })
  if (!STAMP_RE.test(String(runStamp))) throw new Error('--run-stamp must look like 20260101T0900')
  if (Number.isNaN(Date.parse(startedAt)) || Number.isNaN(Date.parse(now))) throw new Error('relaunch needs valid --started-at and --now')
  if (!SHA_RE.test(String(planSha))) throw new Error('--plan-sha must be 40 or 64 lowercase hex characters')
  if (answers !== 'defaults' && answers !== 'none') throw new Error('--answers must be defaults or none')
  const last = lastFlow(state, n)
  if (!isEarly(last) || last.closed === true) throw new Error(`#${n}: relaunch needs a last flow that is done with early questions`)
  const issue = state.issues.find(i => i.n === n)
  if (!issue) throw new Error(`#${n} is not an issue of the state file`)
  const detail = last.result.detail
  const questions = Array.isArray(detail.questions) ? detail.questions : []
  if (answers === 'defaults') {
    const none = questions.find(q => !q || !q.default)
    if (none !== undefined) throw new Error(`#${n}: ${(none && none.id) || 'a question'} has no default`)
    issue.answers = (Array.isArray(issue.answers) ? issue.answers : []).concat(questions.map(q => ({ id: q.id, question: q.question, answer: q.default })))
  } else issue.ask_early = false
  const files = runFiles(state)
  const sched = scheduleState(state, files.charter, { now })
  const first = state.flows.find(f => f.n === n)
  const use = (first.result && first.result.use) || {}
  const done = state.flows.filter(f => f.status === 'done' && f.result && f.result.use)
  const sum = k => done.reduce((a, f) => a + money(f.result.use[k]), 0)
  const budget = sched.budget || { max_usd: null, max_agents: 500 }
  const parts = Math.max(1, state.issues.length)
  const share = first.share || { usd: set(budget.max_usd) ? budget.max_usd / parts : null, agents: Math.floor((set(budget.max_agents) ? budget.max_agents : 500) / parts) }
  let minutes = null
  if (set(budget.max_minutes)) {
    const gone = minutesBetween(state.run.started_at, now)
    if (gone === null) throw new Error('relaunch needs a valid run.started_at when budget.max_minutes is set')
    minutes = Math.max(0, budget.max_minutes - gone)
  }
  issue.run_stamp = runStamp
  issue.started_at = startedAt
  const parallel = state.mode === 'parallel'
  const entry = {
    n, kind: parallel ? 'full' : 'plan', stop_after: parallel ? null : 'plan', trial_in: null, sweep: false,
    used: { quest: { calls: use.calls || 0, usd: set(use.usd) ? use.usd : null, minutes: Number.isInteger(use.minutes) ? use.minutes : 0 }, run: { calls: sum('calls'), usd: done.length ? sum('usd') : null } },
    budget_share: { usd: set(share.usd) ? Math.max(0, share.usd - money(use.usd)) : null, agents: Math.max(0, (share.agents || 0) - (use.calls || 0)), minutes },
    plan_ready: { files: detail.files, kind: detail.kind, questions, plan_sha: planSha },
  }
  return launch(file, state, [entry], files, launchDir)[0]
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
    if (cmd === 'start' || cmd === 'record' || cmd === 'relaunch') {
      const flag = name => flagValue(argv, name)
      const need = name => { const v = flag(name); if (v === undefined) throw new Error(`${cmd} needs ${name}`); return v }
      const file = need('--state')
      const issueN = () => { const v = need('--n'); if (!/^[1-9][0-9]*$/.test(v)) throw new Error('--n must be a positive whole number'); return Number(v) }
      let out
      if (cmd === 'start') out = startCmd(file, { launchDir: need('--launch-dir'), now: need('--now'), startedAt: flag('--started-at'), planOnly: argv.includes('--plan-only') })
      else if (cmd === 'record') out = recordCmd(file, issueN(), { output: flag('--output'), error: argv.includes('--error'), closed: argv.includes('--closed') })
      else out = relaunchCmd(file, issueN(), { runStamp: need('--run-stamp'), startedAt: need('--started-at'), now: need('--now'), planSha: need('--plan-sha'), answers: need('--answers'), launchDir: need('--launch-dir') })
      console.log(JSON.stringify(out))
      return 0
    }
    throw new Error('usage: quest_batch.mjs order --files <json> [--append-only <list>] [--mode <mode>] | next --state <file> [--started-at <iso>] [--now <iso>] [--plan-only] | start --state <file> --launch-dir <dir> --now <iso> [--started-at <iso>] [--plan-only] | record --state <file> --n <n> (--output <file> | --error | --closed) | relaunch --state <file> --n <n> --run-stamp <stamp> --started-at <iso> --now <iso> --plan-sha <hex> --answers defaults|none --launch-dir <dir>')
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
