---
id: weakmap-and-weakref
title: WeakMap and WeakRef
summary: "A normal `Map` keeps its keys alive for as long as the map exists, so the garbage collector cannot reclaim anything used as a key. The weak collections do not hold their keys that way. `WeakMap` and `WeakSet` reference their keys weakly, so a key that nothing else points to can be collected, and its entry goes with it. `WeakRef` holds a single value weakly and returns `undefined` once the value is gone, and `FinalizationRegistry` asks to be told after a value is collected. This lesson covers all four, explains why their keys must be objects, and shows why you rarely need them but should recognize them."
minutes: 25
objectives:
  - "Explain what a weak reference is and why it matters for memory"
  - "Store per-object data in a `WeakMap` and membership in a `WeakSet`"
  - "Know that weak-collection keys must be objects, and read the `TS2345` when they are not"
  - "Hold a value with `WeakRef` and handle the `undefined` that `deref` can return"
  - "Recognize `FinalizationRegistry` and why its callback is not guaranteed"
sources:
  - title: "MDN: WeakMap"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/WeakMap
  - title: "MDN: WeakRef"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/WeakRef
resources:
  - title: "MDN: WeakSet"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/WeakSet
    kind: docs
    note: "The membership-only version of WeakMap, with the same weak keys and no values. It is the reference for the second collection in this lesson."
  - title: "MDN: FinalizationRegistry"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/FinalizationRegistry
    kind: reference
    note: "The cleanup-callback API, with MDN's own warning that the callback may never run. Read it before you rely on finalization for anything."
---

## What "weak" means

Every reference you have met so far is *strong*. As long as something points to a value, the garbage collector must keep that value in memory. A `Map` holds strong references to its keys and values, so putting an object in a `Map` keeps that object alive for as long as the `Map` lives, even after every other reference to it is gone. A long-lived `Map` of short-lived objects leaks memory this way.

A *weak* reference does not count. If the only references to an object are weak, the collector is free to reclaim it. The weak collections use this to attach data to an object without keeping the object alive. The data lives as long as the object does and is dropped with it. You never see that happen. The entry is gone once the key is.

## WeakMap: data attached to an object

A `WeakMap<K, V>` is like a `Map` with three restrictions. Its keys must be objects, it is not iterable, and it has no `size`. In exchange, it holds its keys weakly. The usual use is attaching private or derived data to an object you do not own:

```console runnable
$ mkdir -p ~/lab/the-standard-library/weak

$ cd ~/lab/the-standard-library/weak

$ cat > secrets.ts <<'EOF'
const secrets = new WeakMap<object, string>()
const user = { name: "Ada" }
secrets.set(user, "token-123")
console.log(secrets.get(user))
console.log(secrets.has(user))
EOF

$ node secrets.ts
token-123
true
```

`set`, `get` and `has` work as they do on a `Map`. The difference does not show here, but it is the reason to use a `WeakMap`. It does not keep `user` alive. Once every other reference to `user` is gone, the collector may reclaim it, and the `"token-123"` entry goes with it. You never have to remember to delete the entry, so the map works as a cache or side table that cleans up after itself.

The type system enforces the rule that keys are objects. Try a string key and the compiler stops you:

```console runnable
$ cat > badkey.ts <<'EOF'
const wm = new WeakMap<object, string>()
wm.set("not-an-object", "x")
EOF

$ tsc --noEmit badkey.ts
badkey.ts(2,8): error TS2345: Argument of type 'string' is not assignable to parameter of type 'object'.
```

`TS2345` says a string is not an `object`. A weak key needs an identity the collector can track, and a primitive such as a string has none, because equal strings are the same value. Since ES2023 a symbol made with `Symbol()` is allowed too, because each one is unique. A symbol from `Symbol.for` type-checks but fails at runtime, because anyone can look it up again by name, so it can never be collected. Node throws `TypeError: Invalid value used as weak map key`.

A `WeakMap` is not iterable, so there is nothing to count either. Ask for its `size` and the compiler tells you there is no such property:

