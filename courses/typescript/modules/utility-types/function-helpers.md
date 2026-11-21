---
id: function-helpers
title: "Function helpers"
summary: "Four utilities read a type out of a function type or a class type. `Parameters<F>` gives the argument list as a tuple, `ReturnType<F>` gives what the function returns, `ConstructorParameters<C>` gives the argument tuple of a class constructor and `InstanceType<C>` gives the type of an instance. You usually combine them with the type-level `typeof`, as in `ReturnType<typeof fn>`, so the derived type follows the function when its signature changes. This lesson reads all four, shows the exact tuples and the instance type with deliberate errors and uses them to type a factory that forwards its arguments."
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
  - title: "TypeScript Source: lib.es5.d.ts"
    url: https://github.com/microsoft/typescript-go/blob/main/internal/bundled/libs/lib.es5.d.ts
    kind: reference
    note: "The standard library file that defines all four as conditional types with `infer`. For example, `ReturnType<T>` is `T extends (...args: any) => infer R ? R : any`."
  - title: "TypeScript Handbook: Indexed Access Types"
    url: https://www.typescriptlang.org/docs/handbook/2/indexed-access-types.html
    kind: docs
    note: "The reference for indexed access types. `Parameters<F>` is a tuple, so indexing it with `[0]`, `[1]` or `[number]` gives the type of one argument or the union of all of them."
---

## Reading a type from a value

The utilities so far transformed object types and unions. These four read a type out of a function type or a class type. A function or a class in your code is a value, so you get its type with the type-level `typeof` from [[typeof-and-type-queries]] and pass that to the helper, as in `Parameters<typeof fn>` and `ReturnType<typeof fn>`. For a class, the pair is `ConstructorParameters<typeof Cls>` and `InstanceType<typeof Cls>`.

The derived type follows the value. Change the function's signature, and every type that you derived from it changes too, with no edit. Start with a function and read its two parts:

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

The declaration file shows the return type that the compiler inferred for `makeUser`, `{ id: number; name: string; active: boolean; }`, which you never wrote. `active` is `boolean`, not `true`, because the compiler widens the literal `true` in a returned object. `ReturnType` reads that inferred type. The aliases `Args` and `Result` are printed as written, so to see the tuple that `Parameters` produced, force an error:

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

`Parameters<typeof makeUser>` is the labeled tuple `[id: number, name: string]`, which is the argument list in order, with the parameter names as labels. An empty array does not fit, so the error prints the whole tuple type, and the second line says that the tuple requires two elements.

```quiz
id: ut-returntype-infer
question: "`function f() { return 42 }` has no return type annotation. What is `ReturnType<typeof f>`?"
options:
  - text: "`number`, because `ReturnType` reads the inferred return type"
    correct: true
  - "`void`, because no return type was written"
  - "`any`, because the function has no annotation"
  - "`unknown`, because `ReturnType` cannot see an inferred type"
explain: "`ReturnType` reads the function's return type, whether you wrote it or the compiler inferred it. Here the inferred return type is `number`, because the compiler widens the literal `42`."
```

## The class pair

`ConstructorParameters<typeof Cls>` and `InstanceType<typeof Cls>` do the same for a class. The first reads the constructor's argument tuple, and the second reads the type of an instance. Both take `typeof Cls`, the type of the class value, because a class name used as a type already means the instance type, and these utilities need the type of the constructor. Read both results from errors:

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
const c: Ctor = []
const inst: P = { x: 3, y: 4 }
EOF

$ tsc --noEmit cls.ts
cls.ts(14,7): error TS2322: Type '[]' is not assignable to type '[x: number, y: number]'.
  Source has 0 element(s) but target requires 2.
cls.ts(15,7): error TS2741: Property 'dist' is missing in type '{ x: number; y: number; }' but required in type 'Point'.
```

The first error shows that `Ctor` is the constructor's argument tuple, `[x: number, y: number]`. The second shows that `P` is `Point`: an object with `x` and `y` but no `dist` method is not a `Point`, and the message names the type `Point`. With a named class, you can write `Point` directly. `InstanceType` matters in generic code that receives a class as a value, such as a function with a type parameter `C extends new (...args: any) => any`, where `InstanceType<C>` names the type of the objects that `C` creates.

## Putting them together

These helpers are most useful in code that wraps a function or a class that it did not define. A factory that forwards its arguments to a constructor should accept that constructor's parameters and return its instance, both derived from the class, so that a change to `Point` updates the factory too:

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

`build` takes `ConstructorParameters<typeof Point>` and returns `InstanceType<typeof Point>`, so the call `build(3, 4)` is checked against the constructor of `Point`, and the result has the type `Point`. `p.dist()` is available and prints `5`, because `Math.hypot(3, 4)` is `5`. Add a third parameter to the constructor of `Point`, and the signature of `build` changes with it, so the compiler flags every call that does not pass the new argument.

```quiz
id: ut-instancetype-typeof
question: "Why is it `InstanceType<typeof Point>` and not `InstanceType<Point>`?"
options:
  - text: "`Point` as a type already means the instance, and these utilities need the type of the class value, `typeof Point`"
    correct: true
  - "`InstanceType` only accepts a string, and `typeof` turns the class name into one"
  - "`typeof` makes the program run faster, because the class is looked up once"
  - "There is no difference, because both forms compile"
explain: "A class name used in type position is the instance type. `ConstructorParameters` and `InstanceType` operate on the constructor function, so they need `typeof Point`, the type of the class value."
```

```mistakes
- **Forgetting the `typeof`.** `ReturnType<makeUser>` fails with `TS2749`, because `makeUser` is a value, not a type, and the message asks `Did you mean 'typeof makeUser'?`. The same goes for all four helpers.
- **Passing a class name directly to `InstanceType`.** `InstanceType<Point>` fails with `TS2344`, because `Point` is the instance type, and it has no constructor signature. Write `InstanceType<typeof Point>`.
- **Declaring a return type again that you could derive.** A separate `type UserResult = { id: number; ... }` next to `makeUser` is a second place to update. `ReturnType<typeof makeUser>` always matches the function.
- **Indexing `Parameters` past the end.** `Parameters<F>` is a tuple, so the first argument's type is `Parameters<F>[0]`, and `Parameters<F>[number]` is the union of all the argument types. An index past the last parameter, such as `Parameters<typeof makeUser>[2]`, fails with `TS2493: Tuple type '[id: number, name: string]' of length '2' has no element at index '2'`.
```

## Practice

```task
id: ut-returntype-derive
title: Derive a return type and reuse it
goal: |
  Work in `~/lab/utility-types`. Write `post.ts` with a function `createPost(title: string)` that returns `{ title, views: 0, slug: title.toLowerCase() }`, with no return type annotation, a type `Post = ReturnType<typeof createPost>` and a constant `const p: Post = { title: "Hi", views: 5, slug: "hi" }`. Print `p.slug`.

  `Post` is the return type that the compiler inferred for `createPost`. The file must type-check under `strict`, and the output must be exactly:

  ```
  hi
  ```
setup: |
  mkdir -p /home/learner/lab/utility-types
hints:
  - 'Let the compiler infer the return type, and do not annotate `createPost`.'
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
  Still in `~/lab/utility-types`, write `wrap.ts` with a function `area(w: number, h: number): number` that returns `w * h` and a wrapper `traced(...args: Parameters<typeof area>): ReturnType<typeof area>` that returns `area(...args)`. Call `traced(3, 4)` and print the result.

  Both the parameter list and the return type of `traced` come from `area`. The file must type-check under `strict`, and the output must be exactly:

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
