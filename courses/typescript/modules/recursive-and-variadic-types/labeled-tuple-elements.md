---
id: labeled-tuple-elements
title: "Labeled tuple elements"
summary: "A tuple position can carry a label — `[start: number, end: number]` — which documents what each slot means and, when the tuple types a function's rest parameter, supplies the name the editor shows for each argument; the label is pure annotation and never changes the type. This lesson labels a tuple, destructures it, types a function's whole `...args` as a labeled tuple so calls are checked position by position, and watches the compiler reject a call with the wrong number of arguments."
minutes: 23
objectives:
  - "Label the positions of a tuple type with `[name: Type, ...]`"
  - "Understand that a label is documentation and does not change the type"
  - "Type a function's rest parameter as a tuple so each argument is checked"
  - "See labels become the argument names the tooling reports"
  - "Read the `TS2554` error for the wrong number of arguments"
sources:
  - title: "TypeScript 4.0 release notes: Labeled Tuple Elements"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-4-0.html#labeled-tuple-elements
  - title: "TypeScript Handbook: Rest Parameters and Spread"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#rest-parameters-and-arguments
resources:
  - title: "TypeScript Handbook: Object Types - Tuple Types"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html#tuple-types
    kind: docs
    note: "The tuple-type reference, including the paragraph on optional elements and labels. Read it for the full grammar of a tuple type beyond what this lesson uses."
  - title: "MDN: Rest parameters"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Functions/rest_parameters
    kind: reference
    note: "The `...args` syntax a labeled tuple types is ordinary JavaScript rest parameters. This is the runtime behaviour the types sit on top of."
---

## Labeling the positions

A tuple type can name each position. `[start: number, end: number]` is the same type as `[number, number]` — two numbers — but the labels `start` and `end` say what each one is for. The label is documentation the compiler carries around; it does not add a property or change assignability.

```console runnable
$ mkdir -p ~/lab/recursive-and-variadic-types

$ cd ~/lab/recursive-and-variadic-types

$ cat > labeled.ts <<'EOF'
type Span = [start: number, end: number]

function width([start, end]: Span): number {
  return end - start
}

const r: Span = [3, 10]
console.log(width(r))
EOF

$ tsc --noEmit labeled.ts

$ node labeled.ts
7
```

`Span` is a two-number tuple with named slots. The function destructures it — the destructuring names `start` and `end` are the programmer's own, independent of the labels — and returns the difference. A `Span` value is just an array of two numbers at runtime, so `[3, 10]` runs and prints `7`. The labels never appear in the emitted JavaScript; they live only in the types.

## Rest parameters are a tuple

Here is where labels earn their keep. A function's rest parameter — the `...args` that collects every remaining argument — has a tuple type. Give it a *labeled* tuple and each argument position gets a name and a type, so the call is checked slot by slot and the editor shows the right label for each argument.

```console runnable
$ cat > restargs.ts <<'EOF'
type DrawArgs = [x: number, y: number, label: string]

function draw(...args: DrawArgs): string {
  const [x, y, label] = args
  return `${label}@(${x},${y})`
}

const point: DrawArgs = [2, 5, "p"]
console.log(draw(...point))
console.log(draw(2, 5, "q"))
EOF

$ tsc --noEmit restargs.ts

$ node restargs.ts
p@(2,5)
q@(2,5)
```

`draw` takes three arguments typed by `DrawArgs`: a number `x`, a number `y`, and a string `label`. You can call it two ways and both type-check — spread a `DrawArgs` tuple value into the call with `draw(...point)`, or pass the three arguments directly with `draw(2, 5, "q")`. The rest-parameter tuple makes "a tuple of arguments" and "a list of arguments" interchangeable: the same type describes both.

## The wrong count is a compile error

Because the parameter list *is* the tuple `[x, y, label]`, calling `draw` with the wrong number of arguments is a type error — the compiler knows exactly how many it requires:

```console runnable
$ cat > restargs-bad.ts <<'EOF'
type DrawArgs = [x: number, y: number, label: string]

function draw(...args: DrawArgs): string {
  const [x, y, label] = args
  return `${label}@(${x},${y})`
}

console.log(draw(2, 5))
EOF

$ tsc --noEmit restargs-bad.ts
restargs-bad.ts(8,13): error TS2554: Expected 3 arguments, but got 2.
```

`TS2554: Expected 3 arguments, but got 2` — the three fixed elements of `DrawArgs` mean exactly three arguments. A labeled tuple of rest parameters gives you arity checking for free: too few or too many arguments is caught before the program runs.

```quiz
id: lte-label-meaning
question: "What does the label in `[start: number, end: number]` do?"
options:
  - text: "Documents each position and names the argument when the tuple types a rest parameter; it does not change the type"
    correct: true
  - "Adds a `start` and `end` property to the tuple object at runtime"
  - "Makes the elements optional"
  - "Forces the elements to be read-only"
explain: "A label is pure annotation. `[start: number, end: number]` is the same type as `[number, number]`; the labels document intent and supply argument names in tooling, but add no runtime property and change nothing about assignability."
```

