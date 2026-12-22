#!/usr/bin/env node
// Parliament of Chaos — tests of the source readers: mask_js.mjs and call_scan.mjs (#261, #262).
//
// Usage: node scripts/ci/source_scan_tests.mjs (scripts/ci/quest_fixture.sh runs it).
// Exit 1 when a check fails or when no check ran. The checks that read quest.js and the guard
// against a second lexer stay in quest_harness.mjs.
import { callScan } from './call_scan.mjs'
import { maskJs } from './mask_js.mjs'

let failures = 0
let cases = 0
function check(name, cond, extra) {
  cases++
  if (cond) return
  failures++
  console.log(`FAIL ${name}${extra === undefined ? '' : `: ${JSON.stringify(extra).slice(0, 400)}`}`)
}
const cases_ = []

cases_.push(['#261: maskJs blanks text and keeps code', async () => {
  const sp = k => ' '.repeat(k)
  const eq = (name, got, want) => check(`#261 self-test: ${name}`, got === want, got)
  eq('strings, template text and comments', maskJs("a('timed(')`x${f(1)}y` // runFixer("), "a('" + sp(6) + "')` ${f(1)} `" + sp(13))
  eq('an escaped quote stays inside the string', maskJs("a('it\\'s timed(')"), "a('" + sp(12) + "')")
  eq('an escaped backslash ends the string at the quote', maskJs("a('x\\\\'); timed("), "a('   '); timed(")
  for (const row of ['a = b / c; timed(', 'f(x) / 2 + timed(', 'a = f(x) / 2 + y / 3; z = runFixer(q)', 'x = a.in / 2; y = timed(', 'a = b\n/c/.test(d)']) eq(`division keeps the text: ${JSON.stringify(row)}`, maskJs(row), row)
  eq('an escaped backtick stays inside the template', maskJs('a(`x\\`timed(\\`y`)'), 'a(`' + sp(12) + '`)')
  eq('an object inside ${} does not end the expression', maskJs('a(`x${f({ k: 1 })}timed(`)'), 'a(` ${f({ k: 1 })}' + sp(6) + '`)')
  eq('a block with a nested template inside ${} keeps its depth', maskJs('a(`${xs.map(x => { return `${x}` })}timed(`)'), 'a(`${xs.map(x => { return `${x}` })}' + sp(6) + '`)')
  eq('a nested template', maskJs('a(`x${`y${z}w`}v`)'), 'a(` ${` ${z} `} `)')
  eq('an escaped ${ in template text is blank', maskJs('a(`\\${timed(`)'), 'a(`' + sp(9) + '`)')
  eq('a regex after a keyword is blank', maskJs('return /timed(/.test(s)'), 'return /' + sp(6) + '/.test(s)')
  eq('a regex class with a slash and quotes is blank, the code after it stays', maskJs("x = /[/'`]/; timed("), 'x = /' + sp(5) + '/; timed(')
}])
cases_.push(['#262: call_scan.mjs reads strings, comments, regex and templates', async () => {
  // Each decoy is an unclosed timed( before builderOpts( inside a runCodeAgent( call. A scanner that does not skip the decoy gives the wrong receiver.
  const forms = {
    'double-quoted string': ['"timed("'], 'single-quoted string': ["'timed('"], template: ['`timed(`'], regex: ['/timed\\(/'],
    'line comment': ['// timed('], 'block comment': ['/* timed( */'],
    'escaped quotes': ["'it\\'s timed('", '"say \\"timed(\\""'], 'regex class': ['/[/(]timed(/'],
    'nested template': ['`${`}`}timed(`'], 'escaped backtick': ['`a \\`timed( b`'],
  }
  for (const [name, decoys] of Object.entries(forms)) {
    const src = `x = runCodeAgent(q,\n${decoys.join(',\n')},\nbuilderOpts(a))`
    const r = callScan(src)
    check(`#262 scan: ${name} is skipped`, r.ok && r.sites.length === 1 && r.sites[0].receiver === 'runCodeAgent', [r.ok, r.end, r.sites])
  }
  const d = callScan('z = (a) / 2 / (b); y = runCodeAgent(q, /\\)/.source, builderOpts(a))')
  check('#262 scan: division is not a regex', d.ok && d.sites.length === 1 && d.sites[0].receiver === 'runCodeAgent', [d.end, d.sites])
  const k = callScan('return /\\(/.test(s) ? runCodeAgent(q, p, builderOpts(a)) : 0')
  check('#262 scan: a regex after a keyword is skipped', k.ok && k.sites.length === 1 && k.sites[0].receiver === 'runCodeAgent', [k.end, k.sites])
  const neg = callScan('x = runCodeAgent(q,\ntimed(q,\nbuilderOpts(a)))')
  check('#262 scan: negative control, a plain timed( receives the options', neg.ok && neg.sites.length === 1 && neg.sites[0].receiver === 'timed', [neg.end, neg.sites])
  const b = "runCodeAgent(q, { label: L(q, 'x') })"
  const s = callScan(b)
  const at = b.indexOf('L(')
  check('#262 scan: receiverAt at the L offset, at the ( and after the (', s.ok && s.receiverAt(at) === 'runCodeAgent' && s.receiverAt(at + 1) === 'runCodeAgent' && s.receiverAt(at + 2) === 'L', [s.receiverAt(at), s.receiverAt(at + 1), s.receiverAt(at + 2)])
  const one1 = callScan('a(\'x\')')
  check('#262 scan: the result holds the maskJs text and its regex spans (#261: one lexer)', one1.ok && one1.masked === "a(' ')" && Array.isArray(one1.spans), one1)
  for (const bad of [')', 'a]', '}', '(]', '[)']) {
    const r = callScan(bad)
    check(`#262 scan: stray close ${JSON.stringify(bad)} ends not ok`, r.ok === false && /stray/.test(r.end), r)
  }
  // Known limit (see the call_scan.mjs header): maskJs reads a regex after ) as division. Here maskJs throws, so the scan is not ok and check 5 fails closed. Update this when the limit is fixed.
  const lim = callScan('if (x) /\\(/.test(y); runCodeAgent(q, p, builderOpts(a))')
  check('#262 scan: known limit, a regex after ) is misread and the scan ends not ok', lim.ok === false, lim)
  for (const bad of ['`${', '/[abc', '/* ...', "'abc"]) {
    const r = callScan(bad)
    check(`#262 scan: unterminated ${JSON.stringify(bad)} ends not ok`, r.ok === false && r.end !== null && r.masked === null, r)
  }
}])
cases_.push(['#289: call_scan.mjs reads a class body and a labelled block as an object (documented limit)', async () => {
  // Update the header of call_scan.mjs and these checks when the limit is fixed.
  // A labelled block cannot be an argument in real code; the scanner does not parse, so this text shows how it reads one.
  for (const [name, src] of [['class body', 'runCodeAgent(q, class { x = builderOpts(a) })'], ['labelled block', 'runCodeAgent(q, done: { builderOpts(a) })']]) {
    const r = callScan(src)
    check(`#289 scan: known limit, a ${name} is read as an object, so receiverAt looks through it`, r.ok && r.receiverAt(src.indexOf('builderOpts')) === 'runCodeAgent', [r.end, r.receiverAt(src.indexOf('builderOpts'))])
    check(`#289 scan: a ${name} around builderOpts( gives no receiver`, r.sites.length === 1 && r.sites[0].receiver === null, r.sites)
  }
}])
for (const [name, fn] of cases_) {
  try { await fn() } catch (e) { failures++; cases++; console.log(`FAIL ${name}: threw ${e && e.stack ? e.stack.split('\n').slice(0, 3).join(' | ') : e}`) }
}
console.log(`source scan tests: ${cases - failures}/${cases} checks passed`)
process.exit(failures || !cases ? 1 : 0)
