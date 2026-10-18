import { Box, Figure, Text } from "@switchyard/diagrams"

/** the three layers a crate can build on, what each one needs, and what it brings */
const LAYERS: [string, string, string, "success" | "accent" | "warning"][] = [
  ["core", "needs nothing at all", "fmt, Option, Result, iterators, slices, arithmetic, core::error::Error", "success"],
  ["alloc", "needs a global allocator", "Box, Vec, String, Rc, Arc, BTreeMap, format! — asked for by name: extern crate alloc", "accent"],
  ["std", "needs an operating system", "println!, File, threads, HashMap, std::error — absent on thumbv7em-none-eabihf", "warning"],
]

/** what a no_std crate may use, layer by layer, and the two errors that say a layer is missing */
export function CoreAllocStd({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 980 540"
      label="The three layers a Rust crate can build on. core needs nothing at all and is there on every target Rust has: formatting, Option and Result, iterators, slices, arithmetic and core's own Error trait. alloc needs only a global allocator, which a microcontroller can provide out of its own RAM, and brings the things that use a heap: Box, Vec, String, Rc, Arc, BTreeMap and the format macro. A no_std crate has to ask for alloc by name, with extern crate alloc, even in the 2024 edition, because crates that ship with rustc are not passed to the compiler automatically. std needs an operating system and brings what only an operating system can give: the print macros, files, threads, HashMap and std's Error trait, none of which exist for a target like thumbv7em-none-eabihf. Below, what the attribute no_std does, shown by adding one line to the library and building: a println is an error, cannot find macro println in this scope, and a String is two errors, cannot find type String in this scope and no method named to_string found for u64. The tests are the exception: a cfg test module may declare extern crate std, because the tests run on a host that has one, and building for a target with no std at all is what proves the crate never reached for it."
      caption={caption}
    >
      <Text x={20} y={24} anchor="start" bold size={14}>
        what a crate may use, and what each layer costs
      </Text>
      {LAYERS.map(([name, needs, brings, tone], i) => (
        <g key={name}>
          <Box x={20} y={42 + i * 92} w={260} h={76} r={6} tone={tone} label={name} sub={needs} mono />
          <Box x={300} y={42 + i * 92} w={660} h={76} r={4} tone="plain" label={brings} />
        </g>
      ))}
      <Text x={20} y={344} anchor="start" bold size={14}>
        what #![no_std] takes away, one line at a time
      </Text>
      <Box x={20} y={362} w={460} h={80} r={4} tone="danger" label="println!(&quot;{n}&quot;)" sub="error: cannot find macro `println` in this scope" mono />
      <Box x={500} y={362} w={460} h={80} r={4} tone="danger" label="n.to_string()" sub="E0425: cannot find type `String` in this scope" mono />
      <Box
        x={20}
        y={456}
        w={940}
        h={62}
        r={6}
        tone="muted"
        label="#[cfg(test)] mod tests { extern crate std; … }"
        sub="the tests run on a host that has one — and a build for a target with no std is what proves the rest"
        mono
      />
    </Figure>
  )
}
