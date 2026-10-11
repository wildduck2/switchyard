import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** RUN under emulation against a build stage pinned to the build platform */
export function CrossCompile({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 330"
      label="Under emulation, the build stage runs on the target platform and QEMU translates every instruction of the compiler. With cross-compilation, the build stage runs on the build platform and the compiler writes code for each target platform natively"
      caption={caption}
    >
      <Box x={10} y={10} w={740} h={140} tone="muted" label="emulation" align="top" />
      <Box x={30} y={50} w={210} h={80} tone="plain" label="build stage" sub="the target's platform" />
      <Arrow
        points={[
          [240, 90],
          [275, 90],
        ]}
      />
      <Box x={275} y={50} w={210} h={80} tone="warning" label="RUN go build" sub="through QEMU" />
      <Arrow
        points={[
          [485, 90],
          [520, 90],
        ]}
      />
      <Box x={520} y={50} w={210} h={80} tone="plain" label="one binary" sub="per target, each emulated" />

      <Box x={10} y={170} w={740} h={140} tone="muted" label="cross-compilation" align="top" />
      <Box x={30} y={210} w={210} h={80} tone="plain" label="build stage" sub="--platform=$BUILDPLATFORM" mono />
      <Arrow
        points={[
          [240, 250],
          [275, 250],
        ]}
      />
      <Box x={275} y={210} w={210} h={80} tone="success" label="RUN go build" sub="GOARCH=$TARGETARCH" mono />
      <Arrow
        points={[
          [485, 250],
          [520, 250],
        ]}
      />
      <Box x={520} y={210} w={210} h={80} tone="plain" label="one binary" sub="per target, all native" />

      <Text x={380} y={326} anchor="middle" muted size={11}>
        Either way, the final stage starts from the target's base image and copies the binary in.
      </Text>
    </Figure>
  )
}

/** where --cache-to writes and --cache-from reads */
export function CacheBackends({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 300"
      label="A build exports its cache with --cache-to: inline in the image, as a separate cache image in a registry, or to a local directory. A later build, on any machine that can reach it, imports it with --cache-from"
      caption={caption}
    >
      <Box x={10} y={110} w={150} h={80} tone="strong" label="a build" sub="--cache-to" mono />

      <Box x={280} y={20} w={220} h={62} tone="accent" label="inline" sub="inside the image itself" />
      <Box x={280} y={119} w={220} h={62} tone="success" label="registry" sub="a cache image of its own" />
      <Box x={280} y={218} w={220} h={62} tone="plain" label="local" sub="a directory" />

      <Arrow
        points={[
          [160, 136],
          [280, 51],
        ]}
      />
      <Arrow
        points={[
          [160, 150],
          [280, 150],
        ]}
      />
      <Arrow
        points={[
          [160, 164],
          [280, 249],
        ]}
      />

      <Box x={620} y={110} w={130} h={80} tone="plain" label="a later build" sub="--cache-from" mono />
      <Arrow
        points={[
          [500, 51],
          [620, 136],
        ]}
      />
      <Arrow
        points={[
          [500, 150],
          [620, 150],
        ]}
      />
      <Arrow
        points={[
          [500, 249],
          [620, 164],
        ]}
      />
    </Figure>
  )
}

/** two single-platform images merged into one tag by imagetools create */
export function ImagetoolsMerge({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 250"
      label="Two images, each built on a machine of its own platform and pushed under its own tag, are merged by docker buildx imagetools create into a new index. The new index lists both images and their attestations, and no image is rebuilt or pulled"
      caption={caption}
    >
      <Box x={10} y={30} w={200} h={80} tone="plain" label="hi:amd64" sub="built on an amd64 machine" />
      <Box x={10} y={140} w={200} h={80} tone="plain" label="hi:arm64" sub="built on an arm64 machine" />
      <Arrow
        points={[
          [210, 70],
          [245, 70],
          [245, 110],
          [280, 110],
        ]}
      />
      <Arrow
        points={[
          [210, 180],
          [245, 180],
          [245, 140],
          [280, 140],
        ]}
      />
      <Box x={280} y={85} w={200} h={80} tone="accent" label="imagetools create" sub="in the registry" />
      <Arrow
        points={[
          [480, 125],
          [540, 125],
        ]}
      />
      <Box x={540} y={10} w={210} h={230} tone="muted" label="hi:1, a new index" align="top" />
      <Box x={555} y={48} w={180} h={38} tone="success" label="linux/amd64" mono />
      <Box x={555} y={94} w={180} h={38} tone="plain" label="its attestation" />
      <Box x={555} y={140} w={180} h={38} tone="success" label="linux/arm64" mono />
      <Box x={555} y={186} w={180} h={38} tone="plain" label="its attestation" />
    </Figure>
  )
}

