---
id: awaited-and-promises
title: "Awaited and promises"
summary: "`Awaited<T>` is the type you get when you `await` a value — it unwraps a `Promise<T>` to its `T`, recurses through a promise of a promise, and leaves a non-promise type untouched. Paired with `ReturnType<typeof asyncFn>`, which gives the `Promise<...>` an async function returns, it names the *resolved* value so you can type the thing you actually hold after the `await`. This lesson reads `Awaited<ReturnType<typeof load>>` from a declaration file, proves it is the unwrapped object with a deliberate error, shows the recursion and the non-promise passthrough, and runs an async function whose resolved value is typed this way."
minutes: 25
objectives:
  - "Unwrap a promise's value type with `Awaited<T>`"
  - "Name an async function's resolved type with `Awaited<ReturnType<typeof fn>>`"
  - "Know that `Awaited` recurses through nested promises"
  - "Know that `Awaited` leaves a non-promise type unchanged"
  - "Type a value you hold after `await` without repeating its shape"
sources:
  - title: "TypeScript Handbook: Utility Types"
    url: https://www.typescriptlang.org/docs/handbook/utility-types.html
  - title: "TypeScript 4.5 release notes: The Awaited Type"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-4-5.html
resources:
  - title: "TypeScript source: lib.es5.d.ts"
    url: https://github.com/microsoft/TypeScript/blob/main/src/lib/es5.d.ts
    kind: reference
    note: "`Awaited` is a recursive conditional type that pulls the value out of anything with a `.then`, not just `Promise`. It is the type-level model of what `await` does at runtime, which is why `Promise.all` and an `async` function's return are typed with it."
  - title: "MDN: await"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/await
    kind: docs
    note: "The runtime side. `await p` evaluates to the resolved value, flattening nested promises — exactly the transformation `Awaited` performs in the type system."
---

## The type after await

An `async` function returns a `Promise`, but the value you work with is what the promise resolves to. `Awaited<T>` is that resolved type: give it `Promise<string>` and you get `string`. The usual way to reach for it is over an async function's return, pairing it with the `ReturnType<typeof fn>` helper from earlier in this module:

```console runnable
$ mkdir -p ~/lab/utility-types

$ cd ~/lab/utility-types

$ cat > load.ts <<'EOF'
async function load(): Promise<{ id: number; name: string }> {
  return { id: 1, name: "Ada" }
}
type Loaded = Awaited<ReturnType<typeof load>>
declare const u: Loaded
EOF

$ tsc --declaration --emitDeclarationOnly load.ts

$ cat load.d.ts
declare function load(): Promise<{
    id: number;
    name: string;
}>;
type Loaded = Awaited<ReturnType<typeof load>>;
declare const u: Loaded;
```

`ReturnType<typeof load>` is `Promise<{ id: number; name: string }>` — the whole promise. Wrapping it in `Awaited` strips the promise and leaves the object. To see that it really is the resolved object and not the promise, assign an empty one and read the error:

```console runnable
$ cat > probe.ts <<'EOF'
async function load(): Promise<{ id: number; name: string }> {
  return { id: 1, name: "Ada" }
}
type Loaded = Awaited<ReturnType<typeof load>>
const bad: Loaded = {}
EOF

$ tsc --noEmit probe.ts
probe.ts(5,7): error TS2739: Type '{}' is missing the following properties from type '{ id: number; name: string; }': id, name
```

`Loaded` is `{ id: number; name: string }` — no `Promise` in sight. The error lists the object's own required properties, which is the proof that `Awaited` unwrapped the promise down to its value.

