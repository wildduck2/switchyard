---
id: branding-with-intersections
title: "Branding with intersections"
summary: "A brand is a made-up property that you intersect with a primitive type, as in `string & { readonly __brand: \"UserId\" }`. The property exists only in the type system, and a plain `string` is no longer assignable to the branded type. This lesson builds the pattern from the intersection up. It shows the `TS2322` error for a plain string assigned to a brand and the `TS2345` error when two brands meet. It explains why you create a branded value with one deliberate `as`, and it shows that the value is still an ordinary string at runtime, with every string method."
minutes: 25
objectives:
  - "Write a branded type as a primitive intersected with a phantom tag property"
  - "Read the `TS2322` error that rejects a plain string assigned to a brand"
  - "Create a branded value with a deliberate `as` assertion"
  - "See two brands with different tags reject each other with `TS2345`"
  - "Confirm that the brand is erased at runtime and that the value keeps its string methods"
sources:
  - title: "TypeScript Handbook: Everyday Types (type aliases)"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#type-aliases
  - title: "TypeScript Handbook: Object Types (intersection types)"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html#intersection-types
resources:
  - title: "TypeScript Playground: Nominal Typing"
    url: https://www.typescriptlang.org/play/typescript/language-extensions/nominal-typing.ts.html
    kind: docs
    note: "An official Playground example that brands a string with `string & { __brand: ... }`. Its `validateUserInput` function cleans the input and returns it with the brand, and `printName` accepts only the branded type. The example opens in the browser, so you can change the brand and watch the errors."
  - title: "TypeScript Deep Dive: Nominal Typing"
    url: https://basarat.gitbook.io/typescript/main-1/nominaltyping
    kind: reference
    note: "A chapter of basarat's book that shows three other ways to get nominal types, with a generic wrapper object, with an enum intersected with `string` and with a brand property on an interface. Compare them with the phantom property in this lesson."
---

## A phantom property that makes a type distinct

In the why-nominal-typing lesson, the problem was that `UserId` and `string` are the same type. To separate them, give `UserId` a member that a plain `string` does not have, so that a `string` is no longer assignable to it. You do that by intersecting the primitive type with an object type that holds a made-up tag:

```ts
type UserId = string & { readonly __brand: "UserId" }
```

Read `A & B` as "a value that is both an `A` and a `B`". A `UserId` is a value that is both a `string` and an object with a `readonly __brand` property, whose type is the literal `"UserId"`. No ordinary string has that property, so no ordinary string fits the type. The property is a *phantom* property. It exists only in the type and never at runtime, and you never set `__brand` on anything. Its only job is to be a tag that the compiler checks.

A plain `string` lacks that tag, so the kind of assignment that the why-nominal-typing lesson allowed is now an error:

```console runnable
$ mkdir -p ~/lab/branded-and-nominal-types/brand

$ cd ~/lab/branded-and-nominal-types/brand

$ cat > brand.ts <<'EOF'
type UserId = string & { readonly __brand: "UserId" }
const id: UserId = "u1"
EOF

$ tsc --noEmit brand.ts
brand.ts(2,7): error TS2322: Type 'string' is not assignable to type 'UserId'.
  Type 'string' is not assignable to type '{ readonly __brand: "UserId"; }'.
```

`TS2322` is the assignment error, and the position `(2,7)` points at `id` on line 2. The second line of the message gives the reason. The string half of the intersection is fine, but the string has no `__brand`, so it fails the object half. The plain string and the branded type are now different types, which is what branding is for.

## Creating a branded value

If a plain string is rejected, you need another way to create a `UserId`. You use a type assertion, once and on purpose. An `as` assertion tells the compiler to treat a value as a type that it cannot verify. That is the right tool here, because you know that this string is a user id, and the compiler cannot know it. Creating a branded value this way is often called *minting* it:

```console runnable
$ cat > ok.ts <<'EOF'
type UserId = string & { readonly __brand: "UserId" }

function lookupUser(id: UserId): string {
  return "user record for " + id
}

const u = "u1" as UserId
console.log(lookupUser(u))
console.log(u.toUpperCase())
EOF

$ tsc --noEmit ok.ts

$ echo "exit $?"
exit 0
```

`"u1" as UserId` is the one place where a `string` becomes a `UserId`. After it, `u` is a `UserId`, and the call `lookupUser(u)` type-checks. The value is still a real string, because the brand was only ever a type, so string methods work as usual:

```console runnable
$ node ok.ts
user record for u1
U1
```

The first line comes from `lookupUser`. `toUpperCase()` prints `U1`, because at runtime `u` is the plain string `"u1"`. The brand added no data and changed no behavior. It only changed what the compiler lets you do. An `as` at every place that creates a branded value is a bad sign, and the smart-constructors lesson replaces them with one function that checks the value first. For now, the plain `as` shows how the mechanism works.

```quiz
id: bwi-why-error
question: "Why does `const id: UserId = \"u1\"` fail when `UserId = string & { readonly __brand: \"UserId\" }`?"
options:
  - text: "The string `\"u1\"` has no `__brand` property, so it fails the object half of the intersection"
    correct: true
  - "`UserId` is not a subtype of `string`, because the intersection removes the string type"
  - "The `readonly` modifier forbids the assignment, because a readonly property makes the whole type read-only"
  - "An intersection with `string` is always an error, because a primitive type cannot be combined with an object type"
