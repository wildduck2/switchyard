import { LaptopIcon, LayersIcon, LockKeyholeIcon, PlayIcon, RepeatIcon, RotateCcwIcon, ShieldCheckIcon, Trash2Icon, UnplugIcon } from "lucide-react"
import { useState } from "react"
import { profiles as described } from "virtual:courses"

import { cn } from "@/lib/utils"
import { Badge } from "@/ui/badge"
import { Button } from "@/ui/button"
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/ui/table"
import type { ProfileInfo } from "@switchyard/kit/protocol"
import { type RunnerError, runner } from "@/sandbox/runner-client"
import { Confirm } from "@/blocks/confirm"
import { ConnectSteps, StatusDot, useRunnerLogs, useSandboxState } from "@/sandbox/sandbox-status"
import { TerminalDock } from "@/sandbox/terminal-dock"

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

export function SandboxPage() {
  const sb = useSandboxState()
  const s = sb
  // a reset that fails is otherwise silent: the sandbox is not reset and the button looks like it
  // worked, so the message goes next to the button that was pressed
  const [resetError, setResetError] = useState<string | null>(null)
  const doReset = (mode: "soft" | "hard") =>
    runner.reset(mode).then(
      () => setResetError(null),
      (e: Error) => setResetError(e.message),
    )
  const { nodes } = s.sandbox
  // The terminal panel appears only once there is a terminal in it — the same condition the
  // dock itself uses. Before that the page is one column: an empty second box beside the
  // connect steps said nothing the steps did not.
  const busy = s.sandbox.phase === "resetting" || s.sandbox.phase === "starting" || s.sandbox.phase === "building"
  // a failed sandbox keeps the panel too: the runner's output is what says why it failed
  const showTerminal = sb.ready || (s.status === "connected" && (busy || s.sandbox.phase === "error"))
  // while the dock is streaming the runner's log, the card's copy of it is the same lines twice
  const streaming = showTerminal && !sb.ready
  return (
    <div className="mx-auto flex w-full max-w-5xl flex-col gap-8 px-5 py-10 md:px-8">
      <header className="flex flex-col gap-3">
        <h1 className="text-3xl font-semibold tracking-tight">Sandbox</h1>
        <p className="max-w-2xl text-base leading-7 text-muted-foreground">
          Tasks and exams run against real systems in a sandbox on your machine. Lessons ask for the kind of sandbox they need, and everything you create in it
          stays inside and disappears when you reset.
        </p>
      </header>

      <section className={cn("grid gap-4", showTerminal && "lg:grid-cols-[1fr_1.1fr]")}>
        <div className="flex min-w-0 flex-col gap-4 self-start rounded-xl border bg-card p-5">
          <div className="flex items-center gap-2">
            <StatusDot tone={sb.tone} />
            <h2 className="font-semibold">{sb.label}</h2>
          </div>
          <p className="text-sm text-muted-foreground">{sb.detail}</p>
          {s.status === "connected" && (
            <dl className="grid grid-cols-[auto_1fr] gap-x-4 gap-y-1.5 text-sm">
              <dt className="text-muted-foreground">Runner</dt>
              <dd>
                {s.version} on 127.0.0.1:{s.port}
              </dd>
              {sb.profile && (
                <>
                  <dt className="text-muted-foreground">Profile</dt>
                  <dd>{sb.profile.title}</dd>
                </>
              )}
              {s.sandbox.memory && (
                <>
                  <dt className="text-muted-foreground">Memory</dt>
                  <dd>{s.sandbox.memory} MiB per node</dd>
                </>
              )}
              <dt className="text-muted-foreground">Ports on localhost</dt>
              <dd>{s.sandbox.ports.length ? <span className="font-mono text-[13px]">{portRanges(s.sandbox.ports)}</span> : "none published"}</dd>
            </dl>
          )}
          {s.status === "connected" && nodes.length > 0 && (
            <Table className="text-sm">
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
                    <TableCell className="max-w-40 truncate font-mono text-[13px]">{n.container}</TableCell>
                    <TableCell>{n.phase}</TableCell>
                    <TableCell className="text-muted-foreground">{n.engine ?? "starting"}</TableCell>
                  </TableRow>
                ))}
              </TableBody>
            </Table>
          )}
          {s.status === "connected" ? (
            <div className="flex flex-wrap gap-2">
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
                <Button variant="outline" disabled={s.sandbox.phase === "stopped"}>
                  <Trash2Icon />
                  Recreate
                </Button>
              </Confirm>
              <Button variant="ghost" className="text-muted-foreground" onClick={() => runner.unpair()}>
                <UnplugIcon />
                Forget this runner
              </Button>
            </div>
          ) : (
            <>
              <ConnectSteps />
              {s.paired && (
                <Button variant="ghost" className="w-fit text-muted-foreground" onClick={() => runner.unpair()}>
                  <UnplugIcon />
                  Forget the saved pairing code
                </Button>
              )}
            </>
          )}
          {resetError && s.status === "connected" && (
            <p className="text-sm text-destructive">{resetError} The sandbox is as it was, and the runner log below has what it printed.</p>
          )}
          {!streaming && <RunnerLog />}
        </div>
        {showTerminal && (
          <div className="h-[460px] overflow-hidden rounded-xl border">
            <TerminalDock guide={false} />
          </div>
        )}
      </section>

      {s.status === "connected" && s.profiles.length > 0 && (
        <section className="flex flex-col gap-3">
          <h2 className="text-lg font-semibold">Profiles</h2>
          <div className="grid gap-4 md:grid-cols-2">
            {s.profiles.map((p) => (
              <ProfileCard
                key={p.name}
                profile={p}
                running={s.sandbox.profile}
                busy={s.sandbox.phase === "starting" || s.sandbox.phase === "building" || s.sandbox.phase === "resetting"}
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