/** where BuildKit runs for each of the four build drivers */
export function BuildDrivers({ caption }: { caption?: string }) {
  const rows = [
    { driver: "docker", where: "inside the Docker daemon", sub: "the Engine's BuildKit, results in the image store" },
    { driver: "docker-container", where: "a container on a Docker host", sub: "any moby/buildkit image, with a state volume" },
    { driver: "remote", where: "a buildkitd you run yourself", sub: "reached at tcp:// or unix://, with TLS" },
    { driver: "kubernetes", where: "pods in a cluster", sub: "a Deployment, with as many replicas as you ask" },
  ]
  return (
    <Figure
      viewBox="0 0 760 300"
      label="The docker buildx client talks to one builder. With the docker driver BuildKit runs inside the Docker daemon, with docker-container in a container that Buildx creates, with remote in a BuildKit daemon you run yourself, and with kubernetes in pods of a cluster"
      caption={caption}
    >
      <Box x={10} y={110} w={150} h={80} tone="accent" label="docker buildx" sub="the client" />
      {rows.map((r, i) => {
        const y = 10 + i * 72
        return (
          <g key={r.driver}>
            <Arrow
              points={[
                [160, 150],
                [190, 150],
                [190, y + 30],
                [220, y + 30],
              ]}
            />
            <Box x={220} y={y} w={170} h={60} tone={i === 0 ? "success" : "plain"} label={r.driver} mono />
            <Box x={400} y={y} w={350} h={60} tone="muted" label={r.where} sub={r.sub} />
          </g>
        )
      })}
    </Figure>
  )
}

/** named build contexts, each answering a name the Dockerfile uses */
export function NamedContexts({ caption }: { caption?: string }) {
  const rows = [
    { flag: "alpine:3.22=docker-image://alpine:3.21", sub: "an image instead of the one named", use: "FROM alpine:3.22" },
    { flag: "docs=./docs", sub: "a directory on the client", use: "COPY --from=docs . /usr/share/doc/app/" },
    { flag: "scripts=./scripts", sub: "a directory on the client", use: "RUN --mount=from=scripts …" },
  ]
  return (
    <Figure
      viewBox="0 0 760 250"
      label="Each --build-context flag gives a name a source: an image, or a directory on the client. Wherever the Dockerfile uses that name, in FROM, COPY --from or RUN --mount=from, the build reads the named context instead"
      caption={caption}
    >
      <Box x={400} y={10} w={350} h={230} tone="muted" label="app/Dockerfile" align="top" />
      {rows.map((r, i) => {
        const y = 40 + i * 70
        return (
          <g key={r.flag}>
            <Box x={10} y={y} w={320} h={56} tone="accent" label={r.flag} sub={r.sub} mono />
            <Arrow
              points={[
                [330, y + 28],
                [415, y + 28],
              ]}
            />
            <Box x={415} y={y + 4} w={320} h={48} tone="plain" label={r.use} mono />
          </g>
        )
      })}
    </Figure>
  )
}

/** the four default garbage collection rules of the docker driver, run in order */
export function GcRules({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 370"
      label="The docker driver's four default garbage collection rules, run in order on every pass: rule 0 deletes build contexts, cache mounts and Git checkouts unused for 48 hours while they pass 2.96 GiB; rule 1 deletes unshared records unused for 60 days while the cache is over its limits; rule 2 deletes unshared records of any age while it is over its limits; rule 3 deletes any record, shared and internal ones too, while it is over its limits"
      caption={caption}
    >
      <Text x={10} y={20} anchor="start" muted size={11}>
        which records
      </Text>
      <Text x={395} y={20} anchor="start" muted size={11}>
        not used for
      </Text>
      <Text x={560} y={20} anchor="start" muted size={11}>
        deleted while the cache is
      </Text>

      <Box x={10} y={34} w={370} h={66} tone="accent" label="rule 0: easy to recreate" sub="build contexts, cache mounts, Git checkouts" />
      <Box x={395} y={34} w={150} h={66} tone="plain" label="48 hours" />
      <Box x={560} y={34} w={190} h={66} tone="plain" label="over 2.96 GiB" sub="13.8% of the reserved space" />

      <Box x={10} y={116} w={370} h={66} tone="plain" label="rule 1: unshared records" sub="no image uses their layers" />
      <Box x={395} y={116} w={150} h={66} tone="plain" label="60 days" />
      <Box x={560} y={116} w={190} h={66} tone="plain" label="over the limits" sub="reserved, max used, min free" />

      <Box x={10} y={198} w={370} h={66} tone="plain" label="rule 2: unshared records" sub="no image uses their layers" />
      <Box x={395} y={198} w={150} h={66} tone="muted" label="any age" />
      <Box x={560} y={198} w={190} h={66} tone="plain" label="over the limits" sub="reserved, max used, min free" />

      <Box x={10} y={280} w={370} h={66} tone="strong" label="rule 3: every record" sub="shared, frontend and internal too (All: true)" />
      <Box x={395} y={280} w={150} h={66} tone="muted" label="any age" />
      <Box x={560} y={280} w={190} h={66} tone="plain" label="over the limits" sub="reserved, max used, min free" />

      <Text x={10} y={364} anchor="start" muted size={11}>
        each rule deletes only until the cache fits; the next rule starts from what is left
      </Text>
    </Figure>
  )
}
