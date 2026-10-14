import { describe, expect, it } from "bun:test"

import { DEFAULT_RUNNER_URL } from "@switchyard/kit/protocol"

import { allowedHosts, defaultUrl, hostCheck, hostOk, type Iface, loopbackHosts, pairLink, parseHost, parseUrl } from "../address"

/** a laptop on a home network and a VPN */
const LAN: Iface[] = [
  { address: "127.0.0.1", internal: true, family: "IPv4" },
  { address: "::1", internal: true, family: "IPv6" },
  { address: "fe80::1c2b:3aff:fe4d:5e6f", internal: false, family: "IPv6" },
  { address: "192.168.1.28", internal: false, family: "IPv4" },
  { address: "10.8.0.2", internal: false, family: "IPv4" },
]
const OFFLINE = LAN.filter((a) => a.internal)

describe("parseHost", () => {
  it("takes an IP address, and localhost as 127.0.0.1", () => {
    expect(parseHost("0.0.0.0")).toBe("0.0.0.0")
    expect(parseHost("192.168.1.28")).toBe("192.168.1.28")
    expect(parseHost("::")).toBe("::")
    expect(parseHost("[::1]")).toBe("::1")
    expect(parseHost("localhost")).toBe("127.0.0.1")
  })

  it("refuses a name, which could mean any address", () => {
    expect(() => parseHost("mybox.local")).toThrow('--host must be an IP address, such as 0.0.0.0 or 192.168.1.20, or localhost; got "mybox.local"')
    expect(() => parseHost("")).toThrow("--host must be an IP address")
  })
})

describe("parseUrl", () => {
  it("keeps the scheme, host and port, and drops a trailing slash", () => {
    expect(parseUrl("https://sandbox.example.com/")).toBe("https://sandbox.example.com")
    expect(parseUrl("http://192.168.1.28:4839")).toBe("http://192.168.1.28:4839")
    expect(parseUrl("HTTPS://Sandbox.Example.com:443")).toBe("https://sandbox.example.com")
  })

  it("refuses anything that is not http(s)://host[:port]", () => {
    for (const bad of [
      "sandbox.example.com",
      "ws://192.168.1.28:4839",
      "https://sandbox.example.com/runner",
      "https://a@sandbox.example.com",
      "http://x.test/?a=1",
      "http://x.test/#a",
    ]) {
      expect(() => parseUrl(bad)).toThrow("--url must be")
    }
  })
})

describe("defaultUrl", () => {
  const base = { port: 4839, tls: false, origins: [] as string[], addresses: LAN }

  it("is 127.0.0.1 when the runner listens on loopback", () => {
    expect(defaultUrl({ ...base, host: "127.0.0.1" })).toBe(DEFAULT_RUNNER_URL)
    expect(defaultUrl({ ...base, host: "::1" })).toBe(DEFAULT_RUNNER_URL)
  })

  it("is the one address the runner listens on, an IPv6 one in brackets", () => {
    expect(defaultUrl({ ...base, host: "192.168.1.28" })).toBe("http://192.168.1.28:4839")
    expect(defaultUrl({ ...base, host: "fe80::1c2b:3aff:fe4d:5e6f" })).toBe("http://[fe80::1c2b:3aff:fe4d:5e6f]:4839")
  })

  it("on every network, is the address the app is served from when that is this machine", () => {
    expect(defaultUrl({ ...base, host: "0.0.0.0", origins: ["http://10.8.0.2:5173"] })).toBe("http://10.8.0.2:4839")
    expect(defaultUrl({ ...base, host: "::", origins: ["https://switchyard.vercel.app", "http://10.8.0.2:5173"] })).toBe("http://10.8.0.2:4839")
  })

  it("on every network, is the first network address when the app is elsewhere", () => {
    expect(defaultUrl({ ...base, host: "0.0.0.0" })).toBe("http://192.168.1.28:4839")
    expect(defaultUrl({ ...base, host: "0.0.0.0", origins: ["https://switchyard.vercel.app", "http://localhost:5173"] })).toBe("http://192.168.1.28:4839")
  })

  it("on every network, is 127.0.0.1 on a machine with no network", () => {
    expect(defaultUrl({ ...base, host: "0.0.0.0", addresses: OFFLINE })).toBe(DEFAULT_RUNNER_URL)
  })

  it("is https with TLS, and leaves out a port that is the scheme's own", () => {
    expect(defaultUrl({ ...base, host: "192.168.1.28", tls: true })).toBe("https://192.168.1.28:4839")
    expect(defaultUrl({ ...base, host: "192.168.1.28", tls: true, port: 443 })).toBe("https://192.168.1.28")
  })
})

