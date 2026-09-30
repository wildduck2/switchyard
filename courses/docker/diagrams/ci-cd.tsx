import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** the six stages of an image pipeline: a pull request stops before push, and deploy runs the digest that push returned */
export function ImagePipeline({ caption }: { caption?: string }) {
  const stages = [
    { l: "lint", s: "build --check" },
    { l: "build", s: "one image" },
    { l: "test", s: "run that image" },
    { l: "scan", s: "fixable CVEs" },
    { l: "push", s: "tags and digest" },
    { l: "deploy", s: "repo@sha256:…" },
  ]
  return (
    <Figure
      viewBox="0 0 850 280"
      label="Six stages in a row: lint, build, test, scan, push and deploy. The first four run for every pull request and push, and a failure in any of them stops everything after it. A pull request stops after scan and pushes nothing. A push to main or a release tag goes on: push gives the image its tags and returns its digest, and deploy runs that digest, the image that was tested, never a tag and never a rebuild"
      caption={caption}
    >
      <rect x={4} y={44} width={554} height={92} rx={10} className="fill-none stroke-border" strokeDasharray="4 4" />
      <Text x={281} y={32} muted size={11}>
        every pull request and push: a failure stops what follows
      </Text>
      <Text x={702} y={32} muted size={11}>
        push to main, or a tag
      </Text>
      {stages.map((s, i) => (
        <Box key={s.l} x={10 + i * 140} y={60} w={122} h={60} tone={i < 4 ? "plain" : "accent"} label={s.l} sub={s.s} />
      ))}
      {stages.slice(1).map((s, i) => (
        <Arrow
          key={s.l}
          points={[
            [134 + i * 140, 90],
            [148 + i * 140, 90],
          ]}
        />
      ))}
      <Box x={570} y={196} w={262} h={56} tone="success" label="digest sha256:2d43…" sub="the job's output" mono />
      <Arrow
        points={[
          [631, 122],
          [631, 194],
        ]}
      />
      <Arrow
        points={[
          [771, 194],
          [771, 122],
        ]}
        tone="success"
        label="needs.build.outputs"
        labelAt={[694, 164]}
      />
      <Box x={10} y={196} w={360} h={56} tone="muted" label="pull_request" sub="builds, tests and scans the change; pushes nothing" />
      <Arrow
        points={[
          [190, 194],
          [190, 138],
        ]}
        dashed
      />
    </Figure>
  )
}

/** three ways a CI job gets Docker: a daemon of its own, the host's through its socket, or no daemon at all */
export function DockerInCi({ caption }: { caption?: string }) {
  const cols = [
    {
      x: 10,
      title: "Docker-in-Docker",
      job: { l: "job: docker:29-cli", s: "DOCKER_HOST=tcp://docker:2376" },
      link: "TLS on 2376",
      mid: { l: "service: docker:29-dind", s: "a dockerd of its own, privileged", t: "accent" as const },
      end: { l: "its containers and cache", s: "gone when the job ends", t: "muted" as const },
    },
    {
      x: 290,
      title: "The host's socket",
      job: { l: "job container", s: "-v /var/run/docker.sock:…" },
      link: "the socket",
      mid: { l: "the host's dockerd", s: "in effect root on the host", t: "danger" as const },
      end: { l: "siblings of the job", s: "beside every other job's containers", t: "warning" as const },
    },
    {
      x: 570,
      title: "Rootless BuildKit",
      job: { l: "job: moby/buildkit:rootless", s: "uid 1000, not privileged" },
      link: "buildctl-daemonless.sh",
      mid: { l: "buildkitd for one build", s: "starts and stops with the command", t: "success" as const },
      end: { l: "the registry", s: "the image is pushed; no daemon stays", t: "success" as const },
    },
  ]
  return (
    <Figure
      viewBox="0 0 850 320"
      label="Three columns. Docker-in-Docker: the job's docker CLI talks over TLS on port 2376 to a docker:29-dind service container, a privileged daemon of its own whose containers and cache disappear with the job. The host's socket: the job container has /var/run/docker.sock mounted, so it drives the host's own daemon, which is in effect root on the host, and the containers it starts are siblings of the job beside every other job's. Rootless BuildKit: the job runs moby/buildkit:rootless as uid 1000 without privileges, buildctl-daemonless.sh starts a BuildKit daemon for one build and stops it, and the image goes straight to the registry"
      caption={caption}
    >
      {cols.map((c) => (
        <g key={c.title}>
          <rect x={c.x} y={36} width={270} height={274} rx={10} className="fill-none stroke-border" strokeDasharray="4 4" />
          <Text x={c.x + 135} y={26} bold size={13}>
            {c.title}
          </Text>
          <Box x={c.x + 16} y={52} w={238} h={56} label={c.job.l} sub={c.job.s} mono />
          <Arrow
            points={[
              [c.x + 135, 110],
              [c.x + 135, 148],
            ]}
            label={c.link}
            labelAt={[c.x + 140, 132]}
          />
          <Box x={c.x + 16} y={150} w={238} h={56} tone={c.mid.t} label={c.mid.l} sub={c.mid.s} />
          <Arrow
            points={[
              [c.x + 135, 208],
              [c.x + 135, 238],
            ]}
          />
          <Box x={c.x + 16} y={240} w={238} h={56} tone={c.end.t} label={c.end.l} sub={c.end.s} />
        </g>
      ))}
    </Figure>
  )
}

