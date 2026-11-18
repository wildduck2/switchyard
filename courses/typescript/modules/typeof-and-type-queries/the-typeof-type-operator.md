---
id: the-typeof-type-operator
title: "The typeof type operator"
summary: "In a type position, `typeof value` asks the compiler for the type it already inferred for a value. `typeof config` is whatever type `config` has, so you do not write the shape twice. This is the type-level `typeof`, a different operator from the runtime `typeof` that returns a string. This lesson applies it to a `const`, reads the type it gives back in a declaration file, shows that it follows a variable's widening the same way the declaration does and narrows it to a single property with `typeof value.member`."
minutes: 24
objectives:
  - "Turn a value into its type with the type-level `typeof`"
  - "Read the type `typeof` produces, through a deliberate error and in a declaration file"
  - "Explain that `typeof` returns the variable's declared type, including any widening"
  - "Query a single property's type with `typeof value.member`"
  - "Know that the type operator needs a value, not a type, as its operand"
sources:
  - title: "TypeScript Handbook: The typeof type operator"
    url: https://www.typescriptlang.org/docs/handbook/2/typeof-types.html
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
resources:
  - title: "MDN: typeof operator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/typeof
    kind: docs
    note: "The runtime `typeof`, whose spelling this operator shares. The next lesson separates the two. Read this if the JavaScript operator that returns a string is unfamiliar."
  - title: "TypeScript Handbook: Type inference"
    url: https://www.typescriptlang.org/docs/handbook/type-inference.html
    kind: reference
    note: "`typeof` gives back the type the compiler inferred, so it reports the results of inference, such as a widened `let` or a `const` that keeps its literal. This page explains why `typeof` follows widening."
---

## From a value to its type

You often have a value and want its type without writing the shape out a second time. The type-level `typeof` operator does that: in a type position, `typeof x` is the type the compiler already worked out for the value `x`.

Because a type is invisible at runtime, the quickest way to see what `typeof` produced is to assign a value it cannot hold and read the type the compiler prints back in the error:

```console runnable
$ mkdir -p ~/lab/typeof-and-type-queries

$ cd ~/lab/typeof-and-type-queries

$ cat > reveal.ts <<'EOF'
const config = { host: "localhost", port: 8080 }
const bad: typeof config = "nope"
EOF

$ tsc --noEmit reveal.ts
reveal.ts(2,7): error TS2322: Type 'string' is not assignable to type '{ host: string; port: number; }'.
```

The operand of `typeof` here is the value `config`, not a type. The compiler looks up the type it gave `config`, `{ host: string; port: number; }`, and that is the type of `bad`. A string does not fit it, so `TS2322` prints the derived type in full. You never wrote `{ host: string; port: number }` yourself, because `typeof config` spelled it out for you.

## Reading it in a declaration file

The other way to see a derived type is to emit a declaration file. Give the type a name and declare a value of it, then read the `.d.ts`:

```console runnable
$ cat > named.ts <<'EOF'
const config = { host: "localhost", port: 8080 }
type Config = typeof config
const sample: Config = config
EOF

$ tsc --declaration --emitDeclarationOnly named.ts

$ cat named.d.ts
declare const config: {
    host: string;
    port: number;
};
type Config = typeof config;
declare const sample: Config;
```

There are two things to notice. The compiler printed the inferred type of `config` in full, `{ host: string; port: number; }`, and that is what `typeof config` resolves to. It also kept the alias as you wrote it, `type Config = typeof config`, instead of expanding it, and it typed `sample` with the name `Config`. The declaration file reuses the names you wrote, which keeps it short. The type the name stands for is the one on `config`.

```quiz
id: tt-what-it-does
question: "In a type position, what is `typeof config` where `config` is a value?"
options:
  - text: "The type the compiler inferred for the value `config`"
    correct: true
  - "A string that names the kind of value, such as `\"object\"`"
  - "A copy of the value `config` usable at runtime"
  - "The literal word `config` as a string type"
explain: "The type-level `typeof` gives back the type of a value. It is a compile-time query, erased before the code runs. The operator that returns a string is the runtime `typeof`, which the next lesson covers."
```

## typeof reports the type after widening

`typeof` does not invent a type. It reports the one the variable already has, including any widening the declaration caused. A `let` widens its initializer to the general type, and a `const` keeps the literal. `typeof` reflects both:

```console runnable
$ cat > widen.ts <<'EOF'
let mutableCount = 10
const fixedKind = "admin"
const probeCount: typeof mutableCount = "x"
const probeKind: typeof fixedKind = "guest"
EOF

