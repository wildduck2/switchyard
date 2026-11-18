---
id: the-satisfies-operator
title: "The satisfies operator"
summary: "The `satisfies` operator checks that a value conforms to a type without changing the type the compiler infers for it. You get the check an annotation gives and keep the narrow, per-property type of the literal. This lesson shows the problem it solves, where an annotation widens every property to the declared type, and how `satisfies` validates against the same type while each property keeps its inferred type. It confirms that `satisfies` still catches a wrong value and a misspelled key, and compares it with a plain annotation and `as const`."
minutes: 24
objectives:
  - "Check a value against a type with `satisfies` while keeping its inferred type"
  - "See how a plain annotation widens a property and loses precision"
  - "Confirm `satisfies` still reports a wrong value and an unknown key"
  - "Combine `satisfies` with `as const` when you want both effects"
  - "Choose between an annotation, `satisfies` and `as const`"
sources:
  - title: "TypeScript 4.9 release notes: the satisfies operator"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-4-9.html#the-satisfies-operator
  - title: "TypeScript Handbook: Type inference"
    url: https://www.typescriptlang.org/docs/handbook/type-inference.html
  - title: "TypeScript Handbook: Object types"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html
resources:
  - title: "TypeScript 4.9 release notes"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-4-9.html
    kind: reference
    note: "The release that introduced `satisfies`, with the palette example this lesson follows. It is the reference for how the operator behaves."
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: docs
    note: "Background on how an annotation and inference each assign a type, the two behaviours `satisfies` sits between."
---

## The precision an annotation costs you

An annotation does two jobs at once. It checks a value against a type, and it sets the value's type to that annotation. The second job can cost you. Suppose a config maps names to colours, where a colour is a hex string or an RGB tuple:

```console runnable
$ mkdir -p ~/lab/enums-and-const/satisfies

$ cd ~/lab/enums-and-const/satisfies

$ cat > annotated.ts <<'EOF'
type RGB = [number, number, number]
type Color = string | RGB

const palette: Record<string, Color> = {
  red: [255, 0, 0],
  green: "#00ff00",
  blue: [0, 0, 255],
}

console.log(palette.green.toUpperCase())
EOF

$ tsc --noEmit annotated.ts
annotated.ts(10,27): error TS2339: Property 'toUpperCase' does not exist on type 'Color'.
  Property 'toUpperCase' does not exist on type 'RGB'.
```

The annotation `Record<string, Color>` checked the object, but it also gave every property the type `Color`, the union `string | RGB`. So `palette.green`, which you can see is a string, is typed `Color`. `.toUpperCase()` fails with `TS2339`, because a `Color` might be an `RGB` tuple, which has no `toUpperCase`. The annotation validated the shape and threw away which property held which kind of value.

## satisfies keeps the inferred type

`satisfies` does the first job without the second. It checks the value against the type and then leaves the value with the type the compiler inferred from the literal, so each property keeps its own precise type. Type-check the same object with `satisfies`, then run it:

```console runnable
$ cat > palette.ts <<'EOF'
type RGB = [number, number, number]
type Color = string | RGB

const palette = {
  red: [255, 0, 0],
  green: "#00ff00",
  blue: [0, 0, 255],
} satisfies Record<string, Color>

console.log(palette.green.toUpperCase())
console.log(palette.red[0])
EOF

$ tsc --noEmit palette.ts

$ node palette.ts
#00FF00
255
```

`tsc` prints nothing, so both lines type-check, and `node` runs them. `palette.green` kept its inferred type `string`, so `.toUpperCase()` is allowed and prints `#00FF00`. `palette.red` is typed `[number, number, number]`. `satisfies` lets the target type guide inference, so the array was inferred as the `RGB` tuple instead of `number[]`. Indexing it gives a `number`, which prints `255`. The check still ran and confirmed that every value is a valid `Color`, but it did not overwrite the per-property types the way the annotation did. You got the check and kept the precision.

