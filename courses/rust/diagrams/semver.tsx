import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** the three kinds of change the Cargo Book sorts releases into, with the example each one gets in the lesson */
const KINDS: [string, string, "danger" | "success" | "warning"][] = [
  ["major", "removing a public item", "danger"],
  ["minor", "adding one", "success"],
  ["possibly-breaking", "adding a method a trait already gave the client", "warning"],
]

/** how the three places of a version number mean one thing after 1.0 and another before it */
const PLACES: [string, string][] = [
  ["0.y.z — y", "a major release: tint 0.1.0 → 0.2.0"],
  ["0.y.z — z", "a minor release: tint 0.1.0 → 0.1.1, additions only"],
  ["0.0.z", "every release is major"],
]

/** what a release may change, what the number says about it, and what cargo-semver-checks answers */
export function SemverLadder({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 980 624"
      label="What a release of a crate may change. Across the top, the three kinds of change the Cargo Book's SemVer chapter sorts changes into: major, like removing a public item; minor, like adding one; and possibly-breaking, like adding a method that has the same name as one a client gets from a trait, which some projects consider major and others minor. Below them, what the places of the version number mean before 1.0, where every meaning moves one place to the right: in 0.y.z a change to y is a major release, so tint goes 0.1.0 to 0.2.0; a change to z is a minor release, 0.1.0 to 0.1.1, additions only; and in 0.0.z every release is major. In the middle, the check: cargo-semver-checks reads rustdoc's JSON for the current crate and for a baseline, by default the newest version on crates.io and here a copy of the crate in another directory, runs its lints over the pair, and answers either 202 checks with 202 passing and 58 skipped, no semver update required, exit status 0, or a failure, exit status 100, naming the lint. At the bottom, the two changes in the lesson that break a client: adding the MissingHash variant to ParseColorError, which stops a client's exhaustive match from compiling, and adding a fourth field, luma, to Nearest, which stops a struct literal and a pattern without two dots. The attribute non_exhaustive takes that knowledge away from code outside the crate, so later additions break nothing — and breaks the same clients once, when it is added."
      caption={caption}
    >
      <Text x={20} y={24} anchor="start" bold size={14}>
        what a release may change
      </Text>
      {KINDS.map(([kind, example, tone], i) => (
        <Box key={kind} x={20 + i * 320} y={40} w={300} h={80} r={6} tone={tone} label={kind} sub={example} />
      ))}
      <Text x={20} y={152} anchor="start" muted size={12.5}>
        before 1.0, every meaning moves one place to the right
      </Text>
      {PLACES.map(([place, means], i) => (
        <Box key={place} x={20 + i * 320} y={166} w={300} h={66} r={4} tone="plain" label={place} sub={means} mono />
      ))}
      <Text x={20} y={266} anchor="start" bold size={14}>
        and what checks it
      </Text>
      <Box x={20} y={286} w={240} h={60} r={4} tone="accent" label="rustdoc JSON" sub="the crate as it is now" mono />
      <Box x={20} y={358} w={240} h={60} r={4} tone="accent" label="rustdoc JSON" sub="the baseline: ../tint-0.1.0" mono />
      <Arrow
        points={[
          [260, 316],
          [300, 316],
          [300, 344],
        ]}
      />
      <Arrow
        points={[
          [260, 388],
          [300, 388],
          [300, 360],
        ]}
      />
      <Box x={320} y={316} w={240} h={72} r={4} tone="strong" label="cargo semver-checks" sub="202 lints, 58 of them skipped" mono />
      <Arrow
        points={[
          [560, 340],
          [600, 340],
          [600, 316],
        ]}
        tone="success"
      />
      <Arrow
        points={[
          [560, 364],
          [600, 364],
          [600, 388],
        ]}
        tone="danger"
      />
      <Box x={600} y={286} w={360} h={60} r={4} tone="success" label="202 pass → exit 0" sub="no semver update required" mono />
      <Box x={600} y={358} w={360} h={60} r={4} tone="danger" label="2 fail → exit 100" sub="the lint names the change and the rule" mono />
      <Text x={20} y={452} anchor="start" bold size={14}>
        the two changes that broke a client
      </Text>
      <Box
        x={20}
        y={470}
        w={460}
        h={72}
        r={4}
        tone="danger"
        label="a new variant: MissingHash"
        sub="an exhaustive match outside the crate stops compiling"
        mono
      />
      <Box x={500} y={470} w={460} h={72} r={4} tone="danger" label="a fourth field: Nearest.luma" sub="a struct literal, and a pattern without .." mono />
      <Box
        x={20}
        y={556}
        w={940}
        h={56}
        r={6}
        tone="accent"
        label="#[non_exhaustive] takes that knowledge away — and breaks the same clients, once"
        sub="a match needs a wildcard arm, no struct literal is allowed, and a pattern needs .."
        mono
      />
    </Figure>
  )
}
