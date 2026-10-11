import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** what runs when you type cargo build: the proxy, rustup's choice of toolchain, and what Cargo reaches for */
export function ToolchainMap({ caption }: { caption?: string }) {
  const tools = [
    { l: "cargo", s: "builds, fetches crates", x: 25, y: 140 },
    { l: "rustc", s: "the compiler", x: 185, y: 140 },
    { l: "rust-std", s: "std, core, alloc", x: 345, y: 140 },
    { l: "clippy", s: "lints", x: 25, y: 205 },
    { l: "rustfmt", s: "formats code", x: 185, y: 205 },
    { l: "rust-analyzer", s: "for the editor", x: 345, y: 205 },
  ]
  return (
    <Figure
      viewBox="0 0 760 400"
      label="Typing cargo runs a proxy in ~/.cargo/bin, which is rustup; rustup picks a toolchain under ~/.rustup/toolchains and runs its cargo, which fetches crates from crates.io into ~/.cargo/registry and runs rustc to build the program in target/"
      caption={caption}
    >
      <Box x={10} y={20} w={160} h={56} label="cargo build" mono sub="what you type" />
      <Arrow
        points={[
          [170, 48],
          [210, 48],
        ]}
      />
      <Box x={210} y={20} w={200} h={56} tone="muted" label="~/.cargo/bin/cargo" mono sub="a proxy: a link to rustup" />
      <Arrow
        points={[
          [410, 48],
          [450, 48],
        ]}
      />
      <Box x={450} y={20} w={300} h={56} tone="accent" label="rustup" sub="picks the toolchain, then runs its cargo" />
      <Arrow
        points={[
          [600, 76],
          [600, 94],
          [260, 94],
          [260, 110],
        ]}
      />
      <rect x={10} y={110} width={500} height={170} rx={12} className="fill-none stroke-border" />
      <Text x={22} y={126} anchor="start" mono size={11} muted>
        ~/.rustup/toolchains/1.99.0-aarch64-unknown-linux-gnu
      </Text>
      {tools.map((t) => (
        <Box key={t.l} x={t.x} y={t.y} w={150} h={48} tone={t.l === "cargo" || t.l === "rustc" ? "strong" : "plain"} label={t.l} sub={t.s} mono />
      ))}
      <Box x={530} y={110} w={220} h={170} dashed tone="muted" label="nightly-aarch64-…" sub="another toolchain: rustc, cargo, miri" align="top" />
      <Text x={640} y={200} muted size={11}>
        used with +nightly, an override
      </Text>
      <Text x={640} y={216} muted size={11}>
        or rust-toolchain.toml
      </Text>
      <Arrow
        points={[
          [100, 280],
          [100, 320],
        ]}
        label="fetches"
        labelAt={[136, 300]}
      />
      <Box x={10} y={320} w={220} h={60} label="crates.io" sub="the registry: rand, serde, …" />
      <Arrow
        points={[
          [230, 350],
          [270, 350],
        ]}
      />
      <Box x={270} y={320} w={220} h={60} tone="muted" label="~/.cargo/registry" mono sub="downloaded crates, kept" />
      <Arrow
        points={[
          [420, 280],
          [420, 300],
          [640, 300],
          [640, 320],
        ]}
        label="rustc builds"
        labelAt={[530, 290]}
      />
      <Box x={530} y={320} w={220} h={60} tone="success" label="target/debug/hello_cargo" mono sub="your program, std linked in" />
    </Figure>
  )
}
