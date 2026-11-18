---
id: awaited-and-promises
title: "Awaited and promises"
summary: "`Awaited<T>` is the type of the value you get when you `await` something. It unwraps a `Promise<T>` to its `T`, unwraps a promise of a promise all the way down and leaves a type that is not a promise unchanged. Combined with `ReturnType<typeof asyncFn>`, which gives the `Promise<...>` that an async function returns, it names the resolved value, the type of what you hold after the `await`. This lesson reads `Awaited<ReturnType<typeof load>>` from a declaration file, shows with a deliberate error that it is the unwrapped object, shows the recursion and the pass-through for other types and runs an async function whose resolved value is typed this way."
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
  - title: "TypeScript Source: lib.es5.d.ts"
    url: https://github.com/microsoft/typescript-go/blob/main/internal/bundled/libs/lib.es5.d.ts
    kind: reference
    note: "The standard library file that defines `Awaited` as a recursive conditional type. It unwraps any object with a callable `then` method, not only a `Promise`, and the declaration of `Promise.all` uses it to type the resolved values."
  - title: "MDN: await"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/await
    kind: docs
    note: "The reference for `await`, which evaluates to the resolved value of a promise. `Awaited` describes the same step in the type system."
---

## The type after await

An `async` function returns a `Promise`, but the value you work with is what the promise resolves to. `Awaited<T>` is that resolved type. Give it `Promise<string>`, and you get `string`. You usually apply it to the return type of an async function, with the `ReturnType<typeof fn>` helper from the function-helpers lesson:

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

The declaration shows that `load` returns `Promise<{ id: number; name: string; }>`, so `ReturnType<typeof load>` is the whole promise. Wrapping it in `Awaited` removes the promise and leaves the object. The alias is printed as written, so to see that `Loaded` is the resolved object and not the promise, assign an empty object and read the error:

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

`Loaded` is `{ id: number; name: string; }`, with no `Promise` around it. The error lists the required properties of the object itself, `id` and `name`, which shows that `Awaited` unwrapped the promise to its value.

```quiz
id: ut-awaited-vs-returntype
question: "`load` is `async` and returns a user object. What is the difference between `ReturnType<typeof load>` and `Awaited<ReturnType<typeof load>>`?"
options:
  - text: "`ReturnType` gives `Promise<User>`, and `Awaited<ReturnType<...>>` gives `User`, the resolved value"
    correct: true
  - "They are the same, because an async function returns its value directly"
  - "`Awaited` wraps the type in a `Promise`, and `ReturnType` removes the promise"
  - "`Awaited` only works on `string`, so the second form is an error"
explain: "An async function's return type is a `Promise`. `ReturnType` reads that `Promise<User>`, and `Awaited` unwraps it to `User`, the type you get after `await`."
```

## Unwrapping, recursion and pass-through

Three behaviors are worth seeing in the compiler's own output. The first is the basic unwrap. `Awaited<Promise<string>>` is `string`:

```console runnable
$ cat > one.ts <<'EOF'
const bad: Awaited<Promise<string>> = 42
EOF

$ tsc --noEmit one.ts
one.ts(1,7): error TS2322: Type 'number' is not assignable to type 'string'.
```

The second is recursion. A promise of a promise unwraps all the way to the inner value, so `Awaited<Promise<Promise<number>>>` is `number`, not `Promise<number>`:

```console runnable
$ cat > nested.ts <<'EOF'
const bad: Awaited<Promise<Promise<number>>> = "x"
EOF

$ tsc --noEmit nested.ts
nested.ts(1,7): error TS2322: Type 'string' is not assignable to type 'number'.
```

The third is the pass-through. A type that is not a promise stays as it is, so `Awaited<number>` is `number`, and applying `Awaited` to a type that is already resolved changes nothing:

```console runnable
$ cat > plain.ts <<'EOF'
const x: Awaited<number> = "s"
EOF

$ tsc --noEmit plain.ts
plain.ts(1,7): error TS2322: Type 'string' is not assignable to type 'number'.
```

