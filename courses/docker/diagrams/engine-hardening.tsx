import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** a rootless daemon: RootlessKit makes a user namespace as dev, and the subordinate range maps every other UID */
export function RootlessMode({ caption }: { caption?: string }) {
  const rows = [
    ["0", "1000, dev itself"],
    ["1", "100000"],
    ["101, nginx", "100100"],
    ["65536", "165535"],
  ]
  return (
    <Figure
      viewBox="0 0 760 260"
      label="The node's own dockerd runs as root. Everything of dev's daemon runs as dev: RootlessKit creates a user namespace in which dockerd, containerd and the containers run, and /etc/subuid gives the range that other UIDs map to"
      caption={caption}
    >
      <Box x={10} y={30} w={170} h={64} tone="muted" label="dockerd" sub="the node's, as root" />
      <Text x={95} y={114} muted mono size={11}>
        /var/run/docker.sock
      </Text>
      <Box x={10} y={160} w={170} h={64} tone="plain" label="/etc/subuid" sub="dev:100000:65536" />
      <Box x={200} y={10} w={550} h={240} tone="plain" dashed label="runs as dev, UID 1000" align="top" />
      <Box x={220} y={52} w={150} h={64} tone="accent" label="rootlesskit" sub="makes the namespace" />
      <Arrow
        points={[
          [180, 192],
          [295, 192],
          [295, 116],
        ]}
        label="IDs it may map"
        labelAt={[252, 181]}
      />
      <Arrow
        points={[
          [370, 84],
          [398, 84],
        ]}
      />
      <Box x={398} y={50} w={336} h={188} tone="plain" label="user namespace" align="top" />
      <Box x={414} y={80} w={146} h={50} tone="muted" label="dockerd" sub="and containerd" />
      <Box x={572} y={80} w={146} h={50} tone="success" label="containers" sub="root in here" />
      <Text x={488} y={152} bold size={11}>
        UID inside
      </Text>
      <Text x={646} y={152} bold size={11}>
        UID on the host
      </Text>
      {rows.map(([inside, host], i) => (
        <g key={inside}>
          <Text x={488} y={172 + i * 17} mono size={11}>
            {inside}
          </Text>
          <Text x={566} y={172 + i * 17} muted size={11}>
            →
          </Text>
          <Text x={646} y={172 + i * 17} mono size={11}>
            {host}
          </Text>
        </g>
      ))}
    </Figure>
  )
}

/** rootless networking with --detach-netns: the daemon and the port listener on the node, the containers in a namespace of their own */
export function RootlessNetwork({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 300"
      label="With --detach-netns, dockerd, RootlessKit's port listener and slirp4netns run in node1's own network namespace, as dev. The containers, docker0 and tap0 are in a detached namespace. A published port is accepted by rootlesskit on node1 and handed to 127.0.0.1:8081 in the detached namespace, where a DNAT rule or docker-proxy passes it to the container. Outbound traffic leaves through tap0 to slirp4netns, which sends it from node1 as dev"
      caption={caption}
    >
      <Box x={10} y={10} w={360} h={280} tone="muted" label="node1's network namespace" align="top" />
      <Box x={30} y={56} w={140} h={54} tone="plain" label="eth0" sub="172.19.0.3" />
      <Box x={190} y={56} w={160} h={54} tone="accent" label="rootlesskit" sub="listens on :8081" />
      <Box x={30} y={146} w={140} h={54} tone="plain" label="dockerd" sub="pulls from here" />
      <Box x={190} y={146} w={160} h={54} tone="plain" label="slirp4netns" sub="TCP/IP in user space" />
      <Text x={190} y={238} muted size={11}>
        --net=host containers listen here too
      </Text>
      <Text x={190} y={258} muted mono size={11}>
        everything here runs as dev
      </Text>
      <Box x={390} y={10} w={360} h={280} tone="muted" label="the detached namespace" align="top" />
      <Box x={570} y={56} w={160} h={54} tone="accent" label="127.0.0.1:8081" sub="DNAT or docker-proxy" />
      <Box x={410} y={146} w={140} h={54} tone="plain" label="tap0" sub="10.0.2.100" />
      <Box x={410} y={222} w={140} h={54} tone="plain" label="docker0" sub="172.17.0.1" />
      <Box x={590} y={222} w={140} h={54} tone="success" label="web" sub="172.17.0.2:80" />
      <Arrow
        points={[
          [350, 83],
          [570, 83],
        ]}
        label="a published port"
        labelAt={[460, 70]}
        tone="success"
      />
      <Arrow
        points={[
          [660, 110],
          [660, 222],
        ]}
        tone="success"
      />
      <Arrow
        points={[
          [480, 222],
          [480, 200],
        ]}
      />
      <Arrow
        points={[
          [410, 173],
          [350, 173],
        ]}
        label="outbound"
        labelAt={[380, 160]}
      />
    </Figure>
  )
}

