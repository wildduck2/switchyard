---
id: enabling-jsx
title: "Enabling JSX"
summary: "JSX is the XML-looking syntax `<h1>Hello</h1>` embedded in code, and TypeScript will not read it until you ask: the `--jsx` flag turns the parsing on, the file must be named `.tsx`, and a set of types must be in scope to give the tags meaning. This lesson turns JSX on, meets the three emit modes — `preserve` keeps the JSX for a downstream tool, `react-jsx` compiles to the modern automatic runtime, and `react` compiles to the classic `createElement` call — sees why JSX belongs in a `.tsx` and not a `.ts` file, and learns that the old angle-bracket type cast is gone there and `as` takes its place."
minutes: 26
objectives:
  - "Turn JSX parsing on with the `jsx` compiler option and the `.tsx` extension"
  - "Read the `TS17004` error that means the flag is missing"
  - "Tell the three emit modes apart by their output: `preserve`, `react-jsx`, `react`"
  - "Explain why JSX must live in a `.tsx` file, not a `.ts` file"
  - "Use `as` for a type assertion in a `.tsx` file, where `<T>value` is unavailable"
sources:
  - title: "TypeScript Handbook: JSX"
    url: https://www.typescriptlang.org/docs/handbook/jsx.html
  - title: "tsconfig reference: jsx"
    url: https://www.typescriptlang.org/tsconfig/#jsx
  - title: "MDN: Introducing JSX"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Template_literals
resources:
  - title: "tsconfig reference: jsxImportSource"
    url: https://www.typescriptlang.org/tsconfig/#jsxImportSource
    kind: reference
    note: "The option that names the package the automatic runtime imports from. The default is `react`, which is why `react-jsx` emits an import from `react/jsx-runtime`. The factory lesson returns to this."
  - title: "React docs: the new JSX transform"
    url: https://react.dev/blog/2020/09/22/introducing-the-new-jsx-transform
    kind: docs
    note: "The write-up of the automatic runtime that `react-jsx` targets — why a JSX element no longer needs `React` in scope, and what the compiled output imports instead."
---

## JSX needs a flag and a file extension

JSX is syntax that looks like HTML written inside your program: `<h1>Hello</h1>`. It is not part of JavaScript or of plain TypeScript, so by default the compiler does not understand it. Two things switch it on: the file must have the `.tsx` extension, and the `--jsx` compiler flag must name a mode. Leave the flag off and the compiler refuses:

```console runnable
$ mkdir -p ~/lab/jsx-and-tsx/enabling

$ cd ~/lab/jsx-and-tsx/enabling

$ cat > ui.tsx <<'EOF'
export function Hello(props: { name: string }) {
  return <h1 className="title">Hello, {props.name}</h1>
}
EOF

$ tsc --noEmit ui.tsx
ui.tsx(2,10): error TS17004: Cannot use JSX unless the '--jsx' flag is provided.
ui.tsx(2,10): error TS7026: JSX element implicitly has type 'any' because no interface 'JSX.IntrinsicElements' exists.
```

Two diagnostics, two separate requirements. `TS17004` is the flag itself: without `--jsx`, the compiler will not even parse the angle brackets as JSX. `TS7026` is about *meaning*: even once it parses `<h1>`, it needs a type that says what the tag `h1` is and which attributes it takes. That type lives in a package of declarations. For the browser-and-React world it comes from `@types/react`, so install it first:

```console
$ npm install --no-save @types/react @types/react-dom
added 7 packages in 2s
```

`@types/react` carries the `JSX` namespace, the catalogue of intrinsic tags like `h1` and their attributes, and the hooks you will type later. (The later lesson on JSX without React shows that you can supply these types yourself, with no React at all — JSX is a language feature, not a React feature.) With the types installed, name a mode and the file compiles.

## The three emit modes

The `--jsx` flag takes one of three main values, and each produces different JavaScript. The modern default is `react-jsx`, the **automatic runtime**:

