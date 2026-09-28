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

/** how a target's final attributes are layered: inherited targets first, the command line last */
export function BakeLayers({ caption }: { caption?: string }) {
  const layers = [
    { label: "--set app.args.MODE=debug", sub: "the command line, applied last" },
    { label: "docker-bake.override.hcl", sub: "later files, attribute by attribute" },
    { label: 'target "app" { … }', sub: "the target's own attributes" },
    { label: 'inherits = ["_common"]', sub: "inherited targets, in list order" },
  ]
  const rows = [
    { k: 'MODE = "debug"', from: "--set" },
    { k: 'MSG  = "app"', from: "own" },
    { k: "tags = inh/app:1", from: "own" },
    { k: "source label", from: "_common" },
  ]
  return (
    <Figure
      viewBox="0 0 760 250"
      label="A Bake target is built up in layers: the targets it inherits come first, then its own attributes, then the same target in later files, and --set last. Each layer replaces single values and lists, and adds to maps key by key, so the result keeps the inherited label, its own tags and argument, and the MODE from --set"
      caption={caption}
    >
      <Arrow
        points={[
          [22, 236],
          [22, 16],
        ]}
      />
      <text
        x={12}
        y={126}
        transform="rotate(-90 12 126)"
        textAnchor="middle"
        dominantBaseline="central"
        className="fill-muted-foreground"
        style={{ fontSize: 11 }}
      >
        later wins
      </text>
      {layers.map((l, i) => {
        const y = 10 + i * 60
        return <Box key={l.label} x={40} y={y} w={290} h={50} tone={i === 0 ? "accent" : i === 3 ? "muted" : "plain"} label={l.label} sub={l.sub} mono />
      })}
      <Arrow
        points={[
          [330, 125],
          [390, 125],
        ]}
      />
      <Box x={390} y={30} w={360} h={190} tone="success" label="what --print shows for app" align="top" />
      {rows.map((r, i) => (
        <g key={r.k}>
          <Text x={412} y={80 + i * 34} mono size={12} anchor="start">
            {r.k}
          </Text>
          <Text x={728} y={80 + i * 34} muted size={12} anchor="end">
            {`from ${r.from}`}
          </Text>
        </g>
      ))}
    </Figure>
  )
}

/** one matrix target expanding into a group of generated targets, one per combination */
export function BakeMatrix({ caption }: { caption?: string }) {
  const modes = ["dev", "prod"]
  const alpines = ["3.21", "3.22"]
  return (
    <Figure
      viewBox="0 0 760 250"
      label="A target with a matrix of two modes and two Alpine versions becomes four targets, one per combination, named by its name template. The original name becomes a group of the four, so building app builds them all in parallel"
      caption={caption}
    >
      <Box x={10} y={55} w={250} h={140} tone="accent" label='target "app"' align="top" mono />
      <Text x={30} y={105} mono size={12} anchor="start">
        {'name = "app-${mode}-…"'}
      </Text>
      <Text x={30} y={133} mono size={12} anchor="start">
        {'mode   = ["dev", "prod"]'}
      </Text>
      <Text x={30} y={157} mono size={12} anchor="start">
        {'alpine = ["3.21", "3.22"]'}
      </Text>
      <Arrow
        points={[
          [260, 125],
          [310, 125],
        ]}
      />
      <Box x={310} y={10} w={440} h={230} tone="muted" label="group app" align="top" mono />
      {alpines.map((a, r) =>
        modes.map((m, c) => (
          <Box
            key={`${m}-${a}`}
            x={330 + c * 210}
            y={50 + r * 95}
            w={190}
            h={75}
            tone="success"
            label={`app-${m}-${a.replace(".", "-")}`}
            sub={`MODE=${m}, ALPINE=${a}`}
            mono
          />
        )),
      )}
    </Figure>
  )
}

/** targets feeding other targets through target: contexts */
export function BakeChain({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 230"
      label="The target base is used by app and api through contexts = { base = target:base }. Bake builds base once, as part of their builds, and exports nothing for it. A smoke target takes app the same way and runs a check with output type=cacheonly, so it exports nothing either"
      caption={caption}
    >
      <Box x={10} y={85} w={200} h={60} tone="muted" dashed label='target "base"' sub="built once, not exported" mono />
      <Arrow
        points={[
          [210, 115],
          [240, 115],
          [240, 50],
          [340, 50],
        ]}
        label="target:base"
        labelAt={[290, 38]}
      />
      <Arrow
        points={[
          [240, 115],
          [240, 180],
          [340, 180],
        ]}
        label="target:base"
        labelAt={[290, 168]}
      />
      <Box x={340} y={20} w={190} h={60} tone="success" label='target "app"' sub="FROM base → chain/app:1" mono />
      <Box x={340} y={150} w={190} h={60} tone="success" label='target "api"' sub="FROM base → chain/api:1" mono />
      <Arrow
        points={[
          [530, 50],
          [590, 50],
        ]}
      />
      <Box x={590} y={20} w={160} h={60} tone="plain" dashed label='target "smoke"' sub="FROM app, cacheonly" mono />
    </Figure>
  )
}
