---
id: pick-omit-and-record
title: "Pick, Omit and Record"
summary: "Three utilities build a new object type out of an existing one's keys. `Pick<T, K>` keeps only the keys you name; `Omit<T, K>` keeps everything except the keys you name; and `Record<K, V>` builds a fresh object type with a chosen set of keys all mapped to one value type. This lesson derives a public view and a safe view of a record with `Pick` and `Omit`, builds a permission table with `Record`, and meets the one sharp edge: `Pick` rejects a key that does not exist, but `Omit` silently accepts a typo, because its key parameter is not constrained to the type's keys."
minutes: 25
objectives:
  - "Keep a subset of keys with `Pick<T, K>`"
  - "Drop a subset of keys with `Omit<T, K>`"
  - "Build an object type from keys and one value type with `Record<K, V>`"
  - "Know why a typo'd key errors in `Pick` but not in `Omit`"
  - "Choose `Pick` versus `Omit` by which list is shorter and more stable"
sources:
  - title: "TypeScript Handbook: Utility Types"
    url: https://www.typescriptlang.org/docs/handbook/utility-types.html
  - title: "TypeScript Handbook: keyof Type Operator"
    url: https://www.typescriptlang.org/docs/handbook/2/keyof-types.html
resources:
  - title: "TypeScript source: lib.es5.d.ts"
    url: https://github.com/microsoft/TypeScript/blob/main/src/lib/es5.d.ts
    kind: reference
    note: "`Pick` and `Record` are defined here; `Omit` is `Pick<T, Exclude<keyof T, K>>`. Reading the three definitions explains exactly why `Omit`'s key parameter is loose."
  - title: "MDN: Object"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Object
    kind: docs
    note: "A `Record<K, V>` is TypeScript's type for the plain objects this page documents — a set of keys each holding one kind of value."
---

## Three ways to shape an object type

Where the modifier utilities flip flags, these three rebuild the *set of keys*. `Pick<T, K>` keeps the keys in `K` and drops the rest. `Omit<T, K>` does the reverse — keeps everything except `K`. `Record<K, V>` starts from nothing and builds an object type whose keys are `K` and whose every value is `V`. Together they cover almost every "I need a type like this one, but..." situation.

`Pick` is the tool for a narrowed view. Given a full `User`, derive the shape a public API should return — just the safe fields:

```console runnable
$ mkdir -p ~/lab/utility-types

$ cd ~/lab/utility-types

$ cat > views.ts <<'EOF'
type User = { id: number; name: string; email: string; password: string }
type PublicUser = Pick<User, "id" | "name">
type SafeUser = Omit<User, "password">
declare const p: PublicUser
declare const s: SafeUser
EOF

$ tsc --declaration --emitDeclarationOnly views.ts

$ cat views.d.ts
type User = {
    id: number;
    name: string;
    email: string;
    password: string;
};
type PublicUser = Pick<User, "id" | "name">;
type SafeUser = Omit<User, "password">;
declare const p: PublicUser;
declare const s: SafeUser;
```

`PublicUser` is `{ id: number; name: string }` — the two keys you picked. `SafeUser` is everything but `password` — `id`, `name`, `email`. The two reach the same kind of result from opposite directions: `Pick` names what to keep, `Omit` names what to drop. Choose whichever list is shorter and less likely to change: a view of two fields out of twenty wants `Pick`; a record with one secret to hide wants `Omit`.

```quiz
id: ut-pick-omit-dual
question: "`Omit<T, K>` is equivalent to which expression?"
options:
  - text: "`Pick<T, Exclude<keyof T, K>>` — pick every key except those in `K`"
    correct: true
  - "`Partial<Pick<T, K>>`"
  - "`Record<K, T[K]>`"
  - "`Readonly<Pick<T, K>>`"
explain: "`Omit` is defined as `Pick<T, Exclude<keyof T, K>>`: take all the keys, exclude the ones in `K`, and pick what remains. That definition is also why its `K` is not constrained to `keyof T`."
```

## Record builds a type from keys and one value

`Record<K, V>` is the one that builds a type rather than narrowing one. Give it a union of keys and a value type, and every key is required with that value. It is the right type for a lookup table or a map with known keys:

```console runnable
$ cat > record.ts <<'EOF'
type Role = "admin" | "editor" | "viewer"
type Access = Record<Role, boolean>

const perms: Access = { admin: true, editor: true, viewer: false }
const scores: Record<string, number> = {}
scores["ada"] = 90
console.log(perms.editor, scores["ada"])
EOF

$ node record.ts
true 90
```

`Record<Role, boolean>` demands exactly the three role keys, each a boolean — leave one out and it is `TS2741`, the missing-property error. `Record<string, number>` is the open version: any string key, each holding a number, which is how you type a dictionary whose keys are not known ahead of time. The first is a closed table; the second is a map. Both are `Record`, differing only in whether the key type is a finite union or `string`.

## The Omit footgun

Here is the sharp edge. `Pick<T, K>` constrains `K` to `keyof T`, so a mistyped key is a compile error. `Omit<T, K>` does **not** — its `K` is `keyof any` (`string | number | symbol`), so a mistyped key is silently accepted and nothing is dropped. Put a typo in each and watch only one fail:

