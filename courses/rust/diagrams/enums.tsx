import { Box, Figure, Text } from "@switchyard/diagrams"

/** one 12-byte Shape in EnumLayout: the tag slot, then two 4-byte f32 slots, unused ones dashed */
function ShapeRow({ y, value, tag, first, second }: { y: number; value: string; tag: string; first?: string; second?: string }) {
  return (
    <g>
      <Text x={30} y={y + 27} mono size={13} anchor="start">
        {value}
      </Text>
      <Box x={380} y={y} w={140} h={44} r={0} tone="accent" label={tag} mono />
      <Box x={520} y={y} w={140} h={44} r={0} tone={first ? "plain" : "muted"} dashed={!first} label={first ?? "unused"} mono />
      <Box x={660} y={y} w={140} h={44} r={0} tone={second ? "plain" : "muted"} dashed={!second} label={second ?? "unused"} mono />
    </g>
  )
}

/** the three variants of Shape as 12-byte blocks: a tag first, then the variant's f32 fields */
export function EnumLayout({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 840 300"
      label="Three Shape values, each one 12-byte block. Bytes 0 to 3 hold the tag, the discriminant that says which variant this is, with padding. Bytes 4 to 7 and 8 to 11 hold f32 fields. Shape::Point has tag 0 and leaves both f32 slots unused. Shape::Circle with r 1.0 has tag 1, r in bytes 4 to 7, and bytes 8 to 11 unused. Shape::Rect with w 1.0 and h 2.0 has tag 2, w in bytes 4 to 7 and h in bytes 8 to 11. Every Shape is 12 bytes, room for the largest variant plus the tag, whichever variant it holds."
      caption={caption}
    >
      <Text x={420} y={20} bold size={14}>
        size_of::&lt;Shape&gt;() is 12 whichever variant a Shape holds
      </Text>
      <Text x={450} y={54} mono size={12}>
        tag
      </Text>
      <Text x={590} y={54} mono size={12}>
        f32
      </Text>
      <Text x={730} y={54} mono size={12}>
        f32
      </Text>
      <ShapeRow y={66} value="Shape::Point" tag="0" />
      <ShapeRow y={122} value="Shape::Circle { r: 1.0 }" tag="1" first="r 1.0" />
      <ShapeRow y={178} value="Shape::Rect { w: 1.0, h: 2.0 }" tag="2" first="w 1.0" second="h 2.0" />
      {[
        [380, "0"],
        [520, "4"],
        [660, "8"],
        [800, "12"],
      ].map(([x, n]) => (
        <Text key={n} x={x as number} y={240} mono size={11} muted>
          {n}
        </Text>
      ))}
      <Text x={420} y={278} size={12} muted>
        the tag is the discriminant; rustc chooses its size and place, since the default layout is unspecified
      </Text>
    </Figure>
  )
}
