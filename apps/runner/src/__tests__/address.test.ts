import { describe, expect, it } from "bun:test"

import { DEFAULT_RUNNER_URL } from "@switchyard/kit/protocol"

import {
  allowedHosts,
  defaultUrl,
  exposureWarning,
  hostCheck,
  hostOk,
  type Iface,
  listeningLine,
  loopbackHosts,
  pairLink,
  parseHost,
  parseUrl,
  resolveListen,
} from "../address"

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

  it("is the loopback address the runner listens on: 127.0.0.1, unless --host gave another", () => {
    expect(defaultUrl({ ...base, host: "127.0.0.1" })).toBe(DEFAULT_RUNNER_URL)
    expect(defaultUrl({ ...base, host: "::1" })).toBe("http://[::1]:4839")
    expect(defaultUrl({ ...base, host: "127.0.0.2" })).toBe("http://127.0.0.2:4839")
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

  it("on every network, is an address the runner listens on: 0.0.0.0 is IPv4 alone, :: is both", () => {
    const v6: Iface[] = [...LAN, { address: "2001:db8::20", internal: false, family: "IPv6" }]
    const origins = ["http://[2001:db8::20]:5173"]
    expect(defaultUrl({ ...base, host: "0.0.0.0", addresses: v6, origins })).toBe("http://192.168.1.28:4839")
    expect(defaultUrl({ ...base, host: "::", addresses: v6, origins })).toBe("http://[2001:db8::20]:4839")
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

describe("resolveListen", () => {
  const readable = (f: string) => f.endsWith(".pem")
  const at = (o: Partial<Parameters<typeof resolveListen>[0]>) => resolveListen({ port: 4839, origins: [], ...o }, LAN, readable)

  it("is 127.0.0.1 and its URL when nothing is said", () => {
    expect(at({})).toEqual({ host: "127.0.0.1", port: 4839, url: DEFAULT_RUNNER_URL })
  })

  it("on a network, has the URL a browser elsewhere uses, and --url wins over it", () => {
    expect(at({ host: "0.0.0.0", origins: ["http://192.168.1.28:5173"] })).toEqual({ host: "0.0.0.0", port: 4839, url: "http://192.168.1.28:4839" })
    expect(at({ host: "0.0.0.0", url: "https://sandbox.example.com/" }).url).toBe("https://sandbox.example.com")
    expect(at({ url: "https://sandbox.example.com" })).toEqual({ host: "127.0.0.1", port: 4839, url: "https://sandbox.example.com" })
  })

  it("with no --host or --url, listens on every network when an --origin is this machine's address on one", () => {
    // the app served from this machine to a network: a browser on another machine of it opens the
    // app at that address, and reaches the runner only if it listens there too
    expect(at({ origins: ["http://192.168.1.28:5173"] })).toEqual({
      host: "0.0.0.0",
      port: 4839,
      url: "http://192.168.1.28:4839",
      origin: "http://192.168.1.28:5173",
    })
    expect(at({ origins: ["https://switchyard.vercel.app", "http://10.8.0.2:5173"] })).toEqual({
      host: "0.0.0.0",
      port: 4839,
      url: "http://10.8.0.2:4839",
      origin: "http://10.8.0.2:5173",
    })
    const v6: Iface[] = [...LAN, { address: "2001:db8::20", internal: false, family: "IPv6" }]
    expect(resolveListen({ port: 4839, origins: ["http://[2001:db8::20]:5173"] }, v6, readable)).toEqual({
      host: "::",
      port: 4839,
      url: "http://[2001:db8::20]:4839",
      origin: "http://[2001:db8::20]:5173",
    })
  })

  it("stays on loopback for an origin on another machine or this one's loopback, and wherever --host or --url says", () => {
    const elsewhere = ["http://192.168.1.99:5173", "https://switchyard.vercel.app", "http://localhost:5173", "http://127.0.0.1:5173"]
    expect(at({ origins: elsewhere })).toEqual({ host: "127.0.0.1", port: 4839, url: DEFAULT_RUNNER_URL })
    expect(at({ host: "127.0.0.1", origins: ["http://192.168.1.28:5173"] })).toEqual({ host: "127.0.0.1", port: 4839, url: DEFAULT_RUNNER_URL })
    expect(at({ url: "https://sandbox.example.com", origins: ["http://192.168.1.28:5173"] })).toEqual({
      host: "127.0.0.1",
      port: 4839,
      url: "https://sandbox.example.com",
    })
  })

  it("serves TLS from both files, at an https URL", () => {
    expect(at({ host: "192.168.1.28", tlsCert: "cert.pem", tlsKey: "key.pem" })).toEqual({
      host: "192.168.1.28",
      port: 4839,
      url: "https://192.168.1.28:4839",
      tls: { cert: "cert.pem", key: "key.pem" },
    })
  })

  it("names the option that is wrong", () => {
    expect(() => at({ tlsCert: "cert.pem" })).toThrow("--tls-cert and --tls-key go together: give both, or neither")
    expect(() => at({ tlsKey: "key.pem" })).toThrow("--tls-cert and --tls-key go together")
    expect(() => at({ tlsCert: "cert.pem", tlsKey: "missing.key" })).toThrow("Cannot read missing.key")
    expect(() => at({ host: "mybox.local" })).toThrow("--host must be an IP address")
    expect(() => at({ url: "sandbox.example.com" })).toThrow("--url must be")
    expect(() => at({ port: 0 })).toThrow("--port must be a port number from 1 to 65535")
    expect(() => at({ port: Number("80a") })).toThrow("--port must be a port number from 1 to 65535")
  })
})

describe("listeningLine", () => {
  it("is the URL alone when the runner listens where the URL says", () => {
    expect(listeningLine({ host: "127.0.0.1", port: 4839, url: DEFAULT_RUNNER_URL })).toBe(DEFAULT_RUNNER_URL)
    expect(listeningLine({ host: "192.168.1.28", port: 4839, url: "http://192.168.1.28:4839" })).toBe("http://192.168.1.28:4839")
  })

  it("says when the runner listens on every network, or somewhere the URL does not name", () => {
    expect(listeningLine({ host: "0.0.0.0", port: 4839, url: "http://192.168.1.28:4839" })).toBe("http://192.168.1.28:4839 (all networks)")
    expect(listeningLine({ host: "127.0.0.1", port: 4839, url: "https://sandbox.example.com" })).toBe("https://sandbox.example.com (on 127.0.0.1:4839)")
  })

  it("names the app's address that put the runner on every network", () => {
    expect(listeningLine({ host: "0.0.0.0", port: 4839, url: "http://192.168.1.28:4839", origin: "http://192.168.1.28:5173" })).toBe(
      "http://192.168.1.28:4839 (all networks, for the app at http://192.168.1.28:5173)",
    )
  })
})

describe("exposureWarning", () => {
  it("warns of a runner on a network without TLS, and only then", () => {
    expect(exposureWarning({ host: "0.0.0.0", port: 4839, url: "http://192.168.1.28:4839" })).toContain("pairing code")
    expect(exposureWarning({ host: "192.168.1.28", port: 4839, url: "http://192.168.1.28:4839" })).toContain("--tls-cert")
    expect(exposureWarning({ host: "127.0.0.1", port: 4839, url: DEFAULT_RUNNER_URL })).toBeNull()
    // behind an HTTPS proxy on this machine, nothing crosses a network in the clear
    expect(exposureWarning({ host: "127.0.0.1", port: 4839, url: "https://sandbox.example.com" })).toBeNull()
    expect(exposureWarning({ host: "0.0.0.0", port: 4839, url: "https://192.168.1.28:4839", tls: { cert: "c.pem", key: "k.pem" } })).toBeNull()
  })
})
