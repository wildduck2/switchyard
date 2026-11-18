import { EraserIcon, ExternalLinkIcon, RotateCcwIcon, TerminalIcon, Trash2Icon, XIcon } from "lucide-react"
import { lazy, Suspense, useEffect, useState } from "react"

import { cn } from "@/lib/utils"
import { Button } from "@/ui/button"
import { Tooltip, TooltipContent, TooltipTrigger } from "@/ui/tooltip"
import { runner } from "@/sandbox/runner-client"
import { Confirm } from "@/blocks/confirm"
import { StateBadge, StateIcon } from "@/blocks/state-badge"
import { type ProfileInfo, type SandboxReq, termId } from "@switchyard/kit/protocol"
import { useScrollable } from "@/lib/use-scrollable"
import { ConnectSteps, useRunnerLogs, useSandboxState } from "./sandbox-status"
import { saveNode, savedNode } from "./dock-node"
import { TAB_CLASS, TAB_ON } from "./dock-tabs"
import { editorStore, useEditor } from "./editor"
import { EditorFrame, EditorTabLink } from "./editor-frame"
import { dockView } from "./runner-state"
import { SetupProgress } from "./setup-progress"
import { lessonSandboxHref } from "./setup"
import { terminalFocus } from "./terminal-focus"

/**
 * The terminal and the editor sit on top of each other and cross-fade when one is picked, or when
 * Run takes the dock from the editor to the terminal it types into. The one behind is hidden, not
 * unmounted, and takes no clicks while it fades.
 */
const PANE = "absolute inset-0 transition-[opacity,visibility] duration-200 ease-out motion-reduce:transition-none"
const PANE_BEHIND = "pointer-events-none invisible opacity-0"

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

/** what Reset and Recreate do, in the active profile's terms: with Docker on, pulled images stay */
function resetCopy(profile: ProfileInfo | undefined, docker: boolean) {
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
      text: `Throws every node away${docker ? ", pulled images included," : ""} and starts new ones, with only the add-ons the last lesson used. Use it when something is badly broken.`,
    },
  }
}

/** the last lines of the runner's log while it has any: the one part of the dock's guide a line of log renders */
function RecentLog() {
  const lines = useRunnerLogs()
  // the box only takes focus while it actually overflows
  const scroll = useScrollable<HTMLPreElement>("The runner's log", lines)
  if (!lines.length) return null
  return (
    <pre
      {...scroll}
      className="max-h-40 overflow-auto rounded-md bg-muted/60 p-2 font-mono text-xs leading-relaxed text-muted-foreground focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-inset focus-visible:outline-none"
    >
      {lines.slice(-12).join("\n")}
    </pre>
  )
}

/**
 * Sandbox terminal with its toolbar: node tabs, status, reset, recreate, clear.
 *
 * A profile with a user, such as Linux's learner, opens the user's terminal, and root is `sudo`
 * away in it, as on a real machine.
 *
 * A profile with an editor adds an Editor tab: VS Code in node 1, in a frame made on first use and
 * then kept behind the terminals, so going back to it finds the open files as they were.
 *
 * `guide` draws the state and the connect steps in the dock's body while there is no
 * terminal to show. On a lesson page the dock is the only sandbox surface, so it does.
 * The sandbox page states all of it beside the dock already, so there it is `false`: the body
 * stays a single line, and the dock has no link to the page it is on.
 *
 * `req` is the sandbox of the lesson around the dock: "Open the sandbox page" carries it there, so
 * the page starts that sandbox and leads back to the lesson. When it names a shell, the dock shows
 * that shell's terminals, one per node.
 */
