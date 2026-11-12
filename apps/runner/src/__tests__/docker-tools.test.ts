import { expect, it } from "bun:test"
import fs from "node:fs"
import os from "node:os"
import path from "node:path"

import { findRoot } from "@switchyard/kit/fs"

import { loadProfiles } from "../profiles"

const linux = () => {
  const lp = loadProfiles(findRoot(import.meta.dir)).get("linux")
  if (!lp) throw new Error("the linux profile is missing")
  return lp
}
const tools = () => {
  const a = linux().addons.find((x) => x.addon.name === "docker-tools")
  if (!a) throw new Error("the docker-tools add-on is missing")
  return a
}

it("offers the Docker course's tools as an add-on of the Linux machine", () => {
  const a = tools().addon
  expect(a.title).toBe("Docker course tools")
  expect(a.ready.run).toBe("trivy --version")
})

it("installs each tool at the version the lessons were captured with, every download checked", () => {
  const s = tools().addon.install
  for (const pin of [
    "trivy/releases/download/v0.74.0/",
    "notation/releases/download/v1.3.2/",
    "cosign/releases/download/v3.0.6/",
    "yq/releases/download/v4.53.3/",
    "dl.k8s.io/release/v1.36.1/",
    "go-containerregistry/releases/download/v0.21.6/",
    "oras/releases/download/v1.3.0/",
    "actionlint/releases/download/v1.7.12/",
    "act/releases/download/v0.2.89/",
    "kind/releases/download/v0.33.0/",
    "docker-rootless-extras-29.8.1.tgz",
    "docker-bench-security/archive/154869da6418089decf7e1ab0cfca0e1cdfc5c49",
    "testcontainers-4.15.0-py3-none-any.whl",
    "@devcontainers/cli/-/cli-0.89.0.tgz",
    "docker-model-plugin_1.2.6",
    "mcp-gateway/releases/download/v0.44.1/",
    "docker-agent/releases/download/v1.145.0/",
    "sandbox-kit-spec/releases/download/v3.0.0-m.6/",
  ])
    expect(`${pin} ${s.includes(pin)}`).toBe(`${pin} true`)
  // every download goes through get, which checks a SHA-256
  expect(s).not.toMatch(/curl [^|\n]*https:/)
  // and skopeo, which publishes no binaries, at Ubuntu's version, held
  expect(s).toContain("skopeo=1.21.0~pre1-2build1")
  expect(s).toContain("apt-mark hold skopeo")
})

it("puts rootless mode beside the docker CLI, where its setup tool looks for it", () => {
  // dockerd-rootless-setuptool.sh runs "$BIN/docker context create", BIN being its own folder
  expect(tools().addon.install).toContain("--strip-components=1 -C /usr/bin")
  for (const p of ["/usr/bin/rootlesskit", "/usr/bin/dockerd-rootless.sh", "/usr/bin/dockerd-rootless-setuptool.sh"])
    expect(`${p} ${tools().addon.remove.includes(p)}`).toBe(`${p} true`)
})

it("puts back everything it installed when it is turned off", () => {
  const r = tools().addon.remove
  for (const p of [
    "/usr/local/bin/trivy",
    "/usr/local/bin/kind",
    "/opt/actions",
    "/opt/docker-bench-security",
    "/usr/local/libexec/docker/cli-plugins/docker-model",
    "/usr/local/lib/devcontainers-cli",
  ])
    expect(`${p} ${r.includes(p)}`).toBe(`${p} true`)
  expect(r).toContain("packages remove")
})

/** a file of the linux profile, and of the add-on */
const base = (name: string) => path.join(linux().dir, linux().profile.files ?? "", name)
const own = (name: string) => path.join(tools().dir, tools().addon.files ?? "", name)
const read = (f: string) => (fs.existsSync(f) ? fs.readFileSync(f, "utf8") : "")