/** one digest moves through the environments; which copies take the signature along */
export function PromoteDigest({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 850 330"
      label="On the left, one build produces acme/web@sha256:2d43, which staging runs and tests; promoting moves the prod tag to the same digest with crane tag or imagetools create, and rolling back moves it to an older digest. On the right, the source registry holds the index 2d43 with its platform manifests, provenance and SBOM, and a cosign signature stored beside it as a referrer. Copying to the production registry with oras cp -r brings the index and the signature. Copying with imagetools create or crane copy brings the same index with the same digest but leaves the signature behind, so it must be signed again"
      caption={caption}
    >
      <Text x={140} y={24} bold size={13}>
        one repository, tags per environment
      </Text>
      <Box x={10} y={40} w={260} h={56} tone="accent" label="build once" sub="acme/web@sha256:2d43…" mono />
      <Arrow
        points={[
          [140, 98],
          [140, 136],
        ]}
      />
      <Box x={10} y={138} w={260} h={56} label="staging → 2d43…" sub="deployed and tested" mono />
      <Arrow
        points={[
          [140, 196],
          [140, 234],
        ]}
        tone="success"
        label="promote"
        labelAt={[146, 218]}
      />
      <Box x={10} y={236} w={260} h={56} tone="success" label="prod → 2d43…" sub="crane tag, imagetools create" mono />
      <Text x={140} y={316} muted size={11}>
        rollback: move prod to an older digest
      </Text>
      <Text x={615} y={24} bold size={13}>
        a registry per environment
      </Text>
      <rect x={400} y={40} width={430} height={96} rx={10} className="fill-none stroke-border" strokeDasharray="4 4" />
      <Text x={615} y={58} muted size={11}>
        source registry
      </Text>
      <Box x={414} y={68} w={250} h={56} label="index sha256:2d43…" sub="platforms, provenance, SBOM" mono />
      <Box x={676} y={68} w={140} h={56} tone="warning" label="signature" sub="a referrer" />
      <Arrow
        points={[
          [520, 138],
          [520, 196],
        ]}
        tone="success"
        label="oras cp -r"
        labelAt={[526, 170]}
        mono
      />
      <Arrow
        points={[
          [720, 138],
          [720, 196],
        ]}
        label="imagetools create, crane copy"
        labelAt={[726, 170]}
        mono
      />
      <Box x={410} y={198} w={220} h={70} tone="success" label="index + signature" sub="verifies in production" />
      <Box x={642} y={198} w={188} h={70} tone="warning" label="index only" sub="same digest; sign again" />
    </Figure>
  )
}