```console runnable
$ cat > nosize.ts <<'EOF'
const wm = new WeakMap<object, string>()
console.log(wm.size)
EOF

$ tsc --noEmit nosize.ts
nosize.ts(2,16): error TS2339: Property 'size' does not exist on type 'WeakMap<object, string>'.
```

That is `TS2339`. You cannot list the keys of a `WeakMap`, loop over it or ask how many entries it holds. Its contents can change at any collection, so the language offers no view of them. You can only ask about a key you already have.

```quiz
id: wm-object-keys
question: "Why must a `WeakMap`'s keys be objects, not strings or numbers?"
options:
  - text: "Because a weak reference needs an identity the garbage collector can track, and strings and numbers have none"
    correct: true
  - "Because of an arbitrary rule with no real reason behind it"
  - "Because strings are too long to use as keys"
  - "Because numbers would collide with array indices"
explain: "A weak reference lets the collector reclaim a value once nothing else points to it, which requires the value to have its own identity. Objects have one. Strings and numbers are compared by value, so they have no identity to hold weakly."
```

## WeakSet: weak membership

A `WeakSet<T>` is the membership-only version. It records that an object belongs to the set and holds it weakly, with no values and no iteration. Use it to mark objects, for example as already processed, without keeping them alive:

```console runnable
$ cat > seen.ts <<'EOF'
const seen = new WeakSet<object>()
const user = { name: "Ada" }
seen.add(user)
console.log(seen.has(user))
EOF

$ node seen.ts
true
```

A `WeakSet` has `add`, `has` and `delete`, and nothing to enumerate. It is the same arrangement as `WeakMap`, without the values.

## WeakRef: one weak reference to one value

`WeakMap` and `WeakSet` hold their keys weakly. `WeakRef<T>` is more direct. It is a single weak reference to one object. You get the object back by calling `deref()`, and because the object may already be gone, `deref()` returns the value or `undefined`:

```console runnable
$ cat > ref.ts <<'EOF'
const ref = new WeakRef({ id: 7 })
const value = ref.deref()
EOF

$ tsc --declaration --emitDeclarationOnly ref.ts

$ cat ref.d.ts
declare const ref: WeakRef<{
    id: number;
}>;
declare const value: {
    id: number;
} | undefined;
```

The type of `value` is `{ id: number } | undefined`. The compiler makes you handle the case where the value is gone before you use it. It is the same `| undefined` that `Map.get` returns, for the same reason. In practice you check it with optional chaining:

```console runnable
$ cat > useref.ts <<'EOF'
const ref = new WeakRef({ id: 7 })
console.log(ref.deref()?.id)
EOF

$ node useref.ts
7
```

While the object is alive, `deref()` returns it and `?.id` reads `7`. Once it has been collected, `deref()` returns `undefined` and `?.id` short-circuits to `undefined` instead of throwing.

```quiz
id: wr-deref
question: "What does `WeakRef.prototype.deref()` return?"
options:
  - text: "The referenced value, or `undefined` once it has been garbage-collected, because the reference does not keep it alive"
    correct: true
  - "Always the referenced value, because the `WeakRef` keeps it alive"
  - "A boolean, because `deref` only reports whether the value is still alive"
  - "`null` once the value is collected, because a missing object is `null`"
explain: "`deref()` returns the held object while it is still alive, or `undefined` once the collector has reclaimed it. The type is `T | undefined`, so you must handle the missing case, usually with `?.`."
```

## FinalizationRegistry: told after the fact

The last piece, `FinalizationRegistry`, lets you register a cleanup callback that may run after a value is collected. You `register` a value along with a token, called the held value, and some time after the value is collected the registry calls your callback with that token:

```console runnable
$ cat > finreg.ts <<'EOF'
const registry = new FinalizationRegistry<string>((heldValue) => {
  console.log("cleaned up:", heldValue)
})
let cache: object | null = { data: "big" }
registry.register(cache, "cache-entry")
console.log("registered")
cache = null
EOF

$ node finreg.ts
registered
```

