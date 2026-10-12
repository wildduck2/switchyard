import {
  ArrowLeftIcon,
  BoxIcon,
  CodeXmlIcon,
  ExternalLinkIcon,
  LaptopIcon,
  LayersIcon,
  LockKeyholeIcon,
  MemoryStickIcon,
  NetworkIcon,
  PlayIcon,
  PuzzleIcon,
  RotateCcwIcon,
  ServerIcon,
  ShieldCheckIcon,
  Trash2Icon,
  UnplugIcon,
} from "lucide-react"
import { useState } from "react"
import { profiles as described } from "virtual:courses"

import { parse } from "@/app/router"
import { getCourse } from "@/content"
import { Button } from "@/ui/button"
import { Tooltip, TooltipContent, TooltipTrigger } from "@/ui/tooltip"
import type { SandboxReq } from "@switchyard/kit/protocol"
import { type RunnerError, runner } from "@/sandbox/runner-client"
import { Confirm } from "@/blocks/confirm"
import { StateBadge } from "@/blocks/state-badge"
import { editorUrl, openEditor } from "@/sandbox/editor"
import { AddonsPanel, MACHINE } from "@/sandbox/addons-panel"
import { NodesTable, type Spec, SpecGrid } from "@/sandbox/machine-specs"
import { SandboxGate } from "@/sandbox/sandbox-gate"
import { PairForm, RunnerCommand, useRunnerLogs, useSandboxState } from "@/sandbox/sandbox-status"
import { backHref, sandboxReqFromQuery, setupView } from "@/sandbox/setup"
import { SetupProgress } from "@/sandbox/setup-progress"
import { SetupItem } from "@/sandbox/setup-steps"

/** 8080,8081,…,8089,9090 → "8080-8089, 9090" */
function portRanges(ports: number[]) {
  const sorted = [...ports].sort((a, b) => a - b)
  const out: string[] = []
  for (let i = 0; i < sorted.length; i++) {
    let j = i
    while (j + 1 < sorted.length && sorted[j + 1] === sorted[j] + 1) j++
    out.push(j > i ? `${sorted[i]}-${sorted[j]}` : String(sorted[i]))
    i = j
  }
  return out.join(", ")
}

const FACTS = [
  {
    icon: LaptopIcon,
    title: "Runs on your machine",
    text: "The runner is a small Bun program. It starts sandboxes with your Docker and talks to this page, nothing else.",
  },
  {
    icon: LayersIcon,
    title: "Apart from your own work",
    text: "Every node is a container with its own filesystem and network. Nothing you do there touches your files or your containers.",
  },
  { icon: RotateCcwIcon, title: "Clean after every session", text: "Reset empties the sandbox. Stopping the runner removes it entirely." },
  { icon: LockKeyholeIcon, title: "Local and paired", text: "It listens on 127.0.0.1 only and answers pages that know the pairing code it prints." },
]

/** the runner's whole log, folded away: it reads the log itself, so a line of it renders only this */
function RunnerLog() {
  const lines = useRunnerLogs()
  if (!lines.length) return null
  return (
    <details className="text-sm">
      <summary className="cursor-pointer text-muted-foreground">Runner log</summary>
      {/* the scroll lives on the section, not the pre: without something focusable there
          is no way to read past the visible 48 lines with a keyboard */}
      <section
        // biome-ignore lint/a11y/noNoninteractiveTabindex: see above — this is the scroll container
        tabIndex={0}
        aria-label="The runner's log"
        className="mt-2 max-h-48 overflow-auto rounded-md bg-muted/60 outline-none focus-visible:ring-2 focus-visible:ring-ring"
      >
        <pre className="p-2 font-mono text-xs leading-relaxed text-muted-foreground">{lines.join("\n")}</pre>
      </section>
    </details>
  )
}

/** the way back to the lesson or the exam the learner came from, by its title */
function BackLink({ href }: { href: string }) {
  const { route } = parse(href, "")
  const module = route.page === "lesson" || route.page === "exam" ? getCourse(route.course)?.modules.find((m) => m.id === route.module) : undefined
  const title =
    route.page === "lesson" ? module?.lessons.find((l) => l.id === route.lesson)?.title : route.page === "exam" && module ? `${module.title} exam` : undefined
  return (
    <a
      href={href}
      aria-label={`Back to ${title ?? "the lesson"}`}
      className="inline-flex w-fit items-center gap-1.5 text-sm text-muted-foreground transition-colors hover:text-foreground"
    >
      <ArrowLeftIcon className="size-4" />
      {title ?? "Back to the lesson"}
    </a>
  )
}

