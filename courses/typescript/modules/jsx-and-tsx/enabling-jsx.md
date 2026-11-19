---
id: enabling-jsx
title: "Enabling JSX"
summary: "JSX is the syntax that looks like XML, such as `<h1>Hello</h1>`, written inside code. TypeScript does not read it until you ask. The `--jsx` flag turns the parsing on, the file must be named `.tsx`, and a set of types must be in scope to give the tags meaning. This lesson turns JSX on and compares the three emit modes. `preserve` keeps the JSX for a later tool, `react-jsx` compiles to the automatic runtime, and `react` compiles to the classic `createElement` call. It also shows why JSX belongs in a `.tsx` file and not a `.ts` file, and why the old angle-bracket type cast does not work there, so `as` takes its place."
minutes: 26
objectives:
  - "Turn JSX parsing on with the `jsx` compiler option and the `.tsx` extension"
  - "Read the `TS17004` error that means the flag is missing"
  - "Tell the three emit modes `preserve`, `react-jsx` and `react` apart by their output"
  - "Explain why JSX must live in a `.tsx` file, not a `.ts` file"
  - "Use `as` for a type assertion in a `.tsx` file, where `<T>value` is unavailable"
sources:
  - title: "TypeScript Handbook: JSX"
    url: https://www.typescriptlang.org/docs/handbook/jsx.html
  - title: "TSConfig Reference: jsx"
    url: https://www.typescriptlang.org/tsconfig/#jsx
  - title: "React docs: Writing Markup with JSX"
    url: https://react.dev/learn/writing-markup-with-jsx
resources:
  - title: "TSConfig Reference: jsxImportSource"
    url: https://www.typescriptlang.org/tsconfig/#jsxImportSource
    kind: reference
    note: "The option that names the package that the automatic runtime imports from. The default is `react`, which is why `react-jsx` emits an import from `react/jsx-runtime`. The lesson on the JSX factory returns to this."
  - title: "React blog: Introducing the New JSX Transform"
    url: https://react.dev/blog/2020/09/22/introducing-the-new-jsx-transform
    kind: docs
    note: "The write-up of the automatic runtime that `react-jsx` targets. It explains why a JSX element no longer needs `React` in scope and what the compiled output imports instead."
---

## JSX needs a flag and a file extension

JSX is syntax that looks like HTML written inside your program, such as `<h1>Hello</h1>`. It is not part of JavaScript or of plain TypeScript, so by default the compiler does not understand it. Two things switch it on. The file must have the `.tsx` extension, and the `--jsx` compiler flag must name a mode. Leave the flag off, and the compiler refuses:

```console runnable
$ mkdir -p ~/lab/jsx-and-tsx/enabling

$ cd ~/lab/jsx-and-tsx/enabling

$ cat > ui.tsx <<'EOF'
export function Hello(props: { name: string }) {
  return <h1 className="title">Hello, {props.name}</h1>
}
EOF

$ tsc --noEmit ui.tsx
ui.tsx(2,10): error TS7026: JSX element implicitly has type 'any' because no interface 'JSX.IntrinsicElements' exists.
ui.tsx(2,10): error TS17004: Cannot use JSX unless the '--jsx' flag is provided.
ui.tsx(2,51): error TS7026: JSX element implicitly has type 'any' because no interface 'JSX.IntrinsicElements' exists.
```

The three errors come from two separate requirements. Column 10 of line 2 is the opening `<h1 ...>`, and column 51 is the closing `</h1>`. `TS17004` is the flag itself. Without `--jsx`, the compiler will not accept the angle brackets as JSX. `TS7026`, once for each tag, is about meaning. Even after it reads `<h1>`, the compiler needs a type that says what the tag `h1` is and which attributes it takes. That type lives in a package of declarations, and for React it comes from `@types/react`, so install it first:

```console
$ npm install --no-save @types/react @types/react-dom

added 3 packages, and audited 4 packages in 502ms

found 0 vulnerabilities
```

The three packages are `@types/react`, `@types/react-dom` and `csstype`, which `@types/react` uses for the types of CSS properties. There is no `package.json` in this folder, so npm installs into `~/lab/node_modules`, next to the nearest `package.json` above it. The time and the audited count depend on your machine and on what `~/lab/node_modules` already holds.

`@types/react` carries the `JSX` namespace, the catalog of intrinsic tags such as `h1` and their attributes, and the hooks that you will type later. The lesson on JSX without React later in this module shows that you can supply these types yourself, with no React at all, because JSX is a language feature and not a React feature. With the types installed, name a mode, and the file compiles.

## The three emit modes

The `--jsx` flag takes one of three main values, and each produces different JavaScript. The usual choice today is `react-jsx`, the *automatic runtime*:

```console runnable
$ tsc --jsx react-jsx --module esnext --outDir out-auto ui.tsx

$ cat out-auto/ui.js
import { jsxs as _jsxs } from "react/jsx-runtime";
export function Hello(props) {
    return _jsxs("h1", { className: "title", children: ["Hello, ", props.name] });
}
```

The compiler turned `<h1>...</h1>` into a call to `_jsxs`, imported from `react/jsx-runtime`. `jsxs`, the plural, is the variant for an element with several children, and here the children are the text `"Hello, "` and `props.name`. An element with a single child uses `jsx`. The source file never imported `React`, and the output still works. That is the purpose of the automatic runtime, and it is why this is the mode to use today.

The `react` mode is the *classic runtime*, the way JSX compiled for years:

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

Here each element becomes a `React.createElement(...)` call, so `React` has to be imported and in scope. Leave the import out, and the compiler stops with `TS2874: This JSX tag requires 'React' to be in scope, but it could not be found.` This is the mode that the automatic runtime was designed to replace.

