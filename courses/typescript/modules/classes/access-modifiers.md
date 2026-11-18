---
id: access-modifiers
title: "Access modifiers"
summary: "TypeScript gives a class four levels of visibility. `public` members are open to anyone, `private` members only to the class itself, `protected` members to the class and its subclasses, and `#private` fields are hidden at runtime too. The first three are compile-time only. The compiler enforces them and then erases them, so a TypeScript `private` field is an ordinary, reachable property once the code runs. A `#private` field is real JavaScript privacy that survives into the running program. This lesson shows each modifier and the error each one raises, `TS2341`, `TS2445` and `TS18013`, and proves the split between compile time and runtime by reading the emitted JavaScript."
minutes: 25
objectives:
  - "Control visibility with `public`, `private` and `protected`"
  - "Read the `TS2341` and `TS2445` errors the walls raise"
  - "Explain that TypeScript's modifiers are erased and enforced only at compile time"
  - "Use a `#private` field for privacy that holds at runtime"
  - "Tell `#private`, which is hidden at runtime and raises `TS18013`, from the compile-time `private`"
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
    note: "Covers the `#field in obj` form, which tests for a `#private` field from inside the class."
---

## Four walls

By default every member of a class is `public`, reachable from anywhere. When you want to hide the inside of a class from its users, you mark members with a visibility modifier. TypeScript has three keyword modifiers and one syntax modifier:

| Modifier | Reachable from | Enforced |
|----------|----------------|----------|
| `public` (the default) | anywhere | none |
| `private` | inside the same class only | compile time |
| `protected` | the class and its subclasses | compile time |
| `#name` | inside the same class only | compile time and runtime |

The first three are keywords you write before the member. The fourth is a `#` on the name itself, and it behaves differently, as the later sections show. Start with `private`:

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

`deposit` is public, so `a.deposit(50)` is fine. `balance` is `private`, so `a.balance` from outside the class is `TS2341`. Inside the class, in the `deposit` method, `this.balance` is allowed, because the wall only blocks access from outside. The class controls its own state, and callers go through the public methods you give them.

## protected: shared with subclasses

`protected` is a softer wall. A `protected` member is hidden from outside callers, like `private`, but it is visible to subclasses, the classes that `extend` this one. Use it when a base class has state that its subclasses need and outsiders should not touch:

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

`TS2445` is the `protected` wall seen from outside. The difference from `private` shows up under inheritance, which comes later in this module. A subclass's methods can read `this.secret`, while a subclass reaching a `private` member of its parent gets an error. The message states the rule, "within class 'Base' and its subclasses".

```quiz
id: am-private-vs-protected
question: "What is the difference between a `private` field and a `protected` field?"
options:
  - text: "Both are hidden from outside callers, but a subclass can read a `protected` field and cannot read a `private` one"
    correct: true
  - "`private` is hidden from outside callers, while `protected` is public, so anyone can read it"
  - "`protected` is hidden from subclasses, while `private` is shared with them"
  - "Nothing, because `protected` is an older spelling of `private`"
explain: "`private` restricts a member to the declaring class alone. `protected` widens that to the class and any subclass, so a derived class can use the member while outside code still cannot."
```

## The modifiers are compile-time only

`public`, `private` and `protected` surprise many people, because they are TypeScript inventions that are enforced only while compiling. They are not part of JavaScript. When the compiler emits `.js`, it checks the walls and then erases the keywords, and the field becomes an ordinary property anyone can reach. Compile the account and look:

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

The emitted field is `balance = 100`, with no trace of `private`. At runtime, `account.balance` and `account["balance"]` both work, because the privacy existed only for the type-checker. The compiler leaves one gap open itself. Bracket access with a string literal is allowed even in TypeScript, an escape hatch the handbook documents for tests:

