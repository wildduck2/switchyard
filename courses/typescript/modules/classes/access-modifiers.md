---
id: access-modifiers
title: "Access modifiers"
summary: "TypeScript gives a class four levels of visibility: `public` members anyone can touch, `private` members only the class itself can, `protected` members the class and its subclasses share, and `#private` fields that are hidden at runtime too. The first three are compile-time only — the compiler enforces them and then erases them, so a TypeScript `private` field is a perfectly ordinary, reachable property once the code runs. A `#private` field is different: it is real JavaScript privacy that survives into the running program. This lesson shows each modifier, the exact error each wall raises — `TS2341`, `TS2445`, `TS18013` — and proves the compile-time-versus-runtime split by reading the emitted JavaScript."
minutes: 25
objectives:
  - "Control visibility with `public`, `private` and `protected`"
  - "Read the `TS2341` and `TS2445` errors the walls raise"
  - "Explain that TypeScript's modifiers are erased and enforced only at compile time"
  - "Use a `#private` field for privacy that holds at runtime"
  - "Distinguish `#private` (`TS18013`, truly hidden) from `private` (compile-time only)"
sources:
  - title: "TypeScript Handbook: Member Visibility"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html#member-visibility
  - title: "MDN: Private properties"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Classes/Private_properties
  - title: "TypeScript Handbook: Caveats"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html#caveats
resources:
  - title: "TypeScript Handbook: private, protected and public"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html#private
    kind: docs
    note: "The reference for the three keyword modifiers and the rule that they are a compile-time construct only, which this lesson demonstrates by reading the emitted JavaScript."
  - title: "MDN: in operator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/in
    kind: reference
    note: "The `#field in obj` form, the sanctioned way to test for a `#private` field from inside the class. The runtime check behind real JavaScript privacy."
---

## Four walls

By default every member of a class is **public** — reachable from anywhere. When you want to hide the inside of a class from its users, you mark members with a visibility modifier. TypeScript has three keyword modifiers and one syntax modifier:

| Modifier | Reachable from | Enforced |
|----------|----------------|----------|
| `public` (the default) | anywhere | — |
| `private` | inside the same class only | compile time |
| `protected` | the class and its subclasses | compile time |
| `#name` | inside the same class only | compile **and** runtime |

The first three are keywords you write before the member. The fourth is a `#` on the name itself, and it is the one that behaves differently — more on that below. Start with `private`:

```console runnable
$ mkdir -p ~/lab/classes/access-modifiers

$ cd ~/lab/classes/access-modifiers

$ cat > account.ts <<'EOF'
class Account {
  private balance = 100
  deposit(amount: number) {
    this.balance += amount
    return this.balance
  }
}
const a = new Account()
console.log(a.deposit(50))
console.log(a.balance)
EOF

$ tsc --noEmit account.ts
account.ts(10,15): error TS2341: Property 'balance' is private and only accessible within class 'Account'.
```

`deposit` is public, so `a.deposit(50)` is fine. But `balance` is `private`, so `a.balance` from outside the class is `TS2341`. Inside the class — in the `deposit` method — `this.balance` is allowed; the wall only blocks access from outside. That is the whole idea: the class controls its own state, and callers go through the public methods you give them.

## protected: shared with subclasses

`protected` is a softer wall. A `protected` member is hidden from outside callers, exactly like `private`, but it *is* visible to subclasses — classes that `extend` this one. Reach for it when a base class has state its subclasses need but outsiders should not:

```console runnable
$ cat > base.ts <<'EOF'
class Base {
  protected secret = 42
}
const b = new Base()
console.log(b.secret)
EOF

$ tsc --noEmit base.ts
base.ts(5,15): error TS2445: Property 'secret' is protected and only accessible within class 'Base' and its subclasses.
```

`TS2445` is the `protected` wall from outside. The difference from `private` shows up under inheritance, covered later in this module: a subclass's methods can read `this.secret`, where a subclass reaching a `private` member of its parent would be an error. The error message itself spells out the rule — "within `Base` **and its subclasses**."

```quiz
id: am-private-vs-protected
question: "What is the difference between a `private` field and a `protected` field?"
options:
  - text: "Both are hidden from outside callers, but a subclass can read a `protected` field and cannot read a `private` one"
    correct: true
  - "`private` is hidden, `protected` is public"
  - "`protected` is hidden, `private` is visible to subclasses"
  - "They are identical; `protected` is an older spelling"
explain: "`private` restricts a member to the declaring class alone. `protected` widens that to the class and any subclass, so a derived class can use the member while outside code still cannot."
```

## The modifiers are compile-time only

Here is the fact that surprises people: `public`, `private` and `protected` are **TypeScript inventions, enforced only while compiling**. They are not part of JavaScript. When the compiler emits `.js`, it checks the walls and then erases the keywords — the field becomes an ordinary, fully reachable property. Compile the account and look:

```console runnable
$ cat > emit.ts <<'EOF'
class Account {
  private balance = 100
  show() { return this.balance }
}
EOF

$ tsc --target es2022 emit.ts

$ cat emit.js
"use strict";
class Account {
    balance = 100;
    show() { return this.balance; }
}
```

The emitted field is just `balance = 100` — no trace of `private`. At runtime, `account.balance` works and `account["balance"]` works; the privacy existed only for the type-checker. So `private` is excellent for catching mistakes as you write code, but it is **not a security boundary**. Anyone running the compiled JavaScript can read the field. If you need privacy that actually holds when the program runs, you need the `#` form.

## #private: real runtime privacy

A field whose name starts with `#` is a JavaScript **private field** — genuinely hidden, enforced by the runtime itself, not just the compiler. You cannot even write `obj.#x` from outside the class; the compiler rejects it with its own error, and the JavaScript engine would too:

