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
