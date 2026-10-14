import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** validate, then reload for the short list or restart for everything */
export function DaemonReloadRestart({ caption }: { caption?: string }) {
  const reload = [
    "debug, labels",
    "live-restore, shutdown-timeout",
    "registry-mirrors, insecure-registries",
    "max-concurrent-*, max-download-attempts",
    "runtimes, authorization-plugins, features",
  ]
  const restart = ["log-driver, log-opts, log-level", "data-root, storage-driver", "default-address-pools, bip, dns", "proxies, hosts", "everything else"]
  return (
    <Figure
      viewBox="0 0 760 330"
      label="Check daemon.json with dockerd --validate. A reload, which is SIGHUP, applies debug, labels, live-restore, shutdown-timeout, registry mirrors, insecure registries and a few more while the same process keeps running; every other option, such as log options, data-root, address pools and proxies, needs a restart"
      caption={caption}
    >
      <Box x={10} y={132} w={150} h={64} tone="plain" label="daemon.json" sub="/etc/docker" mono />
      <Arrow
        points={[
          [162, 164],
          [196, 164],
        ]}
      />
      <Box x={198} y={132} w={170} h={64} tone="accent" label="dockerd --validate" sub="configuration OK" mono />
      <Arrow
        points={[
          [370, 150],
          [395, 150],
          [395, 82],
          [418, 82],
        ]}
        label="reload"
        labelAt={[366, 116]}
      />
      <Arrow
        points={[
          [370, 178],
          [395, 178],
          [395, 248],
          [418, 248],
        ]}
        label="restart"
        labelAt={[362, 214]}
      />
      <Box x={420} y={10} w={330} h={148} tone="success" label="reload: SIGHUP" align="top" mono />
      {reload.map((l, i) => (
        <Text key={l} x={436} y={50 + i * 20} anchor="start" mono size={11.5}>
          {l}
        </Text>
      ))}
      <Box x={420} y={172} w={330} h={148} tone="warning" label="restart" align="top" mono />
      {restart.map((l, i) => (
        <Text key={l} x={436} y={212 + i * 20} anchor="start" mono size={11.5}>
          {l}
        </Text>
      ))}
      <Text x={190} y={236} muted size={11}>
        reload: same process, containers untouched
      </Text>
      <Text x={190} y={254} muted size={11}>
        and options not listed are ignored
      </Text>
      <Text x={190} y={286} muted size={11}>
        a broken file: a reload keeps the old
      </Text>
      <Text x={190} y={304} muted size={11}>
        settings, a restart does not start
      </Text>
    </Figure>
  )
}

/** stop, copy, point, start; containerd's own root on a packaged install */
export function DataRootMove({ caption }: { caption?: string }) {
  const steps = [
    { n: "1 stop", sub: "daemon and docker.socket" },
    { n: "2 copy", sub: "rsync -aHAX" },
    { n: "3 point", sub: "data-root in daemon.json" },
    { n: "4 start", sub: "check docker info" },
  ]
  return (
    <Figure
      viewBox="0 0 760 300"
      label="Moving the data root: stop the daemon, copy /var/lib/docker to the new disk with rsync, set data-root in daemon.json, start the daemon and check docker info. The old directory stays until you remove it. On an installation from packages, images live in containerd's root, /var/lib/containerd, which data-root does not move"
      caption={caption}
    >
      {steps.map((s, i) => (
        <g key={s.n}>
          <Box x={10 + i * 190} y={16} w={170} h={60} tone={i === 1 ? "accent" : "plain"} label={s.n} sub={s.sub} />
          {i < 3 && (
            <Arrow
              points={[
                [182 + i * 190, 46],
                [198 + i * 190, 46],
              ]}
            />
          )}
        </g>
      ))}
      <Box x={10} y={118} w={300} h={84} tone="muted" label="/var/lib/docker" sub="the old root: remove it once you are sure" mono />
      <Arrow
        points={[
          [312, 160],
          [446, 160],
        ]}
        label="rsync -aHAX"
        labelAt={[379, 145]}
      />
      <Box x={450} y={118} w={300} h={84} tone="success" label="/mnt/docker-data" sub="containers, volumes, network, buildkit" mono />
      <Box
        x={10}
        y={226}
        w={740}
        h={60}
        tone="warning"
        dashed
        label="/var/lib/containerd"
        sub="images and snapshots on an installation from packages: move them with root in /etc/containerd/config.toml"
        mono
      />
    </Figure>
  )
}

