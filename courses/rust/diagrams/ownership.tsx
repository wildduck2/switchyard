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
export function Bytes({ x, y, text, cell = 46, tone = "accent" }: { x: number; y: number; text: string; cell?: number; tone?: "accent" | "muted" }) {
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

/** the Book's non-lexical lifetimes example: each borrow lasts from where it is made to where it is last used */
export function BorrowTimeline({ caption }: { caption?: string }) {
  const lines = [
    'let mut s = String::from("hello");',
    "let r1 = &s;",
    "let r2 = &s;",
    'println!("{r1} and {r2}");',
    "let r3 = &mut s;",
    'println!("{r3}");',
    "}",
  ]
  const y = (line: number) => 70 + (line - 1) * 36
  const bar = (from: number, to: number) => ({ y: y(from) - 14, h: y(to) - y(from) + 28 })
  return (
    <Figure
      viewBox="0 0 700 320"
      label="Seven lines of main. r1 is borrowed from line 2 to its last use on line 4, r2 from line 3 to line 4. r3, the mutable borrow, lasts from line 5 to line 6, so it never overlaps r1 or r2. s, the owner, lives from line 1 to the closing brace on line 7."
      caption={caption}
    >
      {lines.map((text, i) => (
        <g key={text}>
          <Text x={40} y={y(i + 1)} mono size={12} muted anchor="end">
            {i + 1}
          </Text>
          <Text x={56} y={y(i + 1)} mono size={13} anchor="start">
            {text}
          </Text>
        </g>
      ))}
      <Text x={433} y={30} mono size={12} bold>
        r1
      </Text>
      <Box x={420} w={26} r={4} tone="accent" {...bar(2, 4)} />
      <Text x={483} y={30} mono size={12} bold>
        r2
      </Text>
      <Box x={470} w={26} r={4} tone="accent" {...bar(3, 4)} />
      <Text x={540} y={30} mono size={12} bold>
        r3
      </Text>
      <Box x={527} w={26} r={4} tone="warning" {...bar(5, 6)} />
      <Text x={623} y={30} mono size={12} bold>
        s
      </Text>
      <Box x={610} w={26} r={4} tone="muted" {...bar(1, 7)} />
      <Text x={458} y={y(4) + 28} size={11} muted>
        last use of r1, r2
      </Text>
      <Text x={540} y={y(6) + 28} size={11} muted>
        &amp;mut alone
      </Text>
    </Figure>
  )
}

/** let world = &s[6..11]: a pointer to byte 6 of s's buffer and a length, beside s, which owns the buffer */
export function SliceLayout({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 830 400"
      label="On the stack, s of type String has ptr, len 11 and capacity 11, and its pointer leads to the start of an 11-byte heap buffer, h e l l o, a space, w o r l d, at indexes 0 to 10. Below it, world of type &str has two fields, ptr and len 5. Its pointer leads to byte 6, the w, and the five bytes from 6 to 10 are outlined: world borrows them and owns nothing."
      caption={caption}
    >
      <Text x={136} y={24} bold size={14}>
        Stack
      </Text>
      <Text x={543} y={24} bold size={14}>
        Heap
      </Text>
      <Box x={30} y={44} w={212} h={170} tone="plain" dashed label="s: String" mono align="top" />
      <Field x={40} y={80} name="ptr" value="•" />
      <Field x={40} y={122} name="len" value="11" />
      <Field x={40} y={164} name="capacity" value="11" />
      <Box x={30} y={236} w={212} h={128} tone="plain" dashed label="world: &str" mono align="top" />
      <Field x={40} y={272} name="ptr" value="•" />
      <Field x={40} y={314} name="len" value="5" />
      <Box x={562} y={94} w={240} h={52} r={4} tone="plain" dashed />
      <Bytes x={290} y={100} text="hello world" />
      <Arrow
        points={[
          [208, 97],
          [260, 97],
          [260, 120],
          [288, 120],
        ]}
        tone="strong"
      />
      <Arrow
        points={[
          [208, 289],
          [589, 289],
          [589, 148],
        ]}
        tone="strong"
      />
      <Text x={428} y={176} size={12} muted>
        s owns all 11 bytes
      </Text>
      <Text x={700} y={176} size={12} muted>
        world: 5 of them, from 6
      </Text>
      <Text x={136} y={388} size={12} muted>
        borrows, drops nothing
      </Text>
    </Figure>
  )
}
