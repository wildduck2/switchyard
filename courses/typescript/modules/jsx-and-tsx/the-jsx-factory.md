---
id: the-jsx-factory
title: "The JSX factory"
summary: "JSX compiles to function calls, and which function it calls is configurable — that is the factory. The classic runtime calls a factory you name with `jsxFactory` (default `React.createElement`) and closes fragments with `jsxFragmentFactory`; the automatic runtime imports its `jsx`/`jsxs` helpers from a package you name with `jsxImportSource` (default `react`). This lesson changes both: it points the classic factory at a function `h` and watches the emitted call change, and points the automatic runtime at a different package with the per-file `@jsxImportSource` pragma and watches the import change. These knobs are what let JSX target Preact, Solid, or a library of your own."
minutes: 25
objectives:
  - "Explain that JSX compiles to a factory call you can configure"
  - "Set the classic factory with `jsxFactory` and see the emitted call change"
  - "Name the fragment factory with `jsxFragmentFactory`"
  - "Set the automatic runtime's package with `jsxImportSource`"
  - "Use the per-file `@jsx` and `@jsxImportSource` pragmas"
sources:
  - title: "tsconfig reference: jsxFactory"
    url: https://www.typescriptlang.org/tsconfig/#jsxFactory
  - title: "tsconfig reference: jsxImportSource"
    url: https://www.typescriptlang.org/tsconfig/#jsxImportSource
  - title: "TypeScript Handbook: JSX — Configuring JSX"
    url: https://www.typescriptlang.org/docs/handbook/jsx.html#configuring-jsx
resources:
  - title: "tsconfig reference: jsxFragmentFactory"
    url: https://www.typescriptlang.org/tsconfig/#jsxFragmentFactory
    kind: reference
    note: "The companion to `jsxFactory`: the function a fragment `<>...</>` compiles to in classic mode, default `React.Fragment`."
  - title: "Preact docs: TypeScript"
    url: https://preactjs.com/guide/v10/typescript/
    kind: docs
    note: "A real non-React target for these options: how Preact asks you to set `jsxImportSource` to `preact` so JSX imports from `preact/jsx-runtime` instead."
---

## JSX is a function call in disguise

You saw in the first lesson that `<h1>Hi</h1>` compiles to either `React.createElement("h1", ...)` or a `jsx("h1", ...)` call imported from `react/jsx-runtime`. Neither `React.createElement` nor `react` is wired into the language — both are *defaults* you can change. That is the factory: the specific function JSX turns into. Change it and you can make JSX produce calls to any library, or to code you wrote yourself.

There are two sets of knobs, one per runtime.

## The classic factory: jsxFactory

In the classic `react` mode, the function each element compiles to is set by `jsxFactory`, which defaults to `React.createElement`. Point it at a plain function `h` and the emitted call changes to match:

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

Each JSX element is now `h(tag, props, ...children)` — `<button type="button">Save</button>` became `h("button", { type: "button" }, "Save")`. Two things made this work: `--jsxFactory h` told the compiler which function to call, and the local `namespace JSX` told it how to *type-check* the elements. The factory controls the emit; the `JSX` namespace controls the types. They are independent, which is why the last lesson of this module can supply both itself and drop React entirely.

A companion option, `jsxFragmentFactory`, sets what a fragment `<>...</>` compiles to — `React.Fragment` by default. And a per-file comment pragma `/** @jsx h */` sets the factory for one file, overriding the compiler option, the same way a pragma can override `jsxImportSource` below.

