---
id: proxy-and-reflect
title: "Proxy and Reflect"
summary: "A `Proxy` wraps an object and intercepts the basic operations on it, such as reading a property, writing one or checking whether one exists, by running your trap functions instead. Its partner `Reflect` is an object whose methods perform those same basic operations, so a trap calls `Reflect.get` or `Reflect.set` to do the normal thing after it has looked. This lesson builds a logging proxy that forwards through `Reflect` and a validating proxy that rejects bad writes, and uses `Reflect` on its own to perform operations as function calls."
minutes: 26
objectives:
  - "Wrap an object in a `Proxy` with `get` and `set` traps"
  - "Forward a trap to the default behavior with `Reflect.get` and `Reflect.set`"
  - "Enforce a rule by throwing from a `set` trap"
  - "Call `Reflect.has` and `Reflect.ownKeys` as plain functions"
  - "Explain why a trap should return the result of `Reflect` instead of performing the operation by hand"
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
    note: "Performs an assignment and returns a boolean that says whether it succeeded, which is what a `set` trap must return. Forwarding to it is why the logging proxy in this lesson behaves the same as the plain object."
  - title: "MDN: Proxy() Constructor (Handler Functions)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Proxy/Proxy#handler_functions
    kind: reference
    note: "The full list of traps a handler can define, from `apply` to `setPrototypeOf`. The MDN `Reflect` page says that its methods have the same names as these handler methods."
---

## Intercepting the fundamentals

A `Proxy` sits in front of a target object and intercepts its basic operations, such as getting a property, setting one, checking `in` and deleting. You supply a *handler*, an object whose methods, called *traps*, run in place of the default behavior. The two you use most are `get` and `set`. Here a proxy logs every access and then lets it go ahead:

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

Match the four output lines with the three statements. `logged.name` runs the `get` trap, which prints `get name`. `logged.age = 31` runs the `set` trap, which prints `set age = 31`. `console.log(logged.age)` runs `get` again, which prints `get age`, and then prints the value, `31`. The proxy behaves like the original object, and you can still read and write every property, but every operation now passes through your code first. A proxy is a wrapper that you can program to watch or change any access.

Notice that each trap ends by returning `Reflect.get(...)` or `Reflect.set(...)`. That is the other half of the feature.

## `Reflect` performs the operations as functions

`Reflect` is a plain object whose methods perform the basic operations, one for each trap, with the same names and arguments. `Reflect.get(obj, key)` reads a property. `Reflect.set(obj, key, value)` writes one and returns a boolean for success. `Reflect.has(obj, key)` is the `in` operator as a function. Inside a trap, calling the `Reflect` method of the same name does exactly the default operation that you intercepted, so your trap can look first and then go ahead without rebuilding property lookup by hand:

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

The `set` trap now enforces a rule. A good write, `user.age = 42`, passes the check and goes through `Reflect.set`, so reading it back gives `42`. A bad write, `user.age = -5`, throws a `RangeError` before `Reflect.set` is reached, and the `catch` prints the message. Writes through the proxy can never store a negative age. The last two lines use `Reflect` directly, outside any trap. `Reflect.has(user, "age")` is `true`, and `Reflect.ownKeys({ a: 1, b: 2 })` lists `[ 'a', 'b' ]`. `Reflect` also works on its own, as a way to perform operations as function calls.

```quiz
id: pr-reflect
question: "Why does a `set` trap usually end with `return Reflect.set(obj, key, value, receiver)`?"
options:
  - text: "It performs the real assignment with the default rules and returns the boolean that the trap must return"
    correct: true
  - "It prevents the assignment from happening, because the trap has already handled it"
  - "It is required syntax for every proxy, because a handler without it does not compile"
  - "It converts the value to a string first, because property values are stored as strings"
explain: "`Reflect.set` does the real write, following the prototype chain and using the receiver, and returns a boolean for success, which is what a `set` trap must return to its caller. Forwarding to it is how a trap does the default thing after checking or guarding the operation."
```

## Why the two belong together

`Proxy` and `Reflect` were designed as a pair, and every trap has a `Reflect` method with the same name and the same arguments. That makes a trap easy to write correctly. You intercept, do your extra work, then forward to the `Reflect` method of the same name to get the default behavior defined by the standard. That includes details such as the `receiver`, the object that an inherited setter sees as `this`, which a plain `obj[key] = value` gets wrong. Use a proxy when you need to intercept access to any key, for validation, logging, reactive updates, lazy loading or access control. For one fixed property, a getter and setter or a `#private` field is simpler.

```quiz
id: pr-when
question: "When is a `Proxy` the right tool over a plain getter/setter?"
options:
  - text: "When you need to intercept operations on any property key, because a trap runs for every key"
    correct: true
  - "When you need to guard one specific, known property, because a proxy is the only way to guard it"
  - "When you want the object to serialize to JSON, because `JSON.stringify` calls the traps"
  - "When you need the object to be iterable, because a proxy adds `Symbol.iterator`"
explain: "A proxy fits when the interception must apply to any key, such as logging every access, validating any write or loading unknown properties lazily. For one known property, a getter and setter is simpler and clearer. JSON output and iteration are handled by `toJSON` and `Symbol.iterator`."
```

```mistakes
- **Performing the operation by hand instead of forwarding to `Reflect`.** `obj[key] = value` inside a `set` trap drops the `receiver`, so an inherited setter runs with the target as `this` instead of the proxy. Return `Reflect.set(obj, key, value, receiver)`.
- **Forgetting that the `set` trap must return a boolean.** A trap that returns nothing or a falsy value reports the assignment as failed. In strict mode code, such as an ES module, that throws `TypeError: 'set' on proxy: trap returned falsish for property 'x'`. Return the result of `Reflect.set`.
- **Returning a different value for a frozen property.** A `get` trap must return the real value of a target property that is read-only and cannot be reconfigured. A proxy over `Object.freeze({ a: 1 })` whose `get` returns `2` throws a `TypeError` that says the proxy did not return the actual value.
- **Using a proxy for one property.** The extra indirection pays off only when the interception covers any key. One known field is better served by a getter and setter.
```

## Practice

```task
id: pr-readonly
title: Make a read-only proxy
goal: |
  Work in `~/lab/symbols-and-well-known-symbols/proxy`. Write `frozen.ts` with two parts:

  - A proxy `p` over `{ pi: 3.14 }`, whose `get` trap passes reads through with `Reflect.get` and whose `set` trap throws `new TypeError("read only")` for any write.
  - A `console.log` that prints `p.pi`, then a `try` block that attempts `p.pi = 3` and a `catch` block that prints the message of the caught error.

  The output of `node frozen.ts` must be exactly:

  ```
  3.14
  read only
  ```
setup: |
  mkdir -p /home/learner/lab/symbols-and-well-known-symbols/proxy
hints:
  - 'The `get` trap returns `Reflect.get(obj, key, receiver)`.'
  - 'The `set` trap throws `new TypeError("read only")` every time.'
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
  Work in `~/lab/symbols-and-well-known-symbols/proxy`. Write `keys.ts` with two parts:

  - An object `const obj = { a: 1, b: 2, c: 3 }`.
  - Two `console.log` calls that print `Reflect.ownKeys(obj)` and then `Reflect.has(obj, "b")`.

  The output of `node keys.ts` must be exactly:

  ```
  [ 'a', 'b', 'c' ]
  true
  ```
setup: |
  mkdir -p /home/learner/lab/symbols-and-well-known-symbols/proxy
hints:
  - '`Reflect.ownKeys(obj)` returns an array of every own key, including symbol keys.'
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
