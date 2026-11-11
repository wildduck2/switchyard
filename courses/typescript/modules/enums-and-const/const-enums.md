---
id: const-enums
title: "const enums"
summary: "A `const enum` is an enum the compiler erases: instead of emitting a runtime object, it inlines each member's value at every use site, leaving `Color.Green` as a bare `1` in the output. That makes it the leanest enum there is — nothing survives to runtime — but the same trick is why it is often banned: a tool that compiles one file at a time, including Node's own type stripping and `isolatedModules`, cannot see the values to inline them. This lesson reads the inlined output, hits the `TS2748` and `TS2475` walls, and explains when a const enum is worth it and when to reach for an `as const` object instead."
minutes: 22
objectives:
  - "Declare a `const enum` and read the inlined values in the emitted JavaScript"
  - "Explain that a const enum emits no runtime object at all"
  - "Hit `TS2475` when using a const enum as a whole value"
  - "Hit `TS2748` under `isolatedModules`, and know why single-file tools ban it"
  - "Decide when a const enum pays off and when an `as const` object is safer"
sources:
  - title: "TypeScript Handbook: const enums"
    url: https://www.typescriptlang.org/docs/handbook/enums.html#const-enums
  - title: "TypeScript: isolatedModules"
    url: https://www.typescriptlang.org/tsconfig/#isolatedModules
  - title: "TypeScript: preserveConstEnums"
    url: https://www.typescriptlang.org/tsconfig/#preserveConstEnums
resources:
  - title: "esbuild: TypeScript content type"
    url: https://esbuild.github.io/content-types/#typescript
    kind: docs
    note: "A single-file bundler's own note on const enums — it inlines them within a file but cannot across files, which is the whole reason `isolatedModules` exists."
  - title: "Node.js: Running TypeScript natively"
    url: https://nodejs.org/api/typescript.html
    kind: reference
    note: "Node's type stripping is a single-file transform, so a `const enum` fails it exactly as the bundlers do. The alternative the handbook now prefers is the plain object in the next lesson."
---

## An enum that leaves nothing behind

The enums in the last lesson each compiled to a runtime object. A `const enum` does not. You write `const` before `enum`, and the compiler responds by **inlining** every member access — replacing `Color.Green` with the literal value it stands for — and emitting no object at all:

```console runnable
$ mkdir -p ~/lab/enums-and-const/const-enums

$ cd ~/lab/enums-and-const/const-enums

$ cat > colors.ts <<'EOF'
const enum Color {
  Red,
  Green,
  Blue,
}
const c = Color.Green
console.log(c)
console.log(Color.Blue)
EOF

$ tsc colors.ts

$ cat colors.js
"use strict";
const c = 1 /* Color.Green */;
console.log(c);
console.log(2 /* Color.Blue */);
```

Compare this to the ordinary enum's output, which was a whole `(function (Color) { ... })` wrapper. Here the enum is **gone**. `Color.Green` became `1`, `Color.Blue` became `2`, and the compiler left a `/* Color.Green */` comment so the number is still readable. There is no `Color` object anywhere in the file. That is the entire point: a const enum costs nothing at runtime.

Because the member accesses are replaced with plain numbers, the compiled file runs like any other:

```console runnable
$ node colors.js
1
2
```

As with every enum, you compile first — a `const enum` is still enum syntax, so `node colors.ts` fails with `ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX` just as a regular one does.