```console runnable
$ cat > hash.ts <<'EOF'
class Counter {
  #count = 0
  bump() {
    this.#count += 1
    return this.#count
  }
}
const c = new Counter()
console.log(c.#count)
EOF

$ tsc --noEmit hash.ts
hash.ts(9,15): error TS18013: Property '#count' is not accessible outside class 'Counter' because it has a private identifier.
```

`TS18013` is a distinct error from `TS2341` because this is a distinct kind of privacy. A `#` field survives into the emitted JavaScript as a `#` field — it is never erased, because it is real JavaScript. The only sanctioned way to ask, from inside the class, whether some object carries a given `#` field is the `#name in obj` check:

```console runnable
$ cat > real.ts <<'EOF'
class Safe {
  private tsPriv = 1
  #jsPriv = 2
  hasHidden(x: unknown) {
    return #jsPriv in (x as object)
  }
}
const s = new Safe()
console.log((s as any).tsPriv)
console.log(s.hasHidden(s))
console.log(s.hasHidden({}))
EOF

$ tsx real.ts
1
true
false
```

Read the three lines. `(s as any).tsPriv` prints `1`: the TypeScript `private` field is right there at runtime, reachable once you cast past the compiler. But `#jsPriv` cannot be reached that way at all — the only test is `#jsPriv in x`, which is `true` for a real `Safe` and `false` for a plain `{}`. That is the practical split: `private` is a compile-time courtesy, `#private` is a runtime guarantee. Use `#` when it genuinely must stay hidden while the code runs; the keyword modifiers are fine for everyday "do not touch this from outside" discipline.

```quiz
id: am-runtime-privacy
question: "You compile a class with a `private balance` field and run the JavaScript. Can other code read `balance` at runtime?"
options:
  - text: "Yes — `private` is erased on compile; the field is an ordinary reachable property at runtime"
    correct: true
  - "No — `private` fields are deleted from the emitted code"
  - "No — the runtime throws on any access to a `private` field"
  - "Only if the code uses `tsx` instead of `node`"
explain: "TypeScript's `private`, `protected` and `public` are compile-time only. The compiler enforces them and erases them, leaving an ordinary property. For privacy that holds at runtime, use a `#private` field."
```

```mistakes
- **Treating `private` as a security boundary.** It is erased on compile; the field is reachable in the running JavaScript. For real runtime privacy use a `#` field.
- **Mixing up `TS2341` and `TS18013`.** `TS2341` is a `private` keyword violation; `TS18013` is reaching a `#` field from outside. Different walls, different errors.
- **Trying `obj.#field` from outside the class.** A `#` field is reachable only inside its class. Even the existence test is `#field in obj`, and only from within.
- **Expecting a subclass to read a parent's `private` member.** It cannot — `private` is the declaring class alone. Use `protected` when subclasses need it.
```

## Practice

```task
id: am-bank
title: Hide a balance behind methods
goal: |
  Work in `~/lab/classes/access-modifiers`. Write `bank.ts` with a class `Bank` that keeps a `private balance` field starting at `0`, a `deposit(n: number)` method that adds to it, and a `getBalance()` method that returns it. Deposit `100`, then `50`, and print the balance.

  The file must type-check, and running it must print exactly:

  ```
  150
  ```
setup: |
  mkdir -p /home/learner/lab/classes/access-modifiers
hints:
  - 'Mark the field `private balance = 0`.'
  - 'Outside code reaches the total through `getBalance()`, never `bank.balance`.'
  - 'A plain `private` field with an initializer is erasable, so `node` runs the file.'
checks:
  - name: The balance field is private
    run: cd /home/learner/lab/classes/access-modifiers && grep -qE 'private balance' bank.ts && echo ok
    expect: ok
  - name: It type-checks and prints the balance
    run: cd /home/learner/lab/classes/access-modifiers && tsc --noEmit bank.ts && node bank.ts
    expect: "150"
solution: |
  cd ~/lab/classes/access-modifiers
  cat > bank.ts <<'EOF'
  class Bank {
    private balance = 0
    deposit(n: number) {
      this.balance += n
    }
    getBalance(): number {
      return this.balance
    }
  }
  const b = new Bank()
  b.deposit(100)
  b.deposit(50)
  console.log(b.getBalance())
  EOF
  tsc --noEmit bank.ts
  node bank.ts
```

```task
id: am-caught
title: Prove the private wall is enforced
goal: |
  Still in `~/lab/classes/access-modifiers`, write `peek.ts` with a class `Vault` that has a `private code = 1234` field, create a `new Vault()`, and then try to read `vault.code` from outside the class.

  Confirm the compiler rejects it: `tsc --noEmit peek.ts` must report a `TS2341` error. Capture that the check fails on the private access.
setup: |
  mkdir -p /home/learner/lab/classes/access-modifiers
hints:
  - 'The last line reads `console.log(vault.code)` — the access the wall blocks.'
  - 'A clean compile would print nothing; here you want the `TS2341` line.'
  - 'Grep the compiler output for `TS2341`.'
checks:
  - name: Reading the private field is a TS2341 error
    run: cd /home/learner/lab/classes/access-modifiers && tsc --noEmit peek.ts 2>&1 | grep -q 'TS2341' && echo caught
    expect: caught
solution: |
  cd ~/lab/classes/access-modifiers
  cat > peek.ts <<'EOF'
  class Vault {
    private code = 1234
  }
  const vault = new Vault()
  console.log(vault.code)
  EOF
  tsc --noEmit peek.ts 2>&1 | grep 'TS2341'
```
