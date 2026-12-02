// The constants more than one module needs: the pane, its blit keys and the
// store keys. Every hooks module may import from here, and nothing imports
// register.tsx, so the module graph has no cycles.
//
// The atoms (`runs`, `prefs`, `usage`) are not here: the loader reads a
// `read`/`update` source only from an atom declared in the hooks module itself,
// so they stay in register.tsx, and the modules beside it take plain values.

export const PANE = 'parliament-fanout'
export const TITLE = 'Fan-out'
export const GHOSTS = 'ghosts'
export const PREFS_KEY = 'prefs'
export const USAGE_KEY = 'usage'
export const BURNUP = 'burnup'
