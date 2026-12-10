#!/usr/bin/env node
// Parliament of Chaos — test harness for src/workflows/quest.js (/chaos:quest).
//
// Runs the workflow script with fake agent(), parallel(), pipeline(), log() and phase(),
// and calls its pure helpers (resolveCharter, loopDecision, matchesLimit) directly.
// The fake agent answers by label; each case overrides some labels and checks the calls.
// Date.now(), Math.random() and argless new Date() throw while the script runs.
//
// Usage: node scripts/ci/quest_harness.mjs [--template <charter-template.json>]
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'

const SCRIPT = fileURLToPath(new URL('../../src/workflows/quest.js', import.meta.url))
const MARKER = '// ---- quest main ----'
const text = readFileSync(SCRIPT, 'utf8')
let failures = 0
let cases = 0
function check(name, cond, extra) {
  cases++
  if (cond) return
  failures++
  console.log(`FAIL ${name}${extra === undefined ? '' : `: ${JSON.stringify(extra).slice(0, 400)}`}`)
}

// ---------- meta is a pure literal ----------
const metaMatch = text.match(/^export const meta = (\{[\s\S]*?\n\})\n/)
check('meta: found at the top of the file', !!metaMatch)
if (metaMatch) {
  const lit = metaMatch[1]
  const stripped = lit.replace(/'(?:[^'\\]|\\.)*'|"(?:[^"\\]|\\.)*"/g, '""')
  const rest = stripped.replace(/[A-Za-z_$][\w$]*\s*:/g, '').replace(/\b(true|false|null)\b/g, '').replace(/-?\d+(\.\d+)?/g, '')
  check('meta: pure literal (no identifiers, calls, spreads or template strings)', !/[`(]|\.\.\.|[A-Za-z_$]/.test(rest), rest.trim().slice(0, 80))
}
check('script: has the quest main marker', text.includes(MARKER))

// ---------- pure helpers ----------
const above = text.slice(0, text.indexOf(MARKER)).replace('export const meta', 'const meta')
const P = new Function(`${above}\nreturn { DEFAULTS, CHARTER_KEYS, resolveCharter, loopDecision, matchesLimit, mergeDecision, trialVerdict, trialMarkdown, refusalAdvice, trialArgsText, limitKey }`)()

const F = (what, file, line, severity = 'low', extra = {}) => Object.assign({ what, severity, where: { file, line } }, extra)
const E = (id, what, file, line, severity = 'low', round = 1) => ({ id, what, file, line, severity, round })
check('matchesLimit: lines 5 apart match', P.matchesLimit(F('Null check missing', 'a.js', 15), E('KL-1', 'Null check missing', 'a.js', 10)))
check('matchesLimit: lines 6 apart do not match', !P.matchesLimit(F('Null check missing', 'a.js', 16), E('KL-1', 'Null check missing', 'a.js', 10)))
check('matchesLimit: higher severity does not match', !P.matchesLimit(F('Null check missing', 'a.js', 10, 'high'), E('KL-1', 'Null check missing', 'a.js', 10, 'medium')))
check('matchesLimit: other file does not match', !P.matchesLimit(F('Null check missing', 'b.js', 10), E('KL-1', 'Null check missing', 'a.js', 10)))
check('matchesLimit: plan findings use the section', P.matchesLimit({ what: 'Vague', severity: 'low', where: { section: 'Estimate' } }, { what: 'Vague', severity: 'low', section: 'Estimate' }))
check('matchesLimit: other plan section does not match', !P.matchesLimit({ what: 'Vague', severity: 'low', where: { section: 'Risks' } }, { what: 'Vague', severity: 'low', section: 'Estimate' }))
check('matchesLimit: a line on one side only does not match', !P.matchesLimit(F('Null check missing', 'a.js', 10), { id: 'KL-1', what: 'Null check missing', file: 'a.js', severity: 'low', round: 1 }))

const R = (angle, verdict, findings = [], floor = false) => ({ angle, floor, result: verdict === null ? null : { verdict, findings } })
const LD = (results, limits = [], round = 2, cap = 6) => P.loopDecision({ round, cap, results, limits })
const kl1 = E('KL-1', 'Null check missing', 'a.js', 10)
const repeat = F('Null check missing', 'a.js', 11)
check('loopDecision: all approve passes', LD([R('a', 'APPROVE'), R('b', 'NO-FINDINGS')]).reason === 'all-approve')
check('loopDecision: a note with no known limit runs another round', !LD([R('a', 'APPROVE-WITH-NOTES', [repeat])]).pass)
check('loopDecision: an entry from this round does not count', !LD([R('a', 'APPROVE-WITH-NOTES', [repeat])], [E('KL-1', 'Null check missing', 'a.js', 10, 'low', 2)]).pass)
check('loopDecision: REJECT with only earlier known limits passes', LD([R('a', 'REJECT', [repeat]), R('b', 'APPROVE')], [kl1]).reason === 'known-limits-only')
check('loopDecision: a repeat plus a new finding does not pass', !LD([R('a', 'REJECT', [repeat, F('Other thing', 'a.js', 40)])], [kl1]).pass)
check('loopDecision: a repeat at a higher severity does not pass', !LD([R('a', 'REJECT', [F('Null check missing', 'a.js', 10, 'high')])], [kl1]).pass)
check('loopDecision: repeat_of with an unknown id is ignored', !LD([R('a', 'REJECT', [F('New words', 'a.js', 90, 'low', { repeat_of: 'KL-9' })])], [kl1]).pass)
check('loopDecision: repeat_of with another file is ignored', !LD([R('a', 'REJECT', [F('New words', 'b.js', 10, 'low', { repeat_of: 'KL-1' })])], [kl1]).pass)
check('loopDecision: a valid repeat_of is accepted', LD([R('a', 'REJECT', [F('New words', 'a.js', 90, 'low', { repeat_of: 'KL-1' })])], [kl1]).pass)
check('loopDecision: repeat_of a same-round entry is ignored', !LD([R('a', 'REJECT', [F('New words', 'a.js', 90, 'low', { repeat_of: 'KL-1' })])], [E('KL-1', 'Null check missing', 'a.js', 10, 'low', 2)]).pass)
check('loopDecision: REJECT with no findings does not pass', !LD([R('a', 'REJECT', [])]).pass)
check('loopDecision: a null result does not pass', !LD([R('a', null), R('b', 'APPROVE')]).pass)
check('loopDecision: null plus known-limit repeats does not pass', !LD([R('a', null), R('b', 'REJECT', [repeat])], [kl1]).pass)
const rr = LD([R('a', 'APPROVE'), R('b', 'REJECT', [repeat]), R('fl', 'APPROVE', [], true)])
check('loopDecision: rerun = not done + floor', rr.rerun_angles.join() === 'b,fl', rr.rerun_angles)
check('loopDecision: stop at the cap', LD([R('a', 'REJECT', [repeat])], [], 6, 6).stop)
check('loopDecision: no results does not pass', !LD([]).pass)

// ---------- charter ----------
const RC = raw => P.resolveCharter(raw)
const empty = RC({})
check('charter: {} gives every default', JSON.stringify(empty.charter) === JSON.stringify(P.DEFAULTS) && !empty.warnings.length)
check('charter: {} keeps merge.allowed false', empty.charter.merge.allowed === false)
check('charter: "true" is not true', RC({ merge: { allowed: 'true' } }).charter.merge.allowed === false)
check('charter: max_mutations 40 -> 15', RC({ review: { max_mutations: 40 } }).charter.review.max_mutations === 15)
const foo = RC({ foo: 1 })
check('charter: unknown key gives one warning', foo.warnings.length === 1, foo.warnings)
check('charter: reserved key gives no warning', RC({ lexicon: {}, dungeon_master: {} }).warnings.length === 0)
check('charter: trial is no longer reserved: an unknown trial key gives one warning', RC({ trial: { scroll: 'x' } }).warnings.length === 1)
check('charter: review.pass gives one warning', RC({ review: { pass: 'plain' } }).warnings.length === 1)
check('charter: stop.on_repeat gives one warning', RC({ stop: { on_repeat: true } }).warnings.length === 1)
const when = RC({ merge: { when: ['notes_only', 'known_limits'] } })
check('charter: bad merge.when value dropped with a warning', when.charter.merge.when.join() === 'known_limits' && when.warnings.length === 1)
const zero = RC({ loops: { max_rounds: 0 } })
check('charter: max_rounds 0 -> 6 with a warning', zero.charter.loops.max_rounds === 6 && zero.warnings.length === 1)
// ---------- /chaos:trial (#120): charter, verdict, PR block, advice ----------
const noTrial = RC({})
check('trial charter: no trial key -> mode checks and every default, no warning', noTrial.charter.trial.mode === 'checks' && noTrial.charter.trial.screenshots === 'release' && !noTrial.warnings.length)
const FULL_T = { mode: 'full', start: 'npm run dev', ready: 'http://127.0.0.1:3000/', url: 'http://127.0.0.1:3000/', allow_hosts: ['db'], outside_hosts: ['api.example.test'], deny_hosts: ['sql-shared'] }
const fullOk = RC({ trial: FULL_T })
check('trial charter: a valid full section -> no warning', fullOk.charter.trial.mode === 'full' && !fullOk.warnings.length, fullOk.warnings)
for (const [raw, key, want] of [
  [{ mode: 'sometimes' }, 'mode', 'checks'], [{ surface: 'desktop' }, 'surface', 'web'], [{ browser: 'chrome' }, 'browser', 'auto'],
  [{ screenshots: 'public' }, 'screenshots', 'release'], [{ check_seconds: 900 }, 'check_seconds', 580], [{ ready_seconds: 400 }, 'ready_seconds', 300],
  [{ max_minutes: 0 }, 'max_minutes', 30], [{ max_steps: 'x' }, 'max_steps', 25], [{ allow_hosts: 'db' }, 'allow_hosts', []],
]) {
  const r = RC({ trial: raw })
  check(`trial charter: bad ${key} -> warning and ${JSON.stringify(want)}`, JSON.stringify(r.charter.trial[key]) === JSON.stringify(want) && r.warnings.length === 1, r)
}
const cap580 = RC({ trial: { check_seconds: 580, ready_seconds: 300 } })
check('trial charter: the caps themselves pass', cap580.charter.trial.check_seconds === 580 && cap580.charter.trial.ready_seconds === 300 && !cap580.warnings.length)
const noStart = RC({ trial: { mode: 'full', ready: 'http://127.0.0.1:3000/', url: 'http://127.0.0.1:3000/' } })
check('trial charter: full with no start -> checks', noStart.charter.trial.mode === 'checks' && noStart.warnings.length === 1)
const remoteUrl = RC({ trial: Object.assign({}, FULL_T, { url: 'https://app.example.test/' }) })
check('trial charter: a non-local url -> checks', remoteUrl.charter.trial.mode === 'checks' && remoteUrl.warnings.some(w => /not a local address/.test(w)))
const pubIp = RC({ trial: { allow_hosts: ['db', '10.0.0.5', '127.0.0.2'] } })
check('trial charter: an allow_hosts IP outside loopback is dropped', pubIp.charter.trial.allow_hosts.join() === 'db,127.0.0.2' && pubIp.warnings.length === 1)
const allowUrl = RC({ trial: Object.assign({}, FULL_T, { url: 'http://app.local:3000/', ready: 'http://app.local:3000/', allow_hosts: ['app.local'] }) })
check('trial charter: a url on an allow_hosts name stays full', allowUrl.charter.trial.mode === 'full' && !allowUrl.warnings.length, allowUrl.warnings)

const CC = cmds => ({ checks: { commands: cmds } })
// trial.sh status ends with head=<40 hex>; withHead adds the report head to a status line that has none.
const HV = 'c'.repeat(40)
const withHead = r => (r.status_line && !/ head=/.test(r.status_line) ? Object.assign(r, { status_line: `${r.status_line} head=${r.head}` }) : r)
const rep_ = (o = {}) => withHead(Object.assign({ head: HV, guard: 'pass', guard_rows: [], status_line: 'TRIAL status pass checks=1/1 shots=1', browser: 'playwright-mcp',
  checks: [{ i: 1, command: 'npm test', status: 'pass', seconds: 3 }], up: 'pass', steps: [{ id: 'S1', result: 'pass', evidence: ['shots/S1.png', 'shots/S1.txt'] }] }, o))
const SC = { steps: [{ id: 'S1', from: 'issue', action: 'Open /reports', expect: 'A table', evidence: 'screenshot' }], no_steps_reason: '' }
const TV = (r, scroll = SC, mode = 'full', cmds = ['npm test']) => P.trialVerdict(r, mode, scroll, CC(cmds))
const secs = v => v.findings.map(f => f.where.section).join()
check('trialVerdict: all pass -> APPROVE', TV(rep_()).verdict === 'APPROVE')
const shortHead = TV(rep_({ head: HV.slice(0, 7), status_line: `TRIAL status pass checks=1/1 shots=1 head=${HV}` }))
check('trialVerdict: the head comes from the status line; a short report head of it passes', TV(rep_()).head === HV && shortHead.verdict === 'APPROVE' && shortHead.head === HV, shortHead)
check('trialVerdict: steps [] with a reason -> APPROVE', TV(rep_({ steps: [], status_line: 'TRIAL status pass checks=1/1 shots=0' }), { steps: [], no_steps_reason: 'a config change' }).verdict === 'APPROVE')
const noReason = TV(rep_({ steps: [], status_line: 'TRIAL status pass checks=1/1 shots=0' }), { steps: [], no_steps_reason: '' })
check('trialVerdict: steps [] with no reason -> REJECT trial:scroll', noReason.verdict === 'REJECT' && secs(noReason) === 'trial:scroll')
for (const st of ['fail', 'timeout']) {
  const v = TV(rep_({ checks: [{ i: 1, status: st, first_error: 'Error at /Users/jo/x DB_PASSWORD=hunter2' }], status_line: 'TRIAL status fail checks=0/1 shots=1' }))
  check(`trialVerdict: check ${st} -> REJECT trial:check:1`, v.verdict === 'REJECT' && secs(v) === 'trial:check:1' && v.findings[0].what === 'trial check fails: npm test' && v.findings[0].severity === 'high' && v.findings[0].source === 'trial', v)
  check(`trialVerdict: check ${st}: first_error only in fix, redacted`, !/hunter2|\/Users\/jo/.test(JSON.stringify(v)) && /DB_PASSWORD=…/.test(v.findings[0].fix), v.findings[0])
}
const sf = TV(rep_({ steps: [{ id: 'S1', result: 'fail', observed: 'An empty page', evidence: ['shots/S1.png', 'shots/S1.txt'] }] }))
check('trialVerdict: step fail -> REJECT trial:S1', sf.verdict === 'REJECT' && secs(sf) === 'trial:S1' && sf.findings[0].what === 'trial step S1 fails' && /An empty page/.test(sf.findings[0].fix))
const sb = TV(rep_({ steps: [{ id: 'S1', result: 'blocked', code: 'no-browser' }], status_line: 'TRIAL status pass checks=1/1 shots=0' }))
check('trialVerdict: step blocked -> REJECT trial:S1 with the code', sb.verdict === 'REJECT' && sb.findings[0].what === 'trial step S1 blocked: no-browser')
const down = TV(rep_({ up: 'fail', steps: [{ id: 'S1', result: 'blocked', code: 'app-down' }], status_line: 'TRIAL status fail checks=1/1 shots=0' }))
check('trialVerdict: app-down steps -> only trial:up', secs(down) === 'trial:up', down)
check('trialVerdict: null report -> null', P.trialVerdict(null, 'full', SC, CC([])) === null)
check('trialVerdict: what is stable across errors (limitKey)', P.limitKey(sf.findings[0].what) === P.limitKey(TV(rep_({ steps: [{ id: 'S1', result: 'fail', observed: 'Other words 42', evidence: ['shots/S1.png', 'shots/S1.txt'] }] })).findings[0].what))
for (const [name, r, scroll] of [
  ['check count differs', rep_({ checks: [] , status_line: 'TRIAL status pass checks=0/1 shots=1' }), SC],
  ['a missing check index', rep_({ checks: [{ i: 2, status: 'pass' }] }), SC],
  ['a repeated check index', rep_({ checks: [{ i: 1, status: 'pass' }, { i: 1, status: 'pass' }], status_line: 'TRIAL status pass checks=2/1 shots=1' }), SC],
  ['a status outside the schema', rep_({ checks: [{ i: 1, status: 'ok' }], status_line: 'TRIAL status pass checks=0/1 shots=1' }), SC],
  ['a step id not in the scroll', rep_({ steps: [{ id: 'S1', result: 'pass', evidence: ['shots/S1.png', 'shots/S1.txt'] }, { id: 'S9', result: 'pass', evidence: ['out/S9.txt'] }] }), SC],
  ['a scroll step missing', rep_({ steps: [], status_line: 'TRIAL status pass checks=1/1 shots=0' }), SC],
  ['a pass step with no evidence file', rep_({ steps: [{ id: 'S1', result: 'pass', evidence: [] }], status_line: 'TRIAL status pass checks=1/1 shots=0' }), SC],
  ['a screenshot with no S1.txt', rep_({ steps: [{ id: 'S1', result: 'pass', evidence: ['shots/S1.png'] }] }), SC],
  ['status line counts differ', rep_({ status_line: 'TRIAL status pass checks=1/1 shots=4' }), SC],
  ['no status line', rep_({ status_line: '' }), SC],
  ['a status line with no head', rep_({ status_line: 'TRIAL status pass checks=1/1 shots=1 head=unknown' }), SC],
  ['a status line head that is not the report head', rep_({ status_line: `TRIAL status pass checks=1/1 shots=1 head=${'d'.repeat(40)}` }), SC],
]) {
  const v = TV(r, scroll)
  check(`trialVerdict shape: ${name} -> REJECT trial:report`, v.verdict === 'REJECT' && v.findings.some(f => f.where.section === 'trial:report'), v)
}
const runnerOk = P.trialVerdict(rep_({ up: 'skipped', steps: [], status_line: 'TRIAL status pass checks=1/1 shots=0' }), 'checks', null, CC(['npm test']))
check('trialVerdict: a checks-only run that passes -> APPROVE', runnerOk.verdict === 'APPROVE', runnerOk)
const prepFail = TV(rep_({ status_line: 'TRIAL status fail checks=1/1 shots=1' }))
check('trialVerdict: status fail with all checks pass (prepare or seed failed) -> REJECT trial:prepare', prepFail.verdict === 'REJECT' && secs(prepFail) === 'trial:prepare', prepFail)
const upFail = TV(rep_({ up: 'fail', steps: [{ id: 'S1', result: 'blocked', code: 'app-down', evidence: [] }], status_line: 'TRIAL status fail checks=1/1 shots=0' }))
check('trialVerdict: status fail from up only -> trial:up, not trial:prepare', secs(upFail) === 'trial:up', upFail)

const TM = { skipped: false, status: 'pass', head: 'abc1234def', evidence: [{ summary: 'checks 1/1 pass; scroll 1 of 1 steps pass', checks: [{ i: 1, status: 'pass', seconds: 4 }],
  steps: [{ id: 'S1', action: 'Open http://127.0.0.1:3000/x as /Users/jo with DB_PASSWORD=hunter2', expect: 'Server=sql.example.test;Password=hunter2 shows', result: 'pass' }],
  scroll: [{ id: 'S1', from: 'issue', action: 'Type jo@acme-example.co.uk', expect: 'gh' + 'p_abcdefghijklmnopqrstuvwxyz' }], shots: ['S1'] }] }
const md = P.trialMarkdown(TM, Object.assign(CC(['npm test -- --url=postgres://u:p@db.example.test/x']), { trial: { mode: 'full' } }))
check('trialMarkdown: markers and a placeholder per screenshot', md.startsWith('<!-- chaos:trial evidence -->') && md.endsWith('<!-- /chaos:trial evidence -->') && md.includes('<!-- chaos:pic S1 -->'))
check('trialMarkdown: no connection string, user path, value, e-mail or token', !/hunter2|\/Users\/jo|sql\.example\.test|db\.example\.test|acme-example|ghp_|127\.0\.0\.1/.test(md), md)
const mdRef = P.trialMarkdown({ status: 'refused', guard_rows: [{ host: 'api.example.test', rule: 'unknown', source: '.env:PAYMENTS_URL' }], evidence: [] }, { checks: { commands: [] }, trial: { mode: 'checks' } })
check('trialMarkdown: a refusal names the key only, never the host', /key `PAYMENTS_URL`/.test(mdRef) && !/example\.test/.test(mdRef), mdRef)
const adv = P.refusalAdvice([{ host: 'api.example.test', rule: 'unknown', source: '.env:PAYMENTS_URL' }, { host: 'sql.example.test', rule: 'data-store', source: '.env:DB_HOST' }])
check('refusalAdvice: unknown -> outside_hosts and deny_hosts YAML and --add-host', /outside_hosts:\n    - api\.example\.test/.test(adv) && /deny_hosts:\n    - api\.example\.test/.test(adv) && /--add-host api\.example\.test/.test(adv))
check('refusalAdvice: data-store -> no offer', /sql\.example\.test` \(from `\.env:DB_HOST`\) looks like a database server/.test(adv) && !/add-host sql/.test(adv) && /can never be listed/.test(adv))
const args_ = P.trialArgsText(Object.assign(CC(['npm test', 'npm run lint']), { trial: P.resolveCharter({ trial: FULL_T }).charter.trial }), '/tmp/wt', 3)
check('trialArgsText: workdir, checks, watchdog and run lines', /^workdir=\/tmp\/wt$/m.test(args_) && /^check=npm test$/m.test(args_) && /^check=npm run lint$/m.test(args_) && /^watchdog_seconds=1800$/m.test(args_) && /^run=3$/m.test(args_) && /^allow_hosts=db$/m.test(args_))

const MC = (trial, mode = 'checks') => P.mergeDecision({ charter: Object.assign(RC({ merge: { allowed: true } }).charter, { trial: { mode } }), reason: 'approved', verdict: 'APPROVE', botRound: 1, files: ['src/a.js'], limits: [], trial, head: 'a'.repeat(40) })
check('mergeDecision trial: pass on the PR head -> merge', MC({ status: 'pass', head: 'a'.repeat(40) }).merge)
check('mergeDecision trial: pass on a short SHA of the head -> merge', MC({ status: 'pass', head: 'aaaaaaa' }).merge)
const MS = trial => P.mergeDecision({ charter: Object.assign(RC({ merge: { allowed: true } }).charter, { trial: { mode: 'checks' } }), reason: 'approved', verdict: 'APPROVE', botRound: 1, files: ['src/a.js'], limits: [], trial, head: 'aaaaaaa' })
check('mergeDecision trial: a full trial head on a short PR head -> merge (same rule as sameSha)', MS({ status: 'pass', head: 'a'.repeat(40) }).merge && !MS({ status: 'pass', head: 'b'.repeat(40) }).merge)
check('mergeDecision trial: pass on another head -> no merge', !MC({ status: 'pass', head: 'b'.repeat(40) }).merge && /trial not passed on the PR head/.test(MC({ status: 'pass', head: 'b'.repeat(40) }).why))
check('mergeDecision trial: fail -> no merge', !MC({ status: 'fail', head: 'a'.repeat(40) }).merge)
check('mergeDecision trial: no trial -> no merge', !MC(null).merge)
check('mergeDecision trial: skipped no-checks or no-user-paths -> merge', MC({ status: 'skipped', skip_reason: 'no-checks' }).merge && MC({ status: 'skipped', skip_reason: 'no-user-paths' }).merge)
check('mergeDecision trial: mode off -> merge with no trial', MC(null, 'off').merge)
check('mergeDecision trial: pass on an empty or 6-char head -> no merge', !MC({ status: 'pass', head: '' }).merge && !MC({ status: 'pass', head: 'aaaaaa' }).merge)
const MD = (allowed, trial) => P.mergeDecision({ charter: Object.assign(RC({ merge: { allowed } }).charter, { trial: { mode: 'checks' } }), reason: 'approved', verdict: 'APPROVE', botRound: 1, files: ['src/a.js'], limits: [], trial, head: 'a'.repeat(40) })
check('mergeDecision trial: merge.allowed false and an old trial -> empty reason', JSON.stringify(MD(false, { status: 'pass', head: 'b'.repeat(40) })) === JSON.stringify({ merge: false, why: '' }))

const ti = process.argv.indexOf('--template')
if (ti > 0) {
  const tpl = RC(JSON.parse(readFileSync(process.argv[ti + 1], 'utf8')))
  check('setup-charter template: no warnings', tpl.warnings.length === 0, tpl.warnings)
  check('setup-charter template: merge.allowed false', tpl.charter.merge.allowed === false)
} else console.log('NOTE setup-charter template case skipped (no --template file given)')

// ---------- the workflow, with fake agents ----------
const body = text.replace('export const meta', 'const meta')
const AsyncFunction = (async () => {}).constructor
const main = new AsyncFunction('args', 'agent', 'parallel', 'pipeline', 'log', 'phase', 'budget', 'workflow', body)

const ok = { ok: true }
// Fake heads are full 40-character SHAs: the merge check hands over on anything else.
const H1 = '1'.repeat(40), H2 = '2'.repeat(40), H3 = '3'.repeat(40), H5 = '5'.repeat(40), H9 = '9'.repeat(40)
const DEFAULT = [
  [/plan: planner$/, { files: ['src/a.js'], open_questions: 0 }],
  [/capture$/, { files: ['src/a.js'], parts_found: 1, parts_expected: 1, open_questions_unanswered: 0, limits: [] }],
  [/plan: post$/, { urls: ['https://example.invalid/c/1'], rev: 1 }],
  [/: panel$/, { agents: [], personal_data: false }],
  [/ r\d+: diff$/, { files: ['src/a.js'] }],
  [/ fix r\d+$/, { head: H2, outcomes: [], files_touched: [] }],
  [/worktree$/, { path: '/tmp/wt', head: H1, ahead: 0, behind: 0, diverged: false }],
  [/build: implement$/, { ok: true, head_sha: H1 }],
  [/ ship$/, { pr: 100, url: 'https://example.invalid/pr/100', head: H1 }],
  [/rebuild$/, { limits: [], dropped: [], max_id: 0 }],
  [/bot wait (\d+)$/, (p, k, m) => ({ found: true, round: Number(m[1]), verdict: 'APPROVE', findings: [], files: ['src/a.js'], head: H1 })],
  [/triage$/, { items: [] }],
  [/: push/, { head: H3, pushed: true, on_remote: true, posted_at: '2026-01-01T00:00:00Z' }],
  [/(: reply|hand over)$/, ok],
  [/after: merge check$/, { head: H1, changed: 1, files: ['src/a.js'] }],
  [/after: merge$/, { merged: true }],
  [/build: scribe$/, { surface: 'web', preconditions: [], steps: [{ id: 'S1', from: 'issue: Done looks like 1', action: 'Open /reports', expect: 'A table', evidence: 'screenshot' }], no_steps_reason: '' }],
  [/trial \d+: (runner|tester)$/, p => passReport(p)],
  [/trial: read scroll$/, { steps: [], no_steps_reason: 'missing' }],
  [/trial: (down|pictures|sweep)$/, ok],
  [/ r\d+: /, { verdict: 'APPROVE', findings: [] }],
]
// A passing trial report for the run in the prompt: one row per check, one step per scroll step.
function passReport(p, over = {}) {
  const n = Number((p.match(/for i = 1 to (\d+)/) || [])[1] || 0)
  const tester = /trial tester/.test(p)
  const ids = tester ? [...p.matchAll(/"id": "(S\d+)"/g)].map(m => m[1]) : []
  const steps = ids.map(id => ({ id, result: 'pass', evidence: [`shots/${id}.png`, `shots/${id}.txt`] }))
  const head = (p.match(/the expected head is ([0-9a-f]{7,40})/) || [])[1] || H1
  return withHead(Object.assign({ head, guard: 'pass', guard_rows: [], status_line: `TRIAL status pass checks=${n}/${n} shots=${steps.length}`, browser: tester ? 'playwright-mcp' : 'none',
    checks: Array.from({ length: n }, (_, i) => ({ i: i + 1, command: 'c', status: 'pass', seconds: 1 })), up: tester ? 'pass' : 'skipped', steps }, over))
}

async function run(issues, charter = {}, rules = [], extra = {}) {
  const calls = []
  const counts = new Map()
  const respond = (label, prompt) => {
    for (const [re, v] of rules.concat(DEFAULT)) {
      const m = label.match(re)
      if (!m) continue
      const k = (counts.get(re) || 0) + 1
      counts.set(re, k)
      return typeof v === 'function' ? v(prompt, k, m) : JSON.parse(JSON.stringify(v))
    }
    throw new Error(`no fake answer for label ${label}`)
  }
  const agent = async (prompt, opts) => { calls.push({ label: opts.label, prompt, opts }); return respond(opts.label, prompt) }
  const parallel = thunks => Promise.all(thunks.map(t => Promise.resolve().then(t).catch(() => null)))
  const pipeline = (items, ...stages) => Promise.all(items.map(async (it, i) => { let r = it; for (const s of stages) r = await s(r, it, i); return r }))
  const args = Object.assign({
    version: 1, repo: 'example/repo', repo_path: '/tmp/repo', base: 'main', work_dir: '/tmp/cq', run_stamp: '20260101T0900',
    plugin_root: '/tmp/plugin', charter_raw: charter, sequential: false,
    issues: issues.map(i => Object.assign({ title: `Issue ${i.n}`, url: '', plan_comment_ids: [], answers: [], branch: null, pr: null, pr_state: null }, i)),
  }, extra)
  const RealDate = Date
  const realRandom = Math.random
  globalThis.Date = class extends RealDate {
    constructor(...a) { if (!a.length) throw new Error('argless new Date() in the script'); super(...a) }
    static now() { throw new Error('Date.now() in the script') }
  }
  Math.random = () => { throw new Error('Math.random() in the script') }
  try {
    const res = await main(args, agent, parallel, pipeline, () => {}, () => {}, { total: null }, null)
    return { res, calls, q: n => res.quests.find(x => x.n === n), has: re => calls.some(c => re.test(c.label)), count: re => calls.filter(c => re.test(c.label)).length, find: re => calls.find(c => re.test(c.label)), idx: re => calls.findIndex(c => re.test(c.label)) }
  } finally { globalThis.Date = RealDate; Math.random = realRandom }
}

const ONE = [{ n: 1 }]
const MERGE = { merge: { allowed: true } }
const MERGE_KL = { merge: { allowed: true, when: ['plain_approve', 'known_limits'] } }
const fixAll = action => (p, k) => ({ head: H2, files_touched: [], outcomes: [...p.matchAll(/"id": "([^"]+)"/g)].map(m => ({ finding_id: m[1], action, kind: 'not-a-problem', reason: 'r' })) })
const triageAll = action => p => ({ items: [...p.matchAll(/"id": "([^"]+)"/g)].map(m => ({ finding_id: m[1], action, kind: 'known-limit', reason: 'r' })) })
const bot = (verdict, findings, round) => (p, k) => ({ found: true, round: round || k, verdict: typeof verdict === 'function' ? verdict(k) : verdict, findings: typeof findings === 'function' ? findings(k) : findings, files: ['src/a.js'], head: H1 })
const BF = (what = 'Name is unclear', sev = 'low') => ({ severity: sev, what, where: { file: 'src/a.js', line: 12 }, comment_id: 'c1' })

const cases_ = [
  ['happy path, merge not allowed: no merge call, one hand-over, no triage', async () => {
    const r = await run(ONE)
    check('happy: handed over', r.q(1).result === 'handed-over', r.q(1))
    check('happy: no merge call', !r.has(/after: merge$/))
    check('happy: one hand-over call', r.count(/hand over/) === 1)
    check('bot APPROVE: no triage call', !r.has(/triage/))
  }],
  ['happy path, merge allowed: one merge call', async () => {
    const r = await run(ONE, MERGE)
    check('agent_calls counts every call', r.res.agent_calls === r.calls.length, r.res.agent_calls)
    const tests = r.find(/build r1: tests$/).prompt
    check('tests angle: mutations in a throwaway worktree', tests.includes('git -C /tmp/wt worktree add --detach /tmp/cq/issue-1/mut-r1 HEAD') && !/<wt>|<issue-dir>|<seq>/.test(tests))
    check('parliament prompt: 5-turn budget', /at most 5 turns/.test(r.find(/build r1: grumpy-code-reviewer$/).prompt) && !/at most 5 turns/.test(tests))
    check('happy merge: merged', r.q(1).result === 'merged' && r.count(/after: merge$/) === 1, r.q(1))
    check('happy merge: result line', r.q(1).line === '#1 → PR #100 merged after 1 bot rounds', r.q(1).line)
    const kl = await run(ONE, { merge: { allowed: true, when: ['known_limits'] } })
    check('no merge on a plain approve without plain_approve in merge.when', !kl.has(/after: merge$/))
  }],
  ['plan: fixable note -> fixer, round 2 approves', async () => {
    const r = await run(ONE, {}, [[/plan r1: correctness$/, { verdict: 'APPROVE-WITH-NOTES', findings: [{ severity: 'low', what: 'Typo', where: { section: 'In short' } }] }]])
    check('note: one plan fixer call', r.count(/plan fix r1$/) === 1)
    check('note: round 2 runs, no round 3', r.has(/plan r2: correctness$/) && !r.has(/plan r3: /))
  }],
  ['plan: note recorded as a known limit -> round 2 repeat passes known-limits-only', async () => {
    const note = { verdict: 'APPROVE-WITH-NOTES', findings: [{ severity: 'low', what: 'Estimate is vague', where: { section: 'Estimate' } }] }
    const r = await run(ONE, {}, [[/plan r[12]: correctness$/, note], [/plan fix r1$/, fixAll('limit')]])
    check('kl-only: round 2 ran', r.has(/plan r2: correctness$/))
    check('kl-only: no round 3 and no round-2 fixer', !r.has(/plan r3: /) && !r.has(/plan fix r2/))
    check('kl-only: post header names the known limits', /reviewers approve; 1 known limits/.test(r.find(/plan: post/).prompt))
  }],
  ['build: critical finding returned as limit -> critical-unfixed, no push', async () => {
    const r = await run(ONE, {}, [[/build r1: correctness$/, { verdict: 'REJECT', findings: [{ severity: 'critical', what: 'SQL injection', where: { file: 'src/a.js', line: 3 } }] }], [/build fix r1$/, fixAll('limit')]])
    check('critical: stopped', r.q(1).result === 'critical-unfixed', r.q(1))
    check('critical: no ship or push call', !r.has(/ ship$/) && !r.has(/push/))
  }],
  ['null reviewer: one re-dispatch, then counts as changes', async () => {
    const r = await run(ONE, {}, [[/plan r1: risk/, null]])
    check('null: re-dispatched once', r.count(/plan r1: risk/) === 2 && r.has(/plan r1: risk \(retry\)$/))
    check('null: another round runs', r.has(/plan r2: risk$/))
    check('null: a council angle gets no fallback', !r.has(/fallback/) && r.q(1).fallbacks.length === 0, r.q(1).fallbacks)
  }],
  ['null chaos: reviewer -> one general-purpose fallback, recorded', async () => {
    const r = await run(ONE, {}, [[/build r1: grumpy-security-nag$/, null]])
    const fb = r.find(/build r1: grumpy-security-nag \(fallback\)$/)
    check('fallback: two calls, no same-type retry', r.count(/build r1: grumpy-security-nag/) === 2 && !r.has(/grumpy-security-nag \(retry\)/))
    check('fallback: general-purpose with the role file', fb && fb.opts.agentType === 'general-purpose' && fb.prompt.includes('/tmp/plugin/agents/grumpy-security-nag.md'))
    check('fallback: read-only tools only', fb && fb.prompt.includes('Use only Read, Grep and Glob'))
    check('fallback: recorded, result passes', JSON.stringify(r.q(1).fallbacks) === '[{"agent":"grumpy-security-nag","stage":"build","round":1}]' && !r.has(/build r2: /) && r.q(1).result === 'handed-over', r.q(1))
    check('fallback: result line and PR body say so', /Reviewer grumpy-security-nag fell back to general-purpose 1x\.$/.test(r.q(1).line) && /Reviewer fallbacks: Reviewer grumpy-security-nag/.test(r.find(/ ship$/).prompt), r.q(1).line)
    const both = await run(ONE, {}, [[/build r1: grumpy-security-nag/, null]], { plugin_root: '' })
    check('fallback null too: failed reviewer, another round runs', both.count(/build r1: grumpy-security-nag/) === 2 && both.has(/build r2: grumpy-security-nag$/))
    check('fallback: no plugin root -> names the role file', /agents\/grumpy-security-nag\.md of the Parliament of Chaos plugin/.test(both.find(/\(fallback\)$/).prompt))
    const two = await run(ONE, {}, [[/r1: grumpy-security-nag$/, null]])
    check('fallback: counted per agent across stages', /Reviewer grumpy-security-nag fell back to general-purpose 2x\.$/.test(two.q(1).line), two.q(1).line)
    const bf = await run(ONE, {}, [[/bot wait \d+$/, bot(k => (k < 3 ? 'REJECT' : 'APPROVE'), k => (k < 3 ? [BF(`Problem ${k}`, 'medium')] : []))], [/bot-fix r1: grumpy-security-nag$/, null]])
    check('fallback: a bot-fix fallback records the bot round', JSON.stringify(bf.q(1).fallbacks.map(f => f.stage + f.round)) === '["bot-fix1","bot-fix2"]', bf.q(1).fallbacks)
  }],
  ['round 3 dispatches only angles not done, plus the floor', async () => {
    const rej = (p, k) => ({ verdict: 'REJECT', findings: [{ severity: 'medium', what: `Problem ${'abcdef'[k]}`, where: { file: 'x.js', line: 1 } }] })
    const r = await run(ONE, {}, [[/plan: panel$/, { agents: ['grumpy-testing-tyrant', 'grumpy-budget-hawk'] }],
      [/plan r[12]: correctness$/, rej], [/plan r[12]: grumpy-testing-tyrant$/, rej]])
    check('round 3 council: only correctness', r.has(/plan r3: correctness$/) && !r.has(/plan r3: risk$/) && !r.has(/plan r3: scope$/))
    check('round 3 parliament: tyrant + floor, not budget-hawk', r.has(/plan r3: grumpy-testing-tyrant$/) && r.has(/plan r3: grumpy-security-nag$/) && r.has(/plan r3: grumpy-code-reviewer$/) && !r.has(/plan r3: grumpy-budget-hawk$/))
  }],
  ['plan never approves -> plan-not-converged, no post or build', async () => {
    const r = await run(ONE, {}, [[/plan r\d+: correctness$/, (p, k) => ({ verdict: 'REJECT', findings: [{ severity: 'medium', what: `Gap ${'abcdefghij'[k]}`, where: { section: 'x' } }] })]])
    check('not converged: result', r.q(1).result === 'plan-not-converged', r.q(1))
    check('not converged: 6 rounds', r.has(/plan r6: correctness$/) && !r.has(/plan r7/))
    check('not converged: no post, worktree or implement', !r.has(/plan: post/) && !r.has(/worktree/) && !r.has(/implement/))
  }],
  ['bot notes recorded as limits -> reply + rerun, round 2 known-limits; merge rules', async () => {
    const rules = [[/bot wait \d+$/, bot('APPROVE-WITH-NOTES', [BF()])], [/triage$/, triageAll('limit')]]
    const r = await run(ONE, MERGE_KL, rules)
    check('bot kl: no fix call', !r.has(/bot fix/))
    check('bot kl: round 1 push call posts the rerun comment', /exactly "\/council"/.test(r.find(/bot r1: push/).prompt))
    check('bot kl: round 2 replies, merges', r.has(/bot r2: reply$/) && r.q(1).result === 'merged', r.q(1))
    const r2 = await run(ONE, MERGE, rules)
    check('bot kl: no merge without known_limits in merge.when', !r2.has(/after: merge$/) && r2.q(1).stop_reason === 'known-limits')
    const r3 = await run(ONE, { merge: { allowed: true, when: ['known_limits'], max_bot_rounds: 1 } }, rules)
    check('bot kl: no merge above max_bot_rounds', !r3.has(/after: merge$/))
    const r4 = await run(ONE, {}, [[/bot wait \d+$/, bot('APPROVE-WITH-NOTES', k => (k === 2 ? [BF(), BF('Fresh problem here')] : [BF()]))], [/triage$/, triageAll('limit')]])
    check('bot kl: a repeat plus a new finding is triaged, not a stop', r4.has(/bot r2: triage$/) && r4.has(/bot r3: reply$/), r4.calls.map(c => c.label))
  }],
  ['bot REJECT with known limits only -> no merge, one hand-over', async () => {
    const r = await run(ONE, MERGE_KL, [[/bot wait \d+$/, bot('REJECT', [BF()])], [/triage$/, triageAll('limit')]])
    check('reject kl: stop reason known-limits', r.q(1).stop_reason === 'known-limits', r.q(1))
    check('reject kl: no merge, one hand-over', !r.has(/after: merge$/) && r.count(/hand over/) === 1)
    check('reject kl: line says bot REJECT', /bot REJECT: needs a person/.test(r.q(1).line), r.q(1).line)
  }],
  ['a fixed finding that returns twice -> one more fix, then fix-not-working', async () => {
    const r = await run(ONE, {}, [[/bot wait \d+$/, bot('REJECT', [BF('Off by one in loop', 'medium')])]])
    check('fix-not-working: two fix calls', r.count(/bot fix r\d+$/) === 2, r.calls.map(c => c.label))
    check('fix-not-working: result', r.q(1).result === 'fix-not-working', r.q(1))
  }],
  ['merge.max_bot_rounds 2, APPROVE in round 3 -> hand-over requests review', async () => {
    const r = await run(ONE, { merge: { allowed: true, max_bot_rounds: 2 }, after: { request_review: ['example-reviewer'] } }, [[/bot wait \d+$/, bot('APPROVE', [], 3)]])
    check('max_bot_rounds: no merge', !r.has(/after: merge$/))
    check('max_bot_rounds: hand-over requests the reviewer', /--add-reviewer example-reviewer/.test(r.find(/hand over/).prompt))
  }],
  ['build High recorded as not-a-problem -> no merge, names KL-1', async () => {
    const r = await run(ONE, MERGE, [[/build r1: correctness$/, { verdict: 'REJECT', findings: [{ severity: 'high', what: 'Race on save', where: { file: 'src/a.js', line: 9 } }] }], [/build fix r1$/, fixAll('limit')]])
    const ship = r.find(/ ship$/).prompt
    check('high: ship prompt holds the block with KL-1 in full', /chaos:quest known-limits/.test(ship) && /- KL-1 \(build round 1, high\)/.test(ship) && !/<details>/.test(ship))
    check('high: no merge, hand-over names KL-1', !r.has(/after: merge$/) && /high known limit KL-1: needs a person/.test(r.q(1).line), r.q(1).line)
  }],
  ['protected files -> no merge', async () => {
    for (const f of ['.github/charter.yml', '.github/CODEOWNERS', '.github/workflows/gate.yml', '.claude-plugin/plugin.json']) {
      const r = await run(ONE, MERGE, [[/bot wait \d+$/, (p, k) => ({ found: true, round: 1, verdict: 'APPROVE', findings: [], files: [f], head: H1 })]])
      check(`protected ${f}: no merge`, !r.has(/after: merge$/) && /touches protected files/.test(r.q(1).line))
    }
  }],
  ['merge check: fresh PR file list and head decide again; the merge is pinned to the head', async () => {
    const ok_ = await run(ONE, MERGE)
    check('merge check: runs before the merge, merge pins the head', ok_.idx(/after: merge check$/) >= 0 && ok_.idx(/after: merge check$/) < ok_.idx(/after: merge$/) && new RegExp(`--match-head-commit ${H1}`).test(ok_.find(/after: merge$/).prompt))
    const prot = await run(ONE, MERGE, [[/after: merge check$/, { head: H1, changed: 2, files: ['src/a.js', '.github/workflows/gate.yml'] }]])
    check('merge check: a protected file in the fresh list -> no merge', !prot.has(/after: merge$/) && /touches protected files/.test(prot.q(1).line), prot.q(1).line)
    const moved = await run(ONE, MERGE, [[/after: merge check$/, { head: H9, changed: 1, files: ['src/a.js'] }]])
    check('merge check: head moved -> no merge', !moved.has(/after: merge$/) && /head changed before the merge/.test(moved.q(1).line), moved.q(1).line)
    const none = await run(ONE, MERGE, [[/after: merge check$/, { head: H1, changed: 0, files: [] }]])
    check('merge check: empty fresh list -> no merge', !none.has(/after: merge$/) && /PR file list unknown/.test(none.q(1).line), none.q(1).line)
    const nul = await run(ONE, MERGE, [[/after: merge check/, null]])
    check('merge check: no result -> merge-failed after one re-dispatch, no merge', nul.q(1).result === 'merge-failed' && nul.count(/after: merge check/) === 2 && !nul.has(/after: merge$/), nul.q(1))
    const FULL = 'abc1234' + 'd'.repeat(33)
    const short = await run(ONE, MERGE, [[/bot wait \d+$/, (p, k) => ({ found: true, round: k, verdict: 'APPROVE', findings: [], files: ['src/a.js'], head: 'abc1234' })], [/after: merge check$/, { head: FULL, changed: 1, files: ['src/a.js'] }]])
    check('merge check: short SHA from the wait matches the full SHA -> merged, pinned to the full SHA', short.q(1).result === 'merged' && new RegExp(`--match-head-commit ${FULL}`).test(short.find(/after: merge$/).prompt), short.q(1))
    const rev = await run(ONE, MERGE, [[/bot wait \d+$/, (p, k) => ({ found: true, round: k, verdict: 'APPROVE', findings: [], files: ['src/a.js'], head: FULL })], [/after: merge check$/, { head: 'abc1234', changed: 1, files: ['src/a.js'] }]])
    check('merge check: a short fresh SHA -> no merge', !rev.has(/after: merge$/) && /PR head is not a full SHA/.test(rev.q(1).line), rev.q(1).line)
    for (const head of [FULL.toUpperCase(), `${FULL} --admin`, `--admin ${FULL}`, '', 42]) {
      const bad = await run(ONE, MERGE, [[/after: merge check$/, { head, changed: 1, files: ['src/a.js'] }]])
      check(`merge check: fresh head ${JSON.stringify(head)} -> no merge`, !bad.has(/after: merge$/) && /PR head is not a full SHA/.test(bad.q(1).line), bad.q(1).line)
    }
    const other = await run(ONE, MERGE, [[/bot wait \d+$/, (p, k) => ({ found: true, round: k, verdict: 'APPROVE', findings: [], files: ['src/a.js'], head: 'abc1235' })], [/after: merge check$/, { head: FULL, changed: 1, files: ['src/a.js'] }]])
    check('merge check: a different short SHA -> no merge', !other.has(/after: merge$/) && /head changed before the merge/.test(other.q(1).line), other.q(1).line)
    const tiny = await run(ONE, MERGE, [[/bot wait \d+$/, (p, k) => ({ found: true, round: k, verdict: 'APPROVE', findings: [], files: ['src/a.js'], head: 'abc' })], [/after: merge check$/, { head: FULL, changed: 1, files: ['src/a.js'] }]])
    check('merge check: a SHA prefix under 7 characters -> no merge', !tiny.has(/after: merge$/) && /head changed before the merge/.test(tiny.q(1).line), tiny.q(1).line)
    const big = await run(ONE, MERGE, [[/after: merge check$/, { head: H1, changed: 3000, files: ['src/a.js'] }]])
    check('merge check: 3000 changed files -> no merge', !big.has(/after: merge$/) && /PR file list may be incomplete/.test(big.q(1).line), big.q(1).line)
    const noCount = await run(ONE, MERGE, [[/after: merge check$/, { head: H1, files: ['src/a.js'] }]])
    check('merge check: no changed-file count -> no merge', !noCount.has(/after: merge$/) && /PR file list may be incomplete/.test(noCount.q(1).line), noCount.q(1).line)
    const cut = await run(ONE, MERGE, [[/after: merge check$/, { head: H1, changed: 40, files: Array.from({ length: 30 }, (_, n) => `src/f${n}.js`) }]])
    check('merge check: 30 files for 40 changed -> no merge', !cut.has(/after: merge$/) && /PR file list may be incomplete/.test(cut.q(1).line), cut.q(1).line)
    const dup = await run(ONE, MERGE, [[/after: merge check$/, { head: H1, changed: 2, files: ['src/a.js', 'src/a.js'] }]])
    check('merge check: a repeated path does not count twice -> no merge', !dup.has(/after: merge$/) && /PR file list may be incomplete/.test(dup.q(1).line), dup.q(1).line)
  }],
  ['merge: behind re-enters the bot stage under merge.max_bot_rounds; checks and head stops', async () => {
    const behind = { merged: false, behind: true, head: H1, posted_at: '2026-01-01T01:00:00Z' }
    const MB2 = { merge: { allowed: true, max_bot_rounds: 2 } }
    const once = await run(ONE, MB2, [[/after: merge$/, (p, k) => (k === 1 ? behind : { merged: true })]])
    check('behind once: bot round 2, then merged', once.q(1).result === 'merged' && once.count(/after: merge$/) === 2 && once.q(1).line === '#1 → PR #100 merged after 2 bot rounds', once.q(1))
    check('behind once: the merge check runs again before the second merge', once.count(/after: merge check$/) === 2 && once.calls.filter(c => /after: merge( check)?$/.test(c.label)).map(c => c.label.replace(/^.*after: /, '')).join(',') === 'merge check,merge,merge check,merge')
    check('behind once: wait 2 looks after the rerun comment', /created after 2026-01-01T01:00:00Z/.test(once.find(/bot wait 2$/).prompt))
    // The behind merge pushes a new head; the second merge check must read it again.
    const moved2 = { ...behind, head: H5 }
    const wait2 = [/bot wait (\d+)$/, (p, k, m) => ({ found: true, round: Number(m[1]), verdict: 'APPROVE', findings: [], files: ['src/a.js'], head: m[1] === '1' ? H1 : H5 })]
    const check2 = (second) => [/after: merge check$/, (p, k) => (k === 1 ? { head: H1, changed: 1, files: ['src/a.js'] } : second)]
    const fresh2 = await run(ONE, MB2, [[/after: merge$/, (p, k) => (k === 1 ? moved2 : { merged: true })], wait2, check2({ head: H5, changed: 1, files: ['src/a.js'] })])
    check('behind once: the second merge is pinned to the head from the second merge check', fresh2.q(1).result === 'merged' && new RegExp(`--match-head-commit ${H5}`).test(fresh2.calls.filter(c => /after: merge$/.test(c.label))[1].prompt), fresh2.q(1))
    check('behind once: bot wait 2 looks for the head the behind merge pushed', new RegExp(`for head ${H5}`).test(fresh2.find(/bot wait 2$/).prompt))
    const badBehind = await run(ONE, MB2, [[/after: merge$/, (p, k) => (k === 1 ? { ...behind, head: `${H5} --admin` } : { merged: true })], wait2, check2({ head: H1, changed: 1, files: ['src/a.js'] })])
    check('behind once: a behind head that is not a full SHA -> hand-over, no bot wait 2', badBehind.q(1).result === 'handed-over' && !badBehind.has(/bot wait 2$/) && badBehind.count(/after: merge$/) === 1 && /behind merge head is not a full SHA/.test(badBehind.q(1).line), badBehind.q(1))
    const noHead = await run(ONE, MB2, [[/after: merge$/, (p, k) => (k === 1 ? { ...behind, head: undefined } : { merged: true })], wait2, check2({ head: H1, changed: 1, files: ['src/a.js'] })])
    check('behind once: a behind merge with no head -> hand-over, no bot wait 2', noHead.q(1).result === 'handed-over' && !noHead.has(/bot wait 2$/) && /behind merge head is not a full SHA/.test(noHead.q(1).line), noHead.q(1))
    const prot2 = await run(ONE, MB2, [[/after: merge$/, (p, k) => (k === 1 ? moved2 : { merged: true })], wait2, check2({ head: H5, changed: 2, files: ['src/a.js', '.github/workflows/gate.yml'] })])
    check('behind once: a protected file in the second merge check -> no second merge', prot2.count(/after: merge$/) === 1 && prot2.count(/after: merge check$/) === 2 && /touches protected files/.test(prot2.q(1).line), prot2.q(1).line)
    const stale2 = await run(ONE, MB2, [[/after: merge$/, (p, k) => (k === 1 ? moved2 : { merged: true })], wait2, check2({ head: H9, changed: 1, files: ['src/a.js'] })])
    check('behind once: a moved head in the second merge check -> no second merge', stale2.count(/after: merge$/) === 1 && /head changed before the merge/.test(stale2.q(1).line), stale2.q(1).line)
    const twice = await run(ONE, MB2, [[/after: merge$/, behind]])
    check('behind twice: round 3 is above max_bot_rounds 2 -> hand-over', twice.q(1).result === 'handed-over' && twice.count(/after: merge$/) === 2 && twice.count(/after: merge check$/) === 2 && /bot round 3 is above merge\.max_bot_rounds \(2\)/.test(twice.q(1).line), twice.q(1).line)
    const failed = await run(ONE, MERGE, [[/after: merge$/, { merged: false, checks_failed: ['gate'] }]])
    check('checks failed: one hand-over, stop reason checks-failed', failed.count(/hand over/) === 1 && failed.q(1).stop_reason === 'checks-failed' && /checks failed: gate/.test(failed.q(1).line), failed.q(1))
    const moved = await run(ONE, MERGE, [[/after: merge$/, { merged: false, head_changed: true }]])
    check('merge head changed: hand-over, no second merge', moved.count(/after: merge$/) === 1 && /head changed before the merge/.test(moved.q(1).line), moved.q(1).line)
  }],
  ['resumed quest: unpushed commits are reviewed, then pushed; diverged stops', async () => {
    const PR = [{ n: 1, pr: 7, pr_state: 'OPEN', branch: 'issue-1-x' }]
    const r = await run(PR, {}, [[/worktree$/, { path: '/tmp/wt', head: H5, ahead: 2, behind: 0, diverged: false }]])
    const rev = r.idx(/bot-fix r1: correctness$/)
    check('ahead: review of the local commits before the push', rev >= 0 && rev < r.idx(/bot: push unpushed$/) && r.idx(/bot: push unpushed$/) < r.idx(/bot wait 1$/), r.calls.map(c => c.label))
    check('ahead: review diff is the local commits only', /diff origin\/issue-1-x\.\.HEAD/.test(r.find(/bot-fix r1: diff$/).prompt))
    check('ahead: push replaces the known-limits block', /chaos:quest known-limits/.test(r.find(/bot: push unpushed$/).prompt))
    const rej = await run(PR, {}, [[/worktree$/, { path: '/tmp/wt', head: H5, ahead: 2, behind: 0, diverged: false }], [/bot: push unpushed$/, { head: H5, pushed: false, push_rejected: true, on_remote: false }]])
    check('ahead: rejected push -> push-failed, no bot wait', rej.q(1).result === 'push-failed' && !rej.has(/bot wait \d+$/), rej.q(1))
    for (const p of [{ push_rejected: true }, { push_rejected: false, on_remote: false }]) {
      const x = await run(PR, {}, [[/worktree$/, { path: '/tmp/wt', head: H5, ahead: 2, behind: 0, diverged: false }], [/bot: push unpushed$/, { head: H5, pushed: false, ...p }]])
      check(`ahead: push ${JSON.stringify(p)} -> push-failed`, x.q(1).result === 'push-failed' && !x.has(/bot wait \d+$/), x.q(1))
    }
    const d = await run(PR, {}, [[/worktree$/, { path: '/tmp/wt', head: H5, ahead: 1, behind: 1, diverged: true }]])
    check('diverged: stop, no push and no bot wait', d.q(1).result === 'diverged' && !d.has(/push|bot wait/), d.q(1))
  }],
  ['bot: critical triaged as a limit -> critical-unfixed', async () => {
    const r = await run(ONE, MERGE, [[/bot wait \d+$/, bot('REJECT', [BF('SQL injection', 'critical')])], [/triage$/, triageAll('limit')]])
    check('bot critical: stopped', r.q(1).result === 'critical-unfixed', r.q(1))
    check('bot critical: no push or merge', !r.has(/: push|after: merge$/))
  }],
  ['bot: notes with no findings -> known-limits; changes with no findings -> no stop', async () => {
    const n = await run(ONE, MERGE_KL, [[/bot wait \d+$/, bot('APPROVE-WITH-NOTES', [])]])
    check('notes empty: known-limits, merged, no triage', n.q(1).stop_reason === 'known-limits' && n.q(1).result === 'merged' && !n.has(/triage/), n.q(1))
    const c = await run(ONE, MERGE_KL, [[/bot wait \d+$/, bot('REJECT', [])]])
    check('changes empty: runs to bot-cap', c.q(1).stop_reason === 'bot-cap' && c.has(/bot wait 2$/), c.q(1))
  }],
  ['merge.max_bot_rounds 2, APPROVE in round 2 -> merged', async () => {
    const r = await run(ONE, { merge: { allowed: true, max_bot_rounds: 2 } }, [[/bot wait \d+$/, bot('APPROVE', [], 2)]])
    check('max_bot_rounds boundary: merged', r.q(1).result === 'merged', r.q(1))
  }],
  ['push rejected -> push-failed, no reply', async () => {
    const r = await run(ONE, {}, [[/bot wait \d+$/, bot('REJECT', [BF('Off by one', 'medium')])], [/: push/, { head: H1, pushed: false, push_rejected: true, on_remote: false }]])
    check('push-failed: result', r.q(1).result === 'push-failed', r.q(1))
    check('push-failed: no reply or merge', !r.has(/: reply$|after: merge$/))
  }],
  ['bot wait with no PR file list -> no merge', async () => {
    const r = await run(ONE, MERGE, [[/bot wait \d+$/, { found: true, round: 1, verdict: 'APPROVE', findings: [], files: [], head: H1 }]])
    check('no file list: no merge, hand-over says why', !r.has(/after: merge$/) && /PR file list unknown/.test(r.q(1).line), r.q(1).line)
  }],
  ['bot: reworded repeat accepted by triage -> known-limits, no rerun', async () => {
    const r = await run([{ n: 1, pr: 7, pr_state: 'OPEN', branch: 'issue-1-x' }], {}, [
      [/bot: rebuild$/, { limits: [{ id: 'KL-3', severity: 'low', what: 'Old thing', file: 'src/a.js', line: 40 }], dropped: [], max_id: 3 }],
      [/bot wait \d+$/, bot('REJECT', [BF('Reworded old thing')])],
      [/triage$/, p => ({ items: [...p.matchAll(/"id": "([^"]+)"/g)].map(m => ({ finding_id: m[1], action: 'limit', repeat_of: 'KL-3', kind: 'known-limit', reason: 'r' })) })]])
    check('triage repeat: stop reason known-limits', r.q(1).stop_reason === 'known-limits', r.q(1))
    check('triage repeat: reply, no push or second wait', r.has(/bot r1: reply$/) && !r.has(/: push|bot wait 2/), r.calls.map(c => c.label))
  }],
  ['capture with missing parts -> repost restores the local plan', async () => {
    const r = await run([{ n: 1, plan_comment_ids: [5] }], {}, [
      [/capture$/, { files: ['a'], parts_found: 1, parts_expected: 2, open_questions_unanswered: 0, local_plan: true, limits: [] }],
      [/capture: repost$/, { ok: true, files: ['src/b.js'] }]])
    check('repost: copies plan.local.md back', /copy plan\.local\.md back/.test(r.find(/capture: repost$/).prompt))
    check('repost: quest builds', r.has(/build: implement$/), r.q(1))
    const two = await run([{ n: 1, plan_comment_ids: [5] }, { n: 2 }], {}, [
      [/#1 capture$/, { files: ['a'], parts_found: 1, parts_expected: 2, open_questions_unanswered: 0, local_plan: true, limits: [] }],
      [/capture: repost$/, { ok: true, files: ['src/a.js'] }]])
    check('repost: its file list replaces the capture list', !two.res.batch_warnings.some(w => /both change src\/a\.js/.test(w)), two.res.batch_warnings)
  }],
  ['bot wait found false -> bot-timeout', async () => {
    const r = await run(ONE, MERGE, [[/bot wait \d+$/, { found: false }]])
    check('timeout: result', r.q(1).result === 'bot-timeout', r.q(1))
    check('timeout: no triage, fix or merge', !r.has(/triage|bot fix|after: merge$/))
  }],
  ['first wait already at round 4 -> bot-cap without a fix', async () => {
    const r = await run(ONE, {}, [[/bot wait \d+$/, bot('REJECT', [BF()], 4)]])
    check('bot-cap: stop reason', r.q(1).stop_reason === 'bot-cap', r.q(1))
    check('bot-cap: no triage or fix', !r.has(/triage|bot fix/))
    check('bot-cap: line lists the open finding', /bot round limit \(4\) reached with 1 open finding \(src\/a\.js:12\)/.test(r.q(1).line), r.q(1).line)
  }],
  ['resumed quest with a PR: rebuild first, feeds triage; dropped entry', async () => {
    const r = await run([{ n: 1, pr: 7, pr_state: 'OPEN', branch: 'issue-1-x' }], {}, [
      [/bot: rebuild$/, { limits: [{ id: 'KL-3', severity: 'low', what: 'Old thing', file: 'src/z.js', line: 5 }], dropped: ['KL-2'], max_id: 3 }],
      [/bot wait \d+$/, bot(k => (k === 1 ? 'REJECT' : 'APPROVE'), [BF('New thing')])], [/triage$/, triageAll('limit')]])
    check('resume: first call is the rebuild', r.calls[0].label === '#1 bot: rebuild', r.calls[0].label)
    check('resume: triage prompt holds KL-3', /KL-3/.test(r.find(/triage/).prompt))
    check('resume: new id after the highest seen, KL-2 dropped', r.q(1).known_limits.join() === 'KL-3,KL-4' && r.q(1).dropped_limits.join() === 'KL-2', r.q(1))
    check('resume: no planner or implementer', !r.has(/planner|implement/))
  }],
  ['start stages: branch without PR, merged PR', async () => {
    const r = await run([{ n: 1, branch: 'issue-1-x' }, { n: 2, pr: 9, pr_state: 'MERGED' }])
    check('branch only: no implementer, review runs', !r.has(/#1 build: implement/) && r.has(/#1 build r1: correctness/))
    check('merged: no agent call', !r.calls.some(c => c.label.startsWith('#2 ')) && r.q(2).line === '#2 → already merged: PR #9')
  }],
  ['open questions -> needs-answers, no build', async () => {
    const r = await run(ONE, {}, [[/planner$/, { files: ['a'], open_questions: 2 }]])
    check('needs-answers (plan): result', r.q(1).result === 'needs-answers' && r.has(/plan: post/) && !r.has(/worktree|implement/), r.q(1))
    check('needs-answers (plan): line', /needs answers: plan posted with 2 open questions/.test(r.q(1).line), r.q(1).line)
    const c = await run([{ n: 1, plan_comment_ids: [5] }], {}, [[/capture$/, { files: ['a'], parts_found: 1, parts_expected: 1, open_questions_unanswered: 1 }]])
    check('needs-answers (capture): no build', c.q(1).result === 'needs-answers' && c.has(/capture$/) && !c.has(/planner|implement/))
  }],
  ['no trusted plan comment -> the plan stage runs', async () => {
    const r = await run(ONE)
    check('untrusted marker: planner runs, no capture', r.has(/#1 plan: planner/) && !r.has(/capture/))
  }],
  ['batch: one implementer fails, the others finish; ship null -> ship-failed', async () => {
    const files = { 1: ['a.js'], 2: ['b.js'], 3: ['c.js'] }
    const r = await run([{ n: 1 }, { n: 2 }, { n: 3 }], {}, [[/#(\d) plan: planner$/, (p, k, m) => ({ files: files[m[1]], open_questions: 0 })], [/#2 build: implement$/, { ok: false }]])
    check('batch: #2 build-failed, #1 and #3 finish', r.q(2).result === 'build-failed' && r.q(1).result === 'handed-over' && r.q(3).result === 'handed-over', r.res.quests.map(q => q.result))
    const s = await run(ONE, {}, [[/ ship/, null]])
    check('ship null: ship-failed after one re-dispatch', s.q(1).result === 'ship-failed' && s.count(/ ship/) === 2, s.q(1))
  }],
  ['shared planned file -> in order; separate files -> in parallel', async () => {
    const shared = await run([{ n: 1 }, { n: 2 }])
    check('shared: #2 builds after #1 ends', shared.idx(/#2 worktree/) > shared.idx(/#1 after: hand over/))
    check('shared: #2 line says overlaps #1', /overlaps #1: rebase after #1 merges/.test(shared.q(2).line), shared.q(2).line)
    let release
    let secondStarted = false
    const gate = new Promise(res => { release = res })
    const t = setTimeout(() => release(), 2000)
    const sep = await run([{ n: 1 }, { n: 2 }], {}, [
      [/#(\d) plan: planner$/, (p, k, m) => ({ files: [`f${m[1]}.js`], open_questions: 0 })],
      [/#1 build: implement$/, async () => { await gate; return { ok: true, head_sha: H1 } }],
      [/#2 build: implement$/, () => { secondStarted = true; release(); return { ok: true, head_sha: H1 } }]])
    clearTimeout(t)
    check('separate: #2 build started before #1 build was released', secondStarted && sep.idx(/#2 build: implement/) < sep.idx(/#1 build r1: diff/))
  }],
  ['trial mode off and mode checks with no commands: no trial agent, no guard line', async () => {
    for (const charter of [{ trial: { mode: 'off' }, checks: { commands: ['npm test'] } }, {}]) {
      const r = await run(ONE, Object.assign({}, MERGE, charter))
      check(`trial ${JSON.stringify(charter)}: no trial agent`, !r.has(/trial|scribe/), r.calls.map(c => c.label))
      check(`trial ${JSON.stringify(charter)}: no guard line`, !/trial\.sh guard/.test(r.find(/build: implement$/).prompt) && !/trial\.sh guard/.test(r.find(/build r1: correctness$/).prompt))
      check(`trial ${JSON.stringify(charter)}: merged`, r.q(1).result === 'merged', r.q(1))
    }
  }],
  ['trial mode checks: guard first, one runner per code change, re-run after a fix', async () => {
    const CH = Object.assign({ checks: { commands: ['npm test', 'npm run lint'] } }, MERGE)
    const r = await run(ONE, CH)
    const impl = r.find(/build: implement$/).prompt
    check('checks: the implementer runs the guard first', /Before anything else, write exactly this text to \/tmp\/cq\/issue-1\/trial\/trial\.args and run bash \/tmp\/plugin\/src\/trial\/trial\.sh guard/.test(impl) && /check=npm run lint/.test(impl))
    check('checks: one runner, no tester or scribe', r.count(/trial \d+: runner$/) === 1 && !r.has(/tester|scribe/), r.calls.map(c => c.label))
    check('checks: the runner runs before the reviewers, low effort, stall limit', r.idx(/trial 1: runner$/) < r.idx(/build r1: correctness$/) && r.find(/trial 1: runner$/).opts.effort === 'low' && r.find(/trial 1: runner$/).opts.stallMs === 15 * 60 * 1000)
    check('checks: council prompts carry the guard line and the run folder', /trial\.sh guard \/tmp\/cq\/issue-1\/trial/.test(r.find(/build r1: correctness$/).prompt) && /runs\/1\/report\.json/.test(r.find(/build r1: tests$/).prompt))
    check('checks: parliament prompts carry the evidence', /Trial evidence:/.test(r.find(/build r1: grumpy-code-reviewer$/).prompt))
    check('checks: the PR body gets the trial block', /<!-- chaos:trial evidence -->/.test(r.find(/ ship$/).prompt) && /## Trial/.test(r.find(/ ship$/).prompt))
    check('checks: merged on a passing trial', r.q(1).result === 'merged', r.q(1))
    const fixed = await run(ONE, CH, [[/build r1: correctness$/, { verdict: 'REJECT', findings: [{ severity: 'medium', what: 'Bug', where: { file: 'src/a.js', line: 2 } }] }]])
    check('checks: a fix round (head moved) -> one more runner', fixed.calls.slice(0, fixed.idx(/ ship$/)).filter(c => /trial \d+: runner$/.test(c.label)).length === 2 && fixed.idx(/trial 2: runner$/) > fixed.idx(/build r2: diff$/) && fixed.idx(/trial 2: runner$/) < fixed.idx(/build r2: correctness$/), fixed.calls.map(c => c.label))
    check('checks: the fixer prompt carries the guard line', /Run bash \/tmp\/plugin\/src\/trial\/trial\.sh guard|run bash \/tmp\/plugin\/src\/trial\/trial\.sh guard/.test(fixed.find(/build fix r1$/).prompt))
    const failing = await run(ONE, CH, [[/trial \d+: runner$/, (p, k) => passReport(p, k === 1 ? { checks: [{ i: 1, status: 'fail', first_error: 'boom' }, { i: 2, status: 'pass' }], status_line: 'TRIAL status fail checks=1/2 shots=0' } : {})]])
    const fx = failing.find(/build fix r1$/)
    check('checks: a failed check is a finding for the fixer', fx && /"source": "trial"/.test(fx.prompt) && /trial check fails: npm test/.test(fx.prompt) && /trial:check:1/.test(fx.prompt), failing.calls.map(c => c.label))
    check('checks: the trial re-runs after the fix and the quest goes on', failing.has(/trial 2: runner$/) && failing.q(1).result === 'merged', failing.q(1))
    check('checks: the runner gets the expected head', /the expected head is 1{40}/.test(r.find(/trial 1: runner$/).prompt))
    const onOther = await run(ONE, CH, [[/trial \d+: runner$/, p => passReport(p, { head: H9 })]])
    const ofx = onOther.find(/build fix r1$/)
    check('checks: a report on another head is a trial:report finding', ofx && /trial ran on another head/.test(ofx.prompt) && /trial:report/.test(ofx.prompt), onOther.calls.map(c => c.label))
    check('checks: a trial that runs on another head never merges', onOther.q(1).result !== 'merged', onOther.q(1))
    const noHead = await run(ONE, CH, [[/trial \d+: runner$/, p => passReport(p, { head: '' })]])
    const nfx = noHead.find(/build fix r1$/)
    check('checks: a report with no head is a trial:report finding', nfx && /trial report has no head/.test(nfx.prompt) && /trial:report/.test(nfx.prompt), noHead.calls.map(c => c.label))
    check('checks: a trial with no head never merges', noHead.q(1).result !== 'merged', noHead.q(1))
  }],
  ['trial mode full: scribe beside the implementer, tester after writeDiff, one pictures call', async () => {
    const FC = Object.assign({ checks: { commands: ['npm test'] }, trial: FULL_T }, MERGE)
    const r = await run(ONE, FC)
    const scribe = r.find(/build: scribe$/)
    check('full: the scribe runs before the first trial and reads only the issue and plan', scribe && r.idx(/build: scribe$/) < r.idx(/trial 1: tester$/) && /issue-1\/issue\.json/.test(scribe.prompt) && /plans\/plan\.md/.test(scribe.prompt) && !/\/tmp\/wt/.test(scribe.prompt), r.calls.map(c => c.label))
    check('full: the tester gets the scroll and the tester file', /"id": "S1"/.test(r.find(/trial 1: tester$/).prompt) && /src\/trial\/tester\.md/.test(r.find(/trial 1: tester$/).prompt))
    check('full: one pictures call after the ship', r.count(/trial: pictures$/) === 1 && r.idx(/trial: pictures$/) > r.idx(/ ship$/))
    check('full: the ship prompt holds the screenshot placeholder', /<!-- chaos:pic S1 -->/.test(r.find(/ ship$/).prompt))
    check('full: merged, the merge agent deletes the pictures', r.q(1).result === 'merged' && /pictures\.sh delete 100/.test(r.find(/after: merge$/).prompt))
    const sw = r.find(/^trial: sweep$/)
    check('full: one sweep call of its own, before the first worktree, low effort', r.count(/^trial: sweep$/) === 1 && r.idx(/^trial: sweep$/) < r.idx(/worktree$/) && sw.opts.effort === 'low' && /cd \/tmp\/repo && bash \/tmp\/plugin\/src\/trial\/pictures\.sh sweep/.test(sw.prompt), r.calls.map(c => c.label))
    check('full: the worktree prompt holds no sweep', !/pictures\.sh sweep/.test(r.find(/worktree$/).prompt))
    const two = await run([{ n: 1 }, { n: 2 }], FC, [[/#1 worktree$/, () => null]])
    check('full: two quests, one sweep', two.count(/^trial: sweep$/) === 1, two.calls.map(c => c.label))
    const swFail = await run(ONE, FC, [[/^trial: sweep$/, { ok: false, note: 'PICTURES sweep error repo-view' }]])
    check('full: a failed sweep is a warning, not a stop', swFail.q(1).result === 'merged' && swFail.res.warnings.some(w => /trial sweep: PICTURES sweep error repo-view/.test(w)), swFail.res.warnings)
    const swNull = await run(ONE, FC, [[/^trial: sweep$/, null]])
    check('full: a sweep with no result is a warning', swNull.res.warnings.some(w => /trial sweep: no result/.test(w)), swNull.res.warnings)
    const chk = await run(ONE, Object.assign({ checks: { commands: ['npm test'] } }, MERGE))
    check('checks mode: no sweep call', !chk.has(/sweep/))
    const bad = await run(ONE, FC, [[/trial: pictures$/, { ok: false, note: 'PICTURES publish error head-mismatch' }]])
    check('full: a pictures failure is a warning, not a stop', bad.q(1).result === 'merged' && bad.res.warnings.some(w => /trial pictures: PICTURES publish error head-mismatch/.test(w)), bad.res.warnings)
    const r2 = await run(ONE, FC, [[/build r1: correctness$/, { verdict: 'REJECT', findings: [{ severity: 'medium', what: 'Bug', where: { file: 'src/a.js', line: 2 } }] }]])
    check('full: the second trial runs after writeDiff', r2.idx(/trial 2: tester$/) > r2.idx(/build r2: diff$/) && r2.idx(/trial 2: tester$/) < r2.idx(/build r2: correctness$/))
    const step = await run(ONE, FC, [[/trial \d+: tester$/, (p, k) => passReport(p, k === 1 ? { steps: [{ id: 'S1', result: 'fail', observed: 'empty', evidence: ['shots/S1.png', 'shots/S1.txt'] }] } : {})]])
    check('full: a failed step goes to the fixer', /trial step S1 fails/.test(step.find(/build fix r1$/).prompt))
    const app = await run(ONE, FC, [[/trial \d+: tester$/, (p, k) => passReport(p, k === 1 ? { up: 'fail', steps: [{ id: 'S1', result: 'blocked', code: 'app-down' }], status_line: 'TRIAL status pass checks=1/1 shots=0' } : {})]])
    const afx = app.find(/build fix r1$/).prompt
    check('full: app-down gives only trial:up', /trial app not ready/.test(afx) && !/blocked: app-down/.test(afx))
  }],
  ['trial: user_paths skips the scribe and tester; the late scroll', async () => {
    const FC = { checks: { commands: ['npm test'] }, trial: Object.assign({}, FULL_T, { user_paths: ['src/app'] }) }
    const r = await run(ONE, FC)
    check('user_paths: no scribe and no tester, the runner checks', !r.has(/scribe|tester/) && r.has(/trial 1: runner$/), r.calls.map(c => c.label))
    check('user_paths: evidence says no user-facing path changed', /no user-facing path changed/.test(r.find(/build r1: grumpy-code-reviewer$/).prompt))
    const late = await run(ONE, FC, [[/ r1: diff$/, { files: ['src/app/page.js'] }]])
    check('late scroll: the scribe runs once before the round-1 trial, then the tester', late.count(/build: scribe$/) === 1 && late.idx(/build: scribe$/) > late.idx(/build r1: diff$/) && late.idx(/build: scribe$/) < late.idx(/trial 2: tester$/), late.calls.map(c => c.label))
    const noCheck = await run(ONE, Object.assign({ trial: Object.assign({}, FULL_T, { user_paths: ['src/app'] }) }, MERGE))
    check('user_paths with no checks: skipped no-user-paths, merge allowed', !noCheck.has(/trial \d+:/) && noCheck.q(1).result === 'merged', noCheck.q(1))
    const bfx = await run(ONE, Object.assign({}, FC, MERGE), [[/build r1: diff$/, { files: ['src/app/page.js'] }], [/bot wait \d+$/, (p, k) => Object.assign(bot(k < 2 ? 'REJECT' : 'APPROVE', k < 2 ? [BF('Problem', 'medium')] : [])(p, k), { files: ['src/app/page.js', 'src/b.js'] })], [/bot-fix r1: diff$/, { files: ['src/b.js'] }]])
    const bfxRound = bfx.calls.slice(bfx.idx(/bot-fix r1: diff$/), bfx.idx(/bot r1: push$/)).map(c => c.label)
    check('user_paths: a bot-fix outside user_paths still runs the tester (whole-PR files)', bfx.idx(/bot-fix r1: diff$/) >= 0 && bfxRound.some(l => /trial \d+: tester$/.test(l)) && !bfxRound.some(l => /trial \d+: runner$/.test(l)), bfx.calls.map(c => c.label))
    const bfn = await run(ONE, Object.assign({}, FC, MERGE), [[/build r1: diff$/, { files: ['src/b.js'] }], [/bot wait \d+$/, (p, k) => Object.assign(bot(k < 2 ? 'REJECT' : 'APPROVE', k < 2 ? [BF('Problem', 'medium')] : [])(p, k), { files: ['src/b.js'] })], [/bot-fix r1: diff$/, { files: ['src/app/new.js'] }]])
    const bfnRound = bfn.calls.slice(bfn.idx(/bot-fix r1: diff$/), bfn.idx(/bot r1: push$/)).map(c => c.label)
    check('user_paths: a bot-fix that adds a user_paths file runs the tester (fix files kept)', bfn.idx(/bot-fix r1: diff$/) >= 0 && bfnRound.some(l => /trial \d+: tester$/.test(l)), bfn.calls.map(c => c.label))
  }],
  ['trial: scroll [] with and without a reason; scribe null; tester null', async () => {
    const FC = { checks: { commands: ['npm test'] }, trial: FULL_T }
    const why = await run(ONE, FC, [[/build: scribe$/, { steps: [], no_steps_reason: 'only a log message changes' }]])
    check('scroll []: with a reason passes, block says so', !why.has(/build fix/) && /No user-visible step: only a log message changes/.test(why.find(/ ship$/).prompt))
    const none = await run(ONE, FC, [[/build: scribe$/, { steps: [], no_steps_reason: '' }], [/build fix r1$/, fixAll('limit')]])
    check('scroll []: no reason -> a trial:scroll finding', /trial scroll has no steps and no reason/.test(none.find(/build fix r1$/).prompt))
    const sn = await run(ONE, Object.assign({}, FC, MERGE), [[/build: scribe/, null], [/build fix r1$/, fixAll('limit')]])
    check('scribe null: one re-dispatch, then the runner and a high finding', sn.idx(/build: scribe/) < sn.idx(/trial 1: runner$/) && sn.has(/trial 1: runner$/) && /trial scroll missing/.test(sn.find(/build fix r1$/).prompt))
    check('scribe null: exactly one more try in the next round (each try re-dispatched once), then no more', sn.count(/build: scribe/) === 4 && sn.calls.filter(c => /build: scribe/.test(c.label)).length === 4 && sn.calls.findIndex((c, i) => i > sn.idx(/trial 1: runner$/) && /build: scribe/.test(c.label)) > sn.idx(/build r1: diff$/), sn.calls.map(c => c.label))
    const snr = await run(ONE, FC, [[/build: scribe/, (p, k) => k <= 2 ? null : { surface: 'web', preconditions: [], steps: [{ id: 'S1', from: 'issue: Done looks like 1', action: 'Open /reports', expect: 'A table', evidence: 'screenshot' }], no_steps_reason: '' }], [/build fix r1$/, fixAll('limit')]])
    check('scribe null once: the retry brings a scroll, the tester runs and the finding goes', snr.count(/build: scribe/) === 3 && snr.has(/trial 2: tester$/) && !/trial scroll missing/.test((snr.find(/build fix r1$/) || {}).prompt || ''), snr.calls.map(c => c.label).join(' | '))
    check('scribe null: the high known limit blocks the merge', !sn.has(/after: merge$/) && /high known limit KL-1/.test(sn.q(1).line), sn.q(1).line)
    const snc = await run(ONE, Object.assign({ trial: FULL_T }, MERGE), [[/build: scribe/, null]])
    check('scribe null, no checks: not skipped, a high finding, no merge', !snc.has(/after: merge$/) && /trial scroll missing/.test(snc.find(/build fix r1$/).prompt) && snc.q(1).result !== 'merged', snc.q(1))
    const tn = await run(ONE, FC, [[/trial 1: tester/, null]])
    check('tester null: one re-dispatch, then one down call and another round', tn.count(/trial 1: tester/) === 2 && tn.count(/trial: down$/) === 1 && tn.has(/trial 2: tester$/), tn.calls.map(c => c.label))
  }],
  ['trial: pre-merge re-trial on a moved PR head', async () => {
    const CH = Object.assign({ checks: { commands: ['npm test'] } }, MERGE)
    const moved = [[/bot wait \d+$/, (p, k) => ({ found: true, round: k, verdict: 'APPROVE', findings: [], files: ['src/a.js'], head: H5 })], [/after: merge check$/, { head: H5, changed: 1, files: ['src/a.js'] }]]
    const r = await run(ONE, CH, moved)
    check('re-trial: one more runner before the merge, whose block goes in the merge prompt', r.idx(/trial 2: runner$/) > r.idx(/bot wait 1$/) && r.idx(/trial 2: runner$/) < r.idx(/after: merge$/) && /chaos:trial evidence[\s\S]*`5555555`/.test(r.find(/after: merge$/).prompt) && r.q(1).result === 'merged', r.calls.map(c => c.label))
    const bad = await run(ONE, CH, moved.concat([[/trial 2: runner$/, p => passReport(p, { checks: [{ i: 1, status: 'fail' }], status_line: 'TRIAL status fail checks=0/1 shots=0' })]]))
    check('re-trial: a failing re-trial -> no merge, needs a person', !bad.has(/after: merge$/) && /trial not passed on the PR head: needs a person/.test(bad.q(1).line), bad.q(1).line)
    const same = await run(ONE, CH)
    check('re-trial: no re-trial when the head did not move', same.count(/trial \d+: runner$/) === 1)
  }],
  ['trial: two full quests never run a trial at once', async () => {
    let active = 0
    let peak = 0
    const slow = async p => { active++; peak = Math.max(peak, active); await new Promise(r => setTimeout(r, 5)); active--; return passReport(p) }
    const r = await run([{ n: 1 }, { n: 2 }], { checks: { commands: ['npm test'] }, trial: FULL_T }, [
      [/#(\d) plan: planner$/, (p, k, m) => ({ files: [`f${m[1]}.js`], open_questions: 0 })], [/trial \d+: tester$/, slow]])
    check('serial: both quests ran trials, never two at once', r.count(/#1 trial \d+: tester$/) >= 1 && r.count(/#2 trial \d+: tester$/) >= 1 && peak === 1, { peak })
  }],
  ['trial: refused from the implementer, a fixer or the runner -> stop, no push', async () => {
    const CH = { checks: { commands: ['npm test'] } }
    const rows = [{ host: 'api.example.test', rule: 'unknown', source: '.env:PAYMENTS_URL' }, { host: 'sql.example.test', rule: 'data-store', source: '.env:DB_HOST' }]
    const im = await run(ONE, CH, [[/build: implement$/, { ok: false, refused: true, guard: rows }]])
    check('refused (implementer): stop, no trial, ship or push', im.q(1).result === 'trial-refused' && !im.has(/trial \d+:| ship$|push/), im.q(1))
    check('refused: the line names the hosts', im.q(1).line === '#1 → stopped: trial-refused: needs a person (hosts: api.example.test, sql.example.test)', im.q(1).line)
    check('refused: detail.advice offers --add-host for the unknown host only', /--add-host api\.example\.test/.test(im.q(1).detail.advice) && !/--add-host sql/.test(im.q(1).detail.advice) && im.q(1).detail.guard.length === 2)
    const fx = await run(ONE, CH, [[/build r1: correctness$/, { verdict: 'REJECT', findings: [{ severity: 'medium', what: 'Bug', where: { file: 'src/a.js', line: 2 } }] }], [/build fix r1$/, { outcomes: [], refused: true, guard: [rows[1]] }]])
    check('refused (fixer): stop, no ship', fx.q(1).result === 'trial-refused' && !fx.has(/ ship$/) && !/--add-host/.test(fx.q(1).detail.advice), fx.q(1))
    const rn = await run(ONE, CH, [[/trial 1: runner$/, p => passReport(p, { guard: 'refused', guard_rows: [rows[0]], checks: [], steps: [] })]])
    check('refused (runner): stop, no reviewers or ship', rn.q(1).result === 'trial-refused' && !rn.has(/build r1: correctness$| ship$/), rn.q(1))
    const fullStop = await run(ONE, { checks: { commands: ['npm test'] }, trial: FULL_T }, [[/trial 1: tester$/, p => passReport(p, { guard: 'refused', guard_rows: [rows[0]], checks: [], steps: [] })]])
    check('refused (tester): a stop after a trial started runs down once', fullStop.count(/trial: down$/) === 1 && fullStop.q(1).result === 'trial-refused')
  }],
  ['trial: a guard error stops the run; no plugin root; the trial block before the re-run comment', async () => {
    const CH = { checks: { commands: ['npm test'] } }
    const r = await run(ONE, CH, [[/build r1: correctness$/, { verdict: 'REJECT', findings: [{ severity: 'medium', what: 'Bug', where: { file: 'src/a.js', line: 2 } }] }]])
    check('guard error: the implementer runs no check on a guard error', /On any other non-zero exit \(a guard error, or a missing script\), change nothing, run no check and return ok false/.test(r.find(/build: implement$/).prompt))
    check('guard error: the fixer returns guard_error', /On any other non-zero exit .*return guard_error true\. Never run a check outside the guard\./.test(r.find(/build fix r1$/).prompt))
    check('guard error: a council reviewer gives a trial:guard finding', /trial:guard/.test(r.find(/build r1: correctness$/).prompt) && !/guard_error/.test(r.find(/build r1: correctness$/).prompt))
    const ge = await run(ONE, CH, [[/build r1: correctness$/, { verdict: 'REJECT', findings: [{ severity: 'medium', what: 'Bug', where: { file: 'src/a.js', line: 2 } }] }], [/build fix r1$/, { outcomes: [], guard_error: true }]])
    check('guard error (fixer): stop trial-guard-error, no ship', ge.q(1).result === 'trial-guard-error' && !ge.has(/ ship$/), ge.q(1))
    const nr = await run(ONE, CH, [], { plugin_root: '' })
    check('no plugin root with an active trial: an error, no agent call', /no-plugin-root/.test(nr.res.error || '') && nr.calls.length === 0, nr.res)
    const PR = [{ n: 1, pr: 7, pr_state: 'OPEN', branch: 'issue-1-x' }]
    const up = await run(PR, CH, [[/worktree$/, { path: '/tmp/wt', head: H5, ahead: 2, behind: 0, diverged: false }]])
    const pp = up.find(/bot: push unpushed$/).prompt
    check('push unpushed: the trial block comes before the re-run comment, as a sentence', pp.indexOf('Then replace the block between the chaos:trial evidence markers') >= 0 && pp.indexOf('chaos:trial evidence markers') < pp.indexOf('exactly "/council"') && !/-\. /.test(pp), pp)
    const bp = await run(ONE, CH, [[/bot wait \d+$/, bot(k => (k < 2 ? 'REJECT' : 'APPROVE'), k => (k < 2 ? [BF('Problem', 'medium')] : []))]])
    const b1 = bp.find(/bot r1: push$/).prompt
    check('bot push: step 3b replaces the trial block before step 4', /\n3b\. Replace the block between the chaos:trial evidence markers/.test(b1) && b1.indexOf('3b. Replace') < b1.indexOf('4. Post a PR comment'), b1)
  }],
]

for (const [name, fn] of cases_) {
  try { await fn() } catch (e) { failures++; cases++; console.log(`FAIL ${name}: threw ${e && e.stack ? e.stack.split('\n').slice(0, 3).join(' | ') : e}`) }
}
console.log(`quest harness: ${cases - failures}/${cases} checks passed`)
process.exit(failures ? 1 : 0)
