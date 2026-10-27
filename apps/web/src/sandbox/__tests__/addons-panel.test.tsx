import { describe, expect, it } from "bun:test"
import { renderToStaticMarkup } from "react-dom/server"

import { AddonLine, addonLine } from "../addons-panel"

describe("an add-on's line on the sandbox page", () => {
  it("says where it is, in the page's own words", () => {
    expect(addonLine(undefined, false)).toEqual({ text: "Installs when the sandbox starts", tone: "off" })
    expect(addonLine({ name: "rust", state: "waiting" }, false)).toEqual({ text: "Installs when the sandbox starts", tone: "off" })
    expect(addonLine({ name: "rust", state: "waiting" }, true)).toEqual({ text: "Installing…", tone: "busy" })
    expect(addonLine({ name: "rust", state: "installing", node: 2 }, true)).toEqual({ text: "Installing on node 2…", tone: "busy" })
    expect(addonLine({ name: "docker", state: "removing" }, true)).toEqual({ text: "Removing…", tone: "busy" })
  })

  it("shows a failed install's first line", () => {
    const error = "Installing Rust on node 1 failed (exit 1):\nE: Unable to fetch"
    expect(addonLine({ name: "rust", state: "failed", error }, true)).toEqual({ text: "Installing Rust on node 1 failed (exit 1).", tone: "bad" })
  })

  it("shows nothing for one that is in, since its version beside its title says so", () => {
    expect(addonLine({ name: "docker", state: "ready", version: "29.8.1" }, true)).toBeNull()
  })
})

describe("an add-on's line as shown", () => {
  it("is a badge in its tone, spinning while the add-on installs", () => {
    const html = renderToStaticMarkup(<AddonLine line={{ text: "Installing on node 1…", tone: "busy" }} />)
    expect(html).toContain('data-slot="badge"')
    expect(html).toContain("animate-spin")
    expect(html).toContain("Installing on node 1…")
  })

  it("says a failure in a badge and gives its reason beside it, in the error colour", () => {
    const html = renderToStaticMarkup(<AddonLine line={{ text: "Installing Rust on node 1 failed (exit 1).", tone: "bad" }} />)
    expect(html).toMatch(/data-slot="badge"[^>]*>.*Failed<\/span>/)
    expect(html).toMatch(/<span class="[^"]*text-destructive[^"]*">Installing Rust on node 1 failed \(exit 1\)\.<\/span>/)
  })
})
