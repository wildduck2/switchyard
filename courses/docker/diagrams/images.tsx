import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** tag -> index -> per-platform manifest -> config + layers, each addressed by digest */
export function ImageAnatomy({ caption }: { caption?: string }) {
  return (
    <Figure viewBox="0 0 760 330" label="An image reference resolves to an index, a manifest per platform, a config and layers" caption={caption}>
      <Box x={10} y={132} w={120} h={56} tone="strong" label="alpine:3.22" sub="tag, can move" mono />
      <Arrow
        points={[
          [130, 160],
          [166, 160],
        ]}
      />
      <Box x={166} y={112} w={150} h={96} tone="accent" label="Index" sub="one entry per platform" align="top" />
      <Text x={241} y={170} mono muted size={11}>
        sha256:4bcf…
      </Text>
      <Text x={241} y={188} muted size={11}>
        the digest you pin
      </Text>

      {[
        { y: 26, p: "linux/amd64" },
        { y: 136, p: "linux/arm64/v8" },
        { y: 246, p: "linux/arm/v7" },
      ].map((m, i) => (
        <g key={m.p}>
          <Arrow
            points={[
              [316, 160],
              [352, m.y + 29],
            ]}
          />
          <Box x={352} y={m.y} w={150} h={58} tone={i === 0 ? "success" : "muted"} label="Manifest" sub={m.p} />
        </g>
      ))}
      <Arrow
        points={[
          [502, 55],
          [540, 55],
        ]}
      />
      <Box x={540} y={10} w={210} h={44} tone="plain" label="Config" sub="Cmd, Env, User, history…" />
      <Box x={540} y={62} w={100} h={32} tone="muted" label="layer 1" />
      <Box x={650} y={62} w={100} h={32} tone="muted" label="layer 2" />
      <Text x={645} y={112} muted size={11}>
        blobs, each named by its own digest
      </Text>
      <Text x={600} y={190} muted size={11}>
        docker pull picks the manifest
      </Text>
      <Text x={600} y={206} muted size={11}>
        that matches your platform
      </Text>
    </Figure>
  )
}

/** push and pull move blobs between image stores; save and load move a tar file */
export function PushPull({ caption }: { caption?: string }) {
  return (
    <Figure viewBox="0 0 760 300" label="Push and pull through a registry, or save and load through a file" caption={caption}>
      <Box x={10} y={20} w={220} h={160} tone="plain" label="Your Docker host" align="top" />
      <Box x={28} y={52} w={184} h={46} tone="strong" label="learn/app:1.0" sub="as localhost:5000/learn/app" mono />
      <Box x={28} y={106} w={88} h={28} tone="muted" label="layer a" />
      <Box x={124} y={106} w={88} h={28} tone="muted" label="layer b" />
      <Box x={28} y={142} w={184} h={28} tone="muted" label="config + manifest" />

      <Box x={290} y={20} w={180} h={160} tone="accent" label="Registry" sub="localhost:5000" align="top" />
      <Box x={306} y={78} w={148} h={30} label="learn/app" sub={undefined} mono />
      <Text x={380} y={124} muted size={11}>
        tags: 1.0, latest
      </Text>
      <Text x={380} y={142} muted size={11}>
        blobs stored once
      </Text>

      <Box x={530} y={20} w={220} h={160} tone="plain" label="Another host" align="top" />
      <Box x={548} y={52} w={184} h={46} tone="strong" label="learn/app:1.0" sub="from localhost:5000" mono />
      <Text x={640} y={124} muted size={11}>
        only missing layers
      </Text>
      <Text x={640} y={140} muted size={11}>
        are downloaded
      </Text>

      <Arrow
        points={[
          [230, 80],
          [290, 80],
        ]}
        label="push"
        labelAt={[260, 66]}
        tone="strong"
      />
      <Arrow
        points={[
          [470, 80],
          [530, 80],
        ]}
        label="pull"
        labelAt={[500, 66]}
        tone="strong"
      />

      <Arrow
        points={[
          [120, 180],
          [120, 244],
          [280, 244],
        ]}
        label="docker save"
        labelAt={[196, 230]}
      />
      <Box x={280} y={224} w={200} h={40} tone="warning" label="app.tar" sub="OCI layout: index.json, blobs" mono />
      <Arrow
        points={[
          [480, 244],
          [640, 244],
          [640, 180],
        ]}
        label="docker load"
        labelAt={[560, 230]}
      />
    </Figure>
  )
}

/** docker commit turns a container's writable layer into a new image layer */
export function CommitSnapshot({ caption }: { caption?: string }) {
  return (
    <Figure viewBox="0 0 760 260" label="docker commit adds the container's changes as a new layer on top of its image" caption={caption}>
      <Box x={10} y={16} w={300} h={226} tone="plain" dashed label="container snap-src" align="top" />
      <Box x={30} y={58} w={260} h={56} tone="warning" label="writable layer" sub="A /snapshot.txt · C /etc · D /etc/motd" />
      <Box x={30} y={124} w={260} h={46} tone="muted" label="alpine:3.22 layers" sub="read-only" />
      <Text x={160} y={200} muted size={11}>
        docker diff lists the changes
      </Text>

      <Arrow
        points={[
          [310, 110],
          [420, 110],
        ]}
        label="docker commit"
        labelAt={[365, 96]}
        tone="strong"
      />

      <Box x={420} y={16} w={330} h={226} tone="accent" label="image learn/snapshot:1.0" align="top" />
      <Box x={440} y={58} w={290} h={40} tone="strong" label="new config" sub="CMD from -c, comment from -m" />
      <Box x={440} y={106} w={290} h={40} tone="success" label="new layer" sub="the container's changes, frozen" />
      <Box x={440} y={154} w={290} h={40} tone="muted" label="alpine:3.22 layers" sub="shared, not copied" />
      <Text x={585} y={220} muted size={11}>
        no record of how the files got there
      </Text>
    </Figure>
  )
}
