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

/** one place a pattern can appear in PatternPlaces: the construct's name and a line of code */
function Place({ x, y, name, code }: { x: number; y: number; name: string; code: string }) {
  return <Box x={x} y={y} w={380} h={50} tone="plain" label={name} sub={code} mono />
}

/** the eight places a pattern appears, split by whether a pattern there may fail to match */
export function PatternPlaces({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 840 400"
      label="Two columns. Left, irrefutable only, where the pattern must fit every value: let, as in let (x, y) = point; function parameters, as in fn f(&(x, y): &(i32, i32)); closure parameters, as in |(a, b)| a + b; and for loops, as in for (i, v) in v.iter().enumerate(). A refutable pattern there is error E0005. Right, refutable allowed, where a pattern that does not fit sends the value elsewhere: match arms, as in Some(x) => … followed by None => …; if let Some(x) = v; while let Some(x) = stack.pop(); and let Some(x) = v else { return }. An irrefutable pattern in if let, while let or let else draws a warning."
      caption={caption}
    >
      <Text x={220} y={22} bold size={14}>
        irrefutable only
      </Text>
      <Text x={220} y={42} size={12} muted>
        the pattern must fit every value
      </Text>
      <Text x={620} y={22} bold size={14}>
        refutable allowed
      </Text>
      <Text x={620} y={42} size={12} muted>
        a value that does not fit goes elsewhere
      </Text>
      <Place x={30} y={60} name="let" code="let (x, y) = point;" />
      <Place x={30} y={124} name="function parameters" code="fn f(&(x, y): &(i32, i32))" />
      <Place x={30} y={188} name="closure parameters" code="|(a, b)| a + b" />
      <Place x={30} y={252} name="for loops" code="for (i, v) in v.iter().enumerate()" />
      <Place x={430} y={60} name="match arms" code="Some(x) => …,  None => …" />
      <Place x={430} y={124} name="if let" code="if let Some(x) = v { … }" />
      <Place x={430} y={188} name="while let" code="while let Some(x) = stack.pop()" />
      <Place x={430} y={252} name="let … else" code="let Some(x) = v else { return };" />
      <Box x={30} y={326} w={380} h={44} tone="danger" label="refutable pattern here: error E0005" />
      <Box x={430} y={326} w={380} h={44} tone="muted" dashed label="irrefutable in if let, while let, let … else: a warning" />
    </Figure>
  )
}
