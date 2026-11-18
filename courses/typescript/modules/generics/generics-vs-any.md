---
id: generics-vs-any
title: Generics versus any
summary: "When a function should work over many types, it is tempting to type it with `any`. But `any` does not mean every type. It turns checking off and loses the link between what goes in and what comes out, so a wrong call compiles and crashes at runtime. A generic keeps that link by tying the return type to the argument type, so the compiler still catches the mistake. This lesson writes the same function both ways, lets `any` pass a bug through to a crash and watches the generic catch it at compile time."
minutes: 23
objectives:
  - "Explain that `any` disables checking rather than standing for every type"
  - "See an `any`-typed function compile a misuse that crashes at runtime"
  - "See a generic version catch the same misuse at compile time"
  - "Describe the input-to-output link a generic keeps and `any` discards"
  - "Choose a generic over `any` for code that works across types"
sources:
  - title: "TypeScript Handbook: any"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#any
  - title: "TypeScript Handbook: Generics"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html
  - title: "MDN: String.prototype.toUpperCase()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/String/toUpperCase
resources:
  - title: "TypeScript Handbook: unknown"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#unknown
    kind: docs
    note: "The safe counterpart to `any`. `unknown` accepts any value but forces a check before use, so use it when you do not know a type."
  - title: "TypeScript Handbook: Do's and Don'ts"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/do-s-and-don-ts.html#any
    kind: reference
    note: "The official advice against `any` in public types, and what to use instead. A generic is usually the answer when a type must vary."
---

## any means "stop checking"

The name `any` suggests "a value of any type", but what it does is turn the type checker off for that value. Every property access, call and assignment is allowed on an `any`, so mistakes go through unchecked. Here is a function that returns the first element of an array, typed with `any`:

```console runnable
$ mkdir -p ~/lab/generics

$ cd ~/lab/generics

$ cat > anybug.ts <<'EOF'
function firstAny(xs: any[]): any {
  return xs[0]
}

const n = firstAny([1, 2, 3])
console.log(n.toUpperCase())
EOF

$ tsc --noEmit anybug.ts

$ echo "exit $?"
exit 0
```

The compiler prints nothing and exits `0`. It accepted `n.toUpperCase()` even though `n` is the number `1`, because `n` is `any` and the checker does not look at it. Now run it:

```console runnable
$ node anybug.ts
```
```text
TypeError: n.toUpperCase is not a function
```

The program crashes, because `1` has no `toUpperCase` method. `any` turned a mistake the compiler could have caught into a failure at runtime, where your users would hit it. Every value that flows through an `any` is unchecked.

```quiz
id: gva-any-meaning
question: "What does typing a value as `any` do?"
options:
  - text: "It disables type checking for that value, so any property or call is allowed"
    correct: true
  - "It treats the value as `unknown`, so it must be narrowed before use"
  - "It makes the value a union of every built-in type"
  - "It defers the check until the program runs"
explain: "`any` switches off checking for a value. It does not stand for every possible type. Any operation is permitted, so mistakes compile and show up at runtime. The safe counterpart is `unknown`, which forces a check first."
```

## A generic keeps the link

Here is the same function with a type parameter in place of `any`. The element type flows from the argument into the return type, so the compiler knows what came back and checks what you do with it:

```console runnable
$ cat > genericcatch.ts <<'EOF'
function first<T>(xs: T[]): T | undefined {
  return xs[0]
}

const n = first([1, 2, 3])
console.log(n.toUpperCase())
EOF

$ tsc --noEmit genericcatch.ts
genericcatch.ts(6,13): error TS18048: 'n' is possibly 'undefined'.
genericcatch.ts(6,15): error TS2339: Property 'toUpperCase' does not exist on type 'number'.
```

The compiler catches the bug before it can run. `first([1, 2, 3])` infers `T` as `number`, so `n` is `number | undefined`, and the compiler reports two problems. `TS18048` says `n` might be `undefined`, and `TS2339` says a `number` has no `toUpperCase`. The generic kept the link between input and output that `any` threw away, so the code that crashed before now fails to compile.

