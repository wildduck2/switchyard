---
id: enums-vs-union-literals
title: "Enums versus union literals"
summary: "An enum and a union of string literals both model a closed set of named values, and for many jobs they are interchangeable — but they compile to different things. An enum leaves a runtime object behind and must be compiled before it runs; a union of literals is pure type information that erases to nothing, so a `\"up\"` stays a plain string. This lesson puts the two side by side: it checks that each rejects an outside value, reads the JavaScript each produces, and lays out the trade — the enum's runtime object against the union's zero footprint and plainer values — so you can pick per situation."
minutes: 24
objectives:
  - "Model the same closed set as an enum and as a union of string literals"
  - "Confirm both reject a value outside the set, with the same `TS2322`"
  - "Read the empty output a union erases to, against the object an enum emits"
  - "Weigh the runtime object against zero footprint and self-describing values"
  - "Choose an enum or a union per situation"
sources:
  - title: "TypeScript Handbook: Literal types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#literal-types
  - title: "TypeScript Handbook: Enums"
    url: https://www.typescriptlang.org/docs/handbook/enums.html
  - title: "TypeScript Handbook: Union types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#union-types
resources:
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: docs
    note: "The chapter where literal and union types are introduced. A union of string literals is the lightweight closed set this lesson weighs against an enum."
  - title: "TypeScript: isolatedModules"
    url: https://www.typescriptlang.org/tsconfig/#isolatedModules
    kind: reference
    note: "One more reason the union often wins in bundled code: it has none of the cross-file inlining problems an enum can bring under this flag."
---

## Two ways to name a closed set

Suppose a value must be one of four directions. You have met both tools that can express that. The last two lessons built enums; the module [[unions-and-literals]] built unions of literal types. Here they are, modelling the same set:

```text
enum DirectionEnum {
  Up = "up",
  Down = "down",
  Left = "left",
  Right = "right",
}

type DirectionUnion = "up" | "down" | "left" | "right"
```

Both say "one of these four." A function taking `DirectionEnum` and a function taking `DirectionUnion` both reject anything outside the set. The difference is not in the type checking — it is in what survives to runtime. Start with what they share.

## Both reject an outsider

Give each one a value it does not allow and the compiler stops you the same way. This used to be a real gap — older TypeScript let any number flow into a numeric enum — but a modern compiler guards both:

```console runnable
$ mkdir -p ~/lab/enums-and-const/vs-union

$ cd ~/lab/enums-and-const/vs-union

$ cat > assign.ts <<'EOF'
enum Dir {
  Up,
  Down,
}
const a: Dir = 5
type DirU = "up" | "down"
const b: DirU = "left"
EOF

$ tsc --noEmit assign.ts
assign.ts(5,7): error TS2322: Type '5' is not assignable to type 'Dir'.
assign.ts(7,7): error TS2322: Type '"left"' is not assignable to type 'DirU'.
```

Two errors, the same code `TS2322`. `5` is not a member of `Dir`, and `"left"` is not a member of `DirU`. For keeping a value inside a fixed set, the two tools are equally safe. The choice between them is about runtime, not type safety.

```quiz
id: evu-both-reject
question: "What happens with `const a: Dir = 5` for `enum Dir { Up, Down }` in modern TypeScript?"
options:
  - text: "`TS2322` — `5` is not a member of `Dir`, exactly as an out-of-set string fails a union"
    correct: true
  - "It compiles — any number is assignable to a numeric enum"
  - "`TS2345` — wrong argument type"
  - "A runtime error only"
explain: "Modern TypeScript rejects a numeric literal that is not an enum member, so a numeric enum is as closed as a union of literals. Both report `TS2322` for an outside value."
```

## What each leaves at runtime

Now compile each and read the output. The enum you already know — it emits an object and must be compiled before it runs. The union is the contrast:

```console runnable
$ cat > unionlit.ts <<'EOF'
type Direction = "up" | "down" | "left" | "right"

function move(d: Direction): string {
  return "moving " + d
}

console.log(move("up"))
const chosen: Direction = "left"
console.log(chosen)
EOF

$ tsc unionlit.ts

$ cat unionlit.js
"use strict";
function move(d) {
    return "moving " + d;
}
console.log(move("up"));
const chosen = "left";
console.log(chosen);
```

The `Direction` type is **gone**. There is no object, no list of directions, nothing — the type guided the compiler and then erased, exactly like every type before enums. What is left is plain JavaScript where a direction is just the string `"up"`. And because nothing enum-shaped remains, you can run the source directly, no compile step needed:

```console runnable
$ node unionlit.ts
moving up
left
```

