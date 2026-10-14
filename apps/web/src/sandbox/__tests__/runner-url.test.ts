import { describe, expect, it } from "bun:test"

import { DEFAULT_RUNNER_URL } from "@switchyard/kit/protocol"

import {
  blocked,
  fieldPairing,
  isLoopbackUrl,
  linkPairing,
  pastedPairing,
  portsHost,
  runnerUrl,
  savedPairing,
  servingRunnerUrl,
  shownHost,
  socketUrl,
} from "../runner-url"

const CODE = "Abc123_-Abc123_-Abc123_-"
const LAN = "http://192.168.1.28:4839"

describe("runnerUrl", () => {
  it("keeps http(s)://host[:port] as URL writes an origin", () => {
    expect(runnerUrl("http://192.168.1.28:4839")).toBe(LAN)
    expect(runnerUrl("https://Sandbox.Example.com/")).toBe("https://sandbox.example.com")
    expect(runnerUrl("https://sandbox.example.com:443")).toBe("https://sandbox.example.com")
    expect(runnerUrl("http://[::1]:4839")).toBe("http://[::1]:4839")
  })

  it("is null for anything that is not a runner's address", () => {
    for (const bad of ["192.168.1.28:4839", "ws://192.168.1.28:4839", "http://h:1/path", "http://h:1/?q=1", "http://u:p@h:1", "javascript:alert(1)", ""]) {
      expect(runnerUrl(bad)).toBeNull()
    }
  })
})

describe("isLoopbackUrl", () => {
  it("is the browser's own machine: localhost, 127.x and ::1", () => {
    expect(isLoopbackUrl(DEFAULT_RUNNER_URL)).toBe(true)
    expect(isLoopbackUrl("http://localhost:4839")).toBe(true)
    expect(isLoopbackUrl("http://127.1.2.3:4839")).toBe(true)
    expect(isLoopbackUrl("http://[::1]:4839")).toBe(true)
    expect(isLoopbackUrl(LAN)).toBe(false)
    expect(isLoopbackUrl("https://sandbox.example.com")).toBe(false)
    expect(isLoopbackUrl("http://127.0.0.1.example.com")).toBe(false)
  })
})

describe("savedPairing", () => {
  it("reads the pairing as this page saves it", () => {
    expect(savedPairing({ token: CODE, url: LAN })).toEqual({ token: CODE, url: LAN })
  })

  it("reads an older page's port as the runner on 127.0.0.1 at that port", () => {
    expect(savedPairing({ token: CODE, port: 4839 })).toEqual({ token: CODE, url: DEFAULT_RUNNER_URL })
    expect(savedPairing({ token: CODE, port: 7681 })).toEqual({ token: CODE, url: "http://127.0.0.1:7681" })
  })

  it("is null without a code, or with an address that is not a runner's", () => {
    expect(savedPairing(null)).toBeNull()
    expect(savedPairing({ url: LAN })).toBeNull()
    expect(savedPairing({ token: "", url: LAN })).toBeNull()
    expect(savedPairing({ token: CODE, url: "javascript:alert(1)" })).toBeNull()
    expect(savedPairing({ token: CODE, port: 70000 })).toBeNull()
  })
})

describe("linkPairing", () => {
  const q = (s: string) => new URLSearchParams(s)

  it("takes the code, and the runner the link names", () => {
    expect(linkPairing(q(`pair=${CODE}&runner=${encodeURIComponent(LAN)}`))).toEqual({ token: CODE, url: LAN })
  })

  it("is the runner on 127.0.0.1 for a link without runner=, at an older link's port=", () => {
    expect(linkPairing(q(`pair=${CODE}`))).toEqual({ token: CODE, url: DEFAULT_RUNNER_URL })
    expect(linkPairing(q(`pair=${CODE}&port=4840`))).toEqual({ token: CODE, url: "http://127.0.0.1:4840" })
  })

  it("is null without a code, or for a runner address that is not one", () => {
    expect(linkPairing(q("profile=linux"))).toBeNull()
    expect(linkPairing(q(`pair=${CODE}&runner=javascript%3Aalert(1)`))).toBeNull()
    expect(linkPairing(q(`pair=${CODE}&port=0`))).toBeNull()
  })
})

