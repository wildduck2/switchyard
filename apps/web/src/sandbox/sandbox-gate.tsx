import { createContext, type ReactNode, useEffect, useRef, useState } from "react"

import { Button } from "@/ui/button"
import {
  AlertDialog,
  AlertDialogAction,
  AlertDialogCancel,
  AlertDialogContent,
  AlertDialogDescription,
  AlertDialogFooter,
  AlertDialogHeader,
  AlertDialogTitle,
} from "@/ui/alert-dialog"
import { Checkbox } from "@/ui/checkbox"
import { Label } from "@/ui/label"
import type { SandboxReq } from "@switchyard/kit/protocol"
import { setAutoAddons, useAutoAddons } from "./addon-pref"
import { type AddonNeed, addonBanner, addonNeed, addonQuestion, failureFor, machineReq, type Need, needFor } from "./requirement"
import { type RunnerError, runner, useRunner } from "./runner-client"

/** the sandbox the page around a block needs: null = none, undefined = not inside a lesson or exam */
export const SandboxReqContext = createContext<SandboxReq | null | undefined>(undefined)

interface Ask {
  title: string
  text: string
  action: string
  replace: boolean
  /** the action turns the lesson's add-ons on, in place of starting the sandbox */
  turnOn?: boolean
}

/**
 * Brings the sandbox in line with what a lesson or exam needs. It asks first for the add-ons the
 * lesson uses and the learner has not turned on, so a start that follows builds them into the
 * sandbox's image; with the learner's switch on, it turns them on without asking, once per
 * requirement. Then it starts the sandbox when nothing runs, and asks before anything that removes
 * the learner's work (another profile, more memory) or adds nodes.
 *
 * `quiet` leaves a failed start, and the add-ons' installs and failures, to the page around the
 * gate, which shows them with their stages and log: the sandbox page. The banner then says only
 * what nothing else there does, the gate's own requests failing and a question the learner put off.
 */
