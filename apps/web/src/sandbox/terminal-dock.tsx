import { AppWindowIcon, EraserIcon, ExternalLinkIcon, RotateCcwIcon, TerminalIcon, Trash2Icon, XIcon } from "lucide-react"
import { lazy, Suspense, useEffect, useRef, useState } from "react"

import { cn } from "@/lib/utils"
import { Button } from "@/ui/button"
import { Tooltip, TooltipContent, TooltipTrigger } from "@/ui/tooltip"
import { runner } from "@/sandbox/runner-client"
import { Confirm } from "@/blocks/confirm"
import type { ProfileInfo } from "@switchyard/kit/protocol"
import { useScrollable } from "@/lib/use-scrollable"
import { editorUrl } from "./editor"
import { ConnectSteps, CopyButton, StatusDot, useSandbox } from "./sandbox-status"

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

/**
 * The runner's log while a sandbox is being prepared, or after it failed to be.
 *
 * There is no terminal to show yet, and pulling the base image and building the nodes is the
 * slowest thing the runner does, so the output is the only thing that says what is taking the
 * time. It follows the tail unless the reader has scrolled up to look at something. On a failure
 * it stays, because that is when the output matters most and is worth sending to someone.
 */
function LogStream({ lines, message, failed = false }: { lines: string[]; message?: string; failed?: boolean }) {
  const box = useRef<HTMLDivElement>(null)
  const stick = useRef(true)
  useEffect(() => {
    const el = box.current
    if (el && stick.current && lines.length) el.scrollTop = el.scrollHeight
  }, [lines])
  return (
    <div className="flex min-h-0 flex-1 flex-col">
      <div className="flex shrink-0 items-center gap-2 border-b ps-3 pe-1.5 py-1 text-xs text-muted-foreground">
        <StatusDot tone={failed ? "bad" : "busy"} />
        <span className="truncate">{message || (failed ? "The sandbox failed to start" : "Preparing the sandbox")}</span>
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
        <pre className="font-mono text-[11px] leading-relaxed whitespace-pre-wrap break-all text-muted-foreground">
          {lines.length ? lines.join("\n") : "Waiting for the runner's first line…"}
        </pre>
      </div>
    </div>
  )
}

const TAB = "switchyard.terminal.node"

function readTab() {
  try {
    return Number(sessionStorage.getItem(TAB)) || 1
  } catch {
    return 1
  }
}

/** what Reset and Recreate do, in the active profile's terms */
function resetCopy(profile?: ProfileInfo) {
  const docker = profile?.name === "docker"
  const name = profile ? `the ${profile.title} sandbox` : "the sandbox"
  return {
    reset: {
      title: `Reset ${name}?`,
      text: docker
        ? "Removes every container, network and volume on every node and empties the lab folder. Pulled images stay, so nothing needs downloading again."
        : "Removes what you created on every node and empties the lab folder.",
    },
    recreate: {
      title: `Recreate ${name} from scratch?`,
      text: `Throws every node away${docker ? ", pulled images included," : ""} and starts new ones. Use it when something is badly broken.`,
    },
  }
}

function saveTab(n: number) {
  try {
    sessionStorage.setItem(TAB, String(n))
  } catch {
    /* private mode */
  }
}

const TAB_CLASS = "rounded px-2 py-0.5 text-xs text-muted-foreground transition-colors hover:text-foreground"
const TAB_ON = "bg-background text-foreground shadow-sm"

/**
 * Sandbox terminal with its toolbar: node tabs, status, reset, recreate, clear.
 *
 * A profile with an editor adds an Editor tab: VS Code from node 1 in a frame. The frame is
 * made on first use and then kept, hidden behind the terminal, so going back to it keeps the
 * open files, the cursor and rust-analyzer's work.
 *
 * `guide` draws the state and the connect steps in the dock's body while there is no
 * terminal to show. On a lesson page the dock is the only sandbox surface, so it does.
 * The sandbox page states all of it beside the dock already, so it passes `guide={false}`
 * and the body stays a single line.
 */
