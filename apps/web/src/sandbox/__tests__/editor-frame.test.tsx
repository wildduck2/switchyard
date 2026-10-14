import { describe, expect, it } from "bun:test"
import { renderToStaticMarkup } from "react-dom/server"

import { TooltipProvider } from "@/ui/tooltip"
import { editorUrl } from "../editor"
import { EditorFrame, EditorTabLink } from "../editor-frame"

const E = { port: 8090, token: "t0K3n_-".repeat(5).slice(0, 32) }
const BASE = "http://192.168.1.28:4839"
const FOLDER = "/root/lab/editor_tour"
/** the address as React writes it into an attribute */
const attr = (s: string) => s.replaceAll("&", "&amp;")

describe("EditorFrame", () => {
  it("frames VS Code on the editor's address, with the clipboard and the local network allowed", () => {
    const html = renderToStaticMarkup(<EditorFrame base={BASE} editor={E} folder={FOLDER} />)
    expect(html).toContain('title="VS Code"')
    expect(html).toContain(`src="${attr(editorUrl(BASE, E, FOLDER))}"`)
    expect(html).toContain('allow="clipboard-read; clipboard-write; local-network-access"')
  })
})

describe("EditorTabLink", () => {
  it("opens the frame's own address in a tab of its own, and tells that tab nothing of the site", () => {
    // the app wraps every page in a TooltipProvider; a tooltip refuses to render without one
    const html = renderToStaticMarkup(
      <TooltipProvider>
        <EditorTabLink base={BASE} editor={E} folder={FOLDER} />
      </TooltipProvider>,
    )
    expect(html).toContain(`href="${attr(editorUrl(BASE, E, FOLDER))}"`)
    expect(html).toContain('target="_blank"')
    expect(html).toContain('rel="noreferrer"')
    expect(html).toContain('aria-label="Open the editor in a new tab"')
  })
})
