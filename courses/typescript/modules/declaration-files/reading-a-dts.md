---
id: reading-a-dts
title: "Reading a .d.ts"
summary: "A declaration file is the API of a library written in one place, with every exported type, the shape of every argument and the return type of every function. Once you can read one, you can read the public surface of any package without opening its source. This lesson reads part of the real `.d.ts` that esbuild writes by hand. It then emits the declaration of a small library and maps it line by line, including the union that lists the allowed values, the `?` that marks an optional member and the reason a `type` has no `declare` while a `function` does."
minutes: 26
objectives:
  - "Read exported types, functions and classes from a real `.d.ts`"
  - "Map a `.d.ts` signature back to how you call the API"
  - "Read a union of strings as the set of values that an argument accepts"
  - "Spot optional members and parameters by their `?`"
  - "Explain why a `type` or an `interface` has no `declare` while a `function` or a `class` has one"
sources:
  - title: "TypeScript Handbook: Consumption"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/consumption.html
  - title: "TypeScript Handbook: Declaration Reference"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/by-example.html
  - title: "TypeScript Handbook: JSDoc Reference"
    url: https://www.typescriptlang.org/docs/handbook/jsdoc-supported-types.html
resources:
  - title: "TypeScript Handbook: Library Structures"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/library-structures.html
    kind: docs
    note: "How real packages lay out their declarations, as a module, as a global or as a UMD library that works both ways. It is background for reading a `.d.ts` that you did not write. [[typing-an-untyped-library]] covers writing one."
  - title: "esbuild: API"
    url: https://esbuild.github.io/api/
    kind: reference
    note: "The documentation of the library whose `.d.ts` this lesson reads. Each option in its declaration file has a doc comment with a link to a section of this page."
---

## The surface of a package in one file

When you install a typed library, the compiler learns its API from a `.d.ts` that the package ships. It does not run the code or read the implementation. The declaration file is the one document that holds the whole public surface, so reading one is worth practicing. It tells you what you can call and with which arguments faster than any tutorial.

The top of a real one, the `lib/main.d.ts` that esbuild 0.28 ships, opens with a run of union types:

```ts
export type Platform = 'browser' | 'node' | 'neutral'
export type Format = 'iife' | 'cjs' | 'esm'
export type Loader = 'base64' | 'binary' | 'copy' | 'css' | 'dataurl' | 'default' | 'empty' | 'file' | 'js' | 'json' | 'jsx' | 'local-css' | 'text' | 'ts' | 'tsx'
export type LogLevel = 'verbose' | 'debug' | 'info' | 'warning' | 'error' | 'silent'
```

You can learn part of the API from these lines before you read a single function. `Format` says that esbuild can output three module formats, and it names them, `'iife'`, `'cjs'` and `'esm'`. When a function later takes a `Format`, you already know the only strings that it accepts. A union type in a `.d.ts` is documentation that the compiler enforces.

Further down is an exported function, with the doc comment that the authors of the library wrote:

```ts
/**
 * This function transforms a single JavaScript file. It can be used to minify
 * JavaScript, convert TypeScript/JSX to JavaScript, or convert newer JavaScript
 * to older JavaScript. It returns a promise that is either resolved with a
 * "TransformResult" object or rejected with a "TransformFailure" object.
 *
 * - Works in node: yes
 * - Works in browser: yes
 *
 * Documentation: https://esbuild.github.io/api/#transform
 */
export declare function transform<T extends TransformOptions>(input: string | Uint8Array, options?: SameShape<TransformOptions, T>): Promise<TransformResult<T>>
```

Read it in pieces. The name is `transform`. The first parameter, `input`, is `string | Uint8Array`, so you can pass source text or raw bytes. The second, `options?`, has a `?`, so it is optional. The return type is `Promise<TransformResult<T>>`, so the function is async and resolves to a transform result. The doc comment adds what the types cannot say, such as where the function works and which page documents it. You now know how to call `transform` without reading one line of its implementation, which is the job of a declaration file.

## Reading one that you emitted

The authors of esbuild write its declaration file by hand. Most declaration files come from the compiler instead, and they read the same way. Emit one from a small library and walk through it:

