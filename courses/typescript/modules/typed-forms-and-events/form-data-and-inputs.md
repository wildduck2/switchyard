---
id: form-data-and-inputs
title: Form data and inputs
summary: "A form is a collection of typed inputs, and the DOM gives you two ways to read it, one field at a time through a specific element type, or all of them at once through `FormData`. Both hand you values that the compiler makes you check. `querySelector` returns a general `Element` with no `.value`, and `FormData.get` returns `FormDataEntryValue | null`, which is `string | File | null`. This lesson reads a single input with the right element type, pulls a whole form into a `FormData` and narrows what comes out. Then it runs the code in Node to show the real values."
minutes: 25
objectives:
  - "Reach the `value` of an input by selecting it as the specific element type"
  - "Build a `FormData` from a form element"
  - "Read a field with `FormData.get` and narrow its `string | File | null` result"
  - "Iterate the entries of a form with their types"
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
    note: "How `get` returns the first value for a name as a string or a `File`, or `null` if the name is not present, the `FormDataEntryValue | null` that this lesson narrows."
  - title: "MDN: HTMLInputElement"
    url: https://developer.mozilla.org/en-US/docs/Web/API/HTMLInputElement
    kind: reference
    note: "The element type whose `value` property is a string, which you reach when you select an input as `HTMLInputElement` rather than the general `Element`."
---

## One input, the right type

To read the `value` of an input, you have to hold the input as its specific element type. A bare `querySelector` gives you the general `Element`, which has no `value`, so the compiler stops you:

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

The error at `(2,29)` points at `value`. `querySelector("#email")` returns `Element | null`, the `!` drops the `null` and leaves `Element`, and `Element` has no `value`. The fix is to tell `querySelector` what you are selecting, through its type parameter:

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

`tsc` prints nothing, and `echo` prints `exit 0`. With `querySelector<HTMLInputElement>`, `field` is an `HTMLInputElement`, and `.value` is there, typed `string`. For a tag selector such as `querySelector("input")`, the DOM lib infers `HTMLInputElement` for you. The explicit type parameter is for selectors that it cannot read, such as a class or an id. [[the-dom-types]] covers element types and when to cast in full. Here it is enough to know that the `value` of an input lives on `HTMLInputElement`, not on `Element`.