/** a copy of a node's script in `dir`, with its absolute paths moved into `dir`, so it runs on this machine */
const moved = (file: string, dir: string, paths: string[]) => {
  let s = fs.readFileSync(file, "utf8")
  for (const p of paths) s = s.replaceAll(p, path.join(dir, p))
  const out = path.join(dir, path.basename(file))
  fs.writeFileSync(out, s, { mode: 0o755 })
  return out
}
/** a folder with bin/ for stubs, and the folders the moved paths need */
const scratch = (...dirs: string[]) => {
  const d = fs.mkdtempSync(path.join(os.tmpdir(), "sy-start-"))
  for (const sub of ["bin", ...dirs]) fs.mkdirSync(path.join(d, sub), { recursive: true })
  return d
}
const stub = (d: string, name: string, body: string) => fs.writeFileSync(path.join(d, "bin", name), `#!/bin/sh\n${body}\n`, { mode: 0o755 })
/** waits, up to 10 s, until `done` says so */
const until = async (done: () => boolean) => {
  const end = Date.now() + 10_000
  while (!done()) {
    if (Date.now() > end) throw new Error("gave up waiting")
    await Bun.sleep(20)
  }
}
it("takes the plugin folder off and leaves /usr/local/libexec, which the base has empty", () => {
  const line = tools()
    .addon.remove.split("\n")
    .find((l) => l.startsWith("rmdir ") && l.includes("/usr/local/libexec/docker"))
  expect(line).toBeDefined()
  const d = scratch("usr/local/libexec/docker/cli-plugins")
  try {
    fs.writeFileSync(path.join(d, "plugins.sh"), `${line}\n`)
    const script = moved(path.join(d, "plugins.sh"), d, ["/usr/local/libexec"])
    Bun.spawnSync(["/bin/sh", script], { env: { PATH: "/usr/bin:/bin" }, stdout: "ignore", stderr: "ignore" })
    expect(fs.existsSync(path.join(d, "usr/local/libexec/docker"))).toBe(false)
    expect(fs.existsSync(path.join(d, "usr/local/libexec"))).toBe(true)
  } finally {
    fs.rmSync(d, { recursive: true, force: true })
  }
})

const START = ["/usr/local/lib/sandbox/start.d", "/var/log/sandbox-start.log"]

it("runs each executable in start.d once as a node starts, its output in the start log", async () => {
  const d = scratch("run", "var/log", "usr/local/lib/sandbox/start.d")
  try {
    // root, with nothing to mount, and each pass of the loop that waits for dockerd counted
    stub(d, "id", "echo 0")
    stub(d, "mount", "exit 0")
    stub(d, "mountpoint", "exit 1")
    stub(d, "sleep", `echo >>"${d}/passes"; exec /bin/sleep "$@"`)
    fs.writeFileSync(`${d}/usr/local/lib/sandbox/start.d/service`, `#!/bin/sh\necho ran >>"${d}/service"\necho started\n`, { mode: 0o755 })
    fs.writeFileSync(`${d}/usr/local/lib/sandbox/start.d/notes`, `#!/bin/sh\necho ran >>"${d}/notes"\n`, { mode: 0o644 })
    const script = moved(base("usr/local/bin/sandbox-dockerd"), d, [...START, "/run/sandbox-dockerd"])
    const p = Bun.spawn(["/bin/sh", script, "supervise"], { env: { PATH: `${d}/bin:/usr/bin:/bin` }, stdout: "ignore", stderr: "ignore" })
    try {
      // no dockerd on the PATH, so the loop waits for it: three passes, and the service has not run again
      await until(() => read(`${d}/var/log/sandbox-start.log`) !== "" && read(`${d}/passes`).length >= 3)
    } finally {
      p.kill()
      await p.exited
    }
    expect(read(`${d}/service`)).toBe("ran\n")
    expect(read(`${d}/var/log/sandbox-start.log`)).toBe("started\n")
    expect(read(`${d}/notes`)).toBe("")
  } finally {
    fs.rmSync(d, { recursive: true, force: true })
  }
}, 20_000)

it("starts the services again after the reset's sweep has ended them, before VS Code", () => {
  const d = scratch("run", "var/log", "proc", "usr/local/lib/sandbox/start.d")
  try {
    // each step the reset takes, in the order it takes them; none touches this machine
    for (const [name, body] of [
      ["sandbox-editor", "editor $1"],
      ["ps", "ps"],
      ["find", "find"],
      ["install", "install"],
      ["umount", "umount $2"],
    ])
      stub(d, name, `echo "${body}" >>"${d}/steps"`)
    // the mounts the script reads are this file, not the machine's: what a lesson mounted in the
    // folders the sweep empties goes, deepest first, and the machine's own mounts stay. Against
    // /proc/mounts the step depended on the machine -- a tmpfs on /tmp, which a Linux image may
    // well have and a Mac has not, is a mount under /tmp like a lesson's
    fs.writeFileSync(`${d}/proc/mounts`, "/dev/vda1 / ext4 rw 0 0\noverlay /home/learner/lab/box overlay rw 0 0\ntmpfs /tmp/scratch tmpfs rw 0 0\n")
    fs.writeFileSync(`${d}/usr/local/lib/sandbox/start.d/service`, `#!/bin/sh\necho service >>"${d}/steps"\n`, { mode: 0o755 })
    const script = moved(base("usr/local/bin/sandbox-reset"), d, [...START, "/run/sandbox-dockerd.pid", "/proc/mounts"])
    Bun.spawnSync(["/bin/sh", script], { env: { PATH: `${d}/bin:/usr/bin:/bin` }, stdout: "ignore", stderr: "ignore" })
    expect(read(`${d}/steps`)).toBe("editor stop\nps\numount /tmp/scratch\numount /home/learner/lab/box\nfind\ninstall\nservice\neditor start\n")
  } finally {
    fs.rmSync(d, { recursive: true, force: true })
  }
})

