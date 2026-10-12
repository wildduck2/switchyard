import { describe, expect, it } from "bun:test"
import { ServerIcon } from "lucide-react"
import { renderToStaticMarkup } from "react-dom/server"

import { NodesTable, SpecGrid } from "../machine-specs"

describe("SpecGrid", () => {
  it("shows every fact under its label, in one bordered box", () => {
    const html = renderToStaticMarkup(
      <SpecGrid
        specs={[
          { icon: ServerIcon, label: "Runner", value: "0.4.1", tint: "bg-sky-500/10" },
          { icon: ServerIcon, label: "Profile", value: "Linux", tint: "bg-violet-500/10" },
        ]}
      />,
    )
    expect(html).toMatch(/^<div class="[^"]*\bborder\b/)
    expect(html.match(/<dt/g)).toHaveLength(2)
    expect(html).toContain("Runner")
    expect(html).toContain("Linux")
  })
})

describe("NodesTable", () => {
  const nodes = [
    { n: 1, container: "sy-linux-1", phase: "ready" as const, engine: "Ubuntu 24.04" },
    { n: 2, container: "sy-linux-2", phase: "starting" as const },
  ]

  it("sits in a bordered box with a short header", () => {
    const html = renderToStaticMarkup(<NodesTable nodes={nodes} />)
    expect(html).toMatch(/^<div class="[^"]*\bborder\b/)
    expect(html.match(/<th[^>]*\bh-9\b/g)).toHaveLength(4)
  })

  it("shows each node's state as a badge, spinning while it starts", () => {
    const html = renderToStaticMarkup(<NodesTable nodes={nodes} />)
    expect(html).toContain("node1")
    expect(html.match(/animate-spin/g)).toHaveLength(1)
    expect(html).toContain("Ubuntu 24.04")
    expect(html).toContain("starting")
  })
})
