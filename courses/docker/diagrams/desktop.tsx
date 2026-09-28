import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** the processes on a Mac and what runs in Docker Desktop's VM */
export function DesktopArch({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 860 420"
      label="Two panels. On the left, the macOS host: the docker CLI and the Docker Desktop dashboard at the top; com.docker.backend below them; com.docker.vmnetd, a root helper, and com.docker.virtualization, which runs the VM with Apple's Virtualization framework; and Docker.raw, the VM's disk, a sparse file using 14G of an apparent 228G. On the right, the Linux VM with a LinuxKit kernel: dockerd and containerd at the top, containers below, the Mac's folders mounted at /host_mnt, and /dev/vda1, the ext4 disk behind /var/lib/docker. The CLI talks to the backend through ~/.docker/run/docker.sock, and the backend forwards the API to dockerd. The backend also carries published ports and outbound traffic for the containers. com.docker.virtualization serves the Mac's folders into the VM over virtiofs, and Docker.raw is attached to the VM as a virtio disk"
      caption={caption}
    >
      <Box x={10} y={10} w={380} h={400} tone="plain" dashed label="macOS host" align="top" />
      <Box x={30} y={50} w={160} h={54} tone="muted" label="docker CLI" sub="context desktop-linux" />
      <Box x={210} y={50} w={160} h={54} tone="muted" label="Docker Desktop" sub="the dashboard" />
      <Box x={30} y={150} w={340} h={60} tone="accent" label="com.docker.backend" sub="API proxy, ports, network, gRPC FUSE" mono />
      <Box x={30} y={250} w={160} h={60} tone="muted" label="com.docker.vmnetd" sub="helper that runs as root" mono />
      <Box x={210} y={250} w={160} h={60} tone="muted" label="virtualization" sub="Apple's framework" mono />
      <Box x={30} y={340} w={340} h={54} tone="strong" label="Docker.raw" sub="sparse: 14G used, 228G apparent" mono />

      <Box x={470} y={10} w={380} h={400} tone="plain" dashed label="Linux VM, kernel 6.12.76-linuxkit" align="top" />
      <Box x={490} y={50} w={160} h={54} tone="plain" label="dockerd 29.6.2" sub="API 1.55" />
      <Box x={670} y={50} w={160} h={54} tone="plain" label="containerd v2.2.5" sub="the image store" />
      <Box x={490} y={150} w={340} h={60} tone="success" label="containers" sub="root here is root in the VM, not on the Mac" />
      <Box x={490} y={250} w={340} h={60} tone="muted" label="/host_mnt/Users, /host_mnt/private, …" sub="the Mac's shared folders" mono />
      <Box x={490} y={340} w={340} h={54} tone="strong" label="/dev/vda1 (ext4)" sub="/var/lib/docker" mono />

      <Arrow
        points={[
          [110, 104],
          [110, 150],
        ]}
        label="docker.sock"
        labelAt={[160, 127]}
      />
      <Arrow
        points={[
          [370, 165],
          [430, 165],
          [430, 77],
          [490, 77],
        ]}
        label="API"
        labelAt={[450, 120]}
      />
      <Arrow
        points={[
          [370, 195],
          [490, 195],
        ]}
        label="ports, traffic"
        labelAt={[430, 225]}
      />
      <Arrow
        points={[
          [370, 280],
          [490, 280],
        ]}
        label="virtiofs"
        labelAt={[430, 268]}
      />
      <Arrow
        points={[
          [370, 367],
          [490, 367],
        ]}
        label="virtio disk"
        labelAt={[430, 355]}
      />
    </Figure>
  )
}