explain: "A `UserId` must be both a `string` and an object with `__brand: \"UserId\"`. A plain string fits the first half but not the second, so it is not assignable, and the compiler reports `TS2322`."
```

## Two brands are two types

The literal type of the tag keeps different brands apart. Give `OrderId` a different `__brand` literal, and the two types become incompatible, so the compiler catches the mix-up from the why-nominal-typing lesson:

```console runnable
$ cat > make.ts <<'EOF'
type UserId = string & { readonly __brand: "UserId" }
type OrderId = string & { readonly __brand: "OrderId" }

function lookupUser(id: UserId): string {
  return "user record for " + id
}

const u = "u1" as UserId
const o = "order-991" as OrderId

console.log(lookupUser(u))
lookupUser(o)
EOF

$ tsc --noEmit make.ts
make.ts(12,12): error TS2345: Argument of type 'OrderId' is not assignable to parameter of type 'UserId'.
  Type 'OrderId' is not assignable to type '{ readonly __brand: "UserId"; }'.
    Types of property '__brand' are incompatible.
      Type '"OrderId"' is not assignable to type '"UserId"'.
```

`TS2345` is the assignment error for a function argument, and the position `(12,12)` points at `o` in `lookupUser(o)` on line 12. Each line of the message goes one level deeper, down to the cause. The `__brand` properties are incompatible, because `"OrderId"` is not `"UserId"`. The two literal types are what make the brands distinct. If both brands used `__brand: "Id"`, they would be the same type again. The valid call `lookupUser(u)` on line 11 is accepted, and only the wrong call is reported.

```quiz
id: bwi-distinct
question: "What makes `UserId` and `OrderId` distinct types rather than the same brand?"
options:
  - text: "Their `__brand` properties have different literal types, `\"UserId\"` and `\"OrderId\"`"
    correct: true
  - "They are declared in different files, because each file gives its types their own identity"
  - "One tag is `readonly` and the other is not, because `readonly` changes assignability"
  - "Every intersection with `string` is unique, because the compiler never compares intersections"
explain: "The literal type of the phantom property tells the brands apart. `\"UserId\"` and `\"OrderId\"` are different literal types, so the two intersections are different types. With the same literal, the two brands would be interchangeable again."
```

```mistakes
- **Forgetting that the brand is a phantom.** You never assign `__brand` at runtime, and no object literal sets it. It exists only in the type. Reading `u.__brand` type-checks, and its type is `"UserId"`, but at runtime the value is `undefined`.
- **Reusing the same brand literal for different types.** Using `string & { __brand: "Id" }` for both a user id and an order id makes them the same type again. Give each brand its own literal.
- **Writing `as` everywhere.** An `as UserId` at every place that creates an id is easy to get wrong, and one wrong assertion gives a value the wrong brand. Create branded values in one function instead, as the smart-constructors lesson shows.
- **Thinking that the brand changes the runtime value.** It adds nothing and removes nothing. A branded string is a string, and a branded number is a number. The brand exists only at compile time.
```

## Practice

```task
id: bwi-build-brand
title: Brand a string and reject a bare one
goal: |
  Work in `~/lab/branded-and-nominal-types/brand`. Write `pid.ts` with a type `type ProductId = string & { readonly __brand: "ProductId" }`, a function `describe(id: ProductId): string` that returns `"product " + id`, a constant `const p = "p-100" as ProductId` and a call `console.log(describe(p))`.

  The file must type-check with `tsc --noEmit`, and the output must be exactly:

  ```
  product p-100
  ```
setup: |
  mkdir -p /home/learner/lab/branded-and-nominal-types/brand
hints:
  - 'Intersect `string` with `{ readonly __brand: "ProductId" }`.'
  - 'Mint the value with a single `as ProductId`.'
  - 'Pass the minted value to `describe`.'
checks:
  - name: The branded file type-checks
    run: cd /home/learner/lab/branded-and-nominal-types/brand && tsc --noEmit pid.ts && echo clean
    expect: clean
  - name: Running it prints the branded id
    run: cd /home/learner/lab/branded-and-nominal-types/brand && node pid.ts
    expect: 'product p-100'
solution: |
  cd ~/lab/branded-and-nominal-types/brand
  cat > pid.ts <<'EOF'
  type ProductId = string & { readonly __brand: "ProductId" }

  function describe(id: ProductId): string {
    return "product " + id
  }

  const p = "p-100" as ProductId
  console.log(describe(p))
  EOF
  node pid.ts
```

```task
id: bwi-reject-bare
title: Prove a bare string is rejected
goal: |
  Work in `~/lab/branded-and-nominal-types/brand`. Write `reject.ts` with a type `type ProductId = string & { readonly __brand: "ProductId" }` and a constant `const bad: ProductId = "p-100"`, which assigns a plain string with no assertion.

  The check runs `tsc --noEmit reject.ts`, and its output must mention `TS2322`.
setup: |
  mkdir -p /home/learner/lab/branded-and-nominal-types/brand
hints:
  - 'Assign the plain string directly, with no `as`.'
  - 'A rejected assignment is `TS2322`.'
  - 'The error says `string` is not assignable to the brand.'
checks:
  - name: The plain string is rejected with TS2322
    run: cd /home/learner/lab/branded-and-nominal-types/brand && tsc --noEmit reject.ts 2>&1 | grep -q 'TS2322' && echo found
    expect: found
solution: |
  cd ~/lab/branded-and-nominal-types/brand
  cat > reject.ts <<'EOF'
  type ProductId = string & { readonly __brand: "ProductId" }
  const bad: ProductId = "p-100"
  EOF
  tsc --noEmit reject.ts
```