```quiz
id: ce-inline
question: "What does the compiler emit for `console.log(Color.Blue)` from a `const enum Color { Red, Green, Blue }`?"
options:
  - text: "`console.log(2 /* Color.Blue */)` — the value is inlined, with no enum object"
    correct: true
  - "`console.log(Color.Blue)` — unchanged, with a `Color` object defined above"
  - "`console.log(\"Blue\")` — the name is inlined"
  - "A compile error; `const enum` cannot be logged"
explain: "A const enum inlines each member access as its literal value and emits no runtime object. `Color.Blue` becomes the number `2`, annotated with a comment."
```

## No object means no object

The inlining has a consequence that trips people up. Since a const enum emits nothing, there is no `Color` value at runtime — so you cannot use the enum name anywhere except in a member or index access. Try to pass the whole thing to a function, or iterate it, and the compiler stops you before you ever run:

```console runnable
$ cat > whole.ts <<'EOF'
const enum Color {
  Red,
  Green,
  Blue,
}
const all = Object.values(Color)
console.log(all)
EOF

$ tsc --noEmit whole.ts
whole.ts(6,27): error TS2475: 'const' enums can only be used in property or index access expressions or the right hand side of an import declaration or export assignment or type query.
```

`TS2475` is the compiler telling you the truth: `Color` is not a value you can hand around, only a set of names to reach into. A regular enum would let `Object.values(Color)` work, because its object is really there. With a const enum there is nothing to iterate, no reverse mapping, no keys — you traded all of that away for zero footprint.

## Why single-file tools ban it

The inlining works because `tsc`, compiling your whole program, knows that `Color.Green` is `1`. But not every tool has that whole-program view. Bundlers like esbuild and swc, Babel, and Node's own type stripping compile **one file at a time**. If `Color` is declared in one file and used in another, a single-file tool processing the second file has no idea what `Color.Green` is — it never saw the declaration — so it cannot inline it.

TypeScript has a flag that enforces this discipline, `isolatedModules`, which makes the compiler reject anything a single-file tool could not handle. Turn it on and a const enum access from an ambient declaration is an error:

```console runnable
$ cat > ambient.ts <<'EOF'
declare const enum Level {
  Debug,
  Info,
  Warn,
}
const l = Level.Info
export { l }
EOF

$ tsc --noEmit --isolatedModules ambient.ts
ambient.ts(6,11): error TS2748: Cannot access ambient const enums when 'isolatedModules' is enabled.
```

`TS2748` says it plainly: under `isolatedModules`, an ambient const enum is off limits, because a file-at-a-time compiler cannot inline a value whose declaration lives elsewhere. Most modern build setups — anything using a bundler or `tsc --isolatedModules` for safety — turn this flag on, which is why const enums are frequently disallowed by a project's lint rules or simply impossible to use.

```quiz
id: ce-isolated
question: "Why does `isolatedModules` reject accessing an ambient `const enum`?"
options:
  - text: "A single-file compiler never sees the declaration, so it cannot inline the member's value"
    correct: true
  - "Ambient enums are always numeric, which the flag forbids"
  - "The flag disables all enums, const or not"
  - "`const enum` requires `strict`, which the flag turns off"
explain: "Const enums work by inlining values at compile time, which needs the whole program. A tool that compiles one file at a time cannot see a declaration in another file, so `isolatedModules` forbids the access."
```

## When to use one

A const enum pays off in a narrow case: a set of constants used heavily **within a single compilation**, where you compile with `tsc` (not a single-file bundler) and you want the inlined values to carry zero runtime weight — a hot loop indexing by enum, say. Outside that, the cost usually outweighs the saving. You lose the runtime object, you cannot use it across tools, and the footprint of a regular enum is small anyway.

For most "a fixed set of named values" needs, the handbook now steers you toward a plain object frozen with `as const`, which keeps a real runtime value, works with every tool, and still gives you a precise union type. That is the subject of the *as const objects* lesson, and the broader choice between all these tools is this module's last lesson, on modeling closed sets.

```mistakes
- **Using a const enum across modules under a bundler.** esbuild, swc, and Babel compile one file at a time and cannot inline it. Expect broken output or an `isolatedModules` error.
- **Expecting a runtime object.** A const enum emits nothing. `Object.values`, `Object.keys`, and reverse lookups all fail with `TS2475` — there is no object to read.
- **Reaching for `const` on every enum for speed.** The saving is tiny and the restrictions are real. Use a plain enum, or an `as const` object, unless you have measured a reason.
- **Forgetting it is still enum syntax.** `node file.ts` cannot strip a `const enum` any more than a regular one. Compile first.
```

## Practice

```task
id: ce-inline-check
title: Confirm a const enum inlines
goal: |
  Work in `~/lab/enums-and-const/const-enums`. Write `size.ts` with a `const enum Size { Small, Medium, Large }` and a line `console.log(Size.Large)`. Compile it, then confirm two things: running it prints the inlined value, and the emitted `size.js` contains no `Size` object.

  Running `node size.js` must print exactly:

  ```
  2
  ```
setup: |
  mkdir -p /home/learner/lab/enums-and-const/const-enums
hints:
  - '`Size.Large` is the third member, value `2`.'
  - 'Compile with `tsc size.ts`, then read `size.js` — the value is inlined as `2`.'
  - 'A const enum emits no `var Size` object; grep the emitted file to prove it.'
checks:
  - name: The inlined value runs
    run: cd /home/learner/lab/enums-and-const/const-enums && tsc size.ts && node size.js
    expect: "2"
  - name: The emitted file has no enum object
    run: cd /home/learner/lab/enums-and-const/const-enums && tsc size.ts && grep -q 'var Size' size.js && echo has-object || echo inlined
    expect: inlined
solution: |
  cd ~/lab/enums-and-const/const-enums
  cat > size.ts <<'EOF'
  const enum Size {
    Small,
    Medium,
    Large,
  }
  console.log(Size.Large)
  EOF
  tsc size.ts
  node size.js
  cat size.js
```

```task
id: ce-isolated-wall
title: Hit the isolatedModules wall
goal: |
  Still in `~/lab/enums-and-const/const-enums`, write `amb.ts` with a `declare const enum Mode { Off, On }` and a line `const m = Mode.On` followed by `export { m }`. Type-check it with `isolatedModules` on and confirm the compiler reports `TS2748`.
setup: |
  mkdir -p /home/learner/lab/enums-and-const/const-enums
hints:
  - 'Use `declare const enum` to make it ambient.'
  - 'The export makes it a module, which `isolatedModules` governs.'
  - 'Run `tsc --noEmit --isolatedModules amb.ts` and look for `TS2748`.'
checks:
  - name: isolatedModules rejects the ambient const enum access
    run: cd /home/learner/lab/enums-and-const/const-enums && tsc --noEmit --isolatedModules amb.ts 2>&1 | grep -q 'TS2748' && echo blocked
    expect: blocked
solution: |
  cd ~/lab/enums-and-const/const-enums
  cat > amb.ts <<'EOF'
  declare const enum Mode {
    Off,
    On,
  }
  const m = Mode.On
  export { m }
  EOF
  tsc --noEmit --isolatedModules amb.ts
```
