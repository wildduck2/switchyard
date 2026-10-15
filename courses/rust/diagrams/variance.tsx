import { Box, Figure, Text } from "@switchyard/diagrams"

/** a cell of VarianceTable: how the type varies in one of its parameters, or that it has no such parameter */
type Variance = "covariant" | "invariant" | "contravariant" | null

const TONES = { covariant: "success", invariant: "warning", contravariant: "accent" } as const

/** the variance of the standard types in their lifetime and their type parameter, after the Reference's table */
const ROWS: [string, Variance, Variance][] = [
  ["&'a T", "covariant", "covariant"],
  ["&'a mut T", "covariant", "invariant"],
  ["Box<T>, Vec<T>, [T; n]", null, "covariant"],
  ["*const T", null, "covariant"],
  ["*mut T", null, "invariant"],
  ["Cell<T>, RefCell<T>, UnsafeCell<T>", null, "invariant"],
  ["fn() -> T", null, "covariant"],
  ["fn(T)", null, "contravariant"],
  ["PhantomData<T>", null, "covariant"],
  ["dyn Trait<T> + 'a", "covariant", "invariant"],
]

/** the variance table: each standard type's variance in 'a and in T, coloured by kind */
export function VarianceTable({ caption }: { caption?: string }) {
  const top = 56
  const row = 44
  return (
    <Figure
      viewBox={`0 0 860 ${top + ROWS.length * row + 52}`}
      label="A table of types and their variance in a lifetime 'a and a type parameter T. A shared reference, &'a T, is covariant in both. &'a mut T is covariant in 'a and invariant in T. Box, Vec and arrays are covariant in T, and so is *const T; *mut T is invariant. Cell, RefCell and UnsafeCell, the types that can be changed through a shared reference, are invariant in T. A function pointer is covariant in what it returns and contravariant in what it takes. PhantomData<T> is covariant in T. A trait object dyn Trait<T> + 'a is covariant in 'a and invariant in T. Covariant lets a longer lifetime stand in for a shorter one; invariant allows no substitution; contravariant goes the other way."
      caption={caption}
    >
      <Text x={20} y={30} bold size={14} anchor="start">
        type
      </Text>
      <Text x={580} y={30} bold size={14}>
        in &apos;a
      </Text>
      <Text x={760} y={30} bold size={14}>
        in T
      </Text>
      {ROWS.map(([type, lifetime, param], i) => {
        const y = top + i * row
        return (
          <g key={type}>
            <Box x={10} y={y} w={470} h={row - 8} r={4} tone="plain" label={type} mono />
            {[lifetime, param].map((v, j) => (
              <Box key={j} x={500 + j * 180} y={y} w={160} h={row - 8} r={4} tone={v ? TONES[v] : "muted"} dashed={!v} label={v ?? "—"} />
            ))}
          </g>
        )
      })}
      <Text x={430} y={top + ROWS.length * row + 28} size={12} muted>
        covariant: a longer lifetime may stand in for a shorter one; invariant: only the same; contravariant: the other way round
      </Text>
    </Figure>
  )
}