```console runnable
$ cat > bracket.ts <<'EOF'
class Account {
  private balance = 100
}
const a = new Account()
console.log(a["balance"])
EOF

$ tsc --noEmit bracket.ts

$ node bracket.ts
100
```

`a.balance` would be `TS2341`, but `a["balance"]` compiles and prints `100`. So `private` is good for catching mistakes as you write code, but it is not a security boundary. Anyone running the compiled JavaScript can read the field. If you need privacy that holds when the program runs, you need the `#` form.

## #private: real runtime privacy

A field whose name starts with `#` is a JavaScript *private field*. It is hidden by the runtime itself, not only by the compiler. You cannot write `obj.#x` from outside the class at all. The compiler rejects it with its own error, and the JavaScript engine rejects it too:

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

$ node hash.ts
```
```text
SyntaxError: Private field '#count' must be declared in an enclosing class
```

`TS18013` is a different error from `TS2341` because this is a different kind of privacy. Node refuses the file before running any of it, because a `#` name used outside its class is a syntax error in JavaScript itself. A `#` field survives into the emitted JavaScript as a `#` field. It is never erased, because it is real JavaScript. From inside the class, you ask whether an object carries a given `#` field with the `#name in obj` check:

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

$ node real.ts
1
true
false
```

Read the three lines. `(s as any).tsPriv` prints `1`, because the TypeScript `private` field is there at runtime, reachable once you cast past the compiler. `#jsPriv` cannot be reached that way at all. The only test is `#jsPriv in x`, which is `true` for a real `Safe` and `false` for a plain `{}`. That is the practical split. `private` is a compile-time check, and `#private` is a runtime guarantee. Use `#` when a field must stay hidden while the code runs, and the keyword modifiers for the everyday rule of not touching a member from outside.

```quiz
id: am-runtime-privacy
question: "You compile a class with a `private balance` field and run the JavaScript. Can other code read `balance` at runtime?"
options:
  - text: "Yes, because `private` is erased on compile and the field is an ordinary property at runtime"
    correct: true
  - "No, because `private` fields are deleted from the emitted code"
  - "No, because the runtime throws on any access to a `private` field"
  - "Only under `tsx`, because `node` enforces `private` at runtime"
explain: "TypeScript's `private`, `protected` and `public` are compile-time only. The compiler enforces them and erases them, leaving an ordinary property. For privacy that holds at runtime, use a `#private` field."
```

```mistakes
- **Treating `private` as a security boundary.** It is erased on compile, and the field is reachable in the running JavaScript. Even the compiler allows `obj["field"]`. For privacy at runtime, use a `#` field.
- **Mixing up `TS2341` and `TS18013`.** `TS2341` is a `private` keyword violation, and `TS18013` is reaching a `#` field from outside. They are different walls with different errors.
- **Trying `obj.#field` from outside the class.** A `#` field is reachable only inside its class. Even the existence test, `#field in obj`, works only from within.
- **Expecting a subclass to read a parent's `private` member.** It cannot. `private` is the declaring class alone. Use `protected` when subclasses need it.
```

## Practice

```task
id: am-bank
title: Hide a balance behind methods
goal: |
  Work in `~/lab/classes/access-modifiers`. Write `bank.ts` with a class `Bank` that keeps a `private balance` field starting at `0`, a `deposit(n: number)` method that adds to it and a `getBalance()` method that returns it. Deposit `100` and then `50`, then print the balance.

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
  Still in `~/lab/classes/access-modifiers`, write `peek.ts` with a class `Vault` that has a `private code = 1234` field. Create a `new Vault()` and then try to read `vault.code` from outside the class.

  Confirm the compiler rejects it. `tsc --noEmit peek.ts` must report a `TS2341` error on the private access.
setup: |
  mkdir -p /home/learner/lab/classes/access-modifiers
hints:
  - 'The last line reads `console.log(vault.code)`, the access the wall blocks.'
  - 'A clean compile would print nothing, and here you want the `TS2341` line.'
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
