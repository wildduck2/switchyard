import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** one field of a value on the stack: its name on the left, what it holds on the right */
function Field({ x, y, name, value }: { x: number; y: number; name: string; value: string }) {
  return (
    <g>
      <Box x={x} y={y} w={96} h={28} r={4} tone="muted" label={name} mono />
      <Box x={x + 96} y={y} w={96} h={28} r={4} tone="plain" label={value} mono />
    </g>
  )
}

/** a heap block: the elements in use, then the spare room, each slot with its index above it */
function Slots({ x, y, values, spare = 0, cell = 46 }: { x: number; y: number; values: string[]; spare?: number; cell?: number }) {
  const slots = [...values, ...Array<string>(spare).fill("")]
  return (
    <g>
      {slots.map((v, i) => (
        <g key={`${i}${v}`}>
          <Text x={x + i * cell + cell / 2} y={y - 12} mono size={11} muted>
            {i}
          </Text>
          <Box x={x + i * cell} y={y} w={cell} h={36} r={0} tone={v ? "accent" : "muted"} dashed={!v} label={v} mono />
        </g>
      ))}
    </g>
  )
}

/** a Vec<i32> before and after a push that finds it full: a block twice the size, the elements copied over, the old block freed */
export function VecGrowth({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 840 400"
      label="Before v.push(5): on the stack, v has ptr, len 4 and capacity 4, and ptr leads to a heap block of four slots holding 1, 2, 3 and 4, full. After the push: v has len 5 and capacity 8, and ptr leads to a new block of eight slots, holding 1, 2, 3, 4 and 5, with three spare. An arrow from the old block to the new one says the four elements are copied, and the old block is freed. A note says that when the memory after the old block is free, the allocator can grow it in place instead, and nothing moves."
      caption={caption}
    >
      <Text x={136} y={20} bold size={14}>
        Stack
      </Text>
      <Text x={600} y={20} bold size={14}>
        Heap
      </Text>
      <Text x={30} y={48} anchor="start" size={12} muted>
        before v.push(5)
      </Text>
      <Box x={30} y={62} w={212} h={118} tone="plain" dashed label="v: Vec<i32>" mono align="top" />
      <Field x={40} y={92} name="ptr" value="•" />
      <Field x={40} y={120} name="len" value="4" />
      <Field x={40} y={148} name="capacity" value="4" />
      <Arrow
        points={[
          [206, 106],
          [374, 106],
        ]}
        tone="strong"
      />
      <Slots x={376} y={88} values={["1", "2", "3", "4"]} />
      <Text x={468} y={142} size={12} muted>
        full: no room for a fifth
      </Text>
      <Arrow
        points={[
          [468, 156],
          [468, 250],
        ]}
        label="copied to a block twice the size; the old block is freed"
        labelAt={[640, 203]}
      />
      <Text x={30} y={232} anchor="start" size={12} muted>
        after v.push(5)
      </Text>
      <Box x={30} y={246} w={212} h={118} tone="plain" dashed label="v: Vec<i32>" mono align="top" />
      <Field x={40} y={276} name="ptr" value="•" />
      <Field x={40} y={304} name="len" value="5" />
      <Field x={40} y={332} name="capacity" value="8" />
      <Arrow
        points={[
          [206, 290],
          [374, 290],
        ]}
        tone="strong"
      />
      <Slots x={376} y={272} values={["1", "2", "3", "4", "5"]} spare={3} />
      <Text x={560} y={326} size={12} muted>
        a new block: 5 in use, room for 3 more
      </Text>
      <Text x={420} y={384} size={12} muted>
        When the memory after the old block is free, the allocator can grow it in place instead, and nothing moves.
      </Text>
    </Figure>
  )
}

/** one char of the string in Utf8Bytes: the char over its bytes, its bytes with their indexes, and the bit pattern of its length */
function CharBytes({ x, ch, code, bytes, pattern, cell = 60 }: { x: number; ch: string; code: string; bytes: number[]; pattern: string; cell?: number }) {
  const w = bytes.length * cell
  return (
    <g>
      <Box x={x} y={52} w={w} h={44} tone="strong" label={ch} sub={code} mono />
      {bytes.map((b, i) => (
        <g key={`${i}${b}`}>
          <Box x={x + i * cell} y={128} w={cell} h={40} r={0} tone={i === 0 ? "accent" : "muted"} label={String(b)} mono />
        </g>
      ))}
      <Text x={x + w / 2} y={186} mono size={11} muted>
        {pattern}
      </Text>
    </g>
  )
}

