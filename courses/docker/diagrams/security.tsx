import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** the layers of protection around a container process, from outside in */
export function SecurityLayers({ caption }: { caption?: string }) {
  const layers = [
    { l: "namespaces", s: "its own view of processes, network, mounts, hostname", t: "muted" },
    { l: "cgroups", s: "limits on memory, CPU and processes", t: "muted" },
    { l: "capabilities", s: "which root powers it keeps", t: "accent" },
    { l: "seccomp and AppArmor / SELinux", s: "which system calls and files it may use", t: "accent" },
    { l: "non-root user, read-only filesystem", s: "your choices in the image and at run time", t: "success" },
  ] as const
  return (
    <Figure
      viewBox="0 0 760 330"
      label="Nested layers around a container process: namespaces, cgroups, capabilities, seccomp and LSMs, then user and filesystem choices"
      caption={caption}
    >
      {layers.map((x, i) => (
        <g key={x.l}>
          <rect
            x={10 + i * 34}
            y={10 + i * 26}
            width={740 - i * 68}
            height={310 - i * 52}
            rx={12}
            className="fill-none stroke-border"
            strokeDasharray={i < 2 ? undefined : "5 4"}
          />
          <Text x={24 + i * 34} y={30 + i * 26} anchor="start" bold size={12}>
            {x.l}
          </Text>
          <Text x={736 - i * 34} y={30 + i * 26} anchor="end" muted size={11}>
            {x.s}
          </Text>
        </g>
      ))}
      <Box x={290} y={160} w={180} h={50} tone="strong" label="your process" sub="sharing the host kernel" />
    </Figure>
  )
}

/** whoever can talk to the Docker socket controls a root daemon, and so the host */
export function DaemonSocket({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 240"
      label="Access to the Docker socket means control of a root daemon, which can mount the host's filesystem into a container"
      caption={caption}
    >
      <Box x={10} y={30} w={160} h={70} tone="plain" label="you" sub="in the docker group" />
      <Box x={10} y={130} w={160} h={70} tone="danger" dashed label="a container" sub="with docker.sock mounted" />
      <Arrow
        points={[
          [170, 65],
          [240, 110],
        ]}
      />
      <Arrow
        points={[
          [170, 165],
          [240, 120],
        ]}
      />
      <Box x={240} y={85} w={170} h={60} tone="accent" label="/var/run/docker.sock" mono />
      <Arrow
        points={[
          [410, 115],
          [470, 115],
        ]}
      />
      <Box x={470} y={75} w={130} h={80} tone="strong" label="dockerd" sub="runs as root" />
      <Arrow
        points={[
          [600, 115],
          [640, 115],
        ]}
      />
      <Box x={640} y={40} w={110} h={150} tone="danger" label="the host" sub="-v /:/host" align="top" />
      <Text x={695} y={120} muted size={11}>
        read and write
      </Text>
      <Text x={695} y={138} muted size={11}>
        anything
      </Text>
      <Text x={380} y={220} muted size={11}>
        socket access is root access; rootless mode runs the daemon as a normal user instead
      </Text>
    </Figure>
  )
}

/** the ways a secret leaks into images and metadata, and the ways that do not */
export function SecretPaths({ caption }: { caption?: string }) {
  const bad = [
    { l: "ENV PASSWORD=...", s: "docker inspect shows it" },
    { l: "ARG TOKEN + RUN", s: "docker history shows it" },
    { l: "COPY key, then RUN rm", s: "the earlier layer keeps it" },
  ]
  const good = [
    { l: "RUN --mount=type=secret", s: "exists only during that step" },
    { l: "Compose secrets", s: "a file in /run/secrets" },
    { l: "*_FILE variables", s: "the app reads the file itself" },
  ]
  return (
    <Figure
      viewBox="0 0 760 250"
      label="ENV, build arguments and deleted files leak secrets; secret mounts, Compose secrets and _FILE variables do not"
      caption={caption}
    >
      <Text x={190} y={20} bold size={12}>
        leaks
      </Text>
      <Text x={570} y={20} bold size={12}>
        does not leak
      </Text>
      {bad.map((b, i) => (
        <Box key={b.l} x={10} y={34 + i * 70} w={360} h={56} tone="danger" label={b.l} sub={b.s} mono />
      ))}
      {good.map((g, i) => (
        <Box key={g.l} x={390} y={34 + i * 70} w={360} h={56} tone="success" label={g.l} sub={g.s} mono />
      ))}
    </Figure>
  )
}
