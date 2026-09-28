import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** the docker build client talks to builders, each a BuildKit instance behind a driver */
export function BuildxBuilders({ caption }: { caption?: string }) {
  return (
    <Figure viewBox="0 0 760 290" label="Buildx is the client; builders run BuildKit, either inside dockerd or in their own container" caption={caption}>
      <Box x={10} y={100} w={170} h={80} tone="strong" label="docker build" sub="the Buildx client" mono />
      <Arrow
        points={[
          [180, 124],
          [250, 70],
        ]}
        label="default"
        labelAt={[204, 84]}
      />
      <Arrow
        points={[
          [180, 156],
          [250, 214],
        ]}
        label="--builder"
        labelAt={[204, 202]}
      />

      <Box x={250} y={16} w={260} h={112} tone="accent" label="builder default" sub="driver: docker" align="top" />
      <Box x={270} y={70} w={220} h={42} tone="plain" label="BuildKit inside dockerd" />
      <Arrow
        points={[
          [510, 72],
          [570, 72],
        ]}
        label="direct"
        labelAt={[540, 58]}
      />
      <Box x={570} y={40} w={180} h={64} tone="success" label="image store" sub="docker images" />

      <Box x={250} y={158} w={260} h={112} tone="muted" label="builder learnbuilder" sub="driver: docker-container" align="top" />
      <Box x={270} y={212} w={220} h={42} tone="plain" label="BuildKit in its own container" />
      <Arrow
        points={[
          [510, 214],
          [570, 214],
        ]}
        label="export"
        labelAt={[540, 200]}
      />
      <Box x={570} y={184} w={180} h={64} tone="plain" label="image store or registry" sub="only with --load or --push" />
    </Figure>
  )
}

/** a build stage with tools feeds only its output into a small runtime stage */
export function MultiStage({ caption }: { caption?: string }) {
  return (
    <Figure viewBox="0 0 760 270" label="Multi-stage build: tools stay in the build stage, only the result is copied into the final image" caption={caption}>
      <Box x={10} y={16} w={300} h={236} tone="muted" label="stage build" sub="FROM node:22-alpine AS build" align="top" />
      <Box x={30} y={80} w={260} h={34} tone="plain" label="node, npm, compilers" />
      <Box x={30} y={122} w={260} h={34} tone="plain" label="source code, node_modules" />
      <Box x={30} y={164} w={260} h={40} tone="success" label="/out/index.html" sub="the build result" mono />
      <Text x={160} y={232} muted size={11}>
        hundreds of MB, never shipped
      </Text>

      <Arrow
        points={[
          [290, 184],
          [450, 184],
        ]}
        label="COPY --from=build"
        labelAt={[370, 170]}
        tone="strong"
      />

      <Box x={450} y={16} w={300} h={236} tone="accent" label="final stage" sub="FROM nginx:alpine" align="top" />
      <Box x={470} y={80} w={260} h={34} tone="plain" label="nginx and Alpine" />
      <Box x={470} y={164} w={260} h={40} tone="success" label="/usr/share/nginx/html/index.html" mono />
      <Text x={600} y={232} muted size={11}>
        the image you ship: small, no build tools
      </Text>
    </Figure>
  )
}

/** the three RUN mounts and what each one leaves behind */
export function BuildMounts({ caption }: { caption?: string }) {
  const rows = [
    { m: "--mount=type=cache", what: "a folder kept between builds", left: "nothing in the image", sub: "the cache stays on the builder", tone: "success" },
    {
      m: "--mount=type=bind",
      what: "files from the context or a stage",
      left: "nothing in the image",
      sub: "read-only unless rw; writes discarded",
      tone: "accent",
    },
    { m: "--mount=type=secret", what: "a secret at /run/secrets/<id>", left: "nothing anywhere", sub: "not in layers, history or cache", tone: "warning" },
  ] as const
  return (
    <Figure viewBox="0 0 760 240" label="RUN mounts: cache, bind and secret, and what each leaves in the image" caption={caption}>
      <Text x={125} y={18} bold size={12}>
        RUN option
      </Text>
      <Text x={380} y={18} bold size={12}>
        Gives the step
      </Text>
      <Text x={640} y={18} bold size={12}>
        Leaves behind
      </Text>
      {rows.map((r, i) => {
        const y = 34 + i * 66
        return (
          <g key={r.m}>
            <Box x={10} y={y} w={230} h={48} tone="strong" label={r.m} mono />
            <Arrow
              points={[
                [240, y + 24],
                [262, y + 24],
              ]}
            />
            <Box x={262} y={y} w={236} h={48} tone={r.tone} label={r.what} />
            <Arrow
              points={[
                [498, y + 24],
                [520, y + 24],
              ]}
            />
            <Box x={520} y={y} w={236} h={48} tone="plain" label={r.left} sub={r.sub} />
          </g>
        )
      })}
    </Figure>
  )
}

/** where a build result can go */
export function Exporters({ caption }: { caption?: string }) {
  const outs = [
    { l: "image store", s: "default with the docker driver, or --load", t: "success" },
    { l: "registry", s: "--push, or --output type=registry", t: "accent" },
    { l: "folder", s: "--output type=local,dest=out", t: "plain" },
    { l: "tar file", s: "--output type=tar,dest=out.tar", t: "plain" },
  ] as const
  return (
    <Figure viewBox="0 0 760 250" label="A build's result can go to the image store, a registry, a folder or a tar file" caption={caption}>
      <Box x={10} y={90} w={200} h={70} tone="strong" label="build result" sub="the final stage, or --target" />
      {outs.map((o, i) => {
        const y = 14 + i * 58
        return (
          <g key={o.l}>
            <Arrow
              points={[
                [210, 125],
                [300, y + 22],
              ]}
            />
            <Box x={300} y={y} w={450} h={44} tone={o.t} label={o.l} sub={o.s} />
          </g>
        )
      })}
    </Figure>
  )
}

/** which tool answers which question, from before a build to after it */
export function BuildInspection({ caption }: { caption?: string }) {
  const rows = [
    { when: "before", label: "--call=targets | outline | check", sub: "what the Dockerfile offers, without building it", tone: "plain" },
    { when: "while it runs", label: "--progress=plain", sub: "every step's output, and how long it took", tone: "plain" },
    { when: "when a step fails", label: "buildx debug --on=error", sub: "a shell in the failed step's filesystem", tone: "danger" },
    { when: "afterwards", label: "buildx history · --metadata-file", sub: "the record: logs, error, materials, digests", tone: "accent" },
  ] as const
  return (
    <Figure
      viewBox="0 0 760 360"
      label="Before a build, --call describes the Dockerfile; while it runs, plain progress shows each step; when a step fails, buildx debug opens a shell there; afterwards, buildx history and the metadata file keep the record"
      caption={caption}
    >
      <Arrow
        points={[
          [30, 20],
          [30, 340],
        ]}
      />
      {rows.map((r, i) => (
        <g key={r.when}>
          <Text x={110} y={62 + i * 84} bold size={13}>
            {r.when}
          </Text>
          <Box x={210} y={30 + i * 84} w={540} h={64} tone={r.tone} label={r.label} sub={r.sub} mono />
        </g>
      ))}
    </Figure>
  )
}
