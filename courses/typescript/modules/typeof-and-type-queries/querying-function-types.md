---
id: querying-function-types
title: "Querying function types"
summary: "A function is a value, so `typeof fn` is its full type — the parameter list and the return type, exactly as the compiler inferred them. On its own that lets you type another variable to match a function. Combined with the built-in `ReturnType<...>` and `Parameters<...>`, it lets you pull a function's return type or argument tuple back out as a type you can name, so a result type stays tied to the function that produces it. This lesson reads all three from a real function."
minutes: 24
objectives:
  - "Read a function's whole type with `typeof fn`"
  - "Extract a function's return type with `ReturnType<typeof fn>`"
  - "Extract a function's parameter tuple with `Parameters<typeof fn>`"
  - "Keep a derived type in step with the function it comes from"
  - "Know that these utilities take a function *type*, which is why `typeof` goes first"
sources:
  - title: "TypeScript Handbook: The typeof type operator"
    url: https://www.typescriptlang.org/docs/handbook/2/typeof-types.html
  - title: "TypeScript Handbook: Utility Types"
    url: https://www.typescriptlang.org/docs/handbook/utility-types.html
resources:
  - title: "TypeScript Handbook: More on Functions"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html
    kind: docs
    note: "What a function type is made of — parameters and a return type — which is exactly what `typeof fn` reports. The module [[functions-as-types]] builds these by hand; here you read one off an existing function."
  - title: "TypeScript source: ReturnType and Parameters"
    url: https://github.com/microsoft/TypeScript/blob/main/src/lib/es5.d.ts
    kind: reference
    note: "The library definitions of `ReturnType` and `Parameters`, both built from a conditional type with `infer`. You will rebuild them in the module [[infer-and-inference]]; for now you only use them."
---

## A function is a value, so typeof reads its type

A function declaration creates a value — you can pass it, store it, call it. So the type-level `typeof` works on it, and gives back the function's whole type. Reveal it by assigning something that does not fit:

```console runnable
$ mkdir -p ~/lab/typeof-and-type-queries

$ cd ~/lab/typeof-and-type-queries

$ cat > sig.ts <<'EOF'
function makeUser(name: string, age: number) {
  return { name, age, active: true }
}
const bad: typeof makeUser = 5
EOF

$ tsc --noEmit sig.ts
sig.ts(4,7): error TS2322: Type 'number' is not assignable to type '(name: string, age: number) => { name: string; age: number; active: boolean; }'.
```

`typeof makeUser` is `(name: string, age: number) => { name: string; age: number; active: boolean; }` — the parameters and the inferred return type, the complete signature. Note the return type was inferred: you never wrote `{ name: string; age: number; active: boolean }` anywhere, and `typeof` still recovered it. That is the point — the function is the single place the shape is defined, and `typeof` reads it.

## Pulling out the return type

Often you do not want the whole signature, only the type the function returns — to type the variable that stores a call's result, say. The built-in `ReturnType<F>` does that, but it takes a function **type**, not a function value. So you feed it `typeof fn`:

```console runnable
$ cat > ret.ts <<'EOF'
function makeUser(name: string, age: number) {
  return { name, age, active: true }
}
const badReturn: ReturnType<typeof makeUser> = "x"
const badArgs: Parameters<typeof makeUser> = "x"
EOF

$ tsc --noEmit ret.ts
ret.ts(4,7): error TS2322: Type 'string' is not assignable to type '{ name: string; age: number; active: boolean; }'.
ret.ts(5,7): error TS2322: Type 'string' is not assignable to type '[name: string, age: number]'.
```

`ReturnType<typeof makeUser>` is `{ name: string; age: number; active: boolean; }` — the object the function returns. And `Parameters<typeof makeUser>` is `[name: string, age: number]`, a **tuple** of the argument types, with the parameter names kept as labels. The `typeof` is doing the real work here: it turns the value `makeUser` into a function type, and only then can `ReturnType` and `Parameters` read it. Write `ReturnType<makeUser>` without the `typeof` and the compiler rejects it, because `makeUser` is a value, not a type.

```quiz
id: qft-why-typeof
question: "Why do you write `ReturnType<typeof fn>` and not `ReturnType<fn>`?"
options:
  - text: "`ReturnType` takes a function *type*; `typeof fn` turns the function value into that type"
    correct: true
  - "`typeof` makes the result run faster at runtime"
  - "`ReturnType<fn>` returns a string, not a type"
  - "The `typeof` is optional and only aids readability"
explain: "`fn` is a value, but `ReturnType<F>` expects a type argument. `typeof fn` converts the value into its function type, which `ReturnType` can then inspect. Without `typeof`, you are passing a value where a type is required."
```

## Keeping the derived type in step

The reason to derive instead of re-declare is that the two then cannot drift apart. Type a helper's parameter as `ReturnType<typeof makeUser>`, and the day `makeUser` grows a field, the helper's parameter type grows with it — no second edit, no mismatch:

