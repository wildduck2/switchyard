---
id: how-jsx-is-typed
title: "How JSX is typed"
summary: "When the compiler reads a JSX element it does not guess — it consults a specially named namespace called `JSX`, and everything about how your tags are checked lives inside it. `JSX.Element` is the type every JSX expression has; `JSX.IntrinsicElements` is the catalogue that says which lowercase tags exist and what attributes each one takes, which is why an unknown tag is a real type error. This lesson looks directly at that namespace: where it comes from, what `JSX.Element` and `JSX.IntrinsicElements` are, and how the compiler decides which `JSX` namespace to use."
minutes: 25
objectives:
  - "Explain that the compiler type-checks JSX through a namespace named `JSX`"
  - "Identify `JSX.Element` as the type of every JSX expression"
  - "Read an intrinsic tag's attributes from `JSX.IntrinsicElements`"
  - "Recognize `TS2339` as an unknown tag not found in `JSX.IntrinsicElements`"
  - "Describe how the automatic runtime picks the `JSX` namespace from the import source"
sources:
  - title: "TypeScript Handbook: JSX — The JSX namespace"
    url: https://www.typescriptlang.org/docs/handbook/jsx.html#the-jsx-namespace
  - title: "TypeScript Handbook: JSX — Type Checking"
    url: https://www.typescriptlang.org/docs/handbook/jsx.html#type-checking
  - title: "MDN: HTML elements reference"
    url: https://developer.mozilla.org/en-US/docs/Web/HTML/Element
resources:
  - title: "TypeScript Handbook: JSX — Intrinsic elements"
    url: https://www.typescriptlang.org/docs/handbook/jsx.html#intrinsic-elements
    kind: docs
    note: "The rule that a lowercase tag is looked up as a property of `JSX.IntrinsicElements`, and an uppercase one is resolved as a value in scope. The next lesson builds on exactly this split."
  - title: "DefinitelyTyped: the React JSX types"
    url: https://github.com/DefinitelyTyped/DefinitelyTyped/tree/master/types/react
    kind: reference
    note: "Where the `JSX` namespace you are using actually comes from when you install the React types — the declarations that list every intrinsic tag and its attributes."
---

## A specially named namespace

TypeScript does not have JSX built into the language the way it has `string` or `number`. Instead, when it reads a JSX element, it looks up a namespace that must be named exactly `JSX` and reads the answer to every question from there: what type does an element have, which tags are allowed, what attributes each tag takes. The namespace is supplied by whatever library you are targeting — `@types/react` for React — which is why installing those types is what made JSX type-check in the previous lesson.

You can reach into that namespace yourself. With the React types installed, `React.JSX` is the namespace the automatic runtime uses, and its members are ordinary types you can name:

```console runnable
$ mkdir -p ~/lab/jsx-and-tsx/typed

$ cd ~/lab/jsx-and-tsx/typed

$ npm install --no-save @types/react @types/react-dom
added 7 packages in 2s

$ cat > ns.tsx <<'EOF'
import * as React from "react"

// A JSX expression has the type React.JSX.Element
const heading: React.JSX.Element = <h1>Title</h1>

// An intrinsic tag's attributes come from React.JSX.IntrinsicElements
type AnchorProps = React.JSX.IntrinsicElements["a"]
const href: AnchorProps["href"] = "/home"

export { heading, href }
EOF

$ tsc --jsx react-jsx --noEmit ns.tsx

$ echo "exit $?"
exit 0
```

Both lines type-check. `React.JSX.Element` is a real type you can annotate with, and `React.JSX.IntrinsicElements["a"]` is the type of the attributes an `<a>` tag accepts — indexing it by `"href"` gives the type of the `href` attribute, a `string`. The whole of JSX checking is reading from this one namespace.

## JSX.Element: the type of an element

Every JSX expression — `<h1>Hi</h1>`, `<Card />`, a fragment — has the same type: `JSX.Element`. You can prove it by assigning one to the wrong type and reading the error:

```console runnable
$ cat > eltype.tsx <<'EOF'
const el = <section id="main" />
const n: number = el
EOF

$ tsc --jsx react-jsx --noEmit eltype.tsx
eltype.tsx(2,7): error TS2322: Type 'Element' is not assignable to type 'number'.
```

The compiler reports the type of `el` as `Element` — that is `JSX.Element`, printed with its short name. This is why a function that returns JSX is typed as returning `JSX.Element` (or, in React, `ReactElement`), and why you can store a piece of UI in a variable and pass it around: it is just a value of a known type.

```quiz
id: hjt-element-type
question: "What is the type of the expression `<h1>Hello</h1>` in a `.tsx` file?"
options:
  - text: "`JSX.Element` — every JSX expression has this one type"
    correct: true
  - "`string`, because it renders to HTML text"
  - "`HTMLHeadingElement`, the DOM type for an `h1`"
  - "`any`, until it is rendered"
explain: "A JSX expression's type is `JSX.Element`, taken from the `JSX` namespace. It is not the DOM element type and not a string — it is a description of an element the runtime will later turn into something real."
```

## JSX.IntrinsicElements: the catalogue of tags

The reason `<h1>` is allowed but `<notatag>` is not comes down to one interface: `JSX.IntrinsicElements`. It has a property for every lowercase tag the library knows, and each property's type is that tag's attributes. A tag that is not a property of it simply does not exist as far as the checker is concerned:

