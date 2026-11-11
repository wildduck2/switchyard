---
id: the-in-operator
title: The in operator
summary: "When a union is made of object shapes rather than primitives, `typeof` cannot tell them apart — every object is just `\"object\"`. The `in` operator does: `\"swim\" in animal` is true when the object has a `swim` property, and TypeScript reads that test as a type fact, narrowing the union to the members that declare the property on the true side and to the rest on the false side. This lesson narrows an object union by testing for a distinguishing property, uses `in` on a realistic shape union, and covers what `in` does with optional members and at runtime."
minutes: 22
objectives:
  - "Explain why `typeof` cannot distinguish two object types"
  - "Narrow an object union by testing for a property with `in`"
  - "Read which members land on the true and false sides of an `in` check"
  - "Know that `in` also finds optional and inherited properties"
  - "Avoid `in` on a value that might not be an object at runtime"
sources:
  - title: "TypeScript Handbook: The in operator narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#the-in-operator-narrowing
  - title: "MDN: in operator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/in
  - title: "TypeScript Handbook: Object types"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html
resources:
  - title: "TypeScript Handbook: Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
    kind: docs
    note: "The chapter the `in` guard belongs to. Compare it with the `typeof` and `instanceof` sections to see which guard fits which kind of union."
  - title: "MDN: Property accessors"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Property_accessors
    kind: reference
    note: "Background on how properties are looked up — the same lookup `in` tests, including inherited properties up the prototype chain."
---

## typeof is blind to object shape

`typeof` is useful for primitives, but every object — a plain `{}`, an array, a class instance — reports the same `"object"`. So when a union is two different object shapes, `typeof` cannot separate them. Take a union of a `Fish` (which can `swim`) and a `Bird` (which can `fly`). Call `swim` on the union and the compiler stops you, because a `Bird` has no such method:

```console runnable
$ mkdir -p ~/lab/narrowing/in

$ cd ~/lab/narrowing/in

$ cat > move-broken.ts <<'EOF'
type Fish = { swim: () => string }
type Bird = { fly: () => string }
function move(a: Fish | Bird): string {
  return a.swim()
}
EOF

$ tsc --noEmit move-broken.ts
move-broken.ts(4,12): error TS2339: Property 'swim' does not exist on type 'Bird | Fish'.
  Property 'swim' does not exist on type 'Bird'.
```

The same `TS2339` as the `typeof` lesson, and the second line names the arm without `swim` — `Bird`. (Notice the compiler prints the union as `Bird | Fish`, in its own order, not the order you wrote.) You need a check that asks about the object's shape.

## in tests for a property

The `in` operator asks whether an object has a property: `"swim" in a` is `true` when `a` has a `swim` property. TypeScript narrows on it — on the true side, `a` is the members that have `swim`; on the false side, the members that do not:

```console runnable
$ cat > move.ts <<'EOF'
type Fish = { swim: () => string }
type Bird = { fly: () => string }
function move(a: Fish | Bird): string {
  if ("swim" in a) {
    return a.swim()
  }
  return a.fly()
}
console.log(move({ swim: () => "swimming" }))
console.log(move({ fly: () => "flying" }))
EOF

$ tsc --noEmit move.ts

$ node move.ts
swimming
flying
```

Inside `if ("swim" in a)`, `a` narrowed to `Fish`, so `a.swim()` is allowed; past the `if`, the only member left is `Bird`, so `a.fly()` is allowed. The property name in quotes is the whole test — pick one that exactly one side of the union has.

## A realistic shape union

The same guard scales to any object union with a distinguishing property. Here is the classic one — a `Circle` keyed by `radius` and a `Rectangle` keyed by `width` and `height`:

```console runnable
$ cat > area.ts <<'EOF'
type Circle = { radius: number }
type Rectangle = { width: number; height: number }
function area(shape: Circle | Rectangle): number {
  if ("radius" in shape) {
    return Math.PI * shape.radius ** 2
  }
  return shape.width * shape.height
}
console.log(area({ radius: 2 }).toFixed(2))
console.log(area({ width: 3, height: 4 }))
EOF

$ node area.ts
12.57
12
```

`"radius" in shape` picks the circle (area `π · 2² ≈ 12.57`); everything else is the rectangle (`3 · 4 = 12`). A few things worth knowing about `in`:

- It finds **optional and inherited** properties too, not only required own ones. `"x" in obj` is true even if `x` is declared `x?: number`, so a property that is optional on both members cannot discriminate between them — the true side would still hold both.
- At runtime, `in` throws if its right operand is not an object: `"x" in null` is a `TypeError`. The types usually prevent that, but if a value could be `null`, strip the `null` first.
- When your union is *built* for narrowing, a shared literal tag (a `kind` field) is cleaner than probing for distinct property names. That is the discriminated-union pattern, the last lesson in this module. Reach for `in` when the shapes differ naturally and you did not add a tag.