/** "aé€🦀" as four chars over its ten UTF-8 bytes: one to four bytes per char, the first byte saying how many */
export function Utf8Bytes({ caption }: { caption?: string }) {
  const cell = 60
  const x0 = 80
  return (
    <Figure
      viewBox="0 0 760 290"
      label="The string aé€🦀 is four chars in ten bytes. a, U+0061, is one byte, 97, of the form 0xxxxxxx. é, U+00E9, is two bytes, 195 and 169: 110xxxxx then 10xxxxxx. €, U+20AC, is three bytes, 226, 130 and 172: 1110xxxx then two of 10xxxxxx. The crab emoji, U+1F980, is four bytes, 240, 159, 166 and 128: 11110xxx then three of 10xxxxxx. Byte indexes run from 0 to 9. The char boundaries are at 0, 1, 3, 6 and 10, and a string slice can only start or end there. len() is 10; chars().count() is 4."
      caption={caption}
    >
      <Text x={20} y={74} anchor="start" size={12} muted>
        chars
      </Text>
      <Text x={20} y={148} anchor="start" size={12} muted>
        bytes
      </Text>
      {Array.from({ length: 10 }, (_, i) => (
        <Text key={`index${i}`} x={x0 + i * cell + cell / 2} y={116} mono size={11} muted>
          {i}
        </Text>
      ))}
      <CharBytes x={x0} ch="a" code="U+0061" bytes={[97]} pattern="0xxxxxxx" />
      <CharBytes x={x0 + cell} ch="é" code="U+00E9" bytes={[195, 169]} pattern="110xxxxx 10xxxxxx" />
      <CharBytes x={x0 + 3 * cell} ch="€" code="U+20AC" bytes={[226, 130, 172]} pattern="1110xxxx + 2 × 10xxxxxx" />
      <CharBytes x={x0 + 6 * cell} ch="🦀" code="U+1F980" bytes={[240, 159, 166, 128]} pattern="11110xxx + 3 × 10xxxxxx" />
      {[0, 1, 3, 6, 10].map((b) => (
        <path key={`boundary${b}`} d={`M${x0 + b * cell},44 L${x0 + b * cell},176`} className="fill-none stroke-foreground stroke-[2]" />
      ))}
      <Text x={380} y={226} size={12} muted>
        Char boundaries at 0, 1, 3, 6 and 10: a slice can only start or end there.
      </Text>
      <Text x={380} y={250} size={12} muted>
        The first byte of a char says how many bytes it has; the rest start with 10.
      </Text>
      <Text x={380} y={274} size={12} mono muted>
        len() is 10, chars().count() is 4
      </Text>
    </Figure>
  )
}

/** one key on its way into HashBuckets: the key, its hash and the bucket the hash's low bits pick */
function KeyHash({ y, name, hash, bits }: { y: number; name: string; hash: string; bits: string }) {
  return (
    <g>
      <Box x={20} y={y} w={110} h={44} tone="strong" label={name} mono />
      <Arrow
        points={[
          [130, y + 22],
          [178, y + 22],
        ]}
        label="hash"
        labelAt={[154, y + 12]}
      />
      <Box x={180} y={y} w={190} h={44} tone="plain" label={hash} sub={bits} mono />
    </g>
  )
}

/** a HashMap with 8 buckets taking three keys: each key's hash picks a bucket, and a taken bucket sends the key on to a free one */
export function HashBuckets({ caption }: { caption?: string }) {
  const top = 40
  const cell = 40
  const filled: Record<number, string> = { 2: "Yellow: 50", 5: "Blue: 10", 6: "Red: 30" }
  return (
    <Figure
      viewBox="0 0 840 420"
      label="Three keys go into a HashMap with 8 buckets, numbered 0 to 7. Yellow hashes to a number ending in hex 3a, whose low 3 bits are 010, so it goes into bucket 2. Blue hashes to a number ending in c5, low bits 101, bucket 5. Red hashes to a number ending in 4d, low bits 101 as well, so bucket 5 is taken, and the map probes on to bucket 6, which is free. The other five buckets are empty. With 8 buckets the map holds at most 7 keys; the 8th moves every key into 16 buckets. The hashes are made up: real ones change from run to run."
      caption={caption}
    >
      <Text x={20} y={20} anchor="start" bold size={14}>
        Keys
      </Text>
      <Text x={620} y={20} bold size={14}>
        8 buckets
      </Text>
      <KeyHash y={78} name={'"Yellow"'} hash="0x…913a" bits="low 3 bits 010 → 2" />
      <KeyHash y={168} name={'"Blue"'} hash="0x…a2c5" bits="low 3 bits 101 → 5" />
      <KeyHash y={258} name={'"Red"'} hash="0x…7f4d" bits="low 3 bits 101 → 5" />
      {Array.from({ length: 8 }, (_, i) => (
        <g key={`bucket${i}`}>
          <Text x={536} y={top + i * cell + 25} mono size={12} muted>
            {i}
          </Text>
          <Box x={556} y={top + i * cell} w={150} h={cell} r={0} tone={filled[i] ? "accent" : "muted"} dashed={!filled[i]} label={filled[i] ?? ""} mono />
        </g>
      ))}
      <Arrow
        points={[
          [370, 100],
          [554, top + 2 * cell + 20],
        ]}
        tone="strong"
      />
      <Arrow
        points={[
          [370, 190],
          [554, top + 5 * cell + 20],
        ]}
        tone="strong"
      />
      <Arrow
        points={[
          [370, 280],
          [554, top + 6 * cell + 20],
        ]}
        tone="strong"
        label="5 is taken: on to 6"
        labelAt={[462, 270]}
      />
      <Text x={20} y={374} anchor="start" size={12} muted>
        len 3, capacity 7: 8 buckets hold at most 7 keys, and the 8th moves every key into 16 buckets.
      </Text>
      <Text x={20} y={398} anchor="start" size={12} muted>
        The hashes are made up: each map seeds its hasher at random, so real ones change from run to run.
      </Text>
    </Figure>
  )
}
