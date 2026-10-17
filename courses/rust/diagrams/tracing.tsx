import { Box, Figure, Text } from "@switchyard/diagrams"

/** the four parts of a formatted line, in the order the subscriber writes them */
const PARTS: [string, string][] = [
  ["the level", "WARN"],
  ["the spans, outermost first", "line{n=4}:take{…}:"],
  ["the target", "depot::stock"],
  ["the message, then its fields", "not enough want=5 have=3"],
]

/** nested spans, the events inside them, and what a target filter removes from the path */
export function SpanTree({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 980 548"
      label="Nested spans and the events inside them. The outer span is line with the field n equals 4, made in main.rs with info_span and entered for one pass of the loop, so its target is depot, the binary crate. Inside it is the span take, made by the instrument attribute on the function, carrying the order as a field recorded with its Debug and an item field of its own, with the target depot colon colon stock. Inside that are two events: a warning, not enough, with want 5 and have 3, and an error event that the err argument of instrument records when the function returns an Err, reading error equals 5 wanted, 3 left. On the right, the four parts of each printed line in the order the subscriber writes them: the level, then the spans from the outermost in with their fields in braces, then the target, then the event's message and its own fields. At the bottom, what a filter removes. With RUST_LOG set to info, everything at info and above is printed and both spans appear in the path. With RUST_LOG set to depot colon colon stock equals info, the line spans disappear from every line: a span has a target and a level like an event, line's target is depot because main.rs is the root of the binary crate, no directive enables depot itself, and a span that is off is in nobody's path. The audit event and the warning from the orders module go for the same reason."
      caption={caption}
    >
      <Text x={20} y={24} anchor="start" bold size={14}>
        a span is a period of time; an event is a moment inside it
      </Text>
      <Box x={20} y={42} w={600} h={262} r={8} tone="accent" label="line{n=4}" sub="info_span! in main.rs — target depot" mono align="top" />
      <Box
        x={44}
        y={112}
        w={552}
        h={168}
        r={6}
        tone="accent"
        label="take{order=Order { id: 4, … } item=tea}"
        sub="#[instrument] — target depot::stock"
        mono
        align="top"
      />
      <Box x={68} y={180} w={504} h={44} r={4} tone="warning" label="WARN  not enough want=5 have=3" mono />
      <Box x={68} y={232} w={504} h={44} r={4} tone="danger" label="ERROR error=5 wanted, 3 left" mono />
      <Text x={960} y={24} anchor="end" bold size={14}>
        one line, four parts
      </Text>
      {PARTS.map(([part, shown], i) => (
        <Box key={part} x={648} y={42 + i * 68} w={312} h={56} r={4} tone="plain" label={part} sub={shown} mono />
      ))}
      <Text x={20} y={340} anchor="start" bold size={14}>
        and what RUST_LOG leaves out
      </Text>
      <Box x={20} y={358} w={460} h={90} r={6} tone="success" label="RUST_LOG=info" sub="every target at info and above: both spans in the path" mono />
      <Box
        x={500}
        y={358}
        w={460}
        h={90}
        r={6}
        tone="warning"
        label="RUST_LOG=depot::stock=info"
        sub="line's target is depot, which nothing enables, so the span is off"
        mono
      />
      <Box
        x={20}
        y={468}
        w={940}
        h={56}
        r={6}
        tone="muted"
        label="a span that is off is in nobody's path — and the audit event and the warning from orders go the same way"
      />
    </Figure>
  )
}