/** the default pools overlap private ranges; a pool of your own hands out /24s in order */
export function AddressPools({ caption }: { caption?: string }) {
  const defaults = ["172.17.0.0/16", "172.18.0.0/16", "…172.31.0.0/16", "192.168.0.0/20…"]
  const pool = [
    { s: "10.201.0.0/24", n: "bridge" },
    { s: "10.201.1.0/24", n: "api" },
    { s: "10.201.2.0/24", n: "backend" },
    { s: "…", n: "free" },
  ]
  return (
    <Figure
      viewBox="0 0 760 300"
      label="The default pools hand out 172.17.0.0/16 to 172.31.0.0/16, then /20s of 192.168.0.0/16, which can overlap an office VPN on 172.16.0.0/12. With default-address-pools set to 10.201.0.0/16 and size 24, the default bridge takes 10.201.0.0/24 and each new network the next /24"
      caption={caption}
    >
      <Text x={10} y={18} anchor="start" bold size={13}>
        Default pools
      </Text>
      {defaults.map((d, i) => (
        <Box key={d} x={10 + i * 185} y={34} w={175} h={44} tone="muted" label={d} mono />
      ))}
      <Box x={10} y={88} w={545} h={36} tone="danger" dashed label="office VPN: 172.16.0.0/12" mono />
      <Text x={655} y={106} muted size={11}>
        a clash waiting to happen
      </Text>
      <Text x={10} y={160} anchor="start" bold mono size={12.5}>
        {'"default-address-pools": [{"base": "10.201.0.0/16", "size": 24}]'}
      </Text>
      {pool.map((p, i) => (
        <Box key={p.s} x={10 + i * 185} y={178} w={175} h={56} tone={p.n === "free" ? "plain" : "success"} label={p.s} sub={p.n} mono />
      ))}
      <Text x={380} y={262} muted size={11}>
        256 networks of 254 addresses; existing networks keep their subnets until recreated
      </Text>
    </Figure>
  )
}

/** Hub pulls try the mirror, then Hub; other registries are direct; insecure ones skip TLS checks */
export function RegistryMirrorFlow({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 300"
      label="docker pull nginx goes from dockerd to the mirror first, which fetches from Docker Hub on a miss; if no mirror answers, dockerd pulls from Hub directly. docker pull ghcr.io/org/api goes straight to ghcr.io, and a registry listed in insecure-registries is reached over plain HTTP"
      caption={caption}
    >
      <Box x={10} y={40} w={200} h={52} tone="plain" label="docker pull nginx" mono />
      <Box x={10} y={124} w={200} h={52} tone="plain" label="pull ghcr.io/org/api" mono />
      <Box x={10} y={208} w={200} h={52} tone="plain" label="push node1:5000/…" mono />
      <Arrow
        points={[
          [212, 66],
          [262, 66],
          [262, 130],
          [288, 130],
        ]}
      />
      <Arrow
        points={[
          [212, 150],
          [288, 150],
        ]}
      />
      <Arrow
        points={[
          [212, 234],
          [262, 234],
          [262, 170],
          [288, 170],
        ]}
      />
      <Box x={290} y={110} w={140} h={80} tone="strong" label="dockerd" mono />
      <Arrow
        points={[
          [432, 124],
          [462, 124],
          [462, 42],
          [508, 42],
        ]}
      />
      <Box x={510} y={16} w={240} h={52} tone="accent" label="mirror:5000" sub="registry-mirrors: Docker Hub only" mono />
      <Arrow
        points={[
          [630, 70],
          [630, 96],
        ]}
        label="miss"
        labelAt={[656, 83]}
      />
      <Box x={510} y={98} w={240} h={48} tone="muted" label="Docker Hub" mono />
      <Arrow
        points={[
          [432, 150],
          [486, 150],
          [486, 122],
          [508, 122],
        ]}
        dashed
      />
      <Text x={515} y={161} anchor="start" muted size={11}>
        no mirror answers: straight to Hub
      </Text>
      <Arrow
        points={[
          [432, 176],
          [474, 176],
          [474, 196],
          [508, 196],
        ]}
      />
      <Box x={510} y={176} w={240} h={40} tone="muted" label="ghcr.io" mono />
      <Arrow
        points={[
          [432, 186],
          [450, 186],
          [450, 252],
          [508, 252],
        ]}
        label="HTTP"
        labelAt={[478, 242]}
      />
      <Box x={510} y={228} w={240} h={52} tone="warning" label="node1:5000" sub="insecure-registries" mono />
    </Figure>
  )
}

