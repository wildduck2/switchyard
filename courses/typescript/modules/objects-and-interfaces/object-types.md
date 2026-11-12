---
id: object-types
title: Object types
summary: "Most values in a real program are objects, and you describe an object's shape by listing its members and their types inline — `{ x: number; y: number }`. This lesson writes an inline object type, shows the two errors the compiler gives when a value does not match — a missing property and an extra one — and explains the surprising rule that the extra-property error fires only on a fresh object literal, not on a value assigned through a variable."
minutes: 20
objectives:
  - "Annotate an object's shape inline with `{ member: type; ... }`"
  - "Read the error for a missing required property (TS2741)"
  - "Read the excess-property error on a fresh literal (TS2353)"
  - "Explain why excess-property checking applies only to fresh literals"
  - "Separate an object's type from the object value itself"
sources:
  - title: "TypeScript Handbook: Object Types"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html
  - title: "TypeScript Handbook: Everyday Types — object types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#object-types
  - title: "MDN: Working with objects"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Working_with_objects
resources:
  - title: "TypeScript Handbook: Excess property checks"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html#excess-property-checks
    kind: docs
    note: "The exact rule behind the TS2353 error in this lesson — why a fresh object literal is checked for extra keys when a variable is not. The reference for the most surprising behaviour here."
  - title: "MDN: Object initializer"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Object_initializer
    kind: reference
    note: "The runtime syntax for building the objects you are typing — shorthand properties, computed keys and the spread you will meet again in later modules."
---

## Describing a shape inline

An object type lists each member and its type between braces. You can write it directly in an annotation, and a value must have every member, each of the right type:

```console runnable
$ mkdir -p ~/lab/objects-and-interfaces/object-types

$ cd ~/lab/objects-and-interfaces/object-types

$ cat > point.ts <<'EOF'
const p: { x: number; y: number } = { x: 1, y: 2 }
console.log(p.x + p.y)
EOF

$ node point.ts
3
```

The annotation `{ x: number; y: number }` says "an object with a numeric `x` and a numeric `y`." The value `{ x: 1, y: 2 }` matches, so it type-checks, and at runtime it is an ordinary object. Members are separated by a semicolon or a comma inside the braces; a newline works too.

## A missing property is an error

Leave out a required member and the compiler names exactly what is missing:

```console runnable
$ cat > missing.ts <<'EOF'
const p: { x: number; y: number } = { x: 1 }
EOF

$ tsc --noEmit missing.ts
missing.ts(1,7): error TS2741: Property 'y' is missing in type '{ x: number; }' but required in type '{ x: number; y: number; }'.
```

`TS2741` points at the variable and tells you both sides: the type you gave (`{ x: number; }`) is missing `y`, which the target type requires. Every member in an object type is required unless you mark it optional — the subject of a later lesson in this module.

## An extra property is an error too — on a literal

Now the surprising half. Add a property the type does not mention, and you also get an error:

```console runnable
$ cat > excess.ts <<'EOF'
const p: { x: number } = { x: 1, z: 9 }
EOF

$ tsc --noEmit excess.ts
excess.ts(1,34): error TS2353: Object literal may only specify known properties, and 'z' does not exist in type '{ x: number; }'.
```

`TS2353` is the **excess-property check**. When you assign a fresh object literal directly to a typed slot, TypeScript flags keys the type does not declare, on the reasoning that a `z` you wrote by hand is almost certainly a typo or a mistake — you meant a key the type has.

Here is what makes it surprising: assign the *same* object through a variable first, and the error disappears:

```console runnable
$ cat > widen.ts <<'EOF'
const extra = { x: 1, z: 9 }
const p: { x: number } = extra
console.log(p.x)
EOF

$ node widen.ts
1
```

No error. Once the object is held in `extra`, it is no longer a *fresh literal* at the point of assignment, so the excess-property check does not apply — only ordinary assignability does, and an object with an extra property is assignable to a type that asks for less. The extra-key check is a special courtesy for literals written in place, not a general rule. Knowing this saves you from a confusing afternoon: the error is about *where the literal is*, not about the object having too many keys.