```quiz
id: tjf-factory
question: "With `--jsx react --jsxFactory h`, what does `<span>hi</span>` compile to?"
options:
  - text: "`h(\"span\", null, \"hi\")` — the factory is the function each element calls"
    correct: true
  - "`React.createElement(\"span\", null, \"hi\")` — the factory option is ignored in classic mode"
  - "`<span>hi</span>` unchanged"
  - "`jsx(\"span\", { children: \"hi\" })`"
explain: "`jsxFactory` replaces the default `React.createElement` with the function you name, so each element becomes a call to `h`. The automatic runtime's `jsx` form comes from `jsxImportSource`, a different knob."
```

## The automatic runtime's package: jsxImportSource

The automatic runtime does not call a factory you name — it *imports* `jsx`, `jsxs`, and `Fragment` from a package, and `jsxImportSource` is the name of that package. It defaults to `react`, which is why `react-jsx` emits `import { jsx } from "react/jsx-runtime"`. Point it at a different package and the import target moves. The cleanest way to set it for one file is the `/** @jsxImportSource ... */` pragma:

```console runnable
$ cat > src.tsx <<'EOF'
/** @jsxImportSource tinyjsx */
const node = <button type="button">Save</button>
export { node }
EOF

$ tsc --jsx react-jsx --module esnext --outDir out-src src.tsx

$ cat out-src/src.js
import { jsx as _jsx } from "tinyjsx/jsx-runtime";
/** @jsxImportSource tinyjsx */
const node = _jsx("button", { type: "button", children: "Save" });
export { node };
```

The emitted import now reads `from "tinyjsx/jsx-runtime"` instead of `react/jsx-runtime`. That one setting is how Preact, Solid, and other libraries opt a project into their own JSX: Preact's docs ask you to set `jsxImportSource` to `preact`, and every element then resolves and compiles against `preact/jsx-runtime`. For the import above to also *type-check*, a package named `tinyjsx` has to exist and export a `jsx-runtime` with the right shape — exactly what the next lesson, on JSX without React, builds from scratch.

```quiz
id: tjf-import-source
question: "What does `jsxImportSource` control?"
options:
  - text: "The package the automatic runtime imports `jsx`/`jsxs`/`Fragment` from — default `react`, so `react/jsx-runtime`"
    correct: true
  - "The name of the `React.createElement` factory in classic mode"
  - "Whether JSX is emitted or preserved"
  - "The file extension JSX must use"
explain: "`jsxImportSource` names the package whose `jsx-runtime` the automatic runtime imports from. Setting it to `preact` makes JSX import from `preact/jsx-runtime`. The classic factory is set by `jsxFactory` instead."
```

```mistakes
- **Confusing the two knobs.** `jsxFactory` is for the classic `react` mode (the function to call); `jsxImportSource` is for the automatic `react-jsx` mode (the package to import from). Setting the wrong one for your mode does nothing.
- **Expecting `jsxFactory` to supply types.** It only changes the emitted call. The `JSX` namespace, from a types package or your own declaration, is what type-checks the elements.
- **Setting `jsxImportSource` to a package that does not export `jsx-runtime`.** The import will not resolve. The target package must provide `jsx`, `jsxs`, `Fragment`, and a `JSX` namespace.
```

## Practice

```task
id: tjf-custom-factory
title: Point the classic factory at your own function
goal: |
  Work in `~/lab/jsx-and-tsx/factory`. Write `own.tsx` that declares a function `make(tag: string, props: Record<string, string> | null, ...kids: string[]): string` and a local `namespace JSX` (an index-signature `IntrinsicElements` and `type Element = string`), then a `const out = <div id="root">hi</div>`. Compile it with `--jsx react --jsxFactory make` and confirm the emitted JS calls `make(`.
setup: |
  mkdir -p /home/learner/lab/jsx-and-tsx/factory
hints:
  - 'The `namespace JSX` is what type-checks the element; `make` is what it compiles to.'
  - 'Compile with `tsc --jsx react --jsxFactory make --module esnext --outDir out own.tsx`.'
  - 'Grep `out/own.js` for `make(`.'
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
  Still in `~/lab/jsx-and-tsx/factory`, write `redir.tsx` whose first line is the pragma `/** @jsxImportSource solid-js */` followed by a `const btn = <button>Go</button>`. Compile it with `--jsx react-jsx` emitting JS, but do NOT type-check (use `--noCheck` so the missing package is not an error), and confirm the emitted import points at `solid-js/jsx-runtime`.
setup: |
  mkdir -p /home/learner/lab/jsx-and-tsx/factory
hints:
  - 'The pragma must be a block comment `/** ... */` at the very top.'
  - 'Emit without type-checking: `tsc --jsx react-jsx --noCheck --module esnext --outDir out-redir redir.tsx`.'
  - 'Grep the emitted `.js` for `solid-js/jsx-runtime`.'
checks:
  - name: The emitted import targets the pragma's package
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