```quiz
id: gva-generic-link
question: "With `function first<T>(xs: T[]): T | undefined`, why does the compiler reject `first([1, 2, 3]).toUpperCase()`?"
options:
  - text: "`T` is inferred as `number`, so the result is `number | undefined`, which has no `toUpperCase`"
    correct: true
  - "`T` is inferred as `unknown`, so no method can be called on the result"
  - "`T` is inferred as `any[]`, and the compiler rejects calls on array elements"
  - "A generic function's result is read-only, so its methods cannot be called"
explain: "The generic ties the return type to the argument. `[1, 2, 3]` makes `T` be `number`, so the result is `number | undefined`. The compiler checks `toUpperCase` against that and rejects it, the same mistake `any` let through."
```

## Why the link matters

With `any`, a value goes in and an unchecked value comes out, and the compiler has no record that the two are related. With a generic, both ends are typed `T`, so the type that goes in is the type that comes out, and the compiler checks every use of the result against it.

`any` is sometimes hard to avoid at the edges of a program, for a value from a source you cannot type, such as the result of `JSON.parse`. Even there `unknown` is usually the better choice, because it demands a check before use. Inside your own code, a function that works across types should take a type parameter. Typing it with `any` leaves every caller unchecked.

```mistakes
- **Typing a flexible function with `any`.** `any` works across types by checking none of them. A type parameter works across types and keeps them checked.
- **Thinking `any` and `unknown` are the same.** `any` allows every operation, and `unknown` allows none until you narrow it. When you do not know a type, use `unknown`.
- **Letting `any` spread.** Assign an `any` result to a variable without an annotation and that variable is `any` too, and so is every property you read from it. A generic result keeps its precise type.
- **Using `any` to silence an error you do not understand.** It hides the mistake without fixing it. Find out why the types disagree, because the fix is usually a type parameter or a narrowing check.
```

## Practice

```task
id: gva-generic-catches
title: The generic catches the misuse
goal: |
  Work in `~/lab/generics`. Write `head.ts` with a generic `head<T>(xs: T[]): T | undefined` returning `xs[0]`. Call it on `[1, 2, 3]`, assign the result to a `const` and call `.toUpperCase()` on it. The compiler should reject the call, because the generic knows the element is a number.

  Run `tsc --noEmit head.ts` and find the `TS2339` error about `toUpperCase`.
setup: |
  mkdir -p /home/learner/lab/generics
hints:
  - 'The signature is `head<T>(xs: T[]): T | undefined`.'
  - '`head([1, 2, 3])` makes the result `number | undefined`.'
  - 'Calling `toUpperCase` on a number is TS2339.'
checks:
  - name: The generic rejects a string method on a number result
    run: cd /home/learner/lab/generics && tsc --noEmit head.ts 2>&1 | grep -q 'TS2339' && echo caught
    expect: caught
solution: |
  cd ~/lab/generics
  cat > head.ts <<'EOF'
  function head<T>(xs: T[]): T | undefined {
    return xs[0]
  }

  const h = head([1, 2, 3])
  console.log(h.toUpperCase())
  EOF
  tsc --noEmit head.ts
```

```task
id: gva-any-hides
title: The any version hides it
goal: |
  Still in `~/lab/generics`, write `headany.ts` with the same function typed with `any`, `headAny(xs: any[]): any`, returning `xs[0]`. Make the same mistake, calling `.toUpperCase()` on the result of `headAny([1, 2, 3])`. The compiler should accept it, which shows that `any` turned off the check the generic kept.

  Run `tsc --noEmit headany.ts` and confirm it is silent and exits `0`.
setup: |
  mkdir -p /home/learner/lab/generics
hints:
  - 'Type both the parameter and the return `any`.'
  - 'A clean `tsc --noEmit` prints nothing, so follow it with `&& echo clean` to see the result.'
  - 'The same mistake that failed in `head.ts` now compiles.'
checks:
  - name: The any version compiles the misuse cleanly
    run: cd /home/learner/lab/generics && tsc --noEmit headany.ts && echo clean
    expect: clean
solution: |
  cd ~/lab/generics
  cat > headany.ts <<'EOF'
  function headAny(xs: any[]): any {
    return xs[0]
  }

  const h = headAny([1, 2, 3])
  console.log(h.toUpperCase())
  EOF
  tsc --noEmit headany.ts && echo clean
```
