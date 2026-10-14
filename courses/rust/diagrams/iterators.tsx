import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** where each stage's box and column of cells sit */
const COLUMNS = [150, 335, 520, 705]
const WIDTH = 150

/** what each stage did on one row, left to right: v.iter(), map, filter, collect */
type Row = { cells: [string, string, string, string]; filter: "success" | "danger" | "muted" }

const ROWS: Row[] = [
  { cells: ["Some(&1)", "1 * 10 → 10", "10 > 15: false", ""], filter: "danger" },
  { cells: ["Some(&2)", "2 * 10 → 20", "20 > 15: true", "push 20"], filter: "success" },
  { cells: ["Some(&3)", "3 * 10 → 30", "30 > 15: true", "push 30"], filter: "success" },
  { cells: ["Some(&4)", "4 * 10 → 40", "40 > 15: true", "push 40"], filter: "success" },
  { cells: ["None", "None", "None", "[20, 30, 40]"], filter: "muted" },
]

/** the rows each of collect's calls to next() took, first to last */
const CALLS: { label: string; rows: [number, number] }[] = [
  { label: "1st next()", rows: [0, 1] },
  { label: "2nd next()", rows: [2, 2] },
  { label: "3rd next()", rows: [3, 3] },
  { label: "4th next()", rows: [4, 4] },
]

const TOP = 152
const STEP = 38
const CELL = 28

/** v.iter().map(|x| x * 10).filter(|x| *x > 15).collect() on [1, 2, 3, 4]: collect pulls each item through the chain, one at a time */
export function IteratorPipeline({ caption }: { caption?: string }) {
  const rowY = (i: number) => TOP + i * STEP
  return (
    <Figure
      viewBox="0 0 900 410"
      label="The chain v.iter().map(|x| x * 10).filter(|x| *x > 15).collect() on the vector [1, 2, 3, 4], as four boxes left to right: v.iter(), map, filter and collect. Calls to next() go right to left, from collect to filter, filter to map, and map to the iter; the items they return come back left to right. Below, one row per item, in the order things happen. collect's 1st next() takes two rows: the iter gives Some(&1), map turns it into 10, filter tests 10 > 15, which is false, drops it and asks map again, and the iter gives Some(&2), map makes 20, filter keeps it, and collect pushes 20. The 2nd next() gives 30 and the 3rd gives 40 the same way. On the 4th, the iter returns None, map and filter pass the None on, and collect returns the vector [20, 30, 40]. Each item goes through map and filter before the next one leaves the iter, which is why the program prints map 1, filter 10, map 2, filter 20, and so on."
      caption={caption}
    >
      <Text x={COLUMNS[0]} y={22} anchor="start" muted>
        next() calls go right to left, down the chain. The items they return come back left to right.
      </Text>
      {[
        { label: "v.iter()", sub: "slice::Iter" },
        { label: ".map(|x| x * 10)", sub: "Map" },
        { label: ".filter(|x| *x > 15)", sub: "Filter" },
        { label: ".collect()", sub: "builds a Vec<i32>" },
      ].map((stage, i) => (
        <Box key={stage.label} x={COLUMNS[i]} y={46} w={WIDTH} h={56} tone={i === 3 ? "accent" : "plain"} label={stage.label} sub={stage.sub} mono />
      ))}
      {COLUMNS.slice(1).map((x) => (
        <g key={`gap${x}`}>
          <Arrow
            points={[
              [x, 62],
              [x - 35, 62],
            ]}
            dashed
          />
          <Arrow
            points={[
              [x - 35, 88],
              [x, 88],
            ]}
            tone="success"
          />
        </g>
      ))}
      <Text x={20} y={132} anchor="start" muted>
        collect's call
      </Text>
      <Text x={COLUMNS[0]} y={132} anchor="start" muted>
        One row per item, in the order it happens:
      </Text>
      {ROWS.map((row, i) =>
        row.cells.map((cell, j) => {
          const x = COLUMNS[j]
          if (!cell)
            return (
              <Text key={`${i}-${x}`} x={x + 6} y={rowY(i) + CELL / 2} anchor="start" muted>
                drops 10, asks map again
              </Text>
            )
          const tone = j === 2 ? row.filter : j === 3 ? (i === ROWS.length - 1 ? "accent" : "success") : i === ROWS.length - 1 ? "muted" : "plain"
          return <Box key={`${i}-${x}`} x={x} y={rowY(i)} w={WIDTH} h={CELL} r={6} tone={tone} label={cell} mono />
        }),
      )}
      {CALLS.map((call) => {
        const from = rowY(call.rows[0])
        const to = rowY(call.rows[1]) + CELL
        return (
          <g key={call.label}>
            <Box x={128} y={from} w={6} h={to - from} r={3} tone="muted" />
            <Text x={20} y={(from + to) / 2} anchor="start" mono size={12}>
              {call.label}
            </Text>
          </g>
        )
      })}
      <Text x={20} y={364} anchor="start" muted>
        Each item goes through map and filter before the next one leaves v.iter(),
      </Text>
      <Text x={20} y={386} anchor="start" muted>
        so the program prints map 1, filter 10, map 2, filter 20, and so on.
      </Text>
    </Figure>
  )
}
