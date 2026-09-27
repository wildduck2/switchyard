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
