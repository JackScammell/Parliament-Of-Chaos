#!/usr/bin/env bash
# ============================================================================
# Parliament of Chaos: test for src/workflows/quest_batch.mjs (#171)
#
# The batch schedule of /chaos:quest as pure functions: which issue is the parent of which, and which
# workflows start after each result. A replay of a 3-issue batch with fixed workflow results checks the
# start order. Needs node.
# ============================================================================
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
command -v node >/dev/null 2>&1 || { echo "ERROR: node is needed for the batch fixture"; exit 1; }
node --input-type=module - "$ROOT/src/workflows/quest_batch.mjs" <<'JS'
import { pathToFileURL } from 'node:url'
import { spawnSync } from 'node:child_process'
import { mkdtempSync, symlinkSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, dirname } from 'node:path'
const path = process.argv[2]
const { orderPlan, nextStep, parentGreen } = await import(pathToFileURL(path).href)
let fails = 0
let n = 0
const check = (name, cond, extra) => { n++; if (!cond) { fails++; console.log(`FAIL ${name}${extra === undefined ? '' : `: ${JSON.stringify(extra).slice(0, 400)}`}`) } }
const ord = (files, o) => orderPlan(files.map((f, i) => ({ n: i + 1, files: f })), o)
const stacks = r => JSON.stringify(r.map(x => x.stack_on))

// ---- order ----
check('order: [[a],[b],[a]] -> null, null, 1', stacks(ord([['a.js'], ['b.js'], ['a.js']])) === '[null,null,1]')
check('order: [[x],[x,y],[y]] -> null, 1, 2', stacks(ord([['x'], ['x', 'y'], ['y']])) === '[null,1,2]')
{
  const r = ord([['a.js'], ['b.js'], ['a.js', 'b.js']])
  check('order: #3 shares with two unrelated parents: not stacked, waits for #1 and #2', r[2].stack_on === null && JSON.stringify(r[2].waits_for) === '[1,2]', r)
  const r2 = ord([['x'], ['y'], ['x', 'y']])
  check('order: [[x],[y],[x,y]] -> #3 waits for #1 and #2', JSON.stringify(r2[2].waits_for) === '[1,2]' && r2[2].stack_on === null)
}
check('order: a CHANGELOG-only share -> no parent', ord([['CHANGELOG.md', 'a.js'], ['CHANGELOG.md', 'b.js']])[1].parents.length === 0)
check('order: a charter append_only path -> no parent', ord([['docs/log.md'], ['docs/log.md']], { appendOnly: ['docs/log.md'] })[1].parents.length === 0 && ord([['docs/log.md'], ['docs/log.md']])[1].stack_on === 1)
{
  const r = ord([['a.js'], [], ['b.js']])
  check('order: a file-less plan -> order #1, #3, #2, each after the one before, no stack', JSON.stringify(r.map(x => x.n)) === '[1,3,2]' && JSON.stringify(r.map(x => x.after)) === '[null,1,3]' && r.every(x => x.stack_on === null), r)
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
  const r = nextStep(st(issues3, flows))
  check('next: #3 waits for #1 and #2 while they build', kinds(r) === '["1:build:null","2:build:null"]', r.start)
  const f2 = flows.concat([{ n: 1, kind: 'build', status: 'done', result: { n: 1, result: 'handed-over', use: { calls: 1, usd: 0 } } }, { n: 2, kind: 'build', status: 'running' }])
  check('next: #3 still waits while #2 runs', nextStep(st(issues3, f2)).start.length === 0)
  const f3 = flows.concat([{ n: 1, kind: 'build', status: 'done', result: { n: 1, result: 'handed-over', use: { calls: 1, usd: 0 } } }, { n: 2, kind: 'build', status: 'done', result: { n: 2, result: 'handed-over', use: { calls: 1, usd: 0 } } }])
  const g = nextStep(st(issues3, f3))
  check('next: #3 starts from the run base with the overlaps hint after both end', kinds(g) === '["3:build:null"]' && g.start[0].base === null && g.start[0].overlaps === 2 && g.start[0].stack_on === null, g.start)
}
{
  // a plan that stopped in the plan wave ends there and nobody waits for it
  const flows = [{ n: 1, kind: 'plan', status: 'done', result: { n: 1, result: 'needs-answers', use: { calls: 5, usd: 1 } } }, { n: 2, kind: 'plan', status: 'done', result: planned(2, ['a.js']) }, { n: 3, kind: 'plan', status: 'done', result: planned(3, ['b.js']) }]
  check('next: a stopped plan is left out; the others build at once', kinds(nextStep(st(issues3, flows))) === '["2:build:null","3:build:null"]')
  const nofiles = [1, 2, 3].map((k, i) => ({ n: k, kind: 'plan', status: 'done', result: planned(k, [['a.js'], [], ['b.js']][i]) }))
  const r = nextStep(st(issues3, nofiles))
  check('next: a plan with no file list -> one build at a time, in the old order', kinds(r) === '["1:build:null"]', r.start)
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
  const w = nextStep(st(four, wf))
  check('next: #4 waits for blocked #2 and ended #3 -> it builds from the run base with the overlaps hint', kinds(w) === '["4:build:null"]' && w.start[0].base === null && w.start[0].overlaps === 3 && w.waits.map(x => x.n).join() === '2', w)
  // an issue shipped but its bot workflow has not started: a waiting issue does not start in the same call
  const sh = pl([['a', 'c'], ['b'], ['c'], ['a', 'b']])
  const f = sh.concat([{ n: 1, kind: 'build', status: 'done', result: shipped(1) }, { n: 2, kind: 'build', status: 'done', result: { n: 2, result: 'handed-over', use: { calls: 1, usd: 0 } } }])
  const g = nextStep(st(four, f))
  check('next: #4 does not start in the call that starts the bot workflow of #1', g.start.some(s => s.n === 1 && s.kind === 'bot') && !g.start.some(s => s.n === 4), g.start)
  const f2 = f.concat([{ n: 1, kind: 'bot', status: 'running' }])
  check('next: #4 still waits while the bot workflow of #1 runs', !nextStep(st(four, f2)).start.some(s => s.n === 4))
  const f3 = f.concat([{ n: 1, kind: 'bot', status: 'done', result: { n: 1, result: 'merged', use: { calls: 1, usd: 0 } } }])
  const g3 = nextStep(st(four, f3))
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
  const run = { n: 3, kind: 'resumed', status: 'running', share: { usd: 20, agents: 400 } }
  const r = nextStep(st([{ n: 1, start: 'plan' }, { n: 2, start: 'plan' }, { n: 3, start: 'bot' }], done.concat([run])))
  const usd = r.start.reduce((a, s) => a + s.budget_share.usd, 0) + 20 + 2 * 1
  const ag = r.start.reduce((a, s) => a + s.budget_share.agents, 0) + 400 + 2 * 10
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
console.log(`quest batch fixture: ${n - fails}/${n} checks passed`)
process.exit(fails ? 1 : 0)
JS
