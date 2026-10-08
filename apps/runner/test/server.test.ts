import { expect, it } from "bun:test"

import { PROTOCOL } from "@switchyard/kit/protocol"

import { hostOk, originOk, protocolAdvice } from "../src/server"

it("checks host and origin", () => {
  expect(hostOk("127.0.0.1:4839", 4839)).toBe(true)
  expect(hostOk("localhost:4839", 4839)).toBe(true)
  expect(hostOk("[::1]:4839", 4839)).toBe(true)
  expect(hostOk("evil.test:4839", 4839)).toBe(false)
  expect(hostOk("127.0.0.1:4840", 4839)).toBe(false)
  expect(hostOk(null, 4839)).toBe(false)
  expect(originOk(null, [])).toBe(true)
  expect(originOk("http://localhost:5173", [])).toBe(true)
  expect(originOk("https://switchyard.vercel.app", ["https://switchyard.vercel.app"])).toBe(true)
  expect(originOk("https://switchyard.vercel.app/", ["https://switchyard.vercel.app"])).toBe(true)
  expect(originOk("https://evil.test", ["https://switchyard.vercel.app"])).toBe(false)
  expect(originOk("http://localhost.evil.test", [])).toBe(false)
})

it("tells the side that is behind which fix is theirs", () => {
  // the app is newer, so the runner is the old one and restarting it is what helps
  expect(protocolAdvice(PROTOCOL + 1)).toContain("bunx switchyard-runner@latest")
  expect(protocolAdvice(PROTOCOL + 1)).not.toContain("Reload")
  // the runner is newer, so the page is a stale tab and no amount of restarting the runner helps
  expect(protocolAdvice(PROTOCOL - 1)).toContain("Reload the page")
  expect(protocolAdvice(PROTOCOL - 1)).not.toContain("bunx")
  // both numbers are in the message either way, since they are what a bug report needs
  for (const p of [PROTOCOL + 1, PROTOCOL - 1]) {
    expect(protocolAdvice(p)).toContain(`speaks protocol ${PROTOCOL}`)
    expect(protocolAdvice(p)).toContain(`the app speaks ${p}`)
  }
})
