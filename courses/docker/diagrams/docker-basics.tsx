import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

export function ContainerVsVm({ caption }: { caption?: string }) {
  const vm = [20, 138, 256]
  const ct = [400, 518, 636]
  const apps = ["App A", "App B", "App C"]
  return (
    <Figure viewBox="0 0 760 330" label="Virtual machines each run a guest OS; containers share the host kernel" caption={caption}>
      <Text x={190} y={16} bold size={13}>
        Virtual machines
      </Text>
      <Text x={570} y={16} bold size={13}>
        Containers
      </Text>
      {vm.map((x, i) => (
        <g key={x}>
          <rect x={x - 4} y={58} width={112} height={138} rx={10} className="fill-none stroke-border" strokeDasharray="4 4" />
          <Box x={x} y={68} w={104} h={34} tone="accent" label={apps[i]} />
          <Box x={x} y={108} w={104} h={34} tone="muted" label="Bins / libs" />
          <Box x={x} y={148} w={104} h={42} tone="warning" label="Guest OS" sub="own kernel" />
        </g>
      ))}
      <Box x={16} y={204} w={348} h={32} tone="muted" label="Hypervisor" />
      <Box x={16} y={242} w={348} h={32} tone="muted" label="Host operating system" />
      <Box x={16} y={280} w={348} h={32} tone="plain" label="Hardware" />

      {ct.map((x, i) => (
        <g key={x}>
          <rect x={x - 4} y={100} width={112} height={96} rx={10} className="fill-none stroke-border" strokeDasharray="4 4" />
          <Box x={x} y={110} w={104} h={34} tone="accent" label={apps[i]} />
          <Box x={x} y={150} w={104} h={40} tone="muted" label="Bins / libs" />
        </g>
      ))}
      <Box x={396} y={204} w={348} h={32} tone="muted" label="Docker Engine" />
      <Box x={396} y={242} w={348} h={32} tone="success" label="Host OS and its kernel, shared by every container" />
      <Box x={396} y={280} w={348} h={32} tone="plain" label="Hardware" />
    </Figure>
  )
}

export function ClientDaemon({ caption }: { caption?: string }) {
  return (
    <Figure viewBox="0 0 760 230" label="The docker CLI talks to the dockerd daemon, which pulls from a registry" caption={caption}>
      <Box x={6} y={85} w={96} h={60} label="You" sub="type commands" />
      <Arrow
        points={[
          [102, 115],
          [128, 115],
        ]}
      />
      <Box x={128} y={80} w={112} h={70} tone="strong" label="docker" sub="the client" mono />
      <Arrow
        points={[
          [240, 115],
          [330, 115],
        ]}
        label="REST API"
        labelAt={[285, 101]}
      />
      <Box x={330} y={20} w={260} h={190} tone="accent" label="dockerd" sub="the daemon" align="top" />
      <Box x={348} y={84} w={108} h={46} label="Images" />
      <Box x={464} y={84} w={108} h={46} label="Containers" />
      <Box x={348} y={140} w={108} h={46} label="Networks" />
      <Box x={464} y={140} w={108} h={46} label="Volumes" />
      <Arrow
        points={[
          [640, 115],
          [590, 115],
        ]}
        label="pull"
        labelAt={[615, 100]}
      />
      <Box x={640} y={80} w={110} h={70} label="Registry" sub="Docker Hub" />
      <Text x={285} y={131} muted size={11}>
        over a socket
      </Text>
    </Figure>
  )
}

export function ImageLayers({ caption }: { caption?: string }) {
  return (
    <Figure viewBox="0 0 760 270" label="An image is a stack of read-only layers; each container adds its own writable layer" caption={caption}>
      <Text x={170} y={24} bold size={13}>
        Image nginx:alpine
      </Text>
      <Text x={170} y={44} muted size={11}>
        read-only layers, never changed
      </Text>
      <Box x={40} y={100} w={260} h={36} tone="muted" label="nginx config and entrypoint" />
      <Box x={40} y={142} w={260} h={36} tone="muted" label="nginx binaries" />
      <Box x={40} y={184} w={260} h={36} tone="muted" label="Alpine Linux base files" />

      {[380, 580].map((x, i) => (
        <g key={x}>
          <Text x={x + 80} y={24} bold size={13} mono>
            {i ? "web-2" : "web-1"}
          </Text>
          <Text x={x + 80} y={44} muted size={11}>
            container
          </Text>
          <Box x={x} y={100} w={160} h={36} tone="accent" label="writable layer" sub={undefined} />
          <Box x={x} y={142} w={160} h={78} tone="plain" dashed label="image layers" sub="shared, not copied" />
        </g>
      ))}
      <Arrow
        points={[
          [300, 181],
          [380, 181],
        ]}
        dashed
      />
      <Text x={470} y={248} muted size={11}>
        Writes go to the container's own layer and disappear when the container is removed.
      </Text>
    </Figure>
  )
}

