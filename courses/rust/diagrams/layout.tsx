import { Box, Figure, Text } from "@switchyard/diagrams"

/** a field, or a run of padding without a name, in a ByteRow: its first byte and its length */
type Span = { at: number; len: number; name?: string }

/** one struct in PaddingLayout as a row of byte cells: fields named, padding dashed, offsets below */
function ByteRow({ y, title, size, spans }: { y: number; title: string; size: number; spans: Span[] }) {
  const cell = 52
  const x0 = 110
  return (
    <g>
      <Text x={x0} y={y - 12} mono size={13} anchor="start">
        {title}
      </Text>
      {spans.map((s) => (
        <Box
          key={s.at}
          x={x0 + s.at * cell}
          y={y}
          w={s.len * cell}
          h={44}
          r={0}
          tone={s.name ? "plain" : "muted"}
          dashed={!s.name}
          label={s.name ?? (s.len > 1 ? "padding" : "pad")}
          mono
        />
      ))}
      {Array.from({ length: size + 1 }, (_, i) => (
        <Text key={i} x={x0 + i * cell} y={y + 60} mono size={11} muted>
          {String(i)}
        </Text>
      ))}
    </g>
  )
}

/** InOrder's 12 bytes under repr(C), fields in declaration order, against the 8 rustc gives the same fields without it */
export function PaddingLayout({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 840 290"
      label="Two rows of bytes for a struct with fields a: u8, b: u32 and c: u16. Top, InOrder with repr(C), 12 bytes, alignment 4: a at byte 0, then 3 bytes of padding so that b starts at 4, b in bytes 4 to 7, c in bytes 8 and 9, and 2 bytes of padding at 10 and 11 to make the size a multiple of 4. Bottom, Reordered, the same fields without repr, 8 bytes as rustc 1.99 lays it out: b in bytes 0 to 3, c in 4 and 5, a at 6, and one byte of padding at 7. The fields' order there is the compiler's choice, not a guarantee."
      caption={caption}
    >
      <ByteRow
        y={44}
        title="#[repr(C)] InOrder: size 12, align 4"
        size={12}
        spans={[
          { at: 0, len: 1, name: "a" },
          { at: 1, len: 3 },
          { at: 4, len: 4, name: "b: u32" },
          { at: 8, len: 2, name: "c: u16" },
          { at: 10, len: 2 },
        ]}
      />
      <ByteRow
        y={168}
        title="Reordered, as rustc lays it out: size 8, align 4"
        size={8}
        spans={[
          { at: 0, len: 4, name: "b: u32" },
          { at: 4, len: 2, name: "c: u16" },
          { at: 6, len: 1, name: "a" },
          { at: 7, len: 1 },
        ]}
      />
      <Text x={420} y={282} size={12} muted>
        7 bytes of fields in both; repr(C) keeps their order and pads 5 bytes, rustc reorders them and pads 1
      </Text>
    </Figure>
  )
}
