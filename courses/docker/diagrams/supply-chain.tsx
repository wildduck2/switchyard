import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** BuildKit's attestations: a manifest of their own in the image index, next to the image it describes */
export function AttestationIndex({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 300"
      label="The tag localhost:5000/app:1 points to an image index. The index lists two manifests: the image for linux/arm64, with its config and layers, and an attestation manifest with the platform unknown/unknown, whose annotations name the image's digest. The attestation manifest's layers are in-toto statements: an SPDX SBOM and SLSA provenance. docker run picks the image for its platform, and the attestation manifest, with no platform, is never run"
      caption={caption}
    >
      <Box x={10} y={110} w={210} h={70} tone="accent" label="localhost:5000/app:1" sub="image index" />
      <Box x={290} y={20} w={220} h={64} tone="success" label="linux/arm64" sub="image manifest sha256:3553…" />
      <Box x={570} y={20} w={180} h={64} tone="muted" label="config and layers" sub="what docker run uses" />
      <Box x={290} y={186} w={220} h={64} tone="plain" label="unknown/unknown" sub="attestation manifest" />
      <Box x={570} y={156} w={180} h={56} tone="plain" label="SBOM" sub="https://spdx.dev/Document" />
      <Box x={570} y={228} w={180} h={56} tone="plain" label="provenance" sub="https://slsa.dev/provenance/v1" />
      <Arrow
        points={[
          [222, 130],
          [256, 130],
          [256, 52],
          [288, 52],
        ]}
      />
      <Arrow
        points={[
          [222, 160],
          [256, 160],
          [256, 218],
          [288, 218],
        ]}
      />
      <Arrow
        points={[
          [512, 52],
          [568, 52],
        ]}
      />
      <Arrow
        points={[
          [512, 208],
          [540, 208],
          [540, 184],
          [568, 184],
        ]}
      />
      <Arrow
        points={[
          [512, 230],
          [540, 230],
          [540, 256],
          [568, 256],
        ]}
      />
      <Arrow
        points={[
          [400, 184],
          [400, 86],
        ]}
        label="reference.digest"
        labelAt={[472, 135]}
        dashed
      />
      <Text x={400} y={272} muted size={11.5}>
        no platform: nothing runs it
      </Text>
    </Figure>
  )
}

/** keyless signing: a CI job's OIDC identity becomes a short-lived certificate, and the log records its use */
export function KeylessSigning({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 820 330"
      label="A CI job gets an identity token from its OIDC provider, which names its repository, workflow and branch. Fulcio checks the token and issues a certificate for that identity, valid for ten minutes, for a key the job has just made. The job signs the image's digest, Rekor records the signature and certificate in its public log, and the signature goes to the registry as a referrer of the image. cosign verify reads the signature from the registry, checks that the certificate chains to Fulcio's root and names the expected identity and issuer, and that Rekor logged it while the certificate was valid"
      caption={caption}
    >
      <Box x={10} y={138} w={190} h={64} tone="accent" label="CI job" sub="repository, workflow, branch" />
      <Box x={10} y={258} w={190} h={60} tone="muted" label="OIDC provider" sub="the CI's token service" />
      <Box x={330} y={20} w={190} h={60} tone="plain" label="Fulcio" sub="10-minute certificate" />
      <Box x={330} y={138} w={190} h={64} tone="plain" label="Rekor" sub="public transparency log" />
      <Box x={330} y={258} w={190} h={60} tone="plain" label="registry" sub="signature as a referrer" />
      <Box x={630} y={138} w={180} h={64} tone="success" label="cosign verify" sub="identity and issuer" />
      <Arrow
        points={[
          [105, 256],
          [105, 204],
        ]}
        label="① token"
        labelAt={[143, 234]}
      />
      <Arrow
        points={[
          [202, 150],
          [265, 150],
          [265, 50],
          [328, 50],
        ]}
        label="② certificate"
        labelAt={[265, 36]}
      />
      <Arrow
        points={[
          [202, 170],
          [328, 170],
        ]}
        label="③ log entry"
        labelAt={[265, 160]}
      />
      <Arrow
        points={[
          [202, 190],
          [265, 190],
          [265, 288],
          [328, 288],
        ]}
        label="④ signature"
        labelAt={[265, 308]}
      />
      <Arrow
        points={[
          [522, 50],
          [720, 50],
          [720, 136],
        ]}
        label="root certificate"
        labelAt={[620, 40]}
        dashed
      />
      <Arrow
        points={[
          [522, 170],
          [628, 170],
        ]}
        label="entry"
        labelAt={[575, 160]}
        dashed
      />
      <Arrow
        points={[
          [522, 288],
          [720, 288],
          [720, 204],
        ]}
        label="signature, certificate"
        labelAt={[620, 278]}
        dashed
      />
    </Figure>
  )
}

