import { CheckIcon, CopyIcon, PlugZapIcon } from "lucide-react"
import { useState } from "react"

import { cn } from "@/lib/utils"
import { Button } from "@/ui/button"
import { Input } from "@/ui/input"
import { DEFAULT_RUNNER_PORT, type ProfileInfo } from "@switchyard/kit/protocol"
import { type RunnerState, runner, useRunner } from "@/sandbox/runner-client"

type Tone = "ok" | "busy" | "off" | "bad"

/** the running sandbox's profile, from what the runner offers */
const activeProfile = (s: RunnerState): ProfileInfo | undefined => s.profiles.find((p) => p.name === s.sandbox.profile)

export function describe(s: RunnerState): { tone: Tone; label: string; detail: string } {
  if (s.status === "unpaired") return { tone: "off", label: "Sandbox not set up", detail: "Start the runner on your machine and pair this browser." }
  if (s.status === "denied") return { tone: "bad", label: "Pairing refused", detail: s.deniedReason ?? "The runner rejected this browser." }
  if (s.status === "offline") return { tone: "off", label: "Runner not reachable", detail: `Nothing answers on 127.0.0.1:${s.port}. Is the runner running?` }
  if (s.status === "connecting") return { tone: "busy", label: "Connecting", detail: `Looking for the runner on 127.0.0.1:${s.port}` }
  const { nodes } = s.sandbox
  switch (s.sandbox.phase) {
    case "ready": {
      const parts = [activeProfile(s)?.title ?? s.sandbox.profile, `${nodes.length} node${nodes.length === 1 ? "" : "s"}`, nodes[0]?.engine]
      return { tone: "ok", label: "Sandbox ready", detail: parts.filter(Boolean).join(" · ") }
    }
    case "error":
      return { tone: "bad", label: "Sandbox failed", detail: s.sandbox.message ?? "The sandbox could not start." }
    case "stopped":
      return { tone: "off", label: "No sandbox running", detail: "A sandbox starts when a lesson needs one." }
    default:
      return { tone: "busy", label: s.sandbox.phase === "resetting" ? "Resetting" : "Starting sandbox", detail: s.sandbox.message ?? "" }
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

export function useSandbox() {
  const s = useRunner((x) => x)
  return { ...describe(s), state: s, profile: activeProfile(s), ready: s.status === "connected" && s.sandbox.phase === "ready" }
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

/** the one-line runner command and the pairing code field */
export function ConnectSteps({ compact = false }: { compact?: boolean }) {
  const s = useRunner((x) => x)
  const [code, setCode] = useState("")
  const origin = typeof window !== "undefined" ? window.location.origin : ""
  const local = /^https?:\/\/(localhost|127\.0\.0\.1)/.test(origin)
  const cmd = local ? "bunx switchyard-runner" : `bunx switchyard-runner --origin ${origin}`
  return (
    <ol className={cn("flex flex-col gap-4 text-sm", compact && "gap-3")}>
      <li className="flex gap-3">
        <Step n={1} />
        <div className="flex min-w-0 flex-1 flex-col gap-2">
          <p className="leading-6">Have Docker running on your machine, then start the runner. It downloads on first use and needs Bun 1.3 or newer.</p>
          <CommandLine text={cmd} />
        </div>
      </li>
      <li className="flex gap-3">
        <Step n={2} />
        <div className="flex min-w-0 flex-1 flex-col gap-2">
          <p className="leading-6">Open the pair link it prints, or paste the pairing code here.</p>
          <form
            className="flex gap-2"
            onSubmit={(e) => {
              e.preventDefault()
              if (code.trim()) runner.pair(code.trim(), s.port || DEFAULT_RUNNER_PORT)
              setCode("")
            }}
          >
            <Input
              value={code}
              onChange={(e) => setCode(e.currentTarget.value)}
              placeholder="Pairing code"
              className="h-9 font-mono"
              aria-label="Pairing code"
            />
            <Button type="submit" disabled={!code.trim()}>
              <PlugZapIcon />
              Pair
            </Button>
          </form>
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
