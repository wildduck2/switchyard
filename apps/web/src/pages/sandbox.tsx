import { BoxIcon, LaptopIcon, LockKeyholeIcon, RotateCcwIcon, ShieldCheckIcon, Trash2Icon, UnplugIcon } from "lucide-react"

import { Button } from "@/ui/button"
import { runner } from "@/sandbox/runner-client"
import { Confirm } from "@/blocks/confirm"
import { ConnectSteps, StatusDot, useSandbox } from "@/sandbox/sandbox-status"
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
  { icon: LaptopIcon, title: "Runs on your machine", text: "The runner is a small Node program. It talks to your Docker and to this page, nothing else." },
  { icon: BoxIcon, title: "A Docker host inside a container", text: "Your commands go to a private Docker daemon inside one sandbox container, not to your own Docker." },
  { icon: RotateCcwIcon, title: "Clean after every session", text: "Reset clears containers, networks and volumes. Stopping the runner removes the sandbox entirely." },
  { icon: LockKeyholeIcon, title: "Local and paired", text: "It listens on 127.0.0.1 only and answers pages that know the pairing code it prints." },
]

export function SandboxPage() {
  const sb = useSandbox()
  const s = sb.state
  return (
    <div className="mx-auto flex w-full max-w-5xl flex-col gap-8 px-5 py-10 md:px-8">
      <header className="flex flex-col gap-3">
        <h1 className="text-3xl font-semibold tracking-tight">Sandbox</h1>
        <p className="max-w-2xl text-base leading-7 text-muted-foreground">
          Tasks and exams run against a real Docker Engine. The runner starts it as a Docker-in-Docker container on your machine, so everything you create stays inside and disappears when you reset.
        </p>
      </header>

      <section className="grid gap-4 lg:grid-cols-[1fr_1.1fr]">
        <div className="flex flex-col gap-4 rounded-xl border bg-card p-5">
          <div className="flex items-center gap-2">
            <StatusDot tone={sb.tone} />
            <h2 className="font-semibold">{sb.label}</h2>
          </div>
          <p className="text-sm text-muted-foreground">{sb.detail}</p>
          {s.status === "connected" && (
            <dl className="grid grid-cols-[auto_1fr] gap-x-4 gap-y-1.5 text-sm">
              <dt className="text-muted-foreground">Runner</dt>
              <dd>{s.version} on 127.0.0.1:{s.port}</dd>
              <dt className="text-muted-foreground">Container</dt>
              <dd className="font-mono text-[13px]">{s.sandbox.nodes[0]?.container ?? "starting"}</dd>
              <dt className="text-muted-foreground">Docker inside</dt>
              <dd>{s.sandbox.nodes[0]?.engine ?? "starting"}</dd>
              <dt className="text-muted-foreground">Ports on localhost</dt>
              <dd>
                {s.sandbox.ports.length ? (
                  <span className="font-mono text-[13px]">{portRanges(s.sandbox.ports)}</span>
                ) : (
                  "none published"
                )}
              </dd>
            </dl>
          )}
          {s.status === "connected" ? (
            <div className="flex flex-wrap gap-2">
              <Confirm
                title="Reset the sandbox?"
                description="Removes every container, network and volume in the sandbox and empties /root/lab. Pulled images stay."
                action="Reset"
                onConfirm={() => runner.reset("soft").catch(() => {})}
              >
                <Button variant="outline" disabled={!sb.ready}>
                  <RotateCcwIcon />
                  Reset
                </Button>
              </Confirm>
              <Confirm
                title="Recreate the sandbox?"
                description="Deletes the sandbox with everything in it, including pulled images, and starts a fresh one."
                action="Recreate"
                destructive
                onConfirm={() => runner.reset("hard").catch(() => {})}
              >
                <Button variant="outline">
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
          {s.logs.length > 0 && (
            <details className="text-sm">
              <summary className="cursor-pointer text-muted-foreground">Runner log</summary>
              <pre className="mt-2 max-h-48 overflow-auto rounded-md bg-muted/60 p-2 font-mono text-[11px] leading-relaxed text-muted-foreground">{s.logs.join("\n")}</pre>
            </details>
          )}
        </div>
        <div className="h-[460px] overflow-hidden rounded-xl border">
          <TerminalDock />
        </div>
      </section>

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
          Docker-in-Docker needs a privileged container, the same as CI systems use for building images. The sandbox has its own daemon, filesystem and network, and it is capped at 2 CPUs and 2 GiB of memory by default (change with <code className="font-mono">--cpus</code> and <code className="font-mono">--memory</code>). Only run the runner from a copy of this project you trust.
        </p>
      </section>
    </div>
  )
}