/** without live restore the daemon stops containers and restart policies decide; with it they keep running */
export function DaemonRestartContainers({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 290"
      label="Without live restore, the stopping daemon sends each container its stop signal and kills it after its stop timeout, then the starting daemon restarts containers by policy: always, unless-stopped unless stopped by hand, on-failure if the exit code was not 0. With live restore, containers keep running through the restart while published ports pause, and the new daemon reconnects to them"
      caption={caption}
    >
      <Text x={10} y={16} anchor="start" bold size={13}>
        Without live restore
      </Text>
      <Box x={10} y={30} w={160} h={64} tone="plain" label="dockerd stops" mono />
      <Arrow
        points={[
          [172, 62],
          [196, 62],
        ]}
      />
      <Box x={198} y={30} w={250} h={64} tone="warning" label="each container stops" sub="stop signal, then SIGKILL" />
      <Arrow
        points={[
          [450, 62],
          [474, 62],
        ]}
      />
      <Box x={476} y={30} w={274} h={64} tone="success" label="dockerd starts" sub="restart policies decide" mono />
      {[
        ["always", "comes back"],
        ["unless-stopped", "unless stopped by hand"],
        ["on-failure", "if exit code ≠ 0"],
        ["no", "stays exited"],
      ].map(([p, what], i) => (
        <g key={p}>
          <Text x={486} y={112 + i * 17} anchor="start" mono size={11}>
            {p}
          </Text>
          <Text x={596} y={112 + i * 17} anchor="start" muted size={11}>
            {what}
          </Text>
        </g>
      ))}
      <Text x={10} y={196} anchor="start" bold size={13}>
        With live restore
      </Text>
      <Box x={10} y={210} w={160} h={64} tone="plain" label="dockerd stops" mono />
      <Arrow
        points={[
          [172, 242],
          [196, 242],
        ]}
      />
      <Box x={198} y={210} w={250} h={64} tone="success" label="containers keep running" sub="their shims hold them; ports pause" />
      <Arrow
        points={[
          [450, 242],
          [474, 242],
        ]}
      />
      <Box x={476} y={210} w={274} h={64} tone="success" label="dockerd starts" sub="reconnects: same PIDs" mono />
    </Figure>
  )
}

/** which tool answers which question about the daemon */
export function DaemonDebugTools({ caption }: { caption?: string }) {
  const rows = [
    { q: "It fails or will not start", tool: "the daemon's log", how: "journalctl -u docker.service", where: "sandbox-dockerd logs" },
    { q: "What are clients asking it?", tool: "debug mode", how: '"debug": true, then reload', where: "level=debug request-url=…" },
    { q: "It hangs", tool: "a stack dump", how: "kill -USR1 $(pidof dockerd)", where: "goroutine-stacks-….log" },
  ]
  return (
    <Figure
      viewBox="0 0 760 250"
      label="For a daemon that fails or will not start, read its log with journalctl or sandbox-dockerd logs. To see what clients ask of it, turn on debug and reload, and read the API requests in the log. For a daemon that hangs, send SIGUSR1 and read the goroutine stacks file it writes"
      caption={caption}
    >
      {rows.map((r, i) => {
        const y = 12 + i * 78
        return (
          <g key={r.q}>
            <Box x={10} y={y} w={230} h={64} tone="muted" label={r.q} />
            <Arrow
              points={[
                [242, y + 32],
                [264, y + 32],
              ]}
            />
            <Box x={266} y={y} w={244} h={64} tone="accent" label={r.tool} sub={r.how} />
            <Arrow
              points={[
                [512, y + 32],
                [534, y + 32],
              ]}
            />
            <Box x={536} y={y} w={214} h={64} tone="plain" label={r.where} mono />
          </g>
        )
      })}
    </Figure>
  )
}

