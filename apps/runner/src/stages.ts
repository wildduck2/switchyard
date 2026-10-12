/**
 * Stages: a profile's image is built a stage at a time, each committed as an image of its own on
 * the one below, so a change to a stage builds that stage and the ones after it and reuses the
 * ones before it, with what they downloaded and installed. A stage's tag hashes the image below
 * it, its name, its script and the files it copies in. The last stage is the profile's image,
 * with every file no stage before it copied in. A profile whose prepare is one script is one stage.
 */
import crypto from "node:crypto"

import { SANDBOX_PATH } from "./addons"
import { imageRef } from "./docker"
import { covers, imageTag, type LoadedProfile, type ProfileFile } from "./profiles"

/**
 * A volume that image builds keep their downloads in, mounted into the build container at
 * `path` and named to `prepare` as $SWITCHYARD_CACHE. It is never part of the image, so a
 * profile change or a build that stopped halfway fetches only what it does not have yet.
 */
export const BUILD_CACHE = { volume: "switchyard-build-cache", path: "/var/cache/switchyard" }

export interface Stage {
  name: string
  /** the image it is built on: the profile's base, or the stage below */
  from: string
  tag: string
  /** what its build container runs */
  script: string
  env: string[]
  /** the profile's files it copies in before it runs */
  files: ProfileFile[]
}

/** the stages of the profile's image, the first first, and the profile's own image last */
export function stagesOf(lp: LoadedProfile): Stage[] {
  const p = lp.profile
  const base = imageRef(p.base)
  if (typeof p.prepare === "string")
    return [{ name: "prepare", from: base, tag: imageTag(lp), script: p.prepare, env: [`SWITCHYARD_CACHE=${BUILD_CACHE.path}`], files: lp.files }]
  // as an add-on's install runs: with the profile's folder of the build cache, and the base's helpers on the PATH
  const env = [`SWITCHYARD_CACHE=${BUILD_CACHE.path}`, `SANDBOX_CACHE=${BUILD_CACHE.path}/${p.name}`, `PATH=${SANDBOX_PATH}`, "DEBIAN_FRONTEND=noninteractive"]
  const names = p.prepare.map((s) => s.name)
  const taken = new Set<string>()
  const stages: Stage[] = []
  for (const [i, s] of p.prepare.entries()) {
    const last = i === names.length - 1
    const files = lp.files.filter((f) => !taken.has(f.name) && (last || s.files.some((entry) => covers(entry, f.name))))
    for (const f of files) taken.add(f.name)
    const from = stages.at(-1)?.tag ?? base
    const script = stageScript(names, i, s.run)
    const tag = last ? imageTag(lp) : `switchyard-sandbox-${p.name}:${s.name}-${stageHash(from, s.name, script, files)}`
    stages.push({ name: s.name, from, tag, script, env, files })
  }
  return stages
}

/** sha256 over the image below, the stage's name and script, and its files; first 12 hex chars */
function stageHash(from: string, name: string, script: string, files: ProfileFile[]) {
  const h = crypto.createHash("sha256").update(`${from}\0${name}\0${script}\0`)
  for (const f of files) {
    h.update(`${f.name}\0${f.mode.toString(8)}\0${f.content.length}\0`)
    h.update(f.content)
  }
  return h.digest("hex").slice(0, 12)
}

/**
 * A stage's script as its build runs it: between a time mark and the list of the downloads it
 * used, those in $SANDBOX_CACHE/files that `get` touched since the mark, which the build cache
 * keeps under the stage's name. The last stage, which every build of the image runs, then drops
 * the lists of the stages the image no longer has, and every download no list names.
 *
 * The downloads, and then the mark, go back to 2000 before the stage runs: a file's time comes
 * from a clock that can tick slower than a stage writes, and a download touched in the tick the
 * mark was made in would have the mark's own time.
 */
export function stageScript(names: readonly string[], i: number, run: string): string {
  const lines = [
    'mkdir -p "$SANDBOX_CACHE/files" "$SANDBOX_CACHE/used"',
    'find "$SANDBOX_CACHE/files" -type f -exec touch -t 200001010000 {} +',
    'touch -t 200001010001 "$SANDBOX_CACHE/used/.start"',
    run,
    `find "$SANDBOX_CACHE/files" -type f -newer "$SANDBOX_CACHE/used/.start" -exec basename {} \\; >"$SANDBOX_CACHE/used/${names[i]}"`,
  ]
  if (i === names.length - 1)
    lines.push(
      `for f in "$SANDBOX_CACHE/used/"*; do case " ${names.join(" ")} " in *" \${f##*/} "*) ;; *) rm -f -- "$f" ;; esac; done`,
      'cat "$SANDBOX_CACHE/used/"* >"$SANDBOX_CACHE/used/.keep"',
      'for f in "$SANDBOX_CACHE/files/"*; do [ ! -f "$f" ] || grep -qxF -- "${f##*/}" "$SANDBOX_CACHE/used/.keep" || rm -f -- "$f"; done',
      'rm -f "$SANDBOX_CACHE/used/.keep"',
    )
  lines.push('rm -f "$SANDBOX_CACHE/used/.start"')
  return lines.join("\n")
}