Each error ends with the target type, `string`, `number` and `number`, which is what `Awaited` reduced each input to. The pass-through lets you write `Awaited<ReturnType<typeof fn>>` without first checking whether `fn` is async, because if it is not, `Awaited` changes nothing.

```quiz
id: ut-awaited-recursion
question: "What is `Awaited<Promise<Promise<string>>>`?"
options:
  - text: "`string`, because `Awaited` recurses through nested promises"
    correct: true
  - "`Promise<string>`, because `Awaited` removes only the outer promise"
  - "`Promise<Promise<string>>`, because nested promises are left alone"
  - "`unknown`, because a nested promise cannot be resolved"
explain: "`Awaited` is recursive. It keeps unwrapping promise layers until it reaches a type that is not a promise, so a promise of a promise of a string reduces to `string`."
```

## Using it in async code

Now use it for a value that you hold after `await`. The resolved type is derived from the function, so when the return type of `load` changes, `Loaded` changes with it:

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

`await load()` resolves to `{ id: number; name: string }`, which matches the annotation `Loaded`, so `u.name` is a `string`, and the program prints `Ada`. The annotation is optional here, because the compiler infers the type of `u` from the `await`. A named resolved type is useful elsewhere, for example as the type of a parameter that takes a user that has already been loaded, as in the second task.

```mistakes
- **Typing an awaited value as the `Promise`.** After `const u = await load()`, `u` is the resolved object, not `Promise<User>`. To name its type, write `Awaited<ReturnType<typeof load>>`, not `ReturnType<typeof load>`.
- **Reading a property type through the promise.** `ReturnType<typeof load>["name"]` fails with `TS2339: Property 'name' does not exist on type 'Promise<{ id: number; name: string; }>'`. Unwrap the promise first, as in `Awaited<ReturnType<typeof load>>["name"]`.
- **Thinking that `Awaited` needs a promise.** It does not. `Awaited<number>` is `number`. The pass-through is deliberate, so you can apply `Awaited` to a return type without knowing whether the function is async.
- **Forgetting that `Awaited` only names a type.** It does nothing at runtime, so you still write `await` to get the value. `Awaited` only names the type of that value.
```

## Practice

```task
id: ut-awaited-config
title: Name an async function's resolved type
goal: |
  Work in `~/lab/utility-types`. Write `config.ts` with an async function `fetchConfig(): Promise<{ debug: boolean; retries: number }>` that returns `{ debug: true, retries: 3 }`, a type `Config = Awaited<ReturnType<typeof fetchConfig>>` and an async function `main` that runs `const c: Config = await fetchConfig()` and prints `c.retries`. Call `main()` at the end of the file.

  `Config` is the resolved object, not the promise. The file must type-check under `strict`, and the output must be exactly:

  ```
  3
  ```
setup: |
  mkdir -p /home/learner/lab/utility-types
hints:
  - 'The derived type is `Awaited<ReturnType<typeof fetchConfig>>`.'
  - 'Annotate the awaited value, as in `const c: Config = await fetchConfig()`.'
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
  Still in `~/lab/utility-types`, write `greet.ts` with an async function `getUser(): Promise<{ name: string; age: number }>` that returns `{ name: "Ada", age: 36 }` and a synchronous function `greet(u: Awaited<ReturnType<typeof getUser>>): string` that returns `"Hi " + u.name`. In an async function `main`, call `greet(await getUser())` and print the result, and call `main()` at the end of the file.

  The parameter has the type of the resolved user, so `greet` takes a plain object, not a promise. The file must type-check under `strict`, and the output must be exactly:

  ```
  Hi Ada
  ```
setup: |
  mkdir -p /home/learner/lab/utility-types
hints:
  - 'The parameter type is `Awaited<ReturnType<typeof getUser>>`.'
  - '`greet` is synchronous, because it takes the value after it has been resolved.'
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