/** userns-remap: container UIDs land in the remap user's range, and the host's own IDs show as nobody */
export function UsernsRemap({ caption }: { caption?: string }) {
  const rows = [
    { inside: "UID 0", insideSub: "root in the container", host: "UID 165536", hostSub: "the range's first ID", back: false },
    { inside: "UID 1000", insideSub: "--user 1000", host: "UID 166536", hostSub: "165536 + 1000", back: false },
    { inside: "UID 65534", insideSub: "nobody", host: "UID 0", hostSub: "root's files, bind-mounted", back: true },
  ]
  return (
    <Figure
      viewBox="0 0 760 240"
      label="With userns-remap and the range dockremap:165536:65536, container UID 0 is host UID 165536 and UID 1000 is 166536. Host files owned by root, which is outside the range, show up in the container as nobody"
      caption={caption}
    >
      <Text x={160} y={22} bold size={12}>
        inside a container
      </Text>
      <Text x={380} y={22} muted mono size={11}>
        dockremap:165536:65536
      </Text>
      <Text x={600} y={22} bold size={12}>
        on the host
      </Text>
      {rows.map((r, i) => (
        <g key={r.inside}>
          <Box x={60} y={42 + i * 66} w={200} h={50} tone={r.back ? "muted" : "success"} label={r.inside} sub={r.insideSub} />
          <Box x={500} y={42 + i * 66} w={200} h={50} tone={r.back ? "danger" : "plain"} label={r.host} sub={r.hostSub} />
          <Arrow
            points={
              r.back
                ? [
                    [500, 67 + i * 66],
                    [260, 67 + i * 66],
                  ]
                : [
                    [260, 67 + i * 66],
                    [500, 67 + i * 66],
                  ]
            }
            label={r.back ? "outside the range" : undefined}
            dashed={r.back}
          />
        </g>
      ))}
    </Figure>
  )
}

/** "icc": false drops traffic between containers on the default bridge only; published ports and outbound traffic still work */
export function IccBridge({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 290"
      label='With "icc": false, the node drops traffic from one container on docker0 to another, but a published port still reaches web2 and web1 can still reach the node and the internet. On a network of your own, containers still talk to each other unless that network was created with enable_icc=false'
      caption={caption}
    >
      <Box x={10} y={10} w={360} h={186} tone="muted" label='docker0, with "icc": false' align="top" />
      <Box x={30} y={56} w={120} h={54} tone="plain" label="web1" sub="172.17.0.2" />
      <Box x={230} y={56} w={120} h={54} tone="plain" label="web2" sub="-p 8081:80" />
      <Arrow
        points={[
          [150, 83],
          [230, 83],
        ]}
        label="dropped"
        labelAt={[190, 70]}
        tone="danger"
        dashed
      />
      <Box x={390} y={10} w={360} h={186} tone="muted" label="appnet, a network of your own" align="top" />
      <Box x={410} y={56} w={120} h={54} tone="success" label="app" />
      <Box x={610} y={56} w={120} h={54} tone="success" label="api" />
      <Arrow
        points={[
          [530, 83],
          [610, 83],
        ]}
        label="allowed"
        labelAt={[570, 70]}
        tone="success"
      />
      <Text x={570} y={146} muted size={11}>
        unless it was created with
      </Text>
      <Text x={570} y={164} mono size={11}>
        -o com.docker.network.bridge.enable_icc=false
      </Text>
      <Box x={10} y={226} w={740} h={52} tone="plain" label="the node" sub="and through it, other hosts and the internet" />
      <Arrow
        points={[
          [90, 110],
          [90, 226],
        ]}
        label="outbound"
        labelAt={[90, 168]}
        tone="success"
      />
      <Arrow
        points={[
          [290, 226],
          [290, 110],
        ]}
        label="published port"
        labelAt={[290, 168]}
        tone="success"
      />
    </Figure>
  )
}

