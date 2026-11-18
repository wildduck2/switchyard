---
id: the-error-type-in-catch
title: "The error type in catch"
summary: "Because any value can be thrown, TypeScript types a catch variable as `unknown`, so reading `err.message` directly is `TS18046`, the compiler refusing an operation on a value whose type it does not know. This lesson shows that error and the rule that a catch clause may only be annotated `any` or `unknown`, which is `TS1196`. Then it shows the fix, which is to narrow the caught value with `instanceof Error` before you use it, with a `string` branch and a last fallback branch for thrown values that are not `Error` objects at all."
minutes: 25
objectives:
  - "Explain why a catch variable is typed `unknown`, not `Error`"
  - "See `TS18046` when you read a property of a catch variable that is not narrowed"
  - "Know that a catch annotation may only be `any` or `unknown`, or the compiler reports `TS1196`"
  - "Narrow a caught value with `instanceof Error` before reading `.message`"
  - "Handle the non-`Error` cases with a `string` branch and a fallback"
sources:
  - title: "TypeScript Release Notes: TypeScript 4.4 (Defaulting to the unknown Type in Catch Variables)"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-4-4.html#defaulting-to-the-unknown-type-in-catch-variables---useunknownincatchvariables
  - title: "MDN: instanceof"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/instanceof
  - title: "TypeScript Handbook: Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
resources:
  - title: "TSConfig Reference: useUnknownInCatchVariables"
    url: https://www.typescriptlang.org/tsconfig/#useUnknownInCatchVariables
    kind: reference
    note: "The flag that makes a catch variable `unknown` instead of `any`. It is one of the flags that `strict` turns on, and `strict` is the default in TypeScript 7 when there is no tsconfig."
  - title: "MDN: Error() Constructor"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Error/Error
    kind: docs
    note: "The arguments an `Error` is built from, the `message` and the `options` object with its `cause`, which you can read once you have narrowed a caught value to `Error`."
---

## Why the catch variable is `unknown`

The throwing-and-catching lesson ended on an uncomfortable fact. A `throw` can pass you any value, so a caught value is not guaranteed to be an `Error`. TypeScript takes that seriously. Under `strict`, which is the default in TypeScript 7 when there is no tsconfig, a catch variable is typed `unknown`. That is the safe top type, which accepts every value but lets you do nothing with it until you prove what it is. Read `.message` directly and the compiler stops you:

```console runnable
$ mkdir -p ~/lab/errors-and-result-types/catch-type

$ cd ~/lab/errors-and-result-types/catch-type

$ cat > catchraw.ts <<'EOF'
try {
  JSON.parse("{ bad json")
} catch (err) {
  console.log(err.message)
}
EOF

$ tsc --noEmit catchraw.ts
catchraw.ts(4,15): error TS18046: 'err' is of type 'unknown'.
```

The position `(4,15)` points at `err` in `err.message`. `TS18046` is the same error that [[the-top-and-bottom]] showed for any `unknown` value. The compiler will not let you read `.message`, because nothing proves that the caught value has one. It does not matter that you can see `JSON.parse` throw a `SyntaxError`. The type of a catch variable is `unknown` every time. This is the `useUnknownInCatchVariables` flag at work. `strict` turns it on, and it replaced the old default, where the variable was `any` and `err.message` compiled without complaint. At runtime that read gave `undefined` for a thrown string and threw a `TypeError` for a thrown `null`.

## You cannot annotate it as `Error`

The obvious idea is to annotate the problem away with `catch (err: Error)`. TypeScript forbids it:

```console runnable
$ cat > catchtype.ts <<'EOF'
try {
  throw new Error("boom")
} catch (err: Error) {
  console.log(err.message)
}
EOF

$ tsc --noEmit catchtype.ts
catchtype.ts(3,15): error TS1196: Catch clause variable type annotation must be 'any' or 'unknown' if specified.
```

The position `(3,15)` points at `Error` in the annotation, and `TS1196` says that a catch annotation may only be `any` or `unknown`. A parameter annotation works because the compiler checks the argument at every call. A catch clause has no call to check. Any code inside the `try`, including library code, can throw anything, so an `Error` annotation would be a promise that the compiler cannot keep. That leaves `unknown`, which the variable already is, and `any`, which gives up the safety. So the catch variable stays `unknown`, and the real work is to narrow it.

```quiz
id: etc-why-unknown
question: "Under `strict`, what is the type of `err` in `catch (err) { }`?"
options:
  - text: "`unknown`, because any value can be thrown, so the compiler cannot assume it is an `Error`"
    correct: true
  - "`Error`, because catch variables are always errors"
  - "`any`, because the compiler does not check catch variables"
  - "`never`, because a catch block cannot run until something throws"
explain: "`useUnknownInCatchVariables`, which `strict` turns on, types the catch variable as `unknown`. Since a throw can carry any value, that is the only sound type. You narrow it before use."
```

## Narrow before you use it

The fix is ordinary narrowing, the same tool that turns any `unknown` into a usable type. The key check for a caught value is `instanceof Error`. Inside that branch the value is an `Error`, so `.message` is allowed. Add a `string` branch for code that throws plain strings and a fallback for everything else, and you have a helper that safely gets a message from any thrown value:

