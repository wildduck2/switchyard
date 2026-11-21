---
id: enums-vs-union-literals
title: "Enums versus union literals"
summary: "An enum and a union of string literals both model a closed set of named values, but they compile to different things. An enum leaves a runtime object behind and has to be compiled before it runs. A union of literals is only type information, so it erases to nothing and `\"up\"` stays a plain string. This lesson checks that each rejects a value outside the set, finds the one gap a numeric enum leaves, reads the JavaScript each produces and weighs the trade, so you can pick the right one for each job."
minutes: 24
objectives:
  - "Model the same closed set as an enum and as a union of string literals"
  - "Confirm both reject an outside literal with `TS2322`, and see a numeric enum accept any `number`"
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
    note: "A union has none of the problems a const enum brings under this flag, which is one more reason it often wins in bundled code."
---

## Two ways to name a closed set

Suppose a value must be one of four directions. You have met both tools that can express that. The last two lessons built enums, and [[unions-and-literals]] covered unions of literal types. Here are both, modelling the same set:

```text
enum DirectionEnum {
  Up = "up",
  Down = "down",
  Left = "left",
  Right = "right",
}

type DirectionUnion = "up" | "down" | "left" | "right"
```

Both say "one of these four". A function taking `DirectionEnum` and a function taking `DirectionUnion` both reject a value outside the set. The bigger difference is what each leaves behind at runtime. Start with what they share.

## Both reject an outsider

Give each one a literal it does not allow, and the compiler stops you the same way. Before TypeScript 5.0, any number could go into a numeric enum. A modern compiler checks the literal against the members:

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

There are two errors with the same code, `TS2322`. `5` is not a member of `Dir`, and `"left"` is not a member of `DirU`. The enum check has one gap, though. It looks at literals, and a numeric enum still accepts any value whose type is `number`:

```console runnable
$ cat > widen.ts <<'EOF'
enum Dir {
  Up,
  Down,
}
const n: number = 5
const a: Dir = n
console.log(a)
EOF

$ tsc widen.ts

$ node widen.js
5
```

`n` has the type `number`, so the compiler accepts it as a `Dir`, and `a` holds `5` at runtime even though `Dir` has no member with that value. A union of string literals has no such gap, because a value typed `string` cannot go into it, and the same is true of a string enum. For literals the two tools are equally strict, and the main difference between them is what survives to runtime.

```quiz
id: evu-both-reject
question: "What happens with `const a: Dir = 5` for `enum Dir { Up, Down }` in modern TypeScript?"
options:
  - text: "`TS2322`, because `5` is not a member of `Dir`, the same way an out-of-set string fails a union"
    correct: true
  - "It compiles, because a numeric enum accepts any number literal"
  - "`TS2345`, because `5` is the wrong argument type for `Dir`"
  - "Only a runtime error, because types are not checked until the code runs"
explain: "Since TypeScript 5.0, a number literal that is not a member of a numeric enum is an error, `TS2322`, the same code a union gives an out-of-set string. A value typed `number` still gets in, so the check covers literals only."
```

## What each leaves at runtime

Now compile each and read the output. You already know the enum's side, an object that has to be compiled before it runs. Compile the union and compare:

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

The `Direction` type is gone. There is no object and no list of directions. The type guided the compiler and was then erased, like every type before enums. What is left is plain JavaScript where a direction is the string `"up"`. Because nothing enum-shaped remains, Node can run the source directly, with no compile step:

```console runnable
$ node unionlit.ts
moving up
left
```

That is the trade. The enum gives you a runtime object you can iterate with `Object.values`, and a numeric enum adds the reverse mapping. In return it costs emitted code, a compile step and member names like `Direction.Up` that you import and reference. The union leaves no object, so it costs nothing at runtime. The value is a plain string that describes itself, written as `"up"` and logged as `"up"`.

## Picking one

Lean towards a union of string literals when the set is simple data, such as a status, a variant, a React prop or a key in a config object. It is lighter, and its values read plainly in logs and payloads. There is no compile step before running, nothing to import and no reverse mapping to trip over. Most cases of "one of these strings" want a union.

Use an enum when you need the runtime object that a union does not give you, such as one named thing to iterate over, pass around or import as a set of constants. Even then, the next lesson shows a plain `as const` object that covers most of that ground and keeps the union's light footprint. Some projects also rule enums out with a compiler option. `erasableSyntaxOnly`, which [[running-typescript]] mentioned, makes `tsc` reject any syntax that Node's type stripping cannot remove, and an enum is one of them:

```console runnable
$ tsc --noEmit --erasableSyntaxOnly widen.ts
widen.ts(1,6): error TS1294: This syntax is not allowed when 'erasableSyntaxOnly' is enabled.

$ tsc --noEmit --erasableSyntaxOnly unionlit.ts
```

The enum declaration is refused with `TS1294`, and the union file passes with no output. A project that runs its TypeScript with plain Node often turns this option on, and then a union or an `as const` object is the only choice. This module's last lesson, on modeling closed sets, makes the full decision.

```quiz
id: evu-runtime
question: "What does a `type D = \"a\" | \"b\"` union compile to in the emitted JavaScript?"
options:
  - text: "Nothing, because it is erased like every other type and the value stays a plain string"
    correct: true
  - "An object `{ a: \"a\", b: \"b\" }`, because a union compiles like an enum"
  - "An array `[\"a\", \"b\"]`, because the compiler keeps the members for runtime checks"
  - "A reverse-mapping object, because each literal maps back to its name"
explain: "A union of literals is only type information. It erases completely and leaves the underlying strings. Of the tools in this module, only a regular enum makes the compiler emit an object."
```

```mistakes
- **Picking an enum for a plain string set out of habit.** A union of literals is lighter and its values describe themselves. Use an enum only when you need its runtime object.
- **Expecting to iterate a union at runtime.** A union erases, so there is no list to loop over. If you need the members at runtime, use an `as const` array or object, which the next lesson covers, or an enum.
- **Assuming a numeric enum rejects every outside number.** Since TypeScript 5.0 it rejects a literal that is not a member, with `TS2322`, but any value typed `number` still goes in. A string enum or a union of literals has no such gap.
- **Modelling one set both ways.** Pick one way for a given set. An enum and a parallel union of the same values are two sources of truth, and they drift apart.
```

## Practice

```task
id: evu-union-erases
title: Prove a union erases
goal: |
  Work in `~/lab/enums-and-const/vs-union`. Write `mode.ts` with a `type Mode = "read" | "write"`, a `const m: Mode = "read"` and `console.log(m)`. Compile it and confirm two things. It runs directly, and the emitted `mode.js` contains no `Mode` object.

  Running it must print exactly:

  ```
  read
  ```
setup: |
  mkdir -p /home/learner/lab/enums-and-const/vs-union
hints:
  - 'A union of literals is only a type, so it needs no runtime object.'
  - 'Because there is no enum, `node mode.ts` runs directly.'
  - 'Compile with `tsc mode.ts`, then grep `mode.js` for the word `Mode`, which should not appear.'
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
  Still in `~/lab/enums-and-const/vs-union`, write `closed.ts` that declares both `enum Color { Red, Green }` and `type Shade = "light" | "dark"`, then assigns an out-of-set value to each: `const c: Color = 9` and `const s: Shade = "bright"`. Type-check it and confirm the compiler reports two `TS2322` errors, one for each.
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
