#!/usr/bin/env node
// Parliament of Chaos: the batch schedule of /chaos:quest (#171).
//
// The command (main session) runs each issue of a batch as its own workflow (quest.js, one issue
// for each workflow). This helper holds the schedule as pure functions, so a fixture tests it without a
// live run. The shared-path rule is the real one: quest_pure.mjs loads it (sharedPaths) from the pure
// part of quest.js. On top of sharedPaths, this helper adds two rules: a shared documentation file does not make an
// issue wait, and with merges off no issue waits for two or more others. groupQuests in quest.js (the
// single-workflow fallback) does not have these rules.
//
// Usage (#346: start, record and relaunch hold the data work that the session did by hand):
//   node quest_batch.mjs order --files <json> [--append-only <json list>] [--mode default|parallel] [--merge-allowed true|false]
//   node quest_batch.mjs waits --state <file>
//   node quest_batch.mjs next --state <file> [--started-at <iso>] [--now <iso>] [--plan-only]
//   node quest_batch.mjs start --state <file> --launch-dir <dir> --now <iso> [--plan-only]
//   node quest_batch.mjs record --state <file> --n <n> (--output <file> | --error | --closed)
//   node quest_batch.mjs relaunch --state <file> --n <n> --run-stamp <stamp> --started-at <iso> --now <iso>
//                        --plan-sha <hex> --answers defaults|none --launch-dir <dir>
//
// order, waits and next only read. start and relaunch write one launcher for each started workflow into --launch-dir,
// the state file, and (start) <work_dir>/issue-<n>/stack.json of a stacked child. record writes only the state file.
// Bad input stops before any write, and a failed write of start or relaunch removes what the call wrote.
// --plan-only (#345): refuse a state whose mode is not exactly 'plan', so a wrong state file never builds.
// order prints one JSON line for each issue: { n, parents, docs_shared, conflicts, stack_on, waits_for, after }.
//   parents      the earlier issues that share a path that is neither append-only nor documentation
//   docs_shared  the earlier issues that share only documentation paths: the issue does not wait for them
//   conflicts    merges off: the parents that the issue does not wait for, so its pull request can conflict with them
//   stack_on     the one parent that the issue builds on (after the reduction), or null
//   waits_for    merges on only. Two or more unrelated parents: the issue is not stacked and waits for all of them
//   after        merges on only. A plan with no file list: the issue runs after the issue before it, from the run base
// waits prints the expected wait of a batch as text lines, before the plans run. Input:
//   { mode, append_only, merge_allowed, max_agents, issues: [{ n, start, files }] } (files is null when not known).
//   max_agents (optional, a whole number above 0): when the issues can need more agents than that, the first line is a warning (#371).
//   reserve (optional, a whole number above 0): the calls of one loop round, as start computes them; RESERVE_CALLS when left out.
// next prints { single, start, waits, done, held, order } for the state of the batch (see nextStep).
// start prints { single, start: [{ n, kind, stop_after, launcher }], waits, done, held, order }.
//   held (#371): [{ n, line }], the workflows that wait for free agents (a minimum for each build and bot workflow). A held entry gets no
//   flow, so the next call looks at it again. When nothing runs and nothing can start, done is true, held is [] and waits has one line for each issue.
// record prints { n, kind, result, line, pr, early, output }, or { n, kind, closed } with --closed.
// relaunch prints { n, kind, stop_after, launcher }.
// Exit 0 on success, 2 on bad input or a failed write (one line on stderr).
import { closeSync, existsSync, lstatSync, openSync, readFileSync, realpathSync, rmSync, writeFileSync } from 'node:fs'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'
import { checkOwn, writeAtomic } from './quest_files.mjs'
import { loadPure } from './quest_pure.mjs'

const SCRIPT = fileURLToPath(new URL('./quest.js', import.meta.url))
// quest.js is at <plugin root>/src/workflows/quest.js.
const PLUGIN_ROOT = dirname(dirname(dirname(SCRIPT)))

let helpers = null
function load() {
  helpers ??= loadPure(['roundMix', 'mixCalls', 'sharedPaths', 'isSafeRelPath', 'resolveCharter', 'resolveContracts', 'safeRef', 'schedArgsError', 'docsOnly', 'isProtected', 'normPath'])
  return helpers
}

const hasFiles = i => Array.isArray(i.files) && i.files.length > 0