$ tsc --noEmit widen.ts
widen.ts(3,7): error TS2322: Type 'string' is not assignable to type 'number'.
widen.ts(4,7): error TS2322: Type '"guest"' is not assignable to type '"admin"'.
```

`mutableCount` is a `let`, so its type widened to `number`, and `typeof mutableCount` is `number`. `fixedKind` is a `const` holding a string, so its type is the literal `"admin"`, and `typeof fixedKind` is `"admin"`, which is why `"guest"` is rejected. If you want literal types out of `typeof`, start from a `const` or from an `as const`, which the deriving-types-from-constants lesson later in this module covers.

## Querying one property

The operand can be a property access, not only a bare name. `typeof value.member` is the type of that one member:

```console runnable
$ cat > member.ts <<'EOF'
const config = { host: "localhost", port: 8080, tags: ["a", "b"] }
const badPort: typeof config.port = "x"
const badTags: typeof config.tags = 5
EOF

$ tsc --noEmit member.ts
member.ts(2,7): error TS2322: Type 'string' is not assignable to type 'number'.
member.ts(3,7): error TS2322: Type 'number' is not assignable to type 'string[]'.
```

`typeof config.port` is `number` and `typeof config.tags` is `string[]`. This is useful when you want to reuse the type of one field without naming it again, for example for a function parameter that must match `config.port`.

```mistakes
- **Applying `typeof` to a type.** The operand must be a value. `typeof SomeTypeAlias` is an error, because a type alias names no runtime value. The next lesson shows the exact message.
- **Expecting literals from a `let`.** `typeof` reports the declared type. A `let` has already widened, so `typeof aLet` is the wide type. Use a `const` or `as const` when you need the literal.
- **Writing the shape twice.** If you find yourself declaring a type that duplicates a value you already have, derive it with `typeof` instead and keep one source of truth.
- **Confusing it with the runtime operator.** The type-level `typeof` lives in a type position and is erased. The runtime `typeof` lives in an expression and returns a string. The word is the same but the operators are different, and the next lesson separates them.
```

## Practice

```task
id: tt-derive-type
title: Derive a type from a value
goal: |
  Work in `~/lab/typeof-and-type-queries`. Write `point.ts` with a `const anchor = { x: 0, y: 0 }`, a `type Anchor = typeof anchor` and a second value `const other: Anchor = { x: 3, y: 4 }`.

  Emit a declaration file and confirm that the compiler inferred `anchor`'s type as `{ x: number; y: number }`, the type `typeof anchor` stands for.
setup: |
  mkdir -p /home/learner/lab/typeof-and-type-queries
hints:
  - 'Let the compiler infer `anchor`: do not annotate it.'
  - 'Emit with `tsc --declaration --emitDeclarationOnly point.ts` and read `point.d.ts`.'
  - 'The declaration shows `declare const anchor: { x: number; y: number; }`.'
checks:
  - name: The file type-checks cleanly
    run: cd /home/learner/lab/typeof-and-type-queries && tsc --noEmit point.ts && echo clean
    expect: clean
  - name: The declaration shows the inferred shape typeof reads
    run: cd /home/learner/lab/typeof-and-type-queries && tsc --declaration --emitDeclarationOnly point.ts && grep -Eq 'x.*number' point.d.ts && grep -q 'typeof anchor' point.d.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/typeof-and-type-queries
  cat > point.ts <<'EOF'
  const anchor = { x: 0, y: 0 }
  type Anchor = typeof anchor
  const other: Anchor = { x: 3, y: 4 }
  EOF
  tsc --noEmit point.ts
  tsc --declaration --emitDeclarationOnly point.ts
  cat point.d.ts
```

```task
id: tt-match-widening
title: See typeof keep a const literal
goal: |
  Still in `~/lab/typeof-and-type-queries`, write `kind.ts` with a `const role = "admin"` and a line `const check: typeof role = "owner"` that deliberately assigns a different string.

  Run `tsc --noEmit kind.ts` and confirm it fails because `typeof role` is the literal `"admin"`, not the wide `string`:

  ```
  kind.ts(2,7): error TS2322: Type '"owner"' is not assignable to type '"admin"'.
  ```
setup: |
  mkdir -p /home/learner/lab/typeof-and-type-queries
hints:
  - 'A `const` holding a string has a literal type, so `typeof role` is `"admin"`.'
  - 'Assign a different literal, `"owner"`, to force the error.'
  - 'The error names the literal type `"admin"`, which shows that `typeof` kept it narrow.'
checks:
  - name: typeof role is the literal admin, so owner is rejected
    run: cd /home/learner/lab/typeof-and-type-queries && tsc --noEmit kind.ts 2>&1 | grep -q 'not assignable to type ..admin' && echo ok
    expect: ok
solution: |
  cd ~/lab/typeof-and-type-queries
  cat > kind.ts <<'EOF'
  const role = "admin"
  const check: typeof role = "owner"
  EOF
  tsc --noEmit kind.ts
```