That is the whole trade in one view. The enum gives you a runtime object — iterable with `Object.values`, with a numeric reverse mapping — at the cost of emitted code, a compile step, and values like `Direction.Up` you must import and reference. The union gives you none of that object, and in exchange costs nothing at runtime: the value is a bare, self-describing string you write as `"up"` and log as `"up"`.

## Picking one

Lean to a **union of string literals** when the set is simple data — a status, a variant, a React prop, a key in a config object. It is lighter, the values read plainly in logs and payloads, and it sidesteps every enum footgun: no compile-before-run, no `isolatedModules` trouble, no numeric reverse-mapping surprises. Most "one of these strings" cases want a union.

Reach for an **enum** when you genuinely need the runtime object the union does not give you: a single named thing to iterate over, pass around, or import as a namespace of constants. Even then, the next lesson shows that a plain object frozen with `as const` covers most of that ground while keeping the union's lightness — which is why modern TypeScript leans away from enums. The full decision is this module's last lesson, on modeling closed sets.

```quiz
id: evu-runtime
question: "What does a `type D = \"a\" | \"b\"` union compile to in the emitted JavaScript?"
options:
  - text: "Nothing — it is erased, like every other type; the value stays a plain string"
    correct: true
  - "An object `{ a: \"a\", b: \"b\" }`, like an enum"
  - "A frozen array `[\"a\", \"b\"]`"
  - "A reverse-mapping object"
explain: "A union of literals is pure type information. It erases completely, leaving the underlying strings. An enum is the one closed-set tool that emits a runtime object."
```

```mistakes
- **Picking an enum for a plain string set out of habit.** A union of literals is lighter and the values self-describe. Reach for an enum only when you need its runtime object.
- **Expecting to iterate a union at runtime.** A union erases, so there is no list to loop over. If you need the members at runtime, use an `as const` array or object (next lesson), or an enum.
- **Assuming a numeric enum accepts any number.** Modern TypeScript rejects a non-member number with `TS2322`, so that old reason to prefer unions no longer applies — the runtime trade does.
- **Mixing both for one concept.** Model a given set one way. Maintaining an enum and a parallel union of the same values is two sources of truth that drift.
```

## Practice

```task
id: evu-union-erases
title: Prove a union erases
goal: |
  Work in `~/lab/enums-and-const/vs-union`. Write `mode.ts` with a `type Mode = "read" | "write"`, a `const m: Mode = "read"`, and `console.log(m)`. Compile it and confirm two things: it runs directly, and the emitted `mode.js` contains no `Mode` object.

  Running it must print exactly:

  ```
  read
  ```
setup: |
  mkdir -p /home/learner/lab/enums-and-const/vs-union
hints:
  - 'A union of literals is a type; it needs no runtime object.'
  - 'Because there is no enum, `node mode.ts` runs directly.'
  - 'Compile with `tsc mode.ts` and grep `mode.js` — the word `Mode` should not appear.'
checks:
  - name: The union value runs directly
    run: cd /home/learner/lab/enums-and-const/vs-union && node mode.ts
    expect: read
  - name: The emitted JavaScript has no trace of the type
    run: cd /home/learner/lab/enums-and-const/vs-union && tsc mode.ts && grep -q 'Mode' mode.js && echo present || echo erased
    expect: erased
solution: |
  cd ~/lab/enums-and-const/vs-union
  cat > mode.ts <<'EOF'
  type Mode = "read" | "write"
  const m: Mode = "read"
  console.log(m)
  EOF
  node mode.ts
  tsc mode.ts
  cat mode.js
```

```task
id: evu-both-closed
title: Confirm both close the set
goal: |
  Still in `~/lab/enums-and-const/vs-union`, write `closed.ts` that declares both `enum Color { Red, Green }` and `type Shade = "light" | "dark"`, then assigns an out-of-set value to each: `const c: Color = 9` and `const s: Shade = "bright"`. Type-check it and confirm the compiler reports two `TS2322` errors — one for each.
setup: |
  mkdir -p /home/learner/lab/enums-and-const/vs-union
hints:
  - '`9` is not a member of a two-member numeric enum.'
  - '`"bright"` is not in the `Shade` union.'
  - 'Run `tsc --noEmit closed.ts 2>&1` and count the `TS2322` lines.'
checks:
  - name: Both the enum and the union reject their outsider
    run: cd /home/learner/lab/enums-and-const/vs-union && tsc --noEmit closed.ts 2>&1 | grep -c 'TS2322'
    expect: "2"
solution: |
  cd ~/lab/enums-and-const/vs-union
  cat > closed.ts <<'EOF'
  enum Color {
    Red,
    Green,
  }
  type Shade = "light" | "dark"
  const c: Color = 9
  const s: Shade = "bright"
  EOF
  tsc --noEmit closed.ts
```
