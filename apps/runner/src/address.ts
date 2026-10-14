/**
 * Where the runner listens and the address browsers use for it.
 *
 * By default both are 127.0.0.1, and the page and the runner share a machine. `--host` puts the
 * runner on a network, for a page on another machine, and `--url` names it when a proxy or a
 * tunnel stands in front of it, or a VM's public address is not one of its own.
 */
import { isIP } from "node:net"
import os from "node:os"

import { DEFAULT_RUNNER_URL } from "@switchyard/kit/protocol"

/** one of the machine's addresses, from its network interfaces */
export interface Iface {
  address: string
  internal: boolean
  family: "IPv4" | "IPv6"
}

/** the machine's addresses now: they change when a laptop joins another network */
export function interfaceAddresses(ifaces: NodeJS.Dict<os.NetworkInterfaceInfo[]> = os.networkInterfaces()): Iface[] {
  return Object.values(ifaces).flatMap((list) =>
    (list ?? []).map(
      (i): Iface => ({ address: i.address, internal: i.internal, family: String(i.family) === "IPv6" || String(i.family) === "6" ? "IPv6" : "IPv4" }),
    ),
  )
}

export const isLoopback = (host: string) => host === "localhost" || host === "::1" || /^127\./.test(host)
const isAnyAddress = (host: string) => host === "0.0.0.0" || host === "::"
/** a host as a URL writes it: an IPv6 address in brackets */
const urlHost = (host: string) => (host.includes(":") ? `[${host}]` : host)

/** an origin's host in lower case, an IPv6 address without its brackets; null for no URL */
function hostnameOf(origin: string): string | null {
  try {
    return new URL(origin).hostname.replace(/^\[(.*)\]$/, "$1").toLowerCase()
  } catch {
    return null
  }
}

/** `--host`: an IP address, or localhost, which is 127.0.0.1 */
export function parseHost(raw: string): string {
  const host = raw.trim().replace(/^\[(.*)\]$/, "$1")
  if (host === "localhost") return "127.0.0.1"
  if (isIP(host)) return host
  throw new Error(`--host must be an IP address, such as 0.0.0.0 or 192.168.1.20, or localhost; got "${raw}"`)
}

/** `--url`: http(s)://host[:port] and nothing after it, written as URL writes an origin */
export function parseUrl(raw: string): string {
  const fail = () => new Error(`--url must be http(s)://host[:port] with nothing after it, such as https://sandbox.example.com; got "${raw}"`)
  let u: URL
  try {
    u = new URL(raw)
  } catch {
    throw fail()
  }
  if ((u.protocol !== "http:" && u.protocol !== "https:") || u.username || u.password || u.pathname !== "/" || u.search || u.hash) throw fail()
  return u.origin
}

/**
 * The URL browsers use when `--url` does not say. On every network, that is the address the app
 * is served from when the app is on this machine, as it is on a LAN with the dev server, or else
 * the machine's first network address.
 */
export function defaultUrl(o: { host: string; port: number; tls: boolean; origins: string[]; addresses: Iface[] }): string {
  const at = (host: string) => new URL(`${o.tls ? "https" : "http"}://${urlHost(host)}:${o.port}`).origin
  if (isLoopback(o.host)) return at("127.0.0.1")
  if (!isAnyAddress(o.host)) return at(o.host)
  const mine = new Set(o.addresses.map((a) => a.address.toLowerCase()))
  for (const origin of o.origins) {
    const host = hostnameOf(origin)
    if (host && !isLoopback(host) && mine.has(host)) return at(host)
  }
  return at(o.addresses.find((a) => a.family === "IPv4" && !a.internal)?.address ?? "127.0.0.1")
}

/** the names a page on the runner's own machine uses */
export const loopbackHosts = (port: number) => new Set([`localhost:${port}`, `127.0.0.1:${port}`, `[::1]:${port}`])

/**
 * The Host headers that name this runner: its loopback names, its URL's host as a browser sends
 * it, and, when it listens beyond loopback, each of the machine's addresses. Nothing else, so a
 * DNS-rebinding page, which names itself, is refused.
 */
export function allowedHosts(o: { host: string; port: number; url: string; addresses: Iface[] }): Set<string> {
  const hosts = loopbackHosts(o.port)
  hosts.add(new URL(o.url).host.toLowerCase())
  if (!isLoopback(o.host)) for (const a of o.addresses) hosts.add(`${urlHost(a.address)}:${o.port}`.toLowerCase())
  return hosts
}

/** the Host header names this runner */
export const hostOk = (host: string | null, allowed: Set<string>) => !!host && allowed.has(host.toLowerCase())

/**
 * A check of Host headers for a runner at this address. A name it does not know has it read the
 * machine's addresses again, so an address the network gave after the start is still this runner.
 */
export function hostCheck(o: { host: string; port: number; url: string }, addresses: () => Iface[] = interfaceAddresses): (host: string | null) => boolean {
  let allowed = allowedHosts({ ...o, addresses: isLoopback(o.host) ? [] : addresses() })
  return (host) => {
    if (hostOk(host, allowed)) return true
    if (!host || isLoopback(o.host)) return false
    allowed = allowedHosts({ ...o, addresses: addresses() })
    return hostOk(host, allowed)
  }
}

/** the link the runner prints: the app's sandbox page with the code, and the runner's URL unless it is the default */
export function pairLink(appUrl: string, token: string, url: string): string {
  const link = `${appUrl.replace(/\/$/, "")}/#/sandbox?pair=${token}`
  return url === DEFAULT_RUNNER_URL ? link : `${link}&runner=${encodeURIComponent(url)}`
}