/** an authorization plugin is asked before the daemon handles a request and again before the response goes back */
export function AuthzFlow({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 260"
      label="docker run sends POST /containers/create. Before handling it, dockerd sends the method, URI and body to every authorization plugin; a denial goes back to the client as an error. Once the handler has run, dockerd asks the plugins again with the response, then returns it"
      caption={caption}
    >
      <Box x={190} y={10} w={560} h={54} tone="warning" label="authorization plugins" sub="each one in authorization-plugins must allow" />
      <Box x={10} y={126} w={140} h={60} tone="plain" label="docker run" sub="/containers/create" mono />
      <Box x={170} y={90} w={580} h={160} tone="muted" label="dockerd" align="top" />
      <Box x={190} y={126} w={160} h={60} tone="accent" label="AuthZReq" sub="method, URI, body" mono />
      <Box x={380} y={126} w={160} h={60} tone="success" label="the API handler" sub="creates the container" />
      <Box x={570} y={126} w={160} h={60} tone="accent" label="AuthZRes" sub="status, response body" mono />
      <Arrow
        points={[
          [270, 126],
          [270, 64],
        ]}
        label="allow?"
        labelAt={[300, 78]}
        tone="strong"
      />
      <Arrow
        points={[
          [650, 126],
          [650, 64],
        ]}
        label="allow?"
        labelAt={[680, 78]}
        tone="strong"
      />
      <Arrow
        points={[
          [150, 144],
          [190, 144],
        ]}
        tone="strong"
      />
      <Arrow
        points={[
          [190, 170],
          [150, 170],
        ]}
        tone="danger"
        dashed
      />
      <Text x={110} y={204} size={11} muted>
        denied: an error
      </Text>
      <Arrow
        points={[
          [350, 156],
          [380, 156],
        ]}
        tone="strong"
      />
      <Arrow
        points={[
          [540, 156],
          [570, 156],
        ]}
        tone="strong"
      />
      <Arrow
        points={[
          [650, 186],
          [650, 228],
          [40, 228],
          [40, 186],
        ]}
        label="the response"
        labelAt={[460, 228]}
        tone="success"
      />
    </Figure>
  )
}

/** Docker Desktop's VM with and without ECI: a privileged container reaches the socket, the Engine's settings and the kernel, or is refused */
export function EciBoundary({ caption }: { caption?: string }) {
  const targets = [
    { label: "docker.sock", sub: "the Engine's API" },
    { label: "daemon.json", sub: "and admin settings" },
    { label: "the kernel", sub: "modules, BPF" },
  ]
  const panels = [
    { x: 10, title: "without ECI", sub: "runc: root is the VM's root", on: false },
    { x: 390, title: "with ECI", sub: "sysbox-runc: root is UID 100000", on: true },
  ] as const
  return (
    <Figure
      viewBox="0 0 760 270"
      label="Without ECI, a privileged container in Docker Desktop's VM runs as the VM's root and reaches the Docker socket, daemon.json and the admin settings, and the kernel's global settings. With ECI, the same container runs under sysbox-runc as an unprivileged UID and each of these is refused"
      caption={caption}
    >
      {panels.map((p) => (
        <g key={p.title}>
          <Box x={p.x} y={10} w={360} h={250} tone="plain" dashed label={`Docker Desktop's VM, ${p.title}`} align="top" />
          {targets.map((t, i) => (
            <Box key={t.label} x={p.x + 14 + i * 114} y={50} w={104} h={54} tone="muted" label={t.label} sub={t.sub} />
          ))}
          {targets.map((t, i) => (
            <Arrow
              key={t.label}
              points={[
                [p.x + 66 + i * 114, 186],
                [p.x + 66 + i * 114, 104],
              ]}
              tone={p.on ? "muted" : "danger"}
              dashed={p.on}
              label={p.on ? "refused" : undefined}
              labelAt={[p.x + 66 + i * 114, 146]}
            />
          ))}
          <Box x={p.x + 14} y={186} w={332} h={56} tone={p.on ? "success" : "danger"} label="a privileged container" sub={p.sub} />
        </g>
      ))}
    </Figure>
  )
}