// Root documentation files that docsOnly does not cover. The list is closed on purpose: every other root file, such as
// CLAUDE.md, AGENTS.md or LEXICON.md, counts as a normal file, because it can hold behaviour.
const ROOT_DOCS = /^(CONTRIBUTING|SECURITY|SUPPORT|CODE_OF_CONDUCT|AUTHORS)\.(md|markdown|rst|adoc)$/i
// A shared documentation path does not make an issue wait. A protected path is never documentation.
function isDocPath(p) {
  const { docsOnly, isProtected, normPath } = load()
  const path = normPath(String(p))
  return !isProtected(path) && (docsOnly([path]) || ROOT_DOCS.test(path))
}

// One entry of the schedule, with every key.
const orderEntry = (n, o) => Object.assign({ n, parents: [], docs_shared: [], conflicts: [], stack_on: null, waits_for: [], after: null }, o)

// issues: [{ n, files }] in run order (only the issues that have a plan). mode: 'default' or 'parallel'.
// mergeAllowed: only the exact boolean true means that the run can merge a pull request.
// Returns one entry for each issue, in the order that the builds start.
export function orderPlan(issues, { appendOnly = [], mode = 'default', mergeAllowed = false } = {}) {
  const { sharedPaths } = load()
  const merges = mergeAllowed === true
  if (mode === 'parallel') return issues.map(i => orderEntry(i.n))
  // Merges on, and a plan with no file list: every issue runs after the one before, from the run base. The order is the
  // order of groupQuests: issues with a file list first, in the order given, then the issues with none. With merges off
  // nothing merges between the builds, so this chain gives nothing and is not used.
  if (merges && issues.some(i => !hasFiles(i))) {
    const g = issues.filter(hasFiles).concat(issues.filter(i => !hasFiles(i)))
    return g.map((i, k) => orderEntry(i.n, { after: k ? g[k - 1].n : null }))
  }
  const out = []
  const entry = n => out.find(o => o.n === n)
  const stackOf = n => (entry(n) || {}).stack_on || null
  // The ancestors of an issue through the stack chain.
  const anc = n => { const a = []; let c = stackOf(n); while (c !== null && !a.includes(c)) { a.push(c); c = stackOf(c) } return a }
  issues.forEach((i, k) => {
    const parents = []
    const docsShared = []
    for (const e of issues.slice(0, k)) {
      const shared = sharedPaths(e, i, appendOnly)
      if (shared.length) (shared.every(isDocPath) ? docsShared : parents).push(e.n)
    }
    // Merges off: put aside a parent that builds at once with a conflict against another parent of this issue. Without
    // this step, one at-once issue breaks the stack of every later issue on the same file.
    const aside = merges ? [] : parents.filter(p => { const e = entry(p); return e.stack_on === null && e.conflicts.some(c => parents.includes(c)) })
    const rest = parents.filter(p => !aside.includes(p))
    // Drop each parent that is an ancestor of another parent: the child then stacks on the one that holds the other.
    const left = rest.filter(p => !rest.some(o => o !== p && anc(o).includes(p)))
    const many = left.length >= 2
    out.push(orderEntry(i.n, {
      parents,
      docs_shared: docsShared,
      conflicts: merges ? [] : many ? parents : aside,
      stack_on: left.length === 1 ? left[0] : null,
      waits_for: many && merges ? left : [],
    }))
  })
  return out
}

// Typical times of one workflow, for the expected wait. Source: nine builds of the batch of 21 December 2026. Build plus
// ship took 19 to 58 minutes, median 38; the bot stage had a median of 8 minutes. These are not limits.
const BUILD_MINUTES = 40 // a child waits for the build and ship of its parent
const END_MINUTES = 50 // a waiting issue waits for the end of the other issue, bot stage included

const refs = list => list.map(n => `#${n}`).join(', ')
const andRefs = list => (list.length > 1 ? `${refs(list.slice(0, -1))} and #${list[list.length - 1]}` : refs(list))

