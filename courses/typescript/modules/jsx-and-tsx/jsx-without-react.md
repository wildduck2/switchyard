---
id: jsx-without-react
title: "JSX without React"
summary: "JSX is a feature of the TypeScript compiler, not of React — and this lesson proves it by type-checking and running JSX with no React, no `@types/react`, nothing installed. Two pieces are all it takes: a `JSX` namespace that tells the compiler what a tag and an element are, and a factory function that each element compiles into. Here the factory turns elements into an HTML string, so the compiled program prints real markup when you run it. By the end you can read any framework's JSX setup — Preact, Solid, your own — as nothing more than these two pieces supplied by a package instead of by you."
minutes: 26
objectives:
  - "Explain that JSX is a compiler feature independent of React"
  - "Supply a `JSX` namespace so elements type-check with no library"
  - "Write a factory function that each element compiles into"
  - "Compile and run JSX that produces an HTML string, with nothing installed"
  - "Read a framework's JSX integration as a namespace plus a factory"
sources:
  - title: "TypeScript Handbook: JSX — The JSX namespace"
    url: https://www.typescriptlang.org/docs/handbook/jsx.html#the-jsx-namespace
  - title: "TypeScript Handbook: JSX — Configuring JSX"
    url: https://www.typescriptlang.org/docs/handbook/jsx.html#configuring-jsx
  - title: "MDN: Template literals"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Template_literals
resources:
  - title: "Preact docs: TypeScript"
    url: https://preactjs.com/guide/v10/typescript/
    kind: docs
    note: "A production library doing exactly what this lesson does by hand: shipping a `JSX` namespace and a runtime, so you set `jsxImportSource` to `preact` and its elements type-check and run."
  - title: "TypeScript Handbook: JSX — Function component"
    url: https://www.typescriptlang.org/docs/handbook/jsx.html#function-component
    kind: reference
    note: "The rules a factory and namespace must satisfy for components as well as intrinsic tags — useful when you grow a hand-written runtime past plain tags."
---

## JSX is the compiler's, not React's

Every lesson so far leaned on `@types/react`, which can leave the impression that JSX *is* React. It is not. JSX is a syntax the TypeScript compiler knows how to parse and transform, and React is one library that plugs into it. To see that clearly, build a working JSX setup with no React at all — nothing installed — and watch it type-check, compile, and run.

Two pieces are required, and you have met both already:

- a **`JSX` namespace**, so the compiler can type-check the tags (the subject of how JSX is typed);
- a **factory**, the function each element compiles into (the subject of the JSX factory).

Supply both yourself and React becomes unnecessary.

## A factory that builds HTML

Here is the whole thing in one file. The factory `h` takes a tag, its props, and its children and returns an HTML string; the `JSX` namespace tells the compiler that any lowercase tag is allowed and that an element's type is `string`:

```console runnable
$ mkdir -p ~/lab/jsx-and-tsx/no-react

$ cd ~/lab/jsx-and-tsx/no-react

$ cat > mini.tsx <<'EOF'
// A factory of our own: tsc compiles each JSX element to a call of this.
function h(
  tag: string,
  props: Record<string, string> | null,
  ...children: string[]
): string {
  const attrs = props
    ? Object.entries(props).map(([k, v]) => ` ${k}="${v}"`).join("")
    : ""
  return `<${tag}${attrs}>${children.join("")}</${tag}>`
}

// The JSX namespace tells the type checker what a tag and an element are.
namespace JSX {
  export interface IntrinsicElements {
    [tag: string]: Record<string, string>
  }
  export type Element = string
}

const page: JSX.Element = <div class="card">Hello, JSX</div>
console.log(page)
EOF

$ tsc --jsx react --jsxFactory h --noEmit mini.tsx

$ echo "exit $?"
exit 0
```

The type-check passes with nothing installed. `--jsxFactory h` points the emit at `h`; the `namespace JSX` answers every type question — `IntrinsicElements`'s index signature `[tag: string]` means any tag name is valid, and `type Element = string` says a finished element is a string, which matches what `h` returns.

## Compile it and run it

Because the factory is a real function that returns a string, the compiled program does something visible. Emit JavaScript and run it:

```console runnable
$ tsc --jsx react --jsxFactory h --module commonjs --target es2022 --outDir out mini.tsx

$ cat out/mini.js
"use strict";
// A factory of our own: tsc compiles each JSX element to a call of this.
function h(tag, props, ...children) {
    const attrs = props
        ? Object.entries(props).map(([k, v]) => ` ${k}="${v}"`).join("")
        : "";
    return `<${tag}${attrs}>${children.join("")}</${tag}>`;
}
const page = h("div", { class: "card" }, "Hello, JSX");
console.log(page);

$ node out/mini.js
<div class="card">Hello, JSX</div>
```