/** where a build's result goes with each driver, and where a named context's image is looked up */
export function BuildResultPaths({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 850 330"
      label="Two panels. On the left, the docker-container driver: BuildKit runs in a container of its own, builder-uuid, with its own cache. With load: true it exports an OCI tarball and the Engine imports it into its image store; with outputs type=docker,dest it writes the tarball to a file; with push it sends the image to a registry; with none of them the result stays in the builder's cache. A named context docker-image://lab/base is looked up in a registry, Docker Hub for a bare name, never in the Engine's image store, so an image that was only loaded is not found. On the right, the docker driver: BuildKit is part of dockerd, so its result lands in the image store directly and a named context finds lab/base there"
      caption={caption}
    >
      <rect x={4} y={36} width={446} height={286} rx={10} className="fill-none stroke-border" strokeDasharray="4 4" />
      <Text x={227} y={26} bold size={13}>
        docker-container driver
      </Text>
      <Box x={20} y={52} w={250} h={56} tone="accent" label="builder-<uuid>" sub="BuildKit in its own container" mono />
      <Box x={290} y={52} w={144} h={56} tone="muted" label="no output" sub="stays in its cache" />
      <Arrow
        points={[
          [272, 80],
          [288, 80],
        ]}
        dashed
      />
      <Box x={20} y={176} w={130} h={56} tone="success" label="image store" sub="load: true" />
      <Box x={162} y={176} w={130} h={56} label="myimage.tar" sub="type=docker,dest" mono />
      <Box x={304} y={176} w={130} h={56} label="registry" sub="push: true" />
      <Arrow
        points={[
          [60, 110],
          [60, 174],
        ]}
        tone="success"
        label="tarball, importing"
        labelAt={[134, 146]}
      />
      <Arrow
        points={[
          [227, 110],
          [227, 174],
        ]}
      />
      <Arrow
        points={[
          [250, 110],
          [250, 140],
          [369, 140],
          [369, 174],
        ]}
      />
      <Box x={20} y={256} w={414} h={52} tone="danger" label="docker-image://lab/base" sub="looked up on Docker Hub: pull access denied" mono />
      <rect x={462} y={36} width={384} height={286} rx={10} className="fill-none stroke-border" strokeDasharray="4 4" />
      <Text x={654} y={26} bold size={13}>
        docker driver
      </Text>
      <rect x={478} y={52} width={352} height={180} rx={10} className="fill-none stroke-border" />
      <Text x={654} y={72} muted size={11}>
        dockerd
      </Text>
      <Box x={494} y={90} w={150} h={56} tone="accent" label="BuildKit" sub="the default builder" />
      <Box x={664} y={90} w={150} h={56} tone="success" label="image store" sub="lab/base, results" />
      <Arrow
        points={[
          [646, 108],
          [662, 108],
        ]}
        tone="success"
      />
      <Arrow
        points={[
          [662, 132],
          [646, 132],
        ]}
      />
      <Text x={654} y={176} muted size={11}>
        results land in the store; named contexts read from it
      </Text>
      <Box x={478} y={256} w={352} h={52} tone="muted" label="no tarball, no import" sub="one daemon, one store" />
    </Figure>
  )
}

export function RegistryCopyPaths({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 850 330"
      label="Three panels. First, every tag in build-push-action: BuildKit in the builder fetches the credentials of each registry from the client and pushes the layers and the same index to localhost:5000 and localhost:5001. Second, imagetools create after the push: the buildx client on the runner reads the index, its images and attestation manifests from localhost:5000 and writes them to localhost:5001 with the runner's logins; signatures on the index are not looked up, and on registries without the referrers API the copied ones are not linked. Third, oras cp -r: the oras client copies the index and the signatures that refer to it, and writes the sha256-digest fallback tag in the destination"
      caption={caption}
    >
      <rect x={4} y={36} width={272} height={286} rx={10} className="fill-none stroke-border" strokeDasharray="4 4" />
      <Text x={140} y={26} bold size={13}>
        every tag in build-push-action
      </Text>
      <Box x={40} y={52} w={200} h={56} tone="accent" label="BuildKit" sub="in the builder" />
      <Box x={20} y={236} w={112} h={56} label="localhost:5000" sub="index + layers" mono />
      <Box x={148} y={236} w={112} h={56} label="localhost:5001" sub="index + layers" mono />
      <Arrow
        points={[
          [90, 110],
          [76, 234],
        ]}
        tone="success"
      />
      <Arrow
        points={[
          [190, 110],
          [204, 234],
        ]}
        tone="success"
      />
      <Text x={140} y={150} muted size={11}>
        credentials per registry,
      </Text>
      <Text x={140} y={166} muted size={11}>
        layers uploaded to each
      </Text>
      <rect x={290} y={36} width={272} height={286} rx={10} className="fill-none stroke-border" strokeDasharray="4 4" />
      <Text x={426} y={26} bold size={13}>
        imagetools create
      </Text>
      <Box x={306} y={52} w={240} h={48} label="localhost:5000" sub="index, images, attestations" mono />
      <Box x={326} y={140} w={200} h={52} tone="accent" label="buildx client" sub="the runner's logins" />
      <Box x={306} y={236} w={240} h={56} tone="success" label="localhost:5001" sub="same index digest" mono />
      <Arrow
        points={[
          [426, 102],
          [426, 138],
        ]}
      />
      <Arrow
        points={[
          [426, 194],
          [426, 234],
        ]}
        tone="success"
      />
      <Text x={426} y={310} muted size={11}>
        signatures: not carried
      </Text>
      <rect x={576} y={36} width={270} height={286} rx={10} className="fill-none stroke-border" strokeDasharray="4 4" />
      <Text x={711} y={26} bold size={13}>
        oras cp -r
      </Text>
      <Box x={592} y={52} w={238} h={48} label="localhost:5000" sub="index + its referrers" mono />
      <Box x={612} y={140} w={198} h={52} tone="accent" label="oras client" sub="follows the digest's referrers" />
      <Box x={592} y={236} w={238} h={56} tone="success" label="localhost:5001" sub="index, signature, sha256-… tag" mono />
      <Arrow
        points={[
          [711, 102],
          [711, 138],
        ]}
      />
      <Arrow
        points={[
          [711, 194],
          [711, 234],
        ]}
        tone="success"
      />
      <Text x={711} y={310} muted size={11}>
        only the copied digest's referrers
      </Text>
    </Figure>
  )
}

