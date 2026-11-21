---
id: jsx-without-react
title: "JSX without React"
summary: "JSX is a feature of the TypeScript compiler, not of React. This lesson proves it by type-checking and running JSX with no React, no `@types/react` and nothing installed. It takes two pieces, a `JSX` namespace that tells the compiler what a tag and an element are, and a factory function that each element compiles into. Here the factory turns elements into an HTML string, so the compiled program prints real markup when you run it. By the end, you can read the JSX setup of any framework, such as Preact, Solid or your own, as these two pieces supplied by a package instead of by you."
minutes: 26
objectives:
  - "Explain that JSX is a compiler feature independent of React"
  - "Supply a `JSX` namespace so elements type-check with no library"
  - "Write a factory function that each element compiles into"
  - "Compile and run JSX that produces an HTML string, with nothing installed"
  - "Read the JSX setup of a framework as a namespace and a factory"
sources:
  - title: "TypeScript Handbook: JSX, The JSX Namespace"
    url: https://www.typescriptlang.org/docs/handbook/jsx.html#the-jsx-namespace
  - title: "TypeScript Handbook: JSX, Configuring JSX"
    url: https://www.typescriptlang.org/docs/handbook/jsx.html#configuring-jsx
  - title: "MDN: Template literals"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Template_literals
resources:
  - title: "Preact docs: TypeScript"
    url: https://preactjs.com/guide/v10/typescript/
    kind: docs
    note: "A production library that does what this lesson does by hand. It ships a `JSX` namespace and a runtime, so you set `jsxImportSource` to `preact`, and its elements type-check and run."
  - title: "TypeScript Handbook: JSX, Function Component"
    url: https://www.typescriptlang.org/docs/handbook/jsx.html#function-component
    kind: reference
    note: "The rules that a factory and namespace must satisfy for components as well as intrinsic tags. They help when you grow a hand-written runtime beyond plain tags."
---

## JSX belongs to the compiler, not to React

Every lesson so far relied on `@types/react`, which can leave the impression that JSX is React. It is not. JSX is a syntax that the TypeScript compiler knows how to parse and transform, and React is one library that plugs into it. To see that clearly, build a working JSX setup with no React and nothing installed, and watch it type-check, compile and run.

It takes two pieces, and you have met both already:

- A `JSX` namespace lets the compiler type-check the tags. The lesson on how JSX is typed covered it.
- A factory is the function that each element compiles into. The lesson on the JSX factory covered it.

Supply both yourself, and React becomes unnecessary.

## A factory that builds HTML

Here is the whole setup in one file. The factory `h` takes a tag, its props and its children, and returns an HTML string. The `JSX` namespace tells the compiler that any lowercase tag is allowed and that the type of an element is `string`:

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

The type check passes with nothing installed. `--jsxFactory h` points the emitted calls at `h`, and the `namespace JSX` answers every type question. The index signature `[tag: string]` on `IntrinsicElements` means that any tag name is valid. `type Element = string` says that a finished element is a string, which matches what `h` returns.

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

The compiler prints nothing, and `out/mini.js` keeps the comments and the `h` function as written, with the types removed. The JSX element `<div class="card">Hello, JSX</div>` compiled to `h("div", { class: "card" }, "Hello, JSX")`, and running it printed real HTML. There is no React, no `@types/react` and no `react/jsx-runtime`, only a function and a namespace that you wrote. Every JSX framework builds on this mechanism. The frameworks differ only in what their factory returns, such as a DOM node, a virtual DOM object or a reactive signal, and in how rich their `JSX` namespace is.

```quiz
id: jwr-two-pieces
question: "What two pieces let JSX type-check and run with no React installed?"
options:
  - text: "A `JSX` namespace and a factory function, because one type-checks the tags and the other is what they compile to"
    correct: true
  - "`@types/react` and the `react` package, because JSX needs React"
  - "The `--jsx preserve` flag and a bundler, because the compiler cannot transform JSX alone"
  - "A `.d.ts` file and the DOM lib, because the tags are DOM elements"
explain: "The `JSX` namespace answers the type questions that the compiler asks about tags and elements, and the factory is the function that each element compiles into. Supply both, and no library is needed. The JSX runtime of a framework provides the same two pieces for you."
```

## Reading the JSX setup of a framework

Once you have built this by hand, the JSX setup of a framework is easy to read. When Preact asks you to set `jsxImportSource` to `preact`, it hands the compiler its own `JSX` namespace, so `<div>` type-checks against the attribute types of Preact. It also hands over its own `jsx` and `jsxs` factory in `preact/jsx-runtime`, so each element compiles into a Preact virtual DOM node instead of a string. Solid does the same with a factory that produces reactive DOM. The automatic runtime from the previous lesson is the packaged version of what you did here. Instead of a local `namespace JSX` and a `--jsxFactory`, the package exports the namespace and the `jsx` functions, and `jsxImportSource` points at it.

That is why it pays to build it by hand once. JSX is a small, general feature that parses the tags, calls a factory and checks against a namespace, and React is one configuration of it. You can now target any framework, or write your own, by supplying the two pieces.

```mistakes
- **Believing that JSX requires React.** It requires a `JSX` namespace and a factory. React supplies both, but so can you, Preact or Solid.
- **Supplying a factory but no `JSX` namespace.** The emit works, but the type check reports `TS7026`, because there is no `JSX.IntrinsicElements`. You need both pieces.
- **Expecting `node mini.tsx` to run the JSX.** The type stripping in Node does not handle `.tsx` files, so Node reads the file as plain JavaScript and fails with a `SyntaxError` at the first type annotation or tag. Compile with `tsc`, or another tool that transforms JSX, and then run the `.js`.
- **Giving `Element` a type that the factory does not return.** If `type Element = string` but the factory returns an object, the element type misleads every caller that relies on it. Keep the namespace and the factory in agreement.
```

## Practice

```task
id: jwr-build-runtime
title: Build a tiny JSX runtime of your own
goal: |
  Work in `~/lab/jsx-and-tsx/no-react`. With nothing installed, write `render.tsx` containing:

  - a factory `el(tag: string, props: Record<string, string> | null, ...kids: string[]): string` that returns `<tag>...kids...</tag>`, with the props in the output or without them
  - a local `namespace JSX` with an `IntrinsicElements` index signature and `type Element = string`
  - a `const out = <p>hi</p>` and a `console.log(out)`

  One check runs `tsc --jsx react --jsxFactory el --noEmit render.tsx`, which must report no errors. Another compiles `render.tsx` with `--jsxFactory el --module commonjs --target es2022 --outDir out` and runs `node out/render.js`, which must print exactly:

  ```
  <p>hi</p>
  ```
setup: |
  mkdir -p /home/learner/lab/jsx-and-tsx/no-react
hints:
  - 'Point the factory with `--jsxFactory el`, and give `el` a body that returns the markup string.'
  - 'The `namespace JSX` with `type Element = string` is what makes the element type-check.'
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