```quiz
id: fdi-generic-element
question: "Why does `document.querySelector(\"#email\")!.value` fail to type-check?"
options:
  - text: "The selector is not a tag, because then `querySelector` returns `Element`, which has no `value`"
    correct: true
  - "The value is missing, because `value` is always `null`"
  - "The `!` is to blame, because it removes the `value` property"
  - "The method is wrong, because only `getElementById` can read a value"
explain: "A class or id selector gives the general `Element`, and `value` lives on `HTMLInputElement`. Pass the element type, as in `querySelector<HTMLInputElement>`, or select by tag, which the lib infers, to reach `value`."
```

## The whole form at once: FormData

Reading twelve fields one `querySelector` at a time is tedious. `FormData` reads them all. You build one from a form element, and it collects the value of every named control. But what comes back out is wide on purpose. `FormData.get` returns `FormDataEntryValue | null`:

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

The error at `(3,7)`, the name `raw`, says that the result may be `null`. `FormDataEntryValue` is `string | File`, because a field is text, unless it is a file input, in which case it is a `File`. The `| null` is there because `get` returns `null` when no field has that name. So you cannot treat `data.get("email")` as a string until you have checked that it is one. Narrow it as you would any union:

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

`tsc` prints nothing, and `echo` prints `exit 0`. Inside the `typeof entry === "string"` branch, `entry` is a plain `string`, because `null` and `File` are both ruled out, and `.trim()` is available. [[narrowing]] covers this kind of check, here applied to form input. The next lesson, on validation at the edge, takes it further. A real form needs to know more than whether a value is a string. It needs to know whether it is a valid email, and that is validation, not only narrowing.

## FormData at runtime

`FormData` is not only for browsers. Node has it as a global too, so you can run the same kind of code and watch the values. Build one by hand with `append`, read it back, and iterate its entries:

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

The first line comes from the narrowed `get`, and the other two come from the loop. Every value went in as a string and came back as one. `entries()` yields `[string, FormDataEntryValue]` pairs, where the key is always a string and the value is `string | File`, so iterating a form is fully typed. Numbers arrive as strings, `"36"` and not `36`. A form sends text, and turning `"36"` into a real `number` is a conversion that you do on purpose, after you have confirmed that the field is there.

```quiz
id: fdi-get-type
question: "What type does `FormData.get(name)` return?"
options:
  - text: "`FormDataEntryValue | null`, because a field is a string or a `File`, or missing"
    correct: true
  - "`string`, because form values are always text"
  - "`string | undefined`, because a missing field is `undefined`"
  - "`any`, because form data is untyped"
explain: "A field is text, a `string`, unless it is a file input, a `File`, and `get` returns `null` when no field has that name. So the type is `string | File | null`, and you narrow it before use, usually with `typeof value === \"string\"`."
```

## Named controls through form.elements

A form element also exposes its controls directly, through `form.elements`. Looking one up by name with `namedItem` gives another wide type:

```console runnable
$ cat > elements.ts <<'EOF'
const form = document.querySelector("form")!
const control: string = form.elements.namedItem("email")
EOF

$ tsc --noEmit elements.ts
elements.ts(2,7): error TS2322: Type 'Element | RadioNodeList | null' is not assignable to type 'string'.
  Type 'null' is not assignable to type 'string'.
```

The error names the type exactly. `form.elements.namedItem("email")` is `Element | RadioNodeList | null`. It is `Element` for a single control, `RadioNodeList` when several controls share the name, as a group of radio buttons does, and `null` when none match. To reach a value, you narrow it with `instanceof HTMLInputElement`, as you do with a target. For most form reading, `FormData` is the simpler path. `form.elements` is there when you need a specific live control rather than a snapshot of values.

```mistakes
- **Reading `.value` from a general `Element`.** `querySelector` with a class or id selector returns `Element`, which has no `value`. Select it as `HTMLInputElement`, or by tag, first.
- **Treating `FormData.get` as a string.** It is `string | File | null`. Narrow with `typeof v === "string"` before calling string methods. Otherwise you get a compile error, and if you cast past it, a surprise at runtime on file inputs.
- **Expecting numbers from a form.** Every form value is text. `get("age")` is `"36"`, a string. Convert it with `Number(...)` on purpose, after checking that the field is present.
- **Forgetting the `| null`.** A name that is not in the form gives `null`, both from `FormData.get` and from `form.elements.namedItem`. Handle the missing case.
```

## Practice

```task
id: fdi-read-input
title: Read an input value through the right type
goal: |
  Work in `~/lab/typed-forms-and-events/forms`. Write `single.ts` that selects an input with id `name` as an `HTMLInputElement`, using `document.querySelector<HTMLInputElement>("#name")!`. Read its `.value` into a `const` annotated `string`, and log the length of the value.

  One check runs `tsc --noEmit single.ts`, which must report no errors, and looks for `querySelector<HTMLInputElement>` in `single.ts`.
setup: |
  mkdir -p /home/learner/lab/typed-forms-and-events/forms
hints:
  - 'Pass the element type as a type parameter, as in `querySelector<HTMLInputElement>("#name")`.'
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
  Work in `~/lab/typed-forms-and-events/forms`. Write `collect.ts` that builds a `FormData` and appends `"city"` as `"Paris"` and `"year"` as `"1889"`. Read `city` back with `get`, and print it only after narrowing it with `typeof city === "string"`.

  One check looks for `typeof` in `collect.ts` and runs `node collect.ts`, which must print exactly:

  ```
  city: Paris
  ```
setup: |
  mkdir -p /home/learner/lab/typed-forms-and-events/forms
hints:
  - '`new FormData()` with no argument makes an empty one that you can `append` to.'
  - '`data.get("city")` is `string | File | null`, so narrow it with `typeof city === "string"`.'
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
