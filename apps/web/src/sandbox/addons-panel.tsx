/**
 * The sandbox page's add-ons: the ones the learner's lessons installed, where each is, and the
 * runner's output while one goes on or comes off. Nothing here turns one on or off: a lesson
 * installs what it uses, and Recreate goes back to what the lesson on screen uses.
 */
import type { AddonStatus, ProfileInfo } from "@switchyard/kit/protocol"

import { FailedState, StateBadge } from "@/blocks/state-badge"
import { firstLine } from "./requirement"
import { useRunner } from "./runner-client"
import type { Tone } from "./sandbox-status"
import { LogStream } from "./setup-progress"

/** the machine every course's sandbox builds on: the page starts it and lists its add-ons */
export const MACHINE = "linux"

/** an add-on's line under its description: what it is doing, or why it failed; nothing once it is
 * in, which its version beside its title says */
export function addonLine(a: AddonStatus | undefined, running: boolean): { text: string; tone: Tone } | null {
  if (a?.state === "installing") return { text: `Installing on node ${a.node ?? 1}…`, tone: "busy" }
  if (a?.state === "removing") return { text: "Removing…", tone: "busy" }
  if (a?.state === "ready") return null
  if (a?.state === "failed") return { text: firstLine(a.error ?? "The install failed."), tone: "bad" }
  // wanted and not on every node: a running sandbox gets it next, a stopped one when it starts
  return running ? { text: "Installing…", tone: "busy" } : { text: "Installs when the sandbox starts", tone: "off" }
}

/** the line as a badge, or a failure with its reason */
export function AddonLine({ line }: { line: { text: string; tone: Tone } }) {
  return (
    <p role="status" className="flex flex-wrap items-center gap-2 text-sm">
      {line.tone === "bad" ? <FailedState reason={line.text} /> : <StateBadge tone={line.tone}>{line.text}</StateBadge>}
    </p>
  )
}

export function AddonsPanel() {
  const s = useRunner((x) => ({ profiles: x.profiles, sandbox: x.sandbox, wanted: x.wanted }))
  // the running sandbox's add-ons, or the machine's while a profile without any runs, or none does
  const p: ProfileInfo | undefined = s.profiles.find((x) => x.name === s.sandbox.profile && x.addons.length > 0) ?? s.profiles.find((x) => x.name === MACHINE)
  if (!p?.addons.length) return null
  const wanted = s.wanted[p.name] ?? []
  const running = s.sandbox.profile === p.name && s.sandbox.phase !== "stopped" && s.sandbox.phase !== "error"
  // an add-on's name is unique across the profiles, so a status names this profile's add-on
  const status = (name: string) => s.sandbox.addons?.find((a) => a.name === name)
  const shown = p.addons.filter((a) => wanted.includes(a.name) || status(a.name))
  const busy = s.sandbox.addons?.find((a) => a.state === "installing" || a.state === "removing")
  const title = (name: string) => p.addons.find((a) => a.name === name)?.title ?? name
  return (
    <section aria-labelledby="addons-title" className="flex flex-col gap-4 rounded-2xl border bg-card p-6">
      <div className="flex flex-col gap-1">
        <h2 id="addons-title" className="font-semibold">
          Add-ons
        </h2>
        <p className="text-sm text-muted-foreground">
          {shown.length
            ? "Each lesson installs what it uses when you open it, and it stays. Recreate keeps only what the last lesson used."
            : `The sandbox is plain ${p.title}. Each lesson installs what it uses when you open it.`}
        </p>
      </div>
      {shown.length > 0 && (
        <ul className="flex flex-col divide-y">
          {shown.map((a) => {
            const st = status(a.name)
            const line = addonLine(st, running)
            const version = st?.state === "ready" ? st.version : undefined
            return (
              <li key={a.name} className="flex flex-col gap-1 py-3 first:pt-0 last:pb-0">
                <p className="flex flex-wrap items-baseline gap-x-2 font-medium">
                  {a.title}
                  {version && <span className="font-mono text-xs font-normal text-muted-foreground">{version}</span>}
                </p>
                <p className="text-sm leading-6 text-muted-foreground">{a.description}</p>
                {line && <AddonLine line={line} />}
              </li>
            )
          })}
        </ul>
      )}
      {busy && (
        <div className="flex h-[320px] flex-col overflow-hidden rounded-lg border">
          <LogStream label={busy.state === "installing" ? `Installing ${title(busy.name)} on node ${busy.node ?? 1}…` : `Removing ${title(busy.name)}…`} />
        </div>
      )}
    </section>
  )
}
