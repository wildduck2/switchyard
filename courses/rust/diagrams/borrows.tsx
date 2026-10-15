import { Box, Figure, Text } from "@switchyard/diagrams"

/** one item of a location's borrow stack: the reference or pointer it belongs to, and its permission */
type Item = { tag: string; perm: "Unique" | "SharedReadWrite"; popped?: boolean }

const TONES = { Unique: "strong", SharedReadWrite: "accent" } as const

/** the program of the aliasing lesson, line by line, with x's stack after each line */
const STEPS: { code: string; stack: Item[] }[] = [
  { code: "let mut x = 0;", stack: [{ tag: "x", perm: "Unique" }] },
  {
    code: "let p = &raw mut x;",
    stack: [
      { tag: "x", perm: "Unique" },
      { tag: "p", perm: "SharedReadWrite" },
    ],
  },
  {
    code: "let a = &mut *p;",
    stack: [
      { tag: "x", perm: "Unique" },
      { tag: "p", perm: "SharedReadWrite" },
      { tag: "a", perm: "Unique" },
    ],
  },
  {
    code: "let b = &mut *p;",
    stack: [
      { tag: "x", perm: "Unique" },
      { tag: "p", perm: "SharedReadWrite" },
      { tag: "a", perm: "Unique", popped: true },
      { tag: "b", perm: "Unique" },
    ],
  },
]

/** Stacked Borrows' stack for x as two &mut are made from one raw pointer, and the use of the first that Miri rejects */
export function BorrowStack({ caption }: { caption?: string }) {
  const col = 180
  const w = 160
  const h = 44
  const base = 290
  return (
    <Figure
      viewBox="0 0 920 340"
      label="Five columns, one per line of a program, each showing the borrow stack Stacked Borrows keeps for the variable x after that line, with the bottom of the stack at the bottom. After let mut x = 0, the stack holds x, Unique. let p = &raw mut x pushes p, SharedReadWrite. let a = &mut *p pushes a, Unique, on top of p. let b = &mut *p is a new mutable reborrow from p: it pops everything above p, which removes a, and pushes b, Unique. Then *a += 1 uses a, which is no longer in the stack, so Miri reports undefined behaviour: the tag does not exist in the borrow stack for this location."
      caption={caption}
      minWidth={720}
    >
      {STEPS.map((step, i) => {
        const x = 10 + i * col
        const kept = step.stack.filter((item) => !item.popped)
        const popped = step.stack.filter((item) => item.popped)
        return (
          <g key={step.code}>
            <Text x={x + w / 2} y={28} mono size={13}>
              {step.code}
            </Text>
            {kept.map((item, j) => (
              <Box key={item.tag} x={x} y={base - (j + 1) * (h + 8)} w={w} h={h} r={4} tone={TONES[item.perm]} label={item.tag} sub={item.perm} mono />
            ))}
            {popped.map((item) => (
              <Box key={item.tag} x={x} y={56} w={w} h={h} r={4} tone="danger" dashed label={item.tag} sub="popped" mono />
            ))}
          </g>
        )
      })}
      <Text x={10 + 4 * col + w / 2} y={28} mono size={13}>
        *a += 1;
      </Text>
      {STEPS[3].stack
        .filter((item) => !item.popped)
        .map((item, j) => (
          <Box key={item.tag} x={10 + 4 * col} y={base - (j + 1) * (h + 8)} w={w} h={h} r={4} tone={TONES[item.perm]} label={item.tag} sub={item.perm} mono />
        ))}
      <Box x={10 + 4 * col} y={56} w={w} h={h} r={4} tone="danger" label="a isn't here" sub="undefined behaviour" />
      <Text x={460} y={base + 34} size={12} muted>
        bottom of the stack: x itself. A use is allowed only through a tag still in the stack, and a new &amp;mut from p pops everything above p.
      </Text>
    </Figure>
  )
}
