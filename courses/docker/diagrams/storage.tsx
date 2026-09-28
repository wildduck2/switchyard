import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** each container gets its own thin writable layer on top of the shared, read-only image layers */
export function WritableLayer({ caption }: { caption?: string }) {
  const layers = ["layer 3: nginx configuration", "layer 2: nginx", "layer 1: Alpine base"]
  return (
    <Figure viewBox="0 0 760 290" label="Two containers share the read-only image layers; each has its own writable layer on top" caption={caption}>
      <Text x={110} y={30} bold size={12}>
        container web-1
      </Text>
      <Text x={330} y={30} bold size={12}>
        container web-2
      </Text>
      <Box x={10} y={44} w={200} h={54} tone="success" dashed label="writable layer" sub="A /root/note.txt" />
      <Box x={230} y={44} w={200} h={54} tone="success" dashed label="writable layer" sub="C /etc/nginx/nginx.conf" />
      <Arrow
        points={[
          [110, 98],
          [110, 128],
        ]}
      />
      <Arrow
        points={[
          [330, 98],
          [330, 128],
        ]}
      />
      {layers.map((l, i) => (
        <Box key={l} x={10} y={130 + i * 46} w={420} h={38} tone="muted" label={l} />
      ))}
      <Box x={470} y={44} w={280} h={54} tone="plain" label="read-write, one per container" sub="deleted together with the container" />
      <Box x={470} y={130} w={280} h={130} tone="plain" label="read-only image nginx:alpine" sub="shared by every container from it" />
      <Text x={610} y={225} muted size={11}>
        a change copies the file up first
      </Text>
      <Text x={610} y={243} muted size={11}>
        into the writable layer
      </Text>
    </Figure>
  )
}

/** where each mount type keeps its data on the host, and where it appears in the container */
export function MountTypes({ caption }: { caption?: string }) {
  const rows = [
    { host: "Docker-managed storage", hsub: "/var/lib/docker/volumes/<name>", tone: "success", kind: "volume", path: "/var/lib/postgresql/data" },
    { host: "any path on the host", hsub: "/root/lab/m06/site", tone: "accent", kind: "bind mount", path: "/usr/share/nginx/html" },
    { host: "memory", hsub: "gone when the container stops", tone: "warning", kind: "tmpfs", path: "/run/cache" },
  ] as const
  return (
    <Figure viewBox="0 0 760 280" label="Volumes live in Docker's storage area, bind mounts use any host path, tmpfs lives in memory" caption={caption}>
      <Box x={10} y={10} w={300} h={260} tone="muted" label="host (where dockerd runs)" align="top" />
      <Box x={450} y={10} w={300} h={260} tone="muted" label="container" align="top" />
      {rows.map((r, i) => {
        const y = 50 + i * 72
        return (
          <g key={r.kind}>
            <Box x={26} y={y} w={268} h={56} tone={r.tone} label={r.host} sub={r.hsub} />
            <Arrow
              points={[
                [294, y + 28],
                [466, y + 28],
              ]}
              label={r.kind}
              labelAt={[380, y + 14]}
            />
            <Box x={466} y={y} w={268} h={56} tone="plain" label={r.path} mono />
          </g>
        )
      })}
    </Figure>
  )
}

/** backing up a volume through a helper container and restoring it into a new volume */
export function VolumeBackup({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 250"
      label="Backup: a helper container reads the volume and writes a tar file to a bind mount. Restore: another helper unpacks it into a new volume"
      caption={caption}
    >
      <Text x={10} y={22} anchor="start" bold size={12}>
        back up
      </Text>
      <Box x={10} y={34} w={180} h={64} tone="success" label="volume appdata" sub="mounted at /data" />
      <Arrow
        points={[
          [190, 66],
          [220, 66],
        ]}
      />
      <Box x={220} y={34} w={320} h={64} tone="strong" label="helper: alpine" sub="tar cf /backup/appdata.tar -C /data ." mono />
      <Arrow
        points={[
          [540, 66],
          [570, 66],
        ]}
      />
      <Box x={570} y={34} w={180} h={64} tone="accent" label="appdata.tar" sub="host folder at /backup" />

      <Text x={10} y={146} anchor="start" bold size={12}>
        restore
      </Text>
      <Box x={10} y={158} w={180} h={64} tone="accent" label="appdata.tar" sub="the same host folder" />
      <Arrow
        points={[
          [190, 190],
          [220, 190],
        ]}
      />
      <Box x={220} y={158} w={320} h={64} tone="strong" label="helper: alpine" sub="tar xf /backup/appdata.tar -C /data" mono />
      <Arrow
        points={[
          [540, 190],
          [570, 190],
        ]}
      />
      <Box x={570} y={158} w={180} h={64} tone="success" label="appdata-restore" sub="new volume, then filled" />
    </Figure>
  )
}

