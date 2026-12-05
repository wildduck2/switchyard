/**
 * Split a tree into block runs: the maximal stretches of inline text a highlight is allowed to span.
 * One algorithm, two callers -- the rehype painter over its HAST, and the selection reader over the
 * live DOM -- so a quote captured from a selection is matched against exactly the same joined text
 * the painter searches, and is always re-findable. A run joins the text of inline descendants (bold,
 * links, em...), skips `code` entirely (it contributes no characters, so a highlight spans around an
 * inline code chip), and ends at every block boundary, where a new run begins. Nested blocks are
 * their own runs. Nothing here mutates the tree; the painter mutates using the segment references.
 */

export interface TreeAdapter<N, T> {
  isText(n: N | T): n is T
  value(t: T): string
  tagName(n: N): string
  children(n: N): (N | T)[]
}

/** a text node and where its text begins in the run's joined string, with the element that holds it */
export interface RunSeg<N, T> {
  owner: N
  node: T
  start: number
}
export interface Run<N, T> {
  text: string
  segs: RunSeg<N, T>[]
}

export function buildRuns<N, T>(root: N, a: TreeAdapter<N, T>, inline: Set<string>, skip: Set<string>): Run<N, T>[] {
  const runs: Run<N, T>[] = []
  let segs: RunSeg<N, T>[] = []
  let len = 0
  const flush = () => {
    if (segs.length) runs.push({ text: segs.map((s) => a.value(s.node)).join(""), segs })
    segs = []
    len = 0
  }
  const descend = (owner: N) => {
    for (const child of a.children(owner)) {
      if (a.isText(child)) {
        segs.push({ owner, node: child, start: len })
        len += a.value(child).length
      } else {
        const tag = a.tagName(child).toLowerCase()
        if (!inline.has(tag)) {
          // a block boundary: close this run, then recurse unless the block is skipped (a fenced pre)
          flush()
          if (!skip.has(tag)) descend(child)
        } else if (!skip.has(tag)) {
          // an inline element the run spans into; inline code (skip) adds nothing and is passed over
          descend(child)
        }
      }
    }
  }
  descend(root)
  flush()
  return runs
}
