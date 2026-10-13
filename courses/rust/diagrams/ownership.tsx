import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** one field of a value on the stack: its name on the left, what it holds on the right */
function Field({ x, y, name, value, tone = "plain" }: { x: number; y: number; name: string; value: string; tone?: "plain" | "muted" }) {
  return (
    <g>
      <Box x={x} y={y} w={96} h={34} r={4} tone="muted" label={name} mono />
      <Box x={x + 96} y={y} w={96} h={34} r={4} tone={tone} label={value} mono />
    </g>
  )
}

/** the bytes of a heap buffer, each in its cell, with its index above it */
function Bytes({ x, y, text, cell = 46, tone = "accent" }: { x: number; y: number; text: string; cell?: number; tone?: "accent" | "muted" }) {
  return (
    <g>
      {[...text].map((ch, i) => (
        <g key={`${i}${ch}`}>
          <Text x={x + i * cell + cell / 2} y={y - 12} mono size={11} muted>
            {i}
          </Text>
          <Box x={x + i * cell} y={y} w={cell} h={40} r={0} tone={tone} label={ch === " " ? "␠" : ch} mono />
        </g>
      ))}
    </g>
  )
}

/** a String on the stack, its pointer, length and capacity, and the heap buffer its pointer leads to */
export function StringLayout({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 760 250"
      label="On the stack, the variable s of type String has three fields: ptr, len 5 and capacity 5. An arrow leads from ptr to a heap buffer of five bytes, h e l l o, at indexes 0 to 4."
      caption={caption}
    >
      <Text x={146} y={24} bold size={14}>
        Stack
      </Text>
      <Text x={545} y={24} bold size={14}>
        Heap
      </Text>
      <Box x={40} y={44} w={212} h={170} tone="plain" dashed label="s: String" mono align="top" />
      <Field x={50} y={80} name="ptr" value="•" />
      <Field x={50} y={122} name="len" value="5" />
      <Field x={50} y={164} name="capacity" value="5" />
      <Arrow
        points={[
          [218, 97],
          [380, 97],
          [380, 120],
          [428, 120],
        ]}
        tone="strong"
      />
      <Bytes x={430} y={100} text="hello" />
      <Text x={545} y={170} size={12} muted>
        5 bytes in use, room for 5
      </Text>
    </Figure>
  )
}

/** let s2 = s1: the three fields are copied to s2, the heap buffer is not, and s1 can no longer be used */
export function StringMove({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 770 260"
      label="After let s2 = s1, the stack holds two Strings. s1, greyed out and marked moved, keeps no usable fields. s2 has ptr, len 5 and capacity 5, and its pointer leads to the one heap buffer, h e l l o. Only s2 frees it."
      caption={caption}
    >
      <Text x={252} y={24} bold size={14}>
        Stack
      </Text>
      <Text x={635} y={24} bold size={14}>
        Heap
      </Text>
      <Box x={30} y={44} w={212} h={170} tone="muted" dashed label="s1: String (moved)" mono align="top" />
      <Field x={40} y={80} name="ptr" value="–" tone="muted" />
      <Field x={40} y={122} name="len" value="–" tone="muted" />
      <Field x={40} y={164} name="capacity" value="–" tone="muted" />
      <Box x={262} y={44} w={212} h={170} tone="plain" dashed label="s2: String" mono align="top" />
      <Field x={272} y={80} name="ptr" value="•" />
      <Field x={272} y={122} name="len" value="5" />
      <Field x={272} y={164} name="capacity" value="5" />
      <Arrow
        points={[
          [440, 97],
          [494, 97],
          [494, 120],
          [518, 120],
        ]}
        tone="strong"
      />
      <Bytes x={520} y={100} text="hello" />
      <Text x={136} y={240} size={12} muted>
        cannot be used, not dropped
      </Text>
      <Text x={368} y={240} size={12} muted>
        the owner: drops the buffer
      </Text>
      <Text x={635} y={170} size={12} muted>
        one buffer, one owner
      </Text>
    </Figure>
  )
}

/** let r = &s1: r holds the address of s1, on the stack, whose pointer leads to the text on the heap */
export function ReferenceLayout({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 770 260"
      label="On the stack, r of type &String holds one field, a pointer, with an arrow to s1. s1, a String, has ptr, len 5 and capacity 5, and its pointer leads to the heap buffer h e l l o. r borrows s1; s1 owns the buffer."
      caption={caption}
    >
      <Text x={252} y={24} bold size={14}>
        Stack
      </Text>
      <Text x={635} y={24} bold size={14}>
        Heap
      </Text>
      <Box x={30} y={44} w={212} h={86} tone="plain" dashed label="r: &String" mono align="top" />
      <Field x={40} y={80} name="ptr" value="•" />
      <Arrow
        points={[
          [208, 97],
          [260, 97],
        ]}
        tone="strong"
      />
      <Box x={262} y={44} w={212} h={170} tone="plain" dashed label="s1: String" mono align="top" />
      <Field x={272} y={80} name="ptr" value="•" />
      <Field x={272} y={122} name="len" value="5" />
      <Field x={272} y={164} name="capacity" value="5" />
      <Arrow
        points={[
          [440, 97],
          [494, 97],
          [494, 120],
          [518, 120],
        ]}
        tone="strong"
      />
      <Bytes x={520} y={100} text="hello" />
      <Text x={136} y={156} size={12} muted>
        borrows s1, drops nothing
      </Text>
      <Text x={368} y={240} size={12} muted>
        the owner
      </Text>
      <Text x={635} y={170} size={12} muted>
        s1's buffer
      </Text>
    </Figure>
  )
}