```quiz
id: in-true-side
question: "`type A = { a: number }; type B = { b: number }`. Inside `if (\"a\" in x)` where `x` is `A | B`, what is the type of `x`?"
options:
  - text: "`A` — `in` keeps the members that have the property on the true side"
    correct: true
  - "`B`"
  - "`A | B` — `in` does not narrow"
  - "`{ a: number; b: number }`"
explain: "`\"a\" in x` is true for members that have an `a` property. Only `A` does, so `x` narrows to `A` inside the branch. `B` is what remains in the `else`."
```

```quiz
id: in-optional
question: "Both members of a union declare `id?: string` (optional). Can `if (\"id\" in x)` tell them apart?"
options:
  - text: "No — `in` finds optional properties too, so both members stay on the true side"
    correct: true
  - "Yes — optional properties are ignored by `in`"
  - "Yes — only the member where `id` is set matches"
  - "No — `in` throws a compile error on optional properties"
explain: "`in` tests for the property's presence including optional and inherited ones, so a property both members declare does not discriminate. Pick a property exactly one member has, or add a discriminant tag."
```

```mistakes
- **Choosing a property both members share.** `in` only narrows when the property belongs to one side. A common property (even an optional one) leaves the union unsplit.
- **Using `in` on a possibly-`null` value.** `"k" in x` throws at runtime when `x` is `null` or a primitive. Narrow out `null` first.
- **Reaching for `in` when a tag would be clearer.** If you control the types, a shared `kind` literal reads better and the compiler checks exhaustiveness. Save `in` for shapes you did not design to be discriminated.
- **Misspelling the property string.** `"swm" in a` is a valid expression that is simply always false; the compiler will not catch the typo, and narrowing silently picks the wrong branch.
```

## Practice

```task
id: in-area
title: Narrow a shape union with in
goal: |
  Work in `~/lab/narrowing/in`. Write `area.ts` with `type Circle = { radius: number }`, `type Rectangle = { width: number; height: number }`, and a function `area(shape: Circle | Rectangle): number` that returns `Math.PI * shape.radius ** 2` for a circle and `shape.width * shape.height` for a rectangle. Use `"radius" in shape` to narrow.

  Confirm it type-checks with `tsc --noEmit area.ts`, then print `area({ radius: 2 }).toFixed(2)` and `area({ width: 3, height: 4 })`:

  ```
  12.57
  12
  ```
setup: |
  mkdir -p /home/learner/lab/narrowing/in
hints:
  - 'Guard with `if ("radius" in shape) { ... }` and compute the circle area inside.'
  - 'After the `if`, `shape` is the `Rectangle`; return `shape.width * shape.height`.'
  - 'Circle area is `Math.PI * shape.radius ** 2`.'
checks:
  - name: The function type-checks
    run: cd /home/learner/lab/narrowing/in && tsc --noEmit area.ts && echo clean
    expect: clean
  - name: Both shapes compute correctly
    run: cd /home/learner/lab/narrowing/in && node area.ts
    expect: |
      12.57
      12
  - name: It narrows with the in operator
    run: cd /home/learner/lab/narrowing/in && grep -Eq 'radius.*in shape' area.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/narrowing/in
  cat > area.ts <<'EOF'
  type Circle = { radius: number }
  type Rectangle = { width: number; height: number }
  function area(shape: Circle | Rectangle): number {
    if ("radius" in shape) {
      return Math.PI * shape.radius ** 2
    }
    return shape.width * shape.height
  }
  console.log(area({ radius: 2 }).toFixed(2))
  console.log(area({ width: 3, height: 4 }))
  EOF
  tsc --noEmit area.ts && echo clean
  node area.ts
```

```task
id: in-contact
title: Route by the field that is present
goal: |
  Still in `~/lab/narrowing/in`, write `notify.ts` with `type Emailable = { email: string }`, `type Callable = { phone: string }`, and a function `notify(to: Emailable | Callable): string` that returns `"email " + to.email` when the contact has an email and `"call " + to.phone` otherwise. Narrow with `"email" in to`.

  Print `notify({ email: "a@b.co" })` and `notify({ phone: "555" })`:

  ```
  email a@b.co
  call 555
  ```
setup: |
  mkdir -p /home/learner/lab/narrowing/in
hints:
  - 'Guard with `if ("email" in to) { return "email " + to.email }`.'
  - 'After the guard, `to` is `Callable`; return `"call " + to.phone`.'
  - 'Pick the property exactly one member has — `email` is on `Emailable` only.'
checks:
  - name: The function type-checks
    run: cd /home/learner/lab/narrowing/in && tsc --noEmit notify.ts && echo clean
    expect: clean
  - name: Each contact is routed correctly
    run: cd /home/learner/lab/narrowing/in && node notify.ts
    expect: |
      email a@b.co
      call 555
solution: |
  cd ~/lab/narrowing/in
  cat > notify.ts <<'EOF'
  type Emailable = { email: string }
  type Callable = { phone: string }
  function notify(to: Emailable | Callable): string {
    if ("email" in to) {
      return "email " + to.email
    }
    return "call " + to.phone
  }
  console.log(notify({ email: "a@b.co" }))
  console.log(notify({ phone: "555" }))
  EOF
  tsc --noEmit notify.ts && echo clean
  node notify.ts
```