export function ImageReference({ caption }: { caption?: string }) {
  const parts = [
    { x: 30, w: 132, text: "docker.io", name: "registry", note: "left out: docker.io" },
    { x: 186, w: 108, text: "library", name: "namespace", note: "left out: library" },
    { x: 318, w: 96, text: "nginx", name: "repository", note: "required" },
    { x: 438, w: 96, text: "alpine", name: "tag", note: "left out: latest" },
  ]
  const seps = ["/", "/", ":"]
  return (
    <Figure viewBox="0 0 760 190" label="Parts of an image reference" caption={caption}>
      {parts.map((p, i) => (
        <g key={p.name}>
          <Box x={p.x} y={36} w={p.w} h={46} tone={p.name === "repository" ? "strong" : "accent"} label={p.text} mono />
          <Text x={p.x + p.w / 2} y={104} bold size={12}>
            {p.name}
          </Text>
          <Text x={p.x + p.w / 2} y={122} muted size={11}>
            {p.note}
          </Text>
          {i < 3 && (
            <Text x={p.x + p.w + 12} y={59} mono bold size={18} muted>
              {seps[i]}
            </Text>
          )}
        </g>
      ))}
      <Box x={574} y={36} w={170} h={46} tone="success" label="@sha256:4bcf…" mono />
      <Text x={659} y={104} bold size={12}>
        digest
      </Text>
      <Text x={659} y={122} muted size={11}>
        the exact content, never moves
      </Text>
      <Text x={380} y={165} muted size={11}>
        So `nginx` means docker.io/library/nginx:latest
      </Text>
    </Figure>
  )
}

export function DockerRunSteps({ caption }: { caption?: string }) {
  const steps = [
    { t: "Pull", s: "only if missing" },
    { t: "Create", s: "a new container" },
    { t: "Add layer", s: "read-write" },
    { t: "Network", s: "gets an IP" },
    { t: "Start", s: "runs the command" },
    { t: "Exit", s: "stops, is kept" },
  ]
  const x0 = 16
  const w = 108
  const gap = 16
  return (
    <Figure viewBox="0 0 760 210" label="What docker run does, step by step" caption={caption}>
      {steps.map((st, i) => {
        const x = x0 + i * (w + gap)
        return (
          <g key={st.t}>
            <Box x={x} y={44} w={w} h={72} tone={i === 4 ? "strong" : i === 5 ? "muted" : "accent"} label={st.t} sub={st.s} />
            <circle cx={x + 16} cy={44} r={11} className="fill-card stroke-border" />
            <Text x={x + 16} y={44} bold size={11}>
              {i + 1}
            </Text>
            {i < steps.length - 1 && (
              <Arrow
                points={[
                  [x + w, 80],
                  [x + w + gap, 80],
                ]}
              />
            )}
          </g>
        )
      })}
      {[
        { from: 0, to: 0, cmd: "docker pull" },
        { from: 1, to: 3, cmd: "docker create" },
        { from: 4, to: 4, cmd: "docker start" },
      ].map((b) => {
        const xa = x0 + b.from * (w + gap)
        const xb = x0 + b.to * (w + gap) + w
        return (
          <g key={b.cmd}>
            <path d={`M${xa + 4},136 V144 H${xb - 4} V136`} className="fill-none stroke-muted-foreground/60" />
            <Text x={(xa + xb) / 2} y={162} mono size={12}>
              {b.cmd}
            </Text>
          </g>
        )
      })}
      <Text x={380} y={194} muted size={11}>
        docker run does all of it in one command
      </Text>
    </Figure>
  )
}