```quiz
id: ut-awaited-vs-returntype
question: "`load` is `async` and returns a user object. What is the difference between `ReturnType<typeof load>` and `Awaited<ReturnType<typeof load>>`?"
options:
  - text: "`ReturnType` is `Promise<User>`; `Awaited<ReturnType<...>>` is `User`, the resolved value"
    correct: true
  - "They are the same for async functions"
  - "`Awaited` makes it a `Promise`; `ReturnType` removes the promise"
  - "`Awaited` only works on `string`"
explain: "An async function's return type is a `Promise`. `ReturnType` reads that `Promise<User>`; `Awaited` unwraps it to `User`, the type you get after `await`."
```

## Unwrapping, recursion, and passthrough

Three behaviors are worth seeing directly. First the basic unwrap — `Awaited<Promise<string>>` is `string`:

```console runnable
$ cat > one.ts <<'EOF'
const bad: Awaited<Promise<string>> = 42
EOF

$ tsc --noEmit one.ts
one.ts(1,7): error TS2322: Type 'number' is not assignable to type 'string'.
```

Second, it recurses. A promise of a promise collapses all the way to the inner value — `Awaited<Promise<Promise<number>>>` is `number`, not `Promise<number>`:

```console runnable
$ cat > nested.ts <<'EOF'
const bad: Awaited<Promise<Promise<number>>> = "x"
EOF

$ tsc --noEmit nested.ts
nested.ts(1,7): error TS2322: Type 'string' is not assignable to type 'number'.
```

Third, a type that is not a promise passes through unchanged — `Awaited<number>` is just `number`, so applying it to an already-resolved type is harmless:

```console runnable
$ cat > plain.ts <<'EOF'
const x: Awaited<number> = "s"
EOF

$ tsc --noEmit plain.ts
plain.ts(1,7): error TS2322: Type 'string' is not assignable to type 'number'.
```

The error in each case names the type on the right of the assignment — `string`, `number`, `number` — which is exactly what `Awaited` reduced each input to. The passthrough is what lets you write `Awaited<ReturnType<typeof fn>>` without first checking whether `fn` is async: if it is not, `Awaited` does nothing.

```quiz
id: ut-awaited-recursion
question: "What is `Awaited<Promise<Promise<string>>>`?"
options:
  - text: "`string` — `Awaited` recurses through nested promises"
    correct: true
  - "`Promise<string>`"
  - "`Promise<Promise<string>>`"
  - "`unknown`"
explain: "`Awaited` is recursive: it keeps unwrapping promise layers until it reaches a non-promise, so a promise of a promise of a string reduces to `string`."
```

## Using it on real async code

Put it together with a value you hold after `await`. The resolved type is derived from the function, so changing what `load` returns updates `Loaded` with nothing to edit:

```console runnable
$ cat > run.ts <<'EOF'
async function load(): Promise<{ id: number; name: string }> {
  return { id: 1, name: "Ada" }
}
type Loaded = Awaited<ReturnType<typeof load>>
async function main() {
  const u: Loaded = await load()
  console.log(u.name)
}
main()
EOF

$ node run.ts
Ada
```

`await load()` resolves to a `{ id: number; name: string }`, and `Loaded` is annotated to match — so `u.name` is a known `string` and prints `Ada`. The annotation is not strictly required here (the compiler infers it from `await`), but naming the resolved type with `Awaited<ReturnType<typeof load>>` lets you reuse it elsewhere, for example as a function parameter that takes an already-resolved user.

```mistakes
- **Typing a held value as the `Promise`.** After `const u = await load()`, `u` is the resolved object, not `Promise<User>`. If you need to name its type, it is `Awaited<ReturnType<typeof load>>`, not `ReturnType<typeof load>`.
- **Reaching for a property through the promise.** `ReturnType<typeof load>["name"]` is an error, because a `Promise` has no `name`. Unwrap first: `Awaited<ReturnType<typeof load>>["name"]`.
- **Thinking `Awaited` needs a promise.** It does not. `Awaited<number>` is `number`. That passthrough is deliberate, so you can apply it to a return type without knowing in advance whether the function is async.
- **Forgetting `Awaited` only models the value type.** It does nothing at runtime — you still write `await` to get the value. `Awaited` is purely how the *type* of that value is named.
```

