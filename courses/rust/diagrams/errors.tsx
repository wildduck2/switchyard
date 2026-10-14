import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** one function on QuestionMarkChain's call chain: the call and its line with the ?, and what happens there, beside it */
function Frame({ y, call, line, what, then, tone = "plain" }: { y: number; call: string; line: string; what: string; then: string; tone?: "plain" | "muted" }) {
  return (
    <g>
      <Box x={30} y={y} w={380} h={58} tone={tone} label={call} sub={line} mono />
      <Text x={440} y={y + 19} anchor="start" mono>
        {what}
      </Text>
      <Text x={440} y={y + 40} anchor="start" muted>
        {then}
      </Text>
    </g>
  )
}

/** the error from reading a missing file on its way back up a call chain: each ? passes it through From::from and returns it, until a match handles it */
export function QuestionMarkChain({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 860 470"
      label="A call chain, top to bottom: report calls total, total calls read_count for each path, and read_count calls fs::read_to_string on missing.txt. The file isn't there, so read_to_string returns Err(io::Error), with kind NotFound. In read_count, the ? passes the error through From::from, which wraps it as CountError::Read(e), and read_count returns that Err at once, so the parse never runs. In total, the ? passes the CountError through From::from, which gives it back as it is, and total returns at once, so bad.txt is never read. In report, the match arm Err(CountError::Read(e)) handles it, and prints the io::Error's message."
      caption={caption}
    >
      <Frame
        y={24}
        call="report(&[…])"
        line="match total(paths) { … }"
        what="Err(CountError::Read(e)) => …"
        then="this arm handles it, and prints the io::Error's message"
      />
      <Frame
        y={134}
        call="total(&[…])"
        line="sum += read_count(path)?;"
        what="? → From::from(e): the same CountError"
        then="total returns at once: bad.txt is never read"
      />
      <Frame
        y={244}
        call={'read_count("missing.txt")'}
        line="let text = fs::read_to_string(path)?;"
        what="? → From::from(e): CountError::Read(e)"
        then="read_count returns at once: the parse never runs"
      />
      <Frame
        y={354}
        call={'fs::read_to_string("missing.txt")'}
        line="the file isn't there"
        what="Err(io::Error), kind NotFound"
        then="the error starts here"
        tone="muted"
      />
      {[82, 192, 302].map((y) => (
        <Arrow
          key={`call${y}`}
          points={[
            [70, y],
            [70, y + 52],
          ]}
          label="calls"
          labelAt={[99, y + 26]}
        />
      ))}
      <Arrow
        points={[
          [230, 354],
          [230, 302],
        ]}
        tone="danger"
        label="Err(io::Error)"
        labelAt={[292, 328]}
      />
      <Arrow
        points={[
          [230, 244],
          [230, 192],
        ]}
        tone="danger"
        label="Err(CountError::Read(e))"
        labelAt={[330, 218]}
      />
      <Arrow
        points={[
          [230, 134],
          [230, 82],
        ]}
        tone="danger"
        label="Err(CountError::Read(e))"
        labelAt={[330, 108]}
      />
      <Text x={30} y={448} anchor="start" muted>
        Each ? passes the error through From::from, into its function's error type, and returns it.
      </Text>
    </Figure>
  )
}