Only `registered` prints. The program ends before the collector runs, so the cleanup callback never fires. That is not a bug. A finalization callback is not guaranteed to run at all, and never runs at a predictable time. If the program exits first, or the collector does not run, the callback is skipped. So use `FinalizationRegistry` only for best-effort cleanup of external resources, never for logic your program depends on. For cleanup that must happen, release the resource explicitly, as [[resource-management]] shows.

```mistakes
- **Using a `WeakMap` to cache things you want to keep.** Weak means the entry can vanish whenever the key is collected. If you need the data to stay, use a `Map`. A `WeakMap` is for data that should disappear with its key.
- **Trying to iterate or count a weak collection.** There is no `size`, no `forEach` and no `keys()`. The contents are not stable enough to enumerate. If you need to list entries, a weak collection is the wrong tool.
- **Treating `deref()` as always returning the value.** It is `T | undefined`. Reading a property off it without `?.` or a check is a compile error, and at runtime the value may already be gone.
- **Relying on a `FinalizationRegistry` callback.** It may never run. Use it only as a backstop, never as the one place a resource gets released.
```

## Practice

```task
id: wm-private-data
title: Attach private data with a WeakMap
goal: |
  Work in `~/lab/the-standard-library/weak`. Write `cache.ts` with a `WeakMap<object, number>` that counts calls per object, and a function `track(obj)` that looks up the current count for `obj` (defaulting to `0`), adds one, stores it and returns the new count.

  Create one object `a`, call `track(a)` three times, and print each returned count. The output must be exactly:

  ```
  1
  2
  3
  ```
setup: |
  mkdir -p /home/learner/lab/the-standard-library/weak
hints:
  - 'Declare `const counts = new WeakMap<object, number>()`.'
  - 'Inside `track`, read with `counts.get(obj) ?? 0`, add one, `set` it back, and return it.'
  - 'The key must be an object, so pass the same `a` each time.'
checks:
  - name: It counts calls per object and prints 1, 2, 3
    run: cd /home/learner/lab/the-standard-library/weak && node cache.ts
    expect: |
      1
      2
      3
  - name: It uses a WeakMap
    run: cd /home/learner/lab/the-standard-library/weak && grep -q 'new WeakMap' cache.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/the-standard-library/weak
  cat > cache.ts <<'EOF'
  const counts = new WeakMap<object, number>()
  function track(obj: object): number {
    const next = (counts.get(obj) ?? 0) + 1
    counts.set(obj, next)
    return next
  }
  const a = { name: "a" }
  console.log(track(a))
  console.log(track(a))
  console.log(track(a))
  EOF
  node cache.ts
```

```task
id: wr-handle-undefined
title: Handle a possibly-collected WeakRef
goal: |
  Still in `~/lab/the-standard-library/weak`, write `look.ts` that holds a `WeakRef` to `{ label: "live" }` and prints its label with optional chaining and a nullish default, so it prints the label while the object is alive and `"gone"` otherwise.

  While the object is alive, the output must be exactly:

  ```
  live
  ```
setup: |
  mkdir -p /home/learner/lab/the-standard-library/weak
hints:
  - 'Create `const ref = new WeakRef({ label: "live" })`.'
  - 'Print `ref.deref()?.label ?? "gone"`.'
  - 'The `?.` handles a collected value, and `?? "gone"` supplies the fallback.'
checks:
  - name: It reads the label through deref safely
    run: cd /home/learner/lab/the-standard-library/weak && node look.ts
    expect: "live"
  - name: It uses WeakRef and deref with a safe access
    run: cd /home/learner/lab/the-standard-library/weak && grep -q 'new WeakRef' look.ts && grep -q 'deref' look.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/the-standard-library/weak
  cat > look.ts <<'EOF'
  const ref = new WeakRef({ label: "live" })
  console.log(ref.deref()?.label ?? "gone")
  EOF
  node look.ts
```
