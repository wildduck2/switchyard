import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** the four editions there are, newest last */
const EDITIONS = ["2015", "2018", "2021", "2024"]

/** one compiler reading two crates by two sets of rules, and what an edition may therefore change */
export function EditionsInOneBuild({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 980 596"
      label="One compiler reading two crates by two different sets of rules. At the top, rustc: an edition is not a different compiler or a different release, and one compiler knows every edition up to its own and reads each crate by the rules of the edition that crate picked. Below it, two packages in the same build. The library, legacy, has edition 2015 in its manifest, so async is an ordinary identifier there and a function may be called async, and a bare trait object, an ampersand Display with no dyn, still compiles. The binary, today, has edition 2024, where async is a keyword, so the call has to be written with the raw identifier prefix, r hash async, and a bare trait object is an error. Between them, the warning the 2015 crate gets: trait objects without an explicit dyn are deprecated, accepted in the current edition, Rust 2015, but a hard error in Rust 2021. Both crates compile and link into one program. At the bottom, the four editions there are, 2015, 2018, 2021 and 2024, one every three years or so; cargo new picks the newest the toolchain knows, and an edition that does not exist, like 2019, is refused with the list of the four. The edition key sits in the package table and affects every target in the package: the library, the binaries, the tests, the benchmarks and the examples."
      caption={caption}
    >
      <Text x={20} y={24} anchor="start" bold size={14}>
        one compiler, two editions, one program
      </Text>
      <Box
        x={20}
        y={40}
        w={940}
        h={56}
        r={6}
        tone="strong"
        label="rustc"
        sub="knows every edition up to its own release, and reads each crate by the one it picked"
        mono
      />
      <Arrow
        points={[
          [250, 96],
          [250, 124],
        ]}
        tone="strong"
      />
      <Arrow
        points={[
          [730, 96],
          [730, 124],
        ]}
        tone="strong"
      />
      <Box
        x={20}
        y={124}
        w={460}
        h={110}
        r={4}
        tone="accent"
        label='legacy — edition = "2015"'
        sub="async is a name: pub fn async(…) — and &Display needs no dyn"
        mono
      />
      <Box x={500} y={124} w={460} h={110} r={4} tone="accent" label='today — edition = "2024"' sub="async is a keyword: the call is legacy::r#async(…)" mono />
      <Arrow
        points={[
          [480, 179],
          [500, 179],
        ]}
        label="a dependency, read by its own rules"
        labelAt={[490, 258]}
      />
      <Box
        x={20}
        y={286}
        w={940}
        h={70}
        r={4}
        tone="warning"
        label="warning: trait objects without an explicit `dyn` are deprecated"
        sub="accepted in the current edition (Rust 2015) but is a hard error in Rust 2021"
        mono
      />
      <Arrow
        points={[
          [490, 356],
          [490, 384],
        ]}
        tone="success"
      />
      <Box
        x={20}
        y={384}
        w={940}
        h={56}
        r={6}
        tone="success"
        label="cargo run → one program"
        sub="the 2015 library and the 2024 binary, linked together"
        mono
      />
      <Text x={20} y={470} anchor="start" bold size={14}>
        the four there are, one every three years or so
      </Text>
      {EDITIONS.map((year, i) => (
        <Box
          key={year}
          x={20 + i * 240}
          y={488}
          w={220}
          h={54}
          r={4}
          tone={i === EDITIONS.length - 1 ? "success" : "plain"}
          label={year}
          sub={i === EDITIONS.length - 1 ? "what cargo new picks" : undefined}
          mono
        />
      ))}
      <Box
        x={20}
        y={556}
        w={940}
        h={40}
        r={4}
        tone="muted"
        label="--edition 2019 is refused, and the key covers every target in the package: lib, bins, tests, benches, examples"
        mono
      />
    </Figure>
  )
}
