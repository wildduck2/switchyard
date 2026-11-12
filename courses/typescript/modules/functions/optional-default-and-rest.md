---
id: optional-default-and-rest
title: Optional, default and rest parameters
summary: "A parameter need not be a single required value. Mark it optional with a `?` and the caller may leave it out, giving it the value `undefined`; give it a default with `=` and the caller may leave it out and get the default instead; or gather any number of trailing arguments into an array with `...`. This lesson writes all three, shows the type each produces — an optional parameter is really `T | undefined` — and explains the one ordering rule the compiler enforces: a required parameter can never follow an optional one."
minutes: 20
objectives:
  - "Mark a parameter optional with `?` and handle its `undefined` case"
  - "Give a parameter a default value with `=`"
  - "Gather trailing arguments into an array with a rest parameter"
  - "Read an optional parameter's type as `T | undefined`"
  - "Keep required parameters before optional ones"
sources:
  - title: "TypeScript Handbook: Optional Parameters"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#optional-parameters
  - title: "TypeScript Handbook: Rest Parameters and Arguments"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#rest-parameters-and-arguments
  - title: "MDN: Default parameters"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Functions/Default_parameters
resources:
  - title: "MDN: Rest parameters"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Functions/rest_parameters
    kind: reference
    note: "The `...` that collects any number of arguments into a real array. The runtime side of the rest parameter you type here."
  - title: "TypeScript Handbook: Parameter Destructuring"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#parameter-destructuring
    kind: docs
    note: "The next step once a function takes many arguments — destructuring an options object in the parameter list, often with defaults. Where a long parameter list usually ends up."
---

## Optional parameters

Put a `?` after a parameter name and the caller may omit it. When they do, the parameter is `undefined`, so you must handle that case:

```console runnable
$ mkdir -p ~/lab/functions/params

$ cd ~/lab/functions/params

$ cat > opt.ts <<'EOF'
function greet(name: string, title?: string): string {
  return title ? `${title} ${name}` : name
}
console.log(greet("Ada"))
console.log(greet("Ada", "Dr"))
EOF

$ node opt.ts
Ada
Dr Ada
```

`greet("Ada")` leaves `title` out, so it is `undefined`, the ternary is false, and you get `"Ada"`. `greet("Ada", "Dr")` supplies it and you get `"Dr Ada"`. The `?` is why the function can be called both ways.

The type of an optional parameter is the annotated type *or* `undefined`. The declaration keeps the `?`:

```console runnable
$ tsc --declaration --emitDeclarationOnly opt.ts

$ cat opt.d.ts
declare function greet(name: string, title?: string): string;
```

`title?: string` means "a string, or absent." Inside the function, `title` has type `string | undefined`, which is why you had to check it before using it — the compiler would not let you treat a possibly-`undefined` value as a plain string. That check is the same narrowing you met with `strictNullChecks`.

## Default parameters

Often "absent" should mean "use this value instead." A default parameter, written with `=`, does exactly that: omit the argument and the default is used, so the parameter is never `undefined` inside the function:

```console runnable
$ cat > pow.ts <<'EOF'
function pow(base: number, exp: number = 2): number {
  return base ** exp
}
console.log(pow(5))
console.log(pow(5, 3))
EOF

$ node pow.ts
25
125
```

`pow(5)` uses the default `exp = 2`, so it is `5 ** 2`, which is `25`. `pow(5, 3)` overrides it to get `125`. A default is usually nicer than an optional parameter plus a manual fallback, because the value is guaranteed inside the body — you never write `?? 2`. The compiler also infers the parameter's type from the default, so `exp = 2` could drop its `: number` annotation and still be a `number`.

```quiz
id: odr-optional-vs-default
question: "Inside the function body, what is the difference between `title?: string` and `title: string = \"none\"`?"
options:
  - text: "The optional one can be `undefined` inside the body; the default one is always a `string`, because the default fills in for a missing argument"
    correct: true
  - "There is no difference"
  - "The default one can still be `undefined`"
  - "The optional one is always a `string`"