```console runnable
$ tsc --jsx react-jsx --module esnext --outDir out-auto ui.tsx

$ cat out-auto/ui.js
import { jsxs as _jsxs } from "react/jsx-runtime";
export function Hello(props) {
    return _jsxs("h1", { className: "title", children: ["Hello, ", props.name] });
}
```

The compiler turned `<h1>...</h1>` into a call to `_jsxs`, imported from `react/jsx-runtime`. (`jsxs`, the plural, is the variant for an element with several children; a single child uses `jsx`.) Notice the source file never imported `React`, and the output still works — that is the whole point of the automatic runtime, and why it is the mode to reach for today.

The `react` mode is the **classic runtime**, the way JSX compiled for years:

```console runnable
$ cat > classic.tsx <<'EOF'
import React from "react"
export function Hello(props: { name: string }) {
  return <h1 className="title">Hello, {props.name}</h1>
}
EOF

$ tsc --jsx react --module esnext --outDir out-classic classic.tsx

$ cat out-classic/classic.js
import React from "react";
export function Hello(props) {
    return React.createElement("h1", { className: "title" },
        "Hello, ",
        props.name);
}
```

Here each element becomes a `React.createElement(...)` call, so `React` has to be imported and in scope — leave the import out and the output references a name that is not there. This is the mode the automatic runtime was designed to replace.

The third mode, `preserve`, compiles nothing away: it strips the types but leaves the JSX untouched, emitting a `.jsx` file for a downstream tool — a bundler or Babel — to transform:

```console runnable
$ tsc --jsx preserve --module esnext --outDir out-preserve classic.tsx

$ cat out-preserve/classic.jsx
import React from "react";
export function Hello(props) {
    return <h1 className="title">Hello, {props.name}</h1>;
}
```

The output file ends in `.jsx`, and the `<h1>` is still there. You use `preserve` when something later in your build pipeline owns the JSX transform and TypeScript's job is only to check types and remove them.

```quiz
id: ej-modes
question: "Under `--jsx react-jsx`, what does the compiled JavaScript for `<h1>Hi</h1>` import?"
options:
  - text: "A `jsx`/`jsxs` function from `react/jsx-runtime`"
    correct: true
  - "`React` from `react`, and calls `React.createElement`"
  - "Nothing — the JSX is left in the output unchanged"
  - "A `createElement` function from `react-dom`"
explain: "`react-jsx` is the automatic runtime: it imports `jsx`/`jsxs` from `react/jsx-runtime` and needs no `React` in scope. The classic `react` mode uses `React.createElement`; `preserve` leaves the JSX in a `.jsx` file."
```

## It must be a .tsx file

The extension is not a formality. In a plain `.ts` file the compiler reads `<` as a less-than operator or the start of a type argument, never as JSX, and the result is a parse error that looks nothing like the real problem:

```console runnable
$ cat > oops.ts <<'EOF'
const x = <div>hi</div>
EOF

$ tsc --jsx react-jsx --noEmit oops.ts
oops.ts(1,19): error TS1161: Unterminated regular expression literal.
```

`TS1161` is baffling until you know the cause: the compiler tried to parse `<div>hi</div>` as ordinary TypeScript and fell into reading `/div` as a regular expression. The fix is never to decode the error — it is to rename the file to `.tsx`, which tells the compiler to parse JSX in the first place. JSX goes in `.tsx`; everything else can stay `.ts`.

## The angle-bracket cast is gone in .tsx

There is a cost to turning JSX on, and it is worth knowing before it surprises you. TypeScript has two ways to write a type assertion: the `as` form, `value as string`, and an older **angle-bracket** form, `<string>value`. In a `.tsx` file the angle-bracket form is impossible — `<string>` reads as the opening of a JSX element:

```console runnable
$ cat > cast.tsx <<'EOF'
const value: unknown = "hello"
const text = <string>value
EOF

$ tsc --jsx react-jsx --noEmit cast.tsx
cast.tsx(2,15): error TS17008: JSX element 'string' has no corresponding closing tag.
```

