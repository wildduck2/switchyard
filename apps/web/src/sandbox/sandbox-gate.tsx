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
import { failureFor, type Need, needFor } from "./requirement"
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
 * Brings the sandbox in line with what a lesson or exam needs: starts it when nothing
 * runs, and asks before anything that removes the learner's work (another profile, more
 * memory) or adds nodes.
 *
 * `quiet` leaves a failed start to the page around the gate, which shows it with its stages and
 * log: the sandbox page. The banner then says only what nothing else there does, the gate's own
 * request failing and a question the learner put off.
 */
export function SandboxGate({ req, quiet = false, children }: { req: SandboxReq | null; quiet?: boolean; children?: ReactNode }) {
  // not the logs: the gate has nothing to do for a line of them
  const s = useRunner((x) => ({ status: x.status, sandbox: x.sandbox, profiles: x.profiles }))
  const need: Need = s.status === "connected" ? needFor(req, s.sandbox) : { kind: "ok" }
  const [ask, setAsk] = useState<Ask | null>(null)
  const [declined, setDeclined] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const inFlight = useRef(false)
  const key = req ? JSON.stringify(req) : ""
  const title = (name: string) => s.profiles.find((p) => p.name === name)?.title ?? name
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
      .ensure(req, replace)
      .catch((e: RunnerError) => {
        if (e.code === "needs-recreate") setAsk(recreate(req.memory ?? 0))
        // another start got there first; the switch is asked for once it reports its profile
        else if (e.code !== "profile-mismatch") setError(e.message)
      })
      .finally(() => {
        inFlight.current = false
      })
  }

  // biome-ignore lint/correctness/useExhaustiveDependencies: a new requirement clears the last answer and error
  useEffect(() => {
    setDeclined(false)
    setError(null)
  }, [key])

  // a start from elsewhere, such as "Try again" in the dock or on the sandbox page, answers this
  // gate's error too: once the sandbox fits, the error is an old one, and it would stop the next start
  useEffect(() => {
    if (need.kind === "ok") setError(null)
  }, [need.kind])

  // biome-ignore lint/correctness/useExhaustiveDependencies: react to what changed, not to every render
  useEffect(() => {
    if (!req || declined || error) return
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
  }, [need.kind, key, declined, error])

  const failed = failureFor(need, error, s.sandbox.message)
  const pending = declined && need.kind !== "ok" && need.kind !== "failed"
  const banner = (failed && !(quiet && need.kind === "failed")) || pending

  return (
    <SandboxReqContext.Provider value={req}>
      <AlertDialog
        open={!!ask}
        onOpenChange={(open) => {
          if (open) return
          setAsk(null)
          setDeclined(true)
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
              onClick={() => {
                const replace = !!ask?.replace
                setAsk(null)
                ensure(replace)
              }}
            >
              {ask?.action}
            </AlertDialogAction>
          </AlertDialogFooter>
        </AlertDialogContent>
      </AlertDialog>
      {banner && req && (
        <div className="not-prose mb-6 flex flex-wrap items-center gap-x-3 gap-y-2 rounded-lg border border-dashed px-3 py-2.5 text-sm">
          <span className="min-w-0 flex-1 text-muted-foreground">{failed ? `The sandbox did not start: ${failed}` : pendingText(need, req, title)}</span>
          <Button
            variant="outline"
            size="sm"
            onClick={() => {
              if (failed) ensure(false)
              else setDeclined(false)
            }}
          >
            {failed ? "Try again" : "Set up the sandbox"}
          </Button>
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
