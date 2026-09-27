import { expect, it } from "bun:test"

import { hostOk, originOk } from "../src/server"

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
