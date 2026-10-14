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
function RcInnerValue({ x, y, strong, value, strongTone }: { x: number; y: number; strong: number; value?: string; strongTone?: "warning" | "danger" }) {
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
      <Box x={x} y={y} w={48} h={40} r={4} tone={strongTone ?? (strong > 1 ? "warning" : "muted")} label={String(strong)} mono />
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

/** Listing 15-26 once main has ended: two RcInner<List> allocations that point at each other, strong 1 each */
export function RcCycle({ caption }: { caption?: string }) {
  const heap = [330, 690]
  return (
    <Figure
      viewBox="0 0 990 350"
      label="The lists of Listing 15-26 once main has ended. On the stack, a and b have been dropped. On the heap are two allocations: a's, an RcInner with a strong count of 1, a weak count of 1 and Cons(5, pointer), and b's, strong 1, weak 1, Cons(10, pointer). a's pointer leads to b's allocation and b's pointer leads back to a's. Dropping b and then a took each strong count from 2 to 1; the 1 left in each is the other allocation's pointer, so neither count reaches 0 and neither allocation is freed: 80 bytes, 40 each."
      caption={caption}
    >
      <Text x={130} y={24} bold size={14}>
        Stack
      </Text>
      <Text x={616} y={24} bold size={14}>
        Heap
      </Text>
      <Box x={20} y={40} w={220} h={210} tone="plain" dashed />
      <Box x={262} y={40} w={708} h={210} tone="plain" dashed label="two allocations no variable reaches" align="top" />
      <Text x={40} y={84} anchor="start" mono size={13}>
        a: Rc&lt;List&gt;
      </Text>
      <Box x={60} y={98} w={140} h={36} r={4} tone="muted" dashed label="dropped" />
      <Text x={40} y={168} anchor="start" mono size={13}>
        b: Rc&lt;List&gt;
      </Text>
      <Box x={60} y={182} w={140} h={36} r={4} tone="muted" dashed label="dropped" />
      <Text x={heap[0] + 96} y={98} mono size={12} muted>
        a&apos;s allocation
      </Text>
      <Text x={heap[1] + 96} y={98} mono size={12} muted>
        b&apos;s allocation
      </Text>
      <RcInnerValue x={heap[0]} y={140} strong={1} value="5" strongTone="danger" />
      <RcInnerValue x={heap[1]} y={140} strong={1} value="10" strongTone="danger" />
      <Arrow
        points={[
          [heap[0] + 168, 160],
          [heap[1] - 2, 160],
        ]}
        tone="danger"
      />
      <Arrow
        points={[
          [heap[1] + 168, 180],
          [heap[1] + 168, 222],
          [heap[0] - 30, 222],
          [heap[0] - 30, 170],
          [heap[0] - 2, 170],
        ]}
        tone="danger"
      />
      <Text x={30} y={290} anchor="start" muted>
        b and then a were dropped at the end of main, and each strong count went from 2 to 1, not to 0.
      </Text>
      <Text x={30} y={314} anchor="start" muted>
        The 1 left in each is the other allocation&apos;s pointer. Nothing frees either: 40 bytes each, 80 in all.
      </Text>
    </Figure>
  )
}

/** one RcInner<Node> of Listing 15-29: the two counts, then value, parent and children */
function NodeInner({
  x,
  y,
  strong,
  weak,
  value,
  parent,
  kids,
  labelsBelow,
}: {
  x: number
  y: number
  strong: number
  weak: number
  value: string
  parent: string
  kids: string
  labelsBelow?: boolean
}) {
  const cols = [
    { w: 48, name: "strong", label: String(strong), tone: strong > 1 ? ("warning" as const) : ("muted" as const) },
    { w: 48, name: "weak", label: String(weak), tone: weak > 1 ? ("accent" as const) : ("muted" as const) },
    { w: 48, name: "value", label: value, tone: "plain" as const },
    { w: 104, name: "parent", label: parent, tone: parent === "•" ? ("accent" as const) : ("muted" as const) },
    { w: 104, name: "children", label: kids, tone: kids === "[]" ? ("muted" as const) : ("accent" as const) },
  ]
  let left = x
  return (
    <g>
      {cols.map((c) => {
        const at = left
        left += c.w
        return (
          <g key={c.name}>
            <Text x={at + c.w / 2} y={labelsBelow ? y + 56 : y - 10} mono size={12} muted>
              {c.name}
            </Text>
            <Box x={at} y={y} w={c.w} h={40} r={4} tone={c.tone} label={c.label} mono />
          </g>
        )
      })}
    </g>
  )
}

/** Listing 15-29 inside the inner scope: branch owns leaf through children, leaf points back through a Weak */
export function WeakTree({ caption }: { caption?: string }) {
  const X = 300
  const rows = [118, 268]
  const parentX = X + 144 + 52
  const childrenX = X + 144 + 104 + 52
  return (
    <Figure
      viewBox="0 0 990 440"
      label="Listing 15-29 inside the inner scope. On the stack, branch and leaf are each an Rc<Node>, one pointer. On the heap, branch's allocation holds strong 1, weak 2, value 5, a parent that is Weak::new, and children holding one Rc, which points to leaf's allocation. Leaf's allocation holds strong 2, weak 1, value 3, a parent that is a Weak pointing back to branch's allocation, and no children. The Rc pointers are counted in strong, the Weak in weak: branch's weak field is 2, the 1 every allocation starts with plus leaf.parent, so Rc::weak_count reports 1."
      caption={caption}
    >
      <Text x={130} y={24} bold size={14}>
        Stack
      </Text>
      <Text x={616} y={24} bold size={14}>
        Heap
      </Text>
      <Box x={20} y={40} w={220} h={320} tone="plain" dashed />
      <Box x={262} y={40} w={708} h={320} tone="plain" dashed label="two RcInner<Node> allocations" align="top" />
      <Text x={40} y={rows[0] - 14} anchor="start" mono size={13}>
        branch: Rc&lt;Node&gt;
      </Text>
      <Box x={120} y={rows[0]} w={60} h={40} r={4} tone="accent" label="•" mono />
      <Text x={40} y={rows[1] - 14} anchor="start" mono size={13}>
        leaf: Rc&lt;Node&gt;
      </Text>
      <Box x={120} y={rows[1]} w={60} h={40} r={4} tone="accent" label="•" mono />
      <Box x={X - 14} y={rows[0] - 30} w={380} h={82} r={6} tone="plain" />
      <Box x={X - 14} y={rows[1] - 12} w={380} h={82} r={6} tone="plain" />
      <NodeInner x={X} y={rows[0]} strong={1} weak={2} value="5" parent="Weak::new" kids="[•]" />
      <NodeInner x={X} y={rows[1]} strong={2} weak={1} value="3" parent="•" kids="[]" labelsBelow />
      {rows.map((y) => (
        <Arrow
          key={y}
          points={[
            [150, y + 20],
            [X - 16, y + 20],
          ]}
          tone="strong"
        />
      ))}
      <Arrow
        points={[
          [childrenX, rows[0] + 27],
          [childrenX, rows[1] - 14],
        ]}
        tone="strong"
        label="Rc"
        labelAt={[childrenX + 22, 214]}
      />
      <Arrow
        points={[
          [parentX, rows[1] + 13],
          [parentX, rows[0] + 54],
        ]}
        dashed
        label="Weak"
        labelAt={[parentX - 34, 214]}
      />
      <Text x={30} y={394} anchor="start" muted>
        Solid arrows are Rc pointers, counted in strong; the dashed one, leaf.parent, is a Weak, counted in weak.
      </Text>
      <Text x={30} y={418} anchor="start" muted>
        At the inner {"}"}, branch&apos;s strong count reaches 0: Node 5 and its children go, and leaf is back to 1.
      </Text>
    </Figure>
  )
}

/** a string's bytes, one cell each */
function ByteCells({ x, y, text }: { x: number; y: number; text: string }) {
  const cells = [...text].map((c, i) => ({ c, at: x + i * 36 }))
  return (
    <g>
      {cells.map(({ c, at }) => (
        <Box key={at} x={at} y={y} w={36} h={40} r={2} tone="plain" label={c} mono />
      ))}
    </g>
  )
}

/** lowercase("rust") and lowercase("Rust"): a Cow::Borrowed pointing at the bytes it was given, and a Cow::Owned with a buffer of its own */
export function CowLayout({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 990 460"
      label="The lesson's lowercase function, called twice. First with tag pointing at the string literal rust, stored in the executable: it returns Cow::Borrowed, which holds what a &str holds, a length of 4 and a pointer, and points at the same four bytes as tag. Then with tag pointing at the literal Rust: it returns Cow::Owned, which holds a String, a capacity of 4, a length of 4 and a pointer to a new heap allocation holding rust, which to_lowercase made. The literal Rust is not changed."
      caption={caption}
    >
      <Text x={180} y={24} bold size={14}>
        Stack
      </Text>
      <Text x={540} y={24} bold size={14}>
        In the executable
      </Text>
      <Text x={865} y={24} bold size={14}>
        Heap
      </Text>
      <Box x={20} y={40} w={320} h={350} tone="plain" dashed />
      <Box x={440} y={40} w={200} h={350} tone="plain" dashed label="string literals" align="top" />
      <Box x={760} y={40} w={210} h={350} tone="plain" dashed label="one allocation" align="top" />
      <Text x={36} y={68} anchor="start" mono size={13} muted>
        {'lowercase("rust")'}
      </Text>
      <Text x={224} y={90} mono size={12} muted>
        len
      </Text>
      <Text x={272} y={90} mono size={12} muted>
        ptr
      </Text>
      <Text x={36} y={121} anchor="start" mono size={13}>
        tag: &amp;str
      </Text>
      <Box x={200} y={98} w={48} h={36} r={4} tone="plain" label="4" mono />
      <Box x={248} y={98} w={48} h={36} r={4} tone="accent" label="•" mono />
      <Text x={36} y={183} anchor="start" mono size={13}>
        lower: Borrowed
      </Text>
      <Box x={200} y={160} w={48} h={36} r={4} tone="plain" label="4" mono />
      <Box x={248} y={160} w={48} h={36} r={4} tone="accent" label="•" mono />
      <ByteCells x={468} y={128} text="rust" />
      <Arrow
        points={[
          [272, 116],
          [390, 116],
          [390, 140],
          [466, 140],
        ]}
        tone="strong"
      />
      <Arrow
        points={[
          [272, 178],
          [410, 178],
          [410, 156],
          [466, 156],
        ]}
        tone="strong"
      />
      <Text x={36} y={236} anchor="start" mono size={13} muted>
        {'lowercase("Rust")'}
      </Text>
      <Text x={36} y={285} anchor="start" mono size={13}>
        tag: &amp;str
      </Text>
      <Box x={200} y={262} w={48} h={36} r={4} tone="plain" label="4" mono />
      <Box x={248} y={262} w={48} h={36} r={4} tone="accent" label="•" mono />
      <Text x={176} y={314} mono size={12} muted>
        cap
      </Text>
      <Text x={224} y={314} mono size={12} muted>
        len
      </Text>
      <Text x={272} y={314} mono size={12} muted>
        ptr
      </Text>
      <Text x={36} y={345} anchor="start" mono size={13}>
        lower: Owned
      </Text>
      <Box x={152} y={322} w={48} h={36} r={4} tone="plain" label="4" mono />
      <Box x={200} y={322} w={48} h={36} r={4} tone="plain" label="4" mono />
      <Box x={248} y={322} w={48} h={36} r={4} tone="accent" label="•" mono />
      <ByteCells x={468} y={260} text="Rust" />
      <ByteCells x={794} y={320} text="rust" />
      <Arrow
        points={[
          [272, 280],
          [466, 280],
        ]}
        tone="strong"
      />
      <Arrow
        points={[
          [272, 340],
          [792, 340],
        ]}
        tone="strong"
      />
      <Text x={30} y={420} anchor="start" muted>
        Borrowed holds what a &amp;str holds, and points at the bytes it was given: nothing is copied.
      </Text>
      <Text x={30} y={444} anchor="start" muted>
        Owned holds a String, with a buffer of its own that to_lowercase made. The literal Rust is left as it was.
      </Text>
    </Figure>
  )
}
