/**
 * What rust-analyzer loads for the folders VS Code has open. On its own it looks for Cargo.toml in a
 * folder and one folder down, and only as it starts: a project made later or deeper stays dark, and
 * a .rs file outside every project gets nothing but errors
 */
const path = require("node:path")

const KEY = "rust-analyzer.linkedProjects"

/** a path inside a folder: not the folder itself, nor a sibling whose name starts the same */
const inside = (p, dir) => p.startsWith(dir + path.sep)

/**
 * rust-analyzer's linkedProjects for the Cargo.toml and .rs files found: each project once, by its
 * outermost manifest, since cargo metadata from a workspace's root covers its members; then the .rs
 * files no project holds, as one inline project of single-file crates with the standard library
 * from the toolchain. Their edition is rustc's own default, 2015, so the editor says what
 * `rustc main.rs` will
 */
function linkedProjects(manifests, sources, sysroot) {
  const dirs = [...new Set(manifests.map((m) => path.dirname(m)))].sort()
  const linked = dirs.filter((d) => !dirs.some((o) => inside(d, o))).map((d) => path.join(d, "Cargo.toml"))
  const lone = [...new Set(sources)].filter((f) => !dirs.some((d) => inside(f, d))).sort()
  if (lone.length > 0 && sysroot) {
    linked.push({
      sysroot,
      // given, rust-analyzer makes every crate depend on std, core and alloc
      sysroot_src: path.join(sysroot, "lib/rustlib/src/rust/library"),
      crates: lone.map((f) => ({ root_module: f, edition: "2015", deps: [], is_workspace_member: true })),
    })
  }
  return linked
}

/** the machine settings with this list in place of the last, or null when they have it already or are not plain JSON */
function settingsWith(text, linked) {
  let s
  try {
    s = text.trim() ? JSON.parse(text) : {}
  } catch {
    return null
  }
  if (typeof s !== "object" || s === null || Array.isArray(s)) return null
  if (JSON.stringify(s[KEY] ?? []) === JSON.stringify(linked)) return null
  // an empty list, and rust-analyzer looks on its own again
  if (linked.length > 0) s[KEY] = linked
  else delete s[KEY]
  return `${JSON.stringify(s, null, 2)}\n`
}

module.exports = { linkedProjects, settingsWith }
