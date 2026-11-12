---
id: branding-with-intersections
title: "Branding with intersections"
summary: "A brand is a fake property intersected onto a primitive — `string & { readonly __brand: \"UserId\" }` — that exists only in the type system and makes the branded type stop being assignable to a plain `string`. This lesson builds the pattern from the intersection up, shows the `TS2322` you get when you try to assign a bare string into a brand and the `TS2345` when two brands meet, explains why you mint a branded value with a single deliberate `as`, and confirms the value is still an ordinary string at runtime with every string method intact."
minutes: 25
objectives:
  - "Write a branded type as a primitive intersected with a phantom tag property"
  - "Read the `TS2322` that rejects a bare string assigned to a brand"
  - "Mint a branded value with a deliberate `as` assertion"
  - "See two differently-tagged brands reject each other with `TS2345`"
  - "Confirm the brand is erased at runtime and the value keeps its primitive methods"
sources:
  - title: "TypeScript Handbook: Everyday Types (type aliases)"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#type-aliases
  - title: "TypeScript Handbook: Object Types (intersection types)"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html#intersection-types
resources:
  - title: "TypeScript Handbook: Creating Types from Types"
    url: https://www.typescriptlang.org/docs/handbook/2/types-from-types.html
    kind: docs
    note: "The chapter on building new types out of existing ones, where intersection types live. A brand is one small, pointed use of an intersection, so the broader chapter shows the operator in its other roles."
  - title: "TypeScript Deep Dive: Nominal Typing"
    url: https://basarat.gitbook.io/typescript/main-1/nominaltyping
    kind: reference
    note: "A widely-cited write-up of the branding pattern with the same intersection technique. Useful as a second phrasing of why the phantom property works and where people put it."
---

## A phantom property that makes a type distinct

The problem from the last lesson was that `UserId` and `string` are the same type. To separate them, you need to give `UserId` a member that a plain `string` does not have — so that a `string` is no longer assignable to it. The trick is to **intersect** the primitive with an object type carrying a made-up tag:

```console
type UserId = string & { readonly __brand: "UserId" }
```

Read `A & B` as "a value that is both an `A` and a `B`." So a `UserId` is a value that is *both* a `string` *and* an object with a `readonly __brand` property whose type is the literal `"UserId"`. No ordinary string has that property, so no ordinary string satisfies the type. The property is a **phantom**: it exists only in the type, never at runtime — you will never actually set `__brand` on anything. Its entire job is to be a tag the compiler checks.

Because a bare `string` is missing that tag, the assignment the previous lesson allowed is now an error:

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

`TS2322` is the assignment error. The second line pinpoints why: the string half is fine, but `"u1"` has no `__brand`, so it fails the object half of the intersection. The plain string and the branded type are now genuinely different types — which is the whole point.

## Minting a branded value

If a bare string will not do, how do you ever create a `UserId`? You assert it, once, on purpose. A type assertion (`as`) tells the compiler to accept a value as a type it could not verify — and here that is exactly right, because you *know* this particular string is a user id even though the compiler cannot:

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

The `"u1" as UserId` is the single sanctioned doorway from `string` into `UserId`. After it, `u` is a `UserId` and flows into `lookupUser` cleanly. Crucially, the value is still a real string underneath — the brand was only ever a type — so string methods work normally:

```console runnable
$ node ok.ts
user record for u1
U1
```

`toUpperCase()` runs and prints `U1`, because at runtime `u` is just `"u1"`. The brand added no data and changed no behavior; it only changed what the compiler will let you do. (Scattering `as` through your code is a smell — the next lessons replace loose assertions with a single validating constructor. For now, the bare `as` shows the mechanism.)

```quiz
id: bwi-why-error
question: "Why does `const id: UserId = \"u1\"` fail when `UserId = string & { readonly __brand: \"UserId\" }`?"
options:
  - text: "The string `\"u1\"` has no `__brand` property, so it fails the object half of the intersection"
    correct: true
  - "`UserId` is not a subtype of `string`"
  - "The `readonly` modifier forbids assignment"
  - "Intersections with `string` are always illegal"
explain: "A `UserId` must be both a `string` and an object with `__brand: \"UserId\"`. A bare string satisfies the first half but not the second, so it is not assignable — `TS2322`."
```

## Two brands are two types

The tag's literal type is what keeps different brands apart. Give `OrderId` a different `__brand` literal and the two become incompatible, so the mix-up from the first lesson is finally caught:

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

`TS2345` — the function-argument version of the assignment error — stops `lookupUser(o)`. The message walks down to the root cause: the `__brand` properties are incompatible because `"OrderId"` is not `"UserId"`. The differing literal types are what make the two brands distinct; if both used `__brand: "Id"`, they would collapse back into one type. The valid call `lookupUser(u)` on the line above is accepted — only the mismatched one is flagged.

```quiz
id: bwi-distinct
question: "What makes `UserId` and `OrderId` distinct types rather than the same brand?"
options:
  - text: "Their `__brand` properties have different literal types, `\"UserId\"` versus `\"OrderId\"`"
    correct: true
  - "They are declared in different files"
  - "One is `readonly` and the other is not"
  - "`string` intersections are always unique"
explain: "The phantom property's literal type is the discriminator. `\"UserId\"` and `\"OrderId\"` are different literal types, so the two intersections are different types. Identical brand literals would make them interchangeable again."
```

```mistakes
- **Forgetting the brand is phantom.** You never assign `__brand` at runtime; no object literal sets it. It lives only in the type. Trying to read `value.__brand` at runtime gets `undefined`.
- **Reusing the same brand literal for different types.** `string & { __brand: \"Id\" }` for both a user id and an order id makes them the same type again. Give each its own literal.
- **Scattering `as` everywhere.** A bare `as UserId` at every call site is error-prone and defeats the point — one typo mis-brands a value. Centralize minting in a constructor (next lessons).
- **Thinking the brand changes the runtime value.** It adds nothing and removes nothing. A branded string is a string; a branded number is a number. The brand is compile-time only.
```

## Practice

```task
id: bwi-build-brand
title: Brand a string and reject a bare one
goal: |
  Work in `~/lab/branded-and-nominal-types/brand`. Write `pid.ts` defining `type ProductId = string & { readonly __brand: "ProductId" }`, a function `describe(id: ProductId): string` returning `"product " + id`, a minted `const p = "p-100" as ProductId`, and `console.log(describe(p))`.

  The file must type-check with a bare `tsc --noEmit`, and running it must print exactly:

  ```
  product p-100
  ```
setup: |
  mkdir -p /home/learner/lab/branded-and-nominal-types/brand
hints:
  - 'Intersect `string` with `{ readonly __brand: "ProductId" }`.'
  - 'Mint the value with a single `as ProductId`.'
  - 'Pass the minted value into `describe`.'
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
  Still in `~/lab/branded-and-nominal-types/brand`, write `reject.ts` with `type ProductId = string & { readonly __brand: "ProductId" }` and a line `const bad: ProductId = "p-100"` that assigns a bare string with no assertion. Confirm the compiler rejects it with `TS2322`.

  Capture the error by running `tsc --noEmit reject.ts` — it must mention `TS2322`.
setup: |
  mkdir -p /home/learner/lab/branded-and-nominal-types/brand
hints:
  - 'Assign the bare string directly, with no `as`.'
  - 'A rejected assignment is `TS2322`.'
  - 'The error says `string` is not assignable to the brand.'
checks:
  - name: The bare string is rejected as TS2322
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
