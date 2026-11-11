---
id: inferring-function-parts
title: "Inferring function parts"
summary: "A function type has two parts worth capturing — its parameters and its return type — and `infer` reaches both. Put `infer R` in the return position of the pattern `(...args: any[]) => infer R` and you recover what the function returns; put `...args: infer P` in the parameter position and you recover its parameters as a labeled tuple. This lesson builds both from scratch, reads the captured types back, and then shows the two standard-library types — `ReturnType` and `Parameters` — that are defined exactly this way and that you should reach for instead of rewriting them."
minutes: 24
objectives:
  - "Recover a function's return type with `(...args: any[]) => infer R`"
  - "Recover a function's parameters as a tuple with `(...args: infer P) => any`"
  - "Capture a single parameter by position with `infer`"
  - "Use the built-in `ReturnType` and `Parameters`, which are defined this way"
  - "Combine a captured parameter tuple with a spread call at runtime"
sources:
  - title: "TypeScript Handbook: Inferring Within Conditional Types"
    url: https://www.typescriptlang.org/docs/handbook/2/conditional-types.html#inferring-within-conditional-types
  - title: "TypeScript Handbook: The ReturnType and Parameters utilities"
    url: https://www.typescriptlang.org/docs/handbook/utility-types.html#returntypetype
resources:
  - title: "TypeScript Handbook: More on Functions"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html
    kind: docs
    note: "Function types — parameters, rest parameters, return types — the raw material these patterns take apart. If a signature here is unfamiliar, this chapter is where functions are typed in the first place."
  - title: "MDN: Spread syntax"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Spread_syntax
    kind: reference
    note: "The runtime `f(...args)` that pairs with a captured `Parameters` tuple. The last example spreads a tuple typed by `Parameters` straight into the call."
---

## Capturing the return type

The most common thing to pull out of a function type is what it returns. The pattern is a function signature with `infer R` in the return position: `F extends (...args: any[]) => infer R ? R : never`. The parameter list is `...args: any[]` — a signature that accepts any function — and `infer R` captures whatever follows the arrow:

```console runnable
$ mkdir -p ~/lab/infer-and-inference

$ cd ~/lab/infer-and-inference

$ cat > ret.ts <<'EOF'
type Return<F> = F extends (...args: any[]) => infer R ? R : never
const a: Return<() => number> = "x"
const b: Return<(n: number) => string> = 1
EOF

$ tsc --noEmit ret.ts
ret.ts(2,7): error TS2322: Type 'string' is not assignable to type 'number'.
ret.ts(3,7): error TS2322: Type 'string' is not assignable to type 'number'.
```

Both results come straight from the arrow: `Return<() => number>` captured `number`, and `Return<(n: number) => string>` captured `string`, so assigning a string to the first and a number to the second both fail. The parameters of the function being inspected do not matter here — `...args: any[]` accepts any of them — because the pattern only cares about the return slot.

```quiz
id: fn-return
question: "What is `Return<(a: string) => boolean>` for `type Return<F> = F extends (...args: any[]) => infer R ? R : never`?"
options:
  - text: "`boolean` — `infer R` captures the return type"
    correct: true
  - "`string` — the parameter type"
  - "`[string]` — the parameters as a tuple"
  - "`never`"
explain: "`infer R` sits in the return position of the pattern, so it binds to what the function returns — `boolean` — regardless of the parameters, which `...args: any[]` accepts freely."
```

## Capturing the parameters

Move the `infer` to the parameter position and you capture the parameters instead. The pattern `(...args: infer P) => any` binds `P` to the whole parameter list, and — as with any spread capture — it comes back as a tuple:

```console runnable
$ cat > params.ts <<'EOF'
type Params<F> = F extends (...args: infer P) => any ? P : never
const p: Params<(a: string, b: number) => void> = []
EOF

$ tsc --noEmit params.ts
params.ts(2,7): error TS2322: Type '[]' is not assignable to type '[a: string, b: number]'.
  Source has 0 element(s) but target requires 2.
```

`Params<(a: string, b: number) => void>` is the tuple `[a: string, b: number]`. Notice the parameter *names* survive — the tuple is labeled `a` and `b`, the names from the original signature. Those labels are cosmetic, for readable errors and tooltips; the types and their order are what matter.

You can capture a single parameter by giving the pattern that exact shape. Put `infer A` in the first slot and a rest for everything after it:

```console runnable
$ cat > first.ts <<'EOF'
type FirstArg<F> = F extends (first: infer A, ...rest: any[]) => any ? A : never
const a: FirstArg<(id: number, name: string) => void> = "x"
EOF

$ tsc --noEmit first.ts
first.ts(2,7): error TS2322: Type 'string' is not assignable to type 'number'.
```

`FirstArg<(id: number, name: string) => void>` captured `number`, the first parameter's type. The `...rest: any[]` absorbs the remaining parameters so the pattern still matches functions that take more than one.

## The built-ins: ReturnType and Parameters

You almost never need to write `Return` or `Params` yourself, because the standard library already ships them — `ReturnType<F>` and `Parameters<F>` — defined with exactly the patterns above. Reach for those:

