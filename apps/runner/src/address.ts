/**
 * Where the runner listens and the address browsers use for it.
 *
 * By default both are 127.0.0.1, and the page and the runner share a machine. `--host` puts the
 * runner on a network, for a page on another machine, and `--url` names it when a proxy or a
 * tunnel stands in front of it, or a VM's public address is not one of its own.
 */
import fs from "node:fs"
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
export const urlHost = (host: string) => (host.includes(":") ? `[${host}]` : host)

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
 * The URL browsers use when `--url` does not say: the one address the runner listens on, or, on
 * every network, the address the app is served from when the app is on this machine, as it is on
 * a LAN with the dev server, or else the machine's first network address. 0.0.0.0 listens on
 * IPv4 alone, so it never gives an IPv6 one; :: listens on both.
 */
export function defaultUrl(o: { host: string; port: number; tls: boolean; origins: string[]; addresses: Iface[] }): string {
  const at = (host: string) => new URL(`${o.tls ? "https" : "http"}://${urlHost(host)}:${o.port}`).origin
  if (!isAnyAddress(o.host)) return at(o.host)
  const mine = new Set(o.addresses.filter((a) => o.host === "::" || a.family === "IPv4").map((a) => a.address.toLowerCase()))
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

/** where the runner listens, the URL browsers use for it, and the PEM files it serves TLS from */
export interface Listen {
  host: string
  port: number
  url: string
  tls?: { cert: string; key: string }
  /** the --origin that put the runner on every network, when neither --host nor --url said where */
  origin?: string
}

/** the first origin at one of this machine's network addresses: the app served from here to that network */
function networkOrigin(origins: string[], addresses: Iface[]): string | null {
  const mine = new Set(addresses.filter((a) => !a.internal).map((a) => a.address.toLowerCase()))
  return (
    origins.find((origin) => {
      const host = hostnameOf(origin)
      return !!host && !isLoopback(host) && mine.has(host)
    }) ?? null
  )
}

/** a file the runner can read */
function canRead(file: string): boolean {
  try {
    fs.accessSync(file, fs.constants.R_OK)
    return fs.statSync(file).isFile()
  } catch {
    return false
  }
}

/** the options as the runner uses them; a mistake throws one line that names the option */
export function resolveListen(
  o: { host?: string; port: number; url?: string; tlsCert?: string; tlsKey?: string; origins: string[] },
  addresses: Iface[] = interfaceAddresses(),
  readable: (file: string) => boolean = canRead,
): Listen {
  if (!Number.isInteger(o.port) || o.port < 1 || o.port > 65535) throw new Error("--port must be a port number from 1 to 65535")
  // An --origin at one of this machine's network addresses is the app served from here to that
  // network, and a browser on another machine of it reaches the runner only there. So when
  // neither --host nor --url says where, the runner listens on every network, as --host 0.0.0.0
  // does, or :: for an IPv6 origin
  const lan = o.host === undefined && o.url === undefined ? networkOrigin(o.origins, addresses) : null
  const host = lan ? (hostnameOf(lan)?.includes(":") ? "::" : "0.0.0.0") : parseHost(o.host ?? "127.0.0.1")
  if (!o.tlsCert !== !o.tlsKey) throw new Error("--tls-cert and --tls-key go together: give both, or neither")
  let tls: Listen["tls"]
  if (o.tlsCert && o.tlsKey) {
    for (const [option, file] of [
      ["--tls-cert", o.tlsCert],
      ["--tls-key", o.tlsKey],
    ]) {
      if (!readable(file)) throw new Error(`Cannot read ${file}, the file ${option} names`)
    }
    tls = { cert: o.tlsCert, key: o.tlsKey }
  }
  const url = o.url ? parseUrl(o.url) : defaultUrl({ host, port: o.port, tls: !!tls, origins: o.origins, addresses })
  const listen: Listen = tls ? { host, port: o.port, url, tls } : { host, port: o.port, url }
  return lan ? { ...listen, origin: lan } : listen
}

/** what the start-up output shows: the URL, and where the runner listens when the URL does not say */
export function listeningLine(l: Listen): string {
  if (isAnyAddress(l.host)) return `${l.url} (all networks${l.origin ? `, for the app at ${l.origin}` : ""})`
  const u = new URL(l.url)
  const port = Number(u.port || (u.protocol === "https:" ? 443 : 80))
  return hostnameOf(l.url) === l.host.toLowerCase() && port === l.port ? l.url : `${l.url} (on ${urlHost(l.host)}:${l.port})`
}

/** the warning for a runner that a network reaches without TLS; null when nothing crosses one in the clear */
export function exposureWarning(l: Listen): string | null {
  if (isLoopback(l.host) || l.tls) return null
  const where = isAnyAddress(l.host) ? "every network this machine is on" : l.host
  return [
    `The runner listens on ${where} without TLS.`,
    "Anyone there who has the pairing code can use the sandbox, and the code, the terminals and",
    "the editor cross the network unencrypted. That is fine on a home network you trust. On any",
    "other, give the runner --tls-cert and --tls-key, or put an HTTPS proxy in front of it.",
  ].join("\n")
}
