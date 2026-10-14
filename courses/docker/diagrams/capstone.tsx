import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** the capstone stack: web on front, cache on an internal back network, api on both */
export function CapstoneArch({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 300"
      label="Only web is published on host port 8100. web reaches api on the front network, api reaches cache on the internal back network, cache keeps its data in the cache-data volume and api reads the api_token secret"
      caption={caption}
    >
      <Box x={10} y={100} w={90} h={60} tone="strong" label="host" sub=":8100" />
      <Box x={150} y={20} w={310} h={240} tone="accent" label="network front" align="top" mono />
      <Box x={470} y={20} w={280} h={240} tone="muted" label="network back" sub="internal: true" align="top" mono />

      <Box x={180} y={100} w={140} h={60} tone="plain" label="web" sub="nginx:alpine" />
      <Box x={385} y={100} w={170} h={60} tone="plain" label="api" sub="capstone/api" />
      <Box x={595} y={100} w={140} h={60} tone="plain" label="cache" sub="redis:alpine" />

      <Arrow
        points={[
          [100, 130],
          [180, 130],
        ]}
        label="8100:80"
        labelAt={[125, 116]}
        tone="strong"
      />
      <Arrow
        points={[
          [320, 130],
          [385, 130],
        ]}
        label="api:8000"
        labelAt={[352, 116]}
      />
      <Arrow
        points={[
          [555, 130],
          [595, 130],
        ]}
        label="6379"
        labelAt={[575, 116]}
      />

      <Box x={385} y={196} w={170} h={44} tone="plain" dashed label="api_token" sub="secret file" mono />
      <Arrow
        points={[
          [470, 196],
          [470, 160],
        ]}
      />
      <Box x={595} y={196} w={140} h={44} tone="success" label="cache-data" sub="named volume" mono />
      <Arrow
        points={[
          [665, 196],
          [665, 160],
        ]}
      />

      <Text x={380} y={286} muted size={11}>
        web cannot even resolve cache; cache has no route out of back
      </Text>
    </Figure>
  )
}

/** build once, push, pin the digest, deploy, verify; a rollback is the same step with an older digest */
export function ReleaseFlow({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 260"
      label="Build and check the image, tag and push it, read its digest from the registry, reference that digest in compose.yaml, deploy with up --wait, then run a smoke test. A rollback deploys the previous digest"
      caption={caption}
    >
      <Box x={10} y={24} w={210} h={64} tone="plain" label="build + check" sub="capstone/api:1.0.0" />
      <Arrow
        points={[
          [220, 56],
          [270, 56],
        ]}
      />
      <Box x={270} y={24} w={220} h={64} tone="plain" label="tag + push" sub="localhost:5000/capstone/api:1.0.0" />
      <Arrow
        points={[
          [490, 56],
          [540, 56],
        ]}
      />
      <Box x={540} y={24} w={210} h={64} tone="accent" label="registry" sub="1.0.0 → sha256:3227…" />

      <Arrow
        points={[
          [645, 88],
          [645, 144],
        ]}
        label="digest"
        labelAt={[680, 116]}
        tone="strong"
      />

      <Box x={540} y={144} w={210} h={64} tone="strong" label="compose.yaml" sub="image: …@sha256:3227…" />
      <Arrow
        points={[
          [540, 176],
          [490, 176],
        ]}
      />
      <Box x={270} y={144} w={220} h={64} tone="plain" label="up -d --wait" sub="healthy, or it fails loudly" />
      <Arrow
        points={[
          [270, 176],
          [220, 176],
        ]}
      />
      <Box x={10} y={144} w={210} h={64} tone="success" label="smoke test" sub="/healthz and /hits via web" />

      <Text x={380} y={240} muted size={11}>
        a rollback is the same deploy with the previous digest
      </Text>
    </Figure>
  )
}

