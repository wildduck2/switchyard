import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** one List value: Cons with its i32 and its box, or Nil */
function ListValue({ x, y, value }: { x: number; y: number; value?: string }) {
  if (value === undefined) return <Box x={x} y={y} w={120} h={44} r={4} tone="muted" label="Nil" mono />
  return (
    <g>
      <Text x={x + 60} y={y - 12} mono size={12} muted>
        Cons
      </Text>
      <Box x={x} y={y} w={60} h={44} r={4} tone="plain" label={value} mono />
      <Box x={x + 60} y={y} w={60} h={44} r={4} tone="accent" label="•" mono />
    </g>
  )
}

/** Cons(1, Box::new(Cons(2, Box::new(Cons(3, Box::new(Nil)))))): one List on the stack, each box leading to the next List on the heap */
export function BoxList({ caption }: { caption?: string }) {
  const heap = [300, 480, 660, 840]
  return (
    <Figure
      viewBox="0 0 990 250"
      label="The list Cons(1, Cons(2, Cons(3, Nil))) built with boxes. On the stack, the variable list holds one List value: Cons with the number 1 and a box. The box points to a List on the heap, Cons with 2 and a box, which points to Cons with 3 and a box, which points to Nil. Each List value is 16 bytes: the i32, 4 bytes of padding and the box's 8-byte pointer. The list takes three heap allocations, one per Box::new."
      caption={caption}
    >
      <Text x={115} y={24} bold size={14}>
        Stack
      </Text>
      <Text x={620} y={24} bold size={14}>
        Heap
      </Text>
      <Box x={30} y={44} w={170} h={110} tone="plain" dashed label="list: List" mono align="top" />
      <Box x={270} y={44} w={710} h={110} tone="plain" dashed label="three allocations, one per Box::new" align="top" />
      <ListValue x={55} y={92} value="1" />
      <ListValue x={heap[0]} y={92} value="2" />
      <ListValue x={heap[1]} y={92} value="3" />
      <ListValue x={heap[2]} y={92} />
      {[145, heap[0] + 90, heap[1] + 90].map((from, i) => (
        <Arrow
          key={from}
          points={[
            [from, 114],
            [heap[i] - 2, 114],
          ]}
          tone="strong"
        />
      ))}
      <Text x={30} y={190} anchor="start" muted>
        Every List is 16 bytes: the i32, 4 bytes of padding, and the box, an 8-byte pointer.
      </Text>
      <Text x={30} y={214} anchor="start" muted>
        Nil needs no room of its own: it is a List whose pointer is null, a value a box never holds.
      </Text>
    </Figure>
  )
}
