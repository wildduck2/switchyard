---
id: function-helpers
title: "Function helpers"
summary: "Four utilities read a type out of a function or class *value* rather than a type you declared. `Parameters<F>` gives the argument list as a tuple, `ReturnType<F>` gives what the function returns, `ConstructorParameters<C>` gives a class constructor's argument tuple, and `InstanceType<C>` gives the type of an instance. Each is paired with the type-level `typeof` — you write `ReturnType<typeof fn>` — so the derived type follows the function automatically when its signature changes. This lesson reads all four from a declaration file, reveals the exact tuples with a deliberate error, and uses them to type a factory that forwards its arguments."
minutes: 25
objectives:
  - "Get a function's argument tuple with `Parameters<typeof fn>`"
  - "Get a function's return type with `ReturnType<typeof fn>`"
  - "Get a constructor's argument tuple with `ConstructorParameters<typeof Cls>`"
  - "Get an instance's type with `InstanceType<typeof Cls>`"
  - "Keep a derived type in sync with the function it comes from"
sources:
  - title: "TypeScript Handbook: Utility Types"
    url: https://www.typescriptlang.org/docs/handbook/utility-types.html
  - title: "TypeScript Handbook: typeof Type Operator"
    url: https://www.typescriptlang.org/docs/handbook/2/typeof-types.html
resources:
  - title: "TypeScript source: lib.es5.d.ts"
    url: https://github.com/microsoft/TypeScript/blob/main/src/lib/es5.d.ts
    kind: reference
    note: "All four are conditional types using `infer` — `ReturnType<T> = T extends (...args: any) => infer R ? R : any`. The module [[infer-and-inference]] is the background for how they pull a piece out of a function type."
  - title: "TypeScript Handbook: Indexed Access Types"
    url: https://www.typescriptlang.org/docs/handbook/2/indexed-access-types.html
    kind: docs
    note: "`Parameters<F>` returns a tuple; indexing it with `[0]`, `[1]` or `[number]` reaches individual argument types. Useful when you want one parameter's type, not the whole list."
---

## Reading a type from a value

The utilities so far took a type and transformed it. These four take a *value* — a function or a class — and read a type back out of it. You pair each with the type-level `typeof` from [[typeof-and-type-queries]], because the function exists as a value and you need its type: `Parameters<typeof fn>`, `ReturnType<typeof fn>`, and the class pair `ConstructorParameters<typeof Cls>` and `InstanceType<typeof Cls>`.

The payoff is that the derived type *follows* the value. Change the function's signature and every type you pulled from it updates with no edit. Start with a function and read its two parts:

```console runnable
$ mkdir -p ~/lab/utility-types

$ cd ~/lab/utility-types

$ cat > parts.ts <<'EOF'
function makeUser(id: number, name: string) {
  return { id, name, active: true }
}
type Args = Parameters<typeof makeUser>
type Result = ReturnType<typeof makeUser>
declare const a: Args
declare const r: Result
EOF

$ tsc --declaration --emitDeclarationOnly parts.ts

$ cat parts.d.ts
declare function makeUser(id: number, name: string): {
    id: number;
    name: string;
    active: boolean;
};
type Args = Parameters<typeof makeUser>;
type Result = ReturnType<typeof makeUser>;
declare const a: Args;
declare const r: Result;
```

`Args` is `Parameters<typeof makeUser>` and `Result` is `ReturnType<typeof makeUser>`. Notice you never wrote the return type of `makeUser` — the compiler inferred `{ id: number; name: string; active: boolean }`, and `ReturnType` reads exactly that. To see the tuple `Parameters` produced, force an error:

```console runnable
$ cat > probe.ts <<'EOF'
function makeUser(id: number, name: string) {
  return { id, name, active: true }
}
type Args = Parameters<typeof makeUser>
const bad: Args = []
EOF

$ tsc --noEmit probe.ts
probe.ts(5,7): error TS2322: Type '[]' is not assignable to type '[id: number, name: string]'.
  Source has 0 element(s) but target requires 2.
```

