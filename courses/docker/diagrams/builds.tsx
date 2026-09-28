import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** docker build: the context (minus .dockerignore) goes to BuildKit, which runs the Dockerfile and stores an image */
export function BuildFlow({ caption }: { caption?: string }) {
  return (
    <Figure viewBox="0 0 760 290" label="docker build sends the context to the builder, which runs the Dockerfile and produces an image" caption={caption}>
      <Box x={8} y={16} w={220} h={236} tone="plain" dashed label="your project folder" align="top" />
      <Box x={24} y={54} w={188} h={30} tone="accent" label="Dockerfile" mono />
      <Box x={24} y={92} w={188} h={30} tone="muted" label="app.sh, src/, …" mono />
      <Box x={24} y={130} w={188} h={30} tone="danger" dashed label="secret.env, logs/" mono />
      <Box x={24} y={178} w={188} h={56} tone="warning" label=".dockerignore" sub="drops matching paths" mono />

      <Arrow
        points={[
          [228, 108],
          [300, 108],
        ]}
        label="context"
        labelAt={[264, 94]}
        tone="strong"
      />
      <Text x={264} y={130} muted size={11} mono>
        build .
      </Text>

      <Box x={300} y={40} w={250} h={196} tone="accent" label="BuildKit builder" align="top" />
      {["FROM alpine:3.22", "WORKDIR /app", "COPY app.sh .", 'CMD ["sh", "app.sh"]'].map((t, i) => (
        <Box key={t} x={318} y={78 + i * 38} w={214} h={30} tone={i === 0 ? "muted" : "plain"} label={t} mono />
      ))}

      <Arrow
        points={[
          [550, 138],
          [610, 138],
        ]}
        tone="strong"
      />
      <Text x={580} y={124} muted size={11} mono>
        -t
      </Text>
      <Box x={610} y={96} w={140} h={84} tone="strong" label="hello-img:1.0" sub="in the image store" mono />
      <Text x={680} y={206} muted size={11}>
        docker run hello-img:1.0
      </Text>
    </Figure>
  )
}

/** once one step misses the cache, every later step runs again */
export function BuildCache({ caption }: { caption?: string }) {
  const good = [
    { t: "FROM alpine:3.22", s: "CACHED", tone: "success" },
    { t: "COPY deps.txt .", s: "CACHED", tone: "success" },
    { t: "RUN install deps (slow)", s: "CACHED", tone: "success" },
    { t: "COPY app.sh .", s: "changed, runs", tone: "warning" },
    { t: 'CMD ["sh", "app.sh"]', s: "runs", tone: "warning" },
  ] as const
  const bad = [
    { t: "FROM alpine:3.22", s: "CACHED", tone: "success" },
    { t: "COPY . .", s: "changed, runs", tone: "warning" },
    { t: "RUN install deps (slow)", s: "runs again", tone: "danger" },
    { t: 'CMD ["sh", "app.sh"]', s: "runs", tone: "warning" },
  ] as const
  return (
    <Figure viewBox="0 0 760 320" label="Build cache: put slow steps before the files that change often" caption={caption}>
      <Text x={185} y={18} bold size={13}>
        Slow step first: edit app.sh
      </Text>
      <Text x={575} y={18} bold size={13}>
        Everything copied first: edit app.sh
      </Text>
      {good.map((r, i) => (
        <g key={r.t}>
          <Box x={10} y={36 + i * 52} w={230} h={40} tone="plain" label={r.t} mono />
          <Box x={250} y={36 + i * 52} w={120} h={40} tone={r.tone} label={r.s} />
          {i < good.length - 1 && (
            <Arrow
              points={[
                [125, 76 + i * 52],
                [125, 88 + i * 52],
              ]}
            />
          )}
        </g>
      ))}
      {bad.map((r, i) => (
        <g key={r.t}>
          <Box x={400} y={36 + i * 52} w={230} h={40} tone="plain" label={r.t} mono />
          <Box x={640} y={36 + i * 52} w={110} h={40} tone={r.tone} label={r.s} />
          {i < bad.length - 1 && (
            <Arrow
              points={[
                [515, 76 + i * 52],
                [515, 88 + i * 52],
              ]}
            />
          )}
        </g>
      ))}
      <Text x={575} y={260} muted size={11}>
        After the first miss, no later step can come from the cache.
      </Text>
      <Text x={185} y={310} muted size={11}>
        Only the cheap steps after the change run again.
      </Text>
    </Figure>
  )
}

/** what ADD does with each kind of source */
export function AddSources({ caption }: { caption?: string }) {
  const rows = [
    { src: "tool.tar.gz", sub: "a local archive", out: "unpacked", outSub: "its files, in the destination", tone: "success" },
    { src: "https://…/tool.tar.gz", sub: "--checksum=sha256:…", out: "copied as it is", outSub: "--unpack=true to extract", tone: "accent" },
    { src: "https://…/site.git#v1", sub: "--checksum=<commit>", out: "checked out", outSub: "no .git, unless --keep-git-dir", tone: "accent" },
  ] as const
  return (
    <Figure
      viewBox="0 0 760 290"
      label="ADD with a local archive unpacks it; with a URL copies the file, verified by a checksum; with a Git URL checks out the ref"
      caption={caption}
    >
      <Text x={160} y={18} bold size={13}>
        ADD source
      </Text>
      <Text x={610} y={18} bold size={13}>
        In the image
      </Text>
      {rows.map((r, i) => (
        <g key={r.src}>
          <Box x={10} y={36 + i * 84} w={300} h={64} tone="plain" label={r.src} sub={r.sub} mono />
          <Box x={460} y={36 + i * 84} w={290} h={64} tone={r.tone} label={r.out} sub={r.outSub} />
          <Arrow
            points={[
              [312, 68 + i * 84],
              [458, 68 + i * 84],
            ]}
          />
        </g>
      ))}
      <Text x={380} y={282} muted size={11}>
        COPY does none of this: it copies files from the context, as they are.
      </Text>
    </Figure>
  )
}
