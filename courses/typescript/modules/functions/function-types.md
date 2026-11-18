---
id: function-types
title: Function types
summary: "A function is a value, so it has a type, and you can write that type on its own. `(a: number, b: number) => number` is a type that names the parameters a function takes and the value it returns, and any function of that shape fits it. This lesson writes a function type for a callback, assigns a matching function to it, and shows the compiler rejecting a function whose parameters or return type do not match. That check is what makes it safe to pass functions around."
minutes: 20
objectives:
  - "Write a function type with the `(params) => return` syntax"
  - "Assign a matching function value to a function type"
  - "Let a callback's parameters be inferred from the expected type"
  - "Type a higher-order function that takes a function as a parameter"
  - "Read the error when a function's shape does not match its type"
sources:
  - title: "TypeScript Handbook: Function Type Expressions"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#function-type-expressions
  - title: "TypeScript Handbook: Call Signatures"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#call-signatures
  - title: "MDN: Callback function"
    url: https://developer.mozilla.org/en-US/docs/Glossary/Callback_function
resources:
  - title: "TypeScript Handbook: More on Functions"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html
    kind: docs
    note: "The full chapter on function types. It covers contextual typing, which is why a callback's parameters need no annotation when the expected type already names them."
  - title: "MDN: Higher-order function"
    url: https://developer.mozilla.org/en-US/docs/Glossary/Higher-order_function
    kind: reference
    note: "A function that takes or returns a function. This lesson is built on that pattern, and so are `map`, `filter` and the other array methods."
---

## A function has a type

Every function value has a type, and you can write that type by itself with the same arrow syntax an arrow function uses: a parameter list, `=>` and the return type. Give it a name with a `type` alias, and any function of that shape can be assigned to it:

```console runnable
$ mkdir -p ~/lab/functions/types

$ cd ~/lab/functions/types

$ cat > binop.ts <<'EOF'
type BinOp = (a: number, b: number) => number
const add: BinOp = (a, b) => a + b
console.log(add(2, 3))
EOF

$ node binop.ts
5
```

`BinOp` is a type meaning "a function taking two numbers and returning a number". The function `(a, b) => a + b` fits it, so the assignment is allowed and `add(2, 3)` is `5`. Notice that `a` and `b` have no annotations. They need none, because `BinOp` already says the parameters are numbers, and the compiler reads their types from that expected type. This is *contextual typing*, and it is why the callbacks you pass to array methods rarely need parameter annotations.

## Higher-order functions

Function types matter because functions are passed to other functions. A function that takes a function as a parameter is a *higher-order function*, and it annotates that parameter with a function type, here written inline:

```console runnable
$ cat > apply.ts <<'EOF'
function applyTwice(fn: (n: number) => number, x: number): number {
  return fn(fn(x))
}
console.log(applyTwice(n => n * 10, 4))
EOF

$ node apply.ts
400
```

`applyTwice` takes a function `fn` of type `(n: number) => number` and a number `x`, and applies `fn` to `x` twice. The call passes `n => n * 10`, whose parameter `n` is again inferred from the expected type, and `4`, so the value goes `4 → 40 → 400`. Array methods such as `map`, `filter` and `reduce` are higher-order functions typed the same way, which is why `[1, 2].map(n => n + 1)` needs no annotation on `n`.

```quiz
id: ft-contextual-typing
question: "In `const add: BinOp = (a, b) => a + b` where `BinOp` is `(a: number, b: number) => number`, why do `a` and `b` need no annotation?"
options:
  - text: "The expected type `BinOp` already says they are numbers, so the compiler reads their types from it"
    correct: true
  - "`a + b` is used in the body, so the compiler infers the parameters from how they are used"
  - "Arrow functions never take parameter annotations, so there is nothing to write"
  - "They default to `any`, which strict mode allows inside an arrow function"
explain: "When a function is written where a function type is expected, the compiler reads the parameter types from that type. This is contextual typing, and it is why callbacks passed to typed higher-order functions need so few annotations."
```

## When the shape does not match

A function type is checked like any other type. Assign a function whose parameters or return type do not match, and the compiler rejects it and explains why:

```console runnable
$ cat > wrongfn.ts <<'EOF'
type BinOp = (a: number, b: number) => number
const wrong: BinOp = (a: string, b: string) => a + b
EOF

$ tsc --noEmit wrongfn.ts
wrongfn.ts(2,7): error TS2322: Type '(a: string, b: string) => string' is not assignable to type 'BinOp'.
  Types of parameters 'a' and 'a' are incompatible.
    Type 'number' is not assignable to type 'string'.
```

`TS2322` is the assignability error again, applied to functions. The value's type, `(a: string, b: string) => string`, does not fit `BinOp`. The indented lines say why: the parameters disagree, because `number` cannot be assigned to `string`, so the function is not a valid `BinOp`. Once `BinOp` names the contract, only functions that honour it get through. The detailed rules for when one function type is assignable to another, such as which parameters and returns may differ and in which direction, are the subject of [[functions-as-types]].

```mistakes
- **Annotating callback parameters the context already types.** Inside a typed higher-order call, the parameters are inferred. `arr.map((n: number) => ...)` is usually redundant. Write `arr.map(n => ...)`.
- **Writing a function type like a function.** The type `(a: number) => number` has a return type after the arrow. Only a function value has a body.
- **Confusing the two arrows.** In a type, `(a: number) => number` means "returns a number". In a value, `(a) => a + 1` means "the body is `a + 1`". The symbol is the same, and its place in a type or a value decides what it means.
- **Assuming any function fits.** The parameter and return types must be compatible, or you get a `TS2322` error. A function type is a contract. To keep the contract while accepting more types, see [[generics]].
```

## Practice

```task
id: ft-mapper
title: Type and use a transform callback
goal: |
  Work in `~/lab/functions/types`. Write `transform.ts` that declares a function type `Mapper` for a function taking a `number` and returning a `number`, then a function `applyAll(fn: Mapper, xs: number[])` that returns `xs.map(fn)`. Call it with a callback that adds `1` and the array `[1, 2, 3]`, and print the result:

  ```
  [ 2, 3, 4 ]
  ```
setup: |
  mkdir -p /home/learner/lab/functions/types
hints:
  - 'Declare the type: `type Mapper = (n: number) => number`.'
  - 'The callback needs no annotation: `applyAll(n => n + 1, [1, 2, 3])`.'
  - 'Node prints a number array as `[ 2, 3, 4 ]` with spaces inside the brackets.'
checks:
  - name: The transform maps every element
    run: cd /home/learner/lab/functions/types && node transform.ts
    expect: '[ 2, 3, 4 ]'
  - name: It declares and uses a named function type
    run: cd /home/learner/lab/functions/types && grep -Eq 'type Mapper' transform.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/functions/types
  cat > transform.ts <<'EOF'
  type Mapper = (n: number) => number
  function applyAll(fn: Mapper, xs: number[]): number[] {
    return xs.map(fn)
  }
  console.log(applyAll(n => n + 1, [1, 2, 3]))
  EOF
  node transform.ts
```