/** docker/github-builder's build.yml: a caller's one job becomes registry-identities and prepare, one build job per platform, and finalize */
export function GithubBuilderJobs({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 850 340"
      label="Your workflow has one job that calls build.yml at @v1 with inputs, secrets and permissions. Inside docker/github-builder the call becomes four jobs. registry-identities validates keyless login settings. prepare installs the pinned runtime and Cosign, verifies the pinned BuildKit, SBOM and binfmt images, turns the runner mapping and platforms into a matrix, and decides whether to sign. One build job per platform, each on its own runner, fetches the Git context from the server at the pushed commit, pushes by digest and returns a result_N output. finalize joins the digests into one index with imagetools create and your tags, or merges the local artifacts, and hands back digest, meta-json, signed and the cosign verify commands, which verify.yml can check"
      caption={caption}
    >
      <Box x={8} y={130} w={140} h={76} label="your workflow" sub="uses: build.yml@v1" mono />
      <rect x={168} y={32} width={676} height={300} rx={10} className="fill-none stroke-border" strokeDasharray="4 4" />
      <Text x={506} y={22} bold size={13}>
        docker/github-builder · build.yml
      </Text>
      <Box x={188} y={56} w={156} h={56} label="registry-identities" sub="validate logins" />
      <Box x={188} y={200} w={156} h={76} tone="accent" label="prepare" sub="pins, runners, sign" />
      <Box x={392} y={56} w={196} h={64} label="build · linux/amd64" sub="ubuntu-24.04" mono />
      <Box x={392} y={206} w={196} h={64} label="build · linux/arm64" sub="ubuntu-24.04-arm" mono />
      <Text x={490} y={146} muted size={11}>
        Git context at the commit,
      </Text>
      <Text x={490} y={162} muted size={11}>
        push by digest → result_N
      </Text>
      <Box x={636} y={126} w={192} h={84} tone="success" label="finalize" sub="imagetools create · merge" />
      <Text x={732} y={250} muted size={11}>
        digest · meta-json · signed
      </Text>
      <Text x={732} y={268} muted size={11}>
        cosign-verify-commands
      </Text>
      <Text x={732} y={286} muted size={11}>
        → verify.yml
      </Text>
      <Arrow
        points={[
          [150, 168],
          [186, 238],
        ]}
      />
      <Arrow
        points={[
          [150, 160],
          [186, 88],
        ]}
      />
      <Arrow
        points={[
          [346, 230],
          [390, 94],
        ]}
      />
      <Arrow
        points={[
          [346, 238],
          [390, 238],
        ]}
      />
      <Arrow
        points={[
          [346, 84],
          [390, 84],
        ]}
      />
      <Arrow
        points={[
          [590, 88],
          [634, 150],
        ]}
        tone="success"
      />
      <Arrow
        points={[
          [590, 238],
          [634, 186],
        ]}
        tone="success"
      />
    </Figure>
  )
}
