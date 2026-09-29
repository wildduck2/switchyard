import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** stdout and stderr go through a logging driver; docker logs reads them back */
export function LogFlow({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 270"
      label="The app writes to stdout and stderr, Docker hands both streams to the logging driver, and docker logs reads them back"
      caption={caption}
    >
      <Box x={10} y={20} w={200} h={220} tone="muted" label="container" align="top" />
      <Box x={30} y={62} w={160} h={44} tone="plain" label="app" sub="PID 1" />
      <Box x={30} y={130} w={75} h={40} tone="success" label="stdout" mono />
      <Box x={115} y={130} w={75} h={40} tone="warning" label="stderr" mono />
      <Arrow
        points={[
          [68, 106],
          [68, 130],
        ]}
      />
      <Arrow
        points={[
          [152, 106],
          [152, 130],
        ]}
      />
      <Text x={110} y={210} muted size={11}>
        files are not captured,
      </Text>
      <Text x={110} y={226} muted size={11}>
        unless linked to stdout
      </Text>

      <Arrow
        points={[
          [210, 150],
          [280, 150],
        ]}
        label="both"
        labelAt={[245, 136]}
      />
      <Box x={280} y={100} w={200} h={100} tone="strong" label="logging driver" sub="json-file, local, syslog, none..." />

      <Arrow
        points={[
          [480, 130],
          [560, 70],
        ]}
      />
      <Box x={560} y={40} w={190} h={60} tone="accent" label="files on the host" sub="rotated if configured" />
      <Arrow
        points={[
          [480, 170],
          [560, 200],
        ]}
      />
      <Box x={560} y={180} w={190} h={60} tone="plain" label="remote system" sub="syslog, journald, fluentd" />
      <Text x={655} y={262} muted size={11}>
        docker logs reads them back
      </Text>
    </Figure>
  )
}

/** a debug container joins the target's PID and network namespaces */
export function DebugSidecar({ caption }: { caption?: string }) {
  return (
    <Figure viewBox="0 0 760 260" label="A debug container with tools joins the PID and network namespaces of a container that has no tools" caption={caption}>
      <Box x={10} y={20} w={330} h={220} tone="muted" label="target: webdbg" sub="minimal image, maybe no shell" align="top" />
      <Box x={30} y={80} w={290} h={44} tone="plain" label="nginx: master process" mono />
      <Box x={30} y={134} w={290} h={44} tone="plain" label="nginx: worker process" mono />
      <Text x={175} y={210} muted size={11}>
        its PID namespace and network namespace
      </Text>

      <Box x={420} y={20} w={330} h={220} tone="accent" label="debug: busybox" sub="--pid container:webdbg --network container:webdbg" align="top" mono />
      <Box x={440} y={80} w={290} h={44} tone="strong" label="ps, wget localhost, nc, ..." mono />
      <Box x={440} y={134} w={290} h={60} tone="plain" label="sees webdbg's processes" sub="and its localhost, ports and interfaces" />
      <Arrow
        points={[
          [420, 110],
          [340, 110],
        ]}
        label="shares"
        labelAt={[380, 96]}
        tone="strong"
      />
    </Figure>
  )
}

/** from a failed container to a likely cause, by exit code */
export function ExitTriage({ caption }: { caption?: string }) {
  const rows = [
    { code: "125", what: "Docker could not run it", look: "the error docker run printed" },
    { code: "126 / 127", what: "command not executable / not found", look: "the command, entrypoint and PATH" },
    { code: "1, 2, ...", what: "the application failed", look: "docker logs, then configuration and environment" },
    { code: "137", what: "killed by SIGKILL", look: ".State.OOMKilled, then who killed it" },
    { code: "143", what: "stopped by SIGTERM", look: "usually a normal docker stop" },
  ] as const
  return (
    <Figure
      viewBox="0 0 760 320"
      label="Exit codes point to causes: 125 Docker, 126 and 127 the command, small codes the app, 137 SIGKILL or OOM, 143 SIGTERM"
      caption={caption}
    >
      <Text x={55} y={18} bold size={12}>
        exit code
      </Text>
      <Text x={235} y={18} bold size={12}>
        means
      </Text>
      <Text x={565} y={18} bold size={12}>
        look at
      </Text>
      {rows.map((r, i) => {
        const y = 30 + i * 58
        return (
          <g key={r.code}>
            <Box x={10} y={y} w={90} h={46} tone="strong" label={r.code} mono />
            <Box x={110} y={y} w={250} h={46} tone={r.code === "137" ? "danger" : r.code === "125" ? "warning" : "plain"} label={r.what} />
            <Arrow
              points={[
                [360, y + 23],
                [380, y + 23],
              ]}
            />
            <Box x={380} y={y} w={370} h={46} tone="muted" label={r.look} />
          </g>
        )
      })}
    </Figure>
  )
}