/** the release pipeline: bake, push, sign, gate, deploy by digest onto a three-manager swarm */
export function ReleasePipeline({ caption }: { caption?: string }) {
  const nodes = [
    { x: 24, n: "node1", registry: true },
    { x: 222, n: "node2", registry: false },
    { x: 420, n: "node3", registry: false },
  ]
  return (
    <Figure
      viewBox="0 0 850 340"
      label="docker buildx bake builds status for linux/amd64 and linux/arm64 with an SBOM and provenance, and pushes it to the registry at 127.0.0.1:5000, which runs on node1 with its data in the volume registry. cosign signs the index's digest. gate.sh checks that the digest is signed with the team's key, has an SBOM and has no fixable HIGH or CRITICAL vulnerabilities; a failed check stops the release. docker stack deploy runs the digest as three status tasks spread over node1, node2 and node3, all managers, published on port 8090, and a release that fails its health check rolls back"
      caption={caption}
    >
      <Box x={10} y={20} w={180} h={64} label="docker buildx bake" sub="amd64 + arm64, SBOM, provenance" />
      <Arrow
        points={[
          [192, 52],
          [228, 52],
        ]}
      />
      <Box x={230} y={20} w={190} h={64} label="push" sub="127.0.0.1:5000/status:1" mono />
      <Arrow
        points={[
          [422, 52],
          [448, 52],
        ]}
      />
      <Box x={450} y={20} w={180} h={64} label="cosign sign" sub="status@sha256:…" mono />
      <Arrow
        points={[
          [632, 52],
          [658, 52],
        ]}
      />
      <Box x={660} y={20} w={180} h={64} tone="accent" label="gate.sh" sub="signed · SBOM · no fixable HIGH" />
      <Arrow
        points={[
          [750, 86],
          [750, 148],
        ]}
        tone="success"
        label="passed"
        labelAt={[782, 120]}
      />
      <Box x={660} y={150} w={180} h={64} tone="strong" label="docker stack deploy" sub="status@sha256:…" mono />
      <Arrow
        points={[
          [658, 182],
          [622, 182],
        ]}
      />
      <Text x={750} y={240} muted size={11}>
        a failed check stops here
      </Text>
      <Text x={750} y={258} muted size={11}>
        unhealthy: it rolls back
      </Text>
      <rect x={10} y={110} width={610} height={220} rx={10} className="fill-none stroke-border" strokeDasharray="4 4" />
      <Text x={20} y={128} anchor="start" muted size={11}>
        swarm: three managers, :8090 on every node
      </Text>
      {nodes.map((n) => (
        <g key={n.n}>
          <Box x={n.x} y={140} w={186} h={176} tone="muted" label={n.n} align="top" mono />
          {n.registry && <Box x={n.x + 12} y={180} w={162} h={50} label="registry" sub="volume registry" mono />}
          <Box x={n.x + 12} y={250} w={162} h={50} tone="success" label="status" sub="task, :8080" mono />
        </g>
      ))}
    </Figure>
  )
}

/** rebalancing with --force: start-first places each new task while the old one still counts, stop-first does not */
export function RebalanceOrder({ caption }: { caption?: string }) {
  const rows = [
    {
      y: 30,
      title: "start-first",
      note: ["the old task still", "counts on its node"],
      snaps: [
        { title: "before", nodes: [[2], [1, 3], []], added: 0 },
        { title: "slot 1 replaced", nodes: [[2], [3], [1]], added: 1 },
        { title: "slot 3 replaced", nodes: [[2], [3], [1]], added: 3 },
        { title: "slot 2 replaced", nodes: [[], [3, 2], [1]], added: 2 },
      ],
    },
    {
      y: 196,
      title: "stop-first",
      note: ["the old task stops", "counting first"],
      snaps: [
        { title: "before", nodes: [[], [2, 3], [1]], added: 0 },
        { title: "slot 1 replaced", nodes: [[], [2, 3], [1]], added: 1 },
        { title: "slot 3 replaced", nodes: [[3], [2], [1]], added: 3 },
        { title: "slot 2 replaced", nodes: [[3], [2], [1]], added: 2 },
      ],
    },
  ]
  return (
    <Figure
      viewBox="0 0 850 340"
      label="docker service update --force replaces the three tasks of status one slot at a time, in the order slot 1, slot 3, slot 2. With start-first, starting from node1 with slot 2, node2 with slots 1 and 3 and node3 empty, slot 1 moves to node3, slot 3 stays on node2 and slot 2 moves from node1 to node2, leaving node1 with no task. With stop-first, starting from node2 with slots 2 and 3 and node3 with slot 1, slot 1 stays on node3, slot 3 moves to node1 and slot 2 stays on node2, one task on each node. node1 also runs the registry"
      caption={caption}
    >
      {rows.map((row) => (
        <g key={row.title}>
          <Text x={10} y={row.y + 56} anchor="start" bold size={14}>
            {row.title}
          </Text>
          {row.note.map((line, i) => (
            <Text key={line} x={10} y={row.y + 78 + i * 16} anchor="start" muted size={11}>
              {line}
            </Text>
          ))}
          {row.snaps.map((snap, s) => {
            const sx = 140 + s * 180
            const last = s === row.snaps.length - 1
            return (
              <g key={snap.title}>
                <Text x={sx + 79} y={row.y} muted size={11}>
                  {snap.title}
                </Text>
                {snap.nodes.map((tasks, n) => {
                  const nx = sx + n * 54
                  const empty = last && tasks.length === 0
                  return (
                    <g key={nx}>
                      <Box x={nx} y={row.y + 14} w={50} h={110} tone={empty ? "danger" : last ? "success" : "muted"} r={6} />
                      <Text x={nx + 25} y={row.y + 28} mono size={10}>
                        {`node${n + 1}`}
                      </Text>
                      {tasks.map((slot, k) => (
                        <Box
                          key={slot}
                          x={nx + 5}
                          y={row.y + 40 + k * 26}
                          w={40}
                          h={20}
                          r={4}
                          tone={slot === snap.added ? "accent" : "plain"}
                          label={String(slot)}
                          mono
                        />
                      ))}
                      {n === 0 && (
                        <Text x={nx + 25} y={row.y + 112} muted size={9}>
                          registry
                        </Text>
                      )}
                    </g>
                  )
                })}
                {!last && (
                  <Arrow
                    points={[
                      [sx + 160, row.y + 69],
                      [sx + 178, row.y + 69],
                    ]}
                  />
                )}
              </g>
            )
          })}
        </g>
      ))}
    </Figure>
  )
}
