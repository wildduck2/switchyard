/**
 * The sandbox page's add-ons: a switch for each add-on of the machine, where it is, and the
 * runner's output while one goes on or comes off. Every page shows the same switches, since the
 * set is the runner's and it tells every page when it changes.
 */
import type { AddonStatus, ProfileInfo } from "@switchyard/kit/protocol"
import { useState } from "react"

import { FailedState, StateBadge } from "@/blocks/state-badge"
import { Label } from "@/ui/label"
import { Switch } from "@/ui/switch"
import { setAutoAddons, useAutoAddons } from "./addon-pref"
import { firstLine } from "./requirement"
import { type RunnerError, runner, useRunner } from "./runner-client"
import type { Tone } from "./sandbox-status"
import { LogStream } from "./setup-progress"

/** the machine every course's sandbox builds on: the page starts it and lists its add-ons */
export const MACHINE = "linux"

/** an add-on's line under its description: where it is, or nothing while it is off */
export function addonLine(a: AddonStatus | undefined, wanted: boolean, running: boolean): { text: string; tone: Tone } | null {
  if (a?.state === "installing") return { text: `Installing on node ${a.node ?? 1}…`, tone: "busy" }
  if (a?.state === "removing") return { text: "Removing…", tone: "busy" }
  if (a?.state === "ready") return { text: a.version ? `On · ${a.version}` : "On", tone: "ok" }
  if (a?.state === "failed") return { text: firstLine(a.error ?? "The install failed."), tone: "bad" }
  if (!wanted) return null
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

/** the set a switch asks for: the add-ons on now, with its own turned on or off */
export const switched = (wanted: readonly string[], name: string, on: boolean) => [...new Set(on ? [...wanted, name] : wanted.filter((n) => n !== name))].sort()

export function AddonsPanel() {
  const s = useRunner((x) => ({ profiles: x.profiles, sandbox: x.sandbox, wanted: x.wanted }))
  const auto = useAutoAddons()
  const [error, setError] = useState<string | null>(null)
  // the running sandbox's add-ons, or the machine's while a profile without any runs, or none does
  const p: ProfileInfo | undefined = s.profiles.find((x) => x.name === s.sandbox.profile && x.addons.length > 0) ?? s.profiles.find((x) => x.name === MACHINE)
  if (!p?.addons.length) return null
  const wanted = s.wanted[p.name] ?? []
  const running = s.sandbox.profile === p.name && s.sandbox.phase !== "stopped" && s.sandbox.phase !== "error"
  // an add-on's name is unique across the profiles, so a status names this profile's add-on
  const status = (name: string) => s.sandbox.addons?.find((a) => a.name === name)
  const busy = s.sandbox.addons?.find((a) => a.state === "installing" || a.state === "removing")
  const title = (name: string) => p.addons.find((a) => a.name === name)?.title ?? name
  const set = (name: string, on: boolean) => {
    setError(null)
    runner
      .setAddons(p.name, switched(wanted, name, on))
      // a failed install shows on its row
      .catch((e: RunnerError) => {
        if (e.code !== "addon-failed") setError(e.message)
      })
  }
  return (
    <section aria-labelledby="addons-title" className="flex flex-col gap-4 rounded-xl border bg-card p-5">
      <div className="flex flex-col gap-1">
        <h2 id="addons-title" className="font-semibold">
          Add-ons
        </h2>
        <p className="text-sm leading-6 text-muted-foreground">
          What the {p.title} sandbox has on besides its own tools. An add-on goes into every node when you switch it on, and comes off again when you switch it
          off.
        </p>
      </div>
      <ul className="flex flex-col divide-y">
        {p.addons.map((a) => {
          const line = addonLine(status(a.name), wanted.includes(a.name), running)
          return (
            <li key={a.name} className="flex items-start gap-4 py-3 first:pt-0 last:pb-0">
              <div className="flex min-w-0 flex-1 flex-col gap-1">
                <Label htmlFor={`addon-${a.name}`} className="w-fit cursor-pointer font-medium">
                  {a.title}
                </Label>
                <p className="text-sm leading-6 text-muted-foreground">{a.description}</p>
                {line && <AddonLine line={line} />}
              </div>
              <Switch id={`addon-${a.name}`} checked={wanted.includes(a.name)} onCheckedChange={(on) => set(a.name, on)} className="mt-0.5 shrink-0" />
            </li>
          )
        })}
      </ul>
      {busy && (
        <div className="flex h-[320px] flex-col overflow-hidden rounded-lg border">
          <LogStream label={busy.state === "installing" ? `Installing ${title(busy.name)} on node ${busy.node ?? 1}…` : `Removing ${title(busy.name)}…`} />
        </div>
      )}
      <div className="flex items-center justify-between gap-4 border-t pt-4">
        <Label htmlFor="addons-auto-switch" className="cursor-pointer font-normal">
          Turn on what a course needs without asking
        </Label>
        <Switch id="addons-auto-switch" checked={auto} onCheckedChange={setAutoAddons} className="shrink-0" />
      </div>
      {error && <p className="text-sm text-destructive">{error}</p>}
    </section>
  )
}
