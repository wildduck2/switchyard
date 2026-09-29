import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** the layers under dockerd on Linux and on Windows */
export function WindowsStack({ caption }: { caption?: string }) {
  const linux = [
    { l: "docker CLI", s: "unix:///var/run/docker.sock" },
    { l: "dockerd", s: "the Engine API" },
    { l: "containerd + runc", s: "a shim per container" },
    { l: "namespaces, cgroups", s: "the Linux kernel" },
    { l: "overlay2, bridge, iptables", s: "layers and networks" },
  ]
  const windows = [
    { l: "docker CLI", s: "npipe:////./pipe/docker_engine" },
    { l: "dockerd.exe", s: "the same Engine API" },
    { l: "hcsshim or containerd + runhcs", s: "com.docker.hcsshim.v1 or io.containerd.runhcs.v1" },
    { l: "HCS: namespaces, job objects", s: "the Host Compute Service" },
    { l: "windowsfilter, HNS, vSwitch", s: "layers on NTFS, networks, WinNAT" },
  ]
  return (
    <Figure
      viewBox="0 0 860 470"
      label="Two columns of five layers each. On the left, a Linux host: the docker CLI talks to dockerd over /var/run/docker.sock; dockerd asks containerd, which runs runc through a shim for each container; runc asks the Linux kernel for namespaces and cgroups; images are unpacked by overlay2 and containers are wired with a Linux bridge and iptables. On the right, a Windows host: the docker CLI talks to dockerd.exe over the named pipe docker_engine, with the same Engine API; dockerd uses either the built-in hcsshim runtime, com.docker.hcsshim.v1, or containerd with the runhcs shim, io.containerd.runhcs.v1; both call the Host Compute Service, which isolates containers with Windows namespaces and limits them with job objects; images are unpacked by the windowsfilter driver on NTFS, and the Host Network Service creates a Hyper-V virtual switch and WinNAT rules for each network. The top two layers are the same on both sides; everything below dockerd differs"
      caption={caption}
    >
      <Box x={10} y={10} w={400} h={450} tone="plain" dashed label="Linux host" align="top" />
      <Box x={450} y={10} w={400} h={450} tone="plain" dashed label="Windows host" align="top" />
      {linux.map((b, i) => (
        <g key={b.l}>
          <Box x={30} y={50 + i * 82} w={360} h={58} tone={i < 2 ? "muted" : i === 3 ? "strong" : "plain"} label={b.l} sub={b.s} mono={i !== 3} />
          {i < 4 && (
            <Arrow
              points={[
                [210, 108 + i * 82],
                [210, 132 + i * 82],
              ]}
            />
          )}
        </g>
      ))}
      {windows.map((b, i) => (
        <g key={b.l}>
          <Box x={470} y={50 + i * 82} w={360} h={58} tone={i < 2 ? "muted" : i === 3 ? "strong" : "accent"} label={b.l} sub={b.s} mono={i !== 3} />
          {i < 4 && (
            <Arrow
              points={[
                [650, 108 + i * 82],
                [650, 132 + i * 82],
              ]}
            />
          )}
        </g>
      ))}
      <Text x={430} y={120} muted size={12}>
        same
      </Text>
      <Text x={430} y={300} muted size={12}>
        different
      </Text>
    </Figure>
  )
}

/** what the host sees of a container under process and Hyper-V isolation */
export function WindowsIsolation({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 860 400"
      label="Two panels. On the left, process isolation: two containers and the host's own processes all run on one Windows kernel, the host's. A ping.exe started inside a container shows up in the host's process list with the same process ID, because the host and the container share the kernel. The container's image must have the same Windows build as the host. On the right, Hyper-V isolation: each container runs inside its own lightweight utility VM with its own Windows kernel, booted from the UtilityVM folder of the base image, on the Hyper-V hypervisor. The host's process list shows only vmwp.exe, the VM worker process, and not the ping.exe inside. The container's build may be older than the host's"
      caption={caption}
    >
      <Box x={10} y={10} w={410} h={380} tone="plain" dashed label="process isolation" align="top" />
      <Box x={30} y={50} w={170} h={140} tone="success" label="container A" sub="ping.exe, PID 3964" align="top" />
      <Box x={230} y={50} w={170} h={140} tone="success" label="container B" sub="its own C:, registry, ports" align="top" />
      <Box x={30} y={220} w={370} h={54} tone="muted" label="host processes" sub="Get-Process ping shows PID 3964" mono />
      <Box x={30} y={304} w={370} h={62} tone="strong" label="the host's Windows kernel" sub="shared: the image's build must match the host's" />
      <Arrow
        points={[
          [115, 190],
          [115, 304],
        ]}
      />
      <Arrow
        points={[
          [315, 190],
          [315, 304],
        ]}
      />

      <Box x={440} y={10} w={410} h={380} tone="plain" dashed label="Hyper-V isolation" align="top" />
      <Box x={460} y={50} w={370} h={150} tone="plain" label="utility VM" align="top" />
      <Box x={480} y={84} w={160} h={100} tone="success" label="container" sub="ping.exe" />
      <Box x={655} y={84} w={160} h={100} tone="accent" label="its own kernel" sub="booted from UtilityVM" />
      <Box x={460} y={220} w={370} h={54} tone="muted" label="host processes" sub="Get-Process vmwp: only the VM worker" mono />
      <Box x={460} y={304} w={370} h={62} tone="strong" label="Hyper-V and the host's kernel" sub="an older image build may run" />
      <Arrow
        points={[
          [645, 200],
          [645, 304],
        ]}
      />
    </Figure>
  )
}

