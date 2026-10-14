import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** each call of largest, with the type it fills in for T, and the copy of largest compiled for that type */
const COPIES = [
  { x: 20, call: "largest(&number_list)", ty: "i32" },
  { x: 300, call: "largest(&char_list)", ty: "char" },
  { x: 580, call: "largest(&float_list)", ty: "f64" },
]

/** one generic function, called with three types, compiled into three functions: monomorphization */
export function Monomorphization({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 860 430"
      label="At the top, the source has one generic function, fn largest<T: PartialOrd>(list: &[T]) -> &T, which the compiler checks once, against its bound. Below it are its three calls in main: largest(&number_list) with T = i32, largest(&char_list) with T = char, and largest(&float_list) with T = f64. At the bottom, the compiled binary has a function for each call's type, as nm lists them: largest::largest::<i32>, which takes &[i32] and returns &i32, largest::largest::<char>, and largest::largest::<f64>. No generic function is left in the binary."
      caption={caption}
    >
      <Text x={20} y={14} anchor="start" muted>
        the source
      </Text>
      <Box
        x={180}
        y={28}
        w={500}
        h={58}
        tone="accent"
        label="fn largest<T: PartialOrd>(list: &[T]) -> &T"
        sub="one generic function, checked once against its bound"
        mono
      />
      {COPIES.map(({ x, call, ty }) => (
        <g key={ty}>
          <Arrow
            points={[
              [430, 86],
              [430, 112],
              [x + 130, 112],
              [x + 130, 150],
            ]}
          />
          <Box x={x} y={150} w={260} h={58} label={call} sub={`a call in main: T = ${ty}`} mono />
          <Arrow
            points={[
              [x + 130, 208],
              [x + 130, 300],
            ]}
            tone="strong"
            label={`T = ${ty}`}
            labelAt={[x + 130, 254]}
          />
          <Box x={x} y={300} w={260} h={58} tone="success" label={`largest::largest::<${ty}>`} sub={`fn(&[${ty}]) -> &${ty}`} mono />
        </g>
      ))}
      <Text x={20} y={286} anchor="start" muted>
        the binary, as nm -C lists it
      </Text>
      <Text x={430} y={396} muted>
        one copy for each type it was used with, as if each were written by hand; no generic code is left to run
      </Text>
    </Figure>
  )
}
