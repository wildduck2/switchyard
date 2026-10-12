import {
  ArrowLeftIcon,
  CodeXmlIcon,
  ExternalLinkIcon,
  LaptopIcon,
  LayersIcon,
  LockKeyholeIcon,
  PlayIcon,
  RepeatIcon,
  RotateCcwIcon,
  ShieldCheckIcon,
  Trash2Icon,
  UnplugIcon,
} from "lucide-react"
import { useState } from "react"
import { profiles as described } from "virtual:courses"

import { parse } from "@/app/router"
import { getCourse } from "@/content"
import { cn } from "@/lib/utils"
import { Badge } from "@/ui/badge"
import { Button } from "@/ui/button"
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/ui/table"
import type { ProfileInfo, SandboxReq } from "@switchyard/kit/protocol"
import { type RunnerError, runner } from "@/sandbox/runner-client"
import { Confirm } from "@/blocks/confirm"
import { editorUrl, openEditor } from "@/sandbox/editor"
import { SandboxGate } from "@/sandbox/sandbox-gate"
import { PairForm, RunnerCommand, StatusDot, useRunnerLogs, useSandboxState } from "@/sandbox/sandbox-status"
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
          <p className="text-sm leading-6 text-muted-foreground">
            {wanted ? `Starting the ${wanted} sandbox…` : "No sandbox runs yet. A lesson starts the one it needs, or start one of the profiles below."}
          </p>
        ) : (
          <div className="flex h-[420px] flex-col overflow-hidden rounded-xl border bg-card">
            <SetupProgress />
          </div>
        )}
      </SetupItem>
    </ol>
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
  const busy = sb.sandbox.phase === "resetting" || sb.sandbox.phase === "starting" || sb.sandbox.phase === "building"
  // a start, a reset or a failure shows its stages and the log as it prints, in place of the folded log
  const streaming = busy || sb.sandbox.phase === "error"
  return (
    <section className="flex flex-col gap-5 rounded-xl border bg-card p-5">
      <div className="flex flex-col gap-1">
        <div className="flex items-center gap-2">
          <StatusDot tone={sb.tone} />
          <h2 className="font-semibold">{sb.label}</h2>
        </div>
        <p className="text-sm text-muted-foreground">{sb.detail}</p>
      </div>
      {/* the facts and the nodes side by side while both fit whole, the nodes under the facts when not */}
      <div className="flex flex-wrap gap-x-10 gap-y-5">
        <dl className="grid h-fit grid-cols-[auto_1fr] gap-x-4 gap-y-1.5 text-sm">
          <dt className="text-muted-foreground">Runner</dt>
          <dd>
            {sb.version} on 127.0.0.1:{sb.port}
          </dd>
          {sb.profile && (
            <>
              <dt className="text-muted-foreground">Profile</dt>
              <dd>{sb.profile.title}</dd>
            </>
          )}
          {sb.sandbox.memory && (
            <>
              <dt className="text-muted-foreground">Memory</dt>
              <dd>{sb.sandbox.memory} MiB per node</dd>
            </>
          )}
          <dt className="text-muted-foreground">Ports on localhost</dt>
          <dd>{sb.sandbox.ports.length ? <span className="font-mono text-[13px]">{portRanges(sb.sandbox.ports)}</span> : "none published"}</dd>
          {editor && (
            <>
              <dt className="text-muted-foreground">Editor</dt>
              <dd>VS Code in node 1</dd>
            </>
          )}
        </dl>
        {/* the nodes take the rest of the row; on a screen narrower than the table it scrolls rather than widening the card */}
        {nodes.length > 0 && (
          <div className="min-w-0 grow">
            <Table className="whitespace-nowrap text-sm">
              <TableHeader>
                <TableRow>
                  <TableHead>Node</TableHead>
                  <TableHead>Container</TableHead>
                  <TableHead>State</TableHead>
                  <TableHead>Engine</TableHead>
                </TableRow>
              </TableHeader>
              <TableBody>
                {nodes.map((n) => (
                  <TableRow key={n.n}>
                    <TableCell className="font-mono text-[13px]">node{n.n}</TableCell>
                    <TableCell className="font-mono text-[13px]">{n.container}</TableCell>
                    <TableCell>{n.phase}</TableCell>
                    <TableCell className="text-muted-foreground">{n.engine ?? "starting"}</TableCell>
                  </TableRow>
                ))}
              </TableBody>
            </Table>
          </div>
        )}
      </div>
      <div className="flex flex-wrap gap-2">
        {editor && (
          <>
            <Button variant="outline" onClick={() => openEditor()} disabled={!sb.ready}>
              <CodeXmlIcon />
              Open the editor
            </Button>
            <Button variant="outline" asChild>
              <a href={editorUrl(editor)} target="_blank" rel="noreferrer">
                <ExternalLinkIcon />
                Open in a new tab
              </a>
            </Button>
          </>
        )}
        <Confirm
          title="Reset the sandbox?"
          description="Empties the sandbox and /root/lab on every node. What the profile keeps between resets, like pulled images, stays."
          action="Reset"
          onConfirm={() => doReset("soft")}
        >
          <Button variant="outline" disabled={!sb.ready}>
            <RotateCcwIcon />
            Reset
          </Button>
        </Confirm>
        <Confirm
          title="Recreate the sandbox?"
          description="Deletes every node with everything in it and starts fresh ones."
          action="Recreate"
          destructive
          onConfirm={() => doReset("hard")}
        >
          <Button variant="outline" disabled={busy}>
            <Trash2Icon />
            Recreate
          </Button>
        </Confirm>
        <Button variant="ghost" className="text-muted-foreground" onClick={() => runner.unpair()}>
          <UnplugIcon />
          Forget this runner
        </Button>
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

      {sb.status === "connected" && sb.profiles.length > 0 && (
        <section className="flex flex-col gap-3">
          <h2 className="text-lg font-semibold">Profiles</h2>
          <div className="grid gap-4 md:grid-cols-2">
            {sb.profiles.map((p) => (
              <ProfileCard
                key={p.name}
                profile={p}
                running={sb.sandbox.profile}
                busy={sb.sandbox.phase === "starting" || sb.sandbox.phase === "building" || sb.sandbox.phase === "resetting"}
              />
            ))}
          </div>
        </section>
      )}

      <section className="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
        {FACTS.map((f) => (
          <div key={f.title} className="flex flex-col gap-2 rounded-xl border p-4">
            <f.icon className="size-4 text-muted-foreground" />
            <h3 className="text-sm font-semibold">{f.title}</h3>
            <p className="text-sm leading-6 text-muted-foreground">{f.text}</p>
          </div>
        ))}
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

/** one sandbox profile the runner offers, with a button to start it or switch to it */
function ProfileCard({ profile, running, busy }: { profile: ProfileInfo; running: string | null; busy: boolean }) {
  const [error, setError] = useState<string | null>(null)
  const active = running === profile.name
  const description = described.find((d) => d.name === profile.name)?.description
  const start = (replace: boolean) => {
    setError(null)
    runner.ensure({ profile: profile.name, nodes: 1 }, replace).catch((e: RunnerError) => setError(e.message))
  }
  return (
    <div className={cn("flex flex-col gap-3 rounded-xl border p-4", active && "border-success/30")}>
      <div className="flex items-center gap-2">
        <h3 className="font-semibold">{profile.title}</h3>
        <span className="font-mono text-xs text-muted-foreground">{profile.name}</span>
        {active && (
          <Badge variant="outline" className="ms-auto border-success/30 bg-success/10 text-success">
            Running
          </Badge>
        )}
      </div>
      {description && <p className="text-sm leading-6 text-muted-foreground">{description}</p>}
      <p className="text-xs text-muted-foreground">
        Up to {profile.maxNodes} node{profile.maxNodes === 1 ? "" : "s"}
      </p>
      {!active &&
        (running ? (
          <Confirm
            title={`Switch the sandbox to ${profile.title}?`}
            description="Switching removes the running sandbox and everything in it."
            action="Switch"
            destructive
            onConfirm={() => start(true)}
          >
            <Button variant="outline" size="sm" className="w-fit" disabled={busy}>
              <RepeatIcon />
              Switch to this profile
            </Button>
          </Confirm>
        ) : (
          <Button variant="outline" size="sm" className="w-fit" disabled={busy} onClick={() => start(false)}>
            <PlayIcon />
            Start
          </Button>
        ))}
      {error && <p className="text-sm text-destructive">{error}</p>}
    </div>
  )
}
