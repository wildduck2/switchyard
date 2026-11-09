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
import type { SandboxReq } from "@switchyard/kit/protocol"
import { type AddonNeed, addonBanner, addonNeed, failureFor, type Need, needFor } from "./requirement"
import { type RunnerError, runner, useRunner } from "./runner-client"

/** the sandbox the page around a block needs: null = none, undefined = not inside a lesson or exam */
export const SandboxReqContext = createContext<SandboxReq | null | undefined>(undefined)

interface Ask {
  title: string
  text: string
  action: string
  replace: boolean
}

/**
 * Brings the sandbox in line with what a lesson or exam needs. It starts the sandbox when nothing
 * runs, and installs the lesson's add-ons when the sandbox lacks them, without asking: a start
 * builds them into the sandbox's image, a running sandbox gets them live. It asks only before
 * anything that removes the learner's work (another profile, more memory) or adds nodes, and the
 * add-ons go with that answer.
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
  const [ask, setAsk] = useState<Ask | null>(null)
  const [declined, setDeclined] = useState(false)
  const [error, setError] = useState<string | null>(null)
  /** the gate's own request for a running sandbox's add-ons failing, short of an install */
  const [addonError, setAddonError] = useState<string | null>(null)
  const inFlight = useRef(false)
  const key = req ? JSON.stringify(req) : ""
  const missing = addon.kind === "missing" ? addon.names.join(",") : ""
  const title = (name: string) => s.profiles.find((p) => p.name === name)?.title ?? name
  const addonTitle = (name: string) => s.profiles.flatMap((p) => p.addons).find((a) => a.name === name)?.title ?? name
  const recreate = (memory: number): Ask => ({
    title: "Recreate the sandbox with more memory?",
    text: `This module needs ${memory} MiB per node${s.sandbox.memory ? `, and the running sandbox has ${s.sandbox.memory} MiB` : ""}. Recreating removes everything in the sandbox.`,
    action: "Recreate",
    replace: true,
  })

  const ensure = (replace: boolean) => {
    if (!req || inFlight.current) return
    inFlight.current = true
    // a running sandbox that fits was asked for the add-ons alone
    const fail = need.kind === "ok" ? setAddonError : setError
    setError(null)
    setAddonError(null)
    runner
      .ensure(req, replace)
      .catch((e: RunnerError) => {
        if (e.code === "needs-recreate") setAsk(recreate(req.memory ?? 0))
        // another start got there first, and the switch is asked for once it reports its profile;
        // a failed install is the add-on's status, with its error, which the banner shows
        else if (e.code !== "profile-mismatch" && e.code !== "addon-failed") fail(e.message)
      })
      .finally(() => {
        inFlight.current = false
      })
  }

  // biome-ignore lint/correctness/useExhaustiveDependencies: a new requirement clears the last answers and errors
  useEffect(() => {
    setDeclined(false)
    setError(null)
    setAddonError(null)
  }, [key])

  // a start from elsewhere, such as "Try again" in the dock or on the sandbox page, answers this
  // gate's error too: once the sandbox fits, the error is an old one, and it would stop the next start
  useEffect(() => {
    if (need.kind === "ok") setError(null)
  }, [need.kind])

  // the same for add-ons another page or lesson got into the sandbox
  useEffect(() => {
    if (addon.kind === "ok") setAddonError(null)
  }, [addon.kind])

  // biome-ignore lint/correctness/useExhaustiveDependencies: react to what changed, not to every render
  useEffect(() => {
    if (!req || declined || error) return
    // a start carries the add-ons, and so does each answer below
    if (need.kind === "start") ensure(false)
    if (need.kind === "ok" && missing && !addonError) ensure(false)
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
  }, [need.kind, key, declined, error, missing, addonError])

  /** the one line over the lesson: a failed start, a question put off, or where its add-ons are */
  const banner = (r: SandboxReq): { text: string; button?: string; onClick: () => void } | null => {
    const failed = failureFor(need, error, s.sandbox.message)
    if (failed && !(quiet && need.kind === "failed")) return { text: `The sandbox did not start: ${failed}`, button: "Try again", onClick: () => ensure(false) }
    if (declined && need.kind !== "ok" && need.kind !== "failed")
      return { text: pendingText(need, r, title), button: "Set up the sandbox", onClick: () => setDeclined(false) }
    if (quiet && (addon.kind === "failed" || addon.kind === "installing")) return null
    const line = addonBanner(addon, addonError, addonTitle)
    return line && { ...line, onClick: () => ensure(false) }
  }
  const line = req && banner(req)

  return (
    <SandboxReqContext.Provider value={req}>
      <AlertDialog
        open={!!ask}
        onOpenChange={(open) => {
          // "Not now", Escape or a click outside; the action closes the dialog itself
          if (open) return
          setDeclined(true)
          setAsk(null)
        }}
      >
        <AlertDialogContent>
          <AlertDialogHeader>
            <AlertDialogTitle>{ask?.title}</AlertDialogTitle>
            <AlertDialogDescription>{ask?.text}</AlertDialogDescription>
          </AlertDialogHeader>
          <AlertDialogFooter>
            <AlertDialogCancel>Not now</AlertDialogCancel>
            <AlertDialogAction
              className={ask?.replace ? "bg-destructive text-white hover:bg-destructive/90" : undefined}
              onClick={(e) => {
                // the dialog's own close would count as "Not now"
                e.preventDefault()
                const a = ask
                setAsk(null)
                ensure(!!a?.replace)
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
