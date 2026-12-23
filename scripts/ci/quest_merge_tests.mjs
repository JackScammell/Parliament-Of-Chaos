#!/usr/bin/env node
// Parliament of Chaos — offline tests for src/workflows/quest_merge.mjs (/chaos:quest-merge, #351).
//
// Real git with a local bare origin, a fake gh that keeps pull request state in a JSON file and really
// merges in the bare repository, and a git wrapper that logs each call. No network and no real sleep.
// Run only by quest_merge_fixture.sh. Usage: node scripts/ci/quest_merge_tests.mjs <work folder>
import { execFile, execFileSync } from 'node:child_process'
import { chmodSync, cpSync, existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { promisify } from 'node:util'
import { joinChangelog } from '../../src/workflows/changelog_join.mjs'
import { approveRefusal, askReasons, checkRows, DEF_READ, judge, LIMIT_MARK, orderList, PROT_NOTE, readTrial, safeName, STACK_RE } from '../../src/workflows/quest_merge.mjs'
import { loadPure } from '../../src/workflows/quest_pure.mjs'

const ROOT = fileURLToPath(new URL('../..', import.meta.url))
const SCRIPT = join(ROOT, 'src/workflows/quest_merge.mjs')
const WORK = process.argv[2]
// The git binary itself: on a Mac, /usr/bin/git is a slow shim and these tests start git very often.
const REAL_GIT = join(execFileSync('git', ['--exec-path'], { encoding: 'utf8' }).trim(), 'git')
const exec = promisify(execFile)
const R = loadPure(['resolveCharter', 'trialMarkdown', 'ROUND_LIMIT_MARK'])

let checks = 0
let failures = 0
function check(name, cond, extra) {
  checks++
  if (cond) return
  failures++
  console.log(`FAIL ${name}${extra === undefined ? '' : `: ${JSON.stringify(extra).slice(0, 600)}`}`)
}
const same = (name, got, want) => check(name, JSON.stringify(got) === JSON.stringify(want), { got, want })

// ---------- the fake gh ----------
const FAKE_GH = `const { execFileSync } = require('node:child_process')
const fs = require('node:fs')
const file = process.env.FAKE_GH_STATE
const s = JSON.parse(fs.readFileSync(file, 'utf8'))
const a = process.argv.slice(2)
const save = () => fs.writeFileSync(file, JSON.stringify(s))
const git = (...x) => execFileSync(${JSON.stringify(REAL_GIT)}, ['-C', s.origin, ...x], { encoding: 'utf8', stdio: ['pipe', 'pipe', 'pipe'] }).trim()
const tryGit = (...x) => { try { return git(...x) } catch (e) { return '' } }
const out = v => process.stdout.write(typeof v === 'string' ? v : JSON.stringify(v))
const lines = list => out(list.map(x => JSON.stringify(x)).join('\\n'))
const die = (code, text) => { process.stderr.write(text + '\\n'); process.exit(code) }
const opt = n => a[a.indexOf(n) + 1]
const headOf = p => {
  const live = p.state === 'OPEN' && tryGit('rev-parse', '--verify', '-q', 'refs/heads/' + p.branch)
  if (live && live !== p.head) { p.prevHead = p.head; p.head = live; git('update-ref', 'refs/pull/' + p.number + '/head', live); save() }
  return p.head
}
const filesOf = p => git('diff', '--name-status', '-M', 'refs/heads/' + p.base + '...' + headOf(p)).split('\\n').filter(Boolean).map(l => {
  const [kind, x, y] = l.split('\\t')
  return kind[0] === 'R' ? { filename: y, previous_filename: x } : { filename: x, previous_filename: null }
}).concat(p.extraFiles || [])
const pr = n => s.prs[n] || die(1, 'no such pull request ' + n)
fs.appendFileSync(process.env.CALL_LOG, ['gh', ...a].join('\\t').replace(/\\n/g, ' ') + '\\n')
const api = a[0] === 'api' ? a[1] : ''
let m
if (api === 'user') out(s.user + '\\n')
else if (/\\/actions\\/workflows\\/review-bot.yml$/.test(api)) out('Review bot\\n')
else if ((m = api.match(/\\/pulls\\/(\\d+)\\/files$/))) lines(filesOf(pr(m[1])))
else if ((m = api.match(/\\/pulls\\/(\\d+)\\/reviews$/))) lines(pr(m[1]).reviews)
else if ((m = api.match(/\\/pulls\\/(\\d+)\\/reviews\\/\\d+\\/comments$/))) lines(pr(m[1]).inline || [])
else if ((m = api.match(/\\/collaborators\\/([^/]+)\\/permission$/))) out((s.perms[m[1]] || 'read') + '\\n')
else if (a[0] === 'pr' && a[1] === 'view') {
  const p = pr(a[2])
  if (p.readError) die(1, 'HTTP 502')
  let head = headOf(p)
  // GitHub can show the head from before a push for a moment.
  if (p.staleReads > 0 && p.prevHead) { p.staleReads--; head = p.prevHead; save() }
  const plan = p.viewPlan && p.viewPlan.length ? p.viewPlan.shift() : 'ok'
  if (p.viewPlan) save()
  if (plan === 'error') die(1, 'HTTP 502')
  let checks = p.checks[head] || p.next
  if (!p.checks[head] && p.pendingReads > 0) { p.pendingReads--; save(); checks = checks.map(c => ({ ...c, status: 'IN_PROGRESS', conclusion: '' })) }
  out({
    number: p.number, state: p.state, isDraft: p.draft, author: { login: p.author }, baseRefName: p.base, headRefName: p.branch, headRefOid: head,
    isCrossRepository: p.cross, body: p.body, comments: p.comments, reviewDecision: p.decision, statusCheckRollup: checks,
    changedFiles: p.state === 'OPEN' ? filesOf(p).length : 1, mergeable: 'MERGEABLE', mergeCommit: p.mergeSha && plan !== 'nocommit' ? { oid: p.mergeSha } : null, title: p.title,
  })
} else if (a[0] === 'pr' && a[1] === 'list') {
  out(JSON.stringify(Object.values(s.prs).filter(p => p.branch === opt('--head') && (opt('--state') !== 'merged' || p.state === 'MERGED')).map(p => ({ number: p.number, state: p.state }))))
} else if (a[0] === 'issue' && a[1] === 'view') out({ closedByPullRequestsReferences: (s.closing || {})[a[2]] || [] })
else if (a[0] === 'pr' && a[1] === 'edit' && a.includes('--base')) {
  const p = pr(a[2])
  if (p.failEdit) die(1, 'GraphQL: cannot change the base')
  if (!p.ignoreEdit) { p.base = opt('--base'); save() }
} else if (a[0] === 'pr' && a[1] === 'merge') {
  const p = pr(a[2])
  if (!a.includes('--match-head-commit')) die(99, 'fake gh: a merge needs --match-head-commit')
  if (p.moveOnMerge) { const h = headOf(p); git('update-ref', 'refs/heads/' + p.branch, git('commit-tree', h + '^{tree}', '-p', h, '-m', 'other push')) }
  const head = headOf(p)
  if (p.state !== 'OPEN' || opt('--match-head-commit') !== head) die(1, 'GraphQL: Head branch was modified')
  if (p.refuseMerge) die(1, 'GraphQL: Branch protection refused the merge')
  if (p.silentMerge) process.exit(0)
  const base = git('rev-parse', 'refs/heads/' + p.base)
  const behind = Object.values(s.prs).filter(x => x.state === 'OPEN' && x.number !== p.number && !tryGit('rev-list', '--count', 'refs/heads/' + x.branch + '..' + base).match(/^0$/)).map(x => x.number)
  s.merges.push({ pr: p.number, behind })
  const tree = git('merge-tree', '--write-tree', base, head).split('\\n')[0]
  const parents = a.includes('--merge') ? ['-p', base, '-p', head] : ['-p', base]
  p.mergeSha = git('commit-tree', tree, ...parents, '-m', 'merge #' + p.number)
  if (a.includes('--rebase')) {
    let tip = base
    for (const c of git('rev-list', '--reverse', '--no-merges', base + '..' + head).split('\\n')) {
      tip = git('commit-tree', git('merge-tree', '--write-tree', '--merge-base=' + c + '^', tip, c).split('\\n')[0], '-p', tip, '-m', 'rebase #' + p.number)
    }
    p.mergeSha = tip
  }
  p.viewPlan = p.afterMergeViews
  if (p.markAfterMerge) fs.writeFileSync(process.env.MARKS + '/' + p.markAfterMerge, '')
  git('update-ref', 'refs/heads/' + p.base, p.mergeSha)
  p.state = 'MERGED'
  if (s.deleteBranch) {
    for (const x of Object.values(s.prs)) if (x.base === p.branch) x.base = p.base
    git('update-ref', '-d', 'refs/heads/' + p.branch)
  }
  save()
  if (s.killAfterMerge) { s.killAfterMerge = false; save(); process.kill(process.ppid, 'SIGKILL') }
} else die(99, 'fake gh: unknown call ' + a.join(' '))
`

// The git wrapper: log, then run the real git. A marker file makes one push fail in a named way.
const FAKE_GIT = `#!/bin/sh
{ printf git; for a; do printf '\\t%s' "$a" | tr '\\n' ' '; done; printf '\\n'; } >> "$CALL_LOG"
if [ "$1" = --version ] && [ -n "$FAKE_GIT_VERSION" ]; then echo "git version $FAKE_GIT_VERSION"; exit 0; fi
if [ "$3" = fetch ]; then
  if [ -f "$MARKS/fail-fetch" ]; then rm "$MARKS/fail-fetch"; echo 'fatal: the remote hung up' >&2; exit 1; fi
  if [ -f "$MARKS/kill-on-fetch" ]; then rm "$MARKS/kill-on-fetch"; kill -9 $PPID; exit 1; fi
fi
if [ "$3" = push ]; then
  if [ -f "$MARKS/push-refused" ] && grep -qF -- "$(cat "$MARKS/push-refused")" <<EOF
$*
EOF
  then echo 'remote: rejected by a rule' >&2; exit 1; fi
  if [ -f "$MARKS/delete-before-push" ]; then "${REAL_GIT}" -C "$ORIGIN" update-ref -d "refs/heads/$(cat "$MARKS/delete-before-push")"; fi
  if [ -f "$MARKS/kill-after-push" ]; then rm "$MARKS/kill-after-push"; "${REAL_GIT}" "$@"; kill -9 $PPID; exit 1; fi
fi
exec "${REAL_GIT}" "$@"
`

const BIN = join(WORK, 'bin')
mkdirSync(BIN, { recursive: true })
// The node path can hold a space, which a shebang line cannot: a small sh wrapper starts the fake gh.
writeFileSync(join(WORK, 'gh.cjs'), FAKE_GH)
for (const [name, text] of [['gh', `#!/bin/sh\nexec "${process.execPath}" "${join(WORK, 'gh.cjs')}" "$@"\n`], ['git', FAKE_GIT]]) { writeFileSync(join(BIN, name), text); chmodSync(join(BIN, name), 0o755) }
const GIT_ENV = {
  // A real gh that a broken PATH finds must reach no host.
  ...process.env, GH_HOST: 'github.invalid', GH_TOKEN: 'none', GH_CONFIG_DIR: join(WORK, 'gh-config'), GIT_CONFIG_GLOBAL: '/dev/null', GIT_CONFIG_NOSYSTEM: '1',
  GIT_AUTHOR_NAME: 't', GIT_AUTHOR_EMAIL: 't@example.invalid', GIT_COMMITTER_NAME: 't', GIT_COMMITTER_EMAIL: 't@example.invalid',
}
const sh = async (cwd, ...args) => (await exec(REAL_GIT, ['-C', cwd, ...args], { env: GIT_ENV })).stdout.trim()
function put(dir, files) {
  for (const [path, text] of Object.entries(files)) {
    if (text === null) { rmSync(join(dir, path)); continue }
    mkdirSync(dirname(join(dir, path)), { recursive: true })
    writeFileSync(join(dir, path), text)
  }
}

const LOG0 = '# Changelog\n\n## [Unreleased]\n\n## [1.0]\n\n- first\n'
const logWith = entry => LOG0.replace('## [Unreleased]\n', `## [Unreleased]\n\n### Added\n\n- ${entry}\n`)
const APPROVE = 'Review bot\n\n**Verdict:** APPROVE'
const OK_CHECK = { workflowName: 'Gate', name: 'test', status: 'COMPLETED', conclusion: 'SUCCESS', startedAt: '2026-01-01T00:00:00Z' }
const BOT_CHECK = { workflowName: 'Review bot', name: 'review', status: 'COMPLETED', conclusion: 'SUCCESS', startedAt: '2026-01-01T00:00:00Z' }

const TEMPLATE = join(WORK, 'template')
async function template() {
  mkdirSync(TEMPLATE)
  await sh(TEMPLATE, 'init', '-q', '--bare', '-b', 'main', 'origin.git')
  await sh(TEMPLATE, 'clone', '-q', 'origin.git', 'repo')
  const repo = join(TEMPLATE, 'repo')
  put(repo, { 'CHANGELOG.md': LOG0, 'a.txt': 'one\ntwo\nthree\n', '.github/workflows/ci.yml': 'name: ci\n' })
  await sh(repo, 'add', '-A')
  await sh(repo, 'commit', '-qm', 'first')
  await sh(repo, 'push', '-q', 'origin', 'HEAD:main')
}

let worlds = 0
async function world({ charter = {}, deleteBranch = false } = {}) {
  const dir = join(WORK, `w${++worlds}`)
  cpSync(TEMPLATE, dir, { recursive: true })
  const origin = join(dir, 'origin.git'), repo = join(dir, 'repo'), marks = join(dir, 'marks')
  mkdirSync(marks)
  await sh(repo, 'remote', 'set-url', 'origin', origin)
  const ghFile = join(dir, 'gh.json'), log = join(dir, 'calls.log'), stateFile = join(dir, 'quest-merge-t.json')
  writeFileSync(log, '')
  writeFileSync(join(dir, 'charter.json'), JSON.stringify(charter))
  writeFileSync(ghFile, JSON.stringify({ origin, user: 'me', perms: { boss: 'write' }, prs: {}, merges: [], deleteBranch }))
  const env = { ...GIT_ENV, PATH: `${BIN}:${process.env.PATH}`, FAKE_GH_STATE: ghFile, CALL_LOG: log, MARKS: marks, ORIGIN: origin, CHAOS_QM_POLL_MS: '0', CHAOS_QM_MARGIN_MS: '0' }
  const w = { dir, origin, repo, marks, log, stateFile, env, issues: [] }
  const gh = () => JSON.parse(readFileSync(ghFile, 'utf8'))
  w.gh = gh
  w.set = (n, patch) => { const s = gh(); Object.assign(n ? s.prs[n] : s, patch); writeFileSync(ghFile, JSON.stringify(s)) }
  // A commit on a branch; `from` starts the branch there.
  w.commit = async (branch, files, from) => {
    await sh(repo, 'fetch', '-q', 'origin')
    await sh(repo, 'checkout', '-q', '-f', '--detach', `origin/${from || branch}`)
    put(repo, files)
    await sh(repo, 'add', '-A')
    await sh(repo, 'commit', '-qm', `change ${branch}`)
    await sh(repo, 'push', '-q', 'origin', `HEAD:refs/heads/${branch}`)
    return sh(repo, 'rev-parse', 'HEAD')
  }
  w.pr = async (n, files, { base = 'main', body = '', ...more } = {}) => {
    const issue = n + 100, branch = `issue-${issue}-x`
    const head = await w.commit(branch, files || { [`f${n}.txt`]: `${n}\n` }, base)
    await sh(origin, 'update-ref', `refs/pull/${n}/head`, head)
    const s = gh()
    const up = Object.values(s.prs).find(p => p.branch === base)
    s.prs[n] = {
      number: n, branch, base, head, state: 'OPEN', draft: false, author: 'me', cross: false, title: `change ${n}`,
      body: `Closes #${issue}\n${up ? `Stacked on #${up.number}.\n` : ''}${body}`, comments: [], decision: '',
      reviews: [{ id: 1, login: 'github-actions[bot]', state: 'COMMENTED', commit_id: head, body: APPROVE }],
      checks: { [head]: [OK_CHECK, BOT_CHECK] }, next: [OK_CHECK], ...more,
    }
    writeFileSync(ghFile, JSON.stringify(s))
    w.issues.push(issue)
    return head
  }
  w.run = async (args, extra = {}) => {
    let code = 0, stdout = '', stderr = ''
    try { ({ stdout, stderr } = await exec(process.execPath, [SCRIPT, ...args], { env: { ...env, ...extra } })) } catch (e) { code = e.code ?? e.signal; stdout = e.stdout; stderr = e.stderr }
    return { code, stderr, rows: stdout.split('\n').filter(Boolean).map(l => JSON.parse(l)) }
  }
  w.read = async extra => {
    // Each run of the command has its own new state file.
    rmSync(stateFile, { force: true })
    const r = await w.run(['read', '--repo', 'o/r', '--repo-path', repo, '--base', 'main', '--charter', join(dir, 'charter.json'), '--issues', ...w.issues.map(String), '--state', stateFile], extra)
    r.by = Object.fromEntries(r.rows.filter(x => x.pr).map(x => [x.pr, x]))
    r.ready = (r.rows.find(x => x.summary) || {}).ready || []
    return r
  }
  w.approve = async (r, skip = []) => {
    for (const n of r.ready.filter(n => !skip.includes(n))) {
      const a = await w.run(['approve', '--state', stateFile, '--pr', String(n), '--head', r.by[n].head, ...(r.by[n].ask.length ? ['--named'] : [])])
      check(`approve #${n}`, a.code === 0, a)
    }
  }
  w.step = async (extra, wait = '0') => w.run(['step', '--state', stateFile, '--wait-seconds', wait], extra)
  w.drive = async ({ extra, before, max = 40, events = [] } = {}) => {
    for (let i = 0; i < max; i++) {
      if (before) await before(i)
      const r = await w.step(extra)
      if (r.code !== 0) return { events, status: `exit ${r.code}`, stderr: r.stderr }
      events.push(...r.rows[0].events)
      if (r.rows[0].status !== 'more') return { events, status: r.rows[0].status }
    }
    return { events, status: 'no end' }
  }
  w.merge = async ({ skip, ...opts } = {}) => { const r = await w.read(); await w.approve(r, skip); return { read: r, ...await w.drive(opts) } }
  w.calls = () => readFileSync(log, 'utf8').split('\n').filter(Boolean).map(l => l.split('\t'))
  w.merged = () => gh().merges.map(m => m.pr)
  w.mergeCalls = () => w.calls().filter(c => c[0] === 'gh' && c[1] === 'pr' && c[2] === 'merge').length
  w.pushes = () => w.calls().filter(c => c[0] === 'git' && c[3] === 'push').map(c => c[6].split(':')[1].replace('refs/heads/issue-', ''))
  w.tip = branch => sh(origin, 'rev-parse', `refs/heads/${branch}`)
  w.show = (branch, path) => sh(origin, 'show', `refs/heads/${branch}:${path}`)
  return w
}
const codes = (events, n) => events.filter(e => e.pr === n).map(e => e.code)
const branch = n => `issue-${n + 100}-x`

// ---------- 1, 2: order, updates and child targets ----------
async function orderCase() {
  const w = await world()
  await w.pr(1)
  await w.pr(2)
  await w.pr(3, null, { base: branch(2) })
  await w.pr(4, null, { base: branch(3) })
  await w.pr(5)
  w.issues = [104, 101, 103, 105, 102]
  await w.commit('main', { 'moved.txt': 'x\n' })
  const run = await w.merge()
  same('1: parents come first, else the given order', run.read.ready, [2, 3, 4, 1, 5])
  same('1: all merge in that order', w.merged(), [2, 3, 4, 1, 5])
  check('1: done', run.status === 'done', run)
  same('1: a moved base: the first pull request is updated before its merge', codes(run.events, 2), ['updated', 'merged'])
  check('1: each open branch holds the new base after each merge', w.gh().merges.slice(1).every(m => !m.behind.length), w.gh().merges)
  same('2: the script changes the child target', codes(run.events, 3).filter(c => c === 'retargeted'), ['retargeted'])

  const g = await world({ deleteBranch: true })
  await g.pr(1)
  await g.pr(2, null, { base: branch(1) })
  const got = await g.merge()
  same('2: a target that GitHub changed is accepted', [g.merged(), codes(got.events, 2).includes('retargeted'), g.calls().some(c => c[2] === 'edit')], [[1, 2], false, false])

  const m = await world()
  await m.pr(1)
  let k = 0
  const moving = await m.merge({ before: () => m.commit('main', { 'm.txt': `${k++}\n` }) })
  same('1: the base moves each time', codes(moving.events, 1), ['updated', 'updated', 'updated', 'base-moving'])
  check('1: base-moving: no merge', m.mergeCalls() === 0)
}

// ---------- 3, 17: approve and the reasons (tables) ----------
const trialOf = (over, mode = 'checks') => R.trialMarkdown({ skipped: false, status: 'pass', head: 'abc1234', evidence: [{ summary: 'checks 1/1 pass', checks: [{ i: 1, status: 'pass', seconds: 4 }], steps: [], scroll: [], shots: [] }], ...over }, { checks: { commands: ['npm test | tee x'] }, trial: { mode } })
const trialEv = ev => ({ evidence: [{ summary: 'checks 1/1 pass', checks: [{ i: 1, status: 'pass', seconds: 4 }], steps: [], scroll: [], shots: [], ...ev }] })
function reasonTables() {
  const entry = { ready: true, head: 'a'.repeat(40), asks: [] }
  const rows = [
    ['not in the state', undefined, {}, /not in the state/],
    ['not ready', { ...entry, ready: false }, {}, /not mark/],
    ['another head', entry, { head: 'b'.repeat(40) }, /head differs/],
    ['no --named', { ...entry, asks: ['x'] }, {}, /by name/],
    ['named', { ...entry, asks: ['x'] }, { named: true }, /^$/],
    ['plain', entry, {}, /^$/],
  ]
  for (const [name, e, o, want] of rows) check(`3: approve: ${name}`, want.test(approveRefusal(e, { head: entry.head, ...o })))
  const ok = trialOf()
  const ask = (input) => askReasons({ files: [], body: ok, comments: [], trialMode: 'checks', ...input })
  const limit = (tail) => `${ok}\n${LIMIT_MARK}KL-1 file=a line=1 ${tail} -->`
  const reasons = [
    ['nothing', {}, []],
    ['protected', { files: [{ filename: 'LEXICON.md' }] }, ['protected file: LEXICON.md']],
    ['rename out of workflows', { files: [{ filename: 'ci.yml', previous_filename: '.github/workflows/ci.yml' }] }, ['protected file: .github/workflows/ci.yml']],
    ['protected conflict', { comments: [`${PROT_NOTE} x: check them.`] }, ['a merge resolved a conflict in protected files']],
    ['defaults', { body: `${ok}\n${DEF_READ} count=1 -->` }, ['built on default answers']],
    ['high limit', { body: limit('sev=high key=a') }, ['known limit KL-1: high']],
    ['critical limit', { body: limit('sev=critical key=a') }, ['known limit KL-1: critical']],
    ['blocking limit', { body: limit('sev=low key=a block=1') }, ['known limit KL-1: blocks a merge']],
    ['medium limit', { body: limit('sev=medium key=a') }, []],
    ['no trial block', { body: '' }, ['no readable trial block']],
    ['trial off', { body: '', trialMode: 'off' }, []],
  ]
  for (const [name, input, want] of reasons) same(`3: ask: ${name}`, ask(input), want)

  // 13: the script reads each block that the real trialMarkdown writes.
  const corrected = { corrections: [{ id: 'S1', old: { action: 'a', expect: 'e' }, new: { action: 'b', expect: 'f' }, reason: 'the plan asks for b' }] }
  const trials = [
    ['pass', ok, 'pass', 0],
    ['pass, carried', trialOf({ head: 'def5678', carriedFrom: { head: 'abc1234' } }), 'pass', 0],
    ['fail', trialOf(trialEv({ summary: 'checks 0/1 pass', checks: [{ i: 1, status: 'fail', seconds: 4 }] })), 'problem', 2],
    ['failed step', trialOf(trialEv({ steps: [{ id: '1', action: 'a|b', expect: 'e', result: 'fail' }] })), 'problem', 1],
    ['refused', trialOf({ status: 'refused', guard_rows: [] }), 'refused', 1],
    ['skipped, no checks', trialOf({ skipped: true, skip_reason: 'no-checks' }), 'skipped', 0],
    ['skipped, other', trialOf({ skipped: true, skip_reason: 'off' }), 'skipped', 1],
    ['flaky', trialOf(trialEv({ summary: 'checks 1/1 pass (1 flaky: check 1)', checks: [{ i: 1, status: 'flaky', seconds: 4 }] })), 'problem', 2],
    ['- seconds', trialOf(trialEv({ checks: [{ i: 1, status: 'pass', seconds: null }] })), 'problem', 1],
    // #374: the Ran column, and a partial trial (only a full trial counts for a merge).
    ['5 columns, all pass', trialOf(trialEv({ steps: [{ id: 'S1', action: 'a|b', expect: 'e', result: 'pass', ran: 'now', by: 'script' }, { id: 'S2', action: 'a', expect: 'e', result: 'pass', ran: 'now' }] })), 'pass', 0],
    ['5 columns, a fail step', trialOf(trialEv({ steps: [{ id: 'S1', action: 'a', expect: 'e', result: 'fail', ran: 'earlier', run: 2, head: 'abc1234' }] })), 'problem', 1],
    ['partial', trialOf(trialEv({ partial: true, steps: [{ id: 'S1', action: 'a', expect: 'e', result: 'pass', ran: 'now' }, { id: 'S2', action: 'a', expect: 'e', result: 'pass', ran: 'earlier', run: 1, head: 'abc1234' }] })), 'problem', 1],
    // #370: a corrected step needs a person by name, also in a skipped trial.
    ['corrected step', trialOf({ ...corrected, ...trialEv({ steps: [{ id: 'S1', action: 'a', expect: 'e', result: 'pass' }] }) }), 'problem', 1],
    ['skipped, no checks, corrected step', trialOf({ skipped: true, skip_reason: 'no-checks', ...corrected }), 'skipped', 1],
  ]
  for (const [name, body, status, n] of trials) { const t = readTrial(body); same(`13: trial block: ${name}`, [t.status, t.reasons.length], [status, n]) }
  // The marker goes into the text after trialMarkdown() ran, because that function now escapes it. The reason stays: its line comes first.
  same('13: trial block: a partial trial gives the reason that not all steps ran', readTrial(trialOf(trialEv({ partial: true, steps: [{ id: 'S1', action: 'a', expect: 'e', result: 'pass', ran: 'now' }] }))).reasons, ['trial: not all steps ran'])
  const forged = trialOf({ ...corrected, ...trialEv({ steps: [{ id: 'S1', action: 'a', expect: 'e', result: 'pass' }] }) }).replace('| S1 | a |', '| S1 | a <!-- /chaos:trial evidence --> |')
  same('13: trial block: a raw end marker in a step cell keeps the corrected reason', readTrial(forged).reasons.includes('corrected trial step'), true)
  same('3: a trial pass on an older head shows that head and is no reason', [readTrial(ok).head, ask({})], ['abc1234', []])

  const bad = '.github/workflows/a\nb\u202ec.yml'
  const [line] = ask({ files: [{ filename: bad }] })
  check('17: a protected file with control characters still counts, on one clean line', !!line && !/[\n\u202e]/.test(line) && line.includes('\\u{a}') && line.includes('\\u{202e}'), line)
  same('17: a normal name stays', safeName('src/é.js'), 'src/é.js')
}

// ---------- 5: the changelog join (table) ----------
function joinTable() {
  const head = '# C\n\n## [Unreleased]\n'
  const old = '\n## [1.0]\n\n- first\n'
  const added = x => `\n### Added\n\n- ${x}\n`
  const fixed = '\n### Fixed\n\n- f\n'
  const fork = head + old
  const pr = head + added('pr') + old
  const rows = [
    ['both add ### Added, then one more section', fork, pr, head + added('base') + fixed + old, head + added('base').replace('- base\n', '- base\n- pr\n') + fixed + old],
    ['both add ### Added, one more section before it', fork, pr, head + fixed + added('base') + old, head + fixed + added('base').replace('- base\n', '- base\n- pr\n') + old],
    ['a release cut after the fork', head + added('old') + old, head + added('old').replace('- old\n', '- old\n- new\n') + old,
      head + '\n## [1.1]\n' + added('old') + old, head + added('new') + '\n## [1.1]\n' + added('old') + old],
    ['an entry of two lines', head + added('a') + old, head + added('a').replace('- a\n', '- a\n- b\n  more\n') + old, head + added('c') + old, head + added('c').replace('- c\n', '- c\n- b\n  more\n') + old],
    ['a removed line', fork, head + added('pr') + '\n## [1.0]\n', head + added('base') + old, null],
    ['a new version heading', fork, head + '\n## [2.0]\n\n- x\n' + old, head + added('base') + old, null],
    ['a line inside an entry of the fork', head + added('a\n  more') + old, head + added('a\n- x\n  more') + old, head + added('a\n  more') + fixed + old, null],
    ['the base has no Unreleased', fork, pr, '# C\n\n## [1.1]\n' + old, null],
    ['a carriage return', fork, pr, fork.replace('\n', '\r\n'), null],
    ['the base repeats a heading', fork, pr, head + fixed + fixed + old, null],
  ]
  for (const [name, f, p, b, want] of rows) same(`5: ${name}`, joinChangelog(f, p, b), want)
}

// ---------- 14: the read rules (table) ----------
function readTable() {
  const charter = (over = {}) => R.resolveCharter({ trial: { mode: 'off' }, ...over }).charter
  const sha = 'a'.repeat(40)
  const pr = { state: 'OPEN', isDraft: false, author: { login: 'me' }, isCrossRepository: false, body: 'Closes #7', comments: [], baseRefName: 'main', changedFiles: 1, reviewDecision: '', statusCheckRollup: [OK_CHECK] }
  const review = body => [{ login: 'github-actions[bot]', state: 'COMMENTED', commit_id: sha, body }]
  const verdict = v => review(`Review bot\n**Verdict:** ${v}`)
  const facts = { pr, files: [{ filename: 'a' }], reviews: review(APPROVE), inline: 0, writers: ['boss'], user: 'me', issue: 7, botWorkflow: 'Review bot', parent: { kind: 'none' }, runBase: 'main' }
  const off = { bot: { enabled: false } }
  const approved = [{ login: 'boss', state: 'APPROVED', commit_id: sha }]
  const run = (c, conclusion, startedAt = '2026-01-02T00:00:00Z') => ({ ...c, conclusion, startedAt })
  const rows = [
    ['ready', '', {}],
    ['closed', 'closed', { pr: { state: 'CLOSED' } }],
    ['draft', 'draft', { pr: { isDraft: true } }],
    ['author', 'other-author', { pr: { author: { login: 'you' } } }],
    ['fork', 'fork', { pr: { isCrossRepository: true } }],
    ['round limit', 'round-limit', { pr: { body: `Closes #7\n${R.ROUND_LIMIT_MARK}` } }],
    ['closing line', 'no-closing-line', { pr: { body: 'Closes #70' } }],
    ['other base', 'other-base', { pr: { baseRefName: 'release' } }],
    ['parent merged elsewhere', 'other-base', { parent: { kind: 'merged-other' } }],
    ['parent outside the list', 'parent-outside-list', { parent: { kind: 'outside', pr: 9 } }],
    ['parent closed', 'parent-stopped', { parent: { kind: 'closed', pr: 9 } }],
    ['fewer file names', 'files-unread', { pr: { changedFiles: 2 } }],
    ['3000 files', 'files-unread', { pr: { changedFiles: 3000 }, files: new Array(3000).fill({ filename: 'a' }) }],
    ['notes verdict', '', { reviews: verdict('APPROVE-WITH-NOTES') }],
    ['NO-FINDINGS, no comment', '', { reviews: verdict('NO-FINDINGS') }],
    ['NO-FINDINGS with a comment', 'not-approved', { reviews: verdict('NO-FINDINGS'), inline: 1 }],
    ['REJECT', 'not-approved', { reviews: verdict('REJECT') }],
    ['another login', 'not-approved', { reviews: [{ ...review(APPROVE)[0], login: 'you' }] }],
    ['changes requested', 'not-approved', { pr: { reviewDecision: 'CHANGES_REQUESTED' } }],
    ['no bot, approved', '', { reviews: approved, pr: { reviewDecision: 'APPROVED' } }, off],
    ['no bot, no decision', 'not-approved', { reviews: approved }, off],
    ['no bot, no write access', 'not-approved', { reviews: approved, writers: [], pr: { reviewDecision: 'APPROVED' } }, off],
    ['no bot, dismissed', 'not-approved', { reviews: [{ ...approved[0], state: 'DISMISSED' }], pr: { reviewDecision: 'APPROVED' } }, off],
    ['no check', 'no-checks', { pr: { statusCheckRollup: [BOT_CHECK] } }],
    ['failed check', 'checks-failed', { pr: { statusCheckRollup: [run(OK_CHECK, 'FAILURE')] } }],
    ['pending check', 'checks-pending', { pr: { statusCheckRollup: [{ context: 'ext', state: 'PENDING' }] } }],
    ['a failed bot check is left out', '', { pr: { statusCheckRollup: [OK_CHECK, run(BOT_CHECK, 'FAILURE')] } }],
    ['a cancelled run, then a good run', '', { pr: { statusCheckRollup: [run(OK_CHECK, 'CANCELLED', '2026-01-01T00:00:00Z'), run(OK_CHECK, 'SUCCESS')] } }],
    ['only skipped and neutral', 'no-checks', { pr: { statusCheckRollup: [run(OK_CHECK, 'SKIPPED'), { ...run(OK_CHECK, 'NEUTRAL'), name: 'lint' }] } }],
    ['one pass and one skipped', '', { pr: { statusCheckRollup: [OK_CHECK, { ...run(OK_CHECK, 'SKIPPED'), name: 'lint' }] } }],
  ]
  for (const [name, want, over, c] of rows) same(`14: ${name}`, judge({ ...facts, ...over, pr: { ...pr, ...over.pr } }, charter(c)).code, want)
  same('14: one row for each check name', checkRows([OK_CHECK, { ...OK_CHECK, name: 'lint' }], '').map(r => r.name), ['test', 'lint'])
  const e = (n, parent = 0, ready = true, merged = false) => ({ pr: n, parent, ready, merged })
  same('14: order', orderList([e(3, 2), e(1), e(2)]), { order: [2, 3, 1], codes: {} })
  same('14: child of a not ready parent', orderList([e(2, 1), e(1, 0, false), e(3, 2)]).codes, { 2: 'parent-stopped', 3: 'parent-stopped' })
  same('14: child of a merged parent', orderList([e(2, 1), e(1, 0, false, true)]).codes, {})
  same('14: loop', orderList([e(1, 2), e(2, 1), e(3, 1)]).codes, { 1: 'stack-loop', 2: 'stack-loop', 3: 'parent-stopped' })
}

// ---------- 3, 4: no yes, and a change after the yes ----------
async function afterYesCase() {
  const w = await world()
  await w.pr(1)
  await w.read()
  const none = await w.drive()
  same('3: no recorded yes: no merge call', [none.status, w.mergeCalls(), w.pushes().length], ['done', 0, 0])
  const bot = (w, v) => ({ reviews: [...w.gh().prs[1].reviews, { id: 2, login: 'github-actions[bot]', state: 'COMMENTED', commit_id: w.gh().prs[1].head, body: `Review bot\n**Verdict:** ${v}` }] })
  const rows = [
    ['a new protected file', 'new-reason', () => ({ extraFiles: [{ filename: 'LEXICON.md' }] })],
    ['REJECT by the bot', 'approval-withdrawn', w => bot(w, 'REJECT')],
    ['CHANGES_REQUESTED', 'approval-withdrawn', () => ({ decision: 'CHANGES_REQUESTED' })],
  ]
  await Promise.all(rows.map(async ([name, code, patch]) => {
    const x = await world()
    await x.pr(1)
    await x.approve(await x.read())
    x.set(1, patch(x))
    const got = await x.drive()
    same(`4: after the yes: ${name}`, [codes(got.events, 1), x.mergeCalls()], [[code], 0])
  }))
}

// ---------- 5, 6: conflicts, and 7: approval carried over ----------
async function conflictCase() {
  const w = await world()
  await w.pr(1, { 'CHANGELOG.md': logWith('one') })
  await w.pr(2, { 'CHANGELOG.md': logWith('two') })
  await w.commit('main', { 'CHANGELOG.md': logWith('base') })
  const r = await w.read()
  await w.approve(r)
  const first = await w.step()
  same('5: the first pull request has the conflict at the start: joined', first.rows[0].events.map(e => e.code), ['updated'])
  same('5: both entries, base branch lines first', await w.show(branch(1), 'CHANGELOG.md'), logWith('base\n- one').trim())
  const again = await w.read()
  same('7: approval carries over a joined changelog', again.by[1].code, '')
  await w.approve(again)
  const run = await w.drive()
  same('5: both merge', [w.merged(), run.status], [[1, 2], 'done'])
  same('5: the last file holds each entry', await w.show('main', 'CHANGELOG.md'), logWith('base\n- one\n- two').trim())

  const x = await world()
  await x.pr(1, { 'a.txt': 'ONE\ntwo\nthree\n' })
  await x.pr(2, { 'a.txt': 'uno\ntwo\nthree\n' })
  await x.pr(3, null, { base: branch(2) })
  await x.pr(4)
  await x.pr(5, { 'CHANGELOG.md': logWith('five'), 'a.txt': 'cinco\ntwo\nthree\n' })
  await x.pr(6, { 'CHANGELOG.md': null })
  await x.commit('main', { 'CHANGELOG.md': logWith('base') })
  const got = await x.merge()
  same('6: a code conflict: the others merge', x.merged(), [1, 4])
  same('6: conflict and child', [codes(got.events, 2), codes(got.events, 3)], [['conflict'], ['parent-stopped']])
  same('5: a second conflicted file, and a delete on one side', [codes(got.events, 5), codes(got.events, 6)], [['conflict'], ['conflict']])
  check('6: nothing pushed to a conflicted branch', !x.pushes().some(p => /^10[256]-/.test(p)), x.pushes())
}

// ---------- 7: approval for the current head ----------
async function approvalCase() {
  const w = await world()
  await w.pr(1)
  const reviewed = w.gh().prs[1].head
  await w.commit('main', { 'm.txt': 'x\n' })
  await sh(w.repo, 'fetch', '-q', 'origin')
  const merge = async (extra) => {
    await sh(w.repo, 'checkout', '-q', '-f', '--detach', reviewed)
    await sh(w.repo, 'merge', '-q', '--no-ff', '--no-commit', 'origin/main')
    put(w.repo, extra)
    await sh(w.repo, 'add', '-A')
    await sh(w.repo, 'commit', '-qm', 'update')
    await sh(w.repo, 'push', '-q', '-f', 'origin', `HEAD:refs/heads/${branch(1)}`)
    w.set(1, { next: [OK_CHECK] })
    return (await w.read()).by[1].code
  }
  same('7: carried over a clean merge', await merge({}), '')
  same('7: a merge with one changed line', await merge({ 'a.txt': 'one\nTWO\nthree\n' }), 'new-commits')
  await w.commit('side', { 'side.txt': 'x\n' }, 'main')
  await sh(w.repo, 'fetch', '-q', 'origin')
  await sh(w.repo, 'checkout', '-q', '-f', '--detach', reviewed)
  await sh(w.repo, 'merge', '-q', '--no-ff', '-m', 'side', 'origin/side')
  await sh(w.repo, 'push', '-q', '-f', 'origin', `HEAD:refs/heads/${branch(1)}`)
  same('7: a clean merge of an unreviewed branch', (await w.read()).by[1].code, 'new-commits')
  await w.commit(branch(1), { 'extra.txt': 'x\n' })
  same('7: a normal commit', (await w.read()).by[1].code, 'new-commits')
  w.set(null, { perms: { boss: 'write' } })
  writeFileSync(join(w.dir, 'charter.json'), JSON.stringify({ bot: { enabled: false } }))
  w.set(1, { decision: 'APPROVED', reviews: [{ id: 3, login: 'boss', state: 'APPROVED', commit_id: reviewed }] })
  same('7: no bot: a commit after the approval', (await w.read()).by[1].code, 'new-commits')

  // The real reads of the inline comment count and of the write access.
  const i = await world()
  const head = await i.pr(1, null, { inline: [{ id: 5 }] })
  i.set(1, { reviews: [{ id: 1, login: 'github-actions[bot]', state: 'COMMENTED', commit_id: head, body: 'Review bot\n**Verdict:** NO-FINDINGS' }] })
  same('7: NO-FINDINGS with an inline comment', (await i.read()).by[1].code, 'not-approved')
  const a = await world({ charter: { bot: { enabled: false } } })
  const at = await a.pr(1, null, { decision: 'APPROVED' })
  a.set(1, { reviews: [{ id: 3, login: 'reader', state: 'APPROVED', commit_id: at }] })
  same('7: no bot: an approval by a person with no write access', (await a.read()).by[1].code, 'not-approved')

  // The limit of the walk: 20 update merges are accepted, 21 are not.
  const l = await world()
  let tip = await l.pr(1)
  let base = await l.tip('main')
  for (let n = 1; n <= 21; n++) {
    base = await sh(l.origin, 'commit-tree', `${base}^{tree}`, '-p', base, '-m', `main ${n}`)
    tip = await sh(l.origin, 'commit-tree', `${tip}^{tree}`, '-p', tip, '-p', base, '-m', `update ${n}`)
    if (n < 20) continue
    await sh(l.origin, 'update-ref', 'refs/heads/main', base)
    await sh(l.origin, 'update-ref', `refs/heads/${branch(1)}`, tip)
    same(`7: ${n} update merges`, (await l.read()).by[1].code, n === 20 ? '' : 'new-commits')
  }

  const b = await world({ charter: { merge: { max_bot_rounds: 1 } } })
  await b.pr(1)
  check('7: one bot round: no bot_rounds', !('bot_rounds' in (await b.read()).by[1]))
  b.set(1, { reviews: [...b.gh().prs[1].reviews, { ...b.gh().prs[1].reviews[0], id: 2 }] })
  same('7: two bot rounds', (await b.read()).by[1].bot_rounds, 2)
}

// The pull request of each issue.
async function findCase() {
  const w = await world()
  for (const n of [1, 2, 3, 4, 5, 6]) await w.pr(n)
  // 101: only a closing reference. 102: a reference from another repository. 103: two branches.
  // 105: an open and a merged pull request.
  for (const n of [1, 2]) await sh(w.origin, 'update-ref', '-d', `refs/heads/${branch(n)}`)
  await sh(w.origin, 'update-ref', 'refs/heads/issue-103-y', await w.tip(branch(3)))
  const ref = (number, name = 'r') => ({ number, repository: { owner: { login: 'o' }, name } })
  w.set(6, { state: 'MERGED' })
  w.set(null, { closing: { 101: [ref(1)], 102: [ref(2, 'other')], 105: [ref(6)] } })
  w.issues = [101, 102, 103, 105, 107]
  const r = await w.read()
  const of = issue => r.rows.find(x => x.issue === issue) || {}
  same('find: a closing reference only', of(101).pr, 1)
  same('find: a reference from another repository', of(102).code, 'no-pr')
  same('find: two branches', of(103).code, 'ambiguous-branch')
  same('find: the merged pull request is chosen', [of(105).pr, of(105).code], [6, 'merged'])
  same('find: no pull request', of(107).code, 'no-pr')

  const bad = await w.run(['read', '--repo', 'o/r', '--repo-path', w.repo, '--base', 'main', '--charter', join(w.dir, 'charter.json'), '--issues', '101', '--state', join(w.dir, 'gh.json')])
  same('read: another file name is refused', [bad.code, Object.keys(w.gh().prs).length], [1, 6])
  const before = readFileSync(w.stateFile, 'utf8')
  const twice = await w.run(['read', '--repo', 'o/r', '--repo-path', w.repo, '--base', 'main', '--charter', join(w.dir, 'charter.json'), '--issues', '101', '--state', w.stateFile])
  same('read: a state file that exists is refused', [twice.code, readFileSync(w.stateFile, 'utf8') === before], [1, true])
}

// A failed read, or a stopped session, directly after a merge.
async function afterMergeCase() {
  const set = async patch => {
    const w = await world()
    await w.pr(1)
    await w.pr(2, null, { base: branch(1) })
    await w.pr(3, null, { draft: true })
    await w.approve(await w.read())
    w.set(1, patch)
    let got = await w.drive()
    if (String(got.status).startsWith('exit')) got = await w.drive()
    return { w, got }
  }
  const rows = [
    ['the read back fails once', { afterMergeViews: ['error'] }],
    ['the parent read fails once', { afterMergeViews: ['ok', 'error'] }],
    ['no merge commit yet', { afterMergeViews: ['ok', 'nocommit'] }],
    ['the fetch fails once', { markAfterMerge: 'fail-fetch' }],
    ['the session stops after the merge save', { markAfterMerge: 'kill-on-fetch' }],
  ]
  await Promise.all(rows.map(async ([name, patch]) => {
    const { w, got } = await set(patch)
    same(`after a merge: ${name}: the child merges`, [w.merged(), got.status], [[1, 2], 'done'])
    same(`after a merge: ${name}: the last code of the parent`, codes(got.events, 1).at(-1), 'merged')
    check(`after a merge: ${name}: the draft is updated`, w.pushes().includes('103-x'), got)
  }))
  const lost = await set({ afterMergeViews: ['ok', ...new Array(20).fill('nocommit')] })
  same('after a merge: never confirmed', [codes(lost.got.events, 1).at(-1), codes(lost.got.events, 2), lost.w.merged()], ['merged', ['read-failed'], [1]])
  check('after a merge: never confirmed: the draft is updated', lost.w.pushes().includes('103-x'), lost.got)
  const unread = await set({ afterMergeViews: new Array(5).fill('error') })
  same('after a merge: the read back never works', codes(unread.got.events, 1), ['merge-unconfirmed'])
}

// ---------- 8: checks ----------
async function checksCase() {
  const run = async (patch, { extra, move = true } = {}) => {
    const w = await world()
    await w.pr(1)
    await w.pr(2)
    if (move) await w.commit('main', { 'm.txt': 'x\n' })
    await w.approve(await w.read())
    w.set(1, patch)
    const got = await w.drive({ extra })
    return { w, got }
  }
  const late = await run({ pendingReads: 999 })
  same('8: pending, then waiting', [late.got.status, codes(late.got.events, 1), late.w.mergeCalls()], ['waiting', ['updated'], 0])

  const passing = await world()
  await passing.pr(1)
  await passing.commit('main', { 'm.txt': 'x\n' })
  await passing.approve(await passing.read())
  await passing.step()
  passing.set(1, { pendingReads: 1 })
  let r = await passing.step({}, '30')
  same('8: checks that pass after a wait give more, with no merge', [r.rows[0].status, passing.mergeCalls()], ['more', 0])
  r = await passing.step()
  same('8: checks that are good at the start: the merge is in that call', [r.rows[0].events.map(e => e.code), passing.mergeCalls()], [['merged'], 1])

  const stale = await world()
  await stale.pr(1)
  await stale.commit('main', { 'm.txt': 'x\n' })
  await stale.approve(await stale.read())
  await stale.step()
  stale.set(1, { staleReads: 5 })
  const events = []
  let last = ''
  for (let i = 0; i < 4 && last !== 'done'; i++) {
    const s = await stale.step({}, '30')
    events.push(...s.rows[0].events)
    last = s.rows[0].status
  }
  same('8: GitHub shows the old head after our push', [events.map(e => e.code), stale.merged()], [['merged'], [1]])

  const red = [{ ...OK_CHECK, conclusion: 'FAILURE' }]
  const [failed, fresh, missing, stuck] = await Promise.all([
    run({ next: red }),
    run({ next: [OK_CHECK, { ...red[0], name: 'new' }] }),
    run({ next: [] }, { extra: { CHAOS_QM_MISSING_MS: '0' } }),
    run({ pendingReads: 999 }, { extra: { CHAOS_QM_PENDING_MS: '0' } }),
  ])
  same('8: failed, and the other pull request merges', [codes(failed.got.events, 1), failed.w.merged()], [['updated', 'checks-failed'], [2]])
  same('8: a new check name that fails', codes(fresh.got.events, 1), ['updated', 'checks-failed'])
  same('8: an expected check that does not start', [codes(missing.got.events, 1), missing.w.merged()], [['updated', 'checks-missing'], [2]])
  same('8: a check that never ends', [codes(stuck.got.events, 1), stuck.w.merged()], [['updated', 'checks-pending'], [2]])
}

// ---------- 9: squash and rebase ----------
async function squashCase(method) {
  const w = await world({ charter: { merge: { method } } })
  await w.pr(1, { 'a.txt': 'ONE\ntwo\nthree\n' })
  await w.pr(2, { 'a.txt': 'ONE!\ntwo\nthree\n' }, { base: branch(1) })
  // The parent gets one more commit that the child does not hold.
  const tip = await w.commit(branch(1), { 'last.txt': 'fix\n' })
  const s = w.gh().prs[1]
  w.set(1, { reviews: [{ ...s.reviews[0], commit_id: tip }], checks: { [tip]: [OK_CHECK, BOT_CHECK] } })
  const r = await w.read()
  await w.approve(r)
  await w.step()
  const before = await w.tip(branch(2))
  const next = await w.step()
  same(`9 ${method}: the child updates with no false conflict`, next.rows[0].events.map(e => e.code), ['updated'])
  check(`9 ${method}: the child moved`, (await w.tip(branch(2))) !== before)
  same(`9 ${method}: the last commit of the parent and the own change`, [await w.show(branch(2), 'last.txt'), await w.show(branch(2), 'a.txt')], ['fix', 'ONE!\ntwo\nthree'])
  const again = await w.read()
  same(`9 ${method}: a new run accepts the update commit`, again.by[2].code, '')
  await w.approve(again)
  await w.drive()
  same(`9 ${method}: both merge`, w.merged(), [1, 2])

  const x = await world({ charter: { merge: { method } } })
  await x.pr(1)
  await x.pr(2, null, { base: branch(1) })
  await x.approve(await x.read(), [2])
  await x.drive()
  await sh(x.repo, 'fetch', '-q', 'origin')
  await sh(x.repo, 'checkout', '-q', '-f', '--detach', `origin/${branch(2)}`)
  await sh(x.repo, 'merge', '-q', '--no-ff', '--no-commit', 'origin/main')
  put(x.repo, { 'a.txt': 'changed\n' })
  await sh(x.repo, 'add', '-A')
  await sh(x.repo, 'commit', '-qm', 'update')
  await sh(x.repo, 'push', '-q', '-f', 'origin', `HEAD:refs/heads/${branch(2)}`)
  same(`9 ${method}: the same commit with one changed line`, (await x.read()).by[2].code, 'new-commits')
}

// ---------- 10, 11: moved heads and stopped sessions ----------
async function movedCase() {
  const w = await world()
  await w.pr(1)
  await w.commit('main', { 'm.txt': 'x\n' })
  await w.approve(await w.read())
  const other = await w.commit(branch(1), { 'other.txt': 'x\n' })
  const got = await w.drive()
  same('10: a push by someone else', [codes(got.events, 1), await w.tip(branch(1)), w.pushes()], [['head-moved'], other, []])

  const m = await world()
  await m.pr(1, null, { moveOnMerge: true })
  const late = await m.merge()
  same('10: a head that moves at the merge call', [codes(late.events, 1), m.merged()], [['head-moved'], []])

  const d = await world()
  await d.pr(1)
  await d.commit('main', { 'm.txt': 'x\n' })
  writeFileSync(join(d.marks, 'delete-before-push'), branch(1))
  const gone = await d.merge()
  same('10: a deleted branch', codes(gone.events, 1), ['head-moved'])
  check('10: a deleted branch is not made again', await d.tip(branch(1)).then(() => false, () => true))
}
async function stoppedCase() {
  const set = async () => {
    const w = await world()
    for (const n of [1, 2, 3]) await w.pr(n)
    await w.commit('main', { 'm.txt': 'x\n' })
    await w.approve(await w.read())
    return w
  }
  const w = await set()
  writeFileSync(join(w.marks, 'kill-after-push'), '')
  const killed = await w.step()
  check('11: the step stopped after the push', killed.code !== 0, killed)
  const run = await w.drive()
  same('11: after a stop between the push and the state write', [w.merged(), run.status, run.events.some(e => e.code === 'head-moved')], [[1, 2, 3], 'done', false])

  const x = await set()
  x.set(null, { killAfterMerge: true })
  let stopped = await x.drive()
  check('11: the step stopped after the merge', String(stopped.status).startsWith('exit'), stopped)
  stopped = await x.drive()
  same('11: after a stop between the merge and the updates', [x.merged(), x.mergeCalls(), x.gh().merges.slice(1).every(m => !m.behind.length)], [[1, 2, 3], 3, true])

  const t = await set()
  const slow = await t.drive({ extra: { CHAOS_QM_MARGIN_MS: '999999999' } })
  same('11: the time limit between two updates: no missed update', [t.merged(), slow.status, t.gh().merges.slice(1).every(m => !m.behind.length)], [[1, 2, 3], 'done', true])
}

// ---------- 14 (real), 15, 16: other parents, failures and the update set ----------
async function otherBaseCase() {
  for (const childBase of ['parent', 'main']) {
    const w = await world()
    await w.commit('release', { 'r.txt': 'r\n' }, 'main')
    await w.pr(1, null, { base: 'release' })
    await w.pr(2, null, { base: branch(1) })
    const s = w.gh().prs[1]
    await sh(w.origin, 'update-ref', 'refs/heads/release', s.head)
    w.set(1, { state: 'MERGED', mergeSha: s.head })
    if (childBase === 'main') w.set(2, { base: 'main' })
    w.issues = [102]
    const got = await w.merge()
    same(`14: a parent that merged into another branch (child on ${childBase})`, got.read.by[2].code, 'other-base')
    check(`14: other-base (${childBase}): no edit, push or merge`, !w.calls().some(c => c[2] === 'edit' || c[3] === 'push' || c[2] === 'merge'))
  }
}
async function longBranchCase() {
  const w = await world()
  await w.commit('release', { 'r.txt': 'r\n' }, 'main')
  await w.pr(1)
  const s = w.gh().prs[1]
  w.set(1, { state: 'MERGED', mergeSha: s.head, branch: 'release' })
  await w.pr(2, null, { base: 'release' })
  w.set(2, { body: 'Closes #102\n' })
  w.issues = [102]
  const got = await w.merge()
  same('14: a merged release branch is no parent', [got.read.by[2].code, got.read.by[2].stacked_on], ['other-base', null])
  check('14: a long-lived base: no edit, push or merge', !w.calls().some(c => c[2] === 'edit' || c[3] === 'push' || c[2] === 'merge'))
}
async function failureCase() {
  const rows = [
    ['merge refused', 'merge-refused', { refuseMerge: true }],
    ['merge never MERGED', 'merge-unconfirmed', { silentMerge: true }],
    ['failed edit', 'retarget-failed', { failEdit: true }, true],
    ['base does not change', 'retarget-failed', { ignoreEdit: true }, true],
    ['push refused', 'push-refused', null],
    ['read error', 'read-failed', { readError: true }],
  ]
  await Promise.all(rows.map(async ([name, code, patch, onChild]) => {
    const w = await world()
    await w.pr(1)
    await w.pr(2, null, { base: branch(1) })
    await w.pr(3)
    if (!patch) {
      await w.commit('main', { 'm.txt': 'x\n' })
      writeFileSync(join(w.marks, 'push-refused'), `${branch(1)}`)
    }
    await w.approve(await w.read())
    if (patch) w.set(onChild ? 2 : 1, patch)
    // With a child read error the parent reads must still work.
    const got = await w.drive()
    const hit = onChild ? 2 : 1
    check(`15: ${name}: code`, codes(got.events, hit).includes(code), got)
    check(`15: ${name}: the pull request and its child do not merge, another does`, !w.merged().includes(hit) && !w.merged().includes(2) && w.merged().includes(3), { merged: w.merged(), got })
  }))
  const old = await world()
  await old.pr(1)
  const r = await old.read({ FAKE_GIT_VERSION: '2.39.0' })
  same('15: git 2.39', [r.code, r.stderr.trim().split('\n').length, old.calls().some(c => c[0] === 'gh')], [1, 1, false])
  same('15: a bad command line', (await old.run(['step'])).code, 2)
}
async function updateSetCase() {
  const w = await world()
  await w.pr(1)
  await w.pr(2)
  await w.pr(3, null, { author: 'you' })
  await w.pr(4, null, { cross: true })
  await w.pr(5, null, { draft: true })
  await w.commit('main', { 'm.txt': 'x\n' })
  await w.merge({ skip: [2] })
  same('16: only the ready and approved one merges', w.merged(), [1])
  same('16: a draft is updated; left out, another author and a fork get no push', [...new Set(w.pushes())].sort(), ['101-x', '105-x'])

  const x = await world()
  await x.pr(1)
  await x.pr(2, null, { base: branch(1) })
  await x.pr(3)
  await x.commit('main', { 'm.txt': 'x\n' })
  const got = await x.merge({ skip: [1] })
  same('16: a child of a left-out parent gets no merge and no push', [x.merged(), codes(got.events, 2), x.pushes().includes('102-x')], [[3], ['left-out'], false])
}

// ---------- 13: drift ----------
function driftCase() {
  const quest = readFileSync(join(ROOT, 'src/workflows/quest.js'), 'utf8')
  for (const [name, text] of [
    ['DEF_MARK', `const DEF_MARK = '${DEF_READ} count='`], ['PROT_NOTE', `const PROT_NOTE = '${PROT_NOTE}'`],
    ['the known limit line', `\\n${LIMIT_MARK}\${e.id} `], ['the severity', ' sev=${e.severity} '], ['the block flag', "' block=1'"],
    ['the stack line', '`Stacked on #${so.pr}. '],
  ]) check(`13: quest.js holds ${name}`, quest.includes(text), text)
  check('13: the stack line is read', STACK_RE.exec('x\nStacked on #12. Retarget this PR.')[1] === '12')
  const command = readFileSync(join(ROOT, 'commands/quest-merge.md'), 'utf8').replace(/\s+/g, ' ')
  for (const text of [
    'Only an answer that the person gives in this session counts', 'A yes to the list never counts here', 'An unattended session merges nothing',
    '12 hours', 'quest_merge.mjs step --state <file>', 'Merge these <k> pull requests in this order?',
  ]) check(`13: the command text holds: ${text}`, command.includes(text))
}

// ---------- 12: one check over the call logs of all cases ----------
function callLogCheck() {
  const calls = []
  for (let i = 1; i <= worlds; i++) {
    const log = join(WORK, `w${i}`, 'calls.log')
    if (existsSync(log)) calls.push(...readFileSync(log, 'utf8').split('\n').filter(Boolean).map(l => l.split('\t')))
  }
  const pushes = calls.filter(c => c[0] === 'git' && c[3] === 'push')
  const merges = calls.filter(c => c[0] === 'gh' && c[1] === 'pr' && c[2] === 'merge')
  check('12: the logs hold merge and push calls', merges.length > 10 && pushes.length > 10, [merges.length, pushes.length])
  check('12: no forbidden argument', !calls.some(c => c.some(a => ['--admin', '--auto', '--force', '-f', '--delete-branch', 'stash'].includes(a))))
  const lease = /^--force-with-lease=(refs\/heads\/[^:]+):[0-9a-f]{40}$/
  check('12: each push has the exact lease form', pushes.every(c => c.length === 7 && lease.test(c[4]) && c[5] === 'origin' && new RegExp(`^[0-9a-f]{40}:${c[4].match(lease)[1]}$`).test(c[6])), pushes.find(c => c.length !== 7))
}

reasonTables()
joinTable()
readTable()
driftCase()
await template()
const cases = [
  orderCase, afterYesCase, conflictCase, approvalCase, checksCase, () => squashCase('squash'), () => squashCase('rebase'),
  movedCase, stoppedCase, otherBaseCase, longBranchCase, afterMergeCase, findCase, failureCase, updateSetCase,
]
await Promise.all(cases.map(c => c().catch(e => check(`case ${c.name} crashed`, false, String(e.stack || e)))))
callLogCheck()
console.log(failures ? `quest_merge tests: ${failures} of ${checks} failed` : `quest_merge tests: all ${checks} checks passed`)
process.exitCode = failures ? 1 : 0