The third mode, `preserve`, compiles nothing away. It strips the types but leaves the JSX as it is, and it emits a `.jsx` file for a later tool, such as a bundler or Babel, to transform:

```console runnable
$ tsc --jsx preserve --module esnext --outDir out-preserve classic.tsx

$ cat out-preserve/classic.jsx
import React from "react";
export function Hello(props) {
    return <h1 className="title">Hello, {props.name}</h1>;
}
```

The output file ends in `.jsx`, and the `<h1>` is still there. You use `preserve` when something later in your build owns the JSX transform, and the only job of TypeScript is to check the types and remove them.

```quiz
id: ej-modes
question: "Under `--jsx react-jsx`, what does the compiled JavaScript for `<h1>Hi</h1>` import?"
options:
  - text: "A `jsx` or `jsxs` function from `react/jsx-runtime`, because `react-jsx` is the automatic runtime"
    correct: true
  - "`React` from `react`, because every mode calls `React.createElement`"
  - "Nothing, because the JSX is left in the output unchanged"
  - "A `createElement` function from `react-dom`, because the DOM package renders elements"
explain: "`react-jsx` is the automatic runtime. It imports `jsx` or `jsxs` from `react/jsx-runtime` and needs no `React` in scope. The classic `react` mode uses `React.createElement`, and `preserve` leaves the JSX in a `.jsx` file."
```

## It must be a .tsx file

The extension matters. In a plain `.ts` file, the compiler reads `<` as a less-than operator or the start of a type argument, never as JSX, and the result is a parse error that looks nothing like the real problem:

```console runnable
$ cat > oops.ts <<'EOF'
const x = <div>hi</div>
EOF

$ tsc --jsx react-jsx --noEmit oops.ts
oops.ts(1,19): error TS1161: Unterminated regular expression literal.
```

`TS1161` is confusing until you know the cause. The compiler tried to parse `<div>hi</div>` as ordinary TypeScript, and at `(1,19)`, the `/` of `</div>`, it started reading `/div>` as a regular expression that never ends. The fix is not to decode the error. It is to rename the file to `.tsx`, which tells the compiler to parse JSX in the first place. JSX goes in `.tsx`, and everything else can stay `.ts`.

## The angle-bracket cast does not work in .tsx

Turning JSX on has a cost. TypeScript has two ways to write a type assertion. One is the `as` form, `value as string`, and the other is the older angle-bracket form, `<string>value`. In a `.tsx` file, the angle-bracket form is impossible, because `<string>` reads as the opening of a JSX element:

```console runnable
$ cat > cast.tsx <<'EOF'
const value: unknown = "hello"
const text = <string>value
EOF

$ tsc --jsx react-jsx --noEmit cast.tsx
cast.tsx(2,15): error TS17008: JSX element 'string' has no corresponding closing tag.
cast.tsx(3,1): error TS1005: '</' expected.
```

`TS17008` at `(2,15)` points at the `<string>` that the compiler read as an opening tag. `TS1005` at `(3,1)` is the end of the file, where the compiler gave up looking for a `</string>` to close it. The angle-bracket cast and JSX cannot both work, so in a `.tsx` file you always use `as`:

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

This is one more reason why most TypeScript code settled on `as` as the one assertion form to teach. It works in every file, `.ts` and `.tsx` alike, while `<T>value` works only where JSX is off. [[type-guards-and-assertions]] taught assertions with `as`, so you already use the form that works here.

```mistakes
- **Forgetting the `--jsx` flag.** JSX in a file with no mode set is `TS17004`. Set `jsx` in your tsconfig once, and every `.tsx` file picks it up.
- **Putting JSX in a `.ts` file.** You get a confusing parse error such as `TS1161`, not a helpful one. Rename the file to `.tsx`.
- **Expecting `react-jsx` to need a `React` import.** The automatic runtime imports from `react/jsx-runtime` by itself. Only the classic `react` mode needs `React` in scope.
- **Writing `<T>value` in a `.tsx` file.** The angle-bracket cast clashes with JSX, so it does not work there. Use `value as T`.
```

## Practice

```task
id: ej-automatic-runtime
title: Emit with the automatic runtime
goal: |
  Work in `~/lab/jsx-and-tsx/enabling`. Write `card.tsx` with a function component `Card` that takes `props: { title: string }` and returns `<article>{props.title}</article>`. Compile it with the automatic runtime to a `.js` file.

  One check runs `tsc --jsx react-jsx --module esnext --outDir out card.tsx` and looks for `react/jsx-runtime` in `out/card.js`.
setup: |
  mkdir -p /home/learner/lab/jsx-and-tsx/enabling
  cd /home/learner/lab/jsx-and-tsx/enabling && npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1
hints:
  - 'A component is a function that returns JSX. Name it with a capital letter.'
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
  Work in `~/lab/jsx-and-tsx/enabling`. Write `classic-card.tsx` that imports `React from "react"` and exports the same `Card` component. Compile it with the classic `react` mode.

  One check runs `tsc --jsx react --module esnext --outDir out-classic classic-card.tsx` and looks for `React.createElement` in `out-classic/classic-card.js`.
setup: |
  mkdir -p /home/learner/lab/jsx-and-tsx/enabling
  cd /home/learner/lab/jsx-and-tsx/enabling && npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1
hints:
  - 'Start the file with `import React from "react"`.'
  - 'Compile with `tsc --jsx react --module esnext --outDir out-classic classic-card.tsx`.'
  - 'Search the emitted `.js` for `React.createElement` with `grep`.'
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