it("starts sshd and the GitHub API stand-in when they are not running, however often its start program runs", async () => {
  const d = scratch("run", "var/log", "usr/sbin")
  try {
    // sshd daemonizes, and pgrep finds it under PID 1 once it has; the stand-in answers once it runs
    stub(d, "pgrep", `echo "pgrep $*" >>"${d}/calls"; [ -f "${d}/sshd-up" ]`)
    fs.writeFileSync(`${d}/usr/sbin/sshd`, `#!/bin/sh\necho "sshd $*" >>"${d}/calls"; touch "${d}/sshd-up"\n`, { mode: 0o755 })
    stub(d, "curl", `[ -f "${d}/api-up" ]`)
    stub(d, "setsid", 'exec "$@"')
    stub(d, "github-api", `echo github-api >>"${d}/calls"; touch "${d}/api-up"`)
    const hook = moved(own("usr/local/lib/sandbox/start.d/docker-tools"), d, ["/usr/sbin/sshd", "/run/sshd", "/var/log/"])
    const run = () => Bun.spawnSync(["/bin/sh", hook], { env: { PATH: `${d}/bin:/usr/bin:/bin` }, stdout: "pipe", stderr: "pipe" })
    expect(run().exitCode).toBe(0)
    await until(() => fs.existsSync(`${d}/api-up`))
    expect(fs.existsSync(`${d}/run/sshd`)).toBe(true)
    expect(run().exitCode).toBe(0)
    expect(read(`${d}/calls`)).toBe(`pgrep -x -P 1 sshd\nsshd -E ${d}/var/log/sshd.log\ngithub-api\npgrep -x -P 1 sshd\n`)
  } finally {
    fs.rmSync(d, { recursive: true, force: true })
  }
}, 20_000)

it("starts its services as it installs, for the nodes already running, and stops them first as it is removed", () => {
  const a = tools().addon
  expect(a.install.trimEnd().split("\n").at(-1)).toBe("/usr/local/lib/sandbox/start.d/docker-tools")
  // the runner deletes the add-on's files before its remove runs: the stand-in is found by its
  // command line, as node runs it, and sshd by name under PID 1
  const stop = ["pkill -x -P 1 sshd || true", "pkill -x -f 'node /usr/local/bin/github-api' || true"]
  for (const line of stop) expect(a.remove.indexOf(line)).toBeGreaterThan(-1)
  expect(Math.max(...stop.map((l) => a.remove.indexOf(l)))).toBeLessThan(a.remove.indexOf("packages remove"))
  expect(a.remove).toContain("rmdir /usr/local/lib/sandbox/start.d 2>/dev/null || true")
  expect(tools().files.find((f) => f.name === "usr/local/lib/sandbox/start.d/docker-tools")?.mode).toBe(0o755)
  // ssh between nodes is the learner's, by key alone
  expect(read(own("etc/ssh/sshd_config.d/switchyard.conf"))).toBe(
    "# ssh between the sandbox's nodes: the learner's, by key alone\nPermitRootLogin no\nPasswordAuthentication no\nKbdInteractiveAuthentication no\nAllowUsers learner\n",
  )
})

/** the lines of a script from the one that starts with `from` up to the one before `to` */
const lines = (script: string, from: string, to: string) => {
  const all = script.split("\n")
  const i = all.findIndex((l) => l.startsWith(from))
  const j = all.findIndex((l, n) => n > i && l.startsWith(to))
  if (i < 0 || j < 0) throw new Error(`no lines from "${from}" to "${to}"`)
  return all.slice(i, j).join("\n")
}

/** install's lines from the one that starts with `from` up to the one before `to` */
const block = (from: string, to: string) => lines(tools().addon.install, from, to)