```console runnable
$ mkdir -p ~/lab/declaration-files/reading

$ cd ~/lab/declaration-files/reading

$ cat > palette.ts <<'EOF'
export type Space = "rgb" | "hsl"

export interface Color {
  space: Space
  values: [number, number, number]
  alpha?: number
}

export function mix(a: Color, b: Color, weight?: number): Color {
  const w = weight ?? 0.5
  const blend = (x: number, y: number) => Math.round(x * (1 - w) + y * w)
  return {
    space: a.space,
    values: [
      blend(a.values[0], b.values[0]),
      blend(a.values[1], b.values[1]),
      blend(a.values[2], b.values[2]),
    ],
  }
}

export class Swatch {
  constructor(public readonly color: Color) {}
  get css(): string {
    const [x, y, z] = this.color.values
    return this.color.space + "(" + x + " " + y + " " + z + ")"
  }
}
EOF

$ tsc --declaration --emitDeclarationOnly palette.ts

$ cat palette.d.ts
export type Space = "rgb" | "hsl";
export interface Color {
    space: Space;
    values: [number, number, number];
    alpha?: number;
}
export declare function mix(a: Color, b: Color, weight?: number): Color;
export declare class Swatch {
    readonly color: Color;
    constructor(color: Color);
    get css(): string;
}
```

Every line of that file maps to a fact about the API:

- `export type Space = "rgb" | "hsl";` says that a `Space` is one of two strings. Anywhere the library wants a `Space`, those are your only choices.
- `interface Color` says that a `Color` has a `space`, a `values` tuple of exactly three numbers and an optional `alpha`, marked by the `?`. You can build a `Color` with or without `alpha`.
- `export declare function mix(a: Color, b: Color, weight?: number): Color;` says that `mix` takes two colors and an optional `weight` and returns a `Color`. The body is gone, because the signature is all that a caller needs.
- `export declare class Swatch` describes a class that you construct with a `Color`. It holds a `readonly color` and has a `css` getter that returns a `string`.

Look at how much of the source is gone. The body of `mix`, with the `blend` helper and the arithmetic, is nowhere in the `.d.ts`. The parameter property `public readonly color` of the `Swatch` constructor became two lines, a `readonly color: Color` member and a plain `constructor(color: Color)`. The `public` modifier is gone too, because members are public unless they say otherwise. The declaration keeps the shape and drops the implementation.

```quiz
id: read-optional
question: "In the declaration `export declare function mix(a: Color, b: Color, weight?: number): Color;`, what does the `?` on `weight` tell a caller?"
options:
  - text: "That `weight` is optional, because a `?` on a parameter lets a caller write `mix(a, b)` with no third argument"
    correct: true
  - "That `weight` might be `null` at runtime, because `?` marks a nullable type"
  - "That `weight` is a private parameter, because `?` hides it from callers"
  - "That `mix` returns `undefined` without `weight`, because `?` applies to the return type"
explain: "A `?` on a parameter marks it as optional, so the caller can leave it off. Inside the function, `weight` has the type `number | undefined`. The return type is still `Color`, because the function supplies its own default."
```

## Why some lines say `declare` and some do not

Look again at the emitted file. `type Space` and `interface Color` have no `declare`, and `function mix` and `class Swatch` do. The split tells you which names exist at runtime.

A `type` and an `interface` exist only for the compiler. They have no runtime value, so there is nothing whose type needs declaring, and the line is the whole definition. A `function` and a `class` are real runtime values. `declare` says that a value named `mix` exists at runtime with this type, but that this file does not define it. So `declare` marks the entries that you can hold, call or construct with `new` at runtime, and the entries without it exist only for the type check.

```quiz
id: read-declare-split
question: "In an emitted `.d.ts`, why does `interface Color` have no `declare` keyword while `function mix` does?"
options:
  - text: "Because an interface has no runtime value to declare, while a function is a runtime value whose type `declare` describes"
    correct: true
  - "Because the compiler formats the two kinds of entry differently, with no meaning behind it"
  - "Because `declare` goes only on exported members, and the interface is not exported"
  - "Because writing `declare` on an interface is an error, since interfaces are always declared"
explain: "`declare` introduces the type of a runtime value that is defined elsewhere. Functions and classes are runtime values, so they get `declare`. Types and interfaces have no runtime value, so there is nothing for `declare` to point at."
```