/** the containerd image store: compressed blobs, unpacked snapshots, and a container's two snapshots on top */
export function ImageStore({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 350"
      label="docker pull stores compressed blobs in the content store and unpacks each layer into a snapshot; a container adds an init snapshot and its own writable snapshot, mounted with overlayfs"
      caption={caption}
    >
      <Box x={10} y={30} w={200} h={70} tone="plain" label="content store" sub="compressed blobs, by digest" />
      <Box x={280} y={30} w={200} h={70} tone="plain" label="snapshots" sub="one unpacked dir per layer" />
      <Box x={550} y={30} w={200} h={70} tone="accent" label="container" sub="<id>-init, then <id>" />
      <Arrow
        points={[
          [212, 65],
          [278, 65],
        ]}
        label="unpack"
      />
      <Arrow
        points={[
          [482, 65],
          [548, 65],
        ]}
        label="run"
      />
      <Text x={110} y={128} muted size={11}>
        io.containerd.content.v1.content
      </Text>
      <Text x={380} y={128} muted size={11}>
        io.containerd.snapshotter.v1.overlayfs
      </Text>
      <Text x={380} y={172} muted size={11}>
        the container's root filesystem, mounted at /var/lib/docker/rootfs/overlayfs/&lt;id&gt;
      </Text>
      <Box x={140} y={186} w={480} h={40} tone="success" label="upper: <id>, the container's writes" mono />
      <Box x={140} y={230} w={480} h={40} tone="muted" label="<id>-init: /etc/hosts, /etc/resolv.conf…" mono />
      <Box x={140} y={274} w={480} h={40} tone="muted" label="image layers, read-only" mono />
      <Text x={380} y={340} muted size={11}>
        The classic store keeps only the unpacked layers, under /var/lib/docker/overlay2.
      </Text>
    </Figure>
  )
}

/** the local driver keeps a volume's options and mounts what they name when a container needs it */
export function VolumeOptions({ caption }: { caption?: string }) {
  const sources = [
    { label: "NFS export", sub: "type=nfs, device=:/media", tone: "accent" },
    { label: "memory", sub: "type=tmpfs, device=tmpfs", tone: "warning" },
    { label: "host directory", sub: "type=none, o=bind", tone: "plain" },
  ] as const
  return (
    <Figure
      viewBox="0 0 760 280"
      label="A local volume with options names an NFS export, memory or a host directory; the daemon mounts it on the volume's _data directory when the first container using the volume starts, and unmounts it when the last one stops"
      caption={caption}
    >
      {sources.map((s, i) => {
        const y = 30 + i * 76
        return (
          <g key={s.label}>
            <Box x={10} y={y} w={220} h={56} tone={s.tone} label={s.label} sub={s.sub} />
            <Arrow
              points={[
                [230, y + 28],
                [280, 116 + i * 20],
              ]}
              dashed={i > 0}
            />
          </g>
        )
      })}
      <Box x={280} y={96} w={200} h={80} tone="success" label="volume media" sub="…/volumes/media/_data" />
      <Arrow
        points={[
          [480, 136],
          [604, 136],
        ]}
        label="-v media:/data"
        labelAt={[542, 122]}
      />
      <Box x={604} y={108} w={146} h={56} tone="plain" label="container" sub="/data" />
      <Text x={380} y={204} muted size={11}>
        mounted when the first container using it starts
      </Text>
      <Text x={380} y={222} muted size={11}>
        unmounted when the last one stops
      </Text>
      <Text x={380} y={266} muted size={11}>
        docker volume create -o type=… -o device=… -o o=… only records the options; nothing is mounted yet.
      </Text>
    </Figure>
  )
}

/** a container's root filesystem comes from its image; an image mount adds another image, read-only */
export function ImageMount({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 290"
      label="nginx:alpine gives the container its root filesystem plus a writable layer; --mount type=image adds site:1's layers at /usr/share/nginx/html, read-only"
      caption={caption}
    >
      <Box x={10} y={50} w={220} h={60} tone="plain" label="nginx:alpine" sub="the container's image" />
      <Box x={10} y={160} w={220} h={60} tone="accent" label="site:1" sub="FROM scratch: index.html" />
      <Box x={390} y={10} w={360} h={240} tone="muted" label="container web" align="top" />
      <Box x={410} y={50} w={320} h={60} tone="plain" label="/" sub="nginx:alpine's layers, and a writable layer" />
      <Box x={410} y={160} w={320} h={60} tone="accent" label="/usr/share/nginx/html" sub="site:1's layers, read-only" />
      <Arrow
        points={[
          [230, 80],
          [410, 80],
        ]}
        label="docker run"
        labelAt={[320, 66]}
      />
      <Arrow
        points={[
          [230, 190],
          [410, 190],
        ]}
        label="--mount type=image"
        labelAt={[320, 176]}
      />
      <Text x={380} y={278} muted size={11}>
        Both images are resolved when the container is created: a rebuilt site:1 needs a new container.
      </Text>
    </Figure>
  )
}
