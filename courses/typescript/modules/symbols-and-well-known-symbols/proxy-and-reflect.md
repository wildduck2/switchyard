---
id: proxy-and-reflect
title: "Proxy and Reflect"
summary: "A `Proxy` wraps an object and intercepts the fundamental operations on it — reading a property, writing one, checking existence — by running your trap functions instead. Its companion `Reflect` is the object whose methods *are* those fundamental operations, so a trap calls `Reflect.get`/`Reflect.set` to do the normal thing after it has looked. This lesson builds a logging proxy that forwards through `Reflect`, a validating proxy that rejects bad writes, and uses `Reflect` on its own to perform operations as function calls."
minutes: 26
objectives:
  - "Wrap an object in a `Proxy` with `get` and `set` traps"
  - "Forward a trap to default behaviour with `Reflect.get` and `Reflect.set`"
  - "Enforce an invariant by throwing from a `set` trap"
  - "Call `Reflect.has` and `Reflect.ownKeys` as plain functions"
  - "Explain why a trap should return `Reflect`'s result rather than hand-rolling the operation"
sources:
  - title: "MDN: Proxy"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Proxy
  - title: "MDN: Reflect"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Reflect
  - title: "MDN: Proxy handler.set()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Proxy/Proxy/set
resources:
  - title: "MDN: Reflect.set()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Reflect/set
    kind: docs
    note: "Performs an assignment and returns a boolean saying whether it succeeded — exactly the contract a `set` trap must honour. Forwarding to it is why the logging proxy below behaves identically to the bare object."
  - title: "MDN: Proxy and Reflect together"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Proxy#a_complete_traps_list_example
    kind: reference
    note: "The reference that pairs each proxy trap with the matching `Reflect` method of the same name and signature. The design is deliberate: traps and `Reflect` are two halves of one API."
---

## Intercepting the fundamentals

A `Proxy` sits in front of a target object and intercepts the *fundamental operations* — getting a property, setting one, checking `in`, deleting, and more. You supply a **handler** whose methods, called **traps**, run in place of the default behaviour. The two you reach for most are `get` and `set`. Here a proxy logs every access, then lets it proceed:

```console runnable
$ mkdir -p ~/lab/symbols-and-well-known-symbols/proxy

$ cd ~/lab/symbols-and-well-known-symbols/proxy

$ cat > logged.ts <<'EOF'
const target = { name: "Ada", age: 30 }

const logged = new Proxy(target, {
  get(obj, key, receiver): unknown {
    console.log("get " + String(key))
    return Reflect.get(obj, key, receiver)
  },
  set(obj, key, value, receiver): boolean {
    console.log("set " + String(key) + " = " + value)
    return Reflect.set(obj, key, value, receiver)
  },
})

logged.name
logged.age = 31
console.log(logged.age)
EOF

$ node logged.ts
get name
set age = 31
get age
31
```

Walk the four output lines against the three statements. `logged.name` fires the `get` trap, which prints `get name`. `logged.age = 31` fires the `set` trap, which prints `set age = 31`. `console.log(logged.age)` fires `get` again (`get age`) and then prints the value, `31`. The object behaves exactly like the original — you can still read and write every property — but every operation now passes through your code first. That is the whole idea: a proxy is a transparent wrapper you can teach to observe or alter any access.

Notice each trap ends by returning `Reflect.get(...)` or `Reflect.set(...)`. That is the partner half of the feature.

## Reflect: the operations as functions

`Reflect` is a plain object whose methods *are* the fundamental operations, one per trap, with matching names and signatures. `Reflect.get(obj, key)` reads a property; `Reflect.set(obj, key, value)` writes one and returns a boolean for success; `Reflect.has(obj, key)` is `in` as a function. Inside a trap, calling the same-named `Reflect` method does precisely the default thing you intercepted — so your trap can "look, then proceed" without reimplementing property lookup by hand:

```console runnable
$ cat > validate.ts <<'EOF'
const user = new Proxy({ age: 0 }, {
  set(obj, key, value, receiver): boolean {
    if (key === "age" && (typeof value !== "number" || value < 0)) {
      throw new RangeError("age must be a non-negative number")
    }
    return Reflect.set(obj, key, value, receiver)
  },
})

user.age = 42
console.log(user.age)

try {
  user.age = -5
} catch (e) {
  console.log((e as Error).message)
}

console.log(Reflect.has(user, "age"))
console.log(Reflect.ownKeys({ a: 1, b: 2 }))
EOF

$ node validate.ts
42
age must be a non-negative number
true
[ 'a', 'b' ]
```

The `set` trap now enforces an invariant. A good write, `user.age = 42`, passes the check and is committed through `Reflect.set`, so reading it back gives `42`. A bad write, `user.age = -5`, throws a `RangeError` before `Reflect.set` is ever reached, and the `catch` prints the message. The object can never hold a negative age — the proxy guarantees it. The last two lines use `Reflect` directly, outside any trap: `Reflect.has(user, "age")` is `true`, and `Reflect.ownKeys({ a: 1, b: 2 })` lists `[ 'a', 'b' ]`. `Reflect` is a perfectly good standalone API for performing operations as function calls.

