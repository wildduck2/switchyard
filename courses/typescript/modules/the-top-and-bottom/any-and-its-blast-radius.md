---
id: any-and-its-blast-radius
title: "any and its blast radius"
summary: "The `any` type is an escape hatch that turns off type checking for a value. Every operation on it is allowed, and it is assignable to and from almost every other type, so one `any` leaks through assignments and spreads to every value derived from it. This lesson shows `any` letting through code that crashes at runtime, and traces how one `any` field turns every value read from it into `any`. It shows the implicit `any` that `TS7006` reports, and how to keep `any` contained when you have to use it."
minutes: 24
objectives:
  - "Explain that `any` turns off type checking for a value and allows every operation"
  - "See `any` let through code that crashes at runtime"
  - "Trace how `any` spreads to every value derived from it"
  - "Recognize the implicit `any` that the compiler reports as `TS7006`"
  - "Contain `any` at the boundaries of a program, and use `unknown` instead where it fits"
sources:
  - title: "TypeScript Handbook: any"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#any
  - title: "TSConfig Reference: noImplicitAny"
    url: https://www.typescriptlang.org/tsconfig/#noImplicitAny
  - title: "MDN: TypeError"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/TypeError
resources:
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: docs
    note: "The handbook chapter on the basic types. Its `any` section shows that you can call an `any`, read any property of it and assign it to a `number`, all without an error, and that `noImplicitAny` reports an implicit `any` as an error."
  - title: "TSConfig Reference: strict"
    url: https://www.typescriptlang.org/tsconfig/#strict
    kind: reference
    note: "The `strict` flag turns on a family of checks, `noImplicitAny` among them. With `strict` on, an `any` that comes from a missing annotation is an error instead of a silent hole."
---

## The checker, switched off

`any` is the type that tells the compiler to stop checking a value. You can call a value typed `any`, index it, read any property of it and pass it anywhere, and the compiler reports no error for any of it. Every type is assignable to `any`, and `any` is assignable to every type except `never`, which is how it gets past almost any annotation. That makes it the escape hatch for code that the type system cannot describe, and also the largest hole that you can open in a program's type safety.

Here it lets through a plain mistake. The value is a string, and the code calls a method that a string does not have:

```console runnable
$ mkdir -p ~/lab/the-top-and-bottom/any

$ cd ~/lab/the-top-and-bottom/any

$ cat > blast.ts <<'EOF'
const value: any = "duck"
value.quack()
EOF

$ tsc --noEmit blast.ts

$ echo "exit $?"
exit 0
```

`tsc` prints nothing and exits with `0`. Because `value` is `any`, the compiler allows `value.quack()` and assumes that you know something that it does not. Run the file, and the method is missing:

```console runnable
$ node blast.ts
```
```text
TypeError: value.quack is not a function
```

Node removes the type annotation and runs the code, and the call fails. Node prints the file name with line 2, the failing line with a caret under `quack`, the error line shown here and a stack trace. This one line shows the danger of `any`. Calling a method that does not exist is the kind of error that TypeScript is there to catch, and here it got past the compiler and became a runtime crash. With a real type, `"duck".quack()` is the error `TS2339` at compile time, and the bug never ships.

## The blast radius

If `any` affected only the value that you put it on, it would be a small risk. It has a blast radius because it spreads. When you read a property of an `any`, call a method on it or index into it, the result is `any` too, so one `any` changes the type of every value derived from it. Emit a declaration file to read the types that the compiler inferred:

```console runnable
$ cat > spread.ts <<'EOF'
export const config: any = { port: "3000" }
export const port = config.port
export const label = port.toUpperCase()
export const first = port.nested.deeply.value
EOF

$ tsc --declaration --emitDeclarationOnly spread.ts

$ cat spread.d.ts
export declare const config: any;
export declare const port: any;
export declare const label: any;
export declare const first: any;
```

