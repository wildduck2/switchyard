/**
 * Bundles the runner into one file and copies the sandbox profiles beside it.
 *
 * The published package has to work with no checkout above it: `@switchyard/kit` and `yaml`
 * are inlined into `dist/runner.js`, and `sandboxes/` is copied from the repo root into
 * `dist/`, where `findProfileRoot` finds it from the bundle. It never goes in the package
 * folder itself: a runner started from `src/` would read that copy before the repo's own.
 */
import fs from "node:fs"
import path from "node:path"

const here = import.meta.dir
const repo = path.resolve(here, "../..")
const dist = path.join(here, "dist")
const profiles = path.join(dist, "sandboxes")

fs.rmSync(dist, { recursive: true, force: true })

const out = await Bun.build({
  entrypoints: [path.join(here, "src/index.ts")],
  outdir: dist,
  target: "bun",
  naming: "runner.js",
  banner: "#!/usr/bin/env bun",
  minify: false, // a runner people are asked to trust on their own machine stays readable
})

if (!out.success) {
  for (const m of out.logs) console.error(m)
  process.exit(1)
}

fs.chmodSync(path.join(dist, "runner.js"), 0o755)
fs.cpSync(path.join(repo, "sandboxes"), profiles, { recursive: true })
// Each file's mode comes from git, not from the disk: a file-sync tool can hand a checkout back
// with every file executable, and the package would ship whatever mode it found. Outside a git
// checkout the disk is all there is.
const tracked = Bun.spawnSync(["git", "ls-files", "-s", "-z", "--", "sandboxes"], { cwd: repo })
if (tracked.exitCode === 0)
  for (const entry of tracked.stdout.toString().split("\0")) {
    const m = /^(100755|100644) \S+ \d\t(.+)$/.exec(entry)
    if (m && fs.existsSync(path.join(dist, m[2]))) fs.chmodSync(path.join(dist, m[2]), m[1] === "100755" ? 0o755 : 0o644)
  }
// npm only packs from the package folder, and the licence lives at the repo root
fs.copyFileSync(path.join(repo, "LICENSE"), path.join(here, "LICENSE"))

const bytes = fs.statSync(path.join(dist, "runner.js")).size
const count = fs.readdirSync(profiles, { recursive: true }).length
console.log(`runner.js ${(bytes / 1024).toFixed(0)} KiB, sandboxes/ ${count} entries`)
