import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** one filter through both passes: the bytes, the tokens cut out of them, and the tree, every piece keeping the range it came from */
export function BytesToTree({ caption }: { caption?: string }) {
  const tokens: { label: string; sub: string; tone?: "plain" | "muted" | "accent" }[] = [
    { label: "level", sub: "0..5" },
    { label: "=", sub: "6..7", tone: "muted" },
    { label: "error", sub: "8..13" },
    { label: "and", sub: "14..17", tone: "accent" },
    { label: "bytes", sub: "18..23" },
    { label: ">", sub: "24..25", tone: "muted" },
    { label: "500", sub: "26..29" },
  ]
  return (
    <Figure
      viewBox="0 0 980 620"
      label="One filter through both passes. At the top, the input as one string: level = error and bytes > 500, twenty-nine bytes of it. An arrow marked lexer leads down to a row of seven tokens, each holding its text and the byte range it came from: level 0..5, the equals sign 6..7, error 8..13, and 14..17, bytes 18..23, the greater-than sign 24..25, and 500 26..29. The whitespace between them is in none of the tokens. A second arrow, marked parser, leads down to a tree of three nodes: an And at the top covering 0..29, and under it two comparisons, level = error covering 0..13 and bytes > 500 covering 18..29. A dashed arrow runs from the right-hand comparison back up to the input, showing that the range 18..29 is the way from a node of the tree back to the characters somebody typed."
      caption={caption}
    >
      <Text x={20} y={36} anchor="start" bold size={14}>
        the bytes somebody typed
      </Text>
      <Box x={20} y={48} w={940} h={64} r={6} tone="plain" label="level = error and bytes > 500" sub="one &str, 29 bytes" mono />
      <Arrow
        points={[
          [490, 112],
          [490, 152],
        ]}
        tone="strong"
        label="the lexer"
        labelAt={[548, 136]}
      />
      <Text x={20} y={176} anchor="start" bold size={14}>
        the tokens, each with the bytes it came from
      </Text>
      {tokens.map((t, i) => (
        <Box key={t.sub} x={20 + i * 136} y={188} w={124} h={64} r={4} tone={t.tone ?? "plain"} label={t.label} sub={t.sub} mono />
      ))}
      <Arrow
        points={[
          [490, 252],
          [490, 292],
        ]}
        tone="strong"
        label="the parser"
        labelAt={[550, 276]}
      />
      <Text x={20} y={316} anchor="start" bold size={14}>
        the tree, each node with the bytes it covers
      </Text>
      <Box x={390} y={328} w={200} h={64} r={4} tone="accent" label="And" sub="0..29" mono />
      <Arrow
        points={[
          [490, 392],
          [280, 436],
        ]}
      />
      <Arrow
        points={[
          [490, 392],
          [700, 436],
        ]}
      />
      <Box x={150} y={436} w={260} h={64} r={4} tone="plain" label="level = error" sub="0..13" mono />
      <Box x={570} y={436} w={260} h={64} r={4} tone="plain" label="bytes > 500" sub="18..29" mono />
      <Arrow
        points={[
          [830, 468],
          [970, 468],
          [970, 80],
          [962, 80],
        ]}
        tone="success"
        dashed
        label="18..29 is the way back"
        labelAt={[742, 524]}
      />
      <Text x={20} y={548} anchor="start" muted>
        The lexer settles what the pieces are. Whitespace is in none of them, and nothing about quoting or number syntax reaches the parser.
      </Text>
      <Text x={20} y={572} anchor="start" muted>
        The parser settles how they fit. The and is the root because it binds less tightly than the comparisons under it.
      </Text>
      <Text x={20} y={596} anchor="start" muted>
        Every token and every node keeps its range, which is what lets a message put a caret under the part that is wrong.
      </Text>
    </Figure>
  )
}
