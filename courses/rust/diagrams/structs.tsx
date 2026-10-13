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