export function TerminalDock({ onClose, className, guide = true }: { onClose?: () => void; className?: string; guide?: boolean }) {
  const sb = useSandbox()
  const [epoch, setEpoch] = useState(0)
  const [tab, setTab] = useState(readTab)
  const nodes = sb.state.sandbox.nodes.map((n) => n.n)
  const node = nodes.includes(tab) ? tab : 1
  const busy = sb.state.sandbox.phase === "resetting" || sb.state.sandbox.phase === "starting" || sb.state.sandbox.phase === "building"
  const failed = sb.state.sandbox.phase === "error"
  // called whichever branch renders; the box only takes focus while it actually overflows
  const guideLog = useScrollable<HTMLPreElement>("The runner's log", sb.state.logs)
  const reset = (mode: "soft" | "hard") => runner.reset(mode).catch(() => {})
  const copy = resetCopy(sb.profile)
  const [view, setView] = useState<"term" | "editor">("term")
  const [folder, setFolder] = useState<string>()
  const [opened, setOpened] = useState(false)
  const editor = sb.state.sandbox.editor
  const showEditor = view === "editor" && !!editor
  const pick = (n: number) => {
    setTab(n)
    saveTab(n)
    setView("term")
  }
  const showTheEditor = () => {
    setOpened(true)
    setView("editor")
  }

  // "Run" on a code block switches to the node it runs on
  useEffect(() => {
    const onRun = (e: Event) => {
      const n = (e as CustomEvent<{ node?: number }>).detail?.node ?? 1
      setTab(n)
      saveTab(n)
      setView("term")
    }
    window.addEventListener("switchyard:terminal", onRun)
    return () => window.removeEventListener("switchyard:terminal", onRun)
  }, [])

  // "Open in the editor" on a task shows the editor on the task's project
  useEffect(() => {
    const onEditor = (e: Event) => {
      const f = (e as CustomEvent<{ folder?: string }>).detail?.folder
      if (f) setFolder(f)
      setOpened(true)
      setView("editor")
    }
    window.addEventListener("switchyard:editor", onEditor)
    return () => window.removeEventListener("switchyard:editor", onEditor)
  }, [])

  return (
    <section className={cn("flex h-full min-h-0 flex-col bg-card", className)} aria-label="Sandbox terminal">
      <header className="flex h-11 shrink-0 items-center gap-2 border-b ps-3 pe-1.5">
        <TerminalIcon className="size-4 text-muted-foreground" />
        <span className="text-sm font-semibold">Sandbox</span>
        {nodes.length > 1 || editor ? (
          <div role="tablist" aria-label={editor ? "Terminal and editor" : "Nodes"} className="flex items-center gap-0.5 rounded-md bg-muted/60 p-0.5">
            {nodes.length > 1 ? (
              nodes.map((n) => (
                <button
                  key={n}
                  type="button"
                  role="tab"
                  aria-selected={!showEditor && n === node}
                  onClick={() => pick(n)}
                  className={cn(TAB_CLASS, "font-mono", !showEditor && n === node && TAB_ON)}
                >
                  node{n}
                </button>
              ))
            ) : (
              <button type="button" role="tab" aria-selected={!showEditor} onClick={() => pick(node)} className={cn(TAB_CLASS, !showEditor && TAB_ON)}>
                Terminal
              </button>
            )}
            {editor && (
              <button type="button" role="tab" aria-selected={showEditor} onClick={showTheEditor} className={cn(TAB_CLASS, showEditor && TAB_ON)}>
                Editor
              </button>
            )}
          </div>
        ) : null}
        {/* the sandbox page states the label beside the dock, so there the dot alone carries it */}
        <span className="inline-flex min-w-0 items-center gap-1.5 text-xs text-muted-foreground">
          <StatusDot tone={sb.tone} />
          {guide && <span className="truncate">{sb.label}</span>}
        </span>
        <div className="ms-auto flex items-center">
          <Confirm title={copy.reset.title} description={copy.reset.text} action="Reset" onConfirm={() => reset("soft")}>
            <Button variant="ghost" size="sm" className="h-7 gap-1.5 px-2 text-xs text-muted-foreground" disabled={!sb.ready}>
              <RotateCcwIcon className="size-3.5" />
              Reset
            </Button>
          </Confirm>
          <Confirm title={copy.recreate.title} description={copy.recreate.text} action="Recreate" destructive onConfirm={() => reset("hard")}>
            <span>
              <IconAction label="Recreate from scratch" disabled={sb.state.status !== "connected" || busy}>
                <Trash2Icon className="size-3.5" />
              </IconAction>
            </span>
          </Confirm>
          {showEditor ? (
            <IconAction label="Open the editor in a new tab" onClick={() => editor && window.open(editorUrl(editor, folder), "_blank", "noopener")}>
              <AppWindowIcon className="size-3.5" />
            </IconAction>
          ) : (
            <IconAction
              label="Clear the screen"
              onClick={() => {
                runner.clearBuffer(node)
                setEpoch((e) => e + 1)
              }}
            >
              <EraserIcon className="size-3.5" />
            </IconAction>
          )}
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
      {sb.ready ? (
        <div className="relative min-h-0 flex-1">
          <div className={cn("absolute inset-0", showEditor && "invisible")}>
            <Suspense fallback={<div className="h-full bg-card" />}>
              <Terminal key={`${node}:${epoch}`} node={node} />
            </Suspense>
          </div>
          {editor && opened && (
            <iframe
              title="VS Code"
              src={editorUrl(editor, folder)}
              allow="clipboard-read; clipboard-write; local-network-access"
              className={cn("absolute inset-0 size-full border-0 bg-background", !showEditor && "invisible")}
            />
          )}
        </div>
      ) : sb.state.status === "connected" && (busy || failed) ? (
        <LogStream lines={sb.state.logs} message={failed ? sb.detail : sb.state.sandbox.message} failed={failed} />
      ) : guide ? (
        <div className="flex min-h-0 flex-1 flex-col gap-4 overflow-auto p-4">
          <div>
            <p className="font-medium">{sb.label}</p>
            <p className="text-sm text-muted-foreground">{sb.detail}</p>
          </div>
          {sb.state.logs.length > 0 && sb.state.status === "connected" && (
            <pre
              {...guideLog}
              className="max-h-40 overflow-auto rounded-md bg-muted/60 p-2 font-mono text-[11px] leading-relaxed text-muted-foreground focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-inset focus-visible:outline-none"
            >
              {sb.state.logs.slice(-12).join("\n")}
            </pre>
          )}
          {sb.state.status !== "connected" && <ConnectSteps compact />}
        </div>
      ) : (
        <div className="flex min-h-0 flex-1 items-center justify-center p-4">
          <p className="text-sm text-muted-foreground">The terminal opens here once the sandbox is running.</p>
        </div>
      )}
    </section>
  )
}
