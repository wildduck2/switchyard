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
