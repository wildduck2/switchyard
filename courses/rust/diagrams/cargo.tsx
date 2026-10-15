import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** the versions sy has of sy-palette, and the one Cargo picks for each version requirement */
export function VersionChoice({ caption }: { caption?: string }) {
  const versions = ["0.1.0", "0.1.1", "0.2.0", "1.0.0", "1.0.1", "1.1.0", "1.1.1", "2.0.0", "2.1.0-beta.1"]
  const rows = [
    { req: "1", range: ">=1.0.0, <2.0.0", from: 3, to: 6, pick: 5 },
    { req: "0.1", range: ">=0.1.0, <0.2.0", from: 0, to: 1, pick: 1 },
    { req: "~1.0", range: ">=1.0.0, <1.1.0", from: 3, to: 4, pick: 4 },
    { req: "=1.0.0", range: "1.0.0 only", from: 3, to: 3, pick: 3 },
    { req: ">=0.2, <1.1", range: "both have to hold", from: 2, to: 4, pick: 4 },
    { req: "*", range: "any version", from: 0, to: 8, pick: 7 },
  ]
  // the pre-release's column is wider, for its longer version number
  const col = (i: number) => 175 + i * 86
  const wid = (i: number) => (i === 8 ? 110 : 78)
  return (
    <Figure
      viewBox="0 0 985 470"
      label="The versions of sy-palette on sy, from 0.1.0 to 2.0.0, with 1.1.1 yanked and 2.1.0-beta.1 a pre-release, and the version Cargo picks for each requirement: the newest in its range. 1 is >=1.0.0, <2.0.0, and picks 1.1.0, since 1.1.1 is yanked. 0.1 is >=0.1.0, <0.2.0, and picks 0.1.1. ~1.0 is >=1.0.0, <1.1.0, and picks 1.0.1. =1.0.0 picks 1.0.0. >=0.2, <1.1 picks 1.0.1. * picks 2.0.0, not the pre-release."
      caption={caption}
    >
      <Text x={85} y={22} bold size={14}>
        the requirement
      </Text>
      <Text x={574} y={22} bold size={14}>
        sy-palette's versions on sy
      </Text>
      {versions.map((v, i) => (
        <Box
          key={v}
          x={col(i)}
          y={36}
          w={wid(i)}
          h={48}
          tone={i === 6 || i === 8 ? "muted" : "plain"}
          dashed={i === 6 || i === 8}
          label={v}
          sub={i === 6 ? "yanked" : i === 8 ? "pre-release" : undefined}
          mono
        />
      ))}
      {rows.map((r, j) => {
        const y = 104 + j * 52
        return (
          <g key={r.req}>
            <Box x={10} y={y} w={150} h={42} label={`"${r.req}"`} sub={r.range} mono />
            {versions.map((v, i) => {
              if (i < r.from || i > r.to) return null
              if (i === r.pick) return <Box key={v} x={col(i)} y={y} w={wid(i)} h={42} tone="strong" label="picked" />
              if (i === 6 || i === 8) return <Box key={v} x={col(i)} y={y} w={wid(i)} h={42} tone="muted" dashed label={i === 6 ? "yanked" : "pre-release"} />
              return <Box key={v} x={col(i)} y={y} w={wid(i)} h={42} tone="accent" />
            })}
          </g>
        )
      })}
      <Text x={492} y={430} size={12} muted>
        Cargo picks the newest version in the range. It skips a yanked version, and a pre-release unless the requirement names one.
      </Text>
      <Text x={492} y={450} size={12} muted>
        Cargo.lock keeps the pick: the next build uses it, and cargo update picks again.
      </Text>
    </Figure>
  )
}

/** one swatch in the build, with the union of the features poster and border ask for */
export function FeatureUnification({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 860 340"
      label="poster depends on swatch with default-features = false and features = css, and css turns on hex. border depends on swatch with its default features, and default turns on names. The build has one swatch, compiled once with hex, css and names: the union of the features both asked for, so poster gets names too."
      caption={caption}
    >
      <Text x={160} y={22} bold size={14}>
        the packages that use swatch
      </Text>
      <Text x={445} y={22} bold size={14}>
        swatch's features
      </Text>
      <Text x={725} y={22} bold size={14}>
        the build
      </Text>
      <Box x={10} y={40} w={300} h={60} label="poster" sub='default-features = false, features = ["css"]' mono />
      <Box x={10} y={180} w={300} h={60} label="border" sub="swatch with its default features" mono />
      <Box x={360} y={40} w={170} h={44} tone="accent" label="css" sub='css = ["hex"]' mono />
      <Box x={360} y={104} w={170} h={44} tone="accent" label="hex" mono />
      <Box x={360} y={180} w={170} h={44} tone="muted" label="default" sub='default = ["names"]' mono />
      <Box x={360} y={244} w={170} h={44} tone="accent" label="names" mono />
      <Arrow
        points={[
          [310, 62],
          [360, 62],
        ]}
      />
      <Arrow
        points={[
          [445, 84],
          [445, 104],
        ]}
      />
      <Arrow
        points={[
          [310, 202],
          [360, 202],
        ]}
      />
      <Arrow
        points={[
          [445, 224],
          [445, 244],
        ]}
      />
      <Box x={600} y={110} w={250} h={90} tone="strong" label="swatch v0.1.0, once" sub="hex, css and names" mono />
      {[62, 126, 266].map((y) => (
        <Arrow
          key={y}
          points={[
            [530, y],
            [565, y],
            [565, 155],
            [600, 155],
          ]}
        />
      ))}
      <Text x={430} y={306} size={12} muted>
        poster said default-features = false, and still gets names: Cargo uses the union, so there's one swatch.
      </Text>
      <Text x={430} y={324} size={12} muted>
        So a feature should only add: turning one on mustn't take anything away from another package.
      </Text>
    </Figure>
  )
}
