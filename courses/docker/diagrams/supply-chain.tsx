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
