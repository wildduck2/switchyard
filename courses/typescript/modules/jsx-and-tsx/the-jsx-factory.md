---
id: the-jsx-factory
title: "The JSX factory"
summary: "JSX compiles to function calls, and you can configure which function it calls. That function is the factory. The classic runtime calls a factory that you name with `jsxFactory`, `React.createElement` by default, and compiles fragments with `jsxFragmentFactory`. The automatic runtime imports its `jsx` and `jsxs` helpers from a package that you name with `jsxImportSource`, `react` by default. This lesson changes both. It points the classic factory at a function `h` and watches the emitted call change. Then it points the automatic runtime at a different package with the `@jsxImportSource` pragma in one file and watches the import change. These options are what let JSX target Preact, Solid or a library of your own."
minutes: 25
objectives:
  - "Explain that JSX compiles to a factory call that you can configure"
  - "Set the classic factory with `jsxFactory` and see the emitted call change"
  - "Name the fragment factory with `jsxFragmentFactory`"
  - "Set the package of the automatic runtime with `jsxImportSource`"
  - "Use the `@jsx` and `@jsxImportSource` pragmas in a single file"
sources:
  - title: "TSConfig Reference: jsxFactory"
    url: https://www.typescriptlang.org/tsconfig/#jsxFactory
  - title: "TSConfig Reference: jsxImportSource"
    url: https://www.typescriptlang.org/tsconfig/#jsxImportSource
  - title: "TypeScript Handbook: JSX, Configuring JSX"
    url: https://www.typescriptlang.org/docs/handbook/jsx.html#configuring-jsx
resources:
  - title: "TSConfig Reference: jsxFragmentFactory"
    url: https://www.typescriptlang.org/tsconfig/#jsxFragmentFactory
    kind: reference
    note: "The companion to `jsxFactory`. It names the function that a fragment `<>...</>` compiles to in classic mode, `React.Fragment` by default."
  - title: "Preact docs: TypeScript"
    url: https://preactjs.com/guide/v10/typescript/
    kind: docs
    note: "A real target for these options other than React. Preact asks you to set `jsxImportSource` to `preact`, so JSX imports from `preact/jsx-runtime` instead."
---

## JSX is a function call

You saw in the first lesson that `<h1>Hi</h1>` compiles to either `React.createElement("h1", ...)` or a `jsx("h1", ...)` call imported from `react/jsx-runtime`. Neither `React.createElement` nor `react` is built into the language. Both are defaults that you can change. The function that JSX turns into is called the *factory*. Change it, and JSX produces calls to any library, or to code that you wrote yourself.

There are two sets of options, one for each runtime.

## The classic factory: jsxFactory

In the classic `react` mode, `jsxFactory` sets the function that each element compiles to, and it defaults to `React.createElement`. Point it at a plain function `h`, and the emitted call changes to match:

```console runnable
$ mkdir -p ~/lab/jsx-and-tsx/factory

$ cd ~/lab/jsx-and-tsx/factory

$ cat > mini.tsx <<'EOF'
function h(
  tag: string,
  props: Record<string, string> | null,
  ...children: string[]
): string {
  return tag
}
namespace JSX {
  export interface IntrinsicElements {
    [tag: string]: Record<string, string>
  }
  export type Element = string
}
const markup = <button type="button">Save</button>
EOF

$ tsc --jsx react --jsxFactory h --module esnext --outDir out mini.tsx

$ cat out/mini.js
"use strict";
function h(tag, props, ...children) {
    return tag;
}
const markup = h("button", { type: "button" }, "Save");
```

The compiler prints nothing, so the file compiled cleanly. Each JSX element is now `h(tag, props, ...children)`, and `<button type="button">Save</button>` became `h("button", { type: "button" }, "Save")`. Two things made this work. `--jsxFactory h` told the compiler which function to call, and the local `namespace JSX` told it how to type-check the elements. The factory controls the emitted code, and the `JSX` namespace controls the types. They are independent, which is why the last lesson of this module can supply both itself and drop React entirely.