it("gives every node the same ssh key pair and host key, made once in the add-on's cache, when two install at once", async () => {
  const d = scratch("a/etc/ssh", "a/home/learner", "b/etc/ssh", "b/home/learner", "cache")
  try {
    // ssh-keygen takes a moment, and writes a key and its .pub that say which call made them
    stub(
      d,
      "ssh-keygen",
      `while [ $# -gt 0 ]; do [ "$1" = -f ] && f=$2; shift; done; echo "keygen \${f#${d}/}" >>"${d}/calls"; /bin/sleep 0.3; echo "key $$" >"$f"; echo "ssh-ed25519 pub$$ switchyard" >"$f.pub"`,
    )
    // install as root runs it, without the owners and modes, which are the node's
    stub(
      d,
      "install",
      'd=0; while [ $# -gt 0 ]; do case $1 in -d) d=1; shift ;; -m | -o | -g) shift 2 ;; *) break ;; esac; done; if [ $d = 1 ]; then mkdir -p "$@"; else cat "$1" >"$2"; fi',
    )
    const keys = block("# ssh between nodes, as the learner", "# sshd and the GitHub API stand-in")
    const runs = ["a", "b"].map((n) => {
      fs.writeFileSync(`${d}/${n}/keys`, keys)
      const script = moved(`${d}/${n}/keys`, `${d}/${n}`, ["/etc/ssh/", "/home/learner/"])
      return Bun.spawn(["/bin/sh", "-e", script], { env: { PATH: `${d}/bin:/usr/bin:/bin`, SANDBOX_CACHE: `${d}/cache` }, stdout: "pipe", stderr: "pipe" })
    })
    expect(await Promise.all(runs.map((p) => p.exited))).toEqual([0, 0])
    expect(read(`${d}/calls`)).toBe("keygen cache/ssh/id_ed25519\nkeygen cache/ssh/ssh_host_ed25519_key\n")
    const k = `${d}/cache/ssh`
    for (const n of ["a", "b"]) {
      expect(read(`${d}/${n}/etc/ssh/ssh_host_ed25519_key`)).toBe(read(`${k}/ssh_host_ed25519_key`))
      expect(read(`${d}/${n}/etc/ssh/ssh_host_ed25519_key.pub`)).toBe(read(`${k}/ssh_host_ed25519_key.pub`))
      expect(read(`${d}/${n}/home/learner/.ssh/id_ed25519`)).toBe(read(`${k}/id_ed25519`))
      expect(read(`${d}/${n}/home/learner/.ssh/id_ed25519.pub`)).toBe(read(`${k}/id_ed25519.pub`))
      expect(read(`${d}/${n}/home/learner/.ssh/authorized_keys`)).toBe(read(`${k}/id_ed25519.pub`))
      // every node trusts the one host key, by any node's name
      expect(read(`${d}/${n}/home/learner/.ssh/known_hosts`)).toBe(`node* ${read(`${k}/ssh_host_ed25519_key.pub`).split(" ").slice(0, 2).join(" ")}\n`)
    }
    expect(fs.existsSync(`${k}.lock`)).toBe(false)
  } finally {
    fs.rmSync(d, { recursive: true, force: true })
  }
}, 20_000)

