import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** four words of a vtable, one cell each, with each word's offset to its right */
function Vtable({ y, type }: { y: number; type: string }) {
  const entries = [`→ drop_glue::<${type}>`, "size: 0x20 (32)", "align: 0x8 (8)", `→ <${type} as Draw>::draw`]
  return (
    <g>
      <Text x={680} y={y - 8} anchor="start" muted size={12}>
        {`${type}'s vtable`}
      </Text>
      {entries.map((entry, i) => (
        <g key={entry}>
          <Box x={680} y={y + i * 30} w={270} h={30} r={2} tone={i === 3 ? "accent" : "plain"} label={entry} mono />
          <Text x={958} y={y + i * 30 + 19} anchor="start" mono muted size={12}>
            {`+${i * 8}`}
          </Text>
        </g>
      ))}
    </g>
  )
}

/** a Box<dyn Draw>: its two words, and the place it has in the Vec */
function FatPointer({ y, index }: { y: number; index: number }) {
  return (
    <g>
      <Text x={360} y={y - 8} anchor="start" mono muted size={12}>
        {`components[${index}]`}
      </Text>
      <Box x={360} y={y} w={90} h={40} r={4} tone="accent" label="pointer" mono />
      <Box x={450} y={y} w={90} h={40} r={4} tone="accent" label="vtable" mono />
    </g>
  )
}

/** the lesson's Screen with a SelectBox and two Buttons: three fat pointers, the values they point at, and the two vtables, one per type */
export function TraitObjectLayout({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 1000 480"
      label="The lesson's Screen, holding a SelectBox and two Buttons in components, a Vec of Box<dyn Draw>. In the middle, the Vec's three elements, each two words: a pointer and a vtable pointer. On the left, the values the pointers point at, each in its own heap allocation: a SelectBox of 32 bytes, a Button labelled OK of 32 bytes and a Button labelled Cancel of 32 bytes. On the right, two vtables in the executable's .data.rel.ro section, one per type, each four words: at +0 a pointer to the type's drop glue, at +8 the size 0x20, at +16 the alignment 0x8, at +24 a pointer to the type's draw method. The first element's vtable pointer goes to SelectBox's vtable; the second and third elements both go to Button's vtable. A call to draw loads the word at +24 and calls it."
      caption={caption}
    >
      <Text x={135} y={24} bold size={14}>
        The values
      </Text>
      <Text x={135} y={42} muted size={12}>
        each Box's own heap allocation
      </Text>
      <Text x={450} y={24} bold size={14}>
        components
      </Text>
      <Text x={450} y={42} mono muted size={12}>
        Vec&lt;Box&lt;dyn Draw&gt;&gt;
      </Text>
      <Text x={815} y={24} bold size={14}>
        The vtables
      </Text>
      <Text x={815} y={42} muted size={12}>
        in the executable, .data.rel.ro
      </Text>
      <Box x={20} y={76} w={230} h={64} tone="plain" label="SelectBox (32 bytes)" sub="75 × 10, Yes | Maybe | No" />
      <Box x={20} y={166} w={230} h={64} tone="plain" label="Button (32 bytes)" sub="50 × 10, OK" />
      <Box x={20} y={256} w={230} h={64} tone="plain" label="Button (32 bytes)" sub="50 × 10, Cancel" />
      <FatPointer y={88} index={0} />
      <FatPointer y={178} index={1} />
      <FatPointer y={268} index={2} />
      <Vtable y={74} type="SelectBox" />
      <Vtable y={244} type="Button" />
      {[108, 198, 288].map((y) => (
        <Arrow
          key={y}
          points={[
            [360, y],
            [252, y],
          ]}
          tone="strong"
        />
      ))}
      <Arrow
        points={[
          [540, 108],
          [600, 108],
          [600, 89],
          [678, 89],
        ]}
        tone="strong"
      />
      <Arrow
        points={[
          [540, 198],
          [600, 198],
          [600, 252],
          [678, 252],
        ]}
        tone="strong"
      />
      <Arrow
        points={[
          [540, 288],
          [600, 288],
          [600, 266],
          [678, 266],
        ]}
        tone="strong"
      />
      <Text x={30} y={410} anchor="start" muted>
        A Box&lt;dyn Draw&gt; is two words: a pointer to the value, and a pointer to the vtable of the value's type.
      </Text>
      <Text x={30} y={434} anchor="start" muted>
        One vtable per type, made at compile time: both Buttons point at the same one.
      </Text>
      <Text x={30} y={458} anchor="start" muted>
        component.draw() loads the word at +24 (ldr x8, [x8, #24]) and calls it (blr x8).
      </Text>
    </Figure>
  )
}