A companion option, `jsxFragmentFactory`, sets what a fragment `<>...</>` compiles to, `React.Fragment` by default. The pragma comment `/** @jsx h */` sets the factory for one file and overrides the compiler option, the same way that a pragma can override `jsxImportSource` below.

```quiz
id: tjf-factory
question: "With `--jsx react --jsxFactory h`, what does `<span>hi</span>` compile to?"
options:
  - text: "`h(\"span\", null, \"hi\")`, because the factory is the function that each element calls"
    correct: true
  - "`React.createElement(\"span\", null, \"hi\")`, because the factory option is ignored in classic mode"
  - "`<span>hi</span>` unchanged, because classic mode preserves JSX"
  - "`jsx(\"span\", { children: \"hi\" })`, because every mode uses the `jsx` helper"
explain: "`jsxFactory` replaces the default `React.createElement` with the function that you name, so each element becomes a call to `h`. The `jsx` form of the automatic runtime comes from `jsxImportSource`, a different option."
```

## The package of the automatic runtime: jsxImportSource

The automatic runtime does not call a factory that you name. It imports `jsx`, `jsxs` and `Fragment` from a package, and `jsxImportSource` is the name of that package. It defaults to `react`, which is why `react-jsx` emits `import { jsx } from "react/jsx-runtime"`. Point it at a different package, and the import moves with it. The cleanest way to set it for one file is the `/** @jsxImportSource ... */` pragma:

```console runnable
$ cat > src.tsx <<'EOF'
/** @jsxImportSource tinyjsx */
const node = <button type="button">Save</button>
export { node }
EOF

$ tsc --jsx react-jsx --module esnext --outDir out-src src.tsx
src.tsx(2,14): error TS7026: JSX element implicitly has type 'any' because no interface 'JSX.IntrinsicElements' exists.
src.tsx(2,14): error TS2875: This JSX tag requires the module path 'tinyjsx/jsx-runtime' to exist, but none could be found. Make sure you have types for the appropriate package installed.
src.tsx(2,40): error TS7026: JSX element implicitly has type 'any' because no interface 'JSX.IntrinsicElements' exists.

$ cat out-src/src.js
import { jsx as _jsx } from "tinyjsx/jsx-runtime";
/** @jsxImportSource tinyjsx */
const node = _jsx("button", { type: "button", children: "Save" });
export { node };
```

No package named `tinyjsx` exists yet, so the type check fails. `TS2875` at `(2,14)` says that the compiler looked for the module `tinyjsx/jsx-runtime` and found nothing. With no runtime module, there is no `JSX` namespace either, so `TS7026` appears for the opening `<button>` at `(2,14)` and again for the closing `</button>` at `(2,40)`. Type errors do not stop the emit unless you set `noEmitOnError`, so `tsc` still wrote `out-src/src.js`.

The emitted import now reads `from "tinyjsx/jsx-runtime"` instead of `react/jsx-runtime`. That one setting is how Preact, Solid and other libraries switch a project to their own JSX. The Preact docs ask you to set `jsxImportSource` to `preact`, and every element then resolves and compiles against `preact/jsx-runtime`. For the file above to type-check as well, a package named `tinyjsx` has to exist and export a `jsx-runtime` with the right shape. The next lesson, on JSX without React, builds that package from scratch.

```quiz
id: tjf-import-source
question: "What does `jsxImportSource` control?"
options:
  - text: "The package that the automatic runtime imports `jsx`, `jsxs` and `Fragment` from, because it names the `jsx-runtime` to import"
    correct: true
  - "The factory function in classic mode, because it replaces `React.createElement`"
  - "Whether JSX is emitted or preserved, because it chooses the runtime"
  - "The file extension for JSX, because it sets where JSX is allowed"
explain: "`jsxImportSource` names the package whose `jsx-runtime` the automatic runtime imports from, `react` by default. Setting it to `preact` makes JSX import from `preact/jsx-runtime`. In classic mode, `jsxFactory` sets the factory instead."
```

```mistakes
- **Confusing the two options.** `jsxFactory` names the function to call in the classic `react` mode. `jsxImportSource` names the package to import from in the automatic `react-jsx` mode. Setting the wrong one for your mode does nothing.
- **Expecting `jsxFactory` to supply types.** It only changes the emitted call. The `JSX` namespace, from a types package or your own declaration, is what type-checks the elements.
- **Setting `jsxImportSource` to a package that does not export `jsx-runtime`.** The import does not resolve, and the compiler reports `TS2875`. The target package must provide `jsx`, `jsxs`, `Fragment` and a `JSX` namespace.
```

## Practice

```task
id: tjf-custom-factory
title: Point the classic factory at your own function
goal: |
  Work in `~/lab/jsx-and-tsx/factory`. Write `own.tsx` that declares a function `make(tag: string, props: Record<string, string> | null, ...kids: string[]): string`. Add a local `namespace JSX` with an `IntrinsicElements` index signature and `type Element = string`, and then a `const out = <div id="root">hi</div>`.

  One check compiles it with `tsc --jsx react --jsxFactory make --module esnext --outDir out own.tsx`, which must report no errors, and looks for `make(` in `out/own.js`.
setup: |
  mkdir -p /home/learner/lab/jsx-and-tsx/factory
hints:
  - 'The `namespace JSX` is what type-checks the element, and `make` is what it compiles to.'
  - 'Compile with `tsc --jsx react --jsxFactory make --module esnext --outDir out own.tsx`.'
  - 'Search `out/own.js` for `make(` with `grep`.'
checks:
  - name: The emitted JS calls the custom factory
    run: cd /home/learner/lab/jsx-and-tsx/factory && tsc --jsx react --jsxFactory make --module esnext --outDir out own.tsx && grep -q 'make(' out/own.js && echo ok
    expect: ok
solution: |
  cd ~/lab/jsx-and-tsx/factory
  cat > own.tsx <<'EOF'
  function make(tag: string, props: Record<string, string> | null, ...kids: string[]): string {
    return tag
  }
  namespace JSX {
    export interface IntrinsicElements {
      [tag: string]: Record<string, string>
    }
    export type Element = string
  }
  const out = <div id="root">hi</div>
  EOF
  tsc --jsx react --jsxFactory make --module esnext --outDir out own.tsx
  cat out/own.js
```

```task
id: tjf-import-source-pragma
title: Redirect the automatic runtime with a pragma
goal: |
  Work in `~/lab/jsx-and-tsx/factory`. Write `redir.tsx` whose first line is the pragma `/** @jsxImportSource solid-js */`, followed by a `const btn = <button>Go</button>`. The `solid-js` package is not installed, so compile with `--noCheck`, which emits JS without type-checking.

  One check runs `tsc --jsx react-jsx --noCheck --module esnext --outDir out-redir redir.tsx`, which must report no errors, and looks for `solid-js/jsx-runtime` in `out-redir/redir.js`.
setup: |
  mkdir -p /home/learner/lab/jsx-and-tsx/factory
hints:
  - 'The pragma must be a block comment `/** ... */` at the top of the file.'
  - 'Emit without type-checking with `tsc --jsx react-jsx --noCheck --module esnext --outDir out-redir redir.tsx`.'
  - 'Search the emitted `.js` for `solid-js/jsx-runtime` with `grep`.'
checks:
  - name: The emitted import targets the package in the pragma
    run: cd /home/learner/lab/jsx-and-tsx/factory && tsc --jsx react-jsx --noCheck --module esnext --outDir out-redir redir.tsx && grep -q 'solid-js/jsx-runtime' out-redir/redir.js && echo ok
    expect: ok
solution: |
  cd ~/lab/jsx-and-tsx/factory
  cat > redir.tsx <<'EOF'
  /** @jsxImportSource solid-js */
  const btn = <button>Go</button>
  export { btn }
  EOF
  tsc --jsx react-jsx --noCheck --module esnext --outDir out-redir redir.tsx
  cat out-redir/redir.js
```
