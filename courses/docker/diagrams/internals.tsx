import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** docker run passes through the CLI, dockerd, containerd and a shim, which has runc start the process */
export function EngineChain({ caption }: { caption?: string }) {
  const chain = [
    { y: 10, label: "docker", sub: "the CLI you type into" },
    { y: 96, label: "dockerd", sub: "the Engine: API, images, networks" },
    { y: 182, label: "containerd", sub: "lifecycle, image store, snapshots" },
    { y: 268, label: "containerd-shim-runc-v2", sub: "one per container, stays running" },
  ]
  const links = ["REST API over /var/run/docker.sock", "gRPC", "starts a shim per container"]
  return (
    <Figure
      viewBox="0 0 760 360"
      label="The docker CLI calls dockerd's REST API. dockerd asks containerd over gRPC, containerd starts a shim per container, and the shim has runc create the container process, which the shim then keeps as its child while runc exits"
      caption={caption}
    >
      {chain.map((c) => (
        <Box key={c.label} x={20} y={c.y} w={300} h={52} tone={c.label === "docker" ? "strong" : "muted"} label={c.label} sub={c.sub} mono />
      ))}
      {links.map((l, i) => (
        <g key={l}>
          <Arrow
            points={[
              [170, 62 + i * 86],
              [170, 96 + i * 86],
            ]}
          />
          <Text x={182} y={79 + i * 86} muted mono size={11} anchor="start">
            {l}
          </Text>
        </g>
      ))}
      <Box x={440} y={182} w={300} h={52} dashed label="runc" sub="builds the container, then exits" mono />
      <Box x={440} y={268} w={300} h={52} tone="success" label="nginx" sub="the container: PID 1 inside it" mono />
      <Arrow
        points={[
          [320, 282],
          [380, 282],
          [380, 208],
          [440, 208],
        ]}
      />
      <Text x={388} y={246} muted mono size={11} anchor="start">
        runc create, start
      </Text>
      <Arrow
        points={[
          [320, 304],
          [440, 304],
        ]}
      />
      <Text x={380} y={316} muted size={11}>
        parent of
      </Text>
      <Arrow
        dashed
        points={[
          [590, 234],
          [590, 268],
        ]}
      />
      <Text x={440} y={30} anchor="start" size={12}>
        dockerd and containerd: long-running daemons
      </Text>
      <Text x={440} y={54} anchor="start" size={12}>
        a shim: one per container, outlives dockerd
      </Text>
      <Text x={440} y={78} anchor="start" size={12}>
        runc: runs for a moment per container
      </Text>
      <Text x={380} y={348} muted size={11}>
        with live-restore, dockerd and containerd can restart while the shims keep every container running
      </Text>
    </Figure>
  )
}

/** docker save writes an OCI image layout: index.json, an image index, a manifest per platform, and blobs */
export function OciLayout({ caption }: { caption?: string }) {
  const platforms = ["linux/amd64", "linux/arm64/v8", "linux/arm/v7", "…", "attestations"]
  const layers = ["layer 1: Alpine", "layer 2: nginx", "layers 3 to 8"]
  return (
    <Figure
      viewBox="0 0 760 320"
      label="index.json points to the image index, which lists one manifest per platform. A manifest points to one config and the layers, and every one of them is a file in blobs/sha256 named by its digest"
      caption={caption}
    >
      <Box x={10} y={120} w={130} h={60} tone="strong" label="index.json" sub="the entry point" mono />
      <Arrow
        points={[
          [140, 150],
          [180, 150],
        ]}
      />
      <Box x={180} y={20} w={180} h={250} tone="muted" label="image index" align="top" />
      {platforms.map((p, i) => (
        <Box key={p} x={195} y={50 + i * 42} w={150} h={32} tone={p === "linux/arm64/v8" ? "accent" : "plain"} label={p} mono />
      ))}
      <Arrow
        points={[
          [345, 108],
          [405, 108],
          [405, 130],
          [420, 130],
        ]}
      />
      <Box x={420} y={100} w={150} h={70} tone="accent" label="manifest" sub="one platform" />
      <Box x={610} y={20} w={140} h={56} tone="success" label="config" sub="Cmd, Env, history" />
      {layers.map((l, i) => (
        <Box key={l} x={610} y={110 + i * 50} w={140} h={40} tone="plain" label={l} />
      ))}
      <Arrow
        points={[
          [570, 120],
          [590, 120],
          [590, 48],
          [610, 48],
        ]}
      />
      <Arrow
        points={[
          [570, 150],
          [590, 150],
          [590, 180],
          [610, 180],
        ]}
      />
      <Text x={380} y={300} muted size={11}>
        every box is a file in blobs/sha256/, named by the sha256 of its bytes; docker save keeps only the local platform's blobs
      </Text>
    </Figure>
  )
}