it("takes the keys off the node as it is removed, and leaves them in the cache for the next install", () => {
  const r = tools().addon.remove
  expect(r).toContain("rm -rf /home/learner/.ssh /etc/ssh/ssh_host_ed25519_key /etc/ssh/ssh_host_ed25519_key.pub\n")
  // the cache's name, which the packages pre-filter tells this add-on's claims by, and no path in it
  expect(r.match(/\$\{?SANDBOX_CACHE[^}\s"]*\}?/g)).toEqual(["${SANDBOX_CACHE##*/}"])
})

it("ends an authorization plugin and the NFS clients first in the Docker add-on's reset, before it removes the rest", () => {
  const r = linux().addons.find((x) => x.addon.name === "docker")?.addon.reset ?? ""
  const auth = r.indexOf(`jq -e '."authorization-plugins" // empty' /etc/docker/daemon.json`)
  const nfs = r.indexOf("nfs*) docker ps -q --filter volume=")
  expect(auth).toBeGreaterThan(-1)
  expect(nfs).toBeGreaterThan(auth)
  expect(r.indexOf("docker ps -aq | xargs -r docker rm -f")).toBeGreaterThan(nfs)
})

it("removes the containers that use NFS before a node goes, when the node has Docker", () => {
  const stop = linux().profile.stop ?? ""
  expect(stop.startsWith("command -v docker >/dev/null || exit 0\n")).toBe(true)
  expect(stop).toContain("nfs*) docker ps -q --filter volume=")
})

it("resets what the Docker course's lessons make beyond Docker's objects, in the learner's home and root's", () => {
  const r = tools().addon.reset ?? ""
  for (const p of [
    "/home/learner/.docker",
    "/home/learner/.kube",
    "/home/learner/.cache/act",
    "/home/learner/.local/share/docker",
    "/home/learner/.local/share/docker-data",
    "/root/.docker",
    "/root/.kube",
  ])
    expect(`${p} ${r.includes(p)}`).toBe(`${p} true`)
  // mounts in ~/lab, /mnt and other users' homes; the base's reset empties ~/lab and /tmp, kills
  // what is left of the lessons' processes, and starts the services again, after this
  expect(r).toContain(`awk '$2 ~ "^/(home/learner/lab|mnt)(/|$)" || ($2 ~ "^/home/" && $2 !~ "^/home/learner(/|$)") {print $2}' /proc/mounts`)
  expect(r).not.toContain("/root/lab")
  expect(r).not.toContain("github-api")
  expect(r).not.toContain("pgrep -v -u 0")
  // the accounts as the install found them, and never the learner's home
  expect(tools().addon.install).toContain("cp /etc/passwd /etc/group /etc/shadow /etc/subuid /etc/subgid /usr/local/share/sandbox/docker-tools/\n")
  expect(r).toContain('[ "$h" = /home/learner ] || grep -qxF')
  expect(tools().addon.remove).toContain("rm -rf /usr/local/share/sandbox/docker-tools\n")
})

it("kills the processes of users the lessons added and the learner's rootless daemons, and no one else's", () => {
  const d = scratch("proc")
  try {
    const procs: [number, number, string][] = [
      [1, 0, "/sbin/docker-init"],
      [10, 0, "/usr/bin/dockerd"],
      [20, 1000, "/usr/bin/zsh"],
      [21, 1000, "/usr/bin/rootlesskit"],
      [22, 1000, "/usr/bin/dockerd"],
      [23, 1000, "/usr/bin/containerd-shim-runc-v2"],
      [24, 1000, "/usr/bin/node"],
      [30, 1001, "/usr/bin/sleep"],
      [31, 100000, "/usr/sbin/nginx"],
    ]
    for (const [pid, uid, exe] of procs) {
      fs.mkdirSync(`${d}/proc/${pid}`)
      fs.writeFileSync(`${d}/proc/${pid}/status`, `Name:\tx\nUid:\t${uid}\t${uid}\t${uid}\t${uid}\n`)
      fs.symlinkSync(exe, `${d}/proc/${pid}/exe`)
    }
    const block = lines(tools().addon.reset ?? "", "# every process of a user a lesson added", "for ns in ")
    fs.writeFileSync(`${d}/kills`, `kill() { shift; echo "$@" >>"${d}/killed"; }\n${block}\n`)
    const script = moved(`${d}/kills`, d, ["/proc/"])
    const r = Bun.spawnSync(["/bin/sh", script], { env: { PATH: "/usr/bin:/bin" }, stderr: "pipe" })
    expect(r.stderr.toString()).toBe("")
    expect(
      read(`${d}/killed`)
        .split("\n")
        .filter(Boolean)
        .map(Number)
        .sort((a, b) => a - b),
    ).toEqual([21, 22, 23, 30, 31])
  } finally {
    fs.rmSync(d, { recursive: true, force: true })
  }
})

it("sets up a login shell as the Docker course's machine did: the Hub cache for Model Runner, no telemetry, ssh -n", () => {
  const bin = fs.mkdtempSync(path.join(os.tmpdir(), "sy-tools-sh-"))
  try {
    // the name `mirror` resolves as in a node; ssh prints what it was given
    fs.writeFileSync(path.join(bin, "getent"), "#!/bin/sh\necho '172.19.0.2      mirror'\n", { mode: 0o755 })
    fs.writeFileSync(path.join(bin, "ssh"), '#!/bin/sh\necho "ssh $*"\n', { mode: 0o755 })
    const file = path.join(tools().dir, "files/etc/profile.d/docker-tools.sh")
    const r = Bun.spawnSync(
      ["/bin/sh", "-c", '. "$1"; echo "$MODEL_RUNNER_REGISTRY_MIRRORS $TELEMETRY_ENABLED"; ssh node2 docker info </dev/null', "sh", file],
      {
        env: { PATH: `${bin}:/usr/bin:/bin` },
        stderr: "pipe",
      },
    )
    // with its input not a terminal, as in a script, ssh is left as it is
    expect(`${r.stdout}${r.stderr}`).toBe("http://172.19.0.2:5000 false\nssh node2 docker info\n")
    expect(fs.readFileSync(file, "utf8")).toContain('if [ "$words" -gt 1 ]; then command ssh -n "$@"; else command ssh "$@"; fi')
  } finally {
    fs.rmSync(bin, { recursive: true, force: true })
  }
})
