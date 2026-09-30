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

/** How a line reaches a remote driver and the dual logging cache, with the ring buffers each mode adds */
export function LogDelivery({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 300"
      label="The copier reads the container's output in pieces of up to 16 KiB and hands each line to the cache wrapper, which sends it to the driver first and then to the local cache file; mode=non-blocking puts a ring buffer before the driver, and the cache has its own ring buffer unless mode=blocking"
      caption={caption}
    >
      <Box x={10} y={115} w={130} h={60} tone="muted" label="container" sub="stdout, stderr" />
      <Arrow
        points={[
          [140, 145],
          [170, 145],
        ]}
        tone="strong"
      />
      <Box x={170} y={115} w={120} h={60} tone="plain" label="copier" sub="16 KiB pieces" />
      <Arrow
        points={[
          [290, 145],
          [320, 145],
        ]}
        tone="strong"
      />
      <Box x={320} y={105} w={150} h={80} tone="strong" label="cache wrapper" sub="driver first, then cache" />
      <Arrow
        points={[
          [470, 125],
          [500, 60],
        ]}
        tone="strong"
        label="1"
        labelAt={[478, 88]}
      />
      <Box x={500} y={35} w={115} h={50} tone="plain" dashed label="ring buffer" sub="only non-blocking" />
      <Arrow
        points={[
          [615, 60],
          [635, 60],
        ]}
        tone="strong"
      />
      <Box x={635} y={35} w={115} h={50} tone="accent" label="driver" sub="syslog, gelf, …" />
      <Text x={692} y={105} muted size={11}>
        to the network
      </Text>
      <Arrow
        points={[
          [470, 165],
          [500, 230],
        ]}
        tone="strong"
        label="2"
        labelAt={[478, 205]}
      />
      <Box x={500} y={205} w={115} h={50} tone="plain" dashed label="ring buffer" sub="unless blocking" />
      <Arrow
        points={[
          [615, 230],
          [635, 230],
        ]}
        tone="strong"
      />
      <Box x={635} y={205} w={115} h={50} tone="success" label="cache file" sub="container-cached.log" mono />
      <Text x={380} y={285} muted size={11}>
        a line the driver fails to send is not cached; both ring buffers drop lines when full
      </Text>
    </Figure>
  )
}

/** awslogs queues lines, joins multi-line events, and sends batches with PutLogEvents */
export function AwsBatch({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 260"
      label="The awslogs driver puts each line in a queue of up to 4,096 events, joins lines into one event when a multi-line pattern is set, adds events to a batch of at most 10,000 events and 1 MiB, and sends the batch with PutLogEvents every five seconds, when it is full, or when the container stops"
      caption={caption}
    >
      <Box x={10} y={90} w={120} h={60} tone="muted" label="container" sub="stdout, stderr" />
      <Arrow
        points={[
          [130, 120],
          [160, 120],
        ]}
        tone="strong"
      />
      <Box x={160} y={90} w={125} h={60} tone="plain" label="queue" sub="4,096 events" />
      <Arrow
        points={[
          [285, 120],
          [315, 120],
        ]}
        tone="strong"
      />
      <Box x={315} y={90} w={140} h={60} tone="plain" dashed label="multi-line buffer" sub="only with a pattern" />
      <Arrow
        points={[
          [455, 120],
          [485, 120],
        ]}
        tone="strong"
      />
      <Box x={485} y={80} w={125} h={80} tone="strong" label="batch" sub="≤ 10,000 events, ≤ 1 MiB" />
      <Arrow
        points={[
          [610, 120],
          [640, 120],
        ]}
        tone="strong"
      />
      <Box x={640} y={90} w={110} h={60} tone="accent" label="PutLogEvents" sub="to CloudWatch" />
      <Text x={380} y={205} muted size={11}>
        a batch goes out every awslogs-force-flush-interval-seconds (5), when it is full, and when the container stops
      </Text>
      <Text x={380} y={228} muted size={11}>
        one event holds at most 262,118 bytes; a longer line becomes several events
      </Text>
    </Figure>
  )
}