// The order lines of a schedule. ord: the result of orderPlan for issues. Returns [{ n, line }].
function waitLines(ord, issues, mergeAllowed) {
  const at = new Map() // issue -> the minutes that it waits after the plans
  return ord.map(o => {
    let text = 'builds at once from the base branch'
    let minutes = 0
    if (o.stack_on !== null) {
      minutes = at.get(o.stack_on) + BUILD_MINUTES
      text = `stacks on #${o.stack_on}: waits about ${minutes} min`
      if (o.conflicts.length) text += `; also shares files with ${refs(o.conflicts)}, expect conflicts`
    } else if (o.waits_for.length) {
      minutes = Math.max(...o.waits_for.map(p => at.get(p))) + END_MINUTES
      text = `waits until ${andRefs(o.waits_for)} end: about ${minutes} min`
    } else if (o.after !== null) {
      minutes = at.get(o.after) + END_MINUTES
      text = `runs after #${o.after} (a plan has no file list): waits about ${minutes} min`
    } else if (o.conflicts.length) {
      text += `: shares files with ${refs(o.conflicts)} and merges are off, so a wait gives nothing; expect conflicts`
    } else if (mergeAllowed !== true && !hasFiles(issues.find(i => i.n === o.n))) {
      text += ': its plan has no file list, so conflicts are not known'
    } else if (o.docs_shared.length) {
      text += `: shares only documentation with ${refs(o.docs_shared)}`
    }
    at.set(o.n, minutes)
    return { n: o.n, line: `#${o.n} → ${text}` }
  })
}

// #371: the warning before the start. The need of an issue is the minimum of its workflow: a plan start uses the row of a full workflow
// (plan and build), each other start the row of a bot or last build workflow. Returns [] or one line.
const MAX_AGENTS_SUGGEST = 1000
function agentsWarning(issues, maxAgents, mode, reserve = RESERVE_CALLS) {
  const need = i => minAgents({ kind: i.start === 'plan' ? 'full' : 'bot' }, reserve)
  const total = issues.reduce((a, i) => a + need(i), 0)
  if (total <= maxAgents) return []
  let fit = 0
  let sum = 0
  for (const i of issues) { if (sum + need(i) > maxAgents) break; sum += need(i); fit++ }
  const second = mode === 'sequential' ? 'Later issues can stop with budget.' : 'Some issues can wait, or end before their build or bot stage.'
  // A need above the most that the limit can be (1000) is not solved by a raise: the advice is the smaller batch only.
  const advice = total > MAX_AGENTS_SUGGEST
    ? `Run about ${Math.max(1, fit)} at a time: even ${MAX_AGENTS_SUGGEST} agents (the most for budget.max_agents) are not enough for all of them.`
    : `Run about ${Math.max(1, fit)} at a time, or raise budget.max_agents to ${total} (at most ${MAX_AGENTS_SUGGEST}); this also raises the most that the run can cost.`
  return [`Warning: ${issues.length} issues can need about ${total} agents, and budget.max_agents is ${maxAgents}. ${second} ${advice}`]
}

