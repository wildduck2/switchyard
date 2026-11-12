---
id: creating-and-mutating-nodes
title: Creating and mutating nodes
summary: "`document.createElement` is typed like `querySelector`: pass a known tag name and you get that tag's specific element — `createElement(\"a\")` is an `HTMLAnchorElement`, not a generic node — so its own properties like `href` are available immediately and a wrong one is caught. This lesson builds nodes with the typed APIs: setting `href`, `textContent`, `classList`, `dataset` and `setAttribute`, then assembling a tree with `append`. It also shows the payoff — the compiler rejects `href` on a `<div>` — and the one place the types stay loose, `dataset`."
minutes: 24
objectives:
  - "Create a specifically-typed element with `document.createElement`"
  - "Set tag-specific properties like `href` with no cast"
  - "Use `textContent`, `classList`, `dataset` and `setAttribute` with their types"
  - "Assemble a node tree with `append`"
  - "Rely on the element type to catch a property that belongs to a different tag"
sources:
  - title: "MDN: Document.createElement"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Document/createElement
  - title: "MDN: Node.appendChild and Element.append"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Element/append
  - title: "MDN: HTMLElement.dataset"
    url: https://developer.mozilla.org/en-US/docs/Web/API/HTMLElement/dataset
resources:
  - title: "MDN: Element.classList"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Element/classList
    kind: docs
    note: "The typed DOMTokenList for class names, with add, remove and toggle. Used here to set a class on a created element."
  - title: "MDN: Element.setAttribute"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Element/setAttribute
    kind: reference
    note: "The general attribute setter. Takes two strings, so unlike a typed property it will not catch a misspelled attribute name — the trade-off this lesson notes."
---

## createElement returns a specific element

Like `querySelector`, `createElement` is overloaded on the tag name, so a known tag gives you its specific element type — not a generic `Node` or `Element`. Probe three:

```console runnable
$ mkdir -p ~/lab/the-dom-types/nodes

$ cd ~/lab/the-dom-types/nodes

$ cat > reveal.ts <<'EOF'
const a: number = document.createElement("a")
const b: number = document.createElement("input")
const c: number = document.createElement("div")
EOF

$ tsc --noEmit reveal.ts
reveal.ts(1,7): error TS2322: Type 'HTMLAnchorElement' is not assignable to type 'number'.
reveal.ts(2,7): error TS2322: Type 'HTMLInputElement' is not assignable to type 'number'.
reveal.ts(3,7): error TS2322: Type 'HTMLDivElement' is not assignable to type 'number'.
```

`createElement("a")` is an `HTMLAnchorElement`, `createElement("input")` an `HTMLInputElement`, `createElement("div")` an `HTMLDivElement`. And unlike a query, there is no `| null` — `createElement` always returns an element. So the specific type is yours straight away, with every property that tag owns.

## Build and mutate with the typed APIs

Because the element is specifically typed, its own properties are available immediately — `href` on an anchor, no cast — and the shared mutation APIs are typed too:

```console runnable
$ cat > build.ts <<'EOF'
const link = document.createElement("a")
link.href = "https://example.com"
link.textContent = "Example"
link.classList.add("external")
link.dataset.role = "nav"
link.setAttribute("target", "_blank")

const list = document.createElement("ul")
const item = document.createElement("li")
item.textContent = "First"
list.append(item)
document.body.append(list)
EOF

$ tsc --noEmit build.ts

$ echo "exit $?"
exit 0
```

Each line is typed:

- `link.href` — a `string` property of `HTMLAnchorElement`, available with no assertion.
- `link.textContent` — a `string | null` on every node; assigning a string is fine.
- `link.classList.add("external")` — `classList` is a typed `DOMTokenList`, so `add`, `remove` and `toggle` are checked.
- `link.dataset.role = "nav"` — `dataset` maps to the element's `data-*` attributes.
- `link.setAttribute("target", "_blank")` — the general setter, two strings.
- `list.append(item)` — `append` accepts nodes (and strings), so building a tree type-checks.