```quiz
id: pr-reflect
question: "Why does a `set` trap usually end with `return Reflect.set(obj, key, value, receiver)`?"
options:
  - text: "It performs the actual assignment with correct default semantics and returns the boolean the trap must return"
    correct: true
  - "It prevents the assignment from happening"
  - "It is required syntax for every proxy"
  - "It converts the value to a string first"
explain: "`Reflect.set` does the real write — honouring the prototype chain and the receiver — and returns a success boolean, which is exactly the contract a `set` trap owes its caller. Forwarding to it is how a trap does the default thing after inspecting or guarding the operation."
```

## Why the two belong together

Proxy and Reflect were designed as a pair: every trap has a `Reflect` method of the same name and the same arguments. That symmetry is what makes a trap easy to write correctly — you intercept, do your extra work, then forward to `Reflect.<trap>` to get standards-correct default behaviour, including subtleties like the `receiver` for inherited accessors that a naive `obj[key] = value` would get wrong. Reach for a proxy when you need to intercept access generically: validation, logging, reactive updates, lazy loading, access control. For a single fixed property, a getter/setter or a `#private` field is simpler; a proxy earns its keep when the interception must apply to *any* key.

```quiz
id: pr-when
question: "When is a `Proxy` the right tool over a plain getter/setter?"
options:
  - text: "When you need to intercept operations generically across any property key"
    correct: true
  - "When you need to guard one specific, known property"
  - "When you want the object to serialize to JSON"
  - "When you need the object to be iterable"
explain: "A proxy shines when the interception must apply to arbitrary keys — logging every access, validating any write, lazy-loading unknown properties. For a single known property a getter/setter is simpler and clearer. JSON and iteration are separate concerns (`toJSON`, `Symbol.iterator`)."
```

```mistakes
- **Reimplementing the operation instead of forwarding to `Reflect`.** `obj[key] = value` inside a `set` trap drops the `receiver` and mishandles inherited setters. Return `Reflect.set(obj, key, value, receiver)`.
- **Forgetting the `set` trap must return a boolean.** A trap that returns nothing (or a falsy value) makes the assignment fail — and throw in strict mode. Return `Reflect.set`'s result.
- **Mutating the target directly in a `get` trap.** Traps should be side-effect-light and consistent; surprising mutations on read break the transparent-wrapper illusion.
- **Reaching for a proxy for one property.** The overhead and indirection are only worth it for generic, cross-key interception. One known field wants a getter/setter.
```

## Practice

```task
id: pr-readonly
title: Make a read-only proxy
goal: |
  Work in `~/lab/symbols-and-well-known-symbols/proxy`. Write `frozen.ts` that wraps `{ pi: 3.14 }` in a `Proxy` whose `set` trap throws `TypeError("read only")` for any write, while reads pass through via `Reflect.get`. Read `p.pi` and print it, then attempt `p.pi = 3` in a `try/catch` and print the caught message.

  The output must be exactly:

  ```
  3.14
  read only
  ```
setup: |
  mkdir -p /home/learner/lab/symbols-and-well-known-symbols/proxy
hints:
  - 'The `get` trap returns `Reflect.get(obj, key, receiver)`.'
  - 'The `set` trap throws `new TypeError("read only")` unconditionally.'
  - 'Wrap the write in `try { ... } catch (e) { console.log((e as Error).message) }`.'
checks:
  - name: Reads pass through and writes are rejected
    run: cd /home/learner/lab/symbols-and-well-known-symbols/proxy && node frozen.ts
    expect: |
      3.14
      read only
solution: |
  cd ~/lab/symbols-and-well-known-symbols/proxy
  cat > frozen.ts <<'EOF'
  const p = new Proxy({ pi: 3.14 }, {
    get(obj, key, receiver): unknown {
      return Reflect.get(obj, key, receiver)
    },
    set(): boolean {
      throw new TypeError("read only")
    },
  })

  console.log(p.pi)
  try {
    p.pi = 3
  } catch (e) {
    console.log((e as Error).message)
  }
  EOF
  node frozen.ts
```

```task
id: pr-reflect-keys
title: List keys with Reflect
goal: |
  Still in `~/lab/symbols-and-well-known-symbols/proxy`, write `keys.ts` that uses `Reflect.ownKeys` on `{ a: 1, b: 2, c: 3 }` and prints the resulting array, then prints `Reflect.has` of the object for `"b"`.

  The output must be exactly:

  ```
  [ 'a', 'b', 'c' ]
  true
  ```
setup: |
  mkdir -p /home/learner/lab/symbols-and-well-known-symbols/proxy
hints:
  - '`Reflect.ownKeys(obj)` returns an array of every own key.'
  - '`Reflect.has(obj, "b")` is the `in` operator as a function.'
  - 'Print the array first, then the boolean.'
checks:
  - name: Reflect lists keys and checks membership
    run: cd /home/learner/lab/symbols-and-well-known-symbols/proxy && node keys.ts
    expect: |
      [ 'a', 'b', 'c' ]
      true
solution: |
  cd ~/lab/symbols-and-well-known-symbols/proxy
  cat > keys.ts <<'EOF'
  const obj = { a: 1, b: 2, c: 3 }
  console.log(Reflect.ownKeys(obj))
  console.log(Reflect.has(obj, "b"))
  EOF
  node keys.ts
```