const WAIT_STARTS = ['plan', 'capture', 'review', 'bot']
// The expected wait of a batch, before the plans run. Returns the text lines. A bad input throws one fixed line, which
// never repeats the bad value.
function expectedWait(input) {
  const { isSafeRelPath } = load()
  const { mode, merge_allowed: merge, issues, max_agents: maxAgents, reserve } = input || {}
  // A charter can leave out batch.append_only: a missing or null value is an empty list.
  const appendOnly = (input && input.append_only) ?? []
  const goodFiles = i => i.files === undefined || i.files === null || (Array.isArray(i.files) && i.files.length <= 50 && i.files.every(isSafeRelPath))
  const good = ['default', 'parallel', 'sequential'].includes(mode) &&
    Array.isArray(appendOnly) && appendOnly.every(p => typeof p === 'string') &&
    Array.isArray(issues) && issues.every(i => i && isNum(i.n) && WAIT_STARTS.includes(i.start) && goodFiles(i)) &&
    new Set(issues.map(i => i.n)).size === issues.length &&
    (maxAgents === undefined || isNum(maxAgents)) &&
    (reserve === undefined || (Number.isInteger(reserve) && reserve > 0))
  if (!good) throw new Error('waits: the input is not valid')
  const warn = maxAgents === undefined ? [] : agentsWarning(issues, maxAgents, mode, reserve)
  if (mode === 'parallel') return warn.concat(['Expected wait: none (--parallel)'])
  if (mode === 'sequential') return warn.concat([`Expected wait: each quest starts after the one before it ends; about ${Math.max(0, issues.length - 1) * END_MINUTES} min for the last.`])
  const mergeAllowed = merge === true
  const wave = issues.filter(i => i.start === 'plan' || i.start === 'capture')
  // An issue with no file list yet never goes into orderPlan here, so it does not start the after rule.
  const known = wave.filter(hasFiles)
  const missing = wave.filter(i => !hasFiles(i)).map(i => i.n)
  const lines = [wave.length ? 'Expected wait: builds start after the slowest plan.' : 'Expected wait: none (no issue needs a plan or a build)']
  lines.push(...waitLines(orderPlan(known, { appendOnly, mergeAllowed }), known, mergeAllowed).map(x => x.line))
  lines.push(...issues.filter(i => !wave.includes(i)).map(i => `#${i.n} → starts at once`))
  if (missing.length) {
    const worst = (wave.length - 1) * (mergeAllowed ? END_MINUTES : BUILD_MINUTES)
    if (known.length) lines.push('These waits can grow: not every file list is known.')
    lines.push(`Not known yet: ${refs(missing)} (no file list yet). The order prints when all plans are ready.` +
      (wave.length > 1 ? ` If every issue waits for the one before it: about ${worst} min after the plans.` : ''))
  }
  return warn.concat(lines)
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
//   run: { repo, repo_path, base, work_dir, run_stamp, started_at, plan_base_sha, ask_early, accept_defaults, call_usd, cli_effort, charter_file,
//          contracts_file }   the constant args of the run (start, record and relaunch need it; next does not)
//   mode: 'default' | 'parallel' | 'sequential' | 'plan' (plan only: no build or bot start), append_only: [paths],
//   budget: { max_usd: number|null, max_agents: int, max_minutes: int|null },
//   merge_allowed: true when the charter lets the run merge; any other value or no key means off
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
// Returns { single, start: [{ n, kind, stop_after, base, stack_on, trial_in, sync_resolved, used, budget_share, sweep }], waits: [{ n, line }], done,
// held: [{ n, line }], order: [{ n, line }] }. state.reserve (optional) is the calls of one loop round (RESERVE_CALLS by default). order holds the order lines when every plan has returned, else [].
// With --sequential, single is true and nothing else is set: the command runs the one batch workflow.
export function nextStep(state) {
  const flows = state.flows || []
  const issues = state.issues || []
  const mode = state.mode || 'default'
  // #345: an unknown mode must not run the default schedule, which builds.
  if (!['default', 'parallel', 'sequential', 'plan'].includes(mode)) throw new Error('state.mode must be default, parallel, sequential or plan')
  if (mode === 'plan' && issues.some(i => i.start === 'review' || i.start === 'bot')) throw new Error('mode plan cannot resume an open pull request or a branch')
  if (mode === 'sequential') return { single: true, start: [], waits: [], done: false, held: [], order: [] }
  const mergeAllowed = state.merge_allowed === true
  const start = []
  const waits = []
  let order = []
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
  const pending = [] // [{ n, on, stacked }]: a build that waits for the end of another issue
  if (!barrier && plans.length && mode !== 'plan') {
    const planned = plans.filter(f => f.result && f.result.result === 'planned')
    const list = planned.map(f => ({ n: f.n, files: f.result.files }))
    const ord = orderPlan(list, { appendOnly: state.append_only || [], mergeAllowed })
    order = waitLines(ord, list, mergeAllowed)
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
    const addBot = (n, res) => add(n, 'bot', null, Object.assign({ pr: res.pr, branch: res.branch, trial_in: res.trial || null, sync_resolved: res.sync_resolved || [], overlaps: res.overlaps || null }, res.defaults_unconfirmed === true ? { defaults_unconfirmed: true } : {}, stackFor(n)))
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
        else pending.push({ n: o.n, on: o.after, stacked: false })
      } else if (o.waits_for.length) {
        // A blocked parent never runs, so it counts as ended: the issue builds from the run base with the overlaps hint.
        if (o.waits_for.every(p => blocked.has(p) || lastEnded(p))) launch(hint(o.waits_for))
        else pending.push({ n: o.n, on: o.waits_for.find(p => !blocked.has(p) && !lastEnded(p)), stacked: false })
      } else if (o.stack_on !== null) {
        if (blocked.has(o.stack_on)) { block(o, `#${o.stack_on} did not start`, blocked.get(o.stack_on)); continue }
        const pf = flowOf(flows, o.stack_on, 'build')
        if (!pf || pf.status !== 'done') { pending.push({ n: o.n, on: o.stack_on, stacked: true }); continue }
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
        // Merges off: the hint names an earlier issue that can conflict. A code conflict counts before documentation.
        launch(mergeAllowed ? {} : hint(o.conflicts.length ? o.conflicts : o.docs_shared))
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
  const realCalls = f => !!f.result && !!f.result.use && Number.isInteger(f.result.use.calls)
  // doneUse (usd, useOf, runUse.usd) keeps any recorded use. realCalls is stricter on purpose: a use whose calls is not a whole number
  // says nothing about the agents, so that flow counts its share below (a use of calls null with usd 5 counts its 5 usd and its share).
  const usedCalls = flows.filter(f => f.status === 'done' && realCalls(f)).reduce((a, f) => a + f.result.use.calls, 0)
  // A running workflow without a recorded share (or with a field that is not a number) still holds budget: it counts as one equal
  // part of the limit, or its minimum when that is more, so a missed record no longer counts as zero. This is an estimate: the real share
  // can be larger when some issues have stopped, so the command must record every share.
  const maxUsd = budget.max_usd === undefined ? null : budget.max_usd
  const maxAgents = agentsLimit(budget)
  const reserve = Number.isInteger(state.reserve) && state.reserve > 0 ? state.reserve : RESERVE_CALLS
  // #165: the time left of the run is not split between workflows: each workflow gets the whole time left. The minutes of the issue
  // that earlier workflows used (use.minutes of each result, null counts as 0) are carried in used.quest.minutes.
  const leftMinutes = minutesLeft(budget, state.started_at, state.now, 'next needs valid --started-at and --now when budget.max_minutes is set')
  const equal = equalShare(budget, issues.length)
  const shareOf = f => {
    const s = f.share || {}
    return { usd: Number.isFinite(s.usd) ? s.usd : equal.usd, agents: Number.isFinite(s.agents) ? s.agents : Math.max(equal.agents, minAgents(f, reserve)) }
  }
  const running = flows.filter(f => f.status === 'running').map(shareOf)
  const heldUsd = running.reduce((a, s) => a + money(s.usd), 0)
  // #371: a done workflow with no real use.calls (record --error, or a result with no use) counts its share, not zero. used.run keeps the real calls.
  // A done flow whose issue has a later flow of the same kind (a relaunch) is left out: the relaunch gets that share, so it would count twice.
  // A later flow of another kind (a build after a plan) has its own share, so the earlier share still counts.
  const unknown = flows.filter((f, k) => f.status === 'done' && !realCalls(f) && !flows.some((g, j) => g.n === f.n && g.kind === f.kind && j > k)).reduce((a, f) => a + shareOf(f).agents, 0)
  const heldAgents = running.reduce((a, s) => a + (s.agents || 0), 0) + unknown
  // The workflows that still need a share: these starts (held ones too) and the issues that wait for a start.
  const needing = Math.max(1, start.length + pending.length)
  const leftUsd = maxUsd === null ? null : Math.max(0, maxUsd - usedUsd - heldUsd)
  const leftAgents = Math.max(0, maxAgents - usedCalls - heldAgents)
  // #354: the minutes of the run so far, also with no time limit. The floor of minutesBetween counts full minutes only.
  const runUse = { calls: usedCalls, usd: doneUse.length ? usedUsd : null, minutes: minutesBetween(state.started_at, state.now) }
  // #371: a build or bot workflow gets at least its minimum, or it waits. The small-limit rule starts the first held entry with what is left.
  const shared = shareAgents(start, leftAgents, Math.floor(leftAgents / needing), reserve, {
    rescue: !flows.some(f => f.status === 'running') && !flows.some(f => f.kind !== 'plan'),
    maxAgents,
  })
  const held = []
  const heldFull = []
  const kept = []
  start.forEach((s, k) => {
    if (shared.shares[k] === null) { heldFull.push(s); held.push({ n: s.n, line: `#${s.n} → its ${stageName(s)} waits for agents: ${shared.lefts[k]} of ${maxAgents} are free and it needs ${minAgents(s, reserve)}`, entry: s, left: shared.lefts[k] }); return }
    s.budget_share = { usd: leftUsd === null ? null : leftUsd / needing, agents: shared.shares[k], minutes: leftMinutes }
    kept.push(s)
  })
  start.length = 0
  start.push(...kept)
  start.forEach((s, k) => {
    // The use of the earlier workflows of the same issue (each a delta, so the sum is the real count).
    s.used = { quest: useOf(doneUse.filter(f => f.n === s.n)), run: runUse }
    s.sweep = k === 0 && !flows.length
    s.trial_in = s.trial_in || null
  })

  const allDone = flows.length > 0 && flows.every(f => f.status === 'done')
  // #371: with an entry held, nothing started and nothing running, no agents come free: the batch ends with one line for each issue.
  const stuck = held.length > 0 && start.length === 0 && flows.every(f => f.status === 'done')
  if (stuck) {
    for (const h of held) {
      const s = h.entry
      const need = minAgents(s, reserve)
      const tail = s.kind === 'build' && s.stack_on && s.stack_on.pr ? ` after PR #${s.stack_on.pr} merges` : ''
      waits.push({ n: s.n, line: `#${s.n} → waits: ${h.left} of ${maxAgents} run agents are left and its ${stageName(s)} needs ${need}; ${maxAgents < need ? 'raise budget.max_agents, then run' : 'run'} /chaos:quest #${s.n} again${tail}` })
    }
    for (const p of pending) {
      waits.push({ n: p.n, line: `#${p.n} → waits: #${p.on} did not end; run /chaos:quest #${p.n} again after ${p.stacked ? `the PR of #${p.on} merges` : `#${p.on}`}` })
    }
  }
  return { single: false, start, waits, done: stuck || (allDone && start.length === 0 && pending.length === 0 && held.length === 0), held: stuck ? [] : held.map(h => ({ n: h.n, line: h.line })), order }
}

// #371: the calls of a normal run of one workflow, and the reserve of one loop round that the limit keeps back. Source: the batches of
// 21 and 22 December 2026 (docs/quest.md, "Agent, cost and time limits"). A plan has no minimum: its equal share covers it. A fixture
// check compares RESERVE_CALLS with the shipped review contract.
export const NORMAL_CALLS = { ship: 47, stage: 77, full: 97 }
export const RESERVE_CALLS = 13
// The least agents that one workflow needs: its row of NORMAL_CALLS plus the reserve. flow = { kind, stop_after }.
export function minAgents(flow, reserve = RESERVE_CALLS) {
  if (flow.kind === 'plan') return 0
  if (flow.kind === 'full') return NORMAL_CALLS.full + reserve
  if (flow.kind === 'build' && flow.stop_after === 'ship') return NORMAL_CALLS.ship + reserve
  return NORMAL_CALLS.stage + reserve
}
const stageName = s => (s.kind === 'build' ? 'build' : s.kind === 'full' ? 'workflow' : 'bot workflow')

// The agents of each start entry. Returns { shares, lefts }: a share for each entry (null: held) and the agents that were free
// when it was looked at. Order: plans, then bot and resumed, then builds, so a pull request that is open ends before new work starts.
// An entry with less free than its minimum is held; else it gets max(minimum, min(equal, left)). A share is never above what is left,
// so the shares never go above the limit. opts.rescue: when nothing can start, the first held entry starts with all that is left,
// if at least two reserves remain (a limit below the minimum would else never build).
export function shareAgents(start, left, equal, reserve = RESERVE_CALLS, opts = {}) {
  if (opts.rescue && !Number.isInteger(opts.maxAgents)) throw new Error('shareAgents: opts.rescue needs opts.maxAgents (a whole number)')
  const group = s => (s.kind === 'plan' ? 0 : s.kind === 'build' || s.kind === 'full' ? 2 : 1)
  const idx = start.map((s, k) => k).sort((a, b) => group(start[a]) - group(start[b]) || a - b)
  const shares = start.map(() => null)
  const lefts = start.map(() => 0)
  let rest = left
  for (const k of idx) {
    const need = minAgents(start[k], reserve)
    lefts[k] = rest
    if (rest < need) continue
    shares[k] = Math.max(need, Math.min(equal, rest))
    rest -= shares[k]
  }
  if (opts.rescue && shares.every(x => x === null) && start.length && left >= 2 * reserve && opts.maxAgents < minAgents(start[idx[0]], reserve)) {
    const k = idx[0]
    shares[k] = left
    rest = 0
  }
  return { shares, lefts }
}

// The budget rules that next and relaunch share.
const agentsLimit = budget => (set(budget.max_agents) ? budget.max_agents : 500)
function equalShare(budget, issueCount) {
  const parts = Math.max(1, issueCount)
  return { usd: set(budget.max_usd) ? budget.max_usd / parts : null, agents: Math.floor(agentsLimit(budget) / parts) }
}
// The sum of the use of done flows (each result holds a delta).
function useOf(done) {
  return {
    calls: done.reduce((a, f) => a + (f.result.use.calls || 0), 0),
    usd: done.length ? done.reduce((a, f) => a + money(f.result.use.usd), 0) : null,
    minutes: done.reduce((a, f) => a + (Number.isInteger(f.result.use.minutes) ? f.result.use.minutes : 0), 0),
  }
}
// The whole minutes of the run that are left, or null with no limit.
function minutesLeft(budget, startedAt, now, error) {
  if (!set(budget.max_minutes)) return null
  const gone = minutesBetween(startedAt, now)
  if (gone === null) throw new Error(error)
  return Math.max(0, budget.max_minutes - gone)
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
  // A missing or wrong flag must not read as "not external": that would accept defaults for untrusted issue text.
  if (run.accept_defaults === true && typeof issue.external !== 'boolean') throw new Error(`#${entry.n}: external must be true or false in the state file`)
  const external = issue.external === true
  const branches = (state.issues || []).filter(i => i.n !== entry.n).map(i => i.branch)
    .concat(flows.filter(f => f.n !== entry.n && f.result).map(f => f.result.branch))
  return {
    version: 2,
    repo: run.repo, repo_path: run.repo_path, base: run.base,
    work_dir: run.work_dir,
    run_stamp: issue.run_stamp || run.run_stamp,
    // #376: the text of the lock (the run-1 stamp). A relaunch has a new run_stamp but keeps this value.
    lock_stamp: run.run_stamp,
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
    cli_effort: ['low', 'medium', 'high', 'xhigh', 'max'].includes(run.cli_effort) ? run.cli_effort : null,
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
  if (!Array.isArray(state.issues) || !state.issues.every(i => i && isNum(i.n))) throw new Error('state.issues needs a positive whole number n in each entry')
  if (!Array.isArray(state.flows)) state.flows = []
  if (!state.flows.every(f => f && isNum(f.n) && KINDS.includes(f.kind))) throw new Error('each entry of state.flows needs a whole number n and a known kind')
  const stamps = [run.run_stamp].concat(state.issues.map(i => i.run_stamp).filter(x => x !== undefined))
  if (!stamps.every(s => typeof s === 'string' && STAMP_RE.test(s))) throw new Error('run_stamp must look like 20260101T0900')
  return state
}

const saveState = (file, state) => writeAtomic(resolve(file), JSON.stringify(state, null, 1) + '\n')

// The state with the keys that next needs: budget and append_only come from the charter when the file has none.
// contracts: the contracts file. Unless the mode is sequential (no shares), it is checked here and gives the reserve of one loop round.
function scheduleState(state, charterRaw, times, contracts) {
  const c = load().resolveCharter(charterRaw).charter
  let reserve
  if (state.mode !== 'sequential') {
    const { roundMix, mixCalls } = load()
    const rv = checkContracts(contracts).contracts.review
    reserve = mixCalls(roundMix(Math.max(rv.council.plan.length, rv.council.build.length) + c.review.extra_angles.length, rv.panel.max_in_loop))
  }
  return Object.assign({}, state, reserve === undefined ? {} : { reserve }, {
    budget: state.budget === undefined ? { max_usd: c.budget.max_usd, max_agents: c.budget.max_agents, max_minutes: c.budget.max_minutes } : state.budget,
    append_only: state.append_only === undefined ? c.batch.append_only : state.append_only,
    started_at: state.run.started_at,
    now: times.now,
  })
}

// The one check of the contracts file: start, relaunch and launch use it. Returns what resolveContracts returns, or throws one line.
function checkContracts(contracts) {
  const rc = load().resolveContracts(contracts)
  if (rc.errors.length) throw new Error(`the contracts file is not valid: ${rc.errors[0]}`)
  return rc
}

function runFiles(state) {
  return { charter: readJson(resolve(state.run.charter_file), 'run.charter_file'), contracts: readJson(resolve(state.run.contracts_file), 'run.contracts_file') }
}

// Check the args, write the launchers and the stack files, add the running flows and save the state.
function launch(file, state, entries, { charter, contracts }, launchDir) {
  const { schedArgsError } = load()
  checkContracts(contracts)
  const all = entries.map(entry => ({ entry, args: buildArgs(state, entry, charter, contracts, PLUGIN_ROOT) }))
  for (const { entry, args } of all) {
    const e = schedArgsError(args)
    if (e) throw new Error(`#${entry.n}: ${e}`)
    // stack.json goes into the issue folder: check it before any write.
    if (entry.kind === 'build' && args.issues[0].stack_on) checkOwn(join(state.run.work_dir, `issue-${entry.n}`), 'the issue folder', 'dir')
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

function startCmd(file, { launchDir, now, planOnly }) {
  const state = openState(file, { files: true })
  if (planOnly && state.mode !== 'plan') throw new Error('--plan-only needs a state file with mode plan')
  const open = state.issues.find(i => { const f = lastFlow(state, i.n); return isEarly(f) && f.closed !== true })
  if (open) throw new Error(`#${open.n} has early questions: run relaunch, or record --closed`)
  const files = runFiles(state)
  const step = nextStep(scheduleState(state, files.charter, { now }, files.contracts))
  if (planOnly && step.start.some(s => s.kind !== 'plan' || s.stop_after !== 'plan')) throw new Error('--plan-only got a build entry: nothing more started')
  const start = step.single ? [] : launch(file, state, step.start, files, launchDir)
  return { single: step.single, start, waits: step.waits, done: step.done, held: step.held, order: step.order }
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
    checkOwn(path, '--output', 'file')
    if (state.flows.some(f => f.output !== undefined && real(f.output) === real(path))) throw new Error('--output is a file that another flow already names')
    let data = readJson(path, '--output')
    if (data && data.result && typeof data.result === 'object') data = data.result
    if (!data || typeof data !== 'object') throw new Error('--output holds no workflow result')
    if (!data.error) {
      const q = (Array.isArray(data.quests) ? data.quests : []).find(x => x && x.n === n)
      if (!q) throw new Error(`--output holds no quest #${n}`)
      if (q.result === 'planned' && flow.kind !== 'plan') throw new Error(`--output is a plan result, and the running flow of #${n} is ${flow.kind}`)
      result = Object.fromEntries(RESULT_KEYS.filter(k => q[k] !== undefined).map(k => [k, q[k]]))
    } else result = { result: 'error', use: { calls: 0, usd: null, minutes: 0 } } // quest.js returns a top-level error only for bad args, before its first agent call (the harness checks that: no agent call after each such error)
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
  const sched = scheduleState(state, files.charter, { now }, files.contracts)
  const first = state.flows.find(f => f.n === n)
  const use = (first.result && first.result.use) || {}
  const done = state.flows.filter(f => f.status === 'done' && f.result && f.result.use)
  const run = useOf(done)
  const budget = sched.budget || {}
  const share = first.share || equalShare(budget, state.issues.length)
  const minutes = minutesLeft(budget, state.run.started_at, now, 'relaunch needs a valid run.started_at when budget.max_minutes is set')
  issue.run_stamp = runStamp
  issue.started_at = startedAt
  const parallel = state.mode === 'parallel'
  const entry = {
    n, kind: parallel ? 'full' : 'plan', stop_after: parallel ? null : 'plan', trial_in: null, sweep: false,
    used: { quest: useOf(done.filter(f => f.n === n)), run: { calls: run.calls, usd: run.usd, minutes: minutesBetween(state.run.started_at, now) } },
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
      const merge = argv.includes('--merge-allowed') ? flagValue(argv, '--merge-allowed') : 'false'
      if (merge !== 'true' && merge !== 'false') throw new Error('--merge-allowed must be true or false')
      for (const o of orderPlan(issues, { appendOnly, mode, mergeAllowed: merge === 'true' })) console.log(JSON.stringify(o))
      return 0
    }
    if (cmd === 'waits') {
      const raw = flagValue(argv, '--state')
      if (raw === undefined) throw new Error('waits needs --state <file>')
      for (const line of expectedWait(readJson(raw, '--state'))) console.log(line)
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
      if (cmd === 'start') out = startCmd(file, { launchDir: need('--launch-dir'), now: need('--now'), planOnly: argv.includes('--plan-only') })
      else if (cmd === 'record') out = recordCmd(file, issueN(), { output: flag('--output'), error: argv.includes('--error'), closed: argv.includes('--closed') })
      else out = relaunchCmd(file, issueN(), { runStamp: need('--run-stamp'), startedAt: need('--started-at'), now: need('--now'), planSha: need('--plan-sha'), answers: need('--answers'), launchDir: need('--launch-dir') })
      console.log(JSON.stringify(out))
      return 0
    }
    throw new Error('usage: quest_batch.mjs order --files <json> [--append-only <list>] [--mode <mode>] [--merge-allowed true|false] | waits --state <file> | next --state <file> [--started-at <iso>] [--now <iso>] [--plan-only] | start --state <file> --launch-dir <dir> --now <iso> [--plan-only] | record --state <file> --n <n> (--output <file> | --error | --closed) | relaunch --state <file> --n <n> --run-stamp <stamp> --started-at <iso> --now <iso> --plan-sha <hex> --answers defaults|none --launch-dir <dir>')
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
