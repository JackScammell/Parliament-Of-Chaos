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
  const bad = spawnSync('node', [path, 'next'], { encoding: 'utf8' })
  check('next CLI: no --state -> exit 2', bad.status === 2)
}
console.log(`quest batch fixture: ${n - fails}/${n} checks passed`)
process.exit(fails ? 1 : 0)
JS