export function ContainerLifecycle({ caption }: { caption?: string }) {
  return (
    <Figure viewBox="0 0 760 300" label="Container states and the commands that move between them" caption={caption}>
      <Box x={30} y={70} w={150} h={52} tone="muted" label="created" mono />
      <Box x={305} y={70} w={150} h={52} tone="success" label="running" mono />
      <Box x={580} y={70} w={150} h={52} tone="warning" label="exited" mono />
      <Box x={305} y={232} w={150} h={52} tone="danger" dashed label="removed" mono />

      <Arrow
        points={[
          [380, 10],
          [380, 70],
        ]}
        label="docker run"
        labelAt={[440, 26]}
      />
      <Arrow
        points={[
          [105, 10],
          [105, 70],
        ]}
        label="docker create"
        labelAt={[170, 26]}
      />
      <Arrow
        points={[
          [180, 96],
          [305, 96],
        ]}
        label="docker start"
        labelAt={[242, 84]}
      />
      <Arrow
        points={[
          [455, 86],
          [580, 86],
        ]}
        label="docker stop / kill"
        labelAt={[517, 74]}
      />
      <Arrow
        points={[
          [580, 108],
          [455, 108],
        ]}
        label="docker start / restart"
        labelAt={[517, 124]}
      />
      <Arrow
        points={[
          [655, 122],
          [655, 258],
          [455, 258],
        ]}
        label="docker rm"
        labelAt={[700, 190]}
      />
      <Arrow
        points={[
          [105, 122],
          [105, 258],
          [305, 258],
        ]}
        label="docker rm"
        labelAt={[60, 190]}
      />
      <Arrow
        points={[
          [380, 122],
          [380, 232],
        ]}
        label="docker rm -f"
        labelAt={[430, 178]}
        tone="danger"
      />
      <Text x={517} y={56} muted size={11}>
        (or its main process ends)
      </Text>
    </Figure>
  )
}

export function PortPublishing({ caption }: { caption?: string }) {
  return (
    <Figure viewBox="0 0 760 250" label="Publishing host port 8080 to container port 80" caption={caption}>
      <Box x={10} y={98} w={140} h={60} label="curl or a browser" sub="localhost:8080" />
      <Arrow
        points={[
          [150, 128],
          [216, 128],
        ]}
      />
      <Box x={190} y={16} w={560} h={220} tone="plain" dashed label="Docker host" align="top" />
      <Box x={216} y={98} w={150} h={60} tone="accent" label=":8080" sub="on all interfaces" mono />
      <Box x={460} y={52} w={270} h={160} tone="muted" label="container web" align="top" />
      <Box x={495} y={100} w={200} h={58} tone="strong" label="nginx" sub="listening on :80" />
      <Arrow
        points={[
          [366, 128],
          [495, 128],
        ]}
        label="-p 8080:80"
        labelAt={[430, 114]}
        tone="strong"
      />
      <Text x={291} y={186} muted size={11}>
        -p 127.0.0.1:8080:80
      </Text>
      <Text x={291} y={202} muted size={11}>
        keeps it on this machine
      </Text>
    </Figure>
  )
}

export function LogsAndExec({ caption }: { caption?: string }) {
  return (
    <Figure viewBox="0 0 760 250" label="docker logs reads the main process output; docker exec starts another process" caption={caption}>
      <Box x={16} y={16} w={380} h={218} tone="plain" dashed label="container ticker" align="top" />
      <Box x={40} y={60} w={200} h={58} tone="strong" label="PID 1: the command" sub="main process" />
      <Box x={40} y={150} w={200} h={58} tone="accent" dashed label="PID 7: sh" sub="started by docker exec" />
      <Arrow
        points={[
          [240, 89],
          [456, 89],
        ]}
        label="stdout + stderr"
        labelAt={[330, 75]}
      />
      <Box x={456} y={60} w={130} h={58} tone="muted" label="json-file" sub="logging driver" mono />
      <Arrow
        points={[
          [586, 89],
          [620, 89],
        ]}
      />
      <Box x={620} y={60} w={126} h={58} label="docker logs" sub="reads it back" mono />
      <Box x={456} y={150} w={290} h={58} label="docker exec -it ticker sh" sub="a new process in a running container" mono />
      <Arrow
        points={[
          [456, 179],
          [240, 179],
        ]}
        label="starts"
        labelAt={[330, 165]}
      />
    </Figure>
  )
}
