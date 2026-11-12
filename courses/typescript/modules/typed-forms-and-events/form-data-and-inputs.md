---
id: form-data-and-inputs
title: Form data and inputs
summary: "A form is a collection of typed inputs, and the DOM gives you two ways to read it: one field at a time through a specific element type, or all of them at once through `FormData`. Both hand you values the compiler insists you check — `querySelector` returns a general `Element` with no `.value`, and `FormData.get` returns `FormDataEntryValue | null`, which is `string | File | null`. This lesson reads a single input with the right element type, pulls a whole form into a `FormData`, narrows what comes out, and runs it in Node to see the real values."
minutes: 25
objectives:
  - "Reach an input's `value` by selecting it as the specific element type"
  - "Build a `FormData` from a form element"
  - "Read a field with `FormData.get` and narrow its `string | File | null` result"
  - "Iterate a form's entries with their types"
  - "Reach named controls through `form.elements`"
sources:
  - title: "MDN: FormData"
    url: https://developer.mozilla.org/en-US/docs/Web/API/FormData
  - title: "MDN: HTMLFormElement"
    url: https://developer.mozilla.org/en-US/docs/Web/API/HTMLFormElement
  - title: "TypeScript Handbook: DOM Manipulation"
    url: https://www.typescriptlang.org/docs/handbook/dom-manipulation.html
resources:
  - title: "MDN: FormData.get()"
    url: https://developer.mozilla.org/en-US/docs/Web/API/FormData/get
    kind: reference
    note: "Returns the first value for a name as a string or File, or null if the name is not present — the `FormDataEntryValue | null` this lesson narrows."
  - title: "MDN: HTMLInputElement"
    url: https://developer.mozilla.org/en-US/docs/Web/API/HTMLInputElement
    kind: reference
    note: "The element type whose `value` property is a string — what you reach when you select an input as `HTMLInputElement` rather than the general `Element`."
---

## One input, the right type

To read an input's `value`, you have to hold the input as its specific element type. A bare `querySelector` gives you the general `Element`, which has no `value` — the compiler stops you:

```console runnable
$ mkdir -p ~/lab/typed-forms-and-events/forms

$ cd ~/lab/typed-forms-and-events/forms

$ cat > generic.ts <<'EOF'
const field = document.querySelector("#email")!
const value: string = field.value
EOF

$ tsc --noEmit generic.ts
generic.ts(2,29): error TS2339: Property 'value' does not exist on type 'Element'.
```

`querySelector("#email")` returns `Element | null`; the `!` drops the `null`, leaving `Element`, and `Element` has no `value`. The fix is to tell `querySelector` what you are selecting, through its type parameter:

```console runnable
$ cat > typed.ts <<'EOF'
const field = document.querySelector<HTMLInputElement>("#email")!
const value: string = field.value
console.log(value.length)
EOF

$ tsc --noEmit typed.ts

$ echo "exit $?"
exit 0
```

With `querySelector<HTMLInputElement>`, `field` is `HTMLInputElement`, and `.value` is there, typed `string`. (For a tag selector like `querySelector("input")` the DOM lib infers `HTMLInputElement` for you; the explicit type parameter is for selectors it cannot read, like a class or id.) The full story of element types and when to cast is [[the-dom-types]]'s; here it is enough to know that an input's `value` lives on `HTMLInputElement`, not on `Element`.