```quiz
id: ot-excess-literal
question: "Why does `const p: { x: number } = { x: 1, z: 9 }` error, but assigning the same object through a variable does not?"
options:
  - text: "Excess-property checking applies only to a fresh object literal assigned directly; a value held in a variable is checked only for ordinary assignability"
    correct: true
  - "The variable version has a different type for `z`"
  - "`const` turns off the check"
  - "It is a compiler bug"
explain: "A fresh literal written directly in the assignment is checked for extra keys (TS2353), because an unexpected key is probably a typo. Once the object lives in a variable, only assignability matters, and having extra properties is fine there."
```

```quiz
id: ot-missing
question: "What does TS2741, `Property 'y' is missing ... but required`, tell you?"
options:
  - text: "The value lacks a member the target object type requires"
    correct: true
  - "The value has an extra member"
  - "`y` has the wrong type"
  - "The file cannot be parsed"
explain: "TS2741 is the missing-property error: every member of an object type is required unless marked optional, and the value left one out. The message names the member and both types."
```

## The type is not the value

One habit to build early: an object *type* describes a shape, and it is a separate thing from any *value* of that shape. The same type can describe many objects, and the type exists only at compile time — it is erased from the output. The next lesson gives these shapes a name with `interface`, so you can write the shape once and reuse it instead of repeating the braces everywhere.

```mistakes
- **Reading TS2353 as "too many properties."** It is really "a fresh literal has a key the type does not know." Assigning through a variable sidesteps it; the fix is usually to correct a typo or add the key to the type.
- **Assuming every object member is optional.** Members are required by default. A missing one is TS2741. Mark a member optional with `?` when it may be absent.
- **Confusing the type with the object.** `{ x: number }` is a type; `{ x: 1 }` is a value. The type is erased at runtime; only the value remains.
- **Using a comma vs semicolon inconsistently.** Both separate members inside an object type. Pick one; the compiler accepts either.
```

## Practice

```task
id: ot-shape
title: Annotate an object's shape
goal: |
  Work in `~/lab/objects-and-interfaces/object-types`. Write `user.ts` with a `const user` annotated as `{ name: string; age: number }`, set to a matching value (use your own name and an age), and print `name` and `age` on one line separated by a space.

  For the value `{ name: "Ada", age: 36 }` the output is:

  ```
  Ada 36
  ```
setup: |
  mkdir -p /home/learner/lab/objects-and-interfaces/object-types
hints:
  - 'The annotation is `{ name: string; age: number }`.'
  - 'Print with `console.log(user.name, user.age)`.'
  - 'Every member is required — include both.'
checks:
  - name: The object prints its two members
    run: cd /home/learner/lab/objects-and-interfaces/object-types && node user.ts
    match: '^\S+ \d+$'
solution: |
  cd ~/lab/objects-and-interfaces/object-types
  cat > user.ts <<'EOF'
  const user: { name: string; age: number } = { name: "Ada", age: 36 }
  console.log(user.name, user.age)
  EOF
  node user.ts
```

```task
id: ot-catch-excess
title: Catch a stray property
goal: |
  Still in `~/lab/objects-and-interfaces/object-types`, write `typo.ts` with a `const p` annotated `{ x: number }` but assigned the fresh literal `{ x: 1, z: 9 }` — a stray `z`. Run `tsc --noEmit typo.ts`, capture the output into `report.txt`, and confirm it reported `TS2353` — the excess-property check catching the stray key.
setup: |
  mkdir -p /home/learner/lab/objects-and-interfaces/object-types
hints:
  - 'Write the literal directly in the assignment so it is a fresh literal.'
  - 'Capture both streams: `tsc --noEmit typo.ts > report.txt 2>&1`.'
  - 'tsc exits non-zero on the error, so add `|| true` if you chain.'
checks:
  - name: The excess-property check fired
    run: cd /home/learner/lab/objects-and-interfaces/object-types && grep -q 'TS2353' report.txt && echo ok
    expect: ok
solution: |
  cd ~/lab/objects-and-interfaces/object-types
  cat > typo.ts <<'EOF'
  const p: { x: number } = { x: 1, z: 9 }
  EOF
  tsc --noEmit typo.ts > report.txt 2>&1 || true
  cat report.txt
```
