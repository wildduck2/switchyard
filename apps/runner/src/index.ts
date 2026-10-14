/**
 * Switchyard sandbox runner.
 *
 *   bun run runner                    start on ws://127.0.0.1:4839
 *   bun run runner --origin https://your-app.vercel.app
 *   bun run runner --origin http://192.168.1.20:5173
 *                                     the app served from this machine, at its address on a
 *                                     network: the runner listens on the network too, for a
 *                                     browser on another machine of it
 *   bun run runner --host 0.0.0.0 --origin https://your-app.vercel.app
 *                                     the same for an app served from anywhere else
 *
 * Starts sandboxes from the profiles in sandboxes/ on this machine and lets the Switchyard
 * web app open terminals in them, run task checks and reset them. Ctrl-C removes them.
 */
import crypto from "node:crypto"
import fs from "node:fs"
import path from "node:path"
import { parseArgs } from "node:util"

import { findProfileRoot } from "@switchyard/kit/fs"
import { parsePorts } from "@switchyard/kit/profile"
import { DEFAULT_RUNNER_PORT } from "@switchyard/kit/protocol"
import { exposureWarning, hostCheck, type Listen, listeningLine, pairLink, resolveListen, urlHost } from "./address"
import { Docker } from "./docker"
import { loadProfiles } from "./profiles"
import { Sandbox } from "./sandbox"
import { startServer } from "./server"
import { configDir, fileStore } from "./settings"

// from package.json, so the version the runner reports can never drift from the one that was
// published; the bundler inlines it, so dist/runner.js carries no read at startup
import { version as VERSION } from "../package.json"

const HELP = `Switchyard sandbox runner ${VERSION}

Usage: bunx switchyard-runner [options]        (or "bun run runner" in a checkout)

Options:
  --port <n>          port to listen on (default ${DEFAULT_RUNNER_PORT})
  --host <address>    address to listen on (default 127.0.0.1, or every network when an
                      --origin is this machine's own address on one). 0.0.0.0 listens on
                      every network this machine is on, for a browser on another machine.
  --url <url>         the address browsers use for the runner, http(s)://host[:port], when
                      a proxy or a tunnel stands in front of it, or a VM's public address is
                      not one of its own (default: from --host)
  --tls-cert <file>   serve https and wss with this PEM certificate,
  --tls-key <file>    and this PEM key
  --origin <url>      also accept the app from this origin (repeatable), for example
                      https://switchyard.vercel.app. localhost is always accepted.
  --app-url <url>     app address used in the pairing link (default: the --origin, if
                      exactly one is given, else http://localhost:5173)
  --memory <MiB>      memory per sandbox node (default: the profile's)
  --cpus <n>          CPUs per sandbox node (default: the profile's)
  --ports <list>      node 1 ports published on the --host address, e.g. 8080-8089,9090
                      (default: the profile's)
  --idle <minutes>    remove the sandbox after this long with no app connected (default 60, 0 = never)
  --new-token         forget the saved pairing code and make a new one
  -v, --version       print the version and exit
  -h, --help          show this help

Environment:
  SWITCHYARD_HUB_USERNAME, SWITCHYARD_HUB_TOKEN
                      a Docker Hub user and access token for the sandbox's image cache,
                      which raises Docker Hub's pull limit above the anonymous one
`

const c = {
  dim: (s: string) => `\x1b[2m${s}\x1b[0m`,
  bold: (s: string) => `\x1b[1m${s}\x1b[0m`,
  green: (s: string) => `\x1b[32m${s}\x1b[0m`,
  red: (s: string) => `\x1b[31m${s}\x1b[0m`,
  yellow: (s: string) => `\x1b[33m${s}\x1b[0m`,
  cyan: (s: string) => `\x1b[36m${s}\x1b[0m`,
}

function loadToken(fresh: boolean) {
  const dir = configDir()
  const file = path.join(dir, "runner.json")
  if (!fresh) {
    try {
      const t = (JSON.parse(fs.readFileSync(file, "utf8")) as { token?: string }).token
      if (t && t.length >= 20) return t
    } catch {
      /* first run */
    }
  }
  const token = crypto.randomBytes(18).toString("base64url")
  fs.mkdirSync(dir, { recursive: true, mode: 0o700 })
  fs.writeFileSync(file, JSON.stringify({ token }, null, 2), { mode: 0o600 })
  return token
}

