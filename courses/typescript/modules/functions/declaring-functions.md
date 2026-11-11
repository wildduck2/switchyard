---
id: declaring-functions
title: Declaring functions
summary: "There are three ways to write a function — a declaration, a function expression, and an arrow function — and in TypeScript each one takes the same annotations: a type on every parameter, and an optional type on the return. You annotate the parameters because the compiler has nothing else to read them from, but you usually let it infer the return type, because it can see what you return. This lesson writes all three forms, shows where an annotation is required and where it is noise, and reads the type the compiler gives a function you did not fully annotate."
minutes: 20
objectives:
  - "Write a function three ways: a declaration, an expression, and an arrow"
  - "Annotate every parameter, and know why the compiler cannot infer one"
  - "Let the compiler infer the return type, and read what it inferred"
  - "Recognize the implicit-any error on an unannotated parameter"
  - "Wrap an object literal in parentheses when an arrow returns it"
sources:
  - title: "TypeScript Handbook: More on Functions"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html
  - title: "MDN: Functions guide"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Functions
  - title: "MDN: Arrow function expressions"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Functions/Arrow_functions
resources:
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: docs
    note: "The short version of parameter and return annotations, and the advice to annotate parameters while leaning on inference for the return. The everyday reference for the choices in this lesson."
  - title: "MDN: The function expression"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/function
    kind: reference
    note: "The `function` keyword used as an expression — the second of the three forms here — and how it differs from a declaration in hoisting and naming."
---

## Three ways to write a function

A function can be written three ways, and they differ in syntax, not in what they do. A **declaration** uses the `function` keyword and a name. A **function expression** assigns an unnamed `function` to a variable. An **arrow function** uses `=>` and is the most compact. In every form, each parameter takes a type annotation, and here the return type is annotated too:

```console runnable
$ mkdir -p ~/lab/functions/declaring

$ cd ~/lab/functions/declaring

$ cat > three.ts <<'EOF'
function add(a: number, b: number): number {
  return a + b
}
const sub = function (a: number, b: number): number {
  return a - b
}
const mul = (a: number, b: number): number => a * b
console.log(add(2, 3), sub(5, 1), mul(4, 6))
EOF

$ node three.ts
5 4 24
```

All three are called the same way and return the same kind of value. The arrow form `(a, b) => a * b` has no `function` keyword and no `return` — a single-expression arrow returns that expression automatically. You will reach for arrows constantly, especially for the short callbacks you pass to array methods. Declarations are the clearest for a named, top-level function; function expressions are the least common of the three.

## Annotate the parameters, infer the return

Look again at `add`. The two parameter annotations, `a: number` and `b: number`, are doing real work: a parameter has no value for the compiler to read a type from, so without the annotation the compiler would not know what `a` is. The return annotation, `: number`, is different — the compiler can see that `a + b` is a number, so it already knows. Leave it off and nothing is lost:

```console runnable
$ cat > dbl.ts <<'EOF'
function double(n: number) {
  return n * 2
}
EOF

$ tsc --declaration --emitDeclarationOnly dbl.ts

$ cat dbl.d.ts
declare function double(n: number): number;
```

You wrote no return type, and the compiler inferred `: number` from the body. The rule of thumb carries over from the annotations lesson of [[values-and-primitive-types]]: annotate the parameters, which the compiler cannot infer, and let it work out the return, which it can. An explicit return type earns its place on a public API — where you want the contract pinned down — but on an ordinary function it is noise.

## The implicit-any error

Leave a parameter unannotated under `strict`, and the compiler does not guess — it stops you, because a parameter with no type would silently become `any` and disable checking:

```console runnable
$ cat > greet.ts <<'EOF'
function greet(name) {
  return "Hi " + name
}
EOF

$ tsc --noEmit --strict greet.ts
greet.ts(1,16): error TS7006: Parameter 'name' implicitly has an 'any' type.
```

`TS7006` is the compiler refusing to let a parameter default to `any` behind your back. The fix is to say what `name` is — `name: string`. This error is your reminder that parameters are the one place an annotation is not optional.

```quiz
id: df-why-annotate-params
question: "Why must you annotate a function's parameters but rarely its return type?"
options:
  - text: "A parameter has no value to infer a type from; the return type can be read off what the body returns"
    correct: true
  - "The return type is always `void`"
  - "Parameters are evaluated before the return type"
  - "TypeScript cannot infer any types at all"
explain: "The compiler has nothing to read a parameter's type from, so it must be annotated (or it errors with TS7006 under strict). It can see what the body returns, so it infers the return type on its own."
```

## Arrow functions and the object-literal trap

One syntax wrinkle is worth knowing now. A single-expression arrow returns its expression — but if that expression is an object literal, the `{` is read as the start of a function body, not an object. Wrap the object in parentheses to disambiguate:

```console runnable
$ cat > point.ts <<'EOF'
const makePoint = (x: number, y: number) => ({ x, y })
EOF

$ tsc --declaration --emitDeclarationOnly point.ts

$ cat point.d.ts
declare const makePoint: (x: number, y: number) => {
    x: number;
    y: number;
};
```

`=> ({ x, y })` returns the object `{ x, y }`. Without the parentheses, `=> { x, y }` would be parsed as a function body containing two statements and would return `undefined`. The declaration also shows how the compiler writes a function's type: `(x: number, y: number) => { x: number; y: number; }` — the parameter list, an arrow, and the return type.

```mistakes
- **Leaving a parameter unannotated.** Under `strict` it is a TS7006 error, not a silent `any`. Annotate every parameter.
- **Annotating a return type the compiler would infer.** `function f(): number { return 1 }` where the body is obviously a number is noise. Annotate returns only on a public API you want to pin down.
- **Returning an object from an arrow without parentheses.** `() => { x: 1 }` is a function body, not an object. Write `() => ({ x: 1 })`.
- **Expecting a function expression to be hoisted.** Only declarations are hoisted whole. A `const f = function () {}` is not callable before its line — covered in [[closures-and-scope]].
```

## Practice

```task
id: df-annotate-and-infer
title: Annotate the parameters, let the return infer
goal: |
  Work in `~/lab/functions/declaring`. Write `area.ts` with a function `area` that takes a `number` `w` and a `number` `h`, annotates both parameters, and returns `w * h` with NO return-type annotation. Print `area(4, 5)`:

  ```
  20
  ```

  Then emit a declaration file and confirm the compiler inferred the return type `number` on its own.
setup: |
  mkdir -p /home/learner/lab/functions/declaring
hints:
  - 'Annotate the parameters: `function area(w: number, h: number)`. No return annotation.'
  - 'Print with `console.log(area(4, 5))`.'
  - 'Emit with `tsc --declaration --emitDeclarationOnly area.ts` and read `area.d.ts`.'
checks:
  - name: The function computes the area
    run: cd /home/learner/lab/functions/declaring && node area.ts
    expect: '20'
  - name: The declaration shows an inferred number return type
    run: cd /home/learner/lab/functions/declaring && tsc --declaration --emitDeclarationOnly area.ts && grep -Eq 'area.*number.*number.*number' area.d.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/functions/declaring
  cat > area.ts <<'EOF'
  function area(w: number, h: number) {
    return w * h
  }
  console.log(area(4, 5))
  EOF
  node area.ts
  tsc --declaration --emitDeclarationOnly area.ts
  cat area.d.ts
```
