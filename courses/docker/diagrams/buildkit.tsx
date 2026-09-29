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

/** the order buildx follows to pick the builder for a command */
export function BuilderChoice({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 330"
      label="Which builder a command uses: --builder, then BUILDX_BUILDER, then the context's builder for docker build, else the builder picked with docker buildx use"
      caption={caption}
    >
      <Text x={10} y={20} muted size={11}>
        checked from top to bottom, the first match wins
      </Text>
      <Box x={10} y={34} w={420} h={58} tone="strong" label="1. --builder NAME" sub="on the command line" mono />
      <Arrow
        points={[
          [430, 63],
          [500, 63],
        ]}
      />
      <Box x={500} y={34} w={250} h={58} tone="accent" label="builder NAME" />

      <Box x={10} y={108} w={420} h={58} tone="strong" label="2. BUILDX_BUILDER=NAME" sub="in the environment" mono />
      <Arrow
        points={[
          [430, 137],
          [500, 137],
        ]}
      />
      <Box x={500} y={108} w={250} h={58} tone="accent" label="builder NAME" />

      <Box x={10} y={182} w={420} h={58} tone="muted" label="3. docker build, image build, bake, builder" sub="the CLI sets BUILDX_BUILDER to the context" />
      <Arrow
        points={[
          [430, 211],
          [500, 211],
        ]}
      />
      <Box x={500} y={182} w={250} h={58} tone="success" label="the context's builder" sub="default" mono />

      <Box x={10} y={256} w={420} h={58} tone="muted" label="4. docker buildx …, docker compose" sub="read ~/.docker/buildx/current" />
      <Arrow
        points={[
          [430, 285],
          [500, 285],
        ]}
      />
      <Box x={500} y={256} w={250} h={58} tone="plain" label="the builder from buildx use" sub="or the context's builder if none" />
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

/** which stages run for --target release: BuildKit walks the graph, the legacy builder runs every stage in order */
export function StageGraph({ caption }: { caption?: string }) {
  const kids = [
    { x: 20, name: "test", sub: "skipped", tone: "muted" },
    { x: 135, name: "debug", sub: "skipped", tone: "muted" },
    { x: 250, name: "release", sub: "target: runs", tone: "accent" },
  ] as const
  const legacy = ["base", "test", "debug", "release"]
  return (
    <Figure
      viewBox="0 0 760 300"
      label="For --target release, BuildKit runs base and release and skips test and debug; the legacy builder runs all four stages in order"
      caption={caption}
    >
      <Text x={185} y={16} bold size={12}>
        BuildKit
      </Text>
      <Box x={125} y={36} w={120} h={44} tone="success" label="base" sub="needed: runs" />
      {kids.map((k) => (
        <g key={k.name}>
          <Arrow
            points={[
              [185, 80],
              [185, 112],
              [k.x + 55, 112],
              [k.x + 55, 150],
            ]}
            tone={k.tone === "accent" ? "strong" : "muted"}
            dashed={k.tone === "muted"}
          />
          <Box x={k.x} y={150} w={110} h={46} tone={k.tone} label={k.name} sub={k.sub} dashed={k.tone === "muted"} />
        </g>
      ))}
      <Text x={185} y={126} muted size={11}>
        FROM base
      </Text>
      <Text x={185} y={226} muted size={11}>
        only the target and the stages it needs
      </Text>
      <Text x={185} y={244} muted size={11}>
        independent stages run at the same time
      </Text>

      <Text x={570} y={16} bold size={12}>
        Legacy builder (DOCKER_BUILDKIT=0)
      </Text>
      {legacy.map((n, i) => (
        <g key={n}>
          <Box
            x={470}
            y={36 + i * 58}
            w={200}
            h={40}
            tone={n === "release" ? "accent" : "plain"}
            label={`${i + 1}. ${n}`}
            sub={n === "release" ? "target" : "runs anyway"}
          />
          {i < legacy.length - 1 && (
            <Arrow
              points={[
                [570, 76 + i * 58],
                [570, 94 + i * 58],
              ]}
            />
          )}
        </g>
      ))}
      <Text x={570} y={284} muted size={11}>
        every stage up to the target, one after another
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
    { m: "--mount=type=tmpfs", what: "an empty folder in memory", left: "nothing in the image", sub: "gone when the step ends", tone: "plain" },
    { m: "--mount=type=secret", what: "a secret at /run/secrets/<id>", left: "nothing anywhere", sub: "not in layers, history or cache", tone: "warning" },
    { m: "--mount=type=ssh", what: "the client's SSH agent socket", left: "nothing anywhere", sub: "keys never leave the agent", tone: "warning" },
  ] as const
  return (
    <Figure viewBox="0 0 760 372" label="RUN mounts: cache, bind, tmpfs, secret and ssh, and what each leaves in the image" caption={caption}>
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

/** two builds that use one cache mount at the same time, under each sharing mode */
export function CacheSharing({ caption }: { caption?: string }) {
  const rows = [
    { m: "sharing=shared", note: "the default", cache: "one folder", sub: "both builds write to it at once", tone: "accent", locked: false },
    { m: "sharing=locked", note: "for apt", cache: "one folder", sub: "one writer at a time", tone: "success", locked: true },
    { m: "sharing=private", note: "a copy per writer", cache: "two folders", sub: "a new one for the second writer; both kept", tone: "plain", locked: false },
  ] as const
  return (
    <Figure viewBox="0 0 760 276" label="Two builds reach the same cache mount: shared, locked and private" caption={caption}>
      <Text x={80} y={18} bold size={12}>
        sharing
      </Text>
      <Text x={365} y={18} bold size={12}>
        two builds at once, time →
      </Text>
      <Text x={665} y={18} bold size={12}>
        cache folders
      </Text>
      {rows.map((r, i) => {
        const y = 32 + i * 80
        return (
          <g key={r.m}>
            <Box x={10} y={y} w={140} h={60} tone="strong" label={r.m} sub={r.note} mono />
            <Box x={170} y={y} w={250} h={26} tone="accent" label="build 1" />
            {r.locked ? (
              <>
                <Box x={200} y={y + 34} w={220} h={26} tone="plain" label="build 2 waits" dashed />
                <Box x={420} y={y + 34} w={140} h={26} tone="accent" label="build 2" />
              </>
            ) : (
              <Box x={200} y={y + 34} w={250} h={26} tone="accent" label="build 2" />
            )}
            <Arrow
              points={[
                [r.locked ? 560 : 450, y + 30],
                [580, y + 30],
              ]}
            />
            <Box x={580} y={y} w={170} h={60} tone={r.tone} label={r.cache} sub={r.sub} />
          </g>
        )
      })}
    </Figure>
  )
}

/** where a build result can go */
export function Exporters({ caption }: { caption?: string }) {
  const outs = [
    { l: "image store", s: "the docker driver's default · --load · type=image", t: "success", d: false },
    { l: "registry", s: "--push · type=registry · type=image,push=true", t: "accent", d: false },
    { l: "docker load tarball", s: "type=docker,dest=img.tar", t: "plain", d: false },
    { l: "OCI image layout", s: "type=oci,dest=img.tar · tar=false for a folder", t: "plain", d: false },
    { l: "folder of files", s: "-o out · type=local,dest=out", t: "plain", d: false },
    { l: "tar of files", s: "-o - · type=tar,dest=out.tar", t: "plain", d: false },
    { l: "build cache only", s: "type=cacheonly · a docker-container builder's default", t: "plain", d: true },
  ] as const
  return (
    <Figure
      viewBox="0 0 760 420"
      label="A build's result can go to the image store, a registry, a docker load tarball, an OCI image layout, a folder of files, a tar of files, or only the build cache"
      caption={caption}
    >
      <Box x={10} y={175} w={200} h={70} tone="strong" label="build result" sub="the final stage, or --target" />
      {outs.map((o, i) => {
        const y = 14 + i * 58
        return (
          <g key={o.l}>
            <Arrow
              points={[
                [210, 210],
                [300, y + 22],
              ]}
            />
            <Box x={300} y={y} w={450} h={44} tone={o.t} label={o.l} sub={o.s} dashed={o.d} />
          </g>
        )
      })}
    </Figure>
  )
}

/** how the image exporter picks the blob it writes for each layer */
export function LayerCompression({ caption }: { caption?: string }) {
  const rows = [
    { when: "no blob yet", sub: "a new layer, first export", to: "compress it now", toSub: "with the type and level you asked for", tone: "accent" },
    {
      when: "a blob of the asked-for type",
      sub: "from the base image or the cache",
      to: "reuse it",
      toSub: "at whatever level it was made with",
      tone: "plain",
    },
    {
      when: "only a blob of another type",
      sub: "say gzip, when you ask for zstd",
      to: "reuse it as it is",
      toSub: "force-compression=true compresses it again",
      tone: "plain",
    },
  ] as const
  return (
    <Figure
      viewBox="0 0 760 270"
      label="For each layer, the image exporter compresses a new layer with the type and level asked for, reuses a blob of the asked-for type at whatever level it was made with, and reuses a blob of another type as it is unless force-compression is set, which compresses it again"
      caption={caption}
    >
      <Box x={10} y={103} w={130} h={64} tone="strong" label="each layer" sub="at export time" />
      {rows.map((r, i) => {
        const y = 14 + i * 88
        return (
          <g key={r.to}>
            <Arrow
              points={[
                [140, 135],
                [170, y + 30],
              ]}
            />
            <Box x={170} y={y} w={260} h={60} tone="plain" label={r.when} sub={r.sub} />
            <Arrow
              points={[
                [430, y + 30],
                [455, y + 30],
              ]}
            />
            <Box x={455} y={y} w={295} h={60} tone={r.tone} label={r.to} sub={r.toSub} />
          </g>
        )
      })}
    </Figure>
  )
}

/** the order BuildKit looks for Git and HTTP authentication secrets, and which one is sent */
export function AuthSecrets({ caption }: { caption?: string }) {
  const git = [
    { label: "GIT_AUTH_HEADER.<host>", sub: "this host only; <host> keeps its port" },
    { label: "GIT_AUTH_TOKEN.<host>", sub: "sent as basic x-access-token:<token>" },
    { label: "GIT_AUTH_HEADER", sub: "any host; sent as it is" },
    { label: "GIT_AUTH_TOKEN", sub: "any host; basic x-access-token:<token>" },
  ]
  const http = [
    { label: "HTTP_AUTH_HEADER_<hostname>", sub: "hostname without the port; sent as it is" },
    { label: "HTTP_AUTH_TOKEN_<hostname>", sub: "sent as Bearer <token>" },
  ]
  return (
    <Figure
      viewBox="0 0 760 400"
      label="For a Git context or ADD of a Git URL, BuildKit looks for GIT_AUTH_HEADER.host, GIT_AUTH_TOKEN.host, GIT_AUTH_HEADER and GIT_AUTH_TOKEN in that order and sends only the first one that exists; for an ADD download it sets HTTP_AUTH_HEADER_hostname and then HTTP_AUTH_TOKEN_hostname, so the token wins when both exist"
      caption={caption}
    >
      <Text x={190} y={22} bold size={13} anchor="middle">
        Git: a context or ADD of a .git URL
      </Text>
      <Text x={570} y={22} bold size={13} anchor="middle">
        HTTP: ADD of any other URL
      </Text>
      {git.map((g, i) => {
        const y = 36 + i * 70
        return (
          <g key={g.label}>
            <Box x={10} y={y} w={360} h={54} tone="plain" label={g.label} sub={g.sub} mono />
            <Arrow
              points={[
                [190, y + 54],
                [190, y + 70],
              ]}
            />
          </g>
        )
      })}
      <Box x={10} y={316} w={360} h={70} tone="danger" label="the first one that exists is sent" sub="even when it is wrong; the rest are never tried" />
      {http.map((h, i) => {
        const y = 36 + i * 70
        return (
          <g key={h.label}>
            <Box x={390} y={y} w={360} h={54} tone="plain" label={h.label} sub={h.sub} mono />
            <Arrow
              points={[
                [570, y + 54],
                [570, i === http.length - 1 ? 316 : y + 70],
              ]}
            />
          </g>
        )
      })}
      <Box x={390} y={316} w={360} h={70} tone="accent" label="each one that exists is set, in turn" sub="so the token, set last, wins" />
    </Figure>
  )
}

/** which tool answers which question, from before a build to after it */
export function BuildInspection({ caption }: { caption?: string }) {
  const rows = [
    { when: "before", label: "--call=targets | outline | check", sub: "what the Dockerfile offers, without building it", tone: "plain" },
    { when: "while it runs", label: "--progress=plain", sub: "every step's output, and how long it took", tone: "plain" },
    { when: "when a step fails", label: "buildx debug --on=error", sub: "a shell in the failed step's filesystem", tone: "danger" },
    { when: "afterwards", label: "buildx history · --metadata-file", sub: "the record: logs, error, materials, digests, trace", tone: "accent" },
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

/** the three filesystems buildx debug can put you in for a failed RUN step */
export function DebugRollback({ caption }: { caption?: string }) {
  const states = [
    { x: 10, title: "rollback --init", sub: "the step's starting files", files: ["/base  ✓", "/partial  ✗", "/mine  ✗"], tone: "muted" },
    { x: 265, title: "rollback", sub: "as the failed command left them", files: ["/base  ✓", "/partial  ✓", "/mine  ✗"], tone: "danger" },
    { x: 520, title: "the shell you are in", sub: "plus what you changed", files: ["/base  ✓", "/partial  ✓", "/mine  ✓"], tone: "accent" },
  ] as const
  return (
    <Figure
      viewBox="0 0 760 330"
      label="For a failed RUN step, rollback --init restarts the shell on the files the step started from, rollback on the files the failed command left, and the running shell also has your own changes, which both kinds of rollback drop"
      caption={caption}
    >
      <Text x={380} y={18} bold size={12}>
        RUN echo partial &gt; /partial &amp;&amp; false
      </Text>
      {states.map((st) => (
        <g key={st.title}>
          <Box x={st.x} y={40} w={230} h={170} tone={st.tone} label={st.title} sub={st.sub} align="top" mono />
          {st.files.map((f, i) => (
            <Box key={f} x={st.x + 20} y={96 + i * 36} w={190} h={30} tone="plain" label={f} mono />
          ))}
        </g>
      ))}
      <Arrow
        points={[
          [240, 125],
          [265, 125],
        ]}
        tone="strong"
      />
      <Arrow
        points={[
          [495, 125],
          [520, 125],
        ]}
        tone="strong"
      />
      <Text x={252} y={232} muted size={11}>
        the command ran
      </Text>
      <Text x={507} y={232} muted size={11}>
        you ran touch /mine
      </Text>
      <Box
        x={10}
        y={256}
        w={740}
        h={60}
        tone="plain"
        label="Ctrl-a c switches between the shell and the (buildx) monitor"
        sub="the monitor's rollback and rollback --init start a new shell and drop what you changed"
      />
    </Figure>
  )
}

/** a global ARG reaches a stage only when consumed; child stages inherit ARG and ENV; only ENV reaches the container */
export function BuildVariables({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 340"
      label="A global ARG is visible to FROM lines; a stage sees it only after ARG NAME. A stage built FROM another inherits its ARG and ENV, a stage from another image starts empty, and only ENV reaches the container"
      caption={caption}
    >
      <Box x={10} y={10} w={740} h={52} tone="muted" label="global scope: ARG NAME=joe" sub="before the first FROM: FROM lines can use it, steps cannot" mono />
      <Arrow
        points={[
          [125, 62],
          [125, 100],
        ]}
        label="ARG NAME consumes it"
        labelAt={[190, 84]}
      />

      <Box x={10} y={100} w={230} h={136} tone="accent" label="FROM alpine AS base" align="top" mono />
      <Box x={24} y={140} w={202} h={36} tone="plain" label="ARG NAME → joe" mono />
      <Box x={24} y={184} w={202} h={36} tone="plain" label="ENV MODE=release" mono />

      <Arrow
        points={[
          [240, 168],
          [265, 168],
        ]}
        tone="strong"
      />
      <Box x={265} y={100} w={230} h={136} tone="success" label="FROM base AS build" align="top" mono />
      <Box x={279} y={140} w={202} h={36} tone="plain" label="$NAME is joe" sub="inherited" mono />
      <Box x={279} y={184} w={202} h={36} tone="plain" label="$MODE is release" sub="inherited" mono />

      <Box x={520} y={100} w={230} h={136} tone="muted" label="FROM alpine AS other" align="top" mono />
      <Box x={534} y={140} w={202} h={36} tone="plain" label="$NAME is empty" mono />
      <Box x={534} y={184} w={202} h={36} tone="plain" label="$MODE is empty" mono />

      <Arrow
        points={[
          [380, 236],
          [380, 268],
        ]}
        label="docker run"
        labelAt={[430, 254]}
      />
      <Box x={200} y={268} w={360} h={60} tone="strong" label="container from build" sub="MODE=release is set · NAME is gone: an ARG never reaches it" />
    </Figure>
  )
}

/** the BUILDKIT_* and BUILDX_* variables configure the Buildx client, grouped by what they change; none reach RUN steps */
export function BuildToolVariables({ caption }: { caption?: string }) {
  const col = [10, 260, 510]
  const groups: { x: number; y: number; title: string; lines: string[]; tone: "accent" | "plain" }[] = [
    { x: col[0], y: 110, title: "the progress display", lines: ["BUILDKIT_PROGRESS", "BUILDKIT_COLORS · NO_COLOR", "BUILDKIT_TTY_LOG_LINES"], tone: "accent" },
    { x: col[1], y: 110, title: "which builder", lines: ["BUILDX_BUILDER", "BUILDKIT_HOST", "BUILDX_CONFIG"], tone: "accent" },
    { x: col[2], y: 110, title: "Git information", lines: ["BUILDX_GIT_LABELS", "BUILDX_GIT_INFO", "BUILDX_GIT_CHECK_DIRTY"], tone: "accent" },
    {
      x: col[0],
      y: 240,
      title: "the result",
      lines: ["BUILDX_NO_DEFAULT_LOAD", "BUILDX_NO_DEFAULT_ATTESTATIONS", "BUILDX_NO_DEFAULT_OCI_ARTIFACT"],
      tone: "plain",
    },
    { x: col[1], y: 240, title: "the metadata file", lines: ["BUILDX_METADATA_PROVENANCE", "BUILDX_METADATA_WARNINGS"], tone: "plain" },
    {
      x: col[2],
      y: 240,
      title: "remote Bake files",
      lines: ["BUILDX_BAKE_FILE", "BUILDX_BAKE_PATH_SEPARATOR", "BUILDX_BAKE_GIT_AUTH_TOKEN", "…_AUTH_HEADER · BUILDX_BAKE_GIT_SSH"],
      tone: "plain",
    },
  ]
  return (
    <Figure
      viewBox="0 0 760 432"
      label="The Buildx client reads the BUILDKIT_ and BUILDX_ variables when it starts. They change the progress display, the builder, the Git information, the result, the metadata file and how Bake loads files. None of them reach RUN steps in the build container"
      caption={caption}
    >
      <Box x={200} y={10} w={360} h={56} tone="strong" label="Buildx client" sub="docker build, docker buildx build, docker buildx bake" />
      <Arrow
        points={[
          [380, 66],
          [380, 88],
          [130, 88],
          [130, 110],
        ]}
      />
      <Arrow
        points={[
          [380, 66],
          [380, 110],
        ]}
      />
      <Arrow
        points={[
          [380, 66],
          [380, 88],
          [630, 88],
          [630, 110],
        ]}
      />
      {groups.map((g) => (
        <g key={g.title}>
          <Box x={g.x} y={g.y} w={240} h={120} tone={g.tone} label={g.title} align="top" />
          {g.lines.map((line, i) => (
            <Text key={line} x={g.x + 120} y={g.y + 46 + i * 18} size={11} mono>
              {line}
            </Text>
          ))}
        </g>
      ))}
      <Box
        x={10}
        y={374}
        w={740}
        h={52}
        tone="muted"
        dashed
        label="RUN steps in the build container"
        sub="none of these variables reach them: an ARG, an ENV or a secret does that"
      />
    </Figure>
  )
}

export function ReproducibleBuilds({ caption }: { caption?: string }) {
  const rows: { what: string; whatSub: string; fix: string; fixSub: string }[] = [
    {
      what: "the base image",
      whatSub: "a tag such as alpine:3.22 moves to each new release",
      fix: "a digest",
      fixSub: "FROM …@sha256, or a source policy CONVERT rule",
    },
    {
      what: "config and history created",
      whatSub: "the time each build ran",
      fix: "SOURCE_DATE_EPOCH",
      fixSub: "0, a commit time, a Dockerfile default or context",
    },
    {
      what: "file times in new layers",
      whatSub: "RUN writes now; a fresh clone dates every file",
      fix: "rewrite-timestamp=true",
      fixSub: "clamps later times down to the epoch",
    },
    {
      what: "local and tar files, the index",
      whatSub: "exported files and the created annotation",
      fix: "SOURCE_DATE_EPOCH",
      fixSub: "no exporter option needed",
    },
    {
      what: "the provenance attestation",
      whatSub: "invocationId, startedOn, finishedOn",
      fix: "compare the image manifest",
      fixSub: "or build with --provenance=false",
    },
  ]
  return (
    <Figure
      viewBox="0 0 760 404"
      label="Five things differ between two builds of the same source, each with what makes it equal: the base image is pinned by a digest or a source policy, the config and history times by SOURCE_DATE_EPOCH, file times in new layers by rewrite-timestamp, exported files and the index annotation by SOURCE_DATE_EPOCH, and the provenance attestation never matches, so compare the image manifest"
      caption={caption}
    >
      <Text x={175} y={24} bold>
        what differs between two builds
      </Text>
      <Text x={585} y={24} bold>
        what makes it equal
      </Text>
      {rows.map((r, i) => {
        const y = 42 + i * 72
        const last = i === rows.length - 1
        return (
          <g key={r.what}>
            <Box x={10} y={y} w={330} h={58} tone={last ? "muted" : "plain"} dashed={last} label={r.what} sub={r.whatSub} />
            <Arrow
              points={[
                [340, y + 29],
                [420, y + 29],
              ]}
            />
            <Box x={420} y={y} w={330} h={58} tone={last ? "muted" : "accent"} label={r.fix} sub={r.fixSub} mono={!last && i !== 0} />
          </g>
        )
      })}
    </Figure>
  )
}
