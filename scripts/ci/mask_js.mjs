// Parliament of Chaos — blank the text parts of JavaScript source, so a source check sees only code (#261).
//
// maskJs(src) gives a string with the same length and the same line breaks as src:
// offsets in src and in the result are the same.
// It replaces each character with a space (it keeps \n) in these parts:
//   - // line comments and /* */ block comments;
//   - the contents of '...' and "..." strings;
//   - template literal text, but not the code inside ${ ... };
//   - regex literal contents (the flags stay).
// The delimiters (quotes, backticks, the regex slashes) stay, so the code shape is kept.
// When regexSpans is an array, maskJs adds [start, end] of each regex body to it.
// maskJs throws when it cannot read the text as code. A caller must fail closed on a throw.
// Limit: a / after ')' is read as division, so in 'if (x) /re/.test(s)' the regex body stays as code. A call name in it reads as a real call, and its closing / can start a false regex that blanks code. A caller must not trust the nearest call token next to such a regex.
// call_scan.mjs (#262) will reuse this module: a caller must treat an unmasked regex body after ) as code text that can give a false hit, never as a clean result.
// Self-tests: the #261 case in scripts/ci/source_scan_tests.mjs.
// Do not add a second JavaScript lexer to scripts/ci: use this one.

// A / after one of these words starts a regex (after any other word, ')' or ']' it is a division).
const REGEX_AFTER_WORD = new Set(['return', 'typeof', 'instanceof', 'in', 'of', 'new', 'delete', 'void', 'throw', 'case', 'do', 'else', 'yield', 'await'])
const REGEX_AFTER_CHAR = '(,=:[!&|?{};+-*%<>~^'
const WORD = /[A-Za-z0-9_$]/

export function maskJs(src, regexSpans = null) {
  const n = src.length
  const out = src.split('')
  const blank = (a, b) => { for (let k = a; k < b; k++) if (src[k] !== '\n') out[k] = ' ' }
  const stack = []
  let depth = 0
  // Reads template text from `from`. Returns the offset after the closing backtick, or after an opening ${ (and pushes the depth).
  const template = from => {
    let j = from
    while (j < n) {
      const ch = src[j]
      if (ch === '\\') { j += 2; continue }
      if (ch === '`') { blank(from, j); return j + 1 }
      if (ch === '$' && src[j + 1] === '{') { blank(from, j); stack.push(depth); depth = 0; return j + 2 }
      j++
    }
    throw new Error('unterminated template literal')
  }
  // True when a / at offset i starts a regex literal.
  const regexStarts = i => {
    let p = i - 1
    while (p >= 0 && /\s/.test(out[p])) p--
    if (p < 0) return true
    const c = out[p]
    if (WORD.test(c)) {
      let w = p
      while (w > 0 && WORD.test(out[w - 1])) w--
      const word = out.slice(w, p + 1).join('')
      if (/^[0-9]/.test(word) || !REGEX_AFTER_WORD.has(word)) return false
      let b = w - 1
      while (b >= 0 && /\s/.test(out[b])) b--
      return !(b >= 0 && out[b] === '.')
    }
    return REGEX_AFTER_CHAR.includes(c)
  }
  let i = 0
  while (i < n) {
    const c = src[i]
    const d = src[i + 1]
    if (c === '/' && d === '/') {
      let e = src.indexOf('\n', i)
      if (e < 0) e = n
      blank(i, e)
      i = e
    } else if (c === '/' && d === '*') {
      const e = src.indexOf('*/', i + 2)
      if (e < 0) throw new Error('unterminated block comment')
      blank(i, e + 2)
      i = e + 2
    } else if (c === '\'' || c === '"') {
      let j = i + 1
      for (;;) {
        if (j >= n) throw new Error('unterminated string')
        const ch = src[j]
        if (ch === '\\') { j += 2; continue }
        if (ch === c) break
        if (ch === '\n') throw new Error('line break in a string')
        j++
      }
      blank(i + 1, j)
      i = j + 1
    } else if (c === '`') {
      i = template(i + 1)
    } else if (c === '{') {
      depth++
      i++
    } else if (c === '}') {
      if (depth === 0 && stack.length) { depth = stack.pop(); i = template(i + 1) } else { depth--; i++ }
    } else if (c === '/') {
      if (regexStarts(i)) {
        let j = i + 1
        let cls = false
        for (;;) {
          if (j >= n) throw new Error('unterminated regex literal')
          const ch = src[j]
          if (ch === '\\') { j += 2; continue }
          if (ch === '\n') throw new Error('unterminated regex literal')
          if (ch === '[') cls = true
          else if (ch === ']') cls = false
          else if (ch === '/' && !cls) break
          j++
        }
        blank(i + 1, j)
        if (regexSpans) regexSpans.push([i + 1, j])
        i = j + 1
      } else {
        let k = i + 1
        while (k < n && (src[k] === ' ' || src[k] === '\t')) k++
        if (src[k] === '\'' || src[k] === '"' || src[k] === '`') throw new Error('division followed by a string literal')
        i++
      }
    } else {
      i++
    }
  }
  if (stack.length) throw new Error('unclosed ${')
  const res = out.join('')
  if (res.length !== n) throw new Error('maskJs changed the length')
  return res
}
