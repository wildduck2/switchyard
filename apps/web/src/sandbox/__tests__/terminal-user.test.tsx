import { describe, expect, it } from "bun:test"
import { renderToStaticMarkup } from "react-dom/server"

import { TerminalUser } from "../terminal-user"

describe("TerminalUser", () => {
  it("offers the user's shell and root's, and marks the one the terminal runs", () => {
    const html = renderToStaticMarkup(<TerminalUser user="learner" as="root" onPick={() => {}} />)
    expect(html).toMatch(/^<fieldset aria-label="Terminal account"/)
    expect(html).toMatch(/aria-pressed="false"[^>]*title="A terminal as learner"[^>]*>User</)
    expect(html).toMatch(/aria-pressed="true"[^>]*title="A terminal as root"[^>]*>Admin</)
  })
})