/** The path a line takes to a logging plugin, and the calls the daemon makes over the plugin's socket */
export function LogPlugin({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 320"
      label="The container's output goes into a buffer of about 1 MB per stream; the copier cuts it into lines and pieces of up to 16 KiB; non-blocking mode adds a ring buffer; the driver writes each entry, a 4-byte size and a LogEntry, to a FIFO of 64 KiB that the plugin reads; separately, dockerd calls Capabilities, StartLogging, StopLogging and ReadLogs over the plugin's Unix socket"
      caption={caption}
    >
      <Box x={10} y={60} w={100} h={60} tone="muted" label="container" sub="stdout, stderr" />
      <Arrow
        points={[
          [110, 90],
          [130, 90],
        ]}
        tone="strong"
      />
      <Box x={130} y={60} w={110} h={60} tone="plain" label="buffer" sub="about 1 MB" />
      <Arrow
        points={[
          [240, 90],
          [260, 90],
        ]}
        tone="strong"
      />
      <Box x={260} y={60} w={110} h={60} tone="plain" label="copier" sub="lines, 16 KiB" />
      <Arrow
        points={[
          [370, 90],
          [390, 90],
        ]}
        tone="strong"
      />
      <Box x={390} y={60} w={110} h={60} tone="plain" dashed label="ring buffer" sub="non-blocking only" />
      <Arrow
        points={[
          [500, 90],
          [520, 90],
        ]}
        tone="strong"
      />
      <Box x={520} y={60} w={120} h={60} tone="strong" label="FIFO" sub="64 KiB, [size][entry]" />
      <Arrow
        points={[
          [640, 90],
          [660, 90],
        ]}
        tone="strong"
      />
      <Box x={660} y={50} w={90} h={200} tone="accent" label="plugin" sub="lablog.py" />
      <Box x={240} y={180} w={300} h={60} tone="plain" label="dockerd" sub="Capabilities · StartLogging · StopLogging · ReadLogs" />
      <Arrow
        points={[
          [540, 210],
          [660, 210],
        ]}
        tone="muted"
        dashed
        label="HTTP on the socket"
        labelAt={[600, 200]}
      />
      <Text x={380} y={282} muted size={11}>
        a full FIFO stops the copier; a full buffer stops the container (mode=blocking)
      </Text>
      <Text x={380} y={304} muted size={11}>
        10 s after the container exits, the daemon closes the FIFO: lines not yet written are lost
      </Text>
    </Figure>
  )
}

/** where the docker CLI takes its OTLP endpoint from, and where the metric goes */
export function CliOtel({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 300"
      label="The docker CLI takes its endpoint from DOCKER_CLI_OTEL_EXPORTER_OTLP_ENDPOINT, or else from the otel field of the current context's metadata; it sends command.time and two HTTP client metrics over OTLP gRPC to a collector whose receiver must listen on 0.0.0.0:4317; the collector's prometheus exporter serves them on port 8889 for Prometheus to scrape"
      caption={caption}
    >
      <Box x={10} y={20} w={230} h={70} tone="accent" label="docker CLI" sub="command.time · http.client.*" />
      <Box x={10} y={160} w={110} h={60} tone="plain" label="variable" sub="DOCKER_CLI_OTEL_…" mono />
      <Box x={130} y={160} w={110} h={60} tone="muted" dashed label="context" sub='metadata "otel"' />
      <Arrow
        points={[
          [65, 160],
          [65, 90],
        ]}
        tone="strong"
        label="wins"
        labelAt={[88, 128]}
      />
      <Arrow
        points={[
          [185, 160],
          [185, 90],
        ]}
        dashed
        label="else"
        labelAt={[206, 128]}
      />
      <Arrow
        points={[
          [240, 55],
          [300, 55],
        ]}
        tone="strong"
        label="OTLP gRPC"
        labelAt={[270, 45]}
      />
      <Box x={300} y={20} w={200} h={70} tone="plain" label="collector" sub="otlp receiver 0.0.0.0:4317" />
      <Arrow
        points={[
          [500, 55],
          [560, 55],
        ]}
        tone="strong"
      />
      <Box x={560} y={20} w={190} h={70} tone="plain" label="prometheus exporter" sub=":8889/metrics" />
      <Arrow
        points={[
          [655, 160],
          [655, 90],
        ]}
        label="scrape"
        labelAt={[680, 128]}
      />
      <Box x={560} y={160} w={190} h={60} tone="success" label="Prometheus" sub="command_time_milliseconds_total" />
      <Text x={400} y={130} muted size={11}>
        no endpoint in the receiver: 127.0.0.1 only,
      </Text>
      <Text x={400} y={146} muted size={11}>
        and a published port reaches nothing
      </Text>
      <Text x={380} y={262} muted size={11}>
        each export waits at most 50 ms; failures show only with docker -D
      </Text>
      <Text x={380} y={282} muted size={11}>
        spans are made for every API call but sent only when the 5 s batch timer fires
      </Text>
    </Figure>
  )
}