## Practice

```task
id: ut-awaited-config
title: Name an async function's resolved type
goal: |
  Work in `~/lab/utility-types`. Write `config.ts` with an `async function fetchConfig(): Promise<{ debug: boolean; retries: number }>` that returns `{ debug: true, retries: 3 }`, a `type Config = Awaited<ReturnType<typeof fetchConfig>>`, and an async `main` that does `const c: Config = await fetchConfig()` and prints `c.retries`.

  `Config` must be the resolved object, not the promise. It must type-check cleanly under strict, and running it must print exactly:

  ```
  3
  ```
setup: |
  mkdir -p /home/learner/lab/utility-types
hints:
  - 'The derived type is `Awaited<ReturnType<typeof fetchConfig>>`.'
  - 'Annotate the awaited value: `const c: Config = await fetchConfig()`.'
  - 'Call `main()` at the end so it runs.'
checks:
  - name: The file type-checks cleanly under strict
    run: cd /home/learner/lab/utility-types && tsc --noEmit --strict config.ts && echo clean
    expect: clean
  - name: It derives the resolved type with Awaited and ReturnType
    run: cd /home/learner/lab/utility-types && grep -qF 'Awaited<ReturnType<typeof fetchConfig>>' config.ts && echo ok
    expect: ok
  - name: Running it prints the retries count
    run: cd /home/learner/lab/utility-types && node config.ts
    expect: "3"
solution: |
  cd ~/lab/utility-types
  cat > config.ts <<'EOF'
  async function fetchConfig(): Promise<{ debug: boolean; retries: number }> {
    return { debug: true, retries: 3 }
  }
  type Config = Awaited<ReturnType<typeof fetchConfig>>
  async function main() {
    const c: Config = await fetchConfig()
    console.log(c.retries)
  }
  main()
  EOF
  tsc --noEmit --strict config.ts
  node config.ts
```

```task
id: ut-awaited-parameter
title: Consume a resolved value in a parameter
goal: |
  Still in `~/lab/utility-types`, write `greet.ts` with an `async function getUser(): Promise<{ name: string; age: number }>` that returns `{ name: "Ada", age: 36 }`, and a synchronous `function greet(u: Awaited<ReturnType<typeof getUser>>): string` that returns `"Hi " + u.name`. In an async `main`, call `greet(await getUser())` and print the result.

  The parameter must be typed as the *resolved* user, so `greet` takes a plain object, not a promise. It must type-check cleanly under strict, and running it must print exactly:

  ```
  Hi Ada
  ```
setup: |
  mkdir -p /home/learner/lab/utility-types
hints:
  - 'The parameter type is `Awaited<ReturnType<typeof getUser>>`.'
  - '`greet` is synchronous — it takes the already-resolved value.'
  - 'Pass `await getUser()` into `greet` from inside `main`.'
checks:
  - name: The file type-checks cleanly under strict
    run: cd /home/learner/lab/utility-types && tsc --noEmit --strict greet.ts && echo clean
    expect: clean
  - name: The parameter is the resolved type
    run: cd /home/learner/lab/utility-types && grep -qF 'Awaited<ReturnType<typeof getUser>>' greet.ts && echo ok
    expect: ok
  - name: Running it prints the greeting
    run: cd /home/learner/lab/utility-types && node greet.ts
    expect: Hi Ada
solution: |
  cd ~/lab/utility-types
  cat > greet.ts <<'EOF'
  async function getUser(): Promise<{ name: string; age: number }> {
    return { name: "Ada", age: 36 }
  }
  function greet(u: Awaited<ReturnType<typeof getUser>>): string {
    return "Hi " + u.name
  }
  async function main() {
    console.log(greet(await getUser()))
  }
  main()
  EOF
  tsc --noEmit --strict greet.ts
  node greet.ts
```
