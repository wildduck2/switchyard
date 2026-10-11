import { Box, Figure, Text } from "@switchyard/diagrams"

/** each integer width's signed and unsigned ranges: the same count of values, shifted so the signed half starts below zero */
export function IntegerRanges({ caption }: { caption?: string }) {
  const rows = [
    { bits: 8, i: ["−128", "127"], u: "255" },
    { bits: 16, i: ["−32 768", "32 767"], u: "65 535" },
    { bits: 32, i: ["−2 147 483 648", "2 147 483 647"], u: "4 294 967 295" },
    { bits: 64, i: ["−2⁶³", "2⁶³ − 1"], u: "2⁶⁴ − 1" },
    { bits: 128, i: ["−2¹²⁷", "2¹²⁷ − 1"], u: "2¹²⁸ − 1" },
  ]
  const zero = 400
  const half = 150
  return (
    <Figure
      viewBox="0 0 800 400"
      label="For 8, 16, 32, 64 and 128 bits, the signed type's range runs from minus 2 to the n minus 1 to 2 to the n minus 1, minus 1, and the unsigned type's from 0 to 2 to the n, minus 1: bars of the same length, the signed one centred on zero and the unsigned one starting at it. isize and usize are 64 bits in the sandbox."
      caption={caption}
    >
      <line x1={zero} y1={34} x2={zero} y2={350} className="stroke-border" strokeDasharray="4 4" />
      <Text x={zero} y={24} mono size={12}>
        0
      </Text>
      {rows.map((r, n) => {
        const y = 40 + n * 62
        return (
          <g key={r.bits}>
            <Text x={14} y={y + 33} anchor="start" bold size={13}>
              {`${r.bits} bits`}
            </Text>
            <Text x={zero - half - 8} y={y + 16} anchor="end" mono size={11} muted>
              {r.i[0]}
            </Text>
            <Box x={zero - half} y={y} w={2 * half} h={24} tone="accent" label={`i${r.bits}`} mono />
            <Text x={zero + half + 8} y={y + 16} anchor="start" mono size={11} muted>
              {r.i[1]}
            </Text>
            <Box x={zero} y={y + 28} w={2 * half} h={24} tone="success" label={`u${r.bits}`} mono />
            <Text x={zero + 2 * half + 8} y={y + 44} anchor="start" mono size={11} muted>
              {r.u}
            </Text>
          </g>
        )
      })}
      <Text x={14} y={380} anchor="start" size={12} muted>
        isize and usize: as wide as a memory address, 64 bits on the sandbox (aarch64)
      </Text>
    </Figure>
  )
}