`TS17008` is the compiler looking for `</string>` to close what it thinks is a JSX tag. The angle-bracket cast and JSX cannot coexist, so in a `.tsx` file you always use `as`:

```console runnable
$ cat > cast2.tsx <<'EOF'
const value: unknown = "hello"
const text = value as string
console.log(text.toUpperCase())
EOF

$ tsc --jsx react-jsx --noEmit cast2.tsx

$ echo "exit $?"
exit 0
```

This is one more reason the ecosystem settled on `as` as the one assertion form to teach: it works in every file, `.ts` and `.tsx` alike, while `<T>value` works only where JSX is off. If you learned assertions in [[type-guards-and-assertions]] with `as`, you are already holding the form that survives here.

```mistakes
- **Forgetting the `--jsx` flag.** JSX in a file with no mode set is `TS17004`. Set `jsx` in your tsconfig once and every `.tsx` picks it up.
- **Putting JSX in a `.ts` file.** You get a cryptic parse error like `TS1161`, not a helpful one. Rename to `.tsx`.
- **Expecting `react-jsx` to need a `React` import.** The automatic runtime imports from `react/jsx-runtime` itself; only the classic `react` mode needs `React` in scope.
- **Reaching for `<T>value` in a `.tsx` file.** The angle-bracket cast is unavailable there — it collides with JSX. Use `value as T`.
```

## Practice

```task
id: ej-automatic-runtime
title: Emit with the automatic runtime
goal: |
  Work in `~/lab/jsx-and-tsx/enabling`. Write `card.tsx` with a function component `Card` that takes `props: { title: string }` and returns `<article>{props.title}</article>`. Compile it with the automatic runtime to a `.js` file and confirm the output imports from `react/jsx-runtime`.
setup: |
  mkdir -p /home/learner/lab/jsx-and-tsx/enabling
  cd /home/learner/lab/jsx-and-tsx/enabling && npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1
hints:
  - 'A component is a function returning JSX; name it with a capital letter.'
  - 'Compile with `tsc --jsx react-jsx --module esnext --outDir out card.tsx`.'
  - 'Look in `out/card.js` for the `react/jsx-runtime` import.'
checks:
  - name: The emitted JS imports from the automatic runtime
    run: cd /home/learner/lab/jsx-and-tsx/enabling && tsc --jsx react-jsx --module esnext --outDir out card.tsx && grep -q 'react/jsx-runtime' out/card.js && echo ok
    expect: ok
solution: |
  cd ~/lab/jsx-and-tsx/enabling
  cat > card.tsx <<'EOF'
  export function Card(props: { title: string }) {
    return <article>{props.title}</article>
  }
  EOF
  tsc --jsx react-jsx --module esnext --outDir out card.tsx
  cat out/card.js
```

```task
id: ej-classic-emit
title: See the classic createElement call
goal: |
  Still in `~/lab/jsx-and-tsx/enabling`, write `classic-card.tsx` that imports `React from "react"` and exports the same `Card` component. Compile it with the **classic** `react` mode and confirm the output calls `React.createElement`.
setup: |
  mkdir -p /home/learner/lab/jsx-and-tsx/enabling
  cd /home/learner/lab/jsx-and-tsx/enabling && npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1
hints:
  - 'Start the file with `import React from "react"`.'
  - 'Compile with `tsc --jsx react --module esnext --outDir out-classic classic-card.tsx`.'
  - 'Grep the emitted `.js` for `React.createElement`.'
checks:
  - name: The emitted JS calls React.createElement
    run: cd /home/learner/lab/jsx-and-tsx/enabling && tsc --jsx react --module esnext --outDir out-classic classic-card.tsx && grep -q 'React.createElement' out-classic/classic-card.js && echo ok
    expect: ok
solution: |
  cd ~/lab/jsx-and-tsx/enabling
  cat > classic-card.tsx <<'EOF'
  import React from "react"
  export function Card(props: { title: string }) {
    return <article>{props.title}</article>
  }
  EOF
  tsc --jsx react --module esnext --outDir out-classic classic-card.tsx
  cat out-classic/classic-card.js
```