```quiz
id: fdi-generic-element
question: "Why does `document.querySelector(\"#email\")!.value` fail to type-check?"
options:
  - text: "`querySelector` with a non-tag selector returns `Element`, which has no `value` property; you need `querySelector<HTMLInputElement>`"
    correct: true
  - "`value` is always `null`"
  - "The `!` operator removes the `value` property"
  - "You must use `getElementById` to read a value"
explain: "A class or id selector gives the general `Element`, and `value` lives on `HTMLInputElement`. Pass the element type as `querySelector<HTMLInputElement>` (or select by tag, which the lib infers) to reach `value`."
```

## The whole form at once: FormData

Reading twelve fields one `querySelector` at a time is tedious. `FormData` reads them all: you build one from a form element, and it collects every named control's value. But what comes back out is deliberately wide. `FormData.get` returns `FormDataEntryValue | null`:

```console runnable
$ cat > fd.ts <<'EOF'
const form = document.querySelector("form")!
const data = new FormData(form)
const raw: string = data.get("email")
EOF

$ tsc --noEmit fd.ts
fd.ts(3,7): error TS2322: Type 'FormDataEntryValue | null' is not assignable to type 'string'.
  Type 'null' is not assignable to type 'string'.
```

`FormDataEntryValue` is `string | File` — a field is text, unless it is a file input, in which case it is a `File`. And the `| null` is there because `get` returns `null` when no field has that name. So you cannot treat `data.get("email")` as a string until you have checked it is one. Narrow it exactly as you would any union:

```console runnable
$ cat > narrow.ts <<'EOF'
const form = document.querySelector("form")!
const data = new FormData(form)
const entry = data.get("email")
if (typeof entry === "string") {
  console.log(entry.trim())
}
EOF

$ tsc --noEmit narrow.ts

$ echo "exit $?"
exit 0
```

Inside the `typeof entry === "string"` branch, `entry` is a plain `string` — `null` and `File` are both ruled out — and `.trim()` is available. This is the [[narrowing]] you already know, applied to form input. The next lesson, on validation at the edge, takes it further: a real form needs more than "is it a string," it needs "is it a valid email," and that is validation, not just narrowing.

## FormData at runtime

`FormData` is not browser-only — Node has it as a global too, so you can run the shape of this code and watch the values move. Build one by hand with `append`, read it back, and iterate its entries:

```console runnable
$ cat > fdrun.ts <<'EOF'
const data = new FormData()
data.append("email", "ada@example.com")
data.append("age", "36")

const email = data.get("email")
if (typeof email === "string") {
  console.log("email:", email)
}

for (const [key, value] of data.entries()) {
  console.log(key, "=", value)
}
EOF

$ node fdrun.ts
email: ada@example.com
email = ada@example.com
age = 36
```

Every value went in as a string and came back as one. `entries()` yields `[string, FormDataEntryValue]` pairs — the key is always a string, the value is `string | File` — so iterating a form is fully typed. Note that numbers arrive as strings: `"36"`, not `36`. A form is text at the wire, and turning `"36"` into a real `number` is a conversion you do deliberately, after you have confirmed it is there.

```quiz
id: fdi-get-type
question: "What type does `FormData.get(name)` return?"
options:
  - text: "`FormDataEntryValue | null` — that is `string | File | null`"
    correct: true
  - "`string`, always"
  - "`string | undefined`"
  - "`any`"
explain: "A field is text (`string`) unless it is a file input (`File`), and `get` returns `null` when no field has that name. So the type is `string | File | null`, and you narrow it — usually with `typeof value === \"string\"` — before use."
```

## Named controls through form.elements

A form element also exposes its controls directly, through `form.elements`. Looking one up by name with `namedItem` gives another wide, honest type:

```console runnable
$ cat > elements.ts <<'EOF'
const form = document.querySelector("form")!
const control: string = form.elements.namedItem("email")
EOF

$ tsc --noEmit elements.ts
elements.ts(2,7): error TS2322: Type 'Element | RadioNodeList | null' is not assignable to type 'string'.
  Type 'null' is not assignable to type 'string'.
```

The error names the type exactly: `form.elements.namedItem("email")` is `Element | RadioNodeList | null`. It is `Element` for a single control, `RadioNodeList` when several controls share the name (a group of radio buttons), and `null` when none match. To reach a value you narrow it — `instanceof HTMLInputElement` — just like a target. For most form reading, `FormData` is the simpler path; `form.elements` is there when you need a specific live control rather than a snapshot of values.

```mistakes
- **Reading `.value` off a general `Element`.** `querySelector` with a class or id selector returns `Element`, which has no `value`. Select as `HTMLInputElement` (or by tag) first.
- **Treating `FormData.get` as a string.** It is `string | File | null`. Narrow with `typeof v === \"string\"` before calling string methods, or you get a compile error — and, if you cast past it, a runtime surprise on file inputs.
- **Expecting numbers from a form.** Every form value is text. `get(\"age\")` is `\"36\"`, a string. Convert with `Number(...)` deliberately, after checking the field is present.
- **Forgetting the `| null`.** A name that is not in the form gives `null`, both from `FormData.get` and from `form.elements.namedItem`. Handle the missing case.
```

## Practice

```task
id: fdi-read-input
title: Read an input value through the right type
goal: |
  Work in `~/lab/typed-forms-and-events/forms`. Write `single.ts` that selects an input with id `name` as an `HTMLInputElement` using `document.querySelector<HTMLInputElement>("#name")!`, reads its `.value` into a `const` annotated `string`, and logs the value's length. It must type-check with `tsc --noEmit single.ts`.
setup: |
  mkdir -p /home/learner/lab/typed-forms-and-events/forms
hints:
  - 'Pass the element type as a type parameter: `querySelector<HTMLInputElement>("#name")`.'
  - '`HTMLInputElement.value` is typed `string`.'
  - 'A clean `tsc --noEmit` prints nothing.'
checks:
  - name: It selects as HTMLInputElement and type-checks
    run: cd /home/learner/lab/typed-forms-and-events/forms && tsc --noEmit single.ts && grep -q 'querySelector<HTMLInputElement>' single.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/typed-forms-and-events/forms
  cat > single.ts <<'EOF'
  const field = document.querySelector<HTMLInputElement>("#name")!
  const value: string = field.value
  console.log(value.length)
  EOF
  tsc --noEmit single.ts && grep -q 'querySelector<HTMLInputElement>' single.ts && echo ok
```

```task
id: fdi-formdata-run
title: Build and read a FormData, narrowing what comes out
goal: |
  Still in `~/lab/typed-forms-and-events/forms`, write `collect.ts` that builds a `FormData`, appends `"city"` as `"Paris"` and `"year"` as `"1889"`, reads `city` back with `get`, and — only after narrowing it with `typeof city === "string"` — prints it.

  Run it with `node collect.ts`. The output must be exactly:

  ```
  city: Paris
  ```
setup: |
  mkdir -p /home/learner/lab/typed-forms-and-events/forms
hints:
  - '`new FormData()` with no argument makes an empty one you can `append` to.'
  - '`data.get("city")` is `string | File | null` — narrow with `typeof city === "string"`.'
  - 'Print with `console.log("city:", city)`.'
checks:
  - name: Narrowing is present and the value prints
    run: cd /home/learner/lab/typed-forms-and-events/forms && grep -q 'typeof' collect.ts && node collect.ts
    expect: 'city: Paris'
solution: |
  cd ~/lab/typed-forms-and-events/forms
  cat > collect.ts <<'EOF'
  const data = new FormData()
  data.append("city", "Paris")
  data.append("year", "1889")
  const city = data.get("city")
  if (typeof city === "string") {
    console.log("city:", city)
  }
  EOF
  node collect.ts
```
