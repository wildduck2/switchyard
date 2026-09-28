import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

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

/** where a Bake variable's value comes from, strongest first, and where it is used */
export function BakeVariables({ caption }: { caption?: string }) {
  const sources = [
    { label: "--var VERSION=3.1.0", sub: "first: a --var flag" },
    { label: "VERSION=2.3.4 docker bake", sub: "then: the environment" },
    { label: 'VERSION = "2.0.0"', sub: "then: a later file, such as the override" },
    { label: 'default = "1.0.0"', sub: "last: the variable block" },
  ]
  return (
    <Figure
      viewBox="0 0 760 250"
      label="A Bake variable takes the first value that is set: a --var flag, then an environment variable of the same name, then a value from a later file, and last the default in its variable block. Targets then use it in tags, arguments and labels"
      caption={caption}
    >
      {sources.map((s, i) => {
        const y = 10 + i * 60
        return (
          <g key={s.label}>
            <Box x={10} y={y} w={290} h={50} tone={i === 0 ? "accent" : "plain"} label={s.label} sub={s.sub} mono />
            <Arrow
              points={[
                [300, y + 25],
                [325, y + 25],
                [325, 125],
                [350, 125],
              ]}
            />
          </g>
        )
      })}
      <Box x={350} y={90} w={150} h={70} tone="accent" label="VERSION" sub="the first one set" mono />
      <Arrow
        points={[
          [500, 125],
          [530, 125],
        ]}
      />
      <Box x={530} y={70} w={220} h={110} tone="success" label="target app" align="top" mono />
      <Text x={640} y={122} mono size={12}>
        {'tags = ["app:${VERSION}"]'}
      </Text>
      <Text x={640} y={146} muted size={12}>
        and args, labels, platforms
      </Text>
    </Figure>
  )
}