/** the same process seen from the node and from inside its namespaces */
export function NamespaceViews({ caption }: { caption?: string }) {
  const node = [
    { pid: "1", cmd: "sandbox-dockerd supervise" },
    { pid: "33", cmd: "dockerd" },
    { pid: "47", cmd: "containerd" },
    { pid: "412", cmd: "containerd-shim-runc-v2" },
    { pid: "436", cmd: "sleep 3000" },
  ]
  return (
    <Figure
      viewBox="0 0 760 300"
      label="The node sees every process, and the container's sleep as PID 436. Inside the container's PID namespace, the same sleep is PID 1 and nothing else exists; its hostname and network are its own too"
      caption={caption}
    >
      <Box x={10} y={10} w={330} h={250} tone="muted" label="node1: the node's namespaces" align="top" />
      {node.map((p, i) => (
        <g key={p.pid}>
          <Text x={60} y={60 + i * 40} mono anchor="end">
            {p.pid}
          </Text>
          <Box x={74} y={44 + i * 40} w={250} h={32} tone={p.pid === "436" ? "success" : "plain"} label={p.cmd} mono />
        </g>
      ))}
      <Box x={420} y={10} w={330} h={250} tone="muted" label="inside the container's namespaces" align="top" />
      <Text x={470} y={220} mono anchor="end">
        1
      </Text>
      <Box x={484} y={204} w={250} h={32} tone="success" label="sleep 3000" mono />
      <Arrow
        dashed
        points={[
          [324, 220],
          [454, 220],
        ]}
      />
      <Text x={389} y={206} muted size={11}>
        same process
      </Text>
      <Text x={436} y={60} anchor="start" size={12}>
        pid: sees only its own processes
      </Text>
      <Text x={436} y={84} anchor="start" size={12}>
        uts: its own hostname
      </Text>
      <Text x={436} y={108} anchor="start" size={12}>
        net: its own eth0, routes and ports
      </Text>
      <Text x={436} y={132} anchor="start" size={12}>
        mnt: its own root filesystem
      </Text>
      <Text x={436} y={156} anchor="start" size={12}>
        ipc, cgroup, time: their own too
      </Text>
      <Text x={380} y={284} muted size={11}>
        grep NSpid /proc/436/status prints both numbers: 436 on the node, 1 inside
      </Text>
    </Figure>
  )
}

/** the cgroup v2 tree in a sandbox node: the node's own processes, Docker's containers, and one made by hand */
export function CgroupTree({ caption }: { caption?: string }) {
  const kids = [
    { y: 80, label: "init/", sub: "the node's own processes: dockerd, your shell", tone: "plain" },
    { y: 140, label: "docker/<container id>/", sub: "memory.max 67108864 · cpu.max 50000 100000", tone: "success" },
    { y: 200, label: "capped/", sub: "made with mkdir, limits written with echo", tone: "accent" },
  ] as const
  return (
    <Figure
      viewBox="0 0 760 280"
      label="Under /sys/fs/cgroup, init holds the node's processes, docker holds one directory per container with its limits, and a directory you make with mkdir becomes a cgroup of your own"
      caption={caption}
    >
      <Box x={10} y={10} w={260} h={50} tone="strong" label="/sys/fs/cgroup" sub="cgroup.subtree_control" mono />
      {kids.map((k) => (
        <g key={k.label}>
          <Arrow
            points={[
              [40, 60],
              [40, k.y + 24],
              [90, k.y + 24],
            ]}
          />
          <Box x={90} y={k.y} w={660} h={48} tone={k.tone} label={k.label} sub={k.sub} mono />
        </g>
      ))}
      <Text x={380} y={266} muted size={11}>
        each directory is a cgroup; its files are the controls, and cgroup.procs lists the processes in it
      </Text>
    </Figure>
  )
}

/** four files through two lower directories, an upper directory and the merged view */
export function OverlayMount({ caption }: { caption?: string }) {
  const files = ["a.txt", "b.txt", "c.txt", "new.txt"]
  type Cell = { label: string; sub?: string; tone: "plain" | "muted" | "accent" | "success" | "danger" } | null
  const rows: { name: string; sub: string; cells: Cell[] }[] = [
    {
      name: "merged",
      sub: "what the process sees",
      cells: [
        { label: "a.txt", sub: "from lower2", tone: "accent" },
        { label: "b.txt", sub: "from upper", tone: "accent" },
        null,
        { label: "new.txt", sub: "from upper", tone: "accent" },
      ],
    },
    {
      name: "upperdir",
      sub: "read-write",
      cells: [
        null,
        { label: "b.txt", sub: "copied up, changed", tone: "success" },
        { label: "c.txt", sub: "whiteout 0,0", tone: "danger" },
        { label: "new.txt", sub: "created", tone: "success" },
      ],
    },
    {
      name: "lowerdir 2",
      sub: "read-only, on top",
      cells: [{ label: "a.txt", sub: "wins over lower1", tone: "muted" }, null, { label: "c.txt", tone: "muted" }, null],
    },
    { name: "lowerdir 1", sub: "read-only", cells: [{ label: "a.txt", sub: "hidden", tone: "muted" }, { label: "b.txt", tone: "muted" }, null, null] },
  ]
  return (
    <Figure
      viewBox="0 0 760 300"
      label="The merged view shows each file from the highest layer that has it. A changed file is copied up into the upper directory first, and a deleted one gets a whiteout there, so the lower layers never change"
      caption={caption}
    >
      {files.map((f, i) => (
        <Text key={f} x={245 + i * 145} y={18} muted mono size={11}>
          {f}
        </Text>
      ))}
      {rows.map((r, ri) => (
        <g key={r.name}>
          <Box x={10} y={34 + ri * 60} w={150} h={48} tone={ri === 0 ? "strong" : "plain"} label={r.name} sub={r.sub} />
          {r.cells.map((c, ci) =>
            c ? (
              <Box key={files[ci]} x={180 + ci * 145} y={34 + ri * 60} w={130} h={48} tone={c.tone} label={c.label} sub={c.sub} mono />
            ) : (
              <Box key={files[ci]} x={180 + ci * 145} y={34 + ri * 60} w={130} h={48} dashed />
            ),
          )}
        </g>
      ))}
      <Text x={380} y={286} muted size={11}>
        mount -t overlay overlay -o lowerdir=lower2:lower1,upperdir=upper,workdir=work merged
      </Text>
    </Figure>
  )
}