/** a build policy: Buildx checks every input against Dockerfile.rego before the build uses it, fetching fields a rule needs */
export function PolicyCheck({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 860 320"
      label="Before a build uses an input, Buildx checks it against Dockerfile.rego: the frontend image named by the syntax line, the images in FROM and COPY --from, downloads in ADD, and the local Dockerfile and context. Each check starts with what the reference says. When a rule needs a field the reference cannot tell, such as an image's digest, its provenance or a download's checksum, Buildx fetches it and evaluates again. An allowed input is used; a refused one stops the build with the policy's messages"
      caption={caption}
    >
      <Box x={10} y={10} w={250} h={60} tone="muted" label="# syntax=docker/dockerfile:1" sub="frontend image" mono />
      <Box x={10} y={88} w={250} h={60} tone="muted" label="FROM alpine:3.22" sub="images, COPY --from too" mono />
      <Box x={10} y={166} w={250} h={60} tone="muted" label="ADD https://…" sub="downloads, Git repositories" mono />
      <Box x={10} y={244} w={250} h={60} tone="muted" label="Dockerfile, context" sub="local files" />
      <Box x={345} y={96} w={210} h={84} tone="accent" label="Dockerfile.rego" sub="decision, once per input" />
      <Box x={345} y={244} w={210} h={60} tone="plain" label="fetch a missing field" sub="digest, provenance, checksum" />
      <Box x={660} y={50} w={190} h={64} tone="success" label="ALLOW" sub="the build uses it" />
      <Box x={660} y={170} w={190} h={64} tone="danger" label="DENY" sub="the build stops, with deny_msg" />
      {[40, 118, 196, 274].map((y, i) => (
        <Arrow
          key={y}
          points={[
            [262, y],
            [300, y],
            [300, 118 + i * 14],
            [343, 118 + i * 14],
          ]}
        />
      ))}
      <Arrow
        points={[
          [420, 182],
          [420, 242],
        ]}
        label="needed"
        labelAt={[382, 214]}
      />
      <Arrow
        points={[
          [480, 242],
          [480, 182],
        ]}
        label="again"
        labelAt={[512, 214]}
        dashed
      />
      <Arrow
        points={[
          [557, 118],
          [607, 118],
          [607, 82],
          [658, 82],
        ]}
        tone="success"
      />
      <Arrow
        points={[
          [557, 158],
          [607, 158],
          [607, 202],
          [658, 202],
        ]}
        tone="danger"
      />
    </Figure>
  )
}

/** the malicious Trivy images of March 2026 against a three-day wait: each was deleted before its wait ended */
export function CooldownTimeline({ caption }: { caption?: string }) {
  // 85 px a day from 00:00 UTC on 19 March
  const at = (day: number, hour: number) => 190 + (day - 19 + hour / 24) * 85
  const rows = [
    { y: 30, name: "0.69.4", from: at(19, 18.4), to: at(19, 22.33), shown: "about 4 hours" },
    { y: 118, name: "0.69.5, 0.69.6", from: at(22, 15.72), to: at(23, 1.43), shown: "about 10 hours" },
  ]
  return (
    <Figure
      viewBox="0 0 820 250"
      label="A timeline from 19 to 26 March 2026. aquasec/trivy:0.69.4 was on Docker Hub for about 4 hours on 19 March; a three-day wait from its release ends on 22 March, after it was deleted. 0.69.5 and 0.69.6 were on Docker Hub for about 10 hours from 22 to 23 March; a three-day wait ends on 25 March, after they were deleted"
      caption={caption}
    >
      {rows.map((r) => (
        <g key={r.name}>
          <Text x={10} y={r.y + 16} anchor="start" mono>
            {r.name}
          </Text>
          <Box x={r.from} y={r.y} w={Math.max(r.to - r.from, 6)} h={32} tone="danger" r={3} />
          <Text x={r.to + 8} y={r.y + 16} anchor="start" muted size={11}>
            {`on Docker Hub ${r.shown}`}
          </Text>
          <Arrow
            points={[
              [r.from, r.y + 56],
              [r.from + 3 * 85, r.y + 56],
            ]}
            label="3-day wait: deleted before it ends"
            labelAt={[r.from + 1.5 * 85, r.y + 44]}
            dashed
            tone="success"
          />
        </g>
      ))}
      <Arrow
        points={[
          [190, 206],
          [806, 206],
        ]}
      />
      {[19, 20, 21, 22, 23, 24, 25, 26].map((d) => (
        <Text key={d} x={at(d, 0)} y={226} muted size={11}>
          {`${d} Mar`}
        </Text>
      ))}
    </Figure>
  )
}
