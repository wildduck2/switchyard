import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** each test program cargo test builds for a package, what it's built from, and what its tests can use */
export function TestTargets({ caption }: { caption?: string }) {
  const rows = [
    {
      file: "src/lib.rs",
      fileSub: "the library, with mod tests",
      run: "1  unittests src/lib.rs",
      runSub: "the library and its tests, rustc --test",
      reach: "private items too",
      reachSub: "mod tests is a child module",
      tone: "accent" as const,
    },
    {
      file: "src/main.rs",
      fileSub: "the binary, when there is one",
      run: "2  unittests src/main.rs",
      runSub: "the binary and its tests, rustc --test",
      reach: "private items too",
      reachSub: "of the binary",
      tone: "accent" as const,
    },
    {
      file: "tests/api.rs",
      fileSub: "and mod common; from tests/common/mod.rs",
      run: "3  tests/api.rs",
      runSub: "a crate of its own, one per file in tests/",
      reach: "pub items only",
      reachSub: "of the library, built without cfg(test)",
      tone: "muted" as const,
    },
    {
      file: "/// examples",
      fileSub: "in the library's doc comments",
      run: "4  Doc-tests adder",
      runSub: "rustdoc: each example a program",
      reach: "pub items only",
      reachSub: "of the library, built without cfg(test)",
      tone: "muted" as const,
    },
  ]
  return (
    <Figure
      viewBox="0 0 860 400"
      label="The test programs cargo test builds for a package, in the order it runs them. 1: unittests src/lib.rs, the library and its mod tests built with rustc --test, whose tests can use private items. 2: unittests src/main.rs, the same for the binary. 3: tests/api.rs, an integration test, a crate of its own for each file in tests/, with tests/common/mod.rs as a module of it, which can use only the pub items of the library, built without cfg(test). 4: Doc-tests, rustdoc compiling each example in the library's doc comments as a program, with the same pub items. Cargo runs the programs one after another and stops at the first that fails, unless --no-fail-fast."
      caption={caption}
    >
      <Text x={130} y={22} bold size={14}>
        the files
      </Text>
      <Text x={440} y={22} bold size={14}>
        the test programs, in order
      </Text>
      <Text x={725} y={22} bold size={14}>
        what the tests can use
      </Text>
      {rows.map((r, i) => {
        const y = 40 + i * 80
        return (
          <g key={r.run}>
            <Box x={10} y={y} w={240} h={60} label={r.file} sub={r.fileSub} mono />
            <Arrow
              points={[
                [250, y + 30],
                [300, y + 30],
              ]}
            />
            <Box x={300} y={y} w={280} h={60} tone="strong" label={r.run} sub={r.runSub} mono />
            <Box x={600} y={y} w={250} h={60} tone={r.tone} label={r.reach} sub={r.reachSub} />
          </g>
        )
      })}
      <Text x={430} y={372} size={12} muted>
        Cargo runs them one after another, and stops at the first that fails, unless --no-fail-fast.
      </Text>
      <Text x={430} y={390} size={12} muted>
        Each file in tests/ is one more program. tests/common/mod.rs isn't one: it's a module.
      </Text>
    </Figure>
  )
}
