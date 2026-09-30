import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** health states and the transitions between them */
export function HealthStates({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 230"
      label="A container with a healthcheck starts as starting, becomes healthy on the first success, and unhealthy after the configured number of consecutive failures"
      caption={caption}
    >
      <Box x={10} y={80} w={170} h={64} tone="warning" label="starting" sub="first checks, start period" />
      <Arrow
        points={[
          [180, 112],
          [300, 112],
        ]}
        label="a check passes"
        labelAt={[240, 98]}
        tone="success"
      />
      <Box x={300} y={80} w={170} h={64} tone="success" label="healthy" sub="exit code 0" />
      <Arrow
        points={[
          [470, 100],
          [590, 100],
        ]}
        label="retries fails"
        labelAt={[530, 88]}
        tone="danger"
      />
      <Arrow
        points={[
          [590, 126],
          [470, 126],
        ]}
        label="one pass"
        labelAt={[530, 140]}
        tone="success"
      />
      <Box x={590} y={80} w={160} h={64} tone="danger" label="unhealthy" sub="non-zero exit or timeout" />
      <Arrow
        points={[
          [95, 144],
          [95, 190],
          [670, 190],
          [670, 144],
        ]}
        label="retries failures after the start period"
        labelAt={[380, 180]}
        tone="danger"
        dashed
      />
      <Text x={380} y={30} muted size={11}>
        Docker only reports health: restart policies ignore it; Compose, Swarm and load balancers act on it
      </Text>
    </Figure>
  )
}

/** what docker stop does, depending on who is PID 1 */
export function StopSignals({ caption }: { caption?: string }) {
  const rows = [
    { l: "PID 1 handles SIGTERM", s: "trap in a script, a signal handler in the app", r: "cleans up, exits", c: "0", t: "success" },
    { l: "PID 1 ignores it", s: "no handler: the kernel ignores signals for PID 1", r: "SIGKILL after 10 s", c: "137", t: "danger" },
    { l: "--init as PID 1", s: "docker-init forwards SIGTERM to the app", r: "app dies of SIGTERM", c: "143", t: "accent" },
  ] as const
  return (
    <Figure
      viewBox="0 0 760 250"
      label="docker stop sends SIGTERM to PID 1: a handler exits cleanly, no handler means SIGKILL after the timeout, and --init forwards the signal"
      caption={caption}
    >
      <Box x={10} y={95} w={120} h={60} tone="strong" label="docker stop" sub="SIGTERM to PID 1" />
      {rows.map((r, i) => {
        const y = 14 + i * 80
        return (
          <g key={r.l}>
            <Arrow
              points={[
                [130, 125],
                [160, y + 30],
              ]}
            />
            <Box x={160} y={y} w={320} h={60} tone="plain" label={r.l} sub={r.s} />
            <Arrow
              points={[
                [480, y + 30],
                [500, y + 30],
              ]}
            />
            <Box x={500} y={y} w={180} h={60} tone={r.t} label={r.r} />
            <Box x={690} y={y} w={60} h={60} tone="strong" label={r.c} mono />
          </g>
        )
      })}
    </Figure>
  )
}

/** one release, several tags; the next release moves the short tags */
export function TagScheme({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 250"
      label="Release 1.4.2 carries tags 1.4.2, 1.4 and 1. Release 1.4.3 takes over 1.4 and 1; 1.4.2 and the digest never move"
      caption={caption}
    >
      <Box x={10} y={30} w={330} h={190} tone="muted" label="release 1.4.2" sub="sha256:3f1a...  never changes" align="top" />
      <Box x={30} y={100} w={90} h={40} tone="strong" label="1.4.2" mono />
      <Box x={130} y={100} w={90} h={40} tone="plain" dashed label="1.4" mono />
      <Box x={230} y={100} w={90} h={40} tone="plain" dashed label="1" mono />
      <Text x={175} y={180} muted size={11}>
        until the next release
      </Text>

      <Arrow
        points={[
          [175, 140],
          [175, 160],
          [480, 160],
          [480, 140],
        ]}
        label="moved by 1.4.3"
        labelAt={[330, 150]}
        dashed
      />

      <Box x={420} y={30} w={330} h={190} tone="accent" label="release 1.4.3" sub="sha256:9c07...  never changes" align="top" />
      <Box x={440} y={100} w={90} h={40} tone="strong" label="1.4.3" mono />
      <Box x={540} y={100} w={90} h={40} tone="plain" label="1.4" mono />
      <Box x={640} y={100} w={90} h={40} tone="plain" label="1" mono />
      <Text x={585} y={180} muted size={11}>
        deploy by 1.4.3 or by digest
      </Text>
    </Figure>
  )
}
