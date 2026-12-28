#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos: test for src/workflows/quest_batch.mjs (#171)
#
# The batch schedule of /chaos:quest as pure functions: which issue is the parent of which, and which
# workflows start after each result. A replay of a 3-issue batch with fixed workflow results checks the
# start order. #346: start, record, relaunch and quest_issue.mjs on made-up data in temporary folders.
# Needs node and python3.
# ============================================================================
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
command -v node >/dev/null 2>&1 || { echo "ERROR: node is needed for the batch fixture"; exit 1; }
node --input-type=module - "$ROOT/src/workflows/quest_batch.mjs" <<'JS'
import { pathToFileURL } from 'node:url'
import { spawnSync } from 'node:child_process'
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, realpathSync, renameSync, rmSync, statSync, symlinkSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, dirname } from 'node:path'
const path = process.argv[2]
const { orderPlan, nextStep, parentGreen, minAgents, shareAgents, RESERVE_CALLS } = await import(pathToFileURL(path).href)
let fails = 0
let n = 0
const check = (name, cond, extra) => { n++; if (!cond) { fails++; console.log(`FAIL ${name}${extra === undefined ? '' : `: ${JSON.stringify(extra).slice(0, 400)}`}`) } }
const ord = (files, o) => orderPlan(files.map((f, i) => ({ n: i + 1, files: f })), o)
const stacks = r => JSON.stringify(r.map(x => x.stack_on))

// ---- order ----
check('order: [[a],[b],[a]] -> null, null, 1', stacks(ord([['a.js'], ['b.js'], ['a.js']])) === '[null,null,1]')
check('order: [[x],[x,y],[y]] -> null, 1, 2', stacks(ord([['x'], ['x', 'y'], ['y']])) === '[null,1,2]')
{
  const r = ord([['a.js'], ['b.js'], ['a.js', 'b.js']], { mergeAllowed: true })
  check('order, merges on: #3 shares with two unrelated parents: not stacked, waits for #1 and #2', r[2].stack_on === null && JSON.stringify(r[2].waits_for) === '[1,2]', r)
  const r2 = ord([['x'], ['y'], ['x', 'y']], { mergeAllowed: true })
  check('order, merges on: [[x],[y],[x,y]] -> #3 waits for #1 and #2', JSON.stringify(r2[2].waits_for) === '[1,2]' && r2[2].stack_on === null)
}
check('order: a CHANGELOG-only share -> no parent', ord([['CHANGELOG.md', 'a.js'], ['CHANGELOG.md', 'b.js']])[1].parents.length === 0)
check('order: a charter append_only path -> no parent', ord([['data/log.csv'], ['data/log.csv']], { appendOnly: ['data/log.csv'] })[1].parents.length === 0 && ord([['data/log.csv'], ['data/log.csv']])[1].stack_on === 1)
{
  const r = ord([['a.js'], [], ['b.js']], { mergeAllowed: true })
  check('order, merges on: a file-less plan -> order #1, #3, #2, each after the one before, no stack', JSON.stringify(r.map(x => x.n)) === '[1,3,2]' && JSON.stringify(r.map(x => x.after)) === '[null,1,3]' && r.every(x => x.stack_on === null), r)
}
check('order: --parallel -> nothing stacked', ord([['a.js'], ['a.js']], { mode: 'parallel' }).every(x => x.stack_on === null && x.after === null))
{
  // a parent that is an ancestor of another parent is dropped
  const r = ord([['a.js'], ['a.js', 'b.js'], ['b.js', 'a.js']])
  check('order: parents 1 and 2 where 2 stacks on 1 -> #3 stacks on 2', stacks(r) === '[null,1,2]', r)
}
// the CLI prints one JSON line for each issue
{
  const r = spawnSync('node', [path, 'order', '--files', '[["a.js"],["b.js"],["a.js"]]'], { encoding: 'utf8' })
  const lines = r.stdout.trim().split('\n').map(l => JSON.parse(l))
  check('order CLI: three lines, #3 stacks on #1', r.status === 0 && lines.length === 3 && lines[2].stack_on === 1, r.stdout)
  const bad = spawnSync('node', [path, 'order', '--files', 'nope'], { encoding: 'utf8' })
  check('order CLI: bad input -> exit 2, one line on stderr', bad.status === 2 && bad.stderr.trim().split('\n').length === 1, bad)
}