/** the two ways a folder on the host reaches a container */
export function DesktopFileShare({ caption }: { caption?: string }) {
  const virtual = [
    { l: "~/project", s: "a folder on the Mac" },
    { l: "virtiofs0", s: "Apple's framework serves it" },
    { l: "/run/host_virtiofs", s: "mounted in the VM" },
    { l: "/host_mnt/Users", s: "fakeowner: chown as an xattr" },
    { l: "/src", s: "the bind mount" },
  ]
  const synced = [
    { l: "~/project", s: "a folder on the Mac", x: 10 },
    { l: "sync engine", s: "watches both sides", x: 180 },
    { l: "ext4 cache", s: "a copy inside the VM", x: 350 },
    { l: "/src", s: "the bind mount", x: 690 },
  ]
  return (
    <Figure
      viewBox="0 0 860 300"
      label="Two rows. The top row is a virtual file share, the default: a folder on the Mac is served by Apple's Virtualization framework as the virtiofs device virtiofs0, mounted in the VM under /run/host_virtiofs, layered by a fakeowner file system at /host_mnt/Users that keeps ownership changes as an extended attribute, and bind mounted into the container at /src. Every read and write crosses to the Mac. The bottom row is a synchronized file share, for Pro, Team and Business: a sync engine watches the folder on the Mac and a copy in an ext4 cache inside the VM, keeps them the same in both directions, and the container's bind mount reads the cache at native speed"
      caption={caption}
    >
      <Text x={10} y={24} anchor="start" bold size={13}>
        virtual file share (the default): every access crosses to the host
      </Text>
      {virtual.map((b, i) => (
        <g key={b.l}>
          <Box x={10 + i * 170} y={44} w={150} h={62} tone={i === 4 ? "success" : i === 0 ? "strong" : "muted"} label={b.l} sub={b.s} mono />
          {i < 4 && (
            <Arrow
              points={[
                [160 + i * 170, 75],
                [180 + i * 170, 75],
              ]}
            />
          )}
        </g>
      ))}
      <Text x={10} y={164} anchor="start" bold size={13}>
        synchronized file share (Pro, Team, Business): a copy inside the VM
      </Text>
      {synced.map((b) => (
        <Box
          key={b.x}
          x={b.x}
          y={184}
          w={150}
          h={62}
          tone={b.x === 690 ? "success" : b.x === 10 ? "strong" : b.x === 350 ? "accent" : "muted"}
          label={b.l}
          sub={b.s}
          mono
        />
      ))}
      <Arrow
        points={[
          [160, 215],
          [180, 215],
        ]}
      />
      <Arrow
        points={[
          [330, 215],
          [350, 215],
        ]}
      />
      <Arrow
        points={[
          [500, 215],
          [690, 215],
        ]}
        label="native Linux speed"
        labelAt={[595, 203]}
      />
      <Text x={425} y={276} muted size={12}>
        the sync runs both ways: a change in the container reaches the Mac, and a change on the Mac reaches the cache
      </Text>
    </Figure>
  )
}

/** how traffic moves between the host, the VM and the outside */
export function DesktopNetwork({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 860 310"
      label="Two panels. On the left, the macOS host with a server listening on 127.0.0.1:8765, a browser or curl using http://localhost:9090, com.docker.backend, and the internet with any VPN or proxy below it. On the right, Docker Desktop's VM on 192.168.65.0/24, with the names host.docker.internal at 192.168.65.254 and gateway.docker.internal at 192.168.65.1, and a container. A request from the browser to localhost:9090 reaches com.docker.backend, which listens on that port and forwards it into the container. A request from the container to host.docker.internal:8765 goes out through com.docker.backend and reaches the Mac's server from 127.0.0.1. Traffic from the container to the internet also leaves through com.docker.backend, as the Mac's own traffic, so it follows the Mac's VPN and proxy"
      caption={caption}
    >
      <Box x={10} y={10} w={400} h={290} tone="plain" dashed label="macOS host" align="top" />
      <Box x={30} y={50} w={170} h={54} tone="muted" label="a server" sub="127.0.0.1:8765" mono />
      <Box x={220} y={50} w={170} h={54} tone="muted" label="browser, curl" sub="localhost:9090" mono />
      <Box x={30} y={150} w={360} h={54} tone="accent" label="com.docker.backend" sub="listens on 127.0.0.1:9090, makes the outbound connections" mono />
      <Box x={30} y={232} w={360} h={50} tone="strong" label="the internet" sub="through the Mac's VPN and proxy" />

      <Box x={450} y={10} w={400} h={290} tone="plain" dashed label="Docker Desktop's VM, 192.168.65.0/24" align="top" />
      <Box x={470} y={50} w={170} h={54} tone="muted" label="host.docker.internal" sub="192.168.65.254" mono />
      <Box x={660} y={50} w={170} h={54} tone="muted" label="gateway.docker.internal" sub="192.168.65.1" mono />
      <Box x={470} y={150} w={360} h={54} tone="success" label="a container" sub="-p 127.0.0.1:9090:80, curl host.docker.internal:8765" mono />
      <Text x={650} y={255} muted size={12}>
        no docker0 on the Mac, no route to container IPs
      </Text>

      <Arrow
        points={[
          [305, 104],
          [305, 150],
        ]}
        label=":9090"
        labelAt={[330, 127]}
      />
      <Arrow
        points={[
          [115, 150],
          [115, 104],
        ]}
        label="from 127.0.0.1"
        labelAt={[170, 127]}
      />
      <Arrow
        points={[
          [390, 168],
          [470, 168],
        ]}
        label="published"
        labelAt={[430, 156]}
      />
      <Arrow
        points={[
          [470, 190],
          [390, 190],
        ]}
        label="outbound"
        labelAt={[430, 216]}
      />
      <Arrow
        points={[
          [210, 204],
          [210, 232],
        ]}
      />
    </Figure>
  )
}
