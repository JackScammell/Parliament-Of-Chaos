// Parliament of Chaos — a small source scanner for the quest harness (#262).
//
// callScan(src) reads JavaScript source text in one forward pass. It keeps a stack of open
// frames: ( [ { (object or block), template text and ${ code. It answers one question: which
// call receives a given builderOpts( ? It does not run or parse the code.
//
// What it reads: // and /* */ comments, '...' and "..." strings (a backslash skips the next
// character), template text with nested ${ } code, and regex literals (with [...] classes).
// What it does not read: a full grammar. Known limits:
//   - A / after ) ] or } is always division, so `if (x) /re/.test(y)` is misread.
//   - A regex after a } that ends a block is misread.
//   - A balanced misread (a regex read as division) can give a wrong receiver. `ok` only
//     catches a misread that leaves the brackets unbalanced.
//   - A { is read as a block only after ), =>, else, try, finally or do. Any other { is read as
//     an object: after ; or :, at the start of a statement, a class body or a labelled block.
//     So receiverAt can look through a real block.
// Self-tests: the #262 cases in scripts/ci/quest_harness.mjs. Add a case there for every new form this scanner reads.
// Every loop stops at the end of the input and every step moves i forward, so it cannot hang.

const KEYWORDS = new Set(['if', 'while', 'for', 'switch', 'return', 'typeof', 'case', 'await', 'catch', 'function', 'new', 'delete', 'void', 'in', 'of', 'instanceof', 'throw', 'yield', 'do', 'else', 'with', 'class', 'extends', 'super', 'try', 'finally', 'default', 'var', 'let', 'const', 'import', 'export', 'async'])
const BLOCK_KW = new Set(['else', 'try', 'finally', 'do'])
const SHOWN = { paren: '(', bracket: '[', obj: '{', block: '{', tmpl: '`', dollar: '${' }

// target is the helper name whose uses are recorded as sites. Every use counts, not only target( calls,
// so builderOpts?.(a) is not missed. A function declaration name is skipped.
export function callScan(src, { target = 'builderOpts' } = {}) {
  const n = src.length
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
  const fail = end => ({ ok: false, end, sites, receiverAt })
  const isStart = c => /[A-Za-z_$]/.test(c)
  const isPart = c => /[\w$]/.test(c)
  const regexAllowed = () => !(prev.t === 'num' || prev.t === 'str' || prev.t === 'tmpl' || (prev.t === 'ident') || (prev.t === 'close'))
  let i = 0
  while (i < n) {
    const t = top()
    const c = src[i]
    if (t && t.kind === 'tmpl') {
      // Template text.
      if (c === '\\') { i += 2; continue }
      if (c === '`') { t.close = i; stack.pop(); setPrev({ t: 'tmpl' }); i++; continue }
      if (c === '$' && src[i + 1] === '{') { push('dollar', i); setPrev({ t: 'op', v: '${' }); i += 2; continue }
      i++
      continue
    }
    if (c === ' ' || c === '\t' || c === '\n' || c === '\r') { i++; continue }
    if (c === '/' && src[i + 1] === '/') { const e = src.indexOf('\n', i); i = e < 0 ? n : e + 1; continue }
    if (c === '/' && src[i + 1] === '*') {
      const e = src.indexOf('*/', i + 2)
      if (e < 0) return fail('comment')
      i = e + 2
      continue
    }
    if (c === '"' || c === "'") {
      let j = i + 1
      let done = false
      while (j < n) {
        if (src[j] === '\\') { j += 2; continue }
        if (src[j] === '\n') break
        if (src[j] === c) { done = true; break }
        j++
      }
      if (!done) return fail('string')
      i = j + 1
      setPrev({ t: 'str' })
      continue
    }
    if (c === '`') { push('tmpl', i); i++; continue }
    if (c === '/') {
      if (regexAllowed() || (prev.t === 'ident' && KEYWORDS.has(prev.v))) {
        let j = i + 1
        let inClass = false
        let done = false
        while (j < n) {
          const d = src[j]
          if (d === '\\') { j += 2; continue }
          if (d === '\n') break
          if (inClass) { if (d === ']') inClass = false } else if (d === '[') inClass = true
          else if (d === '/') { done = true; break }
          j++
        }
        if (!done) return fail('regex')
        j++
        while (j < n && /[a-z]/.test(src[j])) j++
        i = j
        setPrev({ t: 'str' })
        continue
      }
      setPrev({ t: 'op', v: '/' })
      i++
      continue
    }
    if (isStart(c)) {
      let j = i + 1
      while (j < n && isPart(src[j])) j++
      const word = src.slice(i, j)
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
      while (j < n && /[\w.]/.test(src[j])) j++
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
    if (c === '=' && src[i + 1] === '>') { setPrev({ t: 'op', v: '=>' }); i += 2; continue }
    if (c === '?' && src[i + 1] === '.' && !/[0-9]/.test(src[i + 2] || '')) { setPrev({ t: 'op', v: '?.' }); i += 2; continue }
    if (c === '.' && src[i + 1] === '.' && src[i + 2] === '.') { setPrev({ t: 'op', v: '...' }); i += 3; continue }
    setPrev({ t: 'op', v: c })
    i++
  }
  if (stack.length) {
    const f = frames[stack[stack.length - 1]]
    return fail(`open '${SHOWN[f.kind]}' from line ${lineAt(f.open)}`)
  }
  return { ok: true, end: null, sites, receiverAt }
}
