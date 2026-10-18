import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** a ring of six slots holding three elements from head 4 onwards, counting round */
const SLOTS: [number, string | undefined][] = [
  [0, "third"],
  [1, undefined],
  [2, undefined],
  [3, undefined],
  [4, "first"],
  [5, "second"],
]

/** the four invariants, in the order the doc comment numbers them */
const INVARIANTS: [string, string][] = [
  ["1", "slots has at least one slot, and never a different number — that number is the capacity"],
  ["2", "len is at most the capacity"],
  ["3", "head is less than the capacity, so it is a slot index"],
  ["4", "the elements are the len slots from head onwards, counting round; every other slot is empty"],
]

/** the ring's three fields against its slots, and which invariant the unsafe rewrite can no longer assert */
export function RingSlots({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 980 620"
      label="A ring of six slots with three elements in it. The slots are drawn in a row, numbered 0 to 5, and the queue walks round them. head is 4, so the oldest element, first, is in slot 4; second is in slot 5; and third is in slot 0, because the run of live slots counts round the end of the row and back to the beginning. len is 3. Slots 1, 2 and 3 are empty. Below the row, the four invariants the doc comment numbers: one, slots has at least one slot and never a different number, and that number is the capacity; two, len is at most the capacity; three, head is less than the capacity, so it is a slot index; four, the elements are the len slots from head onwards, counting round, and every other slot is empty. At the bottom, the difference between the two implementations of the same structure. In this lesson the slots are a boxed slice of Option, so asking whether a slot holds an element is reading a discriminant, which is safe on every slot, and the check method asserts all four invariants in a debug build. In the next lesson the slots are one allocation behind a NonNull pointer with a capacity field, there is no discriminant to read, and reading a slot outside the live run to find out whether it is initialised is itself undefined behaviour, so invariant four stays true and stops being checkable: the bookkeeping is the same and the checks are gone."
      caption={caption}
    >
      <Text x={20} y={24} anchor="start" bold size={14}>
        capacity 6, head 4, len 3
      </Text>
      {SLOTS.map(([n, held]) => {
        const x = 20 + n * 154
        return (
          <Box key={n} x={x} y={78} w={140} h={74} r={4} tone={held ? "success" : "muted"} label={held ? `Some("${held}")` : "None"} sub={`slot ${n}`} mono />
        )
      })}
      <Arrow
        points={[
          [706, 48],
          [706, 74],
        ]}
        tone="strong"
        label="head"
        labelAt={[706, 38]}
      />
      <Arrow
        points={[
          [706, 164],
          [930, 164],
        ]}
        tone="success"
        label="the live run: len slots from head…"
        labelAt={[818, 180]}
      />
      <Arrow
        points={[
          [20, 198],
          [160, 198],
        ]}
        tone="success"
        label="…counting round to slot 0"
        labelAt={[214, 198]}
      />
      <Text x={20} y={248} anchor="start" bold size={14}>
        what every method may assume, and has to leave true
      </Text>
      {INVARIANTS.map(([n, text], i) => (
        <g key={n}>
          <Box x={20} y={268 + i * 54} w={44} h={44} r={4} tone="strong" label={n} mono />
          <Box x={74} y={268 + i * 54} w={886} h={44} r={4} tone="plain" label={text} align="middle" />
        </g>
      ))}
      <Text x={20} y={518} anchor="start" bold size={14}>
        the same four, written twice
      </Text>
      <Box x={20} y={536} w={460} h={70} r={6} tone="accent" label="Box<[Option<T>]>" sub="a discriminant per slot, so check asserts all four" mono />
      <Box
        x={500}
        y={536}
        w={460}
        h={70}
        r={6}
        tone="danger"
        label="NonNull<T> + cap"
        sub="no discriminant: reading an empty slot is the undefined behaviour"
        mono
      />
    </Figure>
  )
}