```console runnable
$ cat > bad.tsx <<'EOF'
const wrong = <notatag>hi</notatag>
EOF

$ tsc --jsx react-jsx --noEmit bad.tsx
bad.tsx(1,15): error TS2339: Property 'notatag' does not exist on type 'JSX.IntrinsicElements'.
```

`TS2339` is the ordinary "property does not exist" error — the same one you get reading a missing property off any object — because that is literally what is happening: `notatag` is not a property of the `JSX.IntrinsicElements` interface. When you write `<div>`, the compiler finds `div` on that interface, reads its attribute type, and checks the attributes you passed against it. This is the whole mechanism, and the next lesson, on intrinsic versus component elements, builds directly on the lowercase-versus-uppercase rule it implies.

## Which JSX namespace the compiler uses

There is one subtlety worth knowing. There is not always a single global `JSX` namespace; under the automatic runtime the compiler finds the namespace through the **import source**. When `jsx` is `react-jsx`, the compiler reads `jsxImportSource` — `react` by default — and looks for the `JSX` namespace exported from that package's `jsx-runtime`. That is why the modern React types expose `React.JSX` rather than relying on one global: different parts of a program could, in principle, target different JSX libraries, each with its own namespace.

For the classic `react` mode the compiler instead looks for a global `JSX` namespace, which is why classic-mode code needed `import React` to bring that global into play. You rarely have to think about this — install the types, set the mode, and the right namespace is found — but it explains why the error messages talk about `JSX.IntrinsicElements` as though it were a fixed, well-known name: to the compiler, it is.

```quiz
id: hjt-unknown-tag
question: "Why is `<notatag>hi</notatag>` the error `TS2339: Property 'notatag' does not exist on type 'JSX.IntrinsicElements'`?"
options:
  - text: "Lowercase tags are looked up as properties of `JSX.IntrinsicElements`, and `notatag` is not one of them"
    correct: true
  - "`notatag` is a reserved word"
  - "The tag is missing a `className` attribute"
  - "JSX tags must be uppercase"
explain: "`JSX.IntrinsicElements` is an interface whose properties are the known lowercase tags. A tag that is not a property of it produces the ordinary 'property does not exist' error, `TS2339`."
```

```mistakes
- **Thinking JSX is built into TypeScript.** It is not — the compiler reads everything about JSX from a namespace named `JSX`, supplied by a types package like `@types/react`. No types, no checking.
- **Expecting a JSX element to be a DOM node type.** `<h1>` has type `JSX.Element`, not `HTMLHeadingElement`. The DOM type comes later, when the element is rendered; the JSX type describes the element before that.
- **Reading `TS2339` on a tag as a syntax error.** It is a type error: the tag is not a property of `JSX.IntrinsicElements`. Either the tag is misspelled, or it is a component that should be capitalized.
```

## Practice

```task
id: hjt-intrinsic-attr
title: Read an attribute type from the namespace
goal: |
  Work in `~/lab/jsx-and-tsx/typed`. Write `probe.ts` (a plain `.ts` file — no JSX in it) that declares a type alias `InputProps = React.JSX.IntrinsicElements["input"]` and a `const t: InputProps["type"]` assigned the string `"password"`. Confirm it type-checks: the `type` attribute of an `<input>` accepts that string.
setup: |
  mkdir -p /home/learner/lab/jsx-and-tsx/typed
  cd /home/learner/lab/jsx-and-tsx/typed && npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1
hints:
  - 'Import the namespace with `import * as React from "react"`.'
  - 'Index the interface by the tag name: `React.JSX.IntrinsicElements["input"]`.'
  - 'Then index that by `"type"` to get the attribute type.'
checks:
  - name: The attribute type resolves and type-checks
    run: cd /home/learner/lab/jsx-and-tsx/typed && tsc --jsx react-jsx --noEmit probe.ts && echo clean
    expect: clean
solution: |
  cd ~/lab/jsx-and-tsx/typed
  cat > probe.ts <<'EOF'
  import * as React from "react"
  type InputProps = React.JSX.IntrinsicElements["input"]
  const t: InputProps["type"] = "password"
  export { t }
  EOF
  tsc --jsx react-jsx --noEmit probe.ts
```

```task
id: hjt-element-value
title: Store an element in a typed variable
goal: |
  Still in `~/lab/jsx-and-tsx/typed`, write `store.tsx` that assigns a JSX element to a variable annotated `React.JSX.Element`, then logs its `typeof`. Because it is a plain object at runtime (React has not rendered it), compile with the automatic runtime and run the emitted JS.

  The annotated assignment must type-check. (You do not need React installed to *run* it — just to type-check — so the check only confirms it compiles cleanly.)
setup: |
  mkdir -p /home/learner/lab/jsx-and-tsx/typed
  cd /home/learner/lab/jsx-and-tsx/typed && npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1
hints:
  - 'Annotate the variable `const box: React.JSX.Element = <div />`.'
  - 'Import React with `import * as React from "react"`.'
  - 'The check compiles with `tsc --jsx react-jsx --noEmit`.'
checks:
  - name: The element assignment type-checks against JSX.Element
    run: cd /home/learner/lab/jsx-and-tsx/typed && tsc --jsx react-jsx --noEmit store.tsx && echo clean
    expect: clean
solution: |
  cd ~/lab/jsx-and-tsx/typed
  cat > store.tsx <<'EOF'
  import * as React from "react"
  const box: React.JSX.Element = <div id="box" />
  export { box }
  EOF
  tsc --jsx react-jsx --noEmit store.tsx
```