describe("hostOk", () => {
  it("on loopback, takes the loopback names at the runner's port and nothing else", () => {
    const ok = loopbackHosts(4839)
    expect(hostOk("127.0.0.1:4839", ok)).toBe(true)
    expect(hostOk("localhost:4839", ok)).toBe(true)
    expect(hostOk("[::1]:4839", ok)).toBe(true)
    expect(hostOk("LOCALHOST:4839", ok)).toBe(true)
    expect(hostOk("127.0.0.1:4840", ok)).toBe(false)
    expect(hostOk("192.168.1.28:4839", ok)).toBe(false)
    expect(hostOk("evil.test:4839", ok)).toBe(false)
    expect(hostOk(null, ok)).toBe(false)
    expect(hostOk("", ok)).toBe(false)
  })

  it("takes the URL's host as a browser sends it, with no port when the port is the scheme's own", () => {
    const ok = allowedHosts({ host: "127.0.0.1", port: 4839, url: "https://sandbox.example.com", addresses: LAN })
    expect(hostOk("sandbox.example.com", ok)).toBe(true)
    expect(hostOk("Sandbox.Example.com", ok)).toBe(true)
    expect(hostOk("127.0.0.1:4839", ok)).toBe(true)
    // the runner is on loopback behind a proxy, so its network addresses are not names for it
    expect(hostOk("192.168.1.28:4839", ok)).toBe(false)
    expect(hostOk("sandbox.example.com.evil.test", ok)).toBe(false)
  })

  it("beyond loopback, takes each of the machine's addresses at the runner's port", () => {
    const ok = allowedHosts({ host: "0.0.0.0", port: 4839, url: "http://192.168.1.28:4839", addresses: LAN })
    expect(hostOk("192.168.1.28:4839", ok)).toBe(true)
    expect(hostOk("10.8.0.2:4839", ok)).toBe(true)
    expect(hostOk("[fe80::1c2b:3aff:fe4d:5e6f]:4839", ok)).toBe(true)
    expect(hostOk("localhost:4839", ok)).toBe(true)
    expect(hostOk("192.168.1.28:4840", ok)).toBe(false)
    expect(hostOk("192.168.1.29:4839", ok)).toBe(false)
    // a DNS-rebinding page names itself, never an address
    expect(hostOk("evil.test:4839", ok)).toBe(false)
  })

  it("reads the machine's addresses again for a name it does not know, so an address the network gave later works", () => {
    let addresses = OFFLINE
    let reads = 0
    const check = hostCheck({ host: "0.0.0.0", port: 4839, url: DEFAULT_RUNNER_URL }, () => {
      reads++
      return addresses
    })
    expect(check("192.168.1.28:4839")).toBe(false)
    addresses = LAN
    expect(check("192.168.1.28:4839")).toBe(true)
    const before = reads
    expect(check("192.168.1.28:4839")).toBe(true)
    expect(reads).toBe(before)
  })

  it("on loopback, never reads the machine's addresses", () => {
    let reads = 0
    const check = hostCheck({ host: "127.0.0.1", port: 4839, url: DEFAULT_RUNNER_URL }, () => {
      reads++
      return LAN
    })
    expect(check("192.168.1.28:4839")).toBe(false)
    expect(check("127.0.0.1:4839")).toBe(true)
    expect(reads).toBe(0)
  })
})

describe("pairLink", () => {
  it("is the code alone for a runner at the default address", () => {
    expect(pairLink("http://localhost:5173", "c0de", DEFAULT_RUNNER_URL)).toBe("http://localhost:5173/#/sandbox?pair=c0de")
  })

  it("names the runner's URL when it is anywhere else", () => {
    expect(pairLink("http://192.168.1.28:5173/", "c0de", "http://192.168.1.28:4839")).toBe(
      "http://192.168.1.28:5173/#/sandbox?pair=c0de&runner=http%3A%2F%2F192.168.1.28%3A4839",
    )
    expect(pairLink("https://switchyard.vercel.app", "c0de", "http://127.0.0.1:4840")).toBe(
      "https://switchyard.vercel.app/#/sandbox?pair=c0de&runner=http%3A%2F%2F127.0.0.1%3A4840",
    )
  })
})
