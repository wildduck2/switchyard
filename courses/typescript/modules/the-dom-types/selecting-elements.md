---
id: selecting-elements
title: Selecting elements
summary: "The DOM query methods are typed to hand back exactly what the call can know. `getElementById` returns `HTMLElement | null`; `querySelector` is smarter — a known tag name like `\"button\"` returns `HTMLButtonElement | null`, while a class or attribute selector it cannot analyse returns the general `Element | null`; and `querySelectorAll` returns a typed `NodeListOf`. The common thread is the `| null`: a query can always miss, so the compiler forces you to prove the element is there before you touch it. This lesson reads each return type from the compiler and narrows the `null` away."
minutes: 24
objectives:
  - "Read the return type of `getElementById`, `querySelector` and `querySelectorAll`"
  - "Explain why a tag-name selector yields a specific element type but a class selector does not"
  - "Narrow the `| null` a query returns before using the element"
  - "Iterate a `NodeListOf` with the right element type"
  - "Choose the query that gives the most specific type for the job"
sources:
  - title: "TypeScript Handbook: Everyday Types (narrowing null)"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#null-and-undefined
  - title: "MDN: Document.querySelector"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Document/querySelector
  - title: "MDN: Document.getElementById"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Document/getElementById
resources:
  - title: "MDN: Document.querySelectorAll"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Document/querySelectorAll
    kind: docs
    note: "The all-matches query. Returns a static NodeList; this lesson shows how TypeScript types it as a NodeListOf of the matched element."
  - title: "TypeScript Handbook: Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
    kind: docs
    note: "The chapter behind stripping the null a query returns. A truthiness or equality guard removes the null member before you use the element."
---

## Every query can miss, so every result is nullable

A DOM query looks for an element that may or may not be on the page, so its type always admits failure. `getElementById` is the plainest case — it returns `HTMLElement | null`:

```console runnable
$ mkdir -p ~/lab/the-dom-types/selecting

$ cd ~/lab/the-dom-types/selecting

$ cat > byid.ts <<'EOF'
const probe: number = document.getElementById("main")
EOF

$ tsc --noEmit byid.ts
byid.ts(1,7): error TS2322: Type 'HTMLElement | null' is not assignable to type 'number'.
  Type 'null' is not assignable to type 'number'.
```

That error is a deliberate probe: assigning the result to a `number` forces the compiler to print the type it really is — `HTMLElement | null`. `getElementById` cannot know which element has that id, so it gives the general `HTMLElement`, and the `| null` is there because the id might match nothing. You will use this trick throughout the lesson: *assign to the wrong type to make the compiler tell you the right one.*

## querySelector reads the selector

`querySelector` is cleverer than `getElementById`. When you pass a literal that is a known HTML tag name, it returns that tag's specific element type. When you pass a selector it cannot analyse — a class, an id, an attribute — it falls back to the general `Element`. Probe three at once:

```console runnable
$ cat > query.ts <<'EOF'
const a: number = document.querySelector("button")
const b: number = document.querySelector(".card")
const c: number = document.querySelectorAll("li")
EOF

$ tsc --noEmit query.ts
query.ts(1,7): error TS2322: Type 'HTMLButtonElement | null' is not assignable to type 'number'.
  Type 'null' is not assignable to type 'number'.
query.ts(2,7): error TS2322: Type 'Element | null' is not assignable to type 'number'.
  Type 'null' is not assignable to type 'number'.
query.ts(3,7): error TS2322: Type 'NodeListOf<HTMLLIElement>' is not assignable to type 'number'.
```

Three different answers from one family of methods:

- `querySelector("button")` → `HTMLButtonElement | null`. The string `"button"` is a known tag, so an overload maps it to the button element type.
- `querySelector(".card")` → `Element | null`. A class selector could match any tag, so the compiler cannot be specific; you get the base `Element`. Reaching a more specific type from here is the next lesson in this module.
- `querySelectorAll("li")` → `NodeListOf<HTMLLIElement>`. The all-matches query returns a typed list — and notice there is no `| null`: a `querySelectorAll` that matches nothing returns an *empty* list, not `null`.

