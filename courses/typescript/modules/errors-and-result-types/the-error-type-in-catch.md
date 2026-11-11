---
id: the-error-type-in-catch
title: "The error type in catch"
summary: "Because any value can be thrown, TypeScript types a catch variable as `unknown` — so reading `err.message` directly is `TS18046`, the compiler refusing an operation on a value it cannot vouch for. This lesson shows that refusal, the rule that a catch clause may only be annotated `any` or `unknown` (`TS1196`), and the fix: narrow the caught value with `instanceof Error` before you touch it, with a `string` and a final fallback branch for the throws that are not `Error`s at all."
minutes: 25
objectives:
  - "Explain why a catch variable is typed `unknown`, not `Error`"
  - "See `TS18046` when you read a property of an un-narrowed catch variable"
  - "Know that a catch annotation may only be `any` or `unknown` (`TS1196`)"
  - "Narrow a caught value with `instanceof Error` before reading `.message`"
  - "Handle the non-`Error` cases with a `string` branch and a fallback"
sources:
  - title: "TypeScript 4.4 release notes: useUnknownInCatchVariables"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-4-4.html#defaulting-to-the-unknown-type-in-catch-variables---useunknownincatchvariables
  - title: "MDN: instanceof"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/instanceof
  - title: "TypeScript Handbook: Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
resources:
  - title: "TypeScript tsconfig: useUnknownInCatchVariables"
    url: https://www.typescriptlang.org/tsconfig/#useUnknownInCatchVariables
    kind: reference
    note: "The strict-family flag that makes a catch variable `unknown` instead of `any`. On under `strict`, which is the default with no tsconfig in TypeScript 7."
  - title: "MDN: Error() constructor"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Error/Error
    kind: docs
    note: "What an `Error` actually carries — the `message` and optional `cause` you reach for once you have narrowed to it."
---

## Why the catch variable is unknown

The previous lesson ended on an uncomfortable fact: a `throw` can hand you any value, so a caught value is not guaranteed to be an `Error`. TypeScript takes that seriously. Under `strict` — the default with no tsconfig in TypeScript 7 — a catch variable is typed `unknown`, the safe top type that accepts every value but lets you do nothing with it until you prove what it is. Reach straight for `.message` and the compiler stops you:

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

`TS18046` — the same error the [[the-top-and-bottom]] module showed for any bare `unknown`. The compiler will not let you read `.message`, because nothing proves the caught value has one. It does not matter that you can see `JSON.parse` throws a `SyntaxError`; the *type* of a catch variable is `unknown`, flat, every time. This is `useUnknownInCatchVariables` at work — a strict-family flag that replaced the old, dangerous default where the variable was `any` and `err.message` compiled silently, ready to be `undefined` at runtime for any non-`Error` throw.

## You cannot annotate it Error

The instinct is to annotate the problem away — `catch (err: Error)`. TypeScript forbids it, and the error says exactly why:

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

`TS1196` — a catch annotation may only be `any` or `unknown`. You cannot declare the variable to be an `Error`, because the declaration would be a lie: the runtime does not check the thrown value against your annotation the way it checks a function parameter. The type system refuses to let you promise something it cannot enforce. The only honest annotations are `unknown` (which it already is) and `any` (which throws the safety away). So the catch variable stays `unknown`, and the real work is to *narrow* it.

```quiz
id: etc-why-unknown
question: "Under `strict`, what is the type of `err` in `catch (err) { }`?"
options:
  - text: "`unknown` — because any value can be thrown, so the compiler cannot assume it is an `Error`"
    correct: true
  - "`Error` — catch variables are always errors"
  - "`any` — the compiler gives up on catch variables"
  - "`never` — a catch block is unreachable until something throws"
explain: "`useUnknownInCatchVariables` (part of `strict`) types the catch variable `unknown`. Since a throw can carry any value, that is the only sound type. You narrow it before use."
```

## Narrow before you touch

The fix is ordinary narrowing, the same tool that turns any `unknown` into a usable type. The key for a caught value is `instanceof Error`: inside that branch the value is an `Error`, so `.message` is allowed. Add a `string` branch for the code that throws bare strings, and a fallback for everything else, and you have a helper that safely extracts a message from *anything*:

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

Each throw takes a different branch. The `Error` gives up its `.message` (`disk full`); the bare string is returned as-is (`plain string failure`); the number `404` matches neither guard and falls through to `unknown error`. The `messageOf` helper never assumes — it checks, which is why it cannot crash no matter what was thrown. Writing one `messageOf` (or `getErrorMessage`) helper once and calling it in every catch is the standard move; it keeps the narrowing in a single place.

```quiz
id: etc-narrow
question: "Inside `if (err instanceof Error)` where `err: unknown`, what may you do?"
options:
  - text: "Read `err.message` and any other `Error` member — the guard narrowed `err` to `Error` in that branch"
    correct: true
  - "Nothing; `instanceof` does not narrow `unknown`"
  - "Read `err.message` only after also asserting `as Error`"
  - "Throw `err` again but not read it"
explain: "`instanceof Error` is a narrowing guard. Inside the true branch `err` has type `Error`, so `.message`, `.name`, `.stack` and `.cause` are all available and checked."
```

```mistakes
- **Reading `err.message` without narrowing.** It is `TS18046`. Guard with `instanceof Error` first, or call a `messageOf`-style helper that does.
- **Annotating `catch (err: Error)`.** Illegal — `TS1196`. The only allowed annotations are `any` and `unknown`.
- **Reaching for `catch (err: any)` to silence the error.** It compiles, but `err.message` is then `undefined` for any non-`Error` throw and you are back to an unguarded crash. Keep it `unknown` and narrow.
- **Asserting `(err as Error).message`.** It quiets the compiler without checking, so a thrown string still gives `undefined`. A real `instanceof` guard costs one line and cannot be wrong.
```

## Practice

```task
id: etc-message-of
title: Extract a message from any throw
goal: |
  Work in `~/lab/errors-and-result-types/catch-type`. Write `msg.ts` with a function `messageOf(err: unknown): string` that returns the `.message` when `err` is an `Error`, the value itself when `err` is a `string`, and `"unknown error"` otherwise. Throw each of `new Error("boom")`, `"oops"`, and `42` in turn, catch each, and print `messageOf(err)`.

  The output must be exactly:

  ```
  boom
  oops
  unknown error
  ```
setup: |
  mkdir -p /home/learner/lab/errors-and-result-types/catch-type
hints:
  - 'The parameter is `unknown`, so narrow before reading anything.'
  - 'Guard with `if (err instanceof Error)` then `if (typeof err === "string")`.'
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
  Still in `~/lab/errors-and-result-types/catch-type`, write `raw.ts` with a `try` that throws `new Error("x")` and a `catch (err)` that reads `err.message` with NO narrowing. Confirm the compiler rejects it with `TS18046` — proof the catch variable is `unknown`.

  Run `tsc --noEmit raw.ts` and confirm it reports the error (does not compile clean).
setup: |
  mkdir -p /home/learner/lab/errors-and-result-types/catch-type
hints:
  - 'Do not annotate the catch variable and do not narrow it.'
  - 'Reading `err.message` on an `unknown` is `TS18046`.'
  - 'The check greps the compiler output for the code.'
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