/** the three steps to a running sandbox: each folds to a line once it is done */
function Steps({ req }: { req: SandboxReq | null }) {
  const sb = useSandboxState()
  const v = setupView(sb)
  // a profile this runner does not have never starts, and the gate's banner says why
  const wanted = req ? sb.profiles.find((p) => p.name === req.profile)?.title : undefined
  return (
    <ol className="ms-4 border-s">
      <SetupItem
        n={1}
        state={v.runner}
        title="Start the runner"
        summary={sb.version ? `Runner ${sb.version} on 127.0.0.1:${sb.port}` : `The runner answers on 127.0.0.1:${sb.port}`}
      >
        <p className="text-sm leading-6 text-muted-foreground">
          Have Docker running on your machine, then start the runner. It downloads on first use and needs Bun 1.3 or newer.
        </p>
        <RunnerCommand />
        {/* paired already, so the runner is what is missing; it says so through every retry, connecting or offline */}
        {sb.paired && (
          <p className="text-sm leading-6 text-muted-foreground">
            Nothing answers on 127.0.0.1:{sb.port} yet. This page connects by itself once the runner is up.
          </p>
        )}
      </SetupItem>
      <SetupItem
        n={2}
        state={v.pair}
        title="Pair this browser"
        summary={
          <>
            This browser is paired with the runner.{" "}
            <button type="button" onClick={() => runner.unpair()} className="font-medium underline underline-offset-4 hover:text-foreground">
              Forget the pairing
            </button>
          </>
        }
      >
        <p className="text-sm leading-6 text-muted-foreground">
          Open the pair link the runner prints, in this tab or a new one, or paste its pairing code here.
        </p>
        {sb.status === "denied" && <p className="text-sm text-destructive">{sb.detail}</p>}
        <PairForm />
      </SetupItem>
      <SetupItem n={3} state={v.sandbox} title="Start the sandbox" summary={sb.detail}>
        {sb.sandbox.phase === "stopped" ? (
          wanted ? (
            <p className="text-sm leading-6 text-muted-foreground">Starting the {wanted} sandbox…</p>
          ) : (
            <StartMachine />
          )
        ) : (
          <div className="flex h-[420px] flex-col overflow-hidden rounded-xl border bg-card">
            <SetupProgress />
          </div>
        )}
      </SetupItem>
    </ol>
  )
}

/** with no lesson's sandbox on its way, a start of the machine, with the add-ons switched on below */
function StartMachine() {
  const sb = useSandboxState()
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const title = sb.profiles.find((p) => p.name === MACHINE)?.title ?? MACHINE
  const start = () => {
    setBusy(true)
    setError(null)
    runner
      .ensure({ profile: MACHINE, nodes: 1 })
      .catch((e: RunnerError) => setError(e.message))
      .finally(() => setBusy(false))
  }
  return (
    <div className="flex flex-col gap-3">
      <p className="text-sm leading-6 text-muted-foreground">
        No sandbox runs yet. A lesson starts the one it needs, or start the {title} machine now, with the add-ons switched on below.
      </p>
      <Button variant="outline" size="sm" className="w-fit" loading={busy} icon={<PlayIcon />} onClick={start}>
        Start
      </Button>
      {error && <p className="text-sm text-destructive">{error}</p>}
    </div>
  )
}