```console runnable
$ cat > use.ts <<'EOF'
function makeUser(name: string, age: number) {
  return { name, age, active: true }
}
type User = ReturnType<typeof makeUser>

function greet(u: User): string {
  return u.name + " is " + (u.active ? "active" : "inactive")
}

const u = makeUser("Ada", 36)
console.log(greet(u))
console.log(makeUser("Linus", 54).age)
EOF

$ node use.ts
Ada is active
54
```

`greet` takes a `User`, which is `ReturnType<typeof makeUser>`. It never names the shape itself. If `makeUser` later returned `{ name, age, active, email }`, `User` would include `email` automatically, and `greet` would keep compiling. The function is the source of truth; the type follows it.

```quiz
id: qft-parameters-shape
question: "For `function f(a: string, b: number) {}`, what is `Parameters<typeof f>`?"
options:
  - text: "`[a: string, b: number]` — a tuple of the parameter types, with labels"
    correct: true
  - "`string | number` — a union of the parameter types"
  - "`{ a: string; b: number }` — an object of the parameters"
  - "`string` — only the first parameter"
explain: "`Parameters<F>` returns the argument list as a tuple type, preserving the parameter names as labels. Here that is `[a: string, b: number]`. The return type comes from the separate `ReturnType<F>`."
```

```mistakes
- **Writing `ReturnType<fn>` without `typeof`.** `ReturnType` and `Parameters` take a *type*. A function value must be turned into its type with `typeof` first.
- **Re-declaring a return type by hand.** If you copy a function's return shape into a separate type, the two drift the moment the function changes. Derive it with `ReturnType<typeof fn>` and keep one source.
- **Expecting `Parameters` to be an object.** It is a *tuple* — positional, with labels — not a keyed object. Index it with `[0]`, `[1]` to reach one parameter's type.
- **Forgetting the return type was inferred.** `typeof fn` reports the inferred return type. If you want it pinned, annotate the function's return type explicitly; `typeof` will then report that.
```

## Practice

```task
id: qft-derive-return
title: Derive a function's return type
goal: |
  Work in `~/lab/typeof-and-type-queries`. Write `build.ts` with a function `buildTag(label: string)` that returns `{ label, closed: false }`, a `type Tag = ReturnType<typeof buildTag>`, and a function `render(t: Tag): string` returning `t.label`. Call `render(buildTag("x"))` and print it.

  Running it must print exactly:

  ```
  x
  ```

  And `tsc --noEmit build.ts` must be clean.
setup: |
  mkdir -p /home/learner/lab/typeof-and-type-queries
hints:
  - 'Let `buildTag` infer its return type — do not annotate it.'
  - 'Derive the type with `ReturnType<typeof buildTag>`, not by re-writing the shape.'
  - 'Print `render(buildTag("x"))`.'
checks:
  - name: The file type-checks cleanly
    run: cd /home/learner/lab/typeof-and-type-queries && tsc --noEmit build.ts && echo clean
    expect: clean
  - name: It derives the return type rather than re-declaring it
    run: cd /home/learner/lab/typeof-and-type-queries && grep -q 'ReturnType<typeof buildTag>' build.ts && echo ok
    expect: ok
  - name: Running it prints the label
    run: cd /home/learner/lab/typeof-and-type-queries && node build.ts
    expect: 'x'
solution: |
  cd ~/lab/typeof-and-type-queries
  cat > build.ts <<'EOF'
  function buildTag(label: string) {
    return { label, closed: false }
  }
  type Tag = ReturnType<typeof buildTag>
  function render(t: Tag): string {
    return t.label
  }
  console.log(render(buildTag("x")))
  EOF
  tsc --noEmit build.ts
  node build.ts
```

```task
id: qft-first-parameter
title: Reach the first parameter's type
goal: |
  Still in `~/lab/typeof-and-type-queries`, write `firstparam.ts` with a function `connect(host: string, port: number)` that returns `host + ":" + port`, then a line that deliberately misuses the first parameter's type: `const probe: Parameters<typeof connect>[0] = 123`.

  Run `tsc --noEmit firstparam.ts` and confirm it fails because `Parameters<typeof connect>[0]` is `string`:

  ```
  firstparam.ts(4,7): error TS2322: Type 'number' is not assignable to type 'string'.
  ```
setup: |
  mkdir -p /home/learner/lab/typeof-and-type-queries
hints:
  - '`Parameters<typeof connect>` is the tuple `[host: string, port: number]`.'
  - 'Index it with `[0]` to reach the first parameter type, `string`.'
  - 'Assigning `123` to a `string` is the error you want.'
checks:
  - name: Indexing the parameter tuple reaches the string type
    run: cd /home/learner/lab/typeof-and-type-queries && tsc --noEmit firstparam.ts 2>&1 | grep -q "not assignable to type 'string'" && echo ok
    expect: ok
solution: |
  cd ~/lab/typeof-and-type-queries
  cat > firstparam.ts <<'EOF'
  function connect(host: string, port: number) {
    return host + ":" + port
  }
  const probe: Parameters<typeof connect>[0] = 123
  EOF
  tsc --noEmit firstparam.ts
```
