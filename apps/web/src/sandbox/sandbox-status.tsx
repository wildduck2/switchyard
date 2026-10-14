import { CheckIcon, CopyIcon, PlugZapIcon } from "lucide-react"
import { useState } from "react"

import { cn } from "@/lib/utils"
import { Button } from "@/ui/button"
import { Input } from "@/ui/input"
import type { ProfileInfo } from "@switchyard/kit/protocol"
import { type RunnerState, runner, useRunner } from "@/sandbox/runner-client"
import { nodeReadyIn, sandboxReady } from "@/sandbox/runner-state"
import { fieldPairing, pastedPairing, runnerAnswers, shownHost } from "@/sandbox/runner-url"

export type Tone = "ok" | "busy" | "off" | "bad"

/** the running sandbox's profile, from what the runner offers */
const activeProfile = (s: RunnerState): ProfileInfo | undefined => s.profiles.find((p) => p.name === s.sandbox.profile)

/** `word` is the state alone, for a badge beside a heading that already names the sandbox */
export function describe(s: RunnerState): { tone: Tone; word: string; label: string; detail: string } {
  if (s.status === "unpaired")
    return { tone: "off", word: "Not set up", label: "Sandbox not set up", detail: "Start the runner on your machine and pair this browser." }
  if (s.status === "denied") return { tone: "bad", word: "Refused", label: "Pairing refused", detail: s.deniedReason ?? "The runner rejected this browser." }
  if (s.status === "blocked")
    return {
      tone: "bad",
      word: "Blocked",
      label: "Runner blocked",
      detail: `This page is on https, so the browser will not let it reach the runner at ${s.url}. Start the runner with --tls-cert and --tls-key and open the pair link it prints, or bring it to this machine with an SSH tunnel.`,
    }
  if (s.status === "offline")
    return { tone: "off", word: "Offline", label: "Runner not reachable", detail: `Nothing answers on ${shownHost(s.url)}. Is the runner running?` }
  if (s.status === "connecting") return { tone: "busy", word: "Connecting", label: "Connecting", detail: `Looking for the runner on ${shownHost(s.url)}` }
  const { nodes } = s.sandbox
  switch (s.sandbox.phase) {
    case "ready": {
      const parts = [activeProfile(s)?.title ?? s.sandbox.profile, `${nodes.length} node${nodes.length === 1 ? "" : "s"}`, nodes[0]?.engine]
      return { tone: "ok", word: "Ready", label: "Sandbox ready", detail: parts.filter(Boolean).join(" · ") }
    }
    case "error":
      return { tone: "bad", word: "Failed", label: "Sandbox failed", detail: s.sandbox.message ?? "The sandbox could not start." }
    case "stopped":
      return { tone: "off", word: "Stopped", label: "No sandbox running", detail: "A sandbox starts when a lesson needs one." }
    default: {
      const resetting = s.sandbox.phase === "resetting"
      return { tone: "busy", word: resetting ? "Resetting" : "Starting", label: resetting ? "Resetting" : "Starting sandbox", detail: s.sandbox.message ?? "" }
    }
  }
}

export function StatusDot({ tone, className }: { tone: Tone; className?: string }) {
  return (
    <span className={cn("relative inline-flex size-2 shrink-0", className)}>
      {tone === "busy" && <span className="absolute inline-flex size-full animate-ping rounded-full bg-warning opacity-70" />}
      <span
        className={cn(
          "relative inline-flex size-2 rounded-full",
          tone === "ok" && "bg-success",
          tone === "busy" && "bg-warning",
          tone === "off" && "bg-muted-foreground/50",
          tone === "bad" && "bg-destructive",
        )}
      />
    </span>
  )
}

/**
 * The runner's state in full but for its logs, with `describe`'s summary of it: for the views of
 * the whole sandbox. What prints the logs reads them itself, with useRunnerLogs, so that a line
 * of log renders only that.
 */
export function useSandboxState() {
  return useRunner((s) => ({
    ...describe(s),
    ready: sandboxReady(s),
    profile: activeProfile(s),
    status: s.status,
    url: s.url,
    paired: s.paired,
    version: s.version,
    profiles: s.profiles,
    sandbox: s.sandbox,
  }))
}

/** the runner's log, for what prints it */
export const useRunnerLogs = () => useRunner((s) => s.logs)

/** the sandbox's state in a word, a colour and a line, and whether it is up; none of it moves with the logs */
export function useSandboxStatus() {
  return useRunner((s) => ({ ...describe(s), status: s.status, ready: sandboxReady(s) }))
}