async function main() {
  // parseArgs throws on an option it does not know, and the stack trace it comes with points at a
  // line in the bundle, which tells the reader nothing and buries the one useful part: the name
  // they typed. So the message is kept and the trace is not.
  const { values } = (() => {
    try {
      return parseArgs({
        options: {
          port: { type: "string", default: String(DEFAULT_RUNNER_PORT) },
          host: { type: "string" },
          url: { type: "string" },
          "tls-cert": { type: "string" },
          "tls-key": { type: "string" },
          origin: { type: "string", multiple: true, default: [] },
          "app-url": { type: "string" },
          memory: { type: "string" },
          cpus: { type: "string" },
          ports: { type: "string" },
          idle: { type: "string", default: "60" },
          "new-token": { type: "boolean", default: false },
          version: { type: "boolean", short: "v", default: false },
          help: { type: "boolean", short: "h", default: false },
        },
      })
    } catch (e) {
      console.error(c.red((e as Error).message))
      console.error(`Run ${c.bold("bunx switchyard-runner --help")} to see the options.`)
      process.exit(1)
    }
  })()
  if (values.help) {
    process.stdout.write(HELP)
    return
  }
  // on its own line and nothing else, so `bunx switchyard-runner --version` can be read by a script
  if (values.version) {
    process.stdout.write(`${VERSION}\n`)
    return
  }

  const log = (s: string) => console.log(`${c.dim(new Date().toLocaleTimeString())} ${s}`)
  let profiles: ReturnType<typeof loadProfiles>
  try {
    profiles = loadProfiles(findProfileRoot(import.meta.dir))
  } catch (e) {
    console.error(c.red(`Cannot read the sandbox profiles: ${(e as Error).message}`))
    process.exit(1)
  }
  if (!profiles.size) {
    console.error(c.red("No sandbox profiles found in sandboxes/."))
    process.exit(1)
  }
  const origins = [...values.origin, ...(process.env.SWITCHYARD_ORIGINS ?? "").split(",")].map((o) => o.trim().replace(/\/$/, "")).filter(Boolean)
  let listen: Listen
  try {
    listen = resolveListen({ host: values.host, port: Number(values.port), url: values.url, tlsCert: values["tls-cert"], tlsKey: values["tls-key"], origins })
  } catch (e) {
    console.error(c.red((e as Error).message))
    process.exit(1)
  }
  const overrides = {
    memory: values.memory ? Number(values.memory) : undefined,
    cpus: values.cpus ? Number(values.cpus) : undefined,
    ports: values.ports ? parsePorts(values.ports) : undefined,
    host: listen.host,
  }
  if ((overrides.memory !== undefined && !(overrides.memory >= 128)) || (overrides.cpus !== undefined && !(overrides.cpus > 0))) {
    console.error(c.red("--memory must be at least 128 (MiB) and --cpus above 0."))
    process.exit(1)
  }

  const docker = new Docker()
  let engine: { Version: string }
  try {
    engine = await docker.negotiate()
  } catch (e) {
    console.error(c.red(`Cannot reach Docker at ${docker.describe()}: ${(e as Error).message}`))
    console.error("Start Docker (Docker Desktop, OrbStack, or the docker service) and try again.")
    process.exit(1)
  }

  const token = loadToken(values["new-token"])
  const sandbox = new Sandbox(docker, profiles, overrides, log, fileStore())

  await sandbox.removeStale()
  try {
    startServer(
      sandbox,
      { port: listen.port, host: listen.host, tls: listen.tls, hostOk: hostCheck(listen), token, origins, version: VERSION, idleMinutes: Number(values.idle) },
      log,
    )
  } catch (e) {
    console.error(c.red(`Cannot listen on ${urlHost(listen.host)}:${listen.port}: ${(e as Error).message}`))
    process.exit(1)
  }

  // A learner who passes --origin is using the app at that address, so that is where the pair
  // link has to point; printing localhost:5173 at them hands them a dead link. An explicit
  // --app-url still wins, for the case of several origins or a non-obvious one.
  const appUrl = (values["app-url"] ?? (origins.length === 1 ? origins[0] : "http://localhost:5173")).replace(/\/$/, "")
  console.log(`
${c.bold("Switchyard sandbox runner")} ${c.dim(VERSION)}
  Docker        ${engine.Version} ${c.dim(`at ${docker.describe()}`)}
  Listening     ${listeningLine(listen)}
  Profiles      ${[...profiles.values()].map(({ profile: p }) => `${p.name} ${c.dim(`(${p.title}, up to ${p.nodes.max} node${p.nodes.max === 1 ? "" : "s"})`)}`).join(", ")}
  Pairing code  ${c.cyan(token)}
  Pair link     ${c.cyan(pairLink(appUrl, token, listen.url))}
${origins.length ? `  Also allows   ${origins.join(", ")}\n` : ""}
${c.dim("A sandbox starts when a lesson needs one. Ctrl-C stops the runner and removes it.")}
`)
  const warning = exposureWarning(listen)
  if (warning) console.log(`${c.yellow(warning)}\n`)

  let stopping = false
  const stop = async () => {
    if (stopping) process.exit(1)
    stopping = true
    log("Removing the sandbox…")
    await sandbox.destroy()
    log(c.green("Done. Nothing was left running."))
    process.exit(0)
  }
  process.on("SIGINT", stop)
  process.on("SIGTERM", stop)
}

main().catch((e) => {
  console.error(c.red((e as Error).stack ?? String(e)))
  process.exit(1)
})