// ---- next ----
const H = c => c.repeat(40)
const planned = (n, files, ids = [n * 10]) => ({ n, result: 'planned', files, plan_comment_ids: ids, use: { calls: 10, usd: 1 } })
const shipped = (n, o) => Object.assign({ n, result: 'shipped', pr: 100 + n, branch: `b${n}`, head: H('1'), round_limit: false, trial: { status: 'skipped', skipped: true, head: H('1'), skip_reason: 'no-checks', flaky: 0, line_ok: true }, use: { calls: 30, usd: 3 } }, o)
const st = (issues, flows, o) => Object.assign({ mode: 'default', append_only: [], budget: { max_usd: 30, max_agents: 500 }, issues, flows }, o)
const kinds = r => JSON.stringify(r.start.map(s => `${s.n}:${s.kind}:${s.stop_after}`))
const issues3 = [{ n: 1, start: 'plan' }, { n: 2, start: 'plan' }, { n: 3, start: 'plan' }]
{
  const r = nextStep(st(issues3, []))
  check('next: first call -> three plan workflows, no build', kinds(r) === '["1:plan:plan","2:plan:plan","3:plan:plan"]', r.start)
  check('next: only the first workflow sweeps; the shares add up to the limit', r.start.filter(s => s.sweep).length === 1 && r.start.reduce((a, s) => a + s.budget_share.usd, 0) <= 30 + 1e-9, r.start.map(s => s.budget_share))
}
{
  const r = nextStep(st([{ n: 1, start: 'bot' }, { n: 2, start: 'plan' }, { n: 3, start: 'plan' }], []))
  check('next: [open PR, new, new] -> the open PR starts at once with stop_after null, the plans start too', kinds(r) === '["1:resumed:null","2:plan:plan","3:plan:plan"]', r.start)
  const flows = [{ n: 1, kind: 'resumed', status: 'running' }, { n: 2, kind: 'plan', status: 'done', result: planned(2, ['a.js']) }, { n: 3, kind: 'plan', status: 'running' }]
  const mid = nextStep(st([{ n: 1, start: 'bot' }, { n: 2, start: 'plan' }, { n: 3, start: 'plan' }], flows))
  check('next: no build starts while a plan workflow runs', mid.start.length === 0 && mid.done === false, mid)
  const r2 = nextStep(st([{ n: 1, start: 'review' }, { n: 2, start: 'plan' }], []))
  check('next: [branch with no PR, new] -> the branch-only issue starts at once', kinds(r2) === '["1:resumed:null","2:plan:plan"]', r2.start)
}
{
  // a/b/a: #1 and #2 have no parent, #3 stacks on #1
  const flows = [1, 2, 3].map((k, i) => ({ n: k, kind: 'plan', status: 'done', result: planned(k, [['a.js'], ['b.js'], ['a.js']][i]) }))
  const r = nextStep(st(issues3, flows))
  check('next: after the last plan, every no-parent issue starts at once; the parent builds with stop_after ship, the child waits', kinds(r) === '["1:build:ship","2:build:null"]', r.start)
  check('next: the build carries the plan comment ids', JSON.stringify(r.start[0].plan_comment_ids) === '[10]', r.start[0])
  // the parent ships and is green
  const f2 = flows.concat([{ n: 1, kind: 'build', status: 'done', result: shipped(1) }, { n: 2, kind: 'build', status: 'running' }])
  const g = nextStep(st(issues3, f2))
  check('next: the child starts on a shipped, green parent, with the parent branch and the parent again from bot', kinds(g) === '["3:build:null","1:bot:null"]' && g.start[0].base === 'b1' && g.start[0].stack_on.pr === 101 && g.start[0].stack_on.shared[0] === 'a.js' && g.start[1].pr === 101 && g.start[1].trial_in.status === 'skipped', g.start)
  // #319: the bot workflow of a shipped parent carries the protected files that its build resolved, at both start places.
  const GATE = '.github/workflows/gate.yml'
  const gs = nextStep(st(issues3, f2.slice(0, 3).concat([{ n: 1, kind: 'build', status: 'done', result: shipped(1, { sync_resolved: [GATE] }) }, { n: 2, kind: 'build', status: 'running' }])))
  check('next: the parent bot workflow of a stacked child carries sync_resolved; an older result gives []', JSON.stringify(gs.start[1].sync_resolved) === JSON.stringify([GATE]) && JSON.stringify(g.start[1].sync_resolved) === '[]' && JSON.stringify(g.start[0].sync_resolved) === '[]', [gs.start, g.start])
  const one = nextStep(st([{ n: 1, start: 'plan' }], [{ n: 1, kind: 'plan', status: 'done', result: planned(1, ['a.js']) }, { n: 1, kind: 'build', status: 'done', result: shipped(1, { sync_resolved: [GATE] }) }]))
  const old = nextStep(st([{ n: 1, start: 'plan' }], [{ n: 1, kind: 'plan', status: 'done', result: planned(1, ['a.js']) }, { n: 1, kind: 'build', status: 'done', result: shipped(1) }]))
  check('next: a shipped issue that no child needs goes to bot with its sync_resolved, or []', kinds(one) === '["1:bot:null"]' && JSON.stringify(one.start[0].sync_resolved) === JSON.stringify([GATE]) && JSON.stringify(old.start[0].sync_resolved) === '[]', [one.start, old.start])
  // #314: the bot entry carries defaults_unconfirmed only when the build result holds it, at both start places.
  const du = nextStep(st(issues3, f2.slice(0, 3).concat([{ n: 1, kind: 'build', status: 'done', result: shipped(1, { defaults_unconfirmed: true }) }, { n: 2, kind: 'build', status: 'running' }])))
  const du1 = nextStep(st([{ n: 1, start: 'plan' }], [{ n: 1, kind: 'plan', status: 'done', result: planned(1, ['a.js']) }, { n: 1, kind: 'build', status: 'done', result: shipped(1, { defaults_unconfirmed: true }) }]))
  check('next: a shipped result with defaults_unconfirmed gives a bot entry with the key; without it, no key', du.start[1].defaults_unconfirmed === true && du1.start[0].defaults_unconfirmed === true && !('defaults_unconfirmed' in g.start[1]) && !('defaults_unconfirmed' in one.start[0]), [du.start, du1.start])
  // a parent that stopped
  const stopped = f2.slice(0, 3).concat([{ n: 1, kind: 'build', status: 'done', result: { n: 1, result: 'build-failed', use: { calls: 5, usd: 1 } } }, { n: 2, kind: 'build', status: 'running' }])
  const w = nextStep(st(issues3, stopped))
  check('next: a parent stopped before green -> the child does not start, one waits line', w.start.length === 0 && w.waits.length === 1 && /^#3 → waits: #1 stopped before a green build; run \/chaos:quest #3 again after #1 is fixed$/.test(w.waits[0].line), w)
  const rl = f2.slice(0, 3).concat([{ n: 1, kind: 'build', status: 'done', result: shipped(1, { round_limit: true }) }])
  const w2 = nextStep(st(issues3, rl))
  check('next: a parent shipped with round_limit true -> the child waits; the parent gets no bot workflow', w2.waits.length === 1 && !w2.start.some(s => s.kind === 'bot'), w2)
  const fail = f2.slice(0, 3).concat([{ n: 1, kind: 'build', status: 'done', result: shipped(1, { trial: { status: 'fail', skipped: false, head: H('1'), skip_reason: null, flaky: 0, line_ok: true } }) }])
  check('next: a parent whose trial failed is not green', nextStep(st(issues3, fail)).waits.length === 1)
  const pass = f2.slice(0, 3).concat([{ n: 1, kind: 'build', status: 'done', result: shipped(1, { trial: { status: 'pass', skipped: false, head: H('1'), skip_reason: null, flaky: 0, line_ok: true } }) }])
  check('next: a parent whose trial passed on the shipped head is green', nextStep(st(issues3, pass)).start.some(s => s.n === 3 && s.kind === 'build'))
  check('parentGreen: skipped with no-user-paths counts, skipped with another reason does not', parentGreen(shipped(1, { trial: { status: 'skipped', skip_reason: 'no-user-paths' } })) && !parentGreen(shipped(1, { trial: { status: 'skipped', skip_reason: 'x' } })))
  // done
  const all = f2.concat([]).map(f => Object.assign({}, f, { status: 'done', result: f.result || { n: f.n, result: 'handed-over', use: { calls: 1, usd: 0 } } }))
  all.push({ n: 3, kind: 'build', status: 'done', result: { n: 3, result: 'handed-over', use: { calls: 1, usd: 0 } } })
  all.push({ n: 1, kind: 'bot', status: 'done', result: { n: 1, result: 'handed-over', use: { calls: 1, usd: 0 } } })
  check('next: every workflow done and nothing to start -> done', nextStep(st(issues3, all)).done === true, nextStep(st(issues3, all)))
  // the use of earlier workflows of one issue is carried
  const used = nextStep(st(issues3, f2)).start.find(s => s.n === 1 && s.kind === 'bot')
  check('next: used.quest of the parent bot workflow = plan use + build use', used.used.quest.calls === 40 && used.used.quest.usd === 4, used.used)
}
{
  // two unrelated parents: not stacked, waits for the last workflow of both
  const flows = [1, 2, 3].map((k, i) => ({ n: k, kind: 'plan', status: 'done', result: planned(k, [['a.js'], ['b.js'], ['a.js', 'b.js']][i]) }))
  const r = nextStep(st(issues3, flows, { merge_allowed: true }))
  check('next, merges on: #3 waits for #1 and #2 while they build', kinds(r) === '["1:build:null","2:build:null"]', r.start)
  const f2 = flows.concat([{ n: 1, kind: 'build', status: 'done', result: { n: 1, result: 'handed-over', use: { calls: 1, usd: 0 } } }, { n: 2, kind: 'build', status: 'running' }])
  check('next, merges on: #3 still waits while #2 runs', nextStep(st(issues3, f2, { merge_allowed: true })).start.length === 0)
  const f3 = flows.concat([{ n: 1, kind: 'build', status: 'done', result: { n: 1, result: 'handed-over', use: { calls: 1, usd: 0 } } }, { n: 2, kind: 'build', status: 'done', result: { n: 2, result: 'handed-over', use: { calls: 1, usd: 0 } } }])
  const g = nextStep(st(issues3, f3, { merge_allowed: true }))
  check('next, merges on: #3 starts from the run base with the overlaps hint after both end', kinds(g) === '["3:build:null"]' && g.start[0].base === null && g.start[0].overlaps === 2 && g.start[0].stack_on === null, g.start)
}
{
  // a plan that stopped in the plan wave ends there and nobody waits for it
  const flows = [{ n: 1, kind: 'plan', status: 'done', result: { n: 1, result: 'needs-answers', use: { calls: 5, usd: 1 } } }, { n: 2, kind: 'plan', status: 'done', result: planned(2, ['a.js']) }, { n: 3, kind: 'plan', status: 'done', result: planned(3, ['b.js']) }]
  check('next: a stopped plan is left out; the others build at once', kinds(nextStep(st(issues3, flows))) === '["2:build:null","3:build:null"]')
  const nofiles = [1, 2, 3].map((k, i) => ({ n: k, kind: 'plan', status: 'done', result: planned(k, [['a.js'], [], ['b.js']][i]) }))
  const r = nextStep(st(issues3, nofiles, { merge_allowed: true }))
  check('next, merges on: a plan with no file list -> one build at a time, in the old order', kinds(r) === '["1:build:null"]', r.start)
}
{
  // a running workflow with no recorded share still holds budget; done is false while a bot workflow is due or a plan relaunch runs
  const flows = [{ n: 1, kind: 'plan', status: 'done', result: planned(1, ['a.js']) }, { n: 2, kind: 'plan', status: 'done', result: planned(2, ['b.js']) }, { n: 3, kind: 'plan', status: 'done', result: planned(3, ['c.js']) },
    { n: 1, kind: 'build', status: 'running' }]
  const r = nextStep(st(issues3, flows, { budget: { max_usd: 30, max_agents: 500 } }))
  const held = 30 / 3
  const sum = r.start.reduce((a, s) => a + s.budget_share.usd, 0)
  const ag = r.start.reduce((a, s) => a + s.budget_share.agents, 0)
  check('limits: a running workflow with no share holds an equal part of the limit', r.start.length === 2 && sum + 3 + held <= 30 + 1e-9 && ag + 3 * 10 + Math.floor(500 / 3) <= 500, r.start.map(s => s.budget_share))
  for (const [label, share] of [['an empty share', {}], ['a share with usd null', { usd: null, agents: 160 }], ['a share with usd as text', { usd: '10', agents: 160 }]]) {
    const fl = flows.slice(0, 3).concat([{ n: 1, kind: 'build', status: 'running', share }])
    const x = nextStep(st(issues3, fl, { budget: { max_usd: 30, max_agents: 500 } }))
    const u = x.start.reduce((a, s) => a + s.budget_share.usd, 0)
    check('limits: ' + label + ' holds budget', x.start.length === 2 && u + 3 + held <= 30 + 1e-9, x.start.map(s => s.budget_share))
  }
  const due = ['a.js', 'b.js', 'c.js'].map((f, i) => ({ n: i + 1, kind: 'plan', status: 'done', result: planned(i + 1, [f]) }))
    .concat([1, 2, 3].map(k => ({ n: k, kind: 'build', status: 'done', result: k === 1 ? shipped(1) : { n: k, result: 'handed-over', use: { calls: 1, usd: 0 } } })))
  const dr = nextStep(st(issues3, due))
  check('next: done is false while the bot workflow of a shipped build is due', dr.done === false && dr.start.some(s => s.n === 1 && s.kind === 'bot'), dr)
  const rel = due.concat([{ n: 2, kind: 'plan', status: 'running' }])
  check('next: done is false while a plan relaunch runs', nextStep(st(issues3, rel)).done === false)
}
{
  const p = nextStep(st(issues3, [], { mode: 'parallel' }))
  check('next: --parallel -> one full workflow for each issue at once, no barrier', kinds(p) === '["1:full:null","2:full:null","3:full:null"]', p.start)
  const s = nextStep(st(issues3, [], { mode: 'sequential' }))
  check('next: --sequential -> the single batch workflow', s.single === true && s.start.length === 0)
}
{
  // limits across workflows: the shares of the running workflows never go above max_usd
  const flows = [{ n: 1, kind: 'plan', status: 'done', result: planned(1, ['a.js']), share: { usd: 10, agents: 160 } }, { n: 2, kind: 'plan', status: 'done', result: planned(2, ['b.js']), share: { usd: 10, agents: 160 } }, { n: 3, kind: 'plan', status: 'done', result: planned(3, ['c.js']), share: { usd: 10, agents: 160 } }]
  const r = nextStep(st(issues3, flows))
  const sum = r.start.reduce((a, s) => a + s.budget_share.usd, 0)
  check('limits: the shares of the new workflows plus the use of the done ones stay within max_usd', sum + 3 * 1 <= 30 + 1e-9 && r.start.length === 3, [sum, r.start.map(s => s.budget_share)])
  const run = flows.map(f => Object.assign({}, f, { status: 'running', result: null }))
  const none = nextStep(st(issues3, run))
  check('limits: nothing starts while the plans run', none.start.length === 0)
  const nolimit = nextStep(st(issues3, [], { budget: { max_usd: null, max_agents: 90 } }))
  check('limits: no max_usd -> usd null, agents shared', nolimit.start.every(s => s.budget_share.usd === null && s.budget_share.agents === 30), nolimit.start[0].budget_share)
}
{
  // a chain whose first parent is not green: every issue below it gets a waits line and the batch ends
  const pl = files => files.map((f, i) => ({ n: i + 1, kind: 'plan', status: 'done', result: planned(i + 1, f) }))
  const chain = pl([['x'], ['x', 'y'], ['y']])
  const failed = chain.concat([{ n: 1, kind: 'build', status: 'done', result: { n: 1, result: 'build-failed', use: { calls: 5, usd: 1 } } }])
  const r = nextStep(st(issues3, failed))
  check('next: chain [[x],[x,y],[y]] with #1 failed -> waits lines for #2 and #3, done true', r.start.length === 0 && r.waits.map(w => w.n).join() === '2,3' && r.done === true, r)
  const rl = nextStep(st(issues3, chain.concat([{ n: 1, kind: 'build', status: 'done', result: shipped(1, { round_limit: true }) }])))
  check('next: chain with #1 at round_limit -> two waits lines, done true', rl.waits.length === 2 && rl.done === true, rl)
  // waits_for: a blocked parent counts as ended
  const four = [{ n: 1, start: 'plan' }, { n: 2, start: 'plan' }, { n: 3, start: 'plan' }, { n: 4, start: 'plan' }]
  const wf = pl([['a'], ['a', 'b'], ['c'], ['b', 'c']]).concat([
    { n: 1, kind: 'build', status: 'done', result: { n: 1, result: 'build-failed', use: { calls: 1, usd: 0 } } },
    { n: 3, kind: 'build', status: 'done', result: { n: 3, result: 'handed-over', use: { calls: 1, usd: 0 } } }])
  const w = nextStep(st(four, wf, { merge_allowed: true }))
  check('next: #4 waits for blocked #2 and ended #3 -> it builds from the run base with the overlaps hint', kinds(w) === '["4:build:null"]' && w.start[0].base === null && w.start[0].overlaps === 3 && w.waits.map(x => x.n).join() === '2', w)
  // an issue shipped but its bot workflow has not started: a waiting issue does not start in the same call
  const sh = pl([['a', 'c'], ['b'], ['c'], ['a', 'b']])
  const f = sh.concat([{ n: 1, kind: 'build', status: 'done', result: shipped(1) }, { n: 2, kind: 'build', status: 'done', result: { n: 2, result: 'handed-over', use: { calls: 1, usd: 0 } } }])
  const g = nextStep(st(four, f, { merge_allowed: true }))
  check('next: #4 does not start in the call that starts the bot workflow of #1', g.start.some(s => s.n === 1 && s.kind === 'bot') && !g.start.some(s => s.n === 4), g.start)
  const f2 = f.concat([{ n: 1, kind: 'bot', status: 'running' }])
  check('next: #4 still waits while the bot workflow of #1 runs', !nextStep(st(four, f2, { merge_allowed: true })).start.some(s => s.n === 4))
  const f3 = f.concat([{ n: 1, kind: 'bot', status: 'done', result: { n: 1, result: 'merged', use: { calls: 1, usd: 0 } } }])
  const g3 = nextStep(st(four, f3, { merge_allowed: true }))
  check('next: #4 starts after the bot workflow of #1 is done, with fetch_base true', g3.start.some(s => s.n === 4 && s.fetch_base === true), g3.start)
  // a relaunched plan: the build gets the plan ids of the last planned flow
  const rel = [{ n: 1, kind: 'plan', status: 'done', result: { n: 1, result: 'needs-answers', use: { calls: 1, usd: 0 } } }, { n: 1, kind: 'plan', status: 'done', result: planned(1, ['a.js'], [77]) }]
  const rr = nextStep(st([{ n: 1, start: 'plan' }], rel))
  check('next: needs-answers plan, then a planned plan with id 77 -> build with plan_comment_ids [77]', JSON.stringify(rr.start[0] && rr.start[0].plan_comment_ids) === '[77]', rr.start)
  // a stacked parent keeps its own stack in its bot workflow
  const ch2 = chain.concat([{ n: 1, kind: 'build', status: 'done', result: shipped(1) }, { n: 1, kind: 'bot', status: 'done', result: { n: 1, result: 'handed-over', use: { calls: 1, usd: 0 } } }, { n: 2, kind: 'build', status: 'done', result: shipped(2) }])
  const b2 = nextStep(st(issues3, ch2)).start.find(s => s.n === 2 && s.kind === 'bot')
  check('next: the bot workflow of a stacked parent carries stack_on #1 and its base', b2 && b2.stack_on && b2.stack_on.n === 1 && b2.base === 'b1', b2)
  // two children on one parent: both build at once, and the bot workflow of the parent starts only once
  const two = pl([['a', 'b'], ['a'], ['b']]).concat([{ n: 1, kind: 'build', status: 'done', result: shipped(1) }])
  const t2 = nextStep(st(issues3, two))
  const tk = t2.start.map(s => `${s.n}:${s.kind}`).sort().join()
  const tsum = t2.start.reduce((a, s) => a + s.budget_share.usd, 0) + 3 * 1
  check('next: [[a,b],[a],[b]] with #1 shipped -> 2:build, 3:build and one 1:bot, both children stacked on #1', tk === '1:bot,2:build,3:build' && t2.start.filter(s => s.n === 1 && s.kind === 'bot').length === 1 && t2.start.filter(s => s.kind === 'build').every(s => s.stack_on && s.stack_on.n === 1) && tsum <= 30 + 1e-9, t2.start)
  // a shared path that is not a safe path is left out of the stack list; the charter append-only list is used
  const odd = pl([['app/[id]/page.tsx', 'a.js'], ['app/[id]/page.tsx', 'a.js', 'docs/log.md']])
  const oddOk = odd.concat([{ n: 1, kind: 'build', status: 'done', result: shipped(1) }])
  const og = nextStep(st([{ n: 1, start: 'plan' }, { n: 2, start: 'plan' }], oddOk, { append_only: ['docs/log.md'] }))
  const sh2 = og.start.find(s => s.n === 2).stack_on.shared
  check('next: shared list leaves out an unsafe path', JSON.stringify(sh2) === '["a.js"]', sh2)
}
{
  // the CLI runs through a symlink
  const dir = mkdtempSync(join(tmpdir(), 'qb-'))
  const link = join(dir, 'quest_batch.mjs')
  symlinkSync(path, link)
  symlinkSync(dirname(path) + '/quest.js', join(dir, 'quest.js'))
  const r = spawnSync('node', [link, 'order', '--files', '[["a.js"],["a.js"]]'], { encoding: 'utf8' })
  check('order CLI: through a symlink still prints the schedule', r.status === 0 && r.stdout.trim().split('\n').length === 2, r)
  rmSync(dir, { recursive: true, force: true })
}
{
  // running workflows hold a share: the new shares plus the held share plus the use stay within the limits
  const done = [1, 2].map(k => ({ n: k, kind: 'plan', status: 'done', result: planned(k, [k === 1 ? 'a.js' : 'b.js']) }))
  const run = { n: 3, kind: 'resumed', status: 'running', share: { usd: 20, agents: 300 } }
  const r = nextStep(st([{ n: 1, start: 'plan' }, { n: 2, start: 'plan' }, { n: 3, start: 'bot' }], done.concat([run])))
  const usd = r.start.reduce((a, s) => a + s.budget_share.usd, 0) + 20 + 2 * 1
  const ag = r.start.reduce((a, s) => a + s.budget_share.agents, 0) + 300 + 2 * 10
  check('limits: new shares + held share + use stay within max_usd and max_agents', r.start.length === 2 && usd <= 30 + 1e-9 && ag <= 500, [usd, ag, r.start.map(s => s.budget_share)])
}
{
  const bad = spawnSync('node', [path, 'next'], { encoding: 'utf8' })
  check('next CLI: no --state -> exit 2', bad.status === 2)
}
{
  // #165: the run time left, and the minutes of the issue that earlier workflows used
  const one = [{ n: 1, start: 'plan' }]
  const t0 = nextStep(st(one, [], { budget: { max_usd: 30, max_agents: 500, max_minutes: 240 }, started_at: '2026-01-01T09:00:00Z', now: '2026-01-01T10:10:00Z' }))
  check('#165 next minutes: max_minutes 240, started-at 09:00, now 10:10 -> budget_share.minutes 170', t0.start[0].budget_share.minutes === 170, t0.start)
  const t1 = nextStep(st(one, [], { started_at: '2026-01-01T09:00:00Z', now: '2026-01-01T10:10:00Z' }))
  check('#165 next minutes null: max_minutes null -> budget_share.minutes null', t1.start[0].budget_share.minutes === null, t1.start)
  const r1 = nextStep(st(one, [], { started_at: '2026-01-01T09:00:00Z', now: '2026-01-01T10:10:40Z' }))
  check('#354 next: 09:00:00 to 10:10:40 with no limit -> used.run.minutes 70 (the floor)', r1.start[0].used.run.minutes === 70, r1.start)
  const r2 = nextStep(st(one, [], { started_at: '2026-01-01T09:00:00Z', now: 'bad' }))
  check('#354 next: a bad time with no limit -> used.run.minutes null', r2.start[0].used.run.minutes === null, r2.start)
  const t2 = nextStep(st(one, [], { budget: { max_usd: 30, max_agents: 500, max_minutes: 60 }, started_at: '2026-01-01T09:00:00Z', now: '2026-01-01T11:00:00Z' }))
  check('#165 next minutes: the time left is at least 0', t2.start[0].budget_share.minutes === 0, t2.start)
  const pf = [{ n: 1, kind: 'plan', status: 'done', result: Object.assign(planned(1, ['a.js']), { use: { calls: 10, usd: 1, minutes: 25 } }) }]
  const b1 = nextStep(st(one, pf, { budget: { max_usd: 30, max_agents: 500, max_minutes: 240 }, started_at: '2026-01-01T09:00:00Z', now: '2026-01-01T09:30:00Z' }))
  check('#165 next used minutes: a returned plan workflow with use.minutes 25 -> the build args have used.quest.minutes 25', b1.start.length === 1 && b1.start[0].kind === 'build' && b1.start[0].used.quest.minutes === 25 && b1.start[0].budget_share.minutes === 210, b1.start)
  const pn = [{ n: 1, kind: 'plan', status: 'done', result: Object.assign(planned(1, ['a.js']), { use: { calls: 10, usd: 1, minutes: null } }) }]
  const b2 = nextStep(st(one, pn, {}))
  check('#165 next used minutes: a null use.minutes counts as 0', b2.start[0].used.quest.minutes === 0, b2.start)
  const cli = spawnSync('node', [path, 'next', '--state', JSON.stringify(st(one, [], { budget: { max_usd: null, max_agents: 500, max_minutes: 100 } })), '--started-at', '2026-01-01T09:00:00Z', '--now', '2026-01-01T09:40:00Z'], { encoding: 'utf8' })
  check('#165 next CLI: --started-at and --now give budget_share.minutes 60', cli.status === 0 && JSON.parse(cli.stdout).start[0].budget_share.minutes === 60, cli)
}
{
  // #165: a run time limit with no valid times never turns off silently: next stops with exit 2
  const one = [{ n: 1, start: 'plan' }]
  const stt = JSON.stringify(st(one, [], { budget: { max_usd: null, max_agents: 500, max_minutes: 100 } }))
  const miss = spawnSync('node', [path, 'next', '--state', stt, '--started-at', '2026-01-01T09:00:00Z'], { encoding: 'utf8' })
  check('#165 next CLI: max_minutes set and --now missing -> exit 2', miss.status === 2, miss)
  const badNow = spawnSync('node', [path, 'next', '--state', stt, '--started-at', '2026-01-01T09:00:00Z', '--now', 'bad'], { encoding: 'utf8' })
  check('#165 next CLI: max_minutes set and --now bad -> exit 2', badNow.status === 2, badNow)
  const noLimit = spawnSync('node', [path, 'next', '--state', JSON.stringify(st(one, [], {})), '--started-at', 'bad'], { encoding: 'utf8' })
  check('#165 next CLI: no max_minutes and a bad --started-at -> exit 0', noLimit.status === 0, noLimit)
}
{
  // #345: mode plan never starts a build
  const P = o => Object.assign({ mode: 'plan' }, o)
  const first = nextStep(st(issues3, [], P()))
  check('next plan: three plan starts, shares inside the limit', kinds(first) === '["1:plan:plan","2:plan:plan","3:plan:plan"]' && first.start.reduce((a, s) => a + s.budget_share.usd, 0) <= 30 + 1e-9, first.start)
  const done = [1, 2, 3].map(k => ({ n: k, kind: 'plan', status: 'done', result: planned(k, [['a.js'], ['a.js'], ['b.js']][k - 1]) }))
  const end = nextStep(st(issues3, done, P()))
  check('next plan: all plans done -> no start, no waits, done', end.start.length === 0 && end.waits.length === 0 && end.done === true, end)
  const run1 = done.slice(0, 2).concat([{ n: 3, kind: 'plan', status: 'running' }])
  check('next plan: one plan runs -> not done', nextStep(st(issues3, run1, P())).done === false)
  const one = [{ n: 1, start: 'capture' }]
  check('next plan: one issue -> one plan start, then done', kinds(nextStep(st(one, [], P()))) === '["1:plan:plan"]' && nextStep(st(one, done.slice(0, 1), P())).done === true)
  const rel = [{ n: 1, kind: 'plan', status: 'done', result: { n: 1, result: 'needs-answers', use: { calls: 1, usd: 0 } } }, { n: 1, kind: 'plan', status: 'done', result: planned(1, ['a.js']) }]
  const rr = nextStep(st(one, rel, P()))
  check('next plan: needs-answers then a relaunched plan -> no build', rr.start.length === 0 && rr.done === true, rr)
  const cli = (state, ...flags) => spawnSync('node', [path, 'next', '--state', JSON.stringify(state), ...flags], { encoding: 'utf8' })
  for (const start of ['bot', 'review']) {
    const r = cli(st([{ n: 1, start }], [], P()))
    check(`next plan CLI: a ${start} start -> exit 2`, r.status === 2 && r.stdout === '', r)
  }
  const typo = cli(st(issues3, done, { mode: 'plna' }))
  const miss = cli(st(issues3, done, { mode: undefined }), '--plan-only')
  const dflt = cli(st(issues3, done), '--plan-only')
  check('next CLI: a wrong mode, or --plan-only without mode plan -> exit 2, no start list', [typo, miss, dflt].every(r => r.status === 2 && r.stdout === ''), [typo, miss, dflt])
  const ok = cli(st(issues3, done, P()), '--plan-only')
  check('next CLI: --plan-only with mode plan', ok.status === 0 && JSON.parse(ok.stdout).done === true, ok)
  const old = cli(st(issues3, done, { mode: undefined }))
  check('next CLI: a missing mode without the flag runs the default schedule', old.status === 0 && JSON.parse(old.stdout).start.length > 0, old)
}
// ---- #350: documentation overlap, merges off, order lines and waits ----
{
  const plansOf = files => files.map((f, i) => ({ n: i + 1, kind: 'plan', status: 'done', result: planned(i + 1, f) }))
  const issuesOf = k => Array.from({ length: k }, (_, i) => ({ n: i + 1, start: 'plan' }))
  const step = (files, extra, more = []) => nextStep(st(issuesOf(files.length), plansOf(files).concat(more), extra))
  const builds = r => r.start.filter(s => s.kind === 'build')
  const by = (r, k) => builds(r).find(s => s.n === k)
  const J = JSON.stringify
  const AB = [['a.js'], ['b.js'], ['a.js', 'b.js']]
  {
    const o = ord(AB)[2]
    check('#350 merges off: #3 has no wait and no stack, conflicts [1,2]', o.stack_on === null && o.waits_for.length === 0 && J(o.conflicts) === '[1,2]', o)
    const r = step(AB)
    check('#350 merges off: all three builds start in one call; #3 has base null and overlaps 2', builds(r).length === 3 && by(r, 3).base === null && by(r, 3).overlaps === 2, r.start)
    for (const v of [undefined, 'true', 1]) check(`#350 merge_allowed ${J(v)} counts as off`, builds(step(AB, { merge_allowed: v })).length === 3)
    const BC = [['a'], ['a', 'b'], ['c'], ['b', 'c']]
    const w = step(BC, {}, [{ n: 1, kind: 'build', status: 'done', result: shipped(1) }, { n: 2, kind: 'build', status: 'running' }])
    check('#350 merges off: #4 builds although #2 is running', !!by(w, 4), w.start)
    const bl = step(BC, {}, [{ n: 1, kind: 'build', status: 'done', result: { n: 1, result: 'build-failed', use: { calls: 1, usd: 0 } } }])
    check('#350 merges off: #4 builds although #2 is blocked', !!by(bl, 4) && by(bl, 4).overlaps === 3 && J(bl.waits.map(x => x.n)) === '[2]', bl)
    check('#350 merges off: a child of an at-once issue stacks on it', ord([['a'], ['b'], ['a', 'b', 'c'], ['c']])[3].stack_on === 3)
  }
  for (const path of ['docs/quest.md', 'CONTRIBUTING.md', 'README.md', './docs/quest.md']) {
    for (const mergeAllowed of [true, false]) {
      const o = ord([[path], [path]], { mergeAllowed })[1]
      check(`#350 documentation only (${path}, merges ${mergeAllowed}): no parent, docs_shared set`, o.parents.length === 0 && o.stack_on === null && o.waits_for.length === 0 && J(o.docs_shared) === '[1]', o)
    }
  }
  check('#350 documentation only, merges on: the build has overlaps null', by(step([['docs/quest.md'], ['docs/quest.md']], { merge_allowed: true }), 2).overlaps === null)
  check('#350 documentation only, merges off: the build has the overlaps hint', by(step([['docs/quest.md'], ['docs/quest.md']]), 2).overlaps === 1)
  for (const path of ['commands/quest.md', 'docs/examples/x.md', 'docs/conf.py', 'LEXICON.md', 'CLAUDE.md', 'AGENTS.md', '.claude/rules/x.md']) {
    check(`#350 ${path} still counts as code`, ord([[path], [path]])[1].stack_on === 1)
  }
  {
    const files = [['docs/quest.md', 'a.js'], ['docs/quest.md', 'a.js']]
    const r = step(files, {}, [{ n: 1, kind: 'build', status: 'done', result: shipped(1) }])
    check('#350 a mixed share stacks, and stack_on.shared names both files', J(by(r, 2).stack_on.shared) === J(['docs/quest.md', 'a.js']), r.start)
    const mix = [['a'], ['b'], ['docs/quest.md'], ['a', 'b', 'docs/quest.md']]
    const o = ord(mix)[3]
    check('#350 conflicts and documentation: conflicts [1,2], docs_shared [3], overlaps 2 and not 3', J(o.conflicts) === '[1,2]' && J(o.docs_shared) === '[3]' && by(step(mix), 4).overlaps === 2, o)
    const one = ord([['a'], ['b'], ['a', 'b'], ['a']])[3]
    check('#350 put-aside: [[a],[b],[a,b],[a]] -> #4 stacks on #1, conflicts [3]', one.stack_on === 1 && J(one.conflicts) === '[3]', one)
    const none = ord([['a'], ['b'], ['a', 'b'], ['a', 'b']])[3]
    check('#350 put-aside: [[a],[b],[a,b],[a,b]] -> #4 has no stack, conflicts [1,2,3]', none.stack_on === null && J(none.conflicts) === '[1,2,3]', none)
    const five = ord([['a'], ['b'], ['a', 'b'], ['a'], ['a']])[4]
    check('#350 put-aside: a stacked parent with conflicts is not put aside', five.stack_on === 4 && J(five.conflicts) === '[3]', five)
  }
  {
    // the replay of the batch of 21 December 2026: only the shared paths
    const Q = 'src/workflows/quest.js', H2 = 'scripts/ci/quest_harness.mjs', D = 'docs/quest.md', C = 'commands/quest.md', TS = 'src/trial/trial.sh', TF = 'scripts/ci/trial_fixture.sh', PF = 'scripts/ci/pictures_fixture.sh', NF = 'scripts/ci/trial_needed_fixture.sh'
    const real = [[316, [TF, TS, NF, PF]], [319, [Q, C, D, H2]], [320, [Q, H2, C, D]], [321, [Q, H2, D]], [322, [NF, 'CONTRIBUTING.md']], [323, [Q, H2, 'CONTRIBUTING.md', D]], [324, [C, D]], [327, [Q, H2, D]], [328, [TS, Q, D, TF, PF, H2]]]
    const list = real.map(([k, files]) => ({ n: k, files }))
    const off = orderPlan(list), on = orderPlan(list, { mergeAllowed: true })
    const at = (r, k) => r.find(o => o.n === k)
    check('#350 replay, merges off: the stacks and the conflicts of #328', at(off, 323).stack_on === 321 && at(off, 324).stack_on === 320 && at(off, 327).stack_on === 323 && at(off, 328).stack_on === null && at(off, 328).waits_for.length === 0 && J(at(off, 328).conflicts) === '[316,319,320,321,323,327]', off)
    check('#350 replay, merges on: #328 waits for #316 and #327', J(at(on, 328).waits_for) === '[316,327]', at(on, 328))
    const flows = real.map(([k, files]) => ({ n: k, kind: 'plan', status: 'done', result: planned(k, files) }))
    const issues = real.map(([k]) => ({ n: k, start: 'plan' }))
    const line = (extra, k) => nextStep(st(issues, flows, extra)).order.find(o => o.n === k).line
    check('#350 replay: #327 says about 160 min with merges off', line({}, 327) === '#327 → stacks on #323: waits about 160 min', line({}, 327))
    check('#350 replay: #328 says about 210 min with merges on', line({ merge_allowed: true }, 328) === '#328 → waits until #316 and #327 end: about 210 min', line({ merge_allowed: true }, 328))
  }
  for (const [name, files] of [['[]', []], ['null', null], ['a missing key', undefined]]) {
    const list = [{ n: 1, files: ['a'] }, { n: 2, files }, { n: 3, files: ['b'] }]
    const off = orderPlan(list), on = orderPlan(list, { mergeAllowed: true })
    check(`#350 a plan with files ${name}: at once with merges off, the after chain with merges on`, off.every(o => o.after === null) && J(on.map(o => o.after)) === '[null,1,3]', [off, on])
  }
  {
    const files = [['a'], []]
    check('#350 a file-less plan, merges off: both builds start', builds(step(files)).length === 2)
  }
  {
    // the bot workflow of an at-once issue that has a stacked child keeps overlaps
    const r = step([['a'], ['b'], ['a', 'b', 'c'], ['c']], {}, [{ n: 3, kind: 'build', status: 'done', result: shipped(3, { overlaps: 2 }) }])
    const bot = r.start.find(s => s.n === 3 && s.kind === 'bot')
    check('#350 the bot workflow of an at-once parent keeps overlaps', !!bot && bot.overlaps === 2, r.start)
    const single = step([['a']], {}, [{ n: 1, kind: 'build', status: 'done', result: shipped(1, { overlaps: 7 }) }])
    check('#350 a bot workflow with no stacked child keeps overlaps too', single.start[0].overlaps === 7, single.start)
  }
  {
    const files = [['a'], ['b'], ['a'], ['a', 'b'], ['docs/quest.md'], ['b'], []]
    files[1] = ['b', 'docs/quest.md']
    files[4] = ['docs/quest.md']
    const lines = step(files).order.map(o => o.line)
    check('#350 order lines, merges off', J(lines) === J([
      '#1 → builds at once from the base branch',
      '#2 → builds at once from the base branch',
      '#3 → stacks on #1: waits about 40 min',
      '#4 → builds at once from the base branch: shares files with #1, #2, #3 and merges are off, so a wait gives nothing; expect conflicts',
      '#5 → builds at once from the base branch: shares only documentation with #2',
      '#6 → stacks on #2: waits about 40 min; also shares files with #4, expect conflicts',
      '#7 → builds at once from the base branch: its plan has no file list, so conflicts are not known',
    ]), lines)
    const on = step([['a'], ['b'], ['a', 'b']], { merge_allowed: true }).order[2].line
    check('#350 order line, merges on: waits until', on === '#3 → waits until #1 and #2 end: about 50 min', on)
    const chain = step([['a'], []], { merge_allowed: true }).order[1].line
    check('#350 order line, merges on: runs after', chain === '#2 → runs after #1 (a plan has no file list): waits about 50 min', chain)
    check('#350 order is [] on the first call and while one plan runs', J(nextStep(st(issues3, [])).order) === '[]' && J(nextStep(st(issues3, plansOf([['a'], ['b']]).concat([{ n: 3, kind: 'plan', status: 'running' }]))).order) === '[]')
  }
  {
    const waits = input => spawnSync('node', [path, 'waits', '--state', J(input)], { encoding: 'utf8' })
    const input = (issues, o) => Object.assign({ mode: 'default', append_only: [], merge_allowed: false, issues }, o)
    const known = (k, files) => ({ n: k, start: 'plan', files })
    const out = i => waits(i).stdout.trimEnd().split('\n')
    check('#350 waits: every list known', J(out(input([known(1, ['a']), known(2, ['a'])]))) === J(['Expected wait: builds start after the slowest plan.', '#1 → builds at once from the base branch', '#2 → stacks on #1: waits about 40 min']))
    const three = [known(1, ['a']), { n: 2, start: 'capture', files: ['b'] }, { n: 3, start: 'plan', files: null }]
    for (const [merge, min] of [[false, 80], [true, 100]]) {
      const l = out(input(three, { merge_allowed: merge }))
      check(`#350 waits: one unknown list, merges ${merge} -> about ${min} min`, l.includes('These waits can grow: not every file list is known.') && l[l.length - 1] === `Not known yet: #3 (no file list yet). The order prints when all plans are ready. If every issue waits for the one before it: about ${min} min after the plans.`, l)
    }
    const empty = out(input([known(1, [])]))
    check('#350 waits: files [] counts as not known; one plan issue -> no worst-case sentence', empty[empty.length - 1] === 'Not known yet: #1 (no file list yet). The order prints when all plans are ready.', empty)
    const bot = out(input([{ n: 9, start: 'bot' }, known(1, ['a'])]))
    check('#350 waits: a bot start is outside the order', bot.includes('#9 → starts at once'), bot)
    check('#350 waits --parallel', J(out(input(three, { mode: 'parallel' }))) === J(['Expected wait: none (--parallel)']))
    check('#350 waits --sequential', J(out(input(three, { mode: 'sequential' }))) === J(['Expected wait: each quest starts after the one before it ends; about 100 min for the last.']))
    const chain = out(input([known(1, ['a']), known(2, ['a']), known(3, ['a'])]))
    check('#350 waits: a chain of three says 0, 40 and 80 minutes', chain[2].endsWith('about 40 min') && chain[3].endsWith('about 80 min') && chain[1] === '#1 → builds at once from the base branch', chain)
    const ap = out(input([known(1, ['data/log.csv']), known(2, ['data/log.csv'])], { append_only: ['data/log.csv'] }))
    check('#350 waits: an append_only path makes no wait', ap[2] === '#2 → builds at once from the base branch', ap)
    for (const [name, value] of [['missing', undefined], ['null', null]]) {
      const r = waits(input([known(1, ['a']), known(2, ['b'])], { append_only: value }))
      check(`#350 waits: append_only ${name} -> exit 0`, r.status === 0 && r.stdout.includes('#2 → builds at once'), r)
    }
    const fresh = out(input([{ n: 118, start: 'plan', files: null }, { n: 119, start: 'bot' }]))
    check('#350 waits: the example of docs/quest.md', J(fresh) === J(['Expected wait: builds start after the slowest plan.', '#119 → starts at once', 'Not known yet: #118 (no file list yet). The order prints when all plans are ready.']), fresh)
    const noWave = out(input([{ n: 8, start: 'review' }, { n: 9, start: 'bot' }]))
    check('#350 waits: no plan and no build -> no wait header', J(noWave) === J(['Expected wait: none (no issue needs a plan or a build)', '#8 → starts at once', '#9 → starts at once']), noWave)
    const many = k => input([known(1, Array.from({ length: k }, (_, i) => `f${i}.js`))])
    check('#350 waits: 50 paths -> exit 0', waits(many(50)).status === 0)
    check('#350 waits: no --state -> exit 2', spawnSync('node', [path, 'waits'], { encoding: 'utf8' }).status === 2)
    for (const [name, bad] of [['51 paths', many(51)], ['append_only not a list', input([], { append_only: 'SECRET' })], ['append_only not a list of texts', input([], { append_only: [1] })], ['a bad start', input([{ n: 1, start: 'SECRET', files: null }])], ['a text n', input([known('SECRET', ['a'])])], ['a repeated n', input([known(1, ['a']), known(1, ['b'])])], ['files not a list', input([known(1, 'SECRET')])], ['a bad path', input([known(1, ['../SECRET'])])], ['a bad mode', input([], { mode: 'SECRET' })]]) {
      const r = waits(bad)
      check(`#350 waits: ${name} -> exit 2, one line without the value`, r.status === 2 && r.stdout === '' && r.stderr.trim().split('\n').length === 1 && !r.stderr.includes('SECRET'), r)
    }
  }
  {
    const files = J(AB)
    const order = (...f) => spawnSync('node', [path, 'order', '--files', files, ...f], { encoding: 'utf8' })
    const bad = order('--merge-allowed', 'yes')
    check('#350 order --merge-allowed yes -> exit 2, one line', bad.status === 2 && bad.stdout === '' && bad.stderr.trim().split('\n').length === 1, bad)
    check('#350 order: no flag gives the same output as false', order().stdout === order('--merge-allowed', 'false').stdout && order().stdout !== order('--merge-allowed', 'true').stdout)
  }
}
// ---- #371: a minimum share for each build and bot workflow, the wait, the end lines ----
{
  const J = JSON.stringify
  // The stack shape of the batch of 22 December 2026: the chain #329, #343, #345, #346, #347; #348 and #349 on #347; #344 alone.
  const FILES = { 329: ['A'], 343: ['A', 'B'], 344: ['Z'], 345: ['B', 'C'], 346: ['C', 'D'], 347: ['D', 'E', 'G'], 348: ['E'], 349: ['G'] }
  const NO_SHARE = { 1: ['a1'], 2: ['a2'], 3: ['a3'], 4: ['a4'], 5: ['a5'], 6: ['a6'], 7: ['a7'], 8: ['a8'] }
  // Replay of a batch with fixed use. Each plan flow is a capture with 1 call. The oldest running flow ends first. After each step the
  // shares are checked: each build and bot share is at least its minimum, and the running shares plus the use are at most the limit.
  const replay = (files, use, max = 500) => {
    const nums = Object.keys(files).map(Number)
    const state = {
      mode: 'default', append_only: [], budget: { max_usd: null, max_agents: max }, issues: nums.map(n => ({ n, start: 'capture' })),
      flows: nums.map(n => ({ n, kind: 'plan', status: 'done', result: { n, result: 'planned', files: files[n], plan_comment_ids: [n], use: { calls: 1, usd: 0 } } })),
    }
    let minOk = true, sumOk = true, stops = 0, first = null
    for (let step = 0; ; step++) {
      if (step > 60) return { fail: 'the loop did not end' }
      const r = nextStep(state)
      if (first === null) first = r
      for (const s of r.start) {
        if (!Number.isInteger(s.budget_share.agents) || (s.kind !== 'plan' && s.budget_share.agents < minAgents(s))) minOk = false
        state.flows.push({ n: s.n, kind: s.kind, status: 'running', share: s.budget_share, stop_after: s.stop_after })
      }
      const run = state.flows.filter(f => f.status === 'running')
      const total = run.reduce((a, f) => a + f.share.agents, 0) + state.flows.filter(f => f.status === 'done').reduce((a, f) => a + f.result.use.calls, 0)
      if (total > max) sumOk = false
      if (r.done || !run.length) return { r, state, minOk, sumOk, stops, first, ended: new Set(state.flows.filter(f => f.kind === 'bot' && f.status === 'done').map(f => f.n)) }
      const f = run[0]
      const calls = use(f)
      if (calls + RESERVE_CALLS > f.share.agents) stops++
      f.status = 'done'
      f.result = f.kind === 'build'
        ? { n: f.n, result: 'shipped', pr: 1000 + f.n, branch: `b${f.n}`, head: 'a'.repeat(40), round_limit: false, trial: { status: 'skipped', skip_reason: 'no-checks', head: 'a'.repeat(40) }, use: { calls, usd: 0 } }
        : { n: f.n, result: 'handed-over', use: { calls, usd: 0 } }
    }
  }
  // Real use: a parent build 26 calls, a last build 36, a bot 16; the bot of #345 needed 73 and the bot of #346 60.
  const realUse = f => (f.kind === 'build' ? (f.stop_after === 'ship' ? 26 : 36) : f.n === 345 ? 73 : f.n === 346 ? 60 : 16)
  // Heavy use: a parent build 47, a last build 77, a bot 60 (73 for #345 and #346).
  const heavyUse = f => (f.kind === 'build' ? (f.stop_after === 'ship' ? 47 : 77) : f.n === 345 || f.n === 346 ? 73 : 60)
  {
    const r = replay(FILES, realUse)
    check('#371 replay of 8 issues, limit 500, real use: no stop with budget, shares at least the minimum, shares plus use within the limit', !r.fail && r.stops === 0 && r.minOk && r.sumOk, r.fail || [r.stops, r.minOk, r.sumOk])
    check('#371 replay, real use: 7 issues end, one waits line, done', !r.fail && r.ended.size === 7 && r.r.waits.length === 1 && r.r.done === true && r.r.held.length === 0, r.fail || [[...r.ended], r.r.waits])
    check('#371 replay, real use: the line of #349 names the agents left, the need of 90 and the pull request of #347', !r.fail && r.r.waits[0].line === '#349 → waits: 77 of 500 run agents are left and its build needs 90; run /chaos:quest #349 again after PR #1347 merges', r.fail || r.r.waits)
    const h = replay(FILES, heavyUse)
    check('#371 replay of 8 issues, limit 500, heavy use: no stop with budget, minimum and limit kept', !h.fail && h.stops === 0 && h.minOk && h.sumOk, h.fail || [h.stops, h.minOk, h.sumOk])
    check('#371 replay, heavy use: #329, #343, #344 and #345 end, four lines for #346 to #349', !h.fail && J([...h.ended].sort()) === '[329,343,344,345]' && J(h.r.waits.map(w => w.n).sort()) === '[346,347,348,349]' && h.r.done === true, h.fail || [[...h.ended], h.r.waits])
    const w = h.fail ? [] : h.r.waits
    const l = n => (w.find(x => x.n === n) || {}).line
    check('#371 replay, heavy use: #346 is held for its build and names the pull request of #345', /^#346 → waits: \d+ of 500 run agents are left and its build needs 60; run \/chaos:quest #346 again after PR #1345 merges$/.test(l(346)), w)
    check('#371 replay, heavy use: #347 waits for #346, #348 and #349 for #347, each with the pull request of the parent', l(347) === '#347 → waits: #346 did not end; run /chaos:quest #347 again after the PR of #346 merges' && l(348) === '#348 → waits: #347 did not end; run /chaos:quest #348 again after the PR of #347 merges' && l(349) === '#349 → waits: #347 did not end; run /chaos:quest #349 again after the PR of #347 merges', w)
  }
  {
    // 8 issues with no shared file: five builds start with at least 90, three are held.
    const r = replay(NO_SHARE, realUse)
    check('#371 8 issues with no shared file: five builds start with at least 90, three are held', !r.fail && r.first.start.length === 5 && r.first.start.every(s => s.kind === 'build' && s.budget_share.agents >= 90) && r.first.held.length === 3 && r.first.held.every(x => /waits for agents: \d+ of 500 are free and it needs 90$/.test(x.line)), r.fail || [r.first.start.length, r.first.held])
    check('#371 8 issues with no shared file, real use: all 8 end, shares and limit kept', !r.fail && r.ended.size === 8 && r.minOk && r.sumOk && r.stops === 0 && r.r.waits.length === 0, r.fail || [[...r.ended], r.r.waits])
    const h = replay(NO_SHARE, f => (f.kind === 'build' ? 77 : 16))
    const bots = new Set(h.state.flows.filter(f => f.kind === 'bot').map(f => f.n))
    const noBot = h.fail ? [] : h.state.flows.filter(f => f.kind === 'build' && f.status === 'done' && !bots.has(f.n)).map(f => f.n).sort()
    const builtN = h.fail ? [] : [...new Set(h.state.flows.filter(f => f.kind === 'build').map(f => f.n))].sort()
    check('#371 8 issues with no shared file, 77 calls for each build: two end, #3 to #5 keep shipped PRs with no bot stage, #6 to #8 never build, each of them gets a line, no stop with budget', !h.fail && J([...h.ended].sort()) === '[1,2]' && J(noBot) === '[3,4,5]' && J(builtN) === '[1,2,3,4,5]' && J(h.r.waits.map(w => w.n).sort()) === '[3,4,5,6,7,8]' && new Set([...h.ended, ...h.r.waits.map(w => w.n)]).size === 8 && h.stops === 0 && h.sumOk && h.minOk, h.fail || [[...h.ended], noBot, builtN, h.r.waits])
  }
  {
    // shareAgents: the pure function
    const e = (kind, stop_after = null) => ({ kind, stop_after })
    const s1 = shareAgents([e('build'), e('plan', 'plan'), e('bot')], 200, 50)
    check('#371 shareAgents: plans first, then bot, then builds; the order of the entries is kept; the build is held', J(s1.shares) === '[null,50,90]' && J(s1.lefts) === '[60,200,150]', s1)
    check('#371 shareAgents: with every minimum below the equal part, each share is the equal part (the same as before)', J(shareAgents([e('build'), e('build')], 600, 300).shares) === '[300,300]')
    check('#371 shareAgents: a share never goes above what is left', shareAgents([e('build'), e('build'), e('build')], 250, 100).shares.reduce((a, x) => a + (x || 0), 0) <= 250)
    check('#371 minAgents: ship 60, bot and last build 90, full 110, plan 0, and a bigger reserve adds to it', minAgents(e('build', 'ship')) === 60 && minAgents(e('bot')) === 90 && minAgents(e('resumed')) === 90 && minAgents(e('build')) === 90 && minAgents(e('full')) === 110 && minAgents(e('plan', 'plan')) === 0 && minAgents(e('bot'), 15) === 92, 1)
  }
  {
    // a bot stage gets agents before a build when only one fits; the printed order of start does not change
    const issues = [{ n: 1, start: 'plan' }, { n: 2, start: 'plan' }, { n: 3, start: 'bot' }]
    const plans = [1, 2].map(k => ({ n: k, kind: 'plan', status: 'done', result: { n: k, result: 'planned', files: [`f${k}.js`], plan_comment_ids: [k], use: { calls: 5, usd: 0 } } }))
    const run = { n: 3, kind: 'resumed', status: 'running', share: { usd: null, agents: 320 } }
    const flows = plans.concat([{ n: 1, kind: 'build', status: 'done', result: { n: 1, result: 'shipped', pr: 101, branch: 'b1', head: 'a'.repeat(40), round_limit: false, trial: { status: 'skipped', skip_reason: 'no-checks', head: 'a'.repeat(40) }, use: { calls: 5, usd: 0 } } }, run])
    const tight = nextStep({ mode: 'default', append_only: [], budget: { max_usd: null, max_agents: 500 }, issues, flows })
    check('#371 room for one workflow of 90: the bot stage of #1 starts and the build of #2 is held', J(tight.start.map(s => `${s.n}:${s.kind}`)) === '["1:bot"]' && tight.held.length === 1 && tight.held[0].n === 2 && tight.done === false, [tight.start, tight.held])
    run.share.agents = 200
    const roomy = nextStep({ mode: 'default', append_only: [], budget: { max_usd: null, max_agents: 500 }, issues, flows })
    check('#371 enough agents for both: the start order is the old order (builds, then bots) and nothing is held', J(roomy.start.map(s => `${s.n}:${s.kind}`)) === '["2:build","1:bot"]' && roomy.held.length === 0 && roomy.start.every(s => s.budget_share.agents >= 90), roomy.start)
  }
  {
    // small limits
    const two = [{ n: 1, start: 'plan' }, { n: 2, start: 'plan' }]
    const pf = (calls) => [1, 2].map(k => ({ n: k, kind: 'plan', status: 'done', result: { n: k, result: 'planned', files: [`f${k}.js`], plan_comment_ids: [k], use: { calls, usd: 0 } } }))
    const lim = (max, calls) => nextStep({ mode: 'default', append_only: [], budget: { max_usd: null, max_agents: max }, issues: two, flows: pf(calls) })
    const a = lim(60, 5)
    check('#371 limit 60, two issues, 10 calls used: the first build starts with 50 and the second is held', a.start.length === 1 && a.start[0].n === 1 && a.start[0].budget_share.agents === 50 && a.held.length === 1 && a.held[0].n === 2 && a.done === false, a)
    const b2 = lim(60, 28)
    check('#371 limit 60, 55 or more used: nothing starts, done is true and the lines say to raise the limit', b2.start.length === 0 && b2.done === true && b2.waits.length === 2 && b2.waits.every(w => w.line.includes('raise budget.max_agents, then run /chaos:quest #')), b2)
    const c = lim(500, 235)
    check('#371 limit 500, 470 used: the builds do not start and get waits lines without the raise text', c.start.length === 0 && c.done === true && c.waits.length === 2 && c.waits.every(w => /^#\d → waits: 30 of 500 run agents are left and its build needs 90; run \/chaos:quest #\d again$/.test(w.line)), c)
    // the small-limit rule is for a new run only: after a build has run it does not apply
    const after = nextStep({ mode: 'default', append_only: [], budget: { max_usd: null, max_agents: 60 }, issues: two, flows: pf(5).concat([{ n: 1, kind: 'build', status: 'done', result: { n: 1, result: 'handed-over', use: { calls: 20, usd: 0 } } }]) })
    check('#371 limit 60: after a build ran, the second build is held (the small-limit rule is off)', after.start.length === 0 && after.done === true && after.waits.some(w => w.n === 2 && w.line.includes('raise budget.max_agents, then run')), after)
  }
  {
    // five resumed issues start at once with limit 500; with eight, three are held
    const resumed = k => nextStep({ mode: 'default', append_only: [], budget: { max_usd: null, max_agents: 500 }, issues: Array.from({ length: k }, (_, i) => ({ n: i + 1, start: 'bot' })), flows: [] })
    const five = resumed(5)
    const eight = resumed(8)
    check('#371 five resumed issues start at once with limit 500, shares at least 90', five.start.length === 5 && five.held.length === 0 && five.start.every(s => s.budget_share.agents >= 90), five)
    check('#371 eight resumed issues: five start, three are held, and the held ones are not an end', eight.start.length === 5 && eight.held.length === 3 && eight.done === false && eight.waits.length === 0, eight)
  }
  {
    // the total: a done flow with no real use counts its share for the left agents, not for used.run
    const issues = [{ n: 1, start: 'plan' }, { n: 2, start: 'plan' }]
    const planned = (n, use) => ({ n, kind: 'plan', status: 'done', result: Object.assign({ n, result: 'planned', files: [`f${n}.js`], plan_comment_ids: [n] }, use ? { use } : {}) })
    const base = flows => nextStep({ mode: 'default', append_only: [], budget: { max_usd: null, max_agents: 500 }, issues, flows })
    const real = base([planned(1, { calls: 1, usd: 0 }), planned(2, { calls: 1, usd: 0 })])
    const err = base([{ n: 1, kind: 'plan', status: 'done', share: { usd: null, agents: 100 }, result: { result: 'error' } }, planned(2, { calls: 1, usd: 0 })])
    const noUse = base([planned(1, null), planned(2, { calls: 1, usd: 0 })])
    const zero = base([{ n: 1, kind: 'plan', status: 'done', share: { usd: null, agents: 100 }, result: { result: 'error', use: { calls: 0, usd: null, minutes: 0 } } }, planned(2, { calls: 1, usd: 0 })])
    const sum = r => r.start.reduce((a, s) => a + s.budget_share.agents, 0)
    check('#371 total: with real use the two builds share 498',sum(real) === 498, real.start.map(s => s.budget_share))
    check('#371 total: record --error (a result with no use) counts its share of 100 for the left agents, not zero', err.start.length === 1 && err.start[0].budget_share.agents === 399 && err.start[0].used.run.calls === 1, err.start.map(s => [s.budget_share, s.used]))
    check('#371 total: a done flow with no share and no use counts an equal part, at least its minimum', noUse.start.length === 2 && noUse.start.every(s => s.budget_share.agents === 124) && noUse.start[0].used.run.calls === 1, noUse.start.map(s => s.budget_share))
    check('#371 total: an error output with use calls 0 holds nothing: the left agents are 499', zero.start.length === 1 && zero.start[0].used.run.calls === 1 && zero.start[0].budget_share.agents === 499, zero.start.map(s => s.budget_share))
    const rn = base([planned(1, { calls: 1, usd: 0 }), planned(2, { calls: 1, usd: 0 }), { n: 1, kind: 'build', status: 'running', share: { usd: null, agents: 'x' } }])
    const rn2 = base([planned(1, { calls: 1, usd: 0 }), planned(2, { calls: 1, usd: 0 }), { n: 1, kind: 'build', status: 'running' }])
    check('#371 total: a running flow with no share, or a share that is not a number, counts its equal part of 250 exactly', [rn, rn2].every(r => r.start.length === 1 && r.start[0].budget_share.agents === 248), [rn.start, rn2.start])
    // The equal part (62 for 8 issues) is below the minimum (90): a missed record holds the minimum, so 4 bot workflows start and 50 are free.
    const eightBot = nextStep({ mode: 'default', append_only: [], budget: { max_usd: null, max_agents: 500 }, issues: Array.from({ length: 8 }, (_, i) => ({ n: i + 1, start: 'bot' })), flows: [{ n: 1, kind: 'bot', status: 'running' }] })
    check('#371 total: a running flow with no share holds its minimum of 90 when the equal part is below it', eightBot.start.length === 4 && eightBot.held.length === 3 && eightBot.held[0].line.includes('50 of 500 are free'), [eightBot.start.length, eightBot.held])
    // A relaunch: the first flow is done with no use and the relaunched flow runs with that share. The share counts once.
    const twice = base([{ n: 1, kind: 'plan', status: 'done', share: { usd: null, agents: 100 }, result: { result: 'error' } }, { n: 1, kind: 'plan', status: 'running', share: { usd: null, agents: 100 } }])
    check('#371 total: a done flow with a later flow of the same issue does not count its share a second time', twice.start.length === 1 && twice.start[0].budget_share.agents === 400, twice.start.map(s => s.budget_share))
    // A later flow of ANOTHER kind (a build after the plan) does not replace the share: the plan with no real use still counts 100.
    const planThenBuild = base([{ n: 1, kind: 'plan', status: 'done', share: { usd: null, agents: 100 }, result: { result: 'planned', files: ['f1.js'], plan_comment_ids: [1], use: { calls: null, usd: 0 } } }, { n: 1, kind: 'build', status: 'running', share: { usd: null, agents: 100 } }, planned(2, { calls: 1, usd: 0 })])
    check('#371 total: a plan with no real use still counts its share when the build of the same issue runs', planThenBuild.start.length === 1 && planThenBuild.start[0].budget_share.agents === 299, planThenBuild.start.map(s => s.budget_share))
    // doneUse keeps a use with calls null (its usd counts); calls is not a whole number, so the share counts for the agents.
    const nullCalls = base([{ n: 1, kind: 'plan', status: 'done', share: { usd: null, agents: 100 }, result: { result: 'planned', files: ['f1.js'], plan_comment_ids: [1], use: { calls: null, usd: 5 } } }, planned(2, { calls: 1, usd: 0 })])
    check('#371 total: a use with calls null and usd 5 counts the 5 usd and the share of 100 agents (two builds of 199)', nullCalls.start.length === 2 && nullCalls.start.every(x => x.budget_share.agents === 199 && x.used.run.usd === 5), nullCalls.start.map(s => [s.budget_share, s.used]))
    // --parallel: a workflow with plan and build needs 110, and it waits when fewer are free.
    const par6 = nextStep({ mode: 'parallel', append_only: [], budget: { max_usd: null, max_agents: 500 }, issues: Array.from({ length: 6 }, (_, i) => ({ n: i + 1, start: 'plan' })), flows: [] })
    check('#371 --parallel: 6 new issues at 500 start 4 workflows of at least 110 and hold 2 with the workflow line', par6.start.length === 4 && par6.start.every(s => s.kind === 'full' && s.budget_share.agents >= 110) && par6.held.length === 2 && par6.held.every(h => /^#\d+ → its workflow waits for agents: \d+ of 500 are free and it needs 110$/.test(h.line)) && par6.done === false, par6)
    let rescueErr = ''
    try { shareAgents([{ kind: 'build' }], 10, 10, 13, { rescue: true }) } catch (e) { rescueErr = e.message }
    check('#371 shareAgents: rescue with no maxAgents throws', /opts\.rescue needs opts\.maxAgents/.test(rescueErr), rescueErr)
  }
}
// ---- #346: start, record, relaunch and quest_issue.mjs ----
{
  const root = join(dirname(path), '..', '..')
  const PLUGIN_QUEST = realpathSync(join(dirname(path), 'quest.js'))
  const pluginRoot = realpathSync(root)
  const CONTRACTS = JSON.parse(spawnSync('python3', [join(dirname(path), 'quest_contracts.py'), root], { encoding: 'utf8' }).stdout)
  const CHARTER = { budget: { max_usd: 60, max_agents: 300, max_minutes: 240 }, batch: { append_only: ['docs/log.md'] } }
  const USD = { builder: 1, review: 2, mechanics: 3, wait: 4, read: 5 }
  const T0 = '2026-01-01T09:00:00Z'
  const NOW = '2026-01-01T09:30:00Z'
  const tmps = []
  const J = JSON.stringify
  const read = p => readFileSync(p, 'utf8')
  const batch = (issues, extra = {}, run = {}) => {
    const top = realpathSync(mkdtempSync(join(tmpdir(), 'qb346-')))
    tmps.push(top)
    const work = join(top, 'work'), launchDir = join(top, 'launch'), state = join(work, 'batch.json')
    for (const d of [work, launchDir, ...issues.map(i => join(work, `issue-${i.n}`))]) mkdirSync(d, { mode: 0o700, recursive: true })
    issues = issues.map(i => Object.assign({ external: false }, i))
    const put = (name, value) => { const p = join(work, name); writeFileSync(p, typeof value === 'string' ? value : J(value), { mode: 0o600 }); chmodSync(p, 0o600); return p }
    const runArgs = Object.assign({ repo: 'o/r', repo_path: '/src/r', base: 'trunk', work_dir: work, run_stamp: '20260101T0900', started_at: T0, plan_base_sha: H('a'), ask_early: true, accept_defaults: true, call_usd: USD, cli_effort: 'xhigh', charter_file: put('charter.json', CHARTER), contracts_file: put('contracts.json', CONTRACTS) }, run)
    put('batch.json', Object.assign({ run: runArgs, mode: 'default', issues, flows: [] }, extra))
    const cli = (cmd, ...flags) => {
      const r = spawnSync('node', [path, cmd, '--state', state, ...flags], { encoding: 'utf8' })
      let out = null
      try { out = JSON.parse(r.stdout) } catch (e) { out = null }
      return { status: r.status, out, err: r.stderr }
    }
    let outputs = 0
    const b = {
      work, launchDir, state, put, cli,
      load: () => JSON.parse(read(state)),
      edit: fn => { const s = JSON.parse(read(state)); fn(s); writeFileSync(state, J(s)) },
      start: (...f) => cli('start', '--launch-dir', launchDir, '--now', NOW, ...f),
      // a task output file in the shape of a launcher run (wrapped, with a logs list)
      output: (quest, wrap = true) => { const result = { version: 2, warnings: [], quests: [quest] }; return put(`out-${outputs++}.json`, wrap ? { summary: 's', logs: ['[quest] #1: note'], result } : result) },
      record: (n, quest, wrap) => cli('record', '--n', String(n), '--output', b.output(quest, wrap)),
      relaunch: (n, answers, f = {}) => cli('relaunch', '--n', String(n), '--run-stamp', f.stamp || '20260101T1000', '--started-at', '2026-01-01T10:00:00Z', '--now', f.now || '2026-01-01T10:00:00Z', '--plan-sha', f.sha || H('c'), '--answers', answers, '--launch-dir', launchDir),
      launchers: () => readdirSync(launchDir).sort(),
    }
    return b
  }
  const AsyncFn = Object.getPrototypeOf(async () => {}).constructor
  const runLauncher = async file => {
    const calls = []
    await new AsyncFn('workflow', read(file).replace('export const meta', 'const meta'))(async (ref, args) => { calls.push({ ref, args }); return {} })
    return calls
  }
  const argsOf = async file => (await runLauncher(file))[0].args
  const sorted = v => (Array.isArray(v) ? v.map(sorted) : v && typeof v === 'object' ? Object.fromEntries(Object.keys(v).sort().map(k => [k, sorted(v[k])])) : v)
  const same = (a, b) => J(sorted(a)) === J(sorted(b))
  const diff = (got, want) => Object.keys(want).filter(k => !same(got[k], want[k])).map(k => [k, got[k]])

  const trial = { status: 'skipped', skipped: true, head: H('1'), skip_reason: 'no-checks', flaky: 0, line_ok: true }
  const nasty = 'a "b" \'c\' `d` ${x}\n*/ }); process.exit(1) // \u2028'
  const one = { n: 1, start: 'plan', title: nasty, url: 'u1', plan_rev: 2, plan_parts: 3, answers: [{ question: 'q', answer: 'a' }], external: false, accepted_defaults: 2 }
  const two = { n: 2, start: 'plan', title: 'two', url: 'u2', external: true, accepted_defaults: null }
  const base = (b, issue) => Object.assign({ version: 2, repo: 'o/r', repo_path: '/src/r', base: 'trunk', work_dir: b.work, run_stamp: '20260101T0900', lock_stamp: '20260101T0900', plan_base_sha: H('a'), plugin_root: pluginRoot, charter_raw: CHARTER, contracts: CONTRACTS, ask_early: true, sequential: false, parallel: false, accept_defaults: false, sync_only: false, call_usd: USD, cli_effort: 'xhigh', issues: [issue], trial_in: null, sweep: false })
  const issueArgs = o => Object.assign({ plan_comment_ids: [], plan_rev: null, plan_parts: null, branch: null, pr: null, pr_state: null, answers: [], plan_ready: null, base: null, stack_on: null, overlaps: null, fetch_base: false, sync_resolved: [], external: false, accepted_defaults: null, defaults_unconfirmed: false }, o)
  const ONE_ARGS = { n: 1, title: nasty, url: 'u1', plan_rev: 2, plan_parts: 3, answers: one.answers, accepted_defaults: 2 }

  // a full replay with only start and record
  const b = batch([one, two])
  const s1 = b.start()
  const st1 = b.load()
  check('start: two plan launchers, two running flows with shares, mode 0600', s1.status === 0 && s1.out.single === false && b.launchers().length === 2 && st1.flows.every(f => f.status === 'running' && f.share.usd === 30 && f.share.agents === 150 && f.share.minutes === 210) && s1.out.start.every(e => (statSync(e.launcher).mode & 0o777) === 0o600) && (statSync(b.state).mode & 0o777) === 0o600, [s1, st1.flows])
  check('start: no args in the output', !J(s1.out).includes('charter'), s1.out)
  // #378: a state file with no cli_effort key gives null in the args
  const nk = batch([one], {}, { cli_effort: undefined })
  const nks = nk.start()
  check('start: no cli_effort key gives cli_effort null', nks.status === 0 && (await argsOf(nks.out.start[0].launcher)).cli_effort === null, nks)
  for (const e of s1.out.start) {
    const text = read(e.launcher)
    const meta = new Function(`return ${text.split('\n')[0].replace('export const meta = ', '')}`)()
    check('launcher: starts with meta that has a name, a description and phases', text.startsWith('export const meta = {') && !!meta.name && !!meta.description && meta.phases.length > 0, meta)
  }
  const calls = await runLauncher(s1.out.start[0].launcher)
  const wantPlan = Object.assign(base(b, issueArgs(ONE_ARGS)), { accept_defaults: true, stop_after: 'plan', sweep: true, used: { quest: { calls: 0, usd: null, minutes: 0 }, run: { calls: 0, usd: null, minutes: 30 } }, budget_share: { usd: 30, agents: 150, minutes: 210 }, batch_branches: [] })
  check('launcher: one call of the plugin quest.js with the plan args; the title stays text', calls.length === 1 && calls[0].ref.scriptPath === PLUGIN_QUEST && same(calls[0].args, wantPlan), [calls.length, diff(calls[0].args, wantPlan)])
  const questMd = read(join(root, 'commands', 'quest.md'))
  const block = questMd.slice(questMd.indexOf('```js\n{\n  version: 2'))
  const lines = block.slice(0, block.indexOf('\n```', 5)).split('\n')
  const bare = l => {
    let out = l.replace(/\/\/.*$/, '').replace(/\/\*.*?\*\//g, '').replace(/'[^']*'/g, "''")
    for (let prev = ''; prev !== out;) { prev = out; out = out.replace(/\[?\{[^{}]*\}\]?/g, '0') }
    return out
  }
  const keys = text => [...text.matchAll(/(?:^\s*|, )([a-z_]+):/gm)].map(m => m[1])
  const topKeys = keys(lines.filter(l => /^  [a-z_]+:/.test(l)).map(bare).join('\n'))
  const issueText = lines.slice(lines.indexOf('  issues: [{') + 1, lines.indexOf('  }],')).map(bare).join('\n')
  const issueKeys = keys(issueText)
  check('key parity: the args keys are the keys of the step 8 args block', same(Object.keys(calls[0].args).sort(), topKeys.sort()) && same(Object.keys(calls[0].args.issues[0]).sort(), issueKeys.sort()), [topKeys, issueKeys])

  const planRes = (n, ids, use) => ({ n, result: 'planned', files: ['a.js', 'docs/log.md'], plan_comment_ids: ids, branch: `fix/${n}`, use, log: { big: 1 }, ward: [1] })
  const rec = b.record(1, planRes(1, [11], { calls: 10, usd: 2, minutes: 5 }))
  const f0 = b.load().flows[0]
  check('record: a wrapped output; the result is reduced and the output file is named', rec.status === 0 && rec.out.result === 'planned' && rec.out.early === false && f0.status === 'done' && !('log' in f0.result) && !('ward' in f0.result) && f0.output.endsWith('out-0.json'), [rec, f0])
  check('record: a bare output', b.record(2, planRes(2, [22], { calls: 20, usd: 4, minutes: null }), false).status === 0)

  const s2 = b.start()
  check('replay: the parent builds with stop_after ship', J(s2.out.start.map(e => [e.n, e.kind, e.stop_after])) === J([[1, 'build', 'ship']]), s2)
  b.record(1, { n: 1, result: 'shipped', pr: 101, branch: 'fix/1', head: H('1'), round_limit: false, overlaps: 4, trial, use: { calls: 30, usd: 6, minutes: 7 }, sync_resolved: ['.github/x.yml'], defaults_unconfirmed: true })
  // a bad stack_on of one entry stops the whole call before any write
  const good = read(b.state), had = b.launchers()
  b.edit(s => { s.issues[0].stack_on = { pr: 0 } })
  const badState = read(b.state)
  const bad = b.start()
  check('start: one bad entry of two -> exit 2, no launcher, no stack.json, the state byte for byte the same', bad.status === 2 && read(b.state) === badState && same(b.launchers(), had) && !existsSync(join(b.work, 'issue-2', 'stack.json')), bad)
  writeFileSync(b.state, good)
  // stack.json cannot be written: the call removes its launchers, and the next call works
  const stack = join(b.work, 'issue-2', 'stack.json')
  mkdirSync(stack)
  const blocked = b.start()
  check('start: a stack.json that cannot be written -> exit 2, no new launcher, the state the same', blocked.status === 2 && read(b.state) === good && same(b.launchers(), had), [blocked, b.launchers()])
  rmSync(stack, { recursive: true })
  // a later write fails: an earlier stack.json gets its old text back
  writeFileSync(stack, 'old stack', { mode: 0o600 })
  const second = join(b.launchDir, 'quest-20260101T0900-1-bot-4.js')
  mkdirSync(second)
  const restored = b.start()
  check('start: a later write fails -> exit 2, the earlier stack.json is back and the state the same', restored.status === 2 && read(stack) === 'old stack' && read(b.state) === good, [restored, read(stack)])
  rmSync(second, { recursive: true })
  rmSync(stack)
  // the issue folder of a stacked child must be private
  const childDir = join(b.work, 'issue-2')
  renameSync(childDir, `${childDir}.real`)
  symlinkSync(`${childDir}.real`, childDir)
  const linkedDir = b.start()
  check('start: a symlink as the issue folder of a stacked child -> exit 2, no write', linkedDir.status === 2 && linkedDir.err.includes('the issue folder') && read(b.state) === good && same(b.launchers(), had) && !existsSync(join(childDir, 'stack.json')), linkedDir)
  rmSync(childDir)
  renameSync(`${childDir}.real`, childDir)
  // an orphan at the expected name is replaced
  writeFileSync(join(b.launchDir, 'quest-20260101T0900-2-build-3.js'), 'old')
  const s3 = b.start()
  check('replay: after the cause is removed, the child build and the parent bot start', s3.status === 0 && J(s3.out.start.map(e => [e.n, e.kind])) === J([[2, 'build'], [1, 'bot']]) && read(s3.out.start[0].launcher).startsWith('export const meta'), s3)
  check('replay: stack.json of the child', same(JSON.parse(read(stack)), { n: 1, pr: 101, branch: 'fix/1', head: H('1') }))
  const wantChild = Object.assign(base(b, issueArgs({ n: 2, title: 'two', url: 'u2', external: true, plan_comment_ids: [22], base: 'fix/1', stack_on: { n: 1, pr: 101, branch: 'fix/1', head: H('1'), shared: ['a.js'] } })), { stop_after: null, used: { quest: { calls: 20, usd: 4, minutes: 0 }, run: { calls: 60, usd: 12, minutes: 30 } }, budget_share: { usd: 24, agents: 120, minutes: 210 }, batch_branches: ['fix/1'] })
  const wantBot = Object.assign(base(b, issueArgs(Object.assign({}, ONE_ARGS, { plan_comment_ids: [11], branch: 'fix/1', pr: 101, pr_state: 'OPEN', sync_resolved: ['.github/x.yml'], defaults_unconfirmed: true, overlaps: 4 }))), { stop_after: null, used: { quest: { calls: 40, usd: 8, minutes: 12 }, run: { calls: 60, usd: 12, minutes: 30 } }, budget_share: { usd: 24, agents: 120, minutes: 210 }, trial_in: trial, batch_branches: ['fix/2'] })
  const child = await argsOf(s3.out.start[0].launcher), bot = await argsOf(s3.out.start[1].launcher)
  check('launcher: the stacked build args', same(child, wantChild), diff(child, wantChild))
  check('launcher: the bot args', same(bot, wantBot), diff(bot, wantBot))
  b.record(1, { n: 1, result: 'merged', use: { calls: 1, usd: 1 } })
  b.record(2, { n: 2, result: 'shipped', pr: 102, branch: 'fix/2', head: H('2'), round_limit: false, trial, use: { calls: 1, usd: 1 } })
  const s4 = b.start()
  b.record(2, { n: 2, result: 'handed-over', use: { calls: 1, usd: 0 } })
  const s5 = b.start()
  check('replay: the order of the flows, and done at the end', s4.status === 0 && s5.out.done === true && J(b.load().flows.map(f => `${f.n}:${f.kind}`)) === J(['1:plan', '2:plan', '1:build', '2:build', '1:bot', '2:bot']), [s4, s5])

  // #350: start gives the order lines, and merge_allowed of the state file reaches the schedule
  for (const merge of [false, true]) {
    const m = batch([1, 2, 3].map(k => ({ n: k, start: 'plan' })), merge ? { merge_allowed: true } : {})
    const first = m.start()
    for (const [k, files] of [[1, ['a.js']], [2, ['b.js']], [3, ['a.js', 'b.js']]]) m.record(k, { n: k, result: 'planned', files, plan_comment_ids: [k], branch: `fix/${k}`, use: { calls: 1, usd: 1 } })
    const s = m.start()
    const lines = (s.out.order || []).map(o => o.line)
    const got = s.out.start.map(e => e.n)
    check(`#350 start, merges ${merge}: order is [] before the plans end, then one line for each issue`, J(first.out.order) === '[]' && lines.length === 3, [first, s])
    if (merge) check('#350 start, merges on: #3 waits for #1 and #2', J(got) === '[1,2]' && lines[2].startsWith('#3 → waits until #1 and #2 end'), s)
    else {
      const third = await argsOf(s.out.start[2].launcher)
      check('#350 start, merges off: all three build; #3 has base null and overlaps 2', J(got) === '[1,2,3]' && third.issues[0].base === null && third.issues[0].overlaps === 2, [s, third.issues])
    }
  }

  // resumed, and full with --parallel
  const p = batch([{ n: 3, start: 'review', branch: 'fix/3', base: 'rel', overlaps: 9, fetch_base: true, external: false, accepted_defaults: 0 }, { n: 4, start: 'plan' }], { mode: 'parallel' })
  const ps = p.start()
  const res = await argsOf(ps.out.start[0].launcher), full = await argsOf(ps.out.start[1].launcher)
  const pShared = { parallel: true, stop_after: null, used: { quest: { calls: 0, usd: null, minutes: 0 }, run: { calls: 0, usd: null, minutes: 30 } }, budget_share: { usd: 30, agents: 150, minutes: 210 } }
  const wantRes = Object.assign(base(p, issueArgs({ n: 3, title: '', url: '', branch: 'fix/3', base: 'rel', overlaps: 9, fetch_base: true, accepted_defaults: 0 })), pShared, { sweep: true, batch_branches: [] })
  const wantFull = Object.assign(base(p, issueArgs({ n: 4, title: '', url: '' })), pShared, { batch_branches: ['fix/3'] })
  check('launcher: resumed and full --parallel args', ps.out.start.map(e => e.kind).join() === 'resumed,full' && same(res, wantRes) && same(full, wantFull), [diff(res, wantRes), diff(full, wantFull)])
  // a launcher that a flow names is never replaced
  p.edit(s => { s.flows = [{ n: 9, kind: 'plan', status: 'done', result: {}, launcher: join(p.launchDir, 'quest-20260101T0900-3-resumed-1.js') }] })
  const kept = read(p.state)
  const namedPath = join(p.launchDir, 'quest-20260101T0900-3-resumed-1.js')
  writeFileSync(namedPath, 'keep')
  const named = p.start()
  check('start: a launcher that a flow names is never replaced', named.status === 2 && named.err.includes('already names the launcher') && read(namedPath) === 'keep' && read(p.state) === kept, named)

  // the state file cannot be saved after the launchers are written
  if (process.getuid && process.getuid() !== 0) {
    const s = batch([{ n: 1, start: 'plan' }, { n: 2, start: 'plan' }])
    const before = read(s.state)
    chmodSync(s.work, 0o500)
    const failed = s.start()
    chmodSync(s.work, 0o700)
    check('start: a state file that cannot be saved -> exit 2, no launcher, the state the same', failed.status === 2 && s.launchers().length === 0 && read(s.state) === before, [failed, s.launchers()])
    check('start: after that cause is removed, it starts', s.start().status === 0 && s.launchers().length === 2)
  }

  // accept_defaults needs a real external flag
  for (const [name, value] of [['missing', undefined], ['the text true', 'true']]) {
    const x = batch([{ n: 1, start: 'plan' }])
    x.edit(s => { s.issues[0].external = value })
    const before = read(x.state)
    const y = x.start()
    check(`start: accept_defaults and external ${name} -> exit 2, no write`, y.status === 2 && y.err.includes('external must be true or false') && read(x.state) === before && x.launchers().length === 0, y)
  }

  // early questions and relaunch
  const early = (questions, use = { calls: 12, usd: 3, minutes: null }) => ({ n: 5, result: 'needs-answers', use, detail: { early: true, questions, files: ['a.js'], kind: 'code' } })
  const qs = [{ id: 'Q1', question: 'Which?', default: 'this' }]
  const stopped = (issueList, extra, quest) => { const x = batch(issueList, extra); x.start(); x.record(5, quest); return x }
  const five = [{ n: 5, start: 'plan', answers: [{ question: 'old', answer: 'yes' }], external: false, accepted_defaults: 0 }]
  const e = stopped(five, {}, early(qs))
  const eState = read(e.state)
  const refused = e.start()
  check('start: an open early stop -> exit 2 with the line', refused.status === 2 && refused.err.includes('#5 has early questions: run relaunch, or record --closed') && read(e.state) === eState, refused)
  for (const [name, r] of [['a bad hash', e.relaunch(5, 'defaults', { sha: 'xyz' })], ['a bad stamp', e.relaunch(5, 'defaults', { stamp: '../x' })], ['a bad answers word', e.relaunch(5, 'maybe')]]) check(`relaunch: ${name} -> exit 2, no write`, r.status === 2 && read(e.state) === eState, r)
  const rl = e.relaunch(5, 'defaults')
  const ra = rl.status === 0 ? await argsOf(rl.out.launcher) : {}
  const wantRl = Object.assign(base(e, issueArgs({ n: 5, title: '', url: '', accepted_defaults: 0, answers: [five[0].answers[0], { id: 'Q1', question: 'Which?', answer: 'this' }], plan_ready: { files: ['a.js'], kind: 'code', questions: qs, plan_sha: H('c') } })), { run_stamp: '20260101T1000', accept_defaults: true, stop_after: 'plan', used: { quest: { calls: 12, usd: 3, minutes: 0 }, run: { calls: 12, usd: 3, minutes: 60 } }, budget_share: { usd: 57, agents: 288, minutes: 180 }, batch_branches: [] })
  check('relaunch defaults: the args, with the time from the first start of the batch', same(ra, wantRl), [rl, diff(ra, wantRl)])
  // #376: lock_stamp is the run-1 stamp in every workflow (the text of the lock); a relaunch has a new run_stamp and keeps it.
  check('relaunch: lock_stamp keeps the run-1 stamp while run_stamp is new', ra.run_stamp === '20260101T1000' && ra.lock_stamp === '20260101T0900', [ra.run_stamp, ra.lock_stamp])
  check('relaunch: after it, start works and nothing more starts', e.start().status === 0 && e.load().flows.length === 2)
  e.record(5, planRes(5, [55], { calls: 1, usd: 1, minutes: 2 }))
  const later = e.start()
  const la = later.status === 0 ? await argsOf(later.out.start[0].launcher) : { issues: [{}], used: {} }
  const li = la.issues[0]
  check('relaunch: the build keeps the stamp, the accepted answers and the use of both plan flows', la.run_stamp === '20260101T1000' && same(li.answers, wantRl.issues[0].answers) && li.plan_ready === null && same(li.plan_comment_ids, [55]) && same(la.used.quest, { calls: 13, usd: 4, minutes: 2 }), [later, la])
  // #371: a limit below the minimum starts the first workflow with all that is left (30); the test then sets its share to 10.
  const n = stopped(five, { budget: { max_usd: null, max_agents: 30, max_minutes: null }, mode: 'parallel' }, early([{ id: 'Q1', question: 'Which?', default: '' }]))
  n.edit(s => { s.flows[0].share.agents = 10 })
  const noDef = n.relaunch(5, 'defaults')
  check('relaunch: a question with no default -> exit 2', noDef.status === 2, noDef)
  const none = n.relaunch(5, 'none')
  const na = none.status === 0 ? await argsOf(none.out.launcher) : {}
  check('relaunch none --parallel: full with a null stop_after, the run-1 answers, ask_early false, null USD and minutes, a share never below 0', none.status === 0 && none.out.kind === 'full' && na.stop_after === null && na.ask_early === false && same(na.issues[0].answers, five[0].answers) && same(na.budget_share, { usd: null, agents: 0, minutes: null }) && n.load().budget.max_agents === 30, [none, na.budget_share])
  const c = stopped(five, {}, early(qs))
  check('record --closed: then start works', c.cli('record', '--n', '5', '--closed').status === 0 && c.load().flows[0].closed === true && c.start().status === 0 && c.cli('record', '--n', '5', '--closed').status === 2)

  // missing budget and append_only come from the charter file; present values win
  const w = batch([{ n: 1, start: 'plan' }], { budget: { max_usd: 6, max_agents: 7, max_minutes: null } })
  w.start()
  check('start: a present budget wins over the charter file', same(w.load().flows[0].share, { usd: 6, agents: 7, minutes: null }), w.load().flows)

  // record refusals: exit 2 and the state byte for byte the same
  const r = batch([{ n: 1, start: 'plan' }, { n: 2, start: 'plan' }])
  r.start()
  const used = r.output(planRes(1, [1], { calls: 1, usd: 1 }))
  r.cli('record', '--n', '1', '--output', used)
  r.edit(s => { s.flows.push({ n: 1, kind: 'build', status: 'running' }) })
  const rState = read(r.state)
  const refusals = [
    ['a wrong issue', r.record(2, planRes(1, [1], {}))],
    ['a file used two times', r.cli('record', '--n', '2', '--output', used)],
    ['no running flow', r.record(3, planRes(3, [1], {}))],
    ['a plan result for a build flow', r.record(1, planRes(1, [1], {}))],
    ['a file that is not JSON', r.cli('record', '--n', '2', '--output', r.put('x.json', 'nope'))],
    ['two forms', r.cli('record', '--n', '2', '--error', '--closed')],
    ['a group-writable output file', (() => { const p = r.output(planRes(2, [2], {})); chmodSync(p, 0o620); return r.cli('record', '--n', '2', '--output', p) })()],
    ['a symlink as output file', (() => { const p = r.output(planRes(2, [2], {})); symlinkSync(p, `${p}.link`); return r.cli('record', '--n', '2', '--output', `${p}.link`) })()],
  ]
  for (const [name, x] of refusals) check(`record: ${name} -> exit 2, state unchanged`, x.status === 2 && x.err.trim().split('\n').length === 1 && read(r.state) === rState, x)
  check('record: a top-level error records error', r.cli('record', '--n', '2', '--output', r.put('err.json', { result: { version: 2, error: 'bad args', quests: [] } })).out.result === 'error')
  check('record --error', r.cli('record', '--n', '1', '--error').out.result === 'error' && r.load().flows.every(f => f.status === 'done'))

  // --plan-only
  const po = batch([{ n: 1, start: 'plan' }])
  check('start --plan-only: a state with another mode -> exit 2', po.start('--plan-only').status === 2 && po.launchers().length === 0)
  po.edit(s => { s.mode = 'plan' })
  check('start --plan-only: a plan state starts the plan', po.start('--plan-only').status === 0 && po.launchers().length === 1)

  // refused before any write
  const refuse = (name, spoil) => {
    const x = batch([{ n: 1, start: 'plan' }])
    const dir = spoil(x) || x.launchDir
    const before = read(x.state)
    const y = x.cli('start', '--launch-dir', dir, '--now', NOW)
    check(`start refused: ${name}`, y.status === 2 && read(x.state) === before && readdirSync(x.launchDir).length === 0, y)
    chmodSync(x.work, 0o700)
  }
  const linked = (x, p) => { const to = `${p}.real`; renameSync(p, to); symlinkSync(to, p) }
  refuse('a launch folder that is a symlink', x => { const l = `${x.launchDir}-link`; symlinkSync(x.launchDir, l); return l })
  refuse('a group-writable launch folder', x => { chmodSync(x.launchDir, 0o770) })
  refuse('a group-writable work_dir', x => { chmodSync(x.work, 0o770) })
  refuse('a symlink as the state file', x => linked(x, x.state))
  refuse('a symlink as charter_file', x => linked(x, join(x.work, 'charter.json')))
  refuse('a symlink as contracts_file', x => linked(x, join(x.work, 'contracts.json')))
  refuse('a group-writable charter file', x => { chmodSync(join(x.work, 'charter.json'), 0o620) })
  refuse('a charter file in another folder', x => { const out = join(x.launchDir, '..', 'c.json'); writeFileSync(out, J(CHARTER), { mode: 0o600 }); x.edit(s => { s.run.charter_file = out }) })
  refuse('an empty contracts file', x => { x.put('contracts.json', '') })
  refuse('a bad contracts object', x => { x.put('contracts.json', { build: {} }) })
  refuse('a work_dir that is not the folder of the state file', x => { x.edit(s => { s.run.work_dir = x.launchDir }) })
  refuse('../x as the stamp', x => { x.edit(s => { s.run.run_stamp = '../x' }) })
  refuse('../x as n', x => { x.edit(s => { s.issues[0].n = '../x' }) })

  // quest_issue.mjs
  const helper = join(dirname(path), 'quest_issue.mjs')
  const top = realpathSync(mkdtempSync(join(tmpdir(), 'qi-')))
  tmps.push(top)
  const folder = name => { const d = join(top, name); mkdirSync(d, { mode: 0o700, recursive: true }); return d }
  const issue = J({ number: 7, title: 't', comments: [{ authorAssociation: 'OWNER', body: 'kept' }, { authorAssociation: 'NONE', body: 'SECRET-TEXT' }] })
  const qi = (dir, input) => spawnSync('node', [helper, '--association', 'OWNER', '--dir', dir], { input, encoding: 'utf8' })
  const open = folder('open/issue-7')
  chmodSync(open, 0o770)
  const openRun = qi(open, issue)
  check('quest_issue: a group-writable issue folder -> exit 2, nothing written', openRun.status === 2 && readdirSync(open).length === 0, openRun)
  const d7 = folder('issue-7')
  const okRun = qi(d7, issue)
  const saved = okRun.status === 0 ? JSON.parse(read(join(d7, 'issue.json'))) : {}
  check('quest_issue: an untrusted comment is dropped and counted, and no file or output holds its text', saved.comments.length === 1 && saved.dropped_comments === 1 && saved.author_association === 'OWNER' && readdirSync(d7).join() === 'issue.json' && !read(join(d7, 'issue.json')).includes('SECRET') && !`${okRun.stdout}${okRun.stderr}`.includes('SECRET') && (statSync(join(d7, 'issue.json')).mode & 0o777) === 0o600, okRun)
  const link = folder('sym/issue-7')
  writeFileSync(join(top, 'target'), 'keep')
  symlinkSync(join(top, 'target'), join(link, 'issue.json'))
  for (const [name, dir, input] of [['another number', folder('issue-8'), issue], ['not an issue folder', folder('other'), issue], ['a symlink target', link, issue], ['empty input', folder('empty/issue-7'), ''], ['bad JSON', folder('json/issue-7'), '{']]) {
    const x = qi(dir, input)
    check(`quest_issue: ${name} -> exit 2, no write`, x.status === 2 && read(join(top, 'target')) === 'keep' && (name === 'a symlink target' || readdirSync(dir).length === 0), x)
  }

  // ---- #371: the minimum, the wait and the warning through the CLI ----
  {
    const { loadPure } = await import(pathToFileURL(join(dirname(path), 'quest_pure.mjs')).href)
    const { roundMix, mixCalls } = loadPure(['roundMix', 'mixCalls'])
    const rv = CONTRACTS.review
    const shipped = mixCalls(roundMix(Math.max(rv.council.plan.length, rv.council.build.length), rv.panel.max_in_loop))
    check('#371 RESERVE_CALLS is the calls of one round of the shipped review contract', shipped === RESERVE_CALLS, [shipped, RESERVE_CALLS])
    const shipRes = (n, calls) => ({ n, result: 'shipped', pr: 100 + n, branch: `fix/${n}`, head: H('1'), round_limit: false, trial, use: { calls, usd: 0, minutes: 1 } })
    const plan = (b, n, files, calls) => b.record(n, { n, result: 'planned', files, plan_comment_ids: [n], use: { calls, usd: 0, minutes: 1 } })
    const lim = max => ({ budget: { max_usd: null, max_agents: max, max_minutes: null } })
    // two review.extra_angles raise the reserve to 15: a build with 91 free (it needs 92) is held, and the batch ends with one line
    for (const [name, extra, want] of [['two extra angles', [{ key: 'x1', role: 'general-purpose', angle: 'a', stage: 'build' }, { key: 'x2', role: 'general-purpose', angle: 'b', stage: 'build' }], 92], ['no extra angle', [], 90]]) {
      const b = batch([{ n: 1, start: 'plan' }], lim(100))
      b.put('charter.json', Object.assign({}, CHARTER, { review: { extra_angles: extra } }))
      b.start()
      plan(b, 1, ['a.js'], 9)
      const r = b.start()
      if (want === 92) check(`#371 ${name}: 91 agents free, the build needs 92, so it is held and the batch ends`, r.status === 0 && r.out.start.length === 0 && r.out.done === true && r.out.held.length === 0 && r.out.waits.length === 1 && r.out.waits[0].line.includes('its build needs 92'), r)
      else check(`#371 ${name}: 91 agents free, the build needs 90, so it starts`, r.status === 0 && r.out.start.length === 1 && r.out.start[0].kind === 'build' && r.out.done === false && r.out.held.length === 0, r)
    }
    // start holds one issue: no launcher and no flow for it; after a record the next start writes both
    {
      const b = batch([{ n: 1, start: 'plan' }, { n: 2, start: 'plan' }], lim(150))
      b.start()
      plan(b, 1, ['a.js'], 5)
      plan(b, 2, ['b.js'], 5)
      const r = b.start()
      const st = b.load()
      check('#371 start CLI: one build starts, the other is held with a line; no launcher and no flow for it', r.status === 0 && r.out.start.length === 1 && r.out.start[0].n === 1 && r.out.held.length === 1 && r.out.held[0].n === 2 && /waits for agents: 50 of 150 are free and it needs 90$/.test(r.out.held[0].line) && b.launchers().length === 3 && st.flows.filter(f => f.n === 2).length === 1 && r.out.done === false, [r, b.launchers()])
      b.record(1, { n: 1, result: 'handed-over', use: { calls: 30, usd: 0, minutes: 1 } })
      const r2 = b.start()
      const f2 = b.load().flows.filter(f => f.n === 2 && f.kind === 'build')
      check('#371 start CLI: after the record the held issue starts with a share of at least 90, held is []', r2.status === 0 && r2.out.start.length === 1 && r2.out.start[0].n === 2 && r2.out.held.length === 0 && b.launchers().length === 4 && f2.length === 1 && f2[0].share.agents >= 90, [r2, f2])
    }
    // a held stacked child: the parent bot starts first; later the child starts with its stack_on and its stack.json
    {
      const b = batch([{ n: 1, start: 'plan' }, { n: 2, start: 'plan' }], lim(170))
      b.start()
      plan(b, 1, ['a.js'], 5)
      plan(b, 2, ['a.js'], 5)
      const r1 = b.start()
      check('#371 stacked: the parent builds with stop_after ship and the child waits for it', r1.status === 0 && J(r1.out.start.map(e => [e.n, e.kind, e.stop_after])) === J([[1, 'build', 'ship']]), r1)
      b.record(1, shipRes(1, 26))
      const r2 = b.start()
      check('#371 stacked: the bot stage of the parent starts first and the build of the child is held, with no stack.json yet', r2.status === 0 && J(r2.out.start.map(e => [e.n, e.kind])) === J([[1, 'bot']]) && r2.out.held.length === 1 && r2.out.held[0].n === 2 && r2.out.done === false && !existsSync(join(b.work, 'issue-2', 'stack.json')), r2)
      b.record(1, { n: 1, result: 'handed-over', use: { calls: 10, usd: 0, minutes: 1 } })
      const r3 = b.start()
      const a3 = r3.status === 0 && r3.out.start.length === 1 ? await argsOf(r3.out.start[0].launcher) : { issues: [{}] }
      const sj = existsSync(join(b.work, 'issue-2', 'stack.json')) ? read(join(b.work, 'issue-2', 'stack.json')) : ''
      check('#371 stacked: after the bot stage the child starts with stack_on in its args and a stack.json', r3.out && r3.out.start.length === 1 && r3.out.start[0].n === 2 && r3.out.held.length === 0 && a3.issues[0].stack_on && a3.issues[0].stack_on.pr === 101 && a3.issues[0].base === 'fix/1' && J(JSON.parse(sj || '{}')) === J({ n: 1, pr: 101, branch: 'fix/1', head: H('1') }), [r3, a3.issues[0].stack_on, sj])
    }
    // a batch that runs out: the last start returns done with the lines
    {
      const b = batch([{ n: 1, start: 'plan' }, { n: 2, start: 'plan' }], lim(60))
      b.start()
      plan(b, 1, ['a.js'], 5)
      plan(b, 2, ['b.js'], 5)
      const r1 = b.start()
      check('#371 limit 60: the first build starts with the 50 that are left', r1.status === 0 && r1.out.start.length === 1 && b.load().flows.find(f => f.n === 1 && f.kind === 'build').share.agents === 50 && r1.out.held.length === 1, r1)
      b.record(1, { n: 1, result: 'handed-over', use: { calls: 40, usd: 0, minutes: 1 } })
      const r2 = b.start()
      check('#371 limit 60: the last start returns done with one waits line that says to raise the limit', r2.status === 0 && r2.out.done === true && r2.out.start.length === 0 && r2.out.held.length === 0 && r2.out.waits.length === 1 && r2.out.waits[0].line === '#2 → waits: 10 of 60 run agents are left and its build needs 90; raise budget.max_agents, then run /chaos:quest #2 again', r2)
    }
    // record: an --output with a top-level error counts 0 calls; --error stores no use
    {
      const b = batch([{ n: 1, start: 'plan' }], lim(200))
      b.start()
      const r = b.cli('record', '--n', '1', '--output', b.put('err.json', { version: 2, error: 'args bad', quests: [] }))
      const f = b.load().flows[0]
      check('#371 record: an --output with an error stores use calls 0, usd null, minutes 0', r.status === 0 && r.out.result === 'error' && J(f.result.use) === J({ calls: 0, usd: null, minutes: 0 }), [r, f])
      const c = batch([{ n: 1, start: 'plan' }], lim(200))
      c.start()
      c.cli('record', '--n', '1', '--error')
      check('#371 record: --error stores no use, so the share counts for the left agents', !('use' in c.load().flows[0].result) && c.load().flows[0].share.agents === 200, c.load().flows[0])
    }
    // the contracts file is checked before anything else: start and relaunch refuse a bad file and write nothing
    {
      const b = batch([{ n: 1, start: 'plan' }])
      b.put('contracts.json', '{}')
      const before = read(b.state)
      const r = b.start()
      check('#371 start: a bad contracts file -> exit 2, the line, no write', r.status === 2 && r.err.includes('the contracts file is not valid: ') && read(b.state) === before && b.launchers().length === 0, r)
      const e = stopped(five, {}, early(qs))
      e.put('contracts.json', '{}')
      const eb = read(e.state)
      const lc = e.launchers().length
      const x = e.relaunch(5, 'defaults')
      check('#371 relaunch: a bad contracts file -> exit 2, the line, no write', x.status === 2 && x.err.includes('the contracts file is not valid: ') && read(e.state) === eb && e.launchers().length === lc, x)
      const q = batch([{ n: 1, start: 'plan' }], { mode: 'sequential' })
      q.put('contracts.json', '{}')
      const y = q.start()
      check('#371 start --sequential: no check of the contracts, no start', y.status === 0 && y.out.single === true && y.out.start.length === 0 && J(y.out.held) === '[]', y)
    }
    // waits: the warning before the start
    {
      const w = (input, ...f) => spawnSync('node', [path, 'waits', '--state', J(input), ...f], { encoding: 'utf8' })
      const mk = (k, start, extra = {}) => Object.assign({ mode: 'default', merge_allowed: false, append_only: [], issues: Array.from({ length: k }, (_, i) => ({ n: i + 1, start, files: start === 'plan' ? null : [`f${i + 1}.js`] })) }, extra)
      const r8 = w(mk(8, 'capture', { max_agents: 500 }))
      const first = r8.stdout.split('\n')[0]
      check('#371 waits: 8 capture issues at 500 -> the warning is the first line, with the count and the raised limit', r8.status === 0 && first === 'Warning: 8 issues can need about 720 agents, and budget.max_agents is 500. Some issues can wait, or end before their build or bot stage. Run about 5 at a time, or raise budget.max_agents to 720 (at most 1000); this also raises the most that the run can cost.', r8.stdout)
      check('#371 waits: 5 capture issues at 500 need 450 -> no warning', !w(mk(5, 'capture', { max_agents: 500 })).stdout.includes('Warning'))
      const p5 = w(mk(5, 'plan', { max_agents: 500 })).stdout.split('\n')[0]
      check('#371 waits: 5 new issues with a plan need 550 -> a warning that suggests 4', p5.startsWith('Warning: 5 issues can need about 550 agents') && p5.includes('Run about 4 at a time'), p5)
      const sq = w(mk(8, 'capture', { max_agents: 500, mode: 'sequential' })).stdout.split('\n')
      check('#371 waits: sequential -> the other second sentence, then the normal line', sq[0].includes('Later issues can stop with budget.') && !sq[0].includes('Some issues can wait') && sq[1].startsWith('Expected wait: each quest starts after'), sq)
      const par = w(mk(8, 'capture', { max_agents: 500, mode: 'parallel' })).stdout.split('\n')
      check('#371 waits: parallel -> the warning, then the normal line', par[0].startsWith('Warning: 8 issues') && par[1] === 'Expected wait: none (--parallel)', par)
      check('#371 waits: no max_agents -> the output is the same as before, with no warning', w(mk(8, 'capture')).stdout === w(mk(8, 'capture', { max_agents: 5000 })).stdout && !w(mk(8, 'capture')).stdout.includes('Warning'))
      for (const bad of [0, 'x', -3, 1.5]) {
        const r = w(mk(2, 'capture', { max_agents: bad }))
        check(`#371 waits: max_agents ${J(bad)} -> exit 2, the fixed line`, r.status === 2 && r.stdout === '' && r.stderr.trim() === 'waits: the input is not valid', r)
      }
      const big = w(mk(20, 'plan', { max_agents: 500 })).stdout.split('\n')[0]
      check('#371 waits: a need above 1000 gives no raise advice, only the smaller batch', !big.includes('raise budget.max_agents') && big.includes('about 2200 agents') && big.includes('even 1000 agents (the most for budget.max_agents) are not enough'), big)
      const rv = w(mk(8, 'capture', { max_agents: 500, reserve: 20 })).stdout.split('\n')[0]
      check('#371 waits: a reserve of 20 in the input gives 8 x 97 = 776', rv.includes('about 776 agents'), rv)
      check('#371 waits: a bad reserve -> exit 2, the fixed line', w(mk(2, 'capture', { max_agents: 500, reserve: 0 })).status === 2)
    }
  }

  // the command text; each rule must fail on a changed copy
  const RULES = [
    'pass its exact text as the `script` input', 'run `record --state <state file> --n <n> --closed`', 'change the same `args` object as sub-items 5 to 7 say',
    'A line from a launcher starts with `[quest] `', 'Do this before you write the\n      contracts, the charter or the state file.', 'The refresh of `issue.json` fails: do not make the Workflow call for that launcher',
    'quest_batch.mjs" start --state <state file>', 'quest_batch.mjs" relaunch --state <state file>',
    'never write the file by hand, because the helper can refuse',
    'When the error line is `stdin is empty or not JSON`, `gh` failed: run the same',
    'Only when `node` is missing (`command -v node` prints nothing)', '`[ ! -L <dir>/issue.json ]` is true', 'the content of a refused file)',
    '`#<n> → stopped: issue-read-failed (gh gave no issue:', 'run the item 3\n   privacy check on `<dir>` again', 'is a regular\n   file or does not exist',
    'When that line shows again, this is not a refusal of', 'exits non-zero with any other line',
    'Then run `chmod 600 <dir>/issue.json`', 'skip the issue as `issue-file-refused`, with the name',
    'printf \'%s\\n\' "${CLAUDE_EFFORT:-}"', 'is not `low`, `medium`, `high`, `xhigh` or `max`', 'Print one line before the cost line: `Effort: <cli_effort> (from the CLI)', '`Effort: not known;', '  cli_effort: \'high\',', 'accept_defaults, call_usd, cli_effort, charter_file, contracts_file }`',
    '`{ mode, append_only, merge_allowed, max_agents, issues }`', 'A held issue is not an error', 'An issue with a `waits` line and no workflow result',
    '( umask 077; mkdir -p "${TMPDIR:-/tmp}/chaos-quest" "<work_dir>" "<dir>" "<dir>/plans" "<dir>/reviews" "<dir>/bot" )', '( umask 077; mkdir -p "<launch dir>" )',
  ]
  // [test, label, a line that must make a copy fail]
  const FORBIDDEN = [
    [t => t.includes('<work_dir>/quest.js'), 'copies quest.js', '<work_dir>/quest.js'],
    [t => /quest_batch\.mjs"? next --state/.test(t), 'next as the start step', 'quest_batch.mjs next --state x'],
    [t => t.includes('mkdir -m'), 'mkdir -m', 'mkdir -m 700 -p x'],
  ]
  const problems = text => RULES.filter(t => !text.includes(t)).concat(FORBIDDEN.filter(([test]) => test(text)).map(([, label]) => label))
  check('command text: the pinned rules of commands/quest.md', problems(questMd).length === 0, problems(questMd))
  for (const t of RULES) check(`command text: a copy without "${t.slice(0, 40)}" fails`, problems(questMd.split(t).join('')).length > 0)
  for (const [, label, bad] of FORBIDDEN) check(`command text: a copy with "${label}" fails`, problems(`${questMd}\n${bad}`).length > 0)
  for (const t of tmps) rmSync(t, { recursive: true, force: true })
}
console.log(`quest batch fixture: ${n - fails}/${n} checks passed`)
process.exit(fails ? 1 : 0)
JS
