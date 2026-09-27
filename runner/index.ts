/**
 * Switchyard sandbox runner.
 *
 *   bun run runner                    start on ws://127.0.0.1:4839
 *   bun run runner --origin https://your-app.vercel.app
 *
 * Starts a Docker-in-Docker sandbox on this machine and lets the Switchyard web app open
 * a terminal in it, run task checks and reset it. Ctrl-C removes the sandbox.
 */
import crypto from "node:crypto"
import fs from "node:fs"
import os from "node:os"
import path from "node:path"
import { parseArgs } from "node:util"

import { DEFAULT_RUNNER_PORT } from "../src/learn/engine/protocol"
import { Docker } from "./docker"
import { Sandbox } from "./sandbox"
import { startServer } from "./server"

const VERSION = "0.1.0"

const HELP = `Switchyard sandbox runner ${VERSION}

Usage: bun run runner [options]

Options:
  --port <n>          port on 127.0.0.1 (default ${DEFAULT_RUNNER_PORT})
  --origin <url>      also accept the app from this origin (repeatable), for example
                      https://switchyard.vercel.app. localhost is always accepted.
  --app-url <url>     app address used in the pairing link (default http://localhost:5173)
  --image <ref>       Docker-in-Docker base image (default docker:dind)
  --memory <MiB>      sandbox memory limit (default 2048)
  --cpus <n>          sandbox CPU limit (default 2)
  --ports <list>      sandbox ports published on 127.0.0.1, e.g. 8080-8089,9090
  --idle <minutes>    remove the sandbox after this long with no app connected (default 60, 0 = never)
  --new-token         forget the saved pairing code and make a new one
  -h, --help          show this help
`

const c = {
  dim: (s: string) => `\x1b[2m${s}\x1b[0m`,
  bold: (s: string) => `\x1b[1m${s}\x1b[0m`,
  green: (s: string) => `\x1b[32m${s}\x1b[0m`,
  red: (s: string) => `\x1b[31m${s}\x1b[0m`,
  cyan: (s: string) => `\x1b[36m${s}\x1b[0m`,
}

function parsePorts(s: string) {
  const out = new Set<number>()
  for (const part of s.split(",").map((x) => x.trim()).filter(Boolean)) {
    const [a, b] = part.split("-").map(Number)
    for (let p = a; p <= (b || a); p++) if (p > 0 && p < 65536) out.add(p)
  }
  return [...out]
}

function loadToken(fresh: boolean) {
  const dir = path.join(process.env.XDG_CONFIG_HOME ?? path.join(os.homedir(), ".config"), "switchyard")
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
  const { values } = parseArgs({
    options: {
      port: { type: "string", default: String(DEFAULT_RUNNER_PORT) },
      origin: { type: "string", multiple: true, default: [] },
      "app-url": { type: "string", default: "http://localhost:5173" },
      image: { type: "string", default: "docker:dind" },
      memory: { type: "string", default: "2048" },
      cpus: { type: "string", default: "2" },
      ports: { type: "string", default: "8080-8089,9090" },
      idle: { type: "string", default: "60" },
      "new-token": { type: "boolean", default: false },
      help: { type: "boolean", short: "h", default: false },
    },
  })
  if (values.help) {
    process.stdout.write(HELP)
    return
  }

  const log = (s: string) => console.log(`${c.dim(new Date().toLocaleTimeString())} ${s}`)
  const docker = new Docker()
  let engine: { Version: string }
  try {
    engine = await docker.negotiate()
  } catch (e) {
    console.error(c.red(`Cannot reach Docker at ${docker.describe()}: ${(e as Error).message}`))
    console.error("Start Docker (Docker Desktop, OrbStack, or the docker service) and try again.")
    process.exit(1)
  }

  const port = Number(values.port)
  const token = loadToken(values["new-token"])
  const origins = [...values.origin, ...(process.env.SWITCHYARD_ORIGINS ?? "").split(",")].map((o) => o.trim().replace(/\/$/, "")).filter(Boolean)
  const sandbox = new Sandbox(
    docker,
    {
      baseImage: values.image,
      imageRepo: "switchyard-sandbox",
      name: "switchyard-sandbox",
      memoryMb: Number(values.memory),
      cpus: Number(values.cpus),
      ports: parsePorts(values.ports),
    },
    log,
  )

  await sandbox.removeStale()
  try {
    await startServer(sandbox, { port, token, origins, version: VERSION, idleMinutes: Number(values.idle) }, log)
  } catch (e) {
    console.error(c.red(`Cannot listen on 127.0.0.1:${port}: ${(e as Error).message}`))
    process.exit(1)
  }

  const appUrl = values["app-url"].replace(/\/$/, "")
  console.log(`
${c.bold("Switchyard sandbox runner")} ${c.dim(VERSION)}
  Docker        ${engine.Version} ${c.dim(`at ${docker.describe()}`)}
  Listening     ws://127.0.0.1:${port}
  Pairing code  ${c.cyan(token)}
  Pair link     ${c.cyan(`${appUrl}/#/sandbox?pair=${token}${port === DEFAULT_RUNNER_PORT ? "" : `&port=${port}`}`)}
${origins.length ? `  Also allows   ${origins.join(", ")}\n` : ""}
${c.dim("The sandbox starts when the app connects. Ctrl-C stops the runner and removes the sandbox.")}
`)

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
