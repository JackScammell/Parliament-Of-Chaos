// Parliament of Chaos — a small source scanner for the quest harness (#262).
//
// callScan(src) answers one question: which call receives a given builderOpts( ? It does not run or parse the code.
// It has no lexer of its own (#261): it runs maskJs from ./mask_js.mjs first, so strings, template text,
// regex literal bodies and comments are blank. Then it reads the masked text in one forward pass and keeps a
// stack of open frames: ( [ { (object or block), template text and ${ code. Offsets in src and in the
// masked text are the same.
//
// Known limits:
//   - maskJs reads a / after ) as division, so `if (x) /re/.test(y)` is misread. Then maskJs throws, or the
//     regex body stays as code. callScan gives ok false for a throw, and the caller must check the regex spans
//     (regexCallProblem in quest_harness.mjs) before it trusts a receiver.
//   - A balanced misread can give a wrong receiver. `ok` only catches a misread that leaves the brackets unbalanced.
//   - A { is read as a block only after ), =>, else, try, finally or do. Any other { is read as
//     an object: after ; or :, at the start of a statement, a class body or a labelled block.
//     So receiverAt can look through a real block.
// Self-tests: the #262 and #261 cases in scripts/ci/source_scan_tests.mjs. Add a case there for every new form this scanner reads.
// Every loop stops at the end of the input and every step moves i forward, so it cannot hang.
import { maskJs } from './mask_js.mjs'

const KEYWORDS = new Set(['if', 'while', 'for', 'switch', 'return', 'typeof', 'case', 'await', 'catch', 'function', 'new', 'delete', 'void', 'in', 'of', 'instanceof', 'throw', 'yield', 'do', 'else', 'with', 'class', 'extends', 'super', 'try', 'finally', 'default', 'var', 'let', 'const', 'import', 'export', 'async'])
const BLOCK_KW = new Set(['else', 'try', 'finally', 'do'])
const SHOWN = { paren: '(', bracket: '[', obj: '{', block: '{', tmpl: '`', dollar: '${' }