describe("pastedPairing", () => {
  it("pairs a code alone with the runner the page knows", () => {
    expect(pastedPairing(`  ${CODE} `, LAN)).toEqual({ token: CODE, url: LAN })
  })

  it("reads the whole pair link, with or without a runner in it", () => {
    const link = `http://192.168.1.28:5173/#/sandbox?pair=${CODE}&runner=${encodeURIComponent(LAN)}`
    expect(pastedPairing(link, DEFAULT_RUNNER_URL)).toEqual({ token: CODE, url: LAN })
    expect(pastedPairing(`https://switchyard.example.com/#/sandbox?pair=${CODE}`, LAN)).toEqual({ token: CODE, url: DEFAULT_RUNNER_URL })
  })

  it("is null for nothing, or a link without a code", () => {
    expect(pastedPairing("   ", LAN)).toBeNull()
    expect(pastedPairing("http://192.168.1.28:5173/#/sandbox", LAN)).toBeNull()
  })
})

describe("servingRunnerUrl", () => {
  it("is the runner's port on the machine that served the page, for a page on http from another machine", () => {
    expect(servingRunnerUrl("http://192.168.1.28:5173")).toBe(LAN)
    expect(servingRunnerUrl("http://[fd00::28]:5173")).toBe("http://[fd00::28]:4839")
    expect(servingRunnerUrl("http://mybox.local:5173")).toBe("http://mybox.local:4839")
  })

  it("is null for a page on this machine, or on https", () => {
    for (const page of ["http://localhost:5173", "http://127.0.0.1:5173", "http://[::1]:5173", "https://switchyard.vercel.app", "https://192.168.1.28:5173"]) {
      expect(servingRunnerUrl(page)).toBeNull()
    }
  })
})

describe("fieldPairing", () => {
  const PAGE = "http://192.168.1.28:5173"
  const yes = async () => true
  const no = async () => false

  it("sends a code alone to the runner on the machine that served the page, when one answers there", async () => {
    expect(await fieldPairing(` ${CODE} `, DEFAULT_RUNNER_URL, PAGE, yes)).toEqual({ token: CODE, url: LAN })
  })

  it("keeps the runner the page knows when nothing answers there, or the page is on this machine or on https", async () => {
    expect(await fieldPairing(CODE, DEFAULT_RUNNER_URL, PAGE, no)).toEqual({ token: CODE, url: DEFAULT_RUNNER_URL })
    expect(await fieldPairing(CODE, DEFAULT_RUNNER_URL, "http://localhost:5173", yes)).toEqual({ token: CODE, url: DEFAULT_RUNNER_URL })
    expect(await fieldPairing(CODE, DEFAULT_RUNNER_URL, "https://switchyard.vercel.app", yes)).toEqual({ token: CODE, url: DEFAULT_RUNNER_URL })
  })

  it("asks nothing for a runner the page was paired with, or a link, which names its runner", async () => {
    const asked: string[] = []
    const spy = async (url: string) => {
      asked.push(url)
      return true
    }
    expect(await fieldPairing(CODE, "http://10.8.0.2:4839", PAGE, spy)).toEqual({ token: CODE, url: "http://10.8.0.2:4839" })
    expect(await fieldPairing(`${PAGE}/#/sandbox?pair=${CODE}`, DEFAULT_RUNNER_URL, PAGE, spy)).toEqual({ token: CODE, url: DEFAULT_RUNNER_URL })
    expect(await fieldPairing("   ", DEFAULT_RUNNER_URL, PAGE, spy)).toBeNull()
    expect(asked).toEqual([])
  })
})

describe("the runner's addresses", () => {
  it("opens the socket with ws for http and wss for https", () => {
    expect(socketUrl(DEFAULT_RUNNER_URL)).toBe("ws://127.0.0.1:4839/")
    expect(socketUrl("https://sandbox.example.com")).toBe("wss://sandbox.example.com/")
  })

  it("shows the runner as host and port, and lesson ports on localhost when the runner is on this machine", () => {
    expect(shownHost(DEFAULT_RUNNER_URL)).toBe("127.0.0.1:4839")
    expect(shownHost("https://sandbox.example.com")).toBe("sandbox.example.com")
    expect(portsHost(DEFAULT_RUNNER_URL)).toBe("localhost")
    expect(portsHost(LAN)).toBe("192.168.1.28")
  })
})

describe("blocked", () => {
  it("is a page on https and a plain runner anywhere but this machine", () => {
    expect(blocked("https:", LAN)).toBe(true)
    expect(blocked("https:", DEFAULT_RUNNER_URL)).toBe(false)
    expect(blocked("https:", "https://sandbox.example.com")).toBe(false)
    expect(blocked("http:", LAN)).toBe(false)
  })
})