```console runnable
$ cat > builtin.ts <<'EOF'
function send(url: string, retries: number): boolean { return true }
const p: Parameters<typeof send> = ["", 0, 0]
const r: ReturnType<typeof send> = 1
EOF

$ tsc --noEmit builtin.ts
builtin.ts(2,7): error TS2322: Type '[string, number, number]' is not assignable to type '[url: string, retries: number]'.
  Source has 3 element(s) but target allows only 2.
builtin.ts(3,7): error TS2322: Type 'number' is not assignable to type 'boolean'.
```

`Parameters<typeof send>` is `[url: string, retries: number]` and `ReturnType<typeof send>` is `boolean` — the same results your hand-written versions would give, from types the library maintains. The `typeof send` turns the *value* `send` into its function type first; the module [[typeof-and-type-queries]] is where that type query comes from.

Because a captured parameter list is a real tuple type, you can hold the arguments in a value and spread them into the call. The value's type stays locked to the function's parameters:

```console runnable
$ cat > spread.ts <<'EOF'
function greet(name: string, times: number): string {
  return (name + "! ").repeat(times).trim()
}
type Args = Parameters<typeof greet>
const args: Args = ["Ada", 2]
console.log(greet(...args))
EOF

$ node spread.ts
Ada! Ada!
```

`args` is typed `Parameters<typeof greet>`, so it must be a `[string, number]` tuple — exactly what `greet` expects — and `greet(...args)` spreads it back in. Change `greet`'s signature and the `args` tuple stops type-checking, which is the point: the arguments can never drift out of sync with the function.

```quiz
id: fn-builtin
question: "Why prefer `ReturnType<typeof f>` over writing your own `Return` conditional?"
options:
  - text: "It is the standard-library type, defined with the same `infer` pattern and maintained for you"
    correct: true
  - "It is faster at runtime"
  - "It works on values, while a custom conditional only works on types"
  - "It avoids the need for `typeof`"
explain: "`ReturnType` and `Parameters` are built in, defined with exactly the `infer` patterns you would write, and kept correct by the standard library. There is no reason to re-implement them; both still need `typeof` to turn a value into its type."
```

```mistakes
- **Putting `infer` in the wrong position.** `infer R` in the return slot captures the return type; `infer P` in the parameter slot captures the parameters. Swapping them captures the wrong half.
- **Expecting `Parameters<F>` to be a single type.** It is a *tuple* of the parameters, labeled with their names. A one-parameter function gives a one-element tuple, not a bare type.
- **Reimplementing `ReturnType` and `Parameters`.** They already exist. Write your own only to learn how they work; use the built-ins in real code.
- **Forgetting `typeof` on a value.** `ReturnType<send>` is an error — `send` is a value. You want `ReturnType<typeof send>`, the function's type.
```

## Practice

```task
id: fn-returntype
title: Recover a return type
goal: |
  Work in `~/lab/infer-and-inference`. Write `recover.ts` with your own `type Return<F> = F extends (...args: any[]) => infer R ? R : never`, then a function `function build(): { ok: boolean }` returning `{ ok: true }`, and a line `const r: Return<typeof build> = "nope"` that assigns a wrong value.

  Run `tsc --noEmit recover.ts` and confirm the error proves `Return<typeof build>` captured the object return type:

  ```
  recover.ts(3,7): error TS2322: Type 'string' is not assignable to type '{ ok: boolean; }'.
  ```
setup: |
  mkdir -p /home/learner/lab/infer-and-inference
hints:
  - 'The pattern is `(...args: any[]) => infer R`, returning `R`.'
  - 'Use `typeof build` to turn the function value into its type.'
  - 'Assigning a string reveals the captured object type in the error.'
checks:
  - name: The captured return type is the object shape
    run: cd /home/learner/lab/infer-and-inference && tsc --noEmit recover.ts 2>&1 | grep -q "assignable to type '{ ok" && echo ok
    expect: ok
solution: |
  cd ~/lab/infer-and-inference
  cat > recover.ts <<'EOF'
  type Return<F> = F extends (...args: any[]) => infer R ? R : never
  function build(): { ok: boolean } { return { ok: true } }
  const r: Return<typeof build> = "nope"
  EOF
  tsc --noEmit recover.ts
```

```task
id: fn-params-spread
title: Hold a function's arguments in a typed tuple
goal: |
  Still in `~/lab/infer-and-inference`, write `args.ts` with a function `function add(a: number, b: number): number` returning `a + b`, a type alias `type AddArgs = Parameters<typeof add>`, a value `const nums: AddArgs = [3, 4]`, and a line that spreads `nums` into `add` and prints the result.

  The file must type-check, and running it must print exactly:

  ```
  7
  ```
setup: |
  mkdir -p /home/learner/lab/infer-and-inference
hints:
  - 'Use the built-in `Parameters<typeof add>` for the tuple type.'
  - 'Spread the tuple into the call: `add(...nums)`.'
  - 'The tuple must be `[number, number]` to match `add`.'
checks:
  - name: The file type-checks
    run: cd /home/learner/lab/infer-and-inference && tsc --noEmit args.ts && echo clean
    expect: clean
  - name: It prints the summed result
    run: cd /home/learner/lab/infer-and-inference && node args.ts
    expect: "7"
solution: |
  cd ~/lab/infer-and-inference
  cat > args.ts <<'EOF'
  function add(a: number, b: number): number {
    return a + b
  }
  type AddArgs = Parameters<typeof add>
  const nums: AddArgs = [3, 4]
  console.log(add(...nums))
  EOF
  tsc --noEmit args.ts
  node args.ts
```