// target is the helper name whose uses are recorded as sites. Every use counts, not only target( calls,
// so builderOpts?.(a) is not missed. A function declaration name is skipped.
// Returns { ok, end, sites, receiverAt, masked, spans }. masked is null when maskJs cannot read the text
// (end holds its message); spans holds [start, end] of each regex body, as maskJs gives them.
export function callScan(src, { target = 'builderOpts' } = {}) {
  const spans = []
  let masked
  try { masked = maskJs(src, spans) } catch (e) {
    return { ok: false, end: e.message, sites: [], receiverAt: () => null, masked: null, spans }
  }
  const n = masked.length
  const regexEnd = new Map(spans.map(([a, b]) => [a - 1, b])) // offset of the opening / -> offset of the closing /
  const frames = []   // every frame: { kind, name, member, open, close }
  const stack = []    // indexes of the open frames
  const sites = []
  const lineAt = off => { let l = 1; for (let k = 0; k < off && k < n; k++) if (src.charCodeAt(k) === 10) l++; return l }
  // prev: the previous significant token. t is ident (keywords too: check KEYWORDS), num, str
  // (strings and regex literals), tmpl (the end of a template), close, op.
  let prev = { t: 'op', v: '' }
  const setPrev = p => { prev = p }
  const push = (kind, open, name = null, member = null) => { frames.push({ kind, name, member, open, close: Infinity }); stack.push(frames.length - 1) }
  // The frames open just before the scan reads the character at pos: open < pos and close >= pos.
  // From the innermost frame outward, skip { object frames. At the first other frame, give the
  // name of a ( frame, or null for a block, [, ${ or template frame (or when none is open).
  const receiverAt = pos => {
    const open = frames.filter(f => f.open < pos && f.close >= pos).sort((a, b) => b.open - a.open)
    for (const f of open) {
      if (f.kind === 'obj') continue
      return f.kind === 'paren' ? f.name : null
    }
    return null
  }
  const top = () => (stack.length ? frames[stack[stack.length - 1]] : null)
  const fail = end => ({ ok: false, end, sites, receiverAt, masked, spans })
  const isStart = c => /[A-Za-z_$]/.test(c)
  const isPart = c => /[\w$]/.test(c)
  let i = 0
  while (i < n) {
    const t = top()
    const c = masked[i]
    if (t && t.kind === 'tmpl') {
      // Template text: maskJs left only the closing backtick and each ${.
      if (c === '`') { t.close = i; stack.pop(); setPrev({ t: 'tmpl' }); i++; continue }
      if (c === '$' && masked[i + 1] === '{') { push('dollar', i); setPrev({ t: 'op', v: '${' }); i += 2; continue }
      i++
      continue
    }
    if (c === ' ' || c === '\t' || c === '\n' || c === '\r') { i++; continue }
    if (c === '"' || c === "'") {
      // maskJs blanked the contents, so the next same quote closes the string.
      const j = masked.indexOf(c, i + 1)
      if (j < 0) return fail('string')
      i = j + 1
      setPrev({ t: 'str' })
      continue
    }
    if (c === '`') { push('tmpl', i); i++; continue }
    if (c === '/' && regexEnd.has(i)) {
      let j = regexEnd.get(i) + 1
      while (j < n && /[a-z]/.test(masked[j])) j++
      i = j
      setPrev({ t: 'str' })
      continue
    }
    if (isStart(c)) {
      let j = i + 1
      while (j < n && isPart(masked[j])) j++
      const word = masked.slice(i, j)
      const dotBefore = prev.t === 'op' && (prev.v === '.' || prev.v === '?.')
      if (word === target && !(prev.t === 'ident' && prev.v === 'function')) {
        const p = top()
        sites.push({ offset: i, line: lineAt(i), receiver: p && p.kind === 'paren' && p.name ? p.name : null, via: p && p.kind === 'paren' ? p.member : null })
      }
      setPrev({ t: 'ident', v: word, dotBefore })
      i = j
      continue
    }
    if (/[0-9]/.test(c)) {
      let j = i + 1
      while (j < n && /[\w.]/.test(masked[j])) j++
      i = j
      setPrev({ t: 'num' })
      continue
    }
    if (c === '(') {
      const plain = prev.t === 'ident' && !KEYWORDS.has(prev.v) && !prev.dotBefore
      push('paren', i, plain ? prev.v : null, prev.t === 'ident' && prev.dotBefore ? prev.v : null)
      setPrev({ t: 'op', v: '(' })
      i++
      continue
    }
    if (c === '[') { push('bracket', i); setPrev({ t: 'op', v: '[' }); i++; continue }
    if (c === '{') {
      const block = (prev.t === 'close' && prev.v === ')') || (prev.t === 'op' && prev.v === '=>') || (prev.t === 'ident' && BLOCK_KW.has(prev.v))
      push(block ? 'block' : 'obj', i)
      setPrev({ t: 'op', v: '{' })
      i++
      continue
    }
    if (c === ')' || c === ']' || c === '}') {
      const t2 = top()
      const ok = t2 && ((c === ')' && t2.kind === 'paren') || (c === ']' && t2.kind === 'bracket') || (c === '}' && (t2.kind === 'obj' || t2.kind === 'block' || t2.kind === 'dollar')))
      if (!ok) return fail(`stray '${c}' at line ${lineAt(i)}`)
      t2.close = i
      stack.pop()
      if (t2.kind === 'dollar') setPrev({ t: 'op', v: '${' })
      else setPrev({ t: 'close', v: c })
      i++
      continue
    }
    if (c === '=' && masked[i + 1] === '>') { setPrev({ t: 'op', v: '=>' }); i += 2; continue }
    if (c === '?' && masked[i + 1] === '.' && !/[0-9]/.test(masked[i + 2] || '')) { setPrev({ t: 'op', v: '?.' }); i += 2; continue }
    if (c === '.' && masked[i + 1] === '.' && masked[i + 2] === '.') { setPrev({ t: 'op', v: '...' }); i += 3; continue }
    setPrev({ t: 'op', v: c })
    i++
  }
  if (stack.length) {
    const f = frames[stack[stack.length - 1]]
    return fail(`open '${SHOWN[f.kind]}' from line ${lineAt(f.open)}`)
  }
  return { ok: true, end: null, sites, receiverAt, masked, spans }
}