/** one tag, many entries, and the entry each engine picks */
export function WindowsImageMatch({ caption }: { caption?: string }) {
  const entries = [
    { l: "linux/amd64", y: 60 },
    { l: "linux/arm64/v8", y: 120 },
    { l: "… 7 more Linux entries", y: 180 },
    { l: "windows/amd64 10.0.26100.33438", y: 240 },
    { l: "windows/amd64 10.0.20348.5622", y: 300 },
  ]
  const hosts = [
    { l: "Linux Engine, arm64", s: "matches os and architecture", y: 110, to: 147 },
    { l: "Windows Server 2025", s: "build 26100", y: 220, to: 267 },
    { l: "Windows Server 2022", s: "build 20348", y: 300, to: 327 },
  ]
  return (
    <Figure
      viewBox="0 0 860 370"
      label="On the left, the tag hello-world:latest points to one OCI image index. In the middle, the index's entries: linux/amd64, linux/arm64/v8, seven more Linux entries, windows/amd64 with os.version 10.0.26100.33438, and windows/amd64 with os.version 10.0.20348.5622. On the right, three engines pull the same tag. A Linux Engine on arm64 matches os and architecture and takes linux/arm64/v8. A Windows Server 2025 host, build 26100, takes the entry whose os.version starts with 10.0.26100. A Windows Server 2022 host, build 20348, takes the entry whose os.version starts with 10.0.20348"
      caption={caption}
    >
      <Box x={10} y={150} w={180} h={70} tone="strong" label="hello-world:latest" sub="one OCI image index" mono />
      <Arrow
        points={[
          [190, 185],
          [250, 185],
        ]}
      />
      <Box x={250} y={40} w={300} h={310} tone="plain" dashed label="index entries" align="top" />
      {entries.map((e) => (
        <Box key={e.l} x={265} y={e.y} w={270} h={44} tone={e.l.startsWith("windows") ? "accent" : "muted"} label={e.l} mono />
      ))}
      {hosts.map((h) => (
        <g key={h.l}>
          <Box x={620} y={h.y - 28} w={230} h={56} tone="success" label={h.l} sub={h.s} />
          <Arrow
            points={[
              [620, h.y],
              [535, h.to - 5],
            ]}
          />
        </g>
      ))}
      <Text x={735} y={40} muted size={12}>
        the same pull, three answers
      </Text>
    </Figure>
  )
}

/** the default nat network and a transparent network on one Windows host */
export function WindowsNetworks({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 860 420"
      label="A Windows host with two networks, all created by the Host Network Service. On the left, the default nat network: containers A and B each have a virtual network adapter with an address from 172.16.0.0/16, plugged into an internal Hyper-V virtual switch named nat, which has no physical adapter. Their traffic to the outside goes through WinNAT, whose port-forwarding rules and matching Windows Firewall rules HNS writes for each published port, and then out of the host's own network stack and physical adapter. On the right, a transparent network: container C's virtual adapter is plugged into an external Hyper-V virtual switch bound to the physical adapter, so C gets an address on the physical network, from a static --ip or a DHCP server, with no NAT. l2bridge networks also use an external switch, but rewrite the container's MAC address to the host's"
      caption={caption}
    >
      <Box x={10} y={10} w={840} h={400} tone="plain" dashed label="Windows host: HNS creates every switch, endpoint and rule" align="top" />
      <Box x={30} y={50} w={170} h={64} tone="success" label="container A" sub="vNIC 172.16.x.x" />
      <Box x={220} y={50} w={170} h={64} tone="success" label="container B" sub="vNIC 172.16.x.x" />
      <Box x={600} y={50} w={230} h={64} tone="success" label="container C" sub="vNIC on the LAN's subnet" />
      <Arrow
        points={[
          [115, 114],
          [115, 150],
        ]}
      />
      <Arrow
        points={[
          [305, 114],
          [305, 150],
        ]}
      />
      <Arrow
        points={[
          [715, 114],
          [715, 150],
        ]}
      />
      <Box x={30} y={150} w={360} h={60} tone="accent" label="internal vSwitch: nat" sub="no physical adapter" />
      <Box x={600} y={150} w={230} h={60} tone="accent" label="external vSwitch" sub="transparent or l2bridge" />
      <Arrow
        points={[
          [210, 210],
          [210, 246],
        ]}
      />
      <Box x={30} y={246} w={360} h={60} tone="muted" label="WinNAT and firewall rules" sub="a port mapping and an ALLOW rule per -p" />
      <Arrow
        points={[
          [210, 306],
          [210, 340],
        ]}
      />
      <Arrow
        points={[
          [715, 210],
          [715, 340],
        ]}
      />
      <Box x={30} y={340} w={800} h={54} tone="strong" label="the host's physical network adapter" sub="to the LAN" />
      <Text x={495} y={190} muted size={12}>
        no NAT: C is on the LAN
      </Text>
    </Figure>
  )
}