/** where container and Engine metrics come from, and what scrapes them */
export function Metrics({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 300"
      label="The kernel's cgroup files feed the stats API and cAdvisor, dockerd serves its own metrics, and Prometheus scrapes cAdvisor and the Engine"
      caption={caption}
    >
      <Box x={10} y={30} w={200} h={70} tone="plain" label="cgroup files" sub="one directory per container" />
      <Box x={10} y={190} w={200} h={70} tone="strong" label="dockerd" sub="containers, actions, health" />

      <Box x={280} y={10} w={200} h={56} tone="muted" label="stats API" sub="docker stats, on demand" />
      <Box x={280} y={100} w={200} h={56} tone="success" label="cAdvisor" sub="container_* series" />
      <Box x={280} y={200} w={200} h={56} tone="warning" label="metrics-addr :9323" sub="engine_daemon_* series" />

      <Arrow
        points={[
          [210, 52],
          [280, 38],
        ]}
      />
      <Arrow
        points={[
          [210, 80],
          [280, 128],
        ]}
      />
      <Arrow
        points={[
          [180, 190],
          [300, 156],
        ]}
        dashed
        label="names"
        labelAt={[214, 164]}
      />
      <Arrow
        points={[
          [210, 228],
          [280, 228],
        ]}
      />

      <Box x={560} y={100} w={190} h={156} tone="accent" label="Prometheus" sub="scrapes, stores, queries" />
      <Arrow
        points={[
          [480, 128],
          [560, 150],
        ]}
        label="scrape"
        labelAt={[520, 126]}
      />
      <Arrow
        points={[
          [480, 228],
          [560, 210],
        ]}
        label="scrape"
        labelAt={[520, 206]}
      />

      <Text x={380} y={290} anchor="middle" muted size={11}>
        docker stats shows one moment; Prometheus keeps the history.
      </Text>
    </Figure>
  )
}

/** json-file rotation with max-size=1k and max-file=3: the current file, then .1, then .2, and older lines deleted */
export function LogRotation({ caption }: { caption?: string }) {
  const files = [
    { x: 10, name: "<id>-json.log", sub: "625 B, ends at line 100", tone: "success" },
    { x: 200, name: "<id>-json.log.1", sub: "1010 B", tone: "plain" },
    { x: 390, name: "<id>-json.log.2", sub: "1012 B, starts at line 67", tone: "plain" },
    { x: 580, name: "deleted", sub: "lines 1-66", tone: "danger" },
  ] as const
  return (
    <Figure
      viewBox="0 0 760 220"
      label="With max-size=1k and max-file=3, new lines go to the current file; when it passes 1k it becomes .1, .1 becomes .2, and the old .2 is deleted, so only the newest three files remain"
      caption={caption}
    >
      <Text x={380} y={20} bold size={12}>
        --log-opt max-size=1k --log-opt max-file=3, after 100 lines
      </Text>
      {files.map((f) => (
        <Box key={f.name} x={f.x} y={50} w={170} h={70} tone={f.tone} label={f.name} sub={f.sub} mono dashed={f.name === "deleted"} />
      ))}
      <Arrow
        points={[
          [180, 85],
          [200, 85],
        ]}
        tone="strong"
      />
      <Arrow
        points={[
          [370, 85],
          [390, 85],
        ]}
        tone="strong"
      />
      <Arrow
        points={[
          [560, 85],
          [580, 85],
        ]}
        tone="strong"
      />
      <Text x={95} y={140} muted size={11}>
        newest, being written
      </Text>
      <Text x={475} y={140} muted size={11}>
        oldest kept
      </Text>
      <Box
        x={10}
        y={160}
        w={740}
        h={48}
        tone="plain"
        label="compress=true gzips .1 and .2; the local driver does this by default"
        sub="docker logs reads all kept files, compressed or not, oldest first"
      />
    </Figure>
  )
}