```quiz
id: sel-tag-vs-class
question: "`document.querySelector(\"input\")` returns `HTMLInputElement | null`, but `document.querySelector(\".name\")` returns `Element | null`. Why the difference?"
options:
  - text: "`\"input\"` is a known tag name, so an overload maps it to the specific element type; a class selector could match any tag, so the compiler falls back to `Element`"
    correct: true
  - "`.name` is an invalid selector"
  - "Class selectors are slower, so they return a wider type"
  - "`querySelector` always returns `Element`; the input case is a bug"
explain: "`querySelector` has overloads keyed on literal tag names. A tag like `\"input\"` resolves to its element type; a class, id or attribute selector matches no particular tag, so the return type is the general `Element`. Both keep the `| null`."
```

## Strip the null before you use it

The `| null` is not a nuisance — it is the compiler refusing to let you dereference an element that might not exist. Try to use the result directly and it stops you:

```console runnable
$ cat > use-bad.ts <<'EOF'
const heading = document.querySelector("h1")
heading.textContent = "Title"
EOF

$ tsc --noEmit use-bad.ts
use-bad.ts(2,1): error TS18047: 'heading' is possibly 'null'.
```

`TS18047` is the null check doing its job: if the page has no `<h1>`, `heading` is `null` and `heading.textContent` would throw at runtime. Narrow it with a truthiness guard — the same narrowing from [[narrowing]] — and the error is gone, with the element safely typed inside the block:

```console runnable
$ cat > use.ts <<'EOF'
const heading = document.querySelector("h1")
if (heading) {
  heading.textContent = "Title"
  console.log("set the heading")
}
EOF

$ tsc --noEmit use.ts

$ echo "exit $?"
exit 0
```

Inside `if (heading)`, the `null` is ruled out, so `heading` is a plain `HTMLHeadingElement` and `textContent` is available. This early guard is the idiomatic shape of DOM code: query, check, then use. (The non-null assertion `heading!` exists too, from [[type-guards-and-assertions]], but it only silences the check — a real `if` is safer when the element can truly be absent.)

## Iterating all the matches

`querySelectorAll` hands back a `NodeListOf<T>`, which is iterable, so a `for...of` walks it with each node typed as `T`:

```console runnable
$ cat > all.ts <<'EOF'
const items = document.querySelectorAll("li")
for (const item of items) {
  console.log(item.textContent)
}
EOF

$ tsc --noEmit all.ts

$ echo "exit $?"
exit 0
```

Each `item` is an `HTMLLIElement`, so `textContent` type-checks without a cast — the element type rode along inside the `NodeListOf`. A `querySelectorAll(".card")` with a class selector would give `NodeListOf<Element>`, the same fallback you saw for the single query.

```quiz
id: sel-null-strip
question: "`const el = document.querySelector(\"h1\")` then `el.textContent = \"x\"` gives `TS18047: 'el' is possibly 'null'`. What is the safe fix?"
options:
  - text: "Guard with `if (el) { el.textContent = \"x\" }` so the null is ruled out inside the block"
    correct: true
  - "Change the selector to an id"
  - "Add `--strictNullChecks false` to the compile"
  - "Nothing — the error is spurious"
explain: "The query can return `null` if no `<h1>` exists. A truthiness guard narrows the type to the element inside the block, which is the safe idiom. Turning off strict null checking hides a real runtime hazard."
```

```mistakes
- **Using a query result without checking for `null`.** Every `getElementById` and `querySelector` can return `null`. Dereferencing it is `TS18047` at compile time and a `TypeError` at runtime. Guard first.
- **Expecting `querySelector(\".thing\")` to be specific.** A class selector returns `Element | null`, not a specific element. Only a literal tag name gets you the specific type.
- **Thinking `querySelectorAll` can be `null`.** It returns an empty `NodeListOf` when nothing matches, never `null`; iterate it directly.
- **Reaching for `el!` by reflex.** The non-null assertion silences the check without making the element exist. When the element can genuinely be absent, an `if` is the honest choice.
```

## Practice

```task
id: sel-narrow
title: Query, narrow, and use
goal: |
  Work in `~/lab/the-dom-types/selecting`. Write `title.ts` that queries `document.querySelector("h1")`, guards the result with an `if`, and inside the block sets its `textContent` to `"Welcome"`. Confirm it type-checks under `tsc --noEmit` — the guard is what makes it clean.
setup: |
  mkdir -p /home/learner/lab/the-dom-types/selecting
hints:
  - 'Start from `const heading = document.querySelector("h1")`.'
  - 'Wrap the use in `if (heading) { ... }` to strip the `null`.'
  - 'Without the guard you get `TS18047: possibly null`.'
checks:
  - name: The guarded query type-checks
    run: cd /home/learner/lab/the-dom-types/selecting && tsc --noEmit title.ts && echo clean
    expect: clean
  - name: It narrows with an if guard
    run: cd /home/learner/lab/the-dom-types/selecting && grep -Eq 'if *\( *heading *\)' title.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/the-dom-types/selecting
  cat > title.ts <<'EOF'
  const heading = document.querySelector("h1")
  if (heading) {
    heading.textContent = "Welcome"
  }
  EOF
  tsc --noEmit title.ts && echo clean
```

```task
id: sel-reveal-type
title: Reveal a specific element type
goal: |
  Still in `~/lab/the-dom-types/selecting`, write `probe.ts` with a single line that assigns `document.querySelector("button")` to a `const` typed `number`. Compile it and confirm the compiler's error names the real return type — `HTMLButtonElement | null` — proving the tag-name overload gave you the specific element type.
setup: |
  mkdir -p /home/learner/lab/the-dom-types/selecting
hints:
  - 'Write `const probe: number = document.querySelector("button")`.'
  - 'The compile fails on purpose; capture the error text.'
  - 'Grep the output for `HTMLButtonElement`.'
checks:
  - name: The inferred type is the specific button element
    run: cd /home/learner/lab/the-dom-types/selecting && tsc --noEmit probe.ts 2>&1 | grep -q 'HTMLButtonElement | null' && echo ok
    expect: ok
solution: |
  cd ~/lab/the-dom-types/selecting
  cat > probe.ts <<'EOF'
  const probe: number = document.querySelector("button")
  EOF
  tsc --noEmit probe.ts 2>&1 | grep -q 'HTMLButtonElement | null' && echo ok
```