/** the running sandbox: what it is, its nodes, ports and editor, and what can be done to it */
function Machine() {
  const sb = useSandboxState()
  // a reset that fails is otherwise silent: the sandbox is not reset and the button looks like it
  // worked, so the message goes next to the button that was pressed
  const [resetError, setResetError] = useState<string | null>(null)
  const doReset = (mode: "soft" | "hard") =>
    runner.reset(mode).then(
      () => setResetError(null),
      (e: Error) => setResetError(e.message),
    )
  const { nodes, editor } = sb.sandbox
  const description = described.find((d) => d.name === sb.sandbox.profile)?.description
  const on = (sb.sandbox.addons ?? []).filter((a) => a.state === "ready")
  const addonTitle = (name: string) => sb.profile?.addons.find((a) => a.name === name)?.title ?? name
  const busy = sb.sandbox.phase === "resetting" || sb.sandbox.phase === "starting" || sb.sandbox.phase === "building"
  const specs: Spec[] = [
    {
      icon: ServerIcon,
      label: "Runner",
      value: (
        <>
          {sb.version} <span className="font-normal text-muted-foreground">on 127.0.0.1:{sb.port}</span>
        </>
      ),
      tint: "bg-sky-500/10 text-sky-600 dark:text-sky-400",
    },
    ...(sb.profile ? [{ icon: BoxIcon, label: "Profile", value: sb.profile.title, tint: "bg-violet-500/10 text-violet-600 dark:text-violet-400" }] : []),
    ...(sb.profile?.addons.length
      ? [
          {
            icon: PuzzleIcon,
            label: "Add-ons",
            value: on.length ? (
              on.map((a) => [addonTitle(a.name), a.version].filter(Boolean).join(" ")).join(", ")
            ) : (
              <span className="font-normal text-muted-foreground">None on</span>
            ),
            tint: "bg-amber-500/10 text-amber-600 dark:text-amber-400",
          },
        ]
      : []),
    ...(sb.sandbox.memory
      ? [
          {
            icon: MemoryStickIcon,
            label: "Memory",
            value: (
              <>
                {sb.sandbox.memory} MiB <span className="font-normal text-muted-foreground">per node</span>
              </>
            ),
            tint: "bg-emerald-500/10 text-emerald-600 dark:text-emerald-400",
          },
        ]
      : []),
    {
      icon: NetworkIcon,
      label: "Ports on localhost",
      value: sb.sandbox.ports.length ? (
        <span className="font-mono text-[13px]">{portRanges(sb.sandbox.ports)}</span>
      ) : (
        <span className="font-normal text-muted-foreground">None published</span>
      ),
      tint: "bg-rose-500/10 text-rose-600 dark:text-rose-400",
    },
    ...(editor
      ? [
          {
            icon: CodeXmlIcon,
            label: "Editor",
            value: (
              <>
                VS Code <span className="font-normal text-muted-foreground">in node 1</span>
              </>
            ),
            tint: "bg-blue-500/10 text-blue-600 dark:text-blue-400",
          },
        ]
      : []),
  ]
  // a start, a reset or a failure shows its stages and the log as it prints, in place of the folded log
  const streaming = busy || sb.sandbox.phase === "error"
  return (
    <section className="flex flex-col gap-5 rounded-xl border bg-card p-5">
      <div className="flex flex-col gap-1.5">
        <div className="flex flex-wrap items-center gap-2">
          <h2 className="font-semibold">{sb.profile ? `${sb.profile.title} sandbox` : "Sandbox"}</h2>
          <StateBadge tone={sb.tone}>{sb.word}</StateBadge>
        </div>
        <p className="text-sm text-muted-foreground">{sb.detail}</p>
        {description && <p className="max-w-3xl text-sm leading-6 text-muted-foreground">{description}</p>}
      </div>
      <SpecGrid specs={specs} />
      {nodes.length > 0 && <NodesTable nodes={nodes} />}
      {/* one filled action, the editor; the destructive ones at the far end, apart from it */}
      <div className="flex flex-wrap items-center gap-2 border-t pt-4">
        {editor && (
          <div className="flex">
            <Button className="rounded-e-none" onClick={() => openEditor()} disabled={!sb.ready}>
              <CodeXmlIcon />
              Open the editor
            </Button>
            <Tooltip>
              <TooltipTrigger asChild>
                <Button asChild size="icon" className="rounded-s-none border-s border-primary-foreground/20">
                  <a href={editorUrl(editor)} target="_blank" rel="noreferrer" aria-label="Open the editor in a new tab">
                    <ExternalLinkIcon />
                  </a>
                </Button>
              </TooltipTrigger>
              <TooltipContent>Open the editor in a new tab</TooltipContent>
            </Tooltip>
          </div>
        )}
        <Confirm
          title="Reset the sandbox?"
          description="Empties the sandbox and the lab folder on every node. What the profile keeps between resets, like pulled images, stays."
          action="Reset"
          onConfirm={() => doReset("soft")}
        >
          <Button variant="secondary" disabled={!sb.ready}>
            <RotateCcwIcon />
            Reset
          </Button>
        </Confirm>
        <div className="ms-auto flex flex-wrap items-center gap-2">
          <Button variant="ghost" className="text-muted-foreground" onClick={() => runner.unpair()}>
            <UnplugIcon />
            Forget this runner
          </Button>
          <Confirm
            title="Recreate the sandbox?"
            description="Deletes every node with everything in it and starts fresh ones."
            action="Recreate"
            destructive
            onConfirm={() => doReset("hard")}
          >
            <Button variant="outline" className="border-destructive/40 text-destructive hover:bg-destructive/10 hover:text-destructive" disabled={busy}>
              <Trash2Icon />
              Recreate
            </Button>
          </Confirm>
        </div>
      </div>
      {resetError && <p className="text-sm text-destructive">{resetError} The sandbox is as it was, and the runner log below has what it printed.</p>}
      {streaming ? (
        <div className="flex h-[420px] flex-col overflow-hidden rounded-lg border">
          <SetupProgress />
        </div>
      ) : (
        <RunnerLog />
      )}
    </section>
  )
}