explain: "An optional parameter is `string | undefined` inside the body, so you must handle the missing case. A default parameter is substituted when the argument is missing, so it is never `undefined` — its type is just `string`."
```

## Rest parameters

When a function should accept *any number* of trailing arguments, gather them into an array with a rest parameter — `...name: T[]`. Inside the function it is an ordinary array:

```console runnable
$ cat > sum.ts <<'EOF'
function sum(...nums: number[]): number {
  return nums.reduce((total, n) => total + n, 0)
}
console.log(sum(1, 2, 3, 4))
console.log(sum())
EOF

$ node sum.ts
10
0
```

`sum(1, 2, 3, 4)` collects the four arguments into `nums`, an array of four numbers, which `reduce` adds to `10`. `sum()` collects nothing, so `nums` is empty and the sum is `0`. A rest parameter is the typed replacement for the old `arguments` object — it is a real array with a real element type, where `arguments` was neither. There can be only one rest parameter, and it must come last.

## The ordering rule

Optional and rest parameters both mean "might not be there," so they go at the end. A *required* parameter after an optional one makes no sense — there would be no way to supply the required one while skipping the optional — and the compiler rejects it:

```console runnable
$ cat > req.ts <<'EOF'
function bad(a?: number, b: number) {
  return b
}
EOF

$ tsc --noEmit req.ts
req.ts(1,26): error TS1016: A required parameter cannot follow an optional parameter.
```

`TS1016` enforces the order: required parameters first, then optional or default ones, then at most one rest parameter. Keep that order and the compiler is happy.

```mistakes
- **Forgetting an optional parameter can be `undefined`.** `title?: string` is `string | undefined` in the body. Check it, or give it a default instead.
- **Putting a required parameter after an optional one.** It is a TS1016 error. Required parameters come first.
- **Using `arguments` instead of a rest parameter.** `arguments` is untyped and not a real array. `...args: T[]` is both — covered more in this module's lesson on `this` and `arguments`.
- **Writing two rest parameters, or a rest parameter that is not last.** There can be exactly one, and it must come last.
```

## Practice

```task
id: odr-default
title: A default parameter
goal: |
  Work in `~/lab/functions/params`. Write `shout.ts` with a function `shout` that takes a `string` `text` and a `string` `mark` defaulting to `"!"`, and returns `text` upper-cased with `mark` appended. Call it once with just `"hi"` and once with `"hi"` and `"?"`:

  ```
  HI!
  HI?
  ```
setup: |
  mkdir -p /home/learner/lab/functions/params
hints:
  - 'Default the second parameter: `mark: string = "!"`.'
  - 'Upper-case with `text.toUpperCase()`, then add `mark`.'
  - 'Call `shout("hi")` first, then `shout("hi", "?")`.'
checks:
  - name: The default applies, and an explicit mark overrides it
    run: cd /home/learner/lab/functions/params && node shout.ts
    expect: |
      HI!
      HI?
solution: |
  cd ~/lab/functions/params
  cat > shout.ts <<'EOF'
  function shout(text: string, mark: string = "!"): string {
    return text.toUpperCase() + mark
  }
  console.log(shout("hi"))
  console.log(shout("hi", "?"))
  EOF
  node shout.ts
```

```task
id: odr-rest
title: Sum any number of arguments
goal: |
  Still in `~/lab/functions/params`, write `total.ts` with a function `total` that takes a rest parameter of `number`s and returns their sum (`0` for no arguments). Print `total(10, 20, 30)` then `total()`:

  ```
  60
  0
  ```
setup: |
  mkdir -p /home/learner/lab/functions/params
hints:
  - 'Declare the rest parameter: `function total(...amounts: number[])`.'
  - 'Sum with `amounts.reduce((sum, n) => sum + n, 0)` — the `0` handles the empty call.'
  - 'Print the four-argument call first, then the no-argument call.'
checks:
  - name: It sums the arguments and handles none
    run: cd /home/learner/lab/functions/params && node total.ts
    expect: |
      60
      0
solution: |
  cd ~/lab/functions/params
  cat > total.ts <<'EOF'
  function total(...amounts: number[]): number {
    return amounts.reduce((sum, n) => sum + n, 0)
  }
  console.log(total(10, 20, 30))
  console.log(total())
  EOF
  node total.ts
```