/** an upgrade done on purpose, host by host */
export function EngineUpgradePath({ caption }: { caption?: string }) {
  const steps = [
    { n: "Read", sub: "release notes" },
    { n: "Pin", sub: "version, then hold" },
    { n: "Test", sub: "one test host" },
    { n: "Roll out", sub: "a host at a time" },
    { n: "Verify", sub: "version, info, ps" },
  ]
  return (
    <Figure
      viewBox="0 0 760 200"
      label="Read the release notes, pin the version and hold the packages, upgrade a test host, roll out one host at a time, draining swarm nodes, then verify docker version, docker info and the running containers. Installing the package restarts dockerd, which stops containers unless live restore is on and the upgrade is a patch release"
      caption={caption}
    >
      {steps.map((s, i) => (
        <g key={s.n}>
          <Box x={10 + i * 150} y={20} w={130} h={64} tone={i === 3 ? "accent" : "plain"} label={s.n} sub={s.sub} />
          {i < 4 && (
            <Arrow
              points={[
                [142 + i * 150, 52],
                [158 + i * 150, 52],
              ]}
            />
          )}
        </g>
      ))}
      <Box
        x={10}
        y={112}
        w={730}
        h={64}
        tone="warning"
        dashed
        label="The package restarts dockerd"
        sub="containers stop, unless live restore is on and it is a patch release; drain swarm nodes first"
      />
    </Figure>
  )
}

/** how dockerd turns --runtime into a shim and the program that builds the container */
export function RuntimeChoice({ caption }: { caption?: string }) {
  const rows = [
    {
      when: "registered with path",
      whenSub: "+ runtimeArgs: youki, runsc",
      shim: "containerd-shim-runc-v2",
      shimSub: "BinaryName: the path or a wrapper",
      runs: "that binary",
      runsSub: "--root …/runtime-runc/moby",
      tone: "accent" as const,
    },
    {
      when: "registered with runtimeType",
      whenSub: "a shim's name or path, + options",
      shim: "the shim you named",
      shimSub: "only the options you wrote",
      runs: "the shim's runtime",
      runsSub: "or BinaryName, in its root",
      tone: "plain" as const,
    },
    {
      when: "not registered, has a dot",
      whenSub: "io.containerd.kata.v2",
      shim: "containerd-shim-kata-v2",
      shimSub: "found on containerd's PATH",
      runs: "the shim's runtime",
      runsSub: "no options at all",
      tone: "plain" as const,
    },
  ]
  return (
    <Figure
      viewBox="0 0 760 370"
      label="dockerd resolves the name given to --runtime in three ways. A runtime registered with a path runs through the runc shim, which calls that binary, or a wrapper script when runtimeArgs are set, with Docker's root folder. A runtime registered with runtimeType starts the named shim with only the options written in daemon.json. A name that is not registered but contains a dot makes containerd look for containerd-shim-name-version on its PATH. Anything else is refused as an unknown or invalid runtime name"
      caption={caption}
    >
      <Text x={125} y={20} muted size={11.5}>
        the name after --runtime
      </Text>
      <Text x={395} y={20} muted size={11.5}>
        the shim containerd starts
      </Text>
      <Text x={650} y={20} muted size={11.5}>
        what builds the container
      </Text>
      {rows.map((r, i) => (
        <g key={r.when}>
          <Box x={10} y={34 + i * 84} w={230} h={64} tone={r.tone} label={r.when} sub={r.whenSub} mono />
          <Arrow
            points={[
              [242, 66 + i * 84],
              [278, 66 + i * 84],
            ]}
          />
          <Box x={280} y={34 + i * 84} w={230} h={64} tone="muted" label={r.shim} sub={r.shimSub} mono />
          <Arrow
            points={[
              [512, 66 + i * 84],
              [548, 66 + i * 84],
            ]}
          />
          <Box x={550} y={34 + i * 84} w={200} h={64} tone="success" label={r.runs} sub={r.runsSub} mono />
        </g>
      ))}
      <Box x={10} y={286} w={230} h={64} tone="plain" dashed label="anything else" sub="no dot, a leading dot, a slash" mono />
      <Arrow
        points={[
          [242, 318],
          [278, 318],
        ]}
      />
      <Box x={280} y={286} w={470} h={64} tone="warning" label="unknown or invalid runtime name" sub="refused by docker create, before any shim runs" mono />
    </Figure>
  )
}
