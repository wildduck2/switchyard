import { Arrow, Box, Figure } from "@switchyard/diagrams"

/** the files Bake finds, merged into one definition whose targets build in parallel */
export function BakeFiles({ caption }: { caption?: string }) {
  const files = [
    { name: "compose.yaml", sub: "services with a build section" },
    { name: "docker-bake.hcl", sub: "targets and groups" },
    { name: "docker-bake.override.hcl", sub: "local changes, read last" },
  ]
  return (
    <Figure
      viewBox="0 0 760 240"
      label="Bake reads every default file it finds in the working directory, in a fixed order, and merges them into one definition, which --print shows. The targets of the group it is asked for then build in parallel on one builder"
      caption={caption}
    >
      {files.map((f, i) => {
        const y = 10 + i * 78
        return (
          <g key={f.name}>
            <Box x={10} y={y} w={230} h={62} tone="plain" label={f.name} sub={f.sub} mono />
            <Arrow
              points={[
                [240, y + 31],
                [265, y + 31],
                [265, 120],
                [290, 120],
              ]}
            />
          </g>
        )
      })}
      <Box x={290} y={80} w={180} h={80} tone="accent" label="one definition" sub="what --print shows" />
      <Arrow
        points={[
          [470, 120],
          [520, 120],
        ]}
      />
      <Box x={520} y={10} w={230} h={220} tone="muted" label="group default" align="top" />
      <Box x={540} y={52} w={190} h={70} tone="success" label="target app" sub="a build" mono />
      <Box x={540} y={140} w={190} h={70} tone="success" label="target api" sub="a build, at the same time" mono />
    </Figure>
  )
}