```quiz
id: sat-keeps-type
question: "After `const p = { g: \"#0f0\" } satisfies Record<string, string | number[]>`, what is the type of `p.g`?"
options:
  - text: "`string`, because `satisfies` checks against the type but leaves the inferred property type"
    correct: true
  - "`string | number[]`, because the property takes the declared value type"
  - "`\"#0f0\"`, because `satisfies` keeps the literal type"
  - "`unknown`, because `satisfies` hides the inferred type"
explain: "`satisfies` validates the value against the type without changing it, so the property keeps its inferred type `string`. An annotation would set `p.g` to `string | number[]`."
```

## It still validates

`satisfies` does not skip the check. It only declines to rewrite the type, and the check itself is as strict as an annotation's. A value of the wrong type is still an error:

```console runnable
$ cat > typo.ts <<'EOF'
type Color = string | [number, number, number]

const palette = {
  red: [255, 0, 0],
  green: "#00ff00",
  blue: true,
} satisfies Record<string, Color>
EOF

$ tsc --noEmit typo.ts
typo.ts(6,3): error TS2322: Type 'boolean' is not assignable to type 'Color'.
```

`blue: true` fails with `TS2322`, because `true` is not a `Color`. An unknown key is caught too, as it would be under an annotation:

```console runnable
$ cat > config.ts <<'EOF'
type Config = {
  host: string
  port: number
}

const good = {
  host: "localhost",
  port: 8080,
} satisfies Config

const bad = {
  host: "localhost",
  prot: 8080,
} satisfies Config

console.log(good.host)
EOF

$ tsc --noEmit config.ts
config.ts(13,3): error TS2353: Object literal may only specify known properties, and 'prot' does not exist in type 'Config'.
```

`prot` is a typo for `port`, and `satisfies Config` catches it with `TS2353`. You get the full check, covering wrong values, missing keys and misspelled keys, and still keep the narrow inferred types.

```quiz
id: sat-still-checks
question: "Does `const x = { bad: true } satisfies Record<string, string>` compile?"
options:
  - text: "No, because `satisfies` still checks and `true` does not match `string`"
    correct: true
  - "Yes, because `satisfies` only annotates and does not check"
  - "Yes, because a `Record` accepts any value type for keys it does not list"
  - "No, because `satisfies` cannot be used on object literals"
explain: "`satisfies` runs the same check an annotation does and only leaves the inferred type alone. A value that breaks the type is reported as it would be with an annotation."
```

## Annotation, satisfies or as const

Three tools touch a literal's type, and they do different things:

- An annotation, `const x: T = ...`, checks the value and sets its type to `T`. Use it when you want the value seen as the general type `T`, such as a variable you will reassign or a public type you want to keep stable.
- `satisfies`, as in `const x = ... satisfies T`, checks the value against `T` and keeps the inferred type. Use it for a config or lookup object that must match a contract while each property keeps its precise type.
- `as const`, as in `const x = ... as const`, checks nothing against a `T`. It narrows the inferred type to the deeply readonly literal form. Use it to turn constants into literal types, as the as const objects lesson showed.

The two compose. Writing `{ ... } as const satisfies Record<string, Color>` keeps the literal types from `as const`, such as `"#00ff00"` and `[255, 0, 0]`, and checks them against the contract with `satisfies`. Neither one widens the values.

```mistakes
- **Using an annotation where you want precision.** `const x: Record<string, Color> = {...}` widens every property to `Color`. Use `satisfies` to validate and keep each property's own type.
- **Thinking `satisfies` skips the check.** It validates as strictly as an annotation, catching wrong values and unknown keys. It only declines to change the type.
- **Expecting `satisfies` to make values readonly.** It adds no `readonly`, and a string such as `"#00ff00"` is still inferred as `string`. For literal types and `readonly`, combine it with `as const`.
- **Writing `satisfies` on a variable you reassign.** It types the variable by inference, so a later assignment must fit the narrow inferred type. For a `let` that will hold different values of a known type, an annotation is usually what you want.
```

## Practice

```task
id: sat-keep-precision
title: Validate a palette without widening it
goal: |
  Work in `~/lab/enums-and-const/satisfies`. Write `theme.ts` with `type Value = string | number`, then a `const theme = { name: "dark", weight: 600 } satisfies Record<string, Value>`. Print `theme.name.toUpperCase()` and `theme.weight + 1`.

  Because `satisfies` keeps `name` as `string` and `weight` as `number`, both lines type-check. The output must be exactly:

  ```
  DARK
  601
  ```
setup: |
  mkdir -p /home/learner/lab/enums-and-const/satisfies
hints:
  - 'Use `satisfies Record<string, Value>`, not an annotation.'
  - '`theme.name` stays `string`, so `.toUpperCase()` is allowed.'
  - '`theme.weight` stays `number`, so `+ 1` is allowed.'
checks:
  - name: The narrow types survive and both lines run
    run: cd /home/learner/lab/enums-and-const/satisfies && node theme.ts
    expect: |
      DARK
      601
solution: |
  cd ~/lab/enums-and-const/satisfies
  cat > theme.ts <<'EOF'
  type Value = string | number
  const theme = {
    name: "dark",
    weight: 600,
  } satisfies Record<string, Value>
  console.log(theme.name.toUpperCase())
  console.log(theme.weight + 1)
  EOF
  node theme.ts
```

```task
id: sat-catches-key
title: Let satisfies catch a bad key
goal: |
  Still in `~/lab/enums-and-const/satisfies`, write `route.ts` with `type Route = { path: string; method: string }` and a `const r = { path: "/", methdo: "GET" } satisfies Route`. Note the misspelled `methdo`. Type-check it and confirm the compiler rejects the unknown key, reporting that `methdo` does not exist in type `Route`.
setup: |
  mkdir -p /home/learner/lab/enums-and-const/satisfies
hints:
  - '`satisfies` validates against `Route`, so an unknown key is rejected.'
  - 'The misspelled `methdo` is not a key of `Route`.'
  - "Run `tsc --noEmit route.ts 2>&1`. The message names `methdo` and asks whether you meant `method`."
checks:
  - name: satisfies rejects the misspelled key
    run: cd /home/learner/lab/enums-and-const/satisfies && tsc --noEmit route.ts 2>&1 | grep -q "does not exist in type 'Route'" && echo caught
    expect: caught
solution: |
  cd ~/lab/enums-and-const/satisfies
  cat > route.ts <<'EOF'
  type Route = {
    path: string
    method: string
  }
  const r = {
    path: "/",
    methdo: "GET",
  } satisfies Route
  EOF
  tsc --noEmit route.ts
```