```mistakes
- **Skipping the union types at the top.** They list the allowed values for the arguments further down. Reading them first makes every signature below them clearer.
- **Reading past a `?`.** An optional member or parameter changes how you call the API. If you miss one, you end up passing arguments that were never required.
- **Expecting to find implementations.** A `.d.ts` has only signatures. To learn how something works, read the source, because the declaration tells you only what it is.
- **Assuming that every entry has `declare`.** An emitted type or interface never has it. Only the runtime values carry it, such as functions, classes and `const` declarations.
```

## Practice

```task
id: read-find-optional
title: Emit a declaration and find the optional member
goal: |
  Work in `~/lab/declaration-files/reading`. Write `account.ts` with one exported interface `Account` that has three members, a required `id: number`, a required `name: string` and an optional `email?: string`. Emit its declaration with `--declaration --emitDeclarationOnly`.

  The check runs `tsc --declaration --emitDeclarationOnly account.ts` and then prints the optional member from `account.d.ts`. Its output must be exactly:

  ```
  email?: string;
  ```

  A second check looks for `id: number;` in `account.d.ts`, with no `?`.
setup: |
  mkdir -p /home/learner/lab/declaration-files/reading
hints:
  - 'Mark the optional member with a `?`, as in `email?: string`.'
  - 'Emit with `tsc --declaration --emitDeclarationOnly account.ts`.'
  - 'Read the line with `grep "email" account.d.ts`.'
checks:
  - name: The declaration marks email as optional
    run: 'cd /home/learner/lab/declaration-files/reading && tsc --declaration --emitDeclarationOnly account.ts && grep -oE ''email\?: string;'' account.d.ts'
    expect: 'email?: string;'
  - name: The id member stays required
    run: 'cd /home/learner/lab/declaration-files/reading && grep -qE ''id: number;'' account.d.ts && echo ok'
    expect: ok
solution: |
  cd ~/lab/declaration-files/reading
  cat > account.ts <<'EOF'
  export interface Account {
    id: number
    name: string
    email?: string
  }
  EOF
  tsc --declaration --emitDeclarationOnly account.ts
  cat account.d.ts
```

```task
id: read-map-signature
title: Read a full signature from its declaration
goal: |
  Work in `~/lab/declaration-files/reading`. Write `clamp.ts` with one exported function, `export function clamp(n: number, lo: number, hi: number): number`, whose body returns `Math.max(lo, Math.min(hi, n))`. Emit its declaration with `--declaration --emitDeclarationOnly`.

  The check runs `tsc --declaration --emitDeclarationOnly clamp.ts` and then looks in `clamp.d.ts` for this line, the full signature with the three number parameters and the `number` return type:

  ```
  export declare function clamp(n: number, lo: number, hi: number): number;
  ```

  A second check confirms that `Math.max` does not appear in `clamp.d.ts`, because the body is gone.
setup: |
  mkdir -p /home/learner/lab/declaration-files/reading
hints:
  - 'Emit with `tsc --declaration --emitDeclarationOnly clamp.ts`.'
  - 'The emitted line starts with `export declare function clamp`.'
  - 'There is no `return` line in the `.d.ts`.'
checks:
  - name: The declaration shows the full signature
    run: 'cd /home/learner/lab/declaration-files/reading && tsc --declaration --emitDeclarationOnly clamp.ts && grep -q ''export declare function clamp(n: number, lo: number, hi: number): number;'' clamp.d.ts && echo ok'
    expect: ok
  - name: The body is gone from the declaration
    run: cd /home/learner/lab/declaration-files/reading && test "$(grep -c 'Math.max' clamp.d.ts)" = "0" && echo "no body"
    expect: 'no body'
solution: |
  cd ~/lab/declaration-files/reading
  cat > clamp.ts <<'EOF'
  export function clamp(n: number, lo: number, hi: number): number {
    return Math.max(lo, Math.min(hi, n))
  }
  EOF
  tsc --declaration --emitDeclarationOnly clamp.ts
  cat clamp.d.ts
```