```quiz
id: lte-rest-tuple
question: "Why is `draw(2, 5)` an error when `draw` is declared `(...args: [x: number, y: number, label: string])`?"
options:
  - text: "The tuple has three fixed elements, so the function requires exactly three arguments"
    correct: true
  - "Rest parameters accept any number of arguments, so this should be allowed"
  - "The arguments are the wrong types"
  - "`draw` must be called with an array, not separate arguments"
explain: "Typing the rest parameter as a three-element tuple fixes the arity at three. The compiler reports `TS2554: Expected 3 arguments, but got 2`. A tuple rest parameter is checked for count as well as for element types."
```

```mistakes
- **Thinking a label changes the type.** `[start: number, end: number]` and `[number, number]` are identical types. If you need different behaviour, change the element types or add optionality (`end?: number`), not the labels.
- **Mixing labeled and unlabeled elements in one tuple.** TypeScript requires a tuple to be either all labeled or all unlabeled. `[x: number, string]` is an error; write `[x: number, y: string]`.
- **Expecting labels at runtime.** Labels are erased with the rest of the types. `JSON.stringify([3, 10])` of a `Span` is `[3,10]`, not `{"start":3,"end":10}`. Use an object type when you want named properties on the value.
- **Forgetting that a rest-parameter tuple fixes the count.** `(...args: [number, number])` is not "zero or more numbers" — it is exactly two. Use `number[]` for a truly variable count, or add optional elements (`[number, number?]`) to allow fewer.
```

## Practice

```task
id: lte-magnitude
title: Type a 3-D vector as a labeled tuple
goal: |
  Work in `~/lab/recursive-and-variadic-types`. Write `magnitude.ts` with a type `Vec3 = [x: number, y: number, z: number]` and a function `magnitude(...v: Vec3): number` that destructures `v` and returns `Math.sqrt(x*x + y*y + z*z)`. Call it as `magnitude(2, 3, 6)` and print the result:

  ```
  7
  ```

  (2, 3, 6 is a right-angled triple: the square root of 4 + 9 + 36 is exactly 7.) The labeled tuple names each coordinate and fixes the call at three arguments.
setup: |
  mkdir -p /home/learner/lab/recursive-and-variadic-types
hints:
  - 'The rest parameter is typed `...v: Vec3`, so the function takes exactly three numbers.'
  - 'Destructure with `const [x, y, z] = v` inside the body.'
  - 'Use `Math.sqrt(x * x + y * y + z * z)` and print it.'
checks:
  - name: The file type-checks cleanly
    run: cd /home/learner/lab/recursive-and-variadic-types && tsc --noEmit magnitude.ts && echo clean
    expect: clean
  - name: The rest parameter spreads a tuple
    run: cd /home/learner/lab/recursive-and-variadic-types && grep -q '\.\.\.v' magnitude.ts && echo ok
    expect: ok
  - name: It prints the magnitude
    run: cd /home/learner/lab/recursive-and-variadic-types && node magnitude.ts
    expect: '7'
solution: |
  cd ~/lab/recursive-and-variadic-types
  cat > magnitude.ts <<'EOF'
  type Vec3 = [x: number, y: number, z: number]

  function magnitude(...v: Vec3): number {
    const [x, y, z] = v
    return Math.sqrt(x * x + y * y + z * z)
  }

  console.log(magnitude(2, 3, 6))
  EOF
  tsc --noEmit magnitude.ts
  node magnitude.ts
```

```task
id: lte-spread-call
title: Spread a tuple value into a labeled-rest call
goal: |
  Still in `~/lab/recursive-and-variadic-types`, write `event.ts` with a type `EventArgs = [name: string, at: number]` and a function `format(...e: EventArgs): string` that returns `` `${name}@${at}` ``. Build a value `const tick: EventArgs = ["tick", 5]`, then call `format` **by spreading it** — `format(...tick)` — and print:

  ```
  tick@5
  ```

  The labeled rest tuple lets you store the arguments as a tuple and spread them into the call later.
setup: |
  mkdir -p /home/learner/lab/recursive-and-variadic-types
hints:
  - 'Type the rest parameter `...e: EventArgs` and destructure `const [name, at] = e`.'
  - 'Build the tuple value `const tick: EventArgs = ["tick", 5]`.'
  - 'Call it with the spread form `format(...tick)`, not `format("tick", 5)`.'
checks:
  - name: The file type-checks cleanly
    run: cd /home/learner/lab/recursive-and-variadic-types && tsc --noEmit event.ts && echo clean
    expect: clean
  - name: It spreads the tuple into the call
    run: cd /home/learner/lab/recursive-and-variadic-types && grep -q 'format(\.\.\.tick)' event.ts && echo ok
    expect: ok
  - name: It prints the formatted event
    run: cd /home/learner/lab/recursive-and-variadic-types && node event.ts
    expect: 'tick@5'
solution: |
  cd ~/lab/recursive-and-variadic-types
  cat > event.ts <<'EOF'
  type EventArgs = [name: string, at: number]

  function format(...e: EventArgs): string {
    const [name, at] = e
    return `${name}@${at}`
  }

  const tick: EventArgs = ["tick", 5]
  console.log(format(...tick))
  EOF
  tsc --noEmit event.ts
  node event.ts
```
