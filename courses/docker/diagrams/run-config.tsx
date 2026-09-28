import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** how ENTRYPOINT and CMD combine into the process Docker starts, and what each override replaces */
export function EntrypointAndCmd({ caption }: { caption?: string }) {
  const rows = [
    { cmd: "docker run nginx:alpine", ep: "/docker-entrypoint.sh", args: "nginx -g 'daemon off;'", epTone: "accent", argTone: "muted", note: "image defaults" },
    {
      cmd: "docker run nginx:alpine nginx -v",
      ep: "/docker-entrypoint.sh",
      args: "nginx -v",
      epTone: "accent",
      argTone: "strong",
      note: "arguments replace CMD",
    },
    { cmd: "docker run --entrypoint ls nginx:alpine /", ep: "ls", args: "/", epTone: "strong", argTone: "strong", note: "CMD is cleared too" },
    { cmd: 'docker run --entrypoint "" nginx:alpine id', ep: "(none)", args: "id", epTone: "plain", argTone: "strong", note: "no entrypoint at all" },
  ] as const
  return (
    <Figure viewBox="0 0 760 330" label="ENTRYPOINT plus CMD make the command a container runs" caption={caption}>
      <Text x={172} y={18} bold size={12}>
        You type
      </Text>
      <Text x={462} y={18} bold size={12}>
        ENTRYPOINT
      </Text>
      <Text x={665} y={18} bold size={12}>
        CMD (arguments)
      </Text>
      {rows.map((r, i) => {
        const y = 38 + i * 72
        return (
          <g key={r.cmd}>
            <Box x={4} y={y} w={336} h={46} tone="plain" label={r.cmd} mono />
            <Arrow
              points={[
                [340, y + 23],
                [370, y + 23],
              ]}
            />
            <Box x={372} y={y} w={180} h={46} tone={r.epTone} label={r.ep} mono dashed={r.ep === "(none)"} />
            <Text x={563} y={y + 23} bold size={16} muted>
              +
            </Text>
            <Box x={574} y={y} w={182} h={46} tone={r.argTone} label={r.args} mono />
            <Text x={665} y={y + 58} muted size={11}>
              {r.note}
            </Text>
          </g>
        )
      })}
    </Figure>
  )
}

/** where a container's environment comes from, lowest priority first */
export function EnvPrecedence({ caption }: { caption?: string }) {
  const layers = [
    { label: "Docker's own", sub: "PATH, HOSTNAME, HOME, TERM with -t", tone: "muted" },
    { label: "Image ENV", sub: "baked in when the image was built", tone: "muted" },
    { label: "--env-file", sub: "one KEY=VALUE per line, later files win", tone: "accent" },
    { label: "-e / --env", sub: "on the command line, always wins", tone: "strong" },
  ] as const
  return (
    <Figure viewBox="0 0 760 250" label="Environment variable sources, lowest to highest priority" caption={caption}>
      {layers.map((l, i) => (
        <g key={l.label}>
          <Box x={20} y={200 - i * 52} w={430} h={42} tone={l.tone} label={l.label} sub={l.sub} />
        </g>
      ))}
      <Arrow
        points={[
          [476, 230],
          [476, 48],
        ]}
        tone="strong"
        label=""
      />
      <Text x={490} y={48} anchor="start" bold size={12}>
        higher priority wins
      </Text>
      <Text x={490} y={230} anchor="start" muted size={12}>
        lowest priority
      </Text>
      <Box x={560} y={96} w={190} h={70} tone="success" label="container env" sub="fixed at creation" />
      <Text x={655} y={186} muted size={11}>
        change it: recreate the container
      </Text>
    </Figure>
  )
}

