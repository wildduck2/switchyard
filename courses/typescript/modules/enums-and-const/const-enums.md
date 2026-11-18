---
id: const-enums
title: "const enums"
summary: "A `const enum` is an enum the compiler erases. Instead of emitting a runtime object, it inlines each member's value at every use, so `Color.Green` becomes a bare `1` in the output. That makes it the leanest enum, with nothing left at runtime, but the same trick is why many projects ban it. A tool that compiles one file at a time cannot see a declaration in another file, so it cannot inline the values. This lesson reads the inlined output, hits the `TS2475` and `TS2748` errors, and explains when a const enum is worth it and when an `as const` object is the better choice."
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
    note: "esbuild's notes on TypeScript. It compiles each file in isolation and tells you to turn on `isolatedModules`, the flag this lesson's third section uses."
  - title: "Node.js: Running TypeScript natively"
    url: https://nodejs.org/api/typescript.html
    kind: reference
    note: "Node's type stripping only removes types, so it rejects a `const enum` the same way it rejects a regular enum. The handbook now suggests the plain `as const` object that a later lesson in this module covers."
---

## An enum that leaves nothing behind

The enums in the last lesson each compiled to a runtime object. A `const enum` does not. Write `const` before `enum`, and the compiler *inlines* every member access, replacing `Color.Green` with the value it stands for, and emits no object at all:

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

An ordinary enum compiled to a `(function (Direction) { ... })` wrapper. Here the enum is gone. `Color.Green` became `1` and `Color.Blue` became `2`, and the compiler left a `/* Color.Green */` comment so the number stays readable. There is no `Color` object anywhere in the file, so a const enum costs nothing at runtime.

Because the member accesses are replaced with plain numbers, the compiled file runs like any other:

```console runnable
$ node colors.js
1
2
```

As with every enum, you compile first. A `const enum` is still enum syntax, so `node colors.ts` fails with `ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX` the same way a regular one does.

```quiz
id: ce-inline
question: "What does the compiler emit for `console.log(Color.Blue)` from a `const enum Color { Red, Green, Blue }`?"
options:
  - text: "`console.log(2 /* Color.Blue */)`, because the value is inlined and no enum object exists"
    correct: true
  - "`console.log(Color.Blue)`, because the access stays and a `Color` object is defined above"
  - "`console.log(\"Blue\")`, because the member name is inlined"
  - "A compile error, because a `const enum` member cannot be logged"
explain: "A const enum inlines each member access as its literal value and emits no runtime object. `Color.Blue` becomes the number `2`, annotated with a comment."
```

## No object to pass around

The inlining has a consequence that surprises people. A const enum emits nothing, so there is no `Color` value at runtime. You can use the enum name only in a member or index access, such as `Color.Green` or `Color["Green"]`. Try to pass the whole thing to a function or iterate it, and the compiler stops you before the code runs:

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

`TS2475` says that `Color` is not a value you can pass around, only a set of names to reach into. A regular enum would allow `Object.values(Color)`, because its object exists at runtime. With a const enum there is nothing to iterate. A reverse lookup such as `Color[0]` fails too, with `TS2476`, because there is no object to read the name from. You gave all of that up for a zero footprint.

## Why single-file tools ban it

The inlining works because `tsc`, compiling your whole program, knows that `Color.Green` is `1`. Not every tool has that view. Babel, esbuild and swc transform TypeScript one file at a time. If `Color` is declared in one file and used in another, a single-file tool processing the second file never saw the declaration, so it cannot replace `Color.Green` with `1`. It has to leave the access in place and rely on a `Color` object existing at runtime. An ambient const enum, declared with `declare` in a `.d.ts` file the way libraries publish them, has no such object, so the access breaks at runtime.

The `isolatedModules` flag makes `tsc` reject code that a single-file tool could not compile correctly. Turn it on and accessing an ambient const enum is an error:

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

`TS2748` is that rule. A const enum declared in your own `.ts` files is still allowed under `isolatedModules`, but the compiler then treats it like a regular enum. Compile `colors.ts` again with the flag and read the output:

```console runnable
$ tsc --isolatedModules colors.ts

$ cat colors.js
"use strict";
var Color;
(function (Color) {
    Color[Color["Red"] = 0] = "Red";
    Color[Color["Green"] = 1] = "Green";
    Color[Color["Blue"] = 2] = "Blue";
})(Color || (Color = {}));
const c = Color.Green;
console.log(c);
console.log(Color.Blue);
```

The `Color` object is back, and `Color.Green` is no longer inlined, so the const enum saved nothing. Many projects turn `isolatedModules` on because a bundler or another single-file tool does the compiling. The TypeScript handbook also lists banning const enums with a linter as one way to avoid their pitfalls. In those projects a const enum is either an error or no cheaper than a regular enum.

```quiz
id: ce-isolated
question: "Why does `isolatedModules` reject accessing an ambient `const enum`?"
options:
  - text: "Because a single-file compiler never sees the declaration, so it cannot inline the member's value"
    correct: true
  - "Because ambient enums are always numeric, and the flag forbids numeric enums"
  - "Because the flag disables all enums, const or not"
  - "Because `const enum` requires `strict`, and the flag turns it off"
explain: "Const enums work by inlining values at compile time, which needs the whole program. A tool that compiles one file at a time cannot see a declaration in another file, and an ambient const enum has no object to fall back on, so `isolatedModules` forbids the access."
```

## When to use one

A const enum pays off in a narrow case. The constants are used inside one program that you compile with `tsc` alone, without `isolatedModules`, and you want the values inlined with no object left in the output. Outside that case, the cost usually outweighs the saving. You lose the runtime object, single-file tools cannot inline it, and the footprint of a regular enum is small anyway.

When you need a fixed set of named values, the handbook now suggests a plain object marked `as const`. It keeps a runtime value, works with every tool and still gives you a precise union type. The as const objects lesson covers it, and this module's last lesson, on modeling closed sets, compares all of these tools.

```mistakes
- **Using a const enum across modules under a bundler.** Single-file tools cannot inline a const enum declared in another file. Under `isolatedModules` your own const enums compile like ordinary enums, and an ambient one from a `.d.ts` file is a `TS2748` error.
- **Expecting a runtime object.** A const enum emits nothing. `Object.values(Color)` and `Object.keys(Color)` fail with `TS2475`, and a reverse lookup like `Color[0]` fails with `TS2476`, because there is no object to read.
- **Adding `const` to every enum for speed.** The saving is tiny and the restrictions are real. Use a plain enum or an `as const` object unless you have measured a reason.
- **Forgetting it is still enum syntax.** `node file.ts` cannot strip a `const enum` any more than a regular one. Compile it with `tsc` first.
```

## Practice

```task
id: ce-inline-check
title: Confirm a const enum inlines
goal: |
  Work in `~/lab/enums-and-const/const-enums`. Write `size.ts` with a `const enum Size { Small, Medium, Large }` and a line `console.log(Size.Large)`. Compile it, then confirm two things. Running it prints the inlined value, and the emitted `size.js` contains no `Size` object.

  Running `node size.js` must print exactly:

  ```
  2
  ```
setup: |
  mkdir -p /home/learner/lab/enums-and-const/const-enums
hints:
  - '`Size.Large` is the third member, so its value is `2`.'
  - 'Compile with `tsc size.ts`, then read `size.js`: the value is inlined as `2`.'
  - 'A const enum emits no `var Size` object, and a grep of the emitted file proves it.'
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
