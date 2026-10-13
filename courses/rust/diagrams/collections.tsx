import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** one field of a value on the stack: its name on the left, what it holds on the right */
function Field({ x, y, name, value }: { x: number; y: number; name: string; value: string }) {
  return (
    <g>
      <Box x={x} y={y} w={96} h={28} r={4} tone="muted" label={name} mono />
      <Box x={x + 96} y={y} w={96} h={28} r={4} tone="plain" label={value} mono />
    </g>
  )
}

/** a heap block: the elements in use, then the spare room, each slot with its index above it */
function Slots({ x, y, values, spare = 0, cell = 46 }: { x: number; y: number; values: string[]; spare?: number; cell?: number }) {
  const slots = [...values, ...Array<string>(spare).fill("")]
  return (
    <g>
      {slots.map((v, i) => (
        <g key={`${i}${v}`}>
          <Text x={x + i * cell + cell / 2} y={y - 12} mono size={11} muted>
            {i}
          </Text>
          <Box x={x + i * cell} y={y} w={cell} h={36} r={0} tone={v ? "accent" : "muted"} dashed={!v} label={v} mono />
        </g>
      ))}
    </g>
  )
}

/** a Vec<i32> before and after a push that finds it full: a block twice the size, the elements copied over, the old block freed */
export function VecGrowth({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 840 400"
      label="Before v.push(5): on the stack, v has ptr, len 4 and capacity 4, and ptr leads to a heap block of four slots holding 1, 2, 3 and 4, full. After the push: v has len 5 and capacity 8, and ptr leads to a new block of eight slots, holding 1, 2, 3, 4 and 5, with three spare. An arrow from the old block to the new one says the four elements are copied, and the old block is freed. A note says that when the memory after the old block is free, the allocator can grow it in place instead, and nothing moves."
      caption={caption}
    >
      <Text x={136} y={20} bold size={14}>
        Stack
      </Text>
      <Text x={600} y={20} bold size={14}>
        Heap
      </Text>
      <Text x={30} y={48} anchor="start" size={12} muted>
        before v.push(5)
      </Text>
      <Box x={30} y={62} w={212} h={118} tone="plain" dashed label="v: Vec<i32>" mono align="top" />
      <Field x={40} y={92} name="ptr" value="•" />
      <Field x={40} y={120} name="len" value="4" />
      <Field x={40} y={148} name="capacity" value="4" />
      <Arrow
        points={[
          [206, 106],
          [374, 106],
        ]}
        tone="strong"
      />
      <Slots x={376} y={88} values={["1", "2", "3", "4"]} />
      <Text x={468} y={142} size={12} muted>
        full: no room for a fifth
      </Text>
      <Arrow
        points={[
          [468, 156],
          [468, 250],
        ]}
        label="copied to a block twice the size; the old block is freed"
        labelAt={[640, 203]}
      />
      <Text x={30} y={232} anchor="start" size={12} muted>
        after v.push(5)
      </Text>
      <Box x={30} y={246} w={212} h={118} tone="plain" dashed label="v: Vec<i32>" mono align="top" />
      <Field x={40} y={276} name="ptr" value="•" />
      <Field x={40} y={304} name="len" value="5" />
      <Field x={40} y={332} name="capacity" value="8" />
      <Arrow
        points={[
          [206, 290],
          [374, 290],
        ]}
        tone="strong"
      />
      <Slots x={376} y={272} values={["1", "2", "3", "4", "5"]} spare={3} />
      <Text x={560} y={326} size={12} muted>
        a new block: 5 in use, room for 3 more
      </Text>
      <Text x={420} y={384} size={12} muted>
        When the memory after the old block is free, the allocator can grow it in place instead, and nothing moves.
      </Text>
    </Figure>
  )
}
