/**
 * Verify's add-ons. A start adds the add-ons its request names and keeps the others, so verify
 * sets each lesson's exactly before it starts the lesson's sandbox: a check must not pass because
 * the learner left Docker on. At the end, every profile whose set verify changed gets the
 * learner's back.
 */
import type { SandboxReq } from "@switchyard/kit/protocol"

type SetAddons = (profile: string, addons: string[]) => Promise<unknown>

const sorted = (names: string[]) => [...new Set(names)].sort()
const same = (a: string[], b: string[]) => a.join(",") === b.join(",")

export function addonSets(set: SetAddons, learner: Record<string, string[]>) {
  /** what each profile has on now, as far as verify knows: the learner's until verify sets one */
  const now = new Map<string, string[]>()
  const has = (profile: string) => now.get(profile) ?? sorted(learner[profile] ?? [])
  const put = async (profile: string, addons: string[]) => {
    if (same(has(profile), addons)) return
    // a set that fails may have half gone on, so it counts as changed either way
    now.set(profile, addons)
    await set(profile, addons)
  }
  return {
    exact: (req: SandboxReq) => put(req.profile, sorted(req.addons ?? [])),
    async restore() {
      for (const profile of [...now.keys()].sort()) await put(profile, sorted(learner[profile] ?? []))
    },
  }
}