export function SandboxGate({ req, quiet = false, children }: { req: SandboxReq | null; quiet?: boolean; children?: ReactNode }) {
  // not the logs: the gate has nothing to do for a line of them
  const s = useRunner((x) => ({ status: x.status, sandbox: x.sandbox, profiles: x.profiles, wanted: x.wanted }))
  const connected = s.status === "connected"
  const need: Need = connected ? needFor(req, s.sandbox) : { kind: "ok" }
  const addon: AddonNeed = connected ? addonNeed(req, s.sandbox, s.wanted) : { kind: "ok" }
  const auto = useAutoAddons()
  const [ask, setAsk] = useState<Ask | null>(null)
  const [declined, setDeclined] = useState(false)
  const [addonsDeclined, setAddonsDeclined] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [addonError, setAddonError] = useState<string | null>(null)
  const inFlight = useRef(false)
  const turning = useRef(false)
  /** the requirement whose add-ons were turned on without asking: once, so one turned off elsewhere is asked for */
  const autoDone = useRef("")
  const key = req ? JSON.stringify(req) : ""
  const missing = addon.kind === "missing" ? addon.names.join(",") : ""
  const title = (name: string) => s.profiles.find((p) => p.name === name)?.title ?? name
  const addonInfo = (name: string) => s.profiles.flatMap((p) => p.addons).find((a) => a.name === name) ?? { name, title: name, description: "" }
  const recreate = (memory: number): Ask => ({
    title: "Recreate the sandbox with more memory?",
    text: `This module needs ${memory} MiB per node${s.sandbox.memory ? `, and the running sandbox has ${s.sandbox.memory} MiB` : ""}. Recreating removes everything in the sandbox.`,
    action: "Recreate",
    replace: true,
  })

  const ensure = (replace: boolean) => {
    if (!req || inFlight.current) return
    inFlight.current = true
    setError(null)
    runner
      .ensure(machineReq(req), replace)
      .catch((e: RunnerError) => {
        if (e.code === "needs-recreate") setAsk(recreate(req.memory ?? 0))
        // another start got there first; the switch is asked for once it reports its profile
        else if (e.code !== "profile-mismatch") setError(e.message)
      })
      .finally(() => {
        inFlight.current = false
      })
  }

  /** the lesson's add-ons on, beside what the learner has on */
  const turnOn = () => {
    if (!req?.addons || turning.current) return
    turning.current = true
    setAddonError(null)
    runner
      .setAddons(req.profile, [...new Set([...(s.wanted[req.profile] ?? []), ...req.addons])].sort())
      // a failed install is the add-on's status, with its error, which the banner shows
      .catch((e: RunnerError) => {
        if (e.code !== "addon-failed") setAddonError(e.message)
      })
      .finally(() => {
        turning.current = false
      })
  }

  // biome-ignore lint/correctness/useExhaustiveDependencies: a new requirement clears the last answers and errors
  useEffect(() => {
    setDeclined(false)
    setAddonsDeclined(false)
    setError(null)
    setAddonError(null)
  }, [key])

  // a start from elsewhere, such as "Try again" in the dock or on the sandbox page, answers this
  // gate's error too: once the sandbox fits, the error is an old one, and it would stop the next start
  useEffect(() => {
    if (need.kind === "ok") setError(null)
  }, [need.kind])

  // the same for add-ons turned on from the sandbox page
  useEffect(() => {
    if (addon.kind === "ok") setAddonError(null)
  }, [addon.kind])

  // biome-ignore lint/correctness/useExhaustiveDependencies: react to what changed, not to every render
  useEffect(() => {
    if (addon.kind !== "missing" || addonsDeclined || addonError || ask || turning.current) return
    if (auto && autoDone.current !== key) {
      autoDone.current = key
      turnOn()
      return
    }
    setAsk({ ...addonQuestion(addon.names.map(addonInfo)), action: "Turn on", replace: false, turnOn: true })
  }, [missing, key, addonsDeclined, addonError, ask, auto])

  // biome-ignore lint/correctness/useExhaustiveDependencies: react to what changed, not to every render
  useEffect(() => {
    if (!req || declined || error) return
    // the add-ons are answered first, so a start builds them into the sandbox's image
    if (missing && !addonsDeclined && !addonError) return
    if (need.kind === "start") ensure(false)
    if (need.kind === "switch")
      setAsk({
        title: `Switch the sandbox to ${title(req.profile)}?`,
        text: `This lesson uses ${title(req.profile)}. Switching removes the current ${title(need.from)} sandbox and everything in it.`,
        action: "Switch",
        replace: true,
      })
    if (need.kind === "grow")
      setAsk({
        title: `This module uses ${req.nodes} nodes. Add ${need.add}?`,
        text: `Each node is a separate machine in your sandbox${s.sandbox.memory ? ` with up to ${s.sandbox.memory} MiB of memory` : ""}. What you have on the running nodes stays.`,
        action: `Add ${need.add}`,
        replace: false,
      })
    if (need.kind === "memory") setAsk(recreate(need.memory))
  }, [need.kind, key, declined, error, missing, addonsDeclined, addonError])

  /** the one line over the lesson: a failed start, a question put off, or where its add-ons are */
  const banner = (r: SandboxReq): { text: string; button?: string; onClick: () => void } | null => {
    const failed = failureFor(need, error, s.sandbox.message)
    if (failed && !(quiet && need.kind === "failed")) return { text: `The sandbox did not start: ${failed}`, button: "Try again", onClick: () => ensure(false) }
    if (declined && need.kind !== "ok" && need.kind !== "failed")
      return { text: pendingText(need, r, title), button: "Set up the sandbox", onClick: () => setDeclined(false) }
    if (quiet && (addon.kind === "failed" || addon.kind === "installing")) return null
    const line = addonBanner(addon, { declined: addonsDeclined, error: addonError }, (n) => addonInfo(n).title)
    return line && { ...line, onClick: turnOn }
  }
  const line = req && banner(req)

  return (
    <SandboxReqContext.Provider value={req}>
      <AlertDialog
        open={!!ask}
        onOpenChange={(open) => {
          // "Not now", Escape or a click outside; the action closes the dialog itself
          if (open) return
          if (ask?.turnOn) setAddonsDeclined(true)
          else setDeclined(true)
          setAsk(null)
        }}
      >
        <AlertDialogContent>
          <AlertDialogHeader>
            <AlertDialogTitle>{ask?.title}</AlertDialogTitle>
            <AlertDialogDescription>{ask?.text}</AlertDialogDescription>
          </AlertDialogHeader>
          {ask?.turnOn && (
            <div className="flex items-center gap-2">
              <Checkbox id="addons-auto" checked={auto} onCheckedChange={(v) => setAutoAddons(v === true)} />
              <Label htmlFor="addons-auto" className="cursor-pointer font-normal">
                Turn on what a course needs without asking
              </Label>
            </div>
          )}
          <AlertDialogFooter>
            <AlertDialogCancel>Not now</AlertDialogCancel>
            <AlertDialogAction
              className={ask?.replace ? "bg-destructive text-white hover:bg-destructive/90" : undefined}
              onClick={(e) => {
                // the dialog's own close would count as "Not now"
                e.preventDefault()
                const a = ask
                setAsk(null)
                if (a?.turnOn) turnOn()
                else ensure(!!a?.replace)
              }}
            >
              {ask?.action}
            </AlertDialogAction>
          </AlertDialogFooter>
        </AlertDialogContent>
      </AlertDialog>
      {line && (
        <div className="not-prose mb-6 flex flex-wrap items-center gap-x-3 gap-y-2 rounded-lg border border-dashed px-3 py-2.5 text-sm">
          <span className="min-w-0 flex-1 text-muted-foreground">{line.text}</span>
          {line.button && (
            <Button variant="outline" size="sm" onClick={line.onClick}>
              {line.button}
            </Button>
          )}
        </div>
      )}
      {children}
    </SandboxReqContext.Provider>
  )
}

function pendingText(need: Need, req: SandboxReq, title: (name: string) => string) {
  if (need.kind === "switch")
    return `This lesson uses ${title(req.profile)}, and the sandbox runs ${title(need.from)}. Tasks cannot be checked until it switches.`
  if (need.kind === "grow")
    return `This module uses ${req.nodes} nodes, and the sandbox has ${req.nodes - need.add}. Tasks on the other nodes cannot be checked yet.`
  if (need.kind === "memory") return `This module needs ${need.memory} MiB per node. Tasks may fail until the sandbox is recreated with more memory.`
  return "The sandbox is not running."
}