`--declaration` asks for a `.d.ts` file with the type of every export, and `--emitDeclarationOnly` skips the `.js` output, so the command prints nothing and writes `spread.d.ts`. The file uses the declaration style, with `export declare const` and a semicolon at the end of each line. Only `config` has an `any` annotation. But `port`, a property of `config`, `label`, a method call on `port`, and `first`, a chain of properties that do not exist, are all `any`. Each step from an `any` gives another `any`, so checking is off for `config` and for every value derived from it. One `any` at the top of a module can turn off checking across hundreds of lines that look fully typed.

```quiz
id: any-spreads
question: "A file declares `const config: any = { port: \"3000\" }`. What type does `config.port` have?"
options:
  - text: "`any`, because reading a property of an `any` gives another `any`"
    correct: true
  - "`unknown`, because a property access on `any` narrows to the safe top type"
  - "`string`, because the compiler infers it from the value"
  - "A compile error, because you cannot read a property of `any`"
explain: "Every operation on an `any`, such as a property access, a method call or an index, gives `any`. That is why one `any` spreads to every value derived from it and turns off checking far beyond the original annotation."
```

## `any` is assignable in both directions

The leak also runs through assignments, which makes `any` unsound and not only loose. You can assign a value typed `any` to a variable of a concrete type with no assertion and no error:

```console runnable
$ cat > leak.ts <<'EOF'
const raw: any = "duck"
const n: number = raw
console.log(n.toFixed(2))
EOF

$ tsc --noEmit leak.ts

$ echo "exit $?"
exit 0
```

The compiler accepts `const n: number = raw`, though `raw` holds a string, because `any` is assignable to `number`. From that point on, the compiler treats `n` as a `number` and lets you call `n.toFixed(2)`. That is false, and Node points its caret at `toFixed` on line 3:

```console runnable
$ node leak.ts
```
```text
TypeError: n.toFixed is not a function
```

This is the main difference from `unknown`, the safe top type in the unknown-the-safe-top lesson. [[values-and-primitive-types]] showed that an assignment normally guards against this kind of mismatch, and `any` turns that guard off in both directions.

## The implicit `any`

You do not have to write `any` to get one. When the compiler cannot infer a type and you did not write one, it falls back to `any`. Under `strict`, which this course's `tsc` turns on by default, the compiler reports that fallback as an error. A parameter with no annotation is the usual source:

```console runnable
$ cat > implicit.ts <<'EOF'
function greet(name) {
  return "hi " + name
}
console.log(greet("duck"))
EOF

$ tsc --noEmit implicit.ts
implicit.ts(1,16): error TS7006: Parameter 'name' implicitly has an 'any' type.
```

The position `(1,16)` points at the parameter `name`. `TS7006` tells you that an `any` was about to appear without you writing it, and asks you to choose the type. Annotate the parameter as `name: string`, and the error goes away. This check is the `noImplicitAny` option, which `strict` includes, and it turns an accidental `any` into a visible error instead of a hidden hole. Keeping it on stops most accidental `any` types.

```quiz
id: any-ts7006
question: "A function parameter is written with no type annotation, under the default strict settings. What happens?"
options:
  - text: "`TS7006`, because the parameter would be an implicit `any`, and `noImplicitAny` makes that an error"
    correct: true
  - "It is inferred as `unknown`, because `unknown` is the safe default"
  - "It compiles silently as `any`, because parameters are never checked"
  - "`TS2345`, because the argument type does not match"
explain: "The compiler cannot infer a parameter with no annotation from the function body, so it would fall back to `any`. The `noImplicitAny` option, which `strict` includes, turns that silent fallback into the error `TS7006`, so you must annotate the parameter."
```

## Containing the escape hatch

Sometimes you do need `any`, for example for a library with incomplete types, during a migration from JavaScript, or for a value whose shape is not known until runtime. Then the goal is not to ban it but to contain it, so that the blast radius stays small:

- Keep it at the boundary. Accept the `any` at the edge of your code, check or narrow it right away, and let only typed values past that point. An `any` that lives for one line does far less harm than one stored in a field.
- Prefer `unknown` when you mean any value at all. `unknown` says that a value could be anything without turning off checking. The unknown-the-safe-top lesson covers it, and it is the right default in most places where people write `any` out of habit.
- Leave `noImplicitAny` on. It catches the `any` that you did not mean to write.
- Search for it. An `any` in a diff deserves a second look, as a `// @ts-ignore` comment does, because most of them have a real type that someone could write.

```mistakes
- **Using `any` to silence an error.** It hides the mismatch without fixing it, and the bug comes back at runtime, often far from the annotation. Find the real type.
- **Forgetting that `any` spreads.** One `any` field makes every value read from it `any`. The hole is almost always bigger than the one annotation suggests.
- **Using `any` when you mean any value at all.** That is `unknown`. `any` turns off checking, while `unknown` keeps it and makes you narrow the value first.
- **Turning off `noImplicitAny` to silence `TS7006`.** That hides every accidental `any` in the codebase again. Annotate the one parameter instead.
```

## Practice

```task
id: any-watch-it-crash
title: Watch any compile a crash
goal: |
  Work in `~/lab/the-top-and-bottom/any`. Write `crash.ts`, which declares a value typed `any` that holds the number `42`, calls the string method `.toUpperCase()` on it and logs the result.

  The file must type-check with `tsc --noEmit crash.ts`, which shows that the `any` let a bad call through, and the check looks for the `any` annotation and `toUpperCase` in it.
setup: |
  mkdir -p /home/learner/lab/the-top-and-bottom/any
hints:
  - 'Start from `const v: any = 42`.'
  - 'Call `v.toUpperCase()`, a string method that a number does not have.'
  - 'A successful `tsc --noEmit` prints nothing. Add `&& echo clean` to see that it passed.'
checks:
  - name: The bad call compiles because the value is any
    run: cd /home/learner/lab/the-top-and-bottom/any && tsc --noEmit crash.ts && echo clean
    expect: clean
  - name: The value is typed any and calls a string method on a number
    run: cd /home/learner/lab/the-top-and-bottom/any && grep -qE ':[[:space:]]*any' crash.ts && grep -q 'toUpperCase' crash.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/the-top-and-bottom/any
  cat > crash.ts <<'EOF'
  const v: any = 42
  console.log(v.toUpperCase())
  EOF
  tsc --noEmit crash.ts && echo clean
```

```task
id: any-ts7006-fix
title: Make the implicit any visible, then fix it
goal: |
  Work in `~/lab/the-top-and-bottom/any`. Write `sum.ts` with a function `double(n)` that returns `n * 2`, with no annotation on `n`, and run `tsc --noEmit sum.ts` to see `TS7006`. Then add the annotation `n: number`.

  The fixed file must type-check with `tsc --noEmit sum.ts`, and the check looks for the `n: number` annotation in it.
setup: |
  mkdir -p /home/learner/lab/the-top-and-bottom/any
hints:
  - 'With no annotation, `tsc --noEmit sum.ts` reports `TS7006` on the parameter.'
  - 'Fix it by writing `function double(n: number)`.'
  - 'The check expects the fixed version with the annotation to type-check.'
checks:
  - name: The fixed file annotates the parameter and type-checks
    run: cd /home/learner/lab/the-top-and-bottom/any && tsc --noEmit sum.ts && grep -qE 'n[[:space:]]*:[[:space:]]*number' sum.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/the-top-and-bottom/any
  cat > sum.ts <<'EOF'
  function double(n) {
    return n * 2
  }
  EOF
  tsc --noEmit sum.ts
  cat > sum.ts <<'EOF'
  function double(n: number) {
    return n * 2
  }
  EOF
  tsc --noEmit sum.ts && echo ok
```
