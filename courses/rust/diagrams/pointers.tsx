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

/** one RcInner allocation: the strong count, the weak count, then the List it holds */
function RcInnerValue({ x, y, strong, value }: { x: number; y: number; strong: number; value?: string }) {
  return (
    <g>
      <Text x={x + 24} y={y - 12} mono size={12} muted>
        strong
      </Text>
      <Text x={x + 72} y={y - 12} mono size={12} muted>
        weak
      </Text>
      {value !== undefined && (
        <Text x={x + 144} y={y - 12} mono size={12} muted>
          Cons
        </Text>
      )}
      <Box x={x} y={y} w={48} h={40} r={4} tone={strong > 1 ? "warning" : "muted"} label={String(strong)} mono />
      <Box x={x + 48} y={y} w={48} h={40} r={4} tone="muted" label="1" mono />
      {value === undefined ? (
        <Box x={x + 96} y={y} w={96} h={40} r={4} tone="muted" label="Nil" mono />
      ) : (
        <g>
          <Box x={x + 96} y={y} w={48} h={40} r={4} tone="plain" label={value} mono />
          <Box x={x + 144} y={y} w={48} h={40} r={4} tone="accent" label="•" mono />
        </g>
      )}
    </g>
  )
}

/** Listing 15-19 while c exists: a, b and c share the RcInner that holds Cons(5, …) */
export function RcCounts({ caption }: { caption?: string }) {
  const heap = [286, 518, 750]
  return (
    <Figure
      viewBox="0 0 990 380"
      label="The lists of Listing 15-19 while c exists. On the stack: a, an Rc<List>, which is one pointer; b, the List Cons(3, pointer); and c, the List Cons(4, pointer). All three pointers lead to the same allocation on the heap, an RcInner holding a strong count of 3, a weak count of 1 and the List Cons(5, pointer). Its pointer leads to a second RcInner, strong 1, weak 1, Cons(10, pointer), and that one to a third, strong 1, weak 1, Nil. Rc::weak_count reports 0 for each: the weak field holds one more than the number of Weak pointers."
      caption={caption}
    >
      <Text x={130} y={24} bold size={14}>
        Stack
      </Text>
      <Text x={616} y={24} bold size={14}>
        Heap
      </Text>
      <Box x={20} y={40} w={220} h={270} tone="plain" dashed />
      <Box x={262} y={40} w={708} h={270} tone="plain" dashed label="three allocations, one per Rc::new" align="top" />
      <Text x={40} y={70} anchor="start" mono size={13}>
        a: Rc&lt;List&gt;
      </Text>
      <Box x={120} y={84} w={60} h={40} r={4} tone="accent" label="•" mono />
      <Text x={40} y={158} anchor="start" mono size={13}>
        b: List
      </Text>
      <Box x={60} y={172} w={60} h={40} r={4} tone="plain" label="3" mono />
      <Box x={120} y={172} w={60} h={40} r={4} tone="accent" label="•" mono />
      <Text x={40} y={246} anchor="start" mono size={13}>
        c: List
      </Text>
      <Box x={60} y={260} w={60} h={40} r={4} tone="plain" label="4" mono />
      <Box x={120} y={260} w={60} h={40} r={4} tone="accent" label="•" mono />
      <RcInnerValue x={heap[0]} y={172} strong={3} value="5" />
      <RcInnerValue x={heap[1]} y={172} strong={1} value="10" />
      <RcInnerValue x={heap[2]} y={172} strong={1} />
      <Arrow
        points={[
          [150, 104],
          [250, 104],
          [250, 184],
          [heap[0] - 2, 184],
        ]}
        tone="strong"
      />
      <Arrow
        points={[
          [150, 192],
          [heap[0] - 2, 192],
        ]}
        tone="strong"
      />
      <Arrow
        points={[
          [150, 280],
          [250, 280],
          [250, 200],
          [heap[0] - 2, 200],
        ]}
        tone="strong"
      />
      {[0, 1].map((i) => (
        <Arrow
          key={i}
          points={[
            [heap[i] + 168, 192],
            [heap[i + 1] - 2, 192],
          ]}
          tone="strong"
        />
      ))}
      <Text x={30} y={340} anchor="start" muted>
        Three Rc pointers lead to the first allocation, so its strong count is 3. A clone adds 1, a drop takes 1 away.
      </Text>
      <Text x={30} y={364} anchor="start" muted>
        weak starts at 1, one count all the strong pointers share; Rc::weak_count subtracts it and reports 0.
      </Text>
    </Figure>
  )
}