export function SandboxPage({ query }: { query: URLSearchParams }) {
  const sb = useSandboxState()
  const req = sandboxReqFromQuery(query)
  const back = req ? backHref(query) : null
  // Until the runner first answers, a saved pairing shows one line rather than the steps: a runner
  // that is up answers within a moment, and the steps would flash by on the way to the machine.
  const [answered, setAnswered] = useState(sb.status !== "connecting")
  if (sb.status !== "connecting" && !answered) setAnswered(true)
  // Once the sandbox has been ready here the page stays on the machine: a reset, a recreate or a
  // switch shows its progress in the machine's card instead of sending the page back to the steps.
  const [seen, setSeen] = useState(sb.ready)
  if (sb.ready && !seen) setSeen(true)
  const machine = sb.status === "connected" && seen && sb.sandbox.phase !== "stopped"
  return (
    <div className="mx-auto flex w-full max-w-5xl flex-col gap-8 px-5 py-10 md:px-8">
      <header className="flex flex-col gap-3">
        {back && <BackLink href={back} />}
        <h1 className="text-3xl font-semibold tracking-tight">Sandbox</h1>
        <p className="max-w-2xl text-base leading-7 text-muted-foreground">
          Tasks and exams run against real systems in a sandbox on your machine. Lessons ask for the kind of sandbox they need, and everything you create in it
          stays inside and disappears when you reset.
        </p>
      </header>

      <div>
        {/* a lesson's sandbox starts once the runner answers, and the page asks before it replaces another */}
        <SandboxGate req={req} quiet>
          {!answered ? (
            <p className="text-sm text-muted-foreground">Looking for the runner on 127.0.0.1:{sb.port}…</p>
          ) : machine ? (
            <Machine />
          ) : (
            <Steps req={req} />
          )}
        </SandboxGate>
      </div>

      {sb.status === "connected" && <AddonsPanel />}

      {/* sized by the page's own width, not the screen's: the sidebar takes a share of the screen */}
      <section className="@container">
        <div className="grid gap-4 @xl:grid-cols-2">
          {FACTS.map((f) => (
            <div key={f.title} className="flex gap-3 rounded-xl border bg-card p-4">
              <div className="flex size-8 shrink-0 items-center justify-center rounded-md bg-muted">
                <f.icon className="size-4" />
              </div>
              <div className="flex min-w-0 flex-col gap-1">
                <h3 className="text-sm font-semibold">{f.title}</h3>
                <p className="text-sm leading-6 text-muted-foreground">{f.text}</p>
              </div>
            </div>
          ))}
        </div>
      </section>

      <section className="flex items-start gap-3 rounded-xl border border-dashed p-4 text-sm">
        <ShieldCheckIcon className="mt-0.5 size-4 shrink-0 text-muted-foreground" />
        <p className="leading-6 text-muted-foreground">
          Each profile says what its sandbox can do on your machine, and nodes are capped at the profile's CPUs and memory (change with{" "}
          <code className="font-mono">--cpus</code> and <code className="font-mono">--memory</code>). The runner is the{" "}
          <code className="font-mono">switchyard-runner</code> package on npm and works through your own Docker, so only run a copy you trust.
        </p>
      </section>
    </div>
  )
}
