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