`Parameters<typeof makeUser>` is the labeled tuple `[id: number, name: string]` — the argument list, in order, with the parameter names carried along. An empty array does not fit, so the error prints the whole tuple type for you to read.

```quiz
id: ut-returntype-infer
question: "`function f() { return 42 }` with no return annotation. What is `ReturnType<typeof f>`?"
options:
  - text: "`number` — `ReturnType` reads the inferred return type"
    correct: true
  - "`void`"
  - "`any`"
  - "`unknown`"
explain: "`ReturnType` reads the function's return type whether you wrote it or the compiler inferred it. Here the inferred return is `number`, so that is what you get."
```

## The class pair

`ConstructorParameters<typeof Cls>` and `InstanceType<typeof Cls>` do the same for a class. One reads the constructor's argument tuple; the other reads the type an instance has. Note both take `typeof Cls` — the class *value* — because a class name used as a type already means the instance type, and these utilities need the constructor:

```console runnable
$ cat > cls.ts <<'EOF'
class Point {
  x: number
  y: number
  constructor(x: number, y: number) {
    this.x = x
    this.y = y
  }
  dist(): number {
    return Math.hypot(this.x, this.y)
  }
}
type Ctor = ConstructorParameters<typeof Point>
type P = InstanceType<typeof Point>
declare const c: Ctor
declare const inst: P
EOF

$ tsc --declaration --emitDeclarationOnly cls.ts

$ cat cls.d.ts
declare class Point {
    x: number;
    y: number;
    constructor(x: number, y: number);
    dist(): number;
}
type Ctor = ConstructorParameters<typeof Point>;
type P = InstanceType<typeof Point>;
declare const c: Ctor;
declare const inst: P;
```

`Ctor` is the constructor's argument tuple, `[x: number, y: number]`. `P` is `InstanceType<typeof Point>`, which is the same as writing `Point` as a type — handy when you are already holding the class value and want its instance type without naming the class twice.

## Putting them together

The reason these exist is to type code that wraps a function or class it did not write. A factory that forwards its arguments to a constructor should accept exactly that constructor's parameters and return exactly its instance — both derived, so a change to `Point` updates the factory for free:

```console runnable
$ cat > factory.ts <<'EOF'
class Point {
  x: number
  y: number
  constructor(x: number, y: number) {
    this.x = x
    this.y = y
  }
  dist(): number {
    return Math.hypot(this.x, this.y)
  }
}
function build(...args: ConstructorParameters<typeof Point>): InstanceType<typeof Point> {
  return new Point(...args)
}
const p = build(3, 4)
console.log(p.dist())
EOF

$ node factory.ts
5
```

`build` takes `ConstructorParameters<typeof Point>` and returns `InstanceType<typeof Point>`, so calling `build(3, 4)` is type-checked against `Point`'s real constructor and the result is a real `Point` — `p.dist()` is available and returns `5`. Add a third constructor parameter to `Point` and `build`'s signature changes with it, with nothing to edit.

```quiz
id: ut-instancetype-typeof
question: "Why is it `InstanceType<typeof Point>` and not `InstanceType<Point>`?"
options:
  - text: "`Point` as a type already means the instance; these utilities need the class value, which is `typeof Point`"
    correct: true
  - "`InstanceType` only accepts a string"
  - "`typeof` makes it run faster"
  - "There is no difference; both work"
explain: "A class name used in type position is the instance type. `ConstructorParameters` and `InstanceType` operate on the constructor function, so they need `typeof Point`, the type of the class value."
```