```quiz
id: cmn-createelement-type
question: "What is the type of `document.createElement(\"a\")`?"
options:
  - text: "`HTMLAnchorElement` — the tag name selects the specific element type, with no `| null`"
    correct: true
  - "`Element | null`"
  - "`HTMLElement`"
  - "`Node`"
explain: "`createElement` is overloaded on the literal tag name, so `\"a\"` resolves to `HTMLAnchorElement`. And because it always returns an element, there is no `| null` — unlike a query, which can miss."
```

## The payoff: wrong properties are caught

The specific type is not just convenience — it is a guard. Reach for a property that belongs to a different tag and the compiler stops you, because it knows exactly what kind of element you made:

```console runnable
$ cat > wrong.ts <<'EOF'
const box = document.createElement("div")
box.href = "https://example.com"
EOF

$ tsc --noEmit wrong.ts
wrong.ts(2,5): error TS2339: Property 'href' does not exist on type 'HTMLDivElement'.
```

A `<div>` has no `href`, so `box.href` is `TS2339`. Had `createElement` returned a generic `HTMLElement`, this mistake would compile and quietly set a meaningless property. The tag-specific type catches it at the keystroke.

## Where the types stay loose: dataset

One API is deliberately untyped: `dataset`. It is typed as a `DOMStringMap`, an index signature of `string` to `string | undefined`, so *any* `data-*` name type-checks — the compiler cannot know which `data-` attributes your markup defines:

```console runnable
$ cat > data.ts <<'EOF'
const el = document.createElement("section")
el.dataset.anythingGoesHere = "yes"
const value: string | undefined = el.dataset.somethingElse
console.log(value)
EOF

$ tsc --noEmit data.ts

$ echo "exit $?"
exit 0
```

Both `dataset` names type-check even though neither is declared anywhere, and a read is `string | undefined` because the attribute may be absent. That looseness is the right call for an open-ended bag of attributes, but it means a typo in a `dataset` key is not caught — unlike a real typed property. When the set of data attributes matters, model it with your own type and assign through that.

```quiz
id: cmn-dataset-loose
question: "Why does `el.dataset.anyNameAtAll = \"x\"` type-check for any name, when `el.href` on a `<div>` does not?"
options:
  - text: "`dataset` is a `DOMStringMap` with an index signature, so any key is allowed; `href` is a declared property that exists only on the tags that have it"
    correct: true
  - "`dataset` is `any`"
  - "`data-*` attributes are validated at runtime instead"
  - "It is a compiler bug"
explain: "`dataset` is typed as an index signature from string to `string | undefined`, so every key is valid and a read is possibly `undefined`. Declared properties like `href` are checked against the specific element type, which is why a wrong one is caught."
```

```mistakes
- **Casting the result of `createElement`.** It is already the specific type — `createElement(\"a\")` is an `HTMLAnchorElement`. An `as` here is noise.
- **Expecting `textContent` to be non-null.** It is `string | null` on every node. Assigning a string is fine; reading it back may be `null`.
- **Trusting `dataset` to catch typos.** Its index signature accepts any key, so a misspelled `data-` name compiles. Model the attributes with a real type when they matter.
- **Using `setAttribute` where a typed property exists.** `el.setAttribute(\"href\", url)` works but is unchecked strings; `el.href = url` on an anchor is typed and catches a wrong element.
```

## Practice

```task
id: cmn-build-link
title: Build a typed anchor
goal: |
  Work in `~/lab/the-dom-types/nodes`. Write `make.ts` that creates an anchor with `document.createElement("a")`, sets its `href` to `"https://example.com"`, its `textContent` to `"Home"`, and adds the class `"nav"` with `classList.add`. Confirm it type-checks under `tsc --noEmit` — `href` is available with no cast because the element is an `HTMLAnchorElement`.
setup: |
  mkdir -p /home/learner/lab/the-dom-types/nodes
hints:
  - 'Start from `const link = document.createElement("a")`.'
  - 'Set `link.href`, `link.textContent`, and call `link.classList.add("nav")`.'
  - 'No cast is needed — the element type already has `href`.'
checks:
  - name: The created anchor type-checks
    run: cd /home/learner/lab/the-dom-types/nodes && tsc --noEmit make.ts && echo clean
    expect: clean
  - name: It sets href on the anchor
    run: cd /home/learner/lab/the-dom-types/nodes && grep -q 'link.href' make.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/the-dom-types/nodes
  cat > make.ts <<'EOF'
  const link = document.createElement("a")
  link.href = "https://example.com"
  link.textContent = "Home"
  link.classList.add("nav")
  EOF
  tsc --noEmit make.ts && echo clean
```

```task
id: cmn-wrong-prop
title: Let the type catch a wrong property
goal: |
  Still in `~/lab/the-dom-types/nodes`, write `oops.ts` that creates a `<div>` with `document.createElement("div")` and tries to set `.href` on it. Compile it and confirm the compiler rejects it with `TS2339` — proof the element's specific type guards against a property from a different tag.
setup: |
  mkdir -p /home/learner/lab/the-dom-types/nodes
hints:
  - 'Create the div, then write `box.href = "..."`.'
  - 'The compile fails on purpose; capture the error.'
  - 'Grep the output for `TS2339`.'
checks:
  - name: href on a div is rejected
    run: cd /home/learner/lab/the-dom-types/nodes && tsc --noEmit oops.ts 2>&1 | grep -q 'TS2339' && echo ok
    expect: ok
solution: |
  cd ~/lab/the-dom-types/nodes
  cat > oops.ts <<'EOF'
  const box = document.createElement("div")
  box.href = "https://example.com"
  EOF
  tsc --noEmit oops.ts 2>&1 | grep -q 'TS2339' && echo ok
```
