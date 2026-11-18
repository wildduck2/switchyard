---
id: labeled-tuple-elements
title: "Labeled tuple elements"
summary: "A tuple position can have a label, as in `[start: number, end: number]`. The label documents what each position means, and when the tuple types a function's rest parameter, it supplies the name that the editor shows for each argument. A label never changes the type. This lesson labels a tuple, destructures it, types a function's whole `...args` as a labeled tuple so that calls are checked position by position, reads the parameter names that the labels produce and watches the compiler reject a call with the wrong number of arguments."
minutes: 23
objectives:
  - "Label the positions of a tuple type with `[name: Type, ...]`"
  - "Understand that a label is documentation and does not change the type"
  - "Type a function's rest parameter as a tuple so each argument is checked"
  - "See labels become the parameter names that the compiler and the editor show"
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
    note: "The handbook's reference for tuple types, including optional elements, rest elements and `readonly` tuples, which this lesson does not use."
  - title: "MDN: Rest parameters"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Functions/rest_parameters
    kind: reference
    note: "The reference for JavaScript rest parameters, the `...args` syntax that a labeled tuple types. This is the runtime behavior under the types."
---

## Labeling the positions

A tuple type can name each position. `[start: number, end: number]` is the same type as `[number, number]`, but the labels `start` and `end` say what each number is for. The compiler keeps a label as documentation. A label does not add a property or change assignability.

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

`Span` is a tuple of two numbers with named positions. The function destructures it and returns the difference. The names `start` and `end` in the destructuring are ordinary variable names that happen to match the labels, and any other names would work. At runtime, a `Span` value is an array of two numbers, so `[3, 10]` runs and prints `7`. The labels never appear in the emitted JavaScript, because they exist only in the types.

## Rest parameters are a tuple

Labels are most useful on rest parameters. A function's rest parameter, the `...args` that collects every remaining argument, can have a tuple type. Give it a labeled tuple, and each argument position gets a name and a type. The call is checked position by position, and the editor shows the right name for each argument.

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

`draw` takes three arguments typed by `DrawArgs`, a number `x`, a number `y` and a string `label`. You can call it in two ways, and both type-check. `draw(...point)` spreads a `DrawArgs` tuple value into the call, and `draw(2, 5, "q")` passes the three arguments directly. With a tuple as the rest parameter, a tuple of arguments and a list of arguments are interchangeable, because the same type describes both.

The labels also become the parameter names that the compiler and the editor show. Print the type of `draw` with the usual probe:

```console runnable
$ cat > names.ts <<'EOF'
type DrawArgs = [x: number, y: number, label: string]

function draw(...args: DrawArgs): string {
  const [x, y, label] = args
  return `${label}@(${x},${y})`
}

const probe: string = draw
EOF

$ tsc --noEmit names.ts
names.ts(8,23): error TS2322: Type '(x: number, y: number, label: string) => string' is not assignable to type 'string'.
```

The source declares a single parameter, `...args`, but the compiler prints `draw` as `(x: number, y: number, label: string) => string`. The labels of `DrawArgs` turned the rest parameter into three named parameters. An editor shows the same names when it lists the arguments of a call to `draw`. Without labels, the compiler has no names to use and prints `args_0`, `args_1` and `args_2` instead.

## The wrong count is a compile error

The parameter list is the tuple `[x, y, label]`, so the compiler knows exactly how many arguments `draw` requires, and a call with the wrong number is a type error:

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

`TS2554` reports `Expected 3 arguments, but got 2`, because the three fixed elements of `DrawArgs` mean exactly three arguments. The position `(8,13)` is the start of the call `draw(2, 5)` inside `console.log(...)`. Any tuple as a rest parameter, labeled or not, checks the number of arguments, so too few or too many arguments are caught before the program runs.

```quiz
id: lte-label-meaning
question: "What does the label in `[start: number, end: number]` do?"
options:
  - text: "It documents each position and names the argument when the tuple types a rest parameter, without changing the type"
    correct: true
  - "Adds a `start` and `end` property to the tuple object at runtime"
  - "Makes the elements optional, because a named element may be left out"
  - "Makes the elements read-only, because a label fixes the value"
explain: "A label is only an annotation. `[start: number, end: number]` is the same type as `[number, number]`. The labels document intent and supply argument names in tooling, but they add no runtime property and change nothing about assignability."
```

```quiz
id: lte-rest-tuple
question: "Why is `draw(2, 5)` an error when `draw` is declared `(...args: [x: number, y: number, label: string])`?"
options:
  - text: "The tuple has three fixed elements, so the function requires exactly three arguments"
    correct: true
  - "Rest parameters accept any number of arguments, so this should be allowed"
  - "The arguments have the wrong types, because the second one must be a string"
  - "`draw` must be called with an array, not separate arguments"
explain: "Typing the rest parameter as a three-element tuple fixes the arity at three. The compiler reports `TS2554: Expected 3 arguments, but got 2`. A tuple rest parameter is checked for count as well as for element types."
```

```mistakes
- **Thinking a label changes the type.** `[start: number, end: number]` and `[number, number]` are the same type. If you need different behavior, change the element types or make an element optional, as in `end?: number`, instead of changing the labels.
- **Believing that a tuple must label every element or none.** TypeScript dropped that rule in version 5.2, so `[x: number, string]` compiles. The `Surround` type in the variadic-tuple-types lesson mixes labeled ends with an unlabeled spread. Older guides still quote the old error, `Tuple members must all have names or all not have names`.
- **Expecting labels at runtime.** Labels are erased with the rest of the types. `JSON.stringify([3, 10])` of a `Span` is `[3,10]`, not `{"start":3,"end":10}`. Use an object type when you want named properties on the value.
- **Forgetting that a rest-parameter tuple fixes the count.** `(...args: [number, number])` takes exactly two numbers, not any number of them. Use `number[]` for a variable count, or add an optional element, as in `[number, number?]`, to allow fewer.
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

  The squares 4, 9 and 36 add up to 49, so the result is exactly 7. The labeled tuple names each coordinate and fixes the call at three arguments.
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
  Still in `~/lab/recursive-and-variadic-types`, write `event.ts` with a type `EventArgs = [name: string, at: number]` and a function `format(...e: EventArgs): string` that returns `` `${name}@${at}` ``. Build a value `const tick: EventArgs = ["tick", 5]`, call `format` by spreading it with `format(...tick)` and print the result:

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