```console runnable
$ cat > narrow.ts <<'EOF'
function messageOf(err: unknown): string {
  if (err instanceof Error) {
    return err.message
  }
  if (typeof err === "string") {
    return err
  }
  return "unknown error"
}

function run(bad: unknown): void {
  try {
    throw bad
  } catch (err) {
    console.log(messageOf(err))
  }
}

run(new Error("disk full"))
run("plain string failure")
run(404)
EOF

$ node narrow.ts
disk full
plain string failure
unknown error
```

Each throw takes a different branch. The `Error` gives its `.message`, `disk full`. The plain string is returned as it is, `plain string failure`. The number `404` matches neither check and falls through to `unknown error`. The `messageOf` helper never assumes anything. It checks, which is why it cannot crash whatever was thrown. Writing one helper such as `messageOf` or `getErrorMessage` and calling it in every `catch` is the common approach, because it keeps the narrowing in one place.

```quiz
id: etc-narrow
question: "Inside `if (err instanceof Error)` where `err: unknown`, what may you do?"
options:
  - text: "Read `err.message` and any other `Error` member, because the check narrowed `err` to `Error` in that branch"
    correct: true
  - "Nothing, because `instanceof` does not narrow `unknown`"
  - "Read `err.message` only after also asserting `as Error`, because narrowing needs an assertion"
  - "Throw `err` again without reading it, because an `unknown` value can only be passed on"
explain: "`instanceof Error` is a narrowing check. Inside the true branch `err` has the type `Error`, so `.message`, `.name`, `.stack` and `.cause` are all available and checked."
```

```mistakes
- **Reading `err.message` without narrowing.** It is `TS18046`. Check with `instanceof Error` first, or call a helper such as `messageOf` that does.
- **Annotating `catch (err: Error)`.** It is not allowed and reports `TS1196`. The only allowed annotations are `any` and `unknown`.
- **Writing `catch (err: any)` to silence the error.** It compiles, but `err.message` is then `undefined` for a thrown string and throws `TypeError: Cannot read properties of null` for a thrown `null`. Keep it `unknown` and narrow.
- **Asserting `(err as Error).message`.** It quiets the compiler without checking anything, so a thrown string still gives `undefined`. A real `instanceof` check costs one line and cannot be wrong.
```

## Practice

```task
id: etc-message-of
title: Extract a message from any throw
goal: |
  Work in `~/lab/errors-and-result-types/catch-type`. Write `msg.ts` with two parts:

  - A function `messageOf(err: unknown): string` that returns the `.message` when `err` is an `Error`, the value itself when `err` is a `string` and `"unknown error"` otherwise.
  - A loop that throws `new Error("boom")`, `"oops"` and `42` in turn, catches each one and prints `messageOf(err)`.

  The output of `node msg.ts` must be exactly:

  ```
  boom
  oops
  unknown error
  ```

  A second check looks for `err instanceof Error` in `msg.ts`.
setup: |
  mkdir -p /home/learner/lab/errors-and-result-types/catch-type
hints:
  - 'The parameter is `unknown`, so narrow before reading anything.'
  - 'Check with `if (err instanceof Error)` and then `if (typeof err === "string")`.'
  - 'Return `"unknown error"` as the final fallback.'
checks:
  - name: It extracts a message from each kind of throw
    run: cd /home/learner/lab/errors-and-result-types/catch-type && node msg.ts
    expect: |
      boom
      oops
      unknown error
  - name: It narrows with instanceof Error
    run: cd /home/learner/lab/errors-and-result-types/catch-type && grep -q 'err instanceof Error' msg.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/errors-and-result-types/catch-type
  cat > msg.ts <<'EOF'
  function messageOf(err: unknown): string {
    if (err instanceof Error) {
      return err.message
    }
    if (typeof err === "string") {
      return err
    }
    return "unknown error"
  }

  for (const bad of [new Error("boom"), "oops", 42]) {
    try {
      throw bad
    } catch (err) {
      console.log(messageOf(err))
    }
  }
  EOF
  node msg.ts
```

```task
id: etc-ts18046
title: Prove the unguarded read is rejected
goal: |
  Work in `~/lab/errors-and-result-types/catch-type`. Write `raw.ts` with two parts:

  - A `try` block that throws `new Error("x")`.
  - A `catch (err)` block that prints `err.message` without any narrowing.

  The compiler rejects the read, which shows that the catch variable is `unknown`. The check runs `tsc --noEmit raw.ts`, and its output must contain `TS18046`.
setup: |
  mkdir -p /home/learner/lab/errors-and-result-types/catch-type
hints:
  - 'Do not annotate the catch variable and do not narrow it.'
  - 'Reading `err.message` on an `unknown` is `TS18046`.'
  - 'The check searches the compiler output for the error code.'
checks:
  - name: The unguarded property read is rejected with TS18046
    run: cd /home/learner/lab/errors-and-result-types/catch-type && tsc --noEmit raw.ts 2>&1 | grep -q 'TS18046' && echo caught
    expect: caught
solution: |
  cd ~/lab/errors-and-result-types/catch-type
  cat > raw.ts <<'EOF'
  try {
    throw new Error("x")
  } catch (err) {
    console.log(err.message)
  }
  EOF
  tsc --noEmit raw.ts
```
