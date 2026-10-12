import { RotateCcwIcon } from "lucide-react"
import { useEffect, useRef, useState } from "react"

import { StateBadge } from "@/blocks/state-badge"
import { useNow } from "@/lib/time"
import { Button } from "@/ui/button"
import { runner, useRunner } from "./runner-client"
import { CopyButton, useRunnerLogs } from "./sandbox-status"
import { SetupStages } from "./setup-steps"

/**
 * The runner's log while a sandbox is being prepared, or after it failed to be.
 *
 * There is no terminal to show yet, and pulling the base image and building the nodes is the
 * slowest thing the runner does, so the output is the only thing that says what is taking the
 * time. It follows the tail unless the reader has scrolled up to look at something. On a failure
 * it stays, because that is when the output matters most and is worth sending to someone.
 */
export function LogStream({ label, failed = false }: { label: string; failed?: boolean }) {
  const lines = useRunnerLogs()
  const box = useRef<HTMLDivElement>(null)
  const stick = useRef(true)
  useEffect(() => {
    const el = box.current
    if (el && stick.current && lines.length) el.scrollTop = el.scrollHeight
  }, [lines])
  return (
    <div className="flex min-h-0 flex-1 flex-col">
      <div className="flex shrink-0 items-center gap-2 border-b ps-3 pe-1.5 py-1 text-xs text-muted-foreground">
        <StateBadge tone={failed ? "bad" : "busy"}>{failed ? "Failed" : "Running"}</StateBadge>
        <span className="truncate">{label}</span>
        {lines.length > 0 && <CopyButton text={lines.join("\n")} label="Copy the log" className="ms-auto" />}
      </div>
      {/*
       * role="log" is the one made for this: it carries aria-live="polite" implicitly, so arriving
       * lines are announced without interrupting, and it marks the region as a running record
       * rather than a block of text. tabIndex makes it scrollable from the keyboard, which a
       * scrolling box holding no focusable element otherwise is not.
       */}
      <div
        ref={box}
        role="log"
        // biome-ignore lint/a11y/noNoninteractiveTabindex: a box that scrolls and holds nothing focusable is unreachable by keyboard without it
        tabIndex={0}
        aria-label="The runner's output"
        onScroll={() => {
          const el = box.current
          if (el) stick.current = el.scrollHeight - el.scrollTop - el.clientHeight < 24
        }}
        className="min-h-0 flex-1 overflow-auto p-3 outline-none focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-inset"
      >
        <pre className="font-mono text-xs leading-relaxed whitespace-pre-wrap break-all text-muted-foreground">
          {lines.length ? lines.join("\n") : "Waiting for the runner's first line…"}
        </pre>
      </div>
    </div>
  )
}

/**
 * A start under way, or the last one if it failed: its stages with their times, then the runner's
 * log under them as the build prints it. A failure leads with its error and "Try again". A reset
 * has no stages of its own, so the log's header says what it does.
 */
export function SetupProgress() {
  const s = useRunner((x) => ({ phase: x.sandbox.phase, message: x.sandbox.message, setup: x.sandbox.setup }))
  const failed = s.phase === "error"
  // a soft reset keeps the last start's stages, all done, and they are not what happens now
  const stages = s.phase === "resetting" ? undefined : s.setup
  const now = useNow(!!stages?.some((x) => x.state === "active"))
  const [error, setError] = useState<string | null>(null)
  const again = () => {
    setError(null)
    runner.startAgain().catch((e: Error) => setError(e.message))
  }
  return (
    <div className="flex min-h-0 flex-1 flex-col">
      {failed && (
        <div role="alert" className="flex shrink-0 flex-wrap items-center gap-x-3 gap-y-2 border-b px-3 py-2.5 text-sm">
          <span className="min-w-0 flex-1 text-destructive">{error ?? s.message ?? "The sandbox could not start."}</span>
          <Button variant="outline" size="sm" onClick={again}>
            <RotateCcwIcon />
            Try again
          </Button>
        </div>
      )}
      {stages && <SetupStages steps={stages} now={now} className="shrink-0 border-b px-3 py-2.5" />}
      <LogStream label={stages || failed ? "Runner output" : (s.message ?? "Preparing the sandbox")} failed={failed} />
    </div>
  )
}
