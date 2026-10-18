import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** the four chunks of examples/frames.rs: what arrived, what came out of the decoder, and what stayed in the buffer */
const CHUNKS: [string, string, string | undefined, string][] = [
  [String.raw`"PING\nGET "`, "Ping", undefined, "4 bytes left over"],
  [String.raw`"a\nSET greeting hello wo"`, 'Get("a")', undefined, "21 bytes left over"],
  [String.raw`"rld\nNOPE\n"`, 'Set("greeting", "hello world")', 'ERR unknown command "NOPE"', "0 bytes left over"],
  ['"COUNT"', "nothing yet: no newline", undefined, "5 bytes left over"],
]

/** a byte stream cut into request lines: one chunk at a time, what the decoder gives back, and what ends the connection */
export function LineFraming({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 980 600"
      label="How the decoder cuts a byte stream into request lines, following the four chunks the example pushes into it. The first chunk, PING newline GET and a space, yields one frame, Ping, and leaves four bytes in the buffer. The second, a newline SET greeting hello wo, finishes the GET and yields Get of a, and leaves 21 bytes, which is the SET so far. The third, rld newline NOPE newline, finishes the value and brings another line with it, so two things come out of one chunk: Set of greeting and hello world, and an ERR saying unknown command NOPE, after which the buffer is empty. The fourth chunk, COUNT with no newline, yields nothing and leaves five bytes waiting, because a line is only a frame once its newline has arrived. At the bottom, the difference between the two kinds of refusal: a line the server can make nothing of is answered ERR and the connection goes on, because the client is wrong about that line and not about the protocol, while a line longer than MAX_LINE, 4096 bytes, or a line that is not UTF-8 is a codec error, so the server says so and closes the connection."
      caption={caption}
    >
      <Text x={20} y={24} anchor="start" bold size={14}>
        four chunks, as a socket delivers them
      </Text>
      <Text x={332} y={24} anchor="start" muted size={12.5}>
        what comes out
      </Text>
      <Text x={960} y={24} anchor="end" muted size={12.5}>
        and what waits
      </Text>
      {CHUNKS.map(([chunk, first, second, left], i) => {
        const y = 42 + i * 96
        return (
          <g key={chunk}>
            <Box x={20} y={y} w={290} h={76} r={4} tone="accent" label={chunk} sub={`chunk ${i + 1}`} mono />
            <Arrow
              points={[
                [310, y + 38],
                [346, y + 38],
              ]}
            />
            <Box
              x={346}
              y={y}
              w={420}
              h={76}
              r={4}
              tone={second ? "warning" : first.startsWith("nothing") ? "muted" : "success"}
              label={first}
              sub={second}
              mono
            />
            <Arrow
              points={[
                [766, y + 38],
                [802, y + 38],
              ]}
            />
            <Box x={802} y={y} w={158} h={76} r={4} tone="plain" label={left} mono />
          </g>
        )
      })}
      <Text x={20} y={452} anchor="start" bold size={14}>
        two kinds of refusal
      </Text>
      <Box
        x={20}
        y={470}
        w={460}
        h={110}
        r={6}
        tone="warning"
        label="ERR MESSAGE, and the connection goes on"
        sub="an unknown command, the wrong arguments, a key over 64 bytes, an empty line"
        mono
      />
      <Box
        x={500}
        y={470}
        w={460}
        h={110}
        r={6}
        tone="danger"
        label="CodecError, and the connection ends"
        sub="TooLong past MAX_LINE = 4096, or NotUtf8: this is not framing at all"
        mono
      />
    </Figure>
  )
}