```console runnable
$ cat > typo.ts <<'EOF'
type User = { id: number; name: string; password: string }
type Picked = Pick<User, "passwrd">
type Omitted = Omit<User, "passwrd">
EOF

$ tsc --noEmit typo.ts
typo.ts(2,26): error TS2344: Type '"passwrd"' does not satisfy the constraint 'keyof User'.
```

Only the `Pick` line errors, with `TS2344`: `"passwrd"` is not a key of `User`. The `Omit` line compiles clean. That silence is dangerous — you *meant* to drop `password`, but because the key is misspelled, `Omit` drops nothing and the secret stays in the type. Prove it by building a value of the typo'd `Omit` type without the field:

```console runnable
$ cat > proof.ts <<'EOF'
type User = { id: number; name: string; password: string }
type Oops = Omit<User, "passwrd">
const o: Oops = { id: 1, name: "ada" }
EOF

$ tsc --noEmit proof.ts
proof.ts(3,7): error TS2741: Property 'password' is missing in type '{ id: number; name: string; }' but required in type 'Oops'.
```

`password` is still **required** in `Oops` — the `Omit` removed nothing. A spelled-wrong `Omit` is a type that quietly does less than you think. The lesson: when you `Omit` a key, check the key is spelled right, because the compiler will not check it for you.

```quiz
id: ut-omit-typo
question: "`type Safe = Omit<User, \"passwrd\">` with a misspelled key. What happens?"
options:
  - text: "It compiles clean and drops nothing — `Omit`'s key is not constrained to `keyof User`"
    correct: true
  - "`TS2344` — the key does not satisfy `keyof User`"
  - "It drops the closest-matching key, `password`"
  - "`TS2741` — property is missing"
explain: "`Omit<T, K>` accepts any `string | number | symbol` as `K`, so a typo is legal and removes nothing. `Pick` constrains `K` to `keyof T`, so the same typo there is `TS2344`."
```

## Practice

```task
id: ut-pick-view
title: Derive a public view with Pick
goal: |
  Work in `~/lab/utility-types`. Write `profile.ts` with a `type Account = { id: number; handle: string; email: string; token: string }`, a derived `type Card = Pick<Account, "id" | "handle">`, and a `const card: Card = { id: 9, handle: "ada" }`. Print `card.handle`.

  The derived type must have only `id` and `handle`. It must type-check cleanly under strict, and running it must print exactly:

  ```
  ada
  ```
setup: |
  mkdir -p /home/learner/lab/utility-types
hints:
  - 'Use `Pick<Account, "id" | "handle">`.'
  - 'A value with `email` or `token` would be rejected by excess-property checking.'
  - 'Print with `console.log(card.handle)`.'
checks:
  - name: The file type-checks cleanly under strict
    run: cd /home/learner/lab/utility-types && tsc --noEmit --strict profile.ts && echo clean
    expect: clean
  - name: It derives the view with Pick
    run: cd /home/learner/lab/utility-types && grep -qF 'Pick<Account,' profile.ts && echo ok
    expect: ok
  - name: Running it prints the handle
    run: cd /home/learner/lab/utility-types && node profile.ts
    expect: ada
solution: |
  cd ~/lab/utility-types
  cat > profile.ts <<'EOF'
  type Account = { id: number; handle: string; email: string; token: string }
  type Card = Pick<Account, "id" | "handle">
  const card: Card = { id: 9, handle: "ada" }
  console.log(card.handle)
  EOF
  tsc --noEmit --strict profile.ts
  node profile.ts
```

```task
id: ut-record-table
title: Build a lookup table with Record
goal: |
  Still in `~/lab/utility-types`, write `labels.ts` with a `type Status = "open" | "closed" | "merged"`, a `const label: Record<Status, string> = { open: "Open", closed: "Closed", merged: "Merged" }`, and a line that prints `label.merged`.

  The `Record` must require all three status keys. It must type-check cleanly under strict, and running it must print exactly:

  ```
  Merged
  ```
setup: |
  mkdir -p /home/learner/lab/utility-types
hints:
  - 'Use `Record<Status, string>`.'
  - 'All three keys — open, closed, merged — are required.'
  - 'Print with `console.log(label.merged)`.'
checks:
  - name: The file type-checks cleanly under strict
    run: cd /home/learner/lab/utility-types && tsc --noEmit --strict labels.ts && echo clean
    expect: clean
  - name: It builds the table with Record
    run: cd /home/learner/lab/utility-types && grep -qF 'Record<Status, string>' labels.ts && echo ok
    expect: ok
  - name: Running it prints the merged label
    run: cd /home/learner/lab/utility-types && node labels.ts
    expect: Merged
solution: |
  cd ~/lab/utility-types
  cat > labels.ts <<'EOF'
  type Status = "open" | "closed" | "merged"
  const label: Record<Status, string> = { open: "Open", closed: "Closed", merged: "Merged" }
  console.log(label.merged)
  EOF
  tsc --noEmit --strict labels.ts
  node labels.ts
```