```mistakes
- **Forgetting the `typeof`.** `ReturnType<makeUser>` is an error — `makeUser` is a value, not a type. You need `ReturnType<typeof makeUser>`. The same goes for all four helpers.
- **Passing `InstanceType` a class name directly.** `InstanceType<Point>` fails because `Point` is already the instance type, not the constructor. It is `InstanceType<typeof Point>`.
- **Re-declaring a return type you could derive.** Writing a separate `type UserResult = { id: number; ... }` next to `makeUser` means two places to update. `ReturnType<typeof makeUser>` stays in sync by construction.
- **Reaching into `Parameters` with the wrong index.** `Parameters<F>` is a tuple, so the first argument's type is `Parameters<F>[0]`, not `Parameters<F>["0"]` or `.first`. Use numeric indices, or `[number]` for the union of all of them.
```

## Practice

```task
id: ut-returntype-derive
title: Derive a return type and reuse it
goal: |
  Work in `~/lab/utility-types`. Write `post.ts` with a function `createPost(title: string)` that returns `{ title, views: 0, slug: title.toLowerCase() }` (no return annotation), a `type Post = ReturnType<typeof createPost>`, and a `const p: Post = { title: "Hi", views: 5, slug: "hi" }`. Print `p.slug`.

  The derived `Post` must match the function's inferred return. It must type-check cleanly under strict, and running it must print exactly:

  ```
  hi
  ```
setup: |
  mkdir -p /home/learner/lab/utility-types
hints:
  - 'Let the compiler infer the return — do not annotate `createPost`.'
  - 'Use `ReturnType<typeof createPost>`.'
  - 'The shape is `{ title: string; views: number; slug: string }`.'
checks:
  - name: The file type-checks cleanly under strict
    run: cd /home/learner/lab/utility-types && tsc --noEmit --strict post.ts && echo clean
    expect: clean
  - name: It derives the type with ReturnType
    run: cd /home/learner/lab/utility-types && grep -qF 'ReturnType<typeof createPost>' post.ts && echo ok
    expect: ok
  - name: Running it prints the slug
    run: cd /home/learner/lab/utility-types && node post.ts
    expect: hi
solution: |
  cd ~/lab/utility-types
  cat > post.ts <<'EOF'
  function createPost(title: string) {
    return { title, views: 0, slug: title.toLowerCase() }
  }
  type Post = ReturnType<typeof createPost>
  const p: Post = { title: "Hi", views: 5, slug: "hi" }
  console.log(p.slug)
  EOF
  tsc --noEmit --strict post.ts
  node post.ts
```

```task
id: ut-parameters-forward
title: Forward arguments with Parameters and ReturnType
goal: |
  Still in `~/lab/utility-types`, write `wrap.ts` with a function `area(w: number, h: number): number` that returns `w * h`, and a wrapper `traced(...args: Parameters<typeof area>): ReturnType<typeof area>` that returns `area(...args)`. Call `traced(3, 4)` and print the result.

  Both the parameter list and the return must be derived from `area`. It must type-check cleanly under strict, and running it must print exactly:

  ```
  12
  ```
setup: |
  mkdir -p /home/learner/lab/utility-types
hints:
  - 'The rest parameter is `...args: Parameters<typeof area>`.'
  - 'The return type is `ReturnType<typeof area>`.'
  - 'Forward with `return area(...args)`.'
checks:
  - name: The file type-checks cleanly under strict
    run: cd /home/learner/lab/utility-types && tsc --noEmit --strict wrap.ts && echo clean
    expect: clean
  - name: It derives both parts from the function
    run: cd /home/learner/lab/utility-types && grep -qF 'Parameters<typeof area>' wrap.ts && grep -qF 'ReturnType<typeof area>' wrap.ts && echo ok
    expect: ok
  - name: Running it prints the area
    run: cd /home/learner/lab/utility-types && node wrap.ts
    expect: "12"
solution: |
  cd ~/lab/utility-types
  cat > wrap.ts <<'EOF'
  function area(w: number, h: number): number {
    return w * h
  }
  function traced(...args: Parameters<typeof area>): ReturnType<typeof area> {
    return area(...args)
  }
  console.log(traced(3, 4))
  EOF
  tsc --noEmit --strict wrap.ts
  node wrap.ts
```
