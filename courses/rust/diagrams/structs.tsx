import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

import { Bytes } from "./ownership"

/** the 64 bytes of a User as the compiler lays them out, and the heap buffers its two Strings point to */
export function StructLayout({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 840 300"
      label="A User is one 64-byte block on the stack. From offset 0, username: String takes 24 bytes, its ptr, len 15 and cap 15. From 24, email: String takes 24 bytes, ptr, len 19 and cap 19. From 48, sign_in_count: u64 takes 8 bytes and holds 1. At 56, active: bool takes 1 byte. The last 7 bytes, 57 to 63, are padding. The two pointers lead to heap buffers holding someusername123 and someone@example.com."
      caption={caption}
    >
      <Text x={420} y={20} bold size={14}>
        user1: User, 64 bytes on the stack
      </Text>
      <Text x={180} y={54} mono size={12}>
        username: String
      </Text>
      <Text x={468} y={54} mono size={12}>
        email: String
      </Text>
      <Text x={660} y={54} mono size={12}>
        sign_in_count
      </Text>
      <Text x={712} y={54} mono size={12} anchor="start">
        active
      </Text>
      <Box x={36} y={66} w={96} h={44} r={0} tone="muted" label="ptr •" mono />
      <Box x={132} y={66} w={96} h={44} r={0} tone="muted" label="len 15" mono />
      <Box x={228} y={66} w={96} h={44} r={0} tone="muted" label="cap 15" mono />
      <Box x={324} y={66} w={96} h={44} r={0} tone="muted" label="ptr •" mono />
      <Box x={420} y={66} w={96} h={44} r={0} tone="muted" label="len 19" mono />
      <Box x={516} y={66} w={96} h={44} r={0} tone="muted" label="cap 19" mono />
      <Box x={612} y={66} w={96} h={44} r={0} tone="plain" label="1" mono />
      <Box x={708} y={66} w={12} h={44} r={0} tone="accent" />
      <Box x={720} y={66} w={84} h={44} r={0} tone="plain" dashed label="padding" />
      {[
        [36, "0"],
        [324, "24"],
        [612, "48"],
        [708, "56"],
        [804, "64"],
      ].map(([x, n]) => (
        <Text key={n} x={x as number} y={124} mono size={11} muted>
          {n}
        </Text>
      ))}
      <Text x={36} y={176} bold size={14} anchor="start">
        Heap
      </Text>
      <Arrow
        points={[
          [100, 98],
          [100, 190],
          [46, 190],
          [46, 200],
        ]}
        tone="strong"
      />
      <Arrow
        points={[
          [388, 98],
          [388, 190],
          [410, 190],
          [410, 200],
        ]}
        tone="strong"
      />
      <Bytes x={36} y={220} text="someusername123" cell={20} />
      <Bytes x={400} y={220} text="someone@example.com" cell={20} />
      <Text x={420} y={286} size={12} muted>
        57 bytes of fields, padded to 64 so that every User starts on a multiple of 8
      </Text>
    </Figure>
  )
}

/** one row of MethodReceivers: the caller's binding, what the call passes, the method's receiver and what that allows */
function Receiver({
  y,
  binding,
  call,
  passes,
  signature,
  self,
  does,
  after,
  moved,
}: {
  y: number
  binding: string
  call: string
  passes: string
  signature: string
  self: string
  does: string
  after: string
  moved?: boolean
}) {
  return (
    <g>
      <Box x={30} y={y} w={170} h={60} tone={moved ? "muted" : "plain"} dashed={moved} label={binding} sub={call} mono />
      <Arrow
        points={[
          [200, y + 30],
          [326, y + 30],
        ]}
        label={passes}
        tone={moved ? "danger" : "strong"}
      />
      <Box x={328} y={y} w={232} h={60} tone="accent" label={signature} sub={self} mono />
      <Text x={584} y={y + 20} anchor="start" size={13}>
        {does}
      </Text>
      <Text x={584} y={y + 42} anchor="start" size={12} muted>
        {after}
      </Text>
    </g>
  )
}

/** the three receivers: &self borrows, &mut self borrows mutably, self takes ownership */
export function MethodReceivers({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 840 290"
      label="Three rows, one per receiver. First, let rect and the call rect.area(): the call passes &rect to fn area(&self), where self is a &Rectangle; the method reads the fields and rect is usable afterwards. Second, let mut rect and rect.scale(2): the call passes &mut rect to fn scale(&mut self, factor), where self is a &mut Rectangle; the method may change the fields, rect must be mut and is usable afterwards. Third, let rect and rect.into_square(): the call moves rect into fn into_square(self), where self is a Rectangle; the method owns it and drops or returns it, and rect cannot be used afterwards."
      caption={caption}
    >
      <Text x={115} y={20} bold size={13}>
        caller
      </Text>
      <Text x={444} y={20} bold size={13}>
        method
      </Text>
      <Receiver
        y={40}
        binding="let rect"
        call="rect.area()"
        passes="&rect"
        signature="fn area(&self)"
        self="self: &Rectangle"
        does="reads the fields"
        after="rect is usable after the call"
      />
      <Receiver
        y={124}
        binding="let mut rect"
        call="rect.scale(2)"
        passes="&mut rect"
        signature="fn scale(&mut self, …)"
        self="self: &mut Rectangle"
        does="may change the fields"
        after="rect must be mut; usable after"
      />
      <Receiver
        y={208}
        binding="let rect"
        call="rect.into_square()"
        passes="rect, moved"
        signature="fn into_square(self)"
        self="self: Rectangle"
        does="owns it: drops it or returns it"
        after="rect cannot be used after the call"
        moved
      />
    </Figure>
  )
}