/** what happens when a container's main process exits, per restart policy */
export function RestartPolicies({ caption }: { caption?: string }) {
  const rows = [
    { p: "no", zero: "stays exited", fail: "stays exited", daemon: "stays exited" },
    { p: "on-failure[:N]", zero: "stays exited", fail: "restarts (up to N)", daemon: "stays exited" },
    { p: "always", zero: "restarts", fail: "restarts", daemon: "starts again" },
    { p: "unless-stopped", zero: "restarts", fail: "restarts", daemon: "unless you stopped it" },
  ]
  const cols = [
    { x: 196, t: "process exits with 0" },
    { x: 380, t: "process exits non-zero" },
    { x: 580, t: "daemon restarts" },
  ]
  const tone = (s: string): "success" | "warning" | "muted" =>
    s.startsWith("restarts") || s.startsWith("starts again") ? "success" : s.startsWith("unless") ? "warning" : "muted"
  return (
    <Figure viewBox="0 0 760 300" label="What each restart policy does" caption={caption}>
      <Text x={96} y={20} bold size={12} mono>
        --restart
      </Text>
      {cols.map((c) => (
        <Text key={c.t} x={c.x + 86} y={20} bold size={12}>
          {c.t}
        </Text>
      ))}
      {rows.map((r, i) => {
        const y = 38 + i * 56
        return (
          <g key={r.p}>
            <Box x={8} y={y} w={176} h={44} tone="strong" label={r.p} mono />
            {[r.zero, r.fail, r.daemon].map((v, j) => (
              <Box key={j} x={cols[j].x} y={y} w={cols[j].x === 580 ? 176 : 172} h={44} tone={tone(v)} label={v} />
            ))}
          </g>
        )
      })}
      <Text x={380} y={272} muted size={11}>
        Restarts wait 100 ms, then 200 ms, 400 ms and so on. A manual docker stop always wins until you start the container again.
      </Text>
    </Figure>
  )
}

/** a container's resource limits are cgroup settings on the host */
export function ResourceLimits({ caption }: { caption?: string }) {
  return (
    <Figure viewBox="0 0 760 290" label="Memory, CPU and PID limits are enforced by the kernel through cgroups" caption={caption}>
      <Box x={10} y={14} w={740} h={262} tone="plain" dashed label="Docker host: one kernel" align="top" />
      <Box x={34} y={52} w={330} h={206} tone="muted" label="container limited" align="top" />
      <Box x={54} y={92} w={290} h={40} tone="accent" label="-m 128m" sub="memory ceiling: over it, the OOM killer" />
      <Box x={54} y={146} w={290} h={40} tone="accent" label="--cpus 0.5" sub="half a CPU per 100 ms period, then throttled" />
      <Box x={54} y={200} w={290} h={40} tone="accent" label="--pids-limit 64" sub="fork fails past 64 processes" />
      <Arrow
        points={[
          [364, 112],
          [430, 112],
        ]}
      />
      <Box x={430} y={70} w={296} h={84} tone="success" label="cgroup of the container" sub="memory.max, cpu.max, pids.max" />
      <Arrow
        points={[
          [578, 154],
          [578, 196],
        ]}
        label="docker stats"
        labelAt={[636, 176]}
      />
      <Box x={430} y={196} w={296} h={62} tone="plain" label="usage you can watch" sub="MEM USAGE / LIMIT, CPU %, PIDS" />
    </Figure>
  )
}

/** a bind-mounted node is refused by the cgroup; --device adds the rule; CDI adds what a spec lists */
export function DeviceAccess({ caption }: { caption?: string }) {
  const rows = [
    { y: 20, tone: "danger", label: "-v /dev/fuse:/dev/fuse", sub: "the node is there, but the cgroup refuses: Operation not permitted" },
    { y: 120, tone: "success", label: "--device /dev/fuse", sub: "the node, and a cgroup rule for c 10:229 rwm" },
    { y: 220, tone: "accent", label: "--device lab.example/fuse=fuse", sub: "CDI: what a spec in /etc/cdi lists: nodes, env, mounts" },
  ] as const
  return (
    <Figure
      viewBox="0 0 760 340"
      label="Three ways to give a container the host's /dev/fuse, a character device with the numbers 10:229. Bind-mounting it with -v puts the node in the container, but the container's cgroup does not allow that device, so opening it fails with Operation not permitted. --device /dev/fuse creates the node and adds a cgroup rule allowing reads, writes and mknod for 10:229. --device with a CDI name, such as lab.example/fuse=fuse, applies what a CDI spec file in /etc/cdi lists for that device: device nodes, environment variables and mounts"
      caption={caption}
    >
      <Box x={10} y={115} w={190} h={80} tone="muted" label="/dev/fuse" sub="c 10:229, on the host" mono />
      {rows.map((r, i) => (
        <Box key={r.label} x={300} y={r.y} w={450} h={70} tone={r.tone} label={r.label} sub={r.sub} mono dashed={i === 0} />
      ))}
      <Arrow
        points={[
          [202, 135],
          [250, 135],
          [250, 55],
          [298, 55],
        ]}
        dashed
        tone="danger"
      />
      <Arrow
        points={[
          [202, 155],
          [298, 155],
        ]}
        tone="success"
      />
      <Arrow
        points={[
          [202, 175],
          [250, 175],
          [250, 255],
          [298, 255],
        ]}
      />
      <Text x={380} y={322} muted>
        The cgroup allows devices by type and numbers: creating a node is allowed, opening it is not.
      </Text>
    </Figure>
  )
}