The JSX element `<div class="card">Hello, JSX</div>` compiled to `h("div", { class: "card" }, "Hello, JSX")`, and running it printed real HTML. No React, no `@types/react`, no `react/jsx-runtime` — just a function and a namespace you wrote. This is the entire mechanism that every JSX framework builds on; the frameworks differ only in what their factory returns (a DOM node, a virtual-DOM object, a reactive signal) and how rich their `JSX` namespace is.

```quiz
id: jwr-two-pieces
question: "What two pieces let JSX type-check and run with no React installed?"
options:
  - text: "A `JSX` namespace (for type-checking) and a factory function (for the emitted calls)"
    correct: true
  - "`@types/react` and the `react` package"
  - "The `--jsx preserve` flag and a bundler"
  - "A `.d.ts` file and the DOM lib"
explain: "The `JSX` namespace answers the compiler's type questions about tags and elements; the factory is the function each element compiles into. Supply both and no library is needed — which is exactly what a framework's JSX runtime provides for you."
```

## Reading a framework's JSX setup

Once you have built this by hand, a framework's JSX integration stops being mysterious. When Preact asks you to set `jsxImportSource` to `preact`, it is handing the compiler its own `JSX` namespace (so `<div>` type-checks against Preact's attribute types) and its own `jsx`/`jsxs` factory in `preact/jsx-runtime` (so each element compiles into a Preact virtual-DOM node instead of a string). Solid does the same with a factory that produces reactive DOM. The automatic-runtime path from the previous lesson is just the packaged version of what you did here: instead of a local `namespace JSX` and a `--jsxFactory`, the package exports the namespace and the `jsx` functions, and `jsxImportSource` points at it.

That is the payoff of doing it the hard way once. JSX is a small, general feature — parse the tags, call a factory, check against a namespace — and React is one configuration of it. You can now target any of them, or write your own, by supplying the two pieces.

```mistakes
- **Believing JSX requires React.** It requires a `JSX` namespace and a factory. React supplies both, but so can you, or Preact, or Solid.
- **Supplying a factory but no `JSX` namespace.** The emit works, but type-checking falls back to `TS7026` (no `JSX.IntrinsicElements`). You need both pieces.
- **Expecting `node mini.tsx` to run the JSX directly.** Node's type stripping does not transform JSX. Compile with `tsc` (or a tool that does the JSX transform) first, then run the `.js`.
- **Giving `Element` a type the factory does not return.** If `type Element = string` but the factory returns an object, callers that rely on the element type will be wrong. Keep the namespace and the factory in agreement.
```

## Practice

```task
id: jwr-build-runtime
title: Build a tiny JSX runtime of your own
goal: |
  Work in `~/lab/jsx-and-tsx/no-react`. With nothing installed, write `render.tsx` containing:

  - a factory `el(tag: string, props: Record<string, string> | null, ...kids: string[]): string` that returns `<tag>...kids...</tag>` (you may ignore props in the output, or include them),
  - a local `namespace JSX` with an index-signature `IntrinsicElements` and `type Element = string`,
  - a `const out = <p>hi</p>` and a `console.log(out)`.

  Compile it with the classic factory pointed at `el`, then run it. The output must be exactly:

  ```
  <p>hi</p>
  ```
setup: |
  mkdir -p /home/learner/lab/jsx-and-tsx/no-react
hints:
  - 'Point the factory with `--jsxFactory el`, and give `el` a body that returns the markup string.'
  - 'The `namespace JSX` is what makes the element type-check; `type Element = string`.'
  - 'Compile with `tsc --jsx react --jsxFactory el --module commonjs --target es2022 --outDir out render.tsx`, then `node out/render.js`.'
checks:
  - name: It type-checks with no library installed
    run: cd /home/learner/lab/jsx-and-tsx/no-react && tsc --jsx react --jsxFactory el --noEmit render.tsx && echo clean
    expect: clean
  - name: Compiling and running it prints the markup
    run: cd /home/learner/lab/jsx-and-tsx/no-react && tsc --jsx react --jsxFactory el --module commonjs --target es2022 --outDir out render.tsx && node out/render.js
    expect: "<p>hi</p>"
solution: |
  cd ~/lab/jsx-and-tsx/no-react
  cat > render.tsx <<'EOF'
  function el(tag: string, props: Record<string, string> | null, ...kids: string[]): string {
    return `<${tag}>${kids.join("")}</${tag}>`
  }
  namespace JSX {
    export interface IntrinsicElements {
      [tag: string]: Record<string, string>
    }
    export type Element = string
  }
  const out = <p>hi</p>
  console.log(out)
  EOF
  tsc --jsx react --jsxFactory el --noEmit render.tsx
  tsc --jsx react --jsxFactory el --module commonjs --target es2022 --outDir out render.tsx
  node out/render.js
```