/** whether the sandbox is up, and node `node` in it when one is named */
export function useSandboxReady(node?: number) {
  return useRunner((s) => (node === undefined ? sandboxReady(s) : nodeReadyIn(s, node)))
}

export function CopyButton({ text, className, label = "Copy" }: { text: string; className?: string; label?: string }) {
  const [done, setDone] = useState(false)
  return (
    <Button
      variant="ghost"
      size="icon-sm"
      className={cn("size-7 text-muted-foreground", className)}
      aria-label={label}
      onClick={() => {
        navigator.clipboard?.writeText(text).then(() => {
          setDone(true)
          setTimeout(() => setDone(false), 1200)
        })
      }}
    >
      {done ? <CheckIcon className="size-3.5" /> : <CopyIcon className="size-3.5" />}
    </Button>
  )
}

/** the one-line command that starts the runner, with its copy button */
export function RunnerCommand() {
  const origin = typeof window !== "undefined" ? window.location.origin : ""
  const local = /^https?:\/\/(localhost|127\.0\.0\.1)/.test(origin)
  return <CommandLine text={local ? "bunx switchyard-runner" : `bunx switchyard-runner --origin ${origin}`} />
}

/** the runner command for Docker on another machine, folded away under the one for this machine */
export function RemoteRunnerCommand() {
  const origin = typeof window !== "undefined" ? window.location.origin : ""
  return (
    <details className="text-sm text-muted-foreground">
      <summary className="w-fit cursor-pointer hover:text-foreground">Docker on another machine?</summary>
      <div className="mt-2 flex flex-col gap-2">
        <p className="leading-6">
          Start the runner there with this, then open the pair link it prints in this browser.
          {origin.startsWith("https:") && " This page is on https, so that runner needs TLS too: add --tls-cert and --tls-key."}
        </p>
        <CommandLine text={`bunx switchyard-runner --host 0.0.0.0 --origin ${origin}`} />
      </div>
    </details>
  )
}

/** the field for the pairing code, or the whole pair link */
export function PairForm() {
  const url = useRunner((x) => x.url)
  const [code, setCode] = useState("")
  const pairing = pastedPairing(code, url)
  return (
    <form
      className="flex gap-2"
      onSubmit={(e) => {
        e.preventDefault()
        setCode("")
        // a code alone may be for the runner beside the course on the machine that served this page
        void fieldPairing(code, url, window.location.origin, runnerAnswers).then((p) => p && runner.offer(p))
      }}
    >
      <Input
        value={code}
        onChange={(e) => setCode(e.currentTarget.value)}
        placeholder="Pairing code or link"
        className="h-9 font-mono"
        aria-label="Pairing code or pair link"
      />
      <Button type="submit" disabled={!pairing}>
        <PlugZapIcon />
        Pair
      </Button>
    </form>
  )
}

/** the one-line runner command and the pairing code field */
export function ConnectSteps({ compact = false }: { compact?: boolean }) {
  return (
    <ol className={cn("flex flex-col gap-4 text-sm", compact && "gap-3")}>
      <li className="flex gap-3">
        <Step n={1} />
        <div className="flex min-w-0 flex-1 flex-col gap-2">
          <p className="leading-6">Have Docker running on your machine, then start the runner. It downloads on first use and needs Bun 1.3 or newer.</p>
          <RunnerCommand />
        </div>
      </li>
      <li className="flex gap-3">
        <Step n={2} />
        <div className="flex min-w-0 flex-1 flex-col gap-2">
          <p className="leading-6">Open the pair link it prints, or paste the pairing code here.</p>
          <PairForm />
        </div>
      </li>
    </ol>
  )
}

function Step({ n }: { n: number }) {
  return <span className="flex size-6 shrink-0 items-center justify-center rounded-full border bg-background text-xs font-semibold tabular-nums">{n}</span>
}

function CommandLine({ text }: { text: string }) {
  return (
    // each line of the command is as tall as the copy button, so one line sits level with it and a
    // command that wraps keeps the $ and the button on its first line
    <div className="flex items-start gap-2 rounded-md border bg-muted/50 py-1 ps-3 pe-1 font-mono text-[13px] leading-7">
      <span aria-hidden className="select-none text-muted-foreground">
        $
      </span>
      <span className="min-w-0 flex-1 break-all">{text}</span>
      <CopyButton text={text} label="Copy the command" />
    </div>
  )
}
