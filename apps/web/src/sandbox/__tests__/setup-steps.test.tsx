import { describe, expect, it } from "bun:test"
import { renderToStaticMarkup } from "react-dom/server"

import type { SetupStep } from "@switchyard/kit/protocol"
import { SetupItem, SetupStages } from "../setup-steps"

describe("SetupItem", () => {
  it("folds a done step to its title and what it found", () => {
    const html = renderToStaticMarkup(
      <ol>
        <SetupItem n={1} state="done" title="Start the runner" summary="Runner 0.5.0 on 127.0.0.1:4839">
          <p>the command</p>
        </SetupItem>
      </ol>,
    )
    expect(html).toContain("Runner 0.5.0 on 127.0.0.1:4839")
    expect(html).toContain('Start the runner<span class="sr-only">, done</span>')
    expect(html).not.toContain("the command")
  })

  it("shows what a step asks for while it is the one to do, under its number", () => {
    const html = renderToStaticMarkup(
      <ol>
        <SetupItem n={2} state="active" title="Pair this browser" summary="This browser is paired with the runner.">
          <p>the form</p>
        </SetupItem>
      </ol>,
    )
    expect(html).toContain("<p>the form</p>")
    expect(html).toContain(">2</span>")
    expect(html).toContain('Pair this browser<span class="sr-only">, in progress</span>')
    expect(html).not.toContain("is paired")
  })

  it("keeps a failed step open, so what went wrong and the way out show", () => {
    const html = renderToStaticMarkup(
      <ol>
        <SetupItem n={2} state="failed" title="Pair this browser" summary="">
          <p>the reason</p>
        </SetupItem>
      </ol>,
    )
    expect(html).toContain("<p>the reason</p>")
    expect(html).toContain('Pair this browser<span class="sr-only">, failed</span>')
  })
})

describe("SetupStages", () => {
  const T0 = 1_700_000_000_000
  const steps: SetupStep[] = [
    { id: "pull", label: "Download ubuntu:26.04", state: "done", startedAt: T0, endedAt: T0 + 60_500 },
    { id: "build:linux", label: "Build the Linux image", state: "done", startedAt: T0 + 60_500, endedAt: T0 + 65_700 },
    { id: "build:rust", label: "Build the Rust image", state: "active", startedAt: T0 + 65_700 },
    { id: "node:1", label: "Start node 1", state: "waiting" },
  ]

  it("lists the stages in order, each with its time and its state in words", () => {
    const html = renderToStaticMarkup(<SetupStages steps={steps} now={T0 + 68_200} />)
    const at = (s: string) => html.indexOf(s)
    expect(at("Download ubuntu:26.04")).toBeLessThan(at("Build the Linux image"))
    expect(at("Build the Linux image")).toBeLessThan(at("Build the Rust image"))
    expect(at("Build the Rust image")).toBeLessThan(at("Start node 1"))
    // 60.5 s and 5.2 s, rounded up, and 2.5 s so far for the one under way
    for (const t of [">1:01<", ">0:06<", ">0:03<"]) expect(html).toContain(t)
    expect(html).toContain('Download ubuntu:26.04<span class="sr-only">, done</span>')
    expect(html).toContain('Build the Rust image<span class="sr-only">, in progress</span>')
    expect(html).toContain('Start node 1<span class="sr-only">, not started</span>')
  })

  it("names a failed stage as failed", () => {
    const failed: SetupStep = { id: "build:rust", label: "Build the Rust image", state: "failed", startedAt: T0, endedAt: T0 + 4_000 }
    const html = renderToStaticMarkup(<SetupStages steps={[failed]} now={T0 + 99_000} />)
    expect(html).toContain('Build the Rust image<span class="sr-only">, failed</span>')
    expect(html).toContain(">0:04<")
  })
})