export function TerminalDock({
  onClose,
  className,
  guide = true,
  req,
}: {
  onClose?: () => void
  className?: string
  guide?: boolean
  req?: SandboxReq | null
}) {
  const sb = useSandboxState()
  const ed = useEditor()
  const view = dockView(sb)
  const editor = sb.sandbox.editor
  const showEditor = ed.shown && !!editor
  const [tab, setTab] = useState(() => savedNode())
  const nodes = sb.sandbox.nodes.map((n) => n.n)
  const node = nodes.includes(tab) ? tab : 1
  // the shell the lesson names has a terminal of its own; the profile's stays open behind it
  const shell = req?.shell
  const term = termId(node, shell)
  const busy = sb.sandbox.phase === "resetting" || sb.sandbox.phase === "starting" || sb.sandbox.phase === "building"
  const reset = (mode: "soft" | "hard") => runner.reset(mode).catch(() => {})
  const copy = resetCopy(sb.profile, !!sb.sandbox.addons?.some((a) => a.name === "docker"))
  // a terminal's tab, picked, takes the keyboard too: the learner types without a click into it first
  const pick = (n: number) => {
    setTab(n)
    saveNode(n)
    editorStore.hide()
    terminalFocus.ask(termId(n, shell))
  }

  // "Run" on a code block switches to the node it runs on, whose terminal it types into; Run itself
  // keeps the node and puts the editor behind, so a dock that opens for it starts there too
  useEffect(() => {
    const onRun = (e: Event) => {
      const d = (e as CustomEvent<{ node?: number }>).detail
      setTab(d?.node ?? 1)
    }
    window.addEventListener("switchyard:terminal", onRun)
    return () => window.removeEventListener("switchyard:terminal", onRun)
  }, [])

  return (
    <section className={cn("flex h-full min-h-0 flex-col bg-card", className)} aria-label="Sandbox terminal">
      <header className="@container flex h-11 shrink-0 items-center gap-2 border-b ps-3 pe-1.5">
        <TerminalIcon className="size-4 text-muted-foreground" />
        {/* beside the tabs only where the toolbar has room for it: the tabs and the badge say what this is */}
        <span className={cn("text-sm font-semibold", (nodes.length > 1 || editor) && "hidden @[32rem]:inline")}>Sandbox</span>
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
              <button type="button" role="tab" aria-selected={showEditor} onClick={() => editorStore.show()} className={cn(TAB_CLASS, showEditor && TAB_ON)}>
                Editor
              </button>
            )}
          </div>
        ) : null}
        {/* the sandbox page states the label beside the dock, so there the icon alone carries it */}
        {guide ? (
          <StateBadge tone={sb.tone} className="min-w-0">
            <span className="truncate">{sb.word}</span>
          </StateBadge>
        ) : (
          <StateIcon tone={sb.tone} />
        )}
        <div className="ms-auto flex shrink-0 items-center">
          <Confirm title={copy.reset.title} description={copy.reset.text} action="Reset" onConfirm={() => reset("soft")}>
            <span>
              <IconAction label="Reset" disabled={!sb.ready}>
                <RotateCcwIcon className="size-3.5" />
              </IconAction>
            </span>
          </Confirm>
          <Confirm title={copy.recreate.title} description={copy.recreate.text} action="Recreate" destructive onConfirm={() => reset("hard")}>
            <span>
              <IconAction label="Recreate from scratch" disabled={sb.status !== "connected" || busy}>
                <Trash2Icon className="size-3.5" />
              </IconAction>
            </span>
          </Confirm>
          {showEditor && editor ? (
            <EditorTabLink base={sb.url} editor={editor} folder={ed.folder} file={ed.file} />
          ) : (
            <IconAction label="Clear the screen" onClick={() => runner.clearBuffer(term)}>
              <EraserIcon className="size-3.5" />
            </IconAction>
          )}
          {guide && (
            <IconAction label="Open the sandbox page" onClick={() => (window.location.hash = lessonSandboxHref(req, window.location.hash.split("?")[0]))}>
              <ExternalLinkIcon className="size-3.5" />
            </IconAction>
          )}
          {onClose && (
            <IconAction label="Hide the terminal" onClick={onClose}>
              <XIcon className="size-3.5" />
            </IconAction>
          )}
        </div>
      </header>
      {view === "work" ? (
        <div className="relative min-h-0 flex-1">
          <div className={cn(PANE, showEditor && PANE_BEHIND)}>
            <Suspense fallback={<div className="h-full bg-card" />}>
              <Terminal key={term} term={term} shown={!showEditor} />
            </Suspense>
          </div>
          {/* invisible, not unmounted, when a terminal shows: VS Code keeps its files and its language servers' state */}
          {editor && ed.opened && (
            <div className={cn(PANE, !showEditor && PANE_BEHIND)}>
              <EditorFrame base={sb.url} editor={editor} folder={ed.folder} file={ed.file} />
            </div>
          )}
        </div>
      ) : view === "progress" ? (
        <SetupProgress />
      ) : guide ? (
        <div className="flex min-h-0 flex-1 flex-col gap-4 overflow-auto p-4">
          <div>
            <p className="font-medium">{sb.label}</p>
            <p className="text-sm text-muted-foreground">{sb.detail}</p>
          </div>
          {sb.status === "connected" && <RecentLog />}
          {sb.status !== "connected" && <ConnectSteps compact />}
        </div>
      ) : (
        <div className="flex min-h-0 flex-1 items-center justify-center p-4">
          <p className="text-sm text-muted-foreground">The terminal opens here once the sandbox is running.</p>
        </div>
      )}
    </section>
  )
}
