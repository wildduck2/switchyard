import { EraserIcon, ExternalLinkIcon, RotateCcwIcon, TerminalIcon, Trash2Icon, XIcon } from "lucide-react"
import { lazy, Suspense, useState } from "react"

import { cn } from "@/lib/utils"
import { Button } from "@/ui/button"
import { Tooltip, TooltipContent, TooltipTrigger } from "@/ui/tooltip"
import { runner } from "@/sandbox/runner-client"
import { Confirm } from "@/blocks/confirm"
import { ConnectSteps, StatusDot, useSandbox } from "./sandbox-status"

const Terminal = lazy(() => import("./terminal").then((m) => ({ default: m.Terminal })))

function IconAction({ label, onClick, children, disabled }: { label: string; onClick?: () => void; children: React.ReactNode; disabled?: boolean }) {
  return (
    <Tooltip>
      <TooltipTrigger asChild>
        <Button variant="ghost" size="icon-sm" className="size-7 text-muted-foreground" onClick={onClick} disabled={disabled} aria-label={label}>
          {children}
        </Button>
      </TooltipTrigger>
      <TooltipContent>{label}</TooltipContent>
    </Tooltip>
  )
}

/** Sandbox terminal with its toolbar: status, reset, recreate, clear */
export function TerminalDock({ onClose, className }: { onClose?: () => void; className?: string }) {
  const sb = useSandbox()
  const [epoch, setEpoch] = useState(0)
  const busy = sb.state.sandbox.phase === "resetting" || sb.state.sandbox.phase === "starting" || sb.state.sandbox.phase === "building"
  const reset = (mode: "soft" | "hard") => runner.reset(mode).catch(() => {})

  return (
    <section className={cn("flex h-full min-h-0 flex-col bg-card", className)} aria-label="Sandbox terminal">
      <header className="flex h-11 shrink-0 items-center gap-2 border-b ps-3 pe-1.5">
        <TerminalIcon className="size-4 text-muted-foreground" />
        <span className="text-sm font-semibold">Sandbox</span>
        <span className="inline-flex min-w-0 items-center gap-1.5 text-xs text-muted-foreground">
          <StatusDot tone={sb.tone} />
          <span className="truncate">{sb.label}</span>
        </span>
        <div className="ms-auto flex items-center">
          <Confirm
            title="Reset the sandbox?"
            description="Removes every container, network and volume in the sandbox and empties /root/lab. Pulled images stay, so nothing needs downloading again."
            action="Reset"
            onConfirm={() => reset("soft")}
          >
            <Button variant="ghost" size="sm" className="h-7 gap-1.5 px-2 text-xs text-muted-foreground" disabled={!sb.ready}>
              <RotateCcwIcon className="size-3.5" />
              Reset
            </Button>
          </Confirm>
          <Confirm
            title="Recreate the sandbox from scratch?"
            description="Throws the whole sandbox away, including pulled images, and starts a new one. Use it when something is badly broken."
            action="Recreate"
            destructive
            onConfirm={() => reset("hard")}
          >
            <span>
              <IconAction label="Recreate from scratch" disabled={sb.state.status !== "connected" || busy}>
                <Trash2Icon className="size-3.5" />
              </IconAction>
            </span>
          </Confirm>
          <IconAction
            label="Clear the screen"
            onClick={() => {
              runner.clearBuffer()
              setEpoch((e) => e + 1)
            }}
          >
            <EraserIcon className="size-3.5" />
          </IconAction>
          <IconAction label="Open the sandbox page" onClick={() => (window.location.hash = "#/sandbox")}>
            <ExternalLinkIcon className="size-3.5" />
          </IconAction>
          {onClose && (
            <IconAction label="Hide the terminal" onClick={onClose}>
              <XIcon className="size-3.5" />
            </IconAction>
          )}
        </div>
      </header>
      {sb.ready || (sb.state.status === "connected" && busy) ? (
        <div className="relative min-h-0 flex-1">
          <Suspense fallback={<div className="h-full bg-card" />}>
            <Terminal key={epoch} />
          </Suspense>
          {busy && (
            <div className="absolute inset-0 flex items-center justify-center bg-card/80 text-sm backdrop-blur-[1px]">
              <span className="inline-flex items-center gap-2">
                <StatusDot tone="busy" />
                {sb.state.sandbox.message ?? sb.label}
              </span>
            </div>
          )}
        </div>
      ) : (
        <div className="flex min-h-0 flex-1 flex-col gap-4 overflow-auto p-4">
          <div>
            <p className="font-medium">{sb.label}</p>
            <p className="text-sm text-muted-foreground">{sb.detail}</p>
          </div>
          {sb.state.logs.length > 0 && sb.state.status === "connected" && (
            <pre className="max-h-40 overflow-auto rounded-md bg-muted/60 p-2 font-mono text-[11px] leading-relaxed text-muted-foreground">
              {sb.state.logs.slice(-12).join("\n")}
            </pre>
          )}
          {sb.state.status !== "connected" && <ConnectSteps compact />}
        </div>
      )}
    </section>
  )
}
