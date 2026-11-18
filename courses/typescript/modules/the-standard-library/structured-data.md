---
id: structured-data
title: Structured data
summary: "The spread operator and `Object.assign` copy an object one level deep. The top-level keys are new, but any nested object is still shared with the original, so a change made through the copy shows up in the original. `structuredClone` is the built-in that copies all the way down, and TypeScript keeps the type through the copy. The second half of this lesson covers the binary side of the standard library. Typed arrays such as `Uint8Array` hold fixed-length numeric data of one type, and `ArrayBuffer` with `DataView` reads and writes raw bytes. You will meet these types as soon as you work with files, networks or binary formats."
minutes: 25
objectives:
  - "See how a shallow copy shares nested objects, and the bug that causes"
  - "Deep-copy a value with `structuredClone`, and read its preserved type"
  - "Know what `structuredClone` can and cannot clone"
  - "Hold fixed, single-type numeric data in a typed array like `Uint8Array`"
  - "Read and write raw bytes through an `ArrayBuffer` and a `DataView`"
sources:
  - title: "MDN: structuredClone"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Window/structuredClone
  - title: "MDN: JavaScript typed arrays"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Typed_arrays
resources:
  - title: "MDN: ArrayBuffer"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/ArrayBuffer
    kind: docs
    note: "The raw byte buffer that every typed array and DataView reads through. It is the reference for the binary half of this lesson."
  - title: "MDN: Uint8Array"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Uint8Array
    kind: reference
    note: "The most common typed array, with one byte per element and values from 0 to 255. Its page covers the wrapping this lesson demonstrates."
---

## A shallow copy shares nested objects

Spread (`{ ...obj }`) and `Object.assign` make a *shallow* copy. They create a new top-level object and copy each property's value into it as it is. When that value is an object, what gets copied is a reference to it, so the copy and the original point at the same inner object. Change it through one and the other sees the change:

```console runnable
$ mkdir -p ~/lab/the-standard-library/structured

$ cd ~/lab/the-standard-library/structured

$ cat > shallow.ts <<'EOF'
const original = { label: "root", nested: { count: 1 } }
const shallow = { ...original }
shallow.nested.count = 99
console.log(original.nested.count)
EOF

$ node shallow.ts
99
```

You changed `shallow.nested.count`, and `original.nested.count` became `99` too, because `shallow.nested` and `original.nested` are the same object. The spread copied the top-level keys (`label`, `nested`), but the object under `nested` is still shared. This is a common bug in code that holds state. You copy some state, change the copy and corrupt the original without any error. A shallow copy is safe when nothing is nested. When something is, a change to the copy can reach the original.

## structuredClone makes a deep copy

`structuredClone` copies all the way down, so the clone shares nothing with the original. The same mutation now leaves the original alone:

```console runnable
$ cat > deep.ts <<'EOF'
const original = { label: "root", nested: { count: 1 } }
const deep = structuredClone(original)
deep.nested.count = 99
console.log(original.nested.count)
console.log(deep.nested.count)
EOF

$ node deep.ts
1
99
```

`original.nested.count` stayed `1`, and only `deep.nested.count` became `99`. The two objects are independent. TypeScript also carries the type through the clone, so `structuredClone(x)` has the same type as `x`:

```console runnable
$ cat > clonetype.ts <<'EOF'
const source = { id: 7, tags: ["a", "b"] }
const copy = structuredClone(source)
EOF

$ tsc --declaration --emitDeclarationOnly clonetype.ts

$ cat clonetype.d.ts
declare const source: {
    id: number;
    tags: string[];
};
declare const copy: {
    id: number;
    tags: string[];
};
```

`copy` has the same type as `source`. You get a deep copy and keep the type, with no cast.

```quiz
id: sd-shallow
question: "After `const b = { ...a }` where `a = { inner: { n: 1 } }`, you set `b.inner.n = 2`. What is `a.inner.n`?"
options:
  - text: "`2`, because spread makes a shallow copy, so `a.inner` and `b.inner` are the same object"
    correct: true
  - "`1`, because spread copies every level"
  - "`undefined`, because `b.inner` starts as a new empty object"
  - "A compile error, because `b` is a `const`"
explain: "Spread copies only the top level. The value of `inner` is a reference, so `a.inner` and `b.inner` point at the same nested object, and a change made through one is visible through the other. `const` stops you reassigning `b`, not changing what is inside it. Use `structuredClone` for an independent deep copy."
```

## What structuredClone can and cannot copy

`structuredClone` handles far more than plain objects. It deep-copies arrays, `Map`, `Set`, `Date`, typed arrays and more, keeping each as its real type. It works by the *structured clone algorithm*, which cannot copy a function or an object that holds one, and throws a `DataCloneError` instead:

```console runnable
$ cat > limits.ts <<'EOF'
const withMap = { seen: new Map([["a", 1]]), when: new Date("2026-01-15T09:30:00Z") }
const copy = structuredClone(withMap)
copy.seen.set("b", 2)
console.log(withMap.seen.size)
console.log(copy.seen.size)
console.log(copy.when.toISOString())

try {
  structuredClone({ run: () => 1 })
} catch (err) {
  console.log((err as Error).name)
}
EOF

$ node limits.ts
1
2
2026-01-15T09:30:00.000Z
DataCloneError
```

The cloned `Map` is independent, because adding `"b"` to the copy left the original at size `1`. The cloned `Date` is a real `Date`, so `toISOString()` works on it. `structuredClone({ run: () => 1 })` threw, and the `catch` printed the error's name, `DataCloneError`. So `structuredClone` is the right deep copy for data, meaning JSON-like values plus the built-in collections and dates. It is the wrong tool for anything that carries behavior.

## Typed arrays hold numbers of one type

A normal array can hold anything and grow freely. A *typed array* is the opposite, a fixed-length block of one numeric type, used for compact binary data. `Uint8Array` holds unsigned 8-bit integers, which are bytes from `0` to `255`, and a value out of range wraps to fit:

```console runnable
$ cat > bytes.ts <<'EOF'
const bytes = new Uint8Array([1, 2, 3])
console.log(bytes.length)
console.log(bytes[0])

const wrapped = new Uint8Array([255, 256, 257])
console.log(wrapped[0], wrapped[1], wrapped[2])
EOF

$ node bytes.ts
3
1
255 0 1
```

`bytes` indexes like a normal array, but it can only hold bytes. In the second array, `256` wrapped to `0` and `257` to `1`, because each slot is 8 bits wide and the values overflow. A `Uint8Array` takes the value modulo 256 without any warning. The family includes `Int32Array`, `Float64Array` and others for different sizes and signedness. You use them when a format fixes the exact byte layout.

## ArrayBuffer and DataView hold raw bytes

Under every typed array is an `ArrayBuffer`, a fixed block of raw memory with no type of its own. To read and write values of different types at chosen offsets, wrap the buffer in a `DataView`, which has a `get` and a `set` method for each numeric type, such as `getInt32` and `setInt32`:

```console runnable
$ cat > buffer.ts <<'EOF'
const buffer = new ArrayBuffer(8)
console.log(buffer.byteLength)
const view = new DataView(buffer)
view.setInt32(0, 1000)
console.log(view.getInt32(0))
EOF

$ node buffer.ts
8
1000
```

`new ArrayBuffer(8)` is eight raw bytes, so `byteLength` is `8`. The `DataView` wrote the 32-bit integer `1000` at byte offset `0` with `setInt32` and read it back with `getInt32`. A `DataView` is big-endian by default, so it writes the most significant byte first, the order network protocols use. Pass `true` as a last argument, as in `view.setInt32(0, 1000, true)`, for little-endian. This is the low level you drop to for binary protocols and file formats, such as parsing a PNG header or reading a network frame. Most days you will not need it, but when an `ArrayBuffer` comes back from a file or a socket, this is how you read it.

```quiz
id: sd-uint8-wrap
question: "What is `new Uint8Array([257])[0]`?"
options:
  - text: "`1`, because each element is one byte, so values are taken modulo 256 and 257 wraps to 1"
    correct: true
  - "`257`, because a typed array stores any integer"
  - "`255`, because values are clamped to the maximum"
  - "`NaN`, because 257 is out of range"
explain: "A `Uint8Array` element holds 8 bits, so its values run from 0 to 255. An out-of-range value wraps modulo 256, so 256 becomes 0 and 257 becomes 1. The separate `Uint8ClampedArray` clamps to 255 instead of wrapping."
```

```mistakes
- **Treating a spread as a deep copy.** `{ ...obj }` shares every nested object. Mutating `copy.a.b` changes `original.a.b`. Use `structuredClone` when you need independence below the top level.
- **Cloning something that holds a function.** `structuredClone` throws `DataCloneError` on a function, or on any object that has a function as one of its own properties. It copies data only.
- **Expecting a class instance to survive `structuredClone`.** It copies the instance's own data into a plain object and drops the class. The type still says it is your class, so a call such as `copy.save()` compiles and then throws `TypeError: copy.save is not a function`. Rebuild the instance if you need its methods.
- **Using `ArrayBuffer` and `DataView` for ordinary data.** They are for raw bytes and binary formats. For normal values, a plain object or array is simpler.
```

## Practice

```task
id: sd-deep-copy
title: Clone state without corrupting it
goal: |
  Work in `~/lab/the-standard-library/structured`. Write `state.ts` that starts from `const base = { user: { name: "Ada", visits: 1 } }`, makes a deep copy with `structuredClone`, sets the copy's `user.visits` to `2` and prints the visits of the base and then of the copy, which shows the base is untouched.

  The output must be exactly:

  ```
  1
  2
  ```
setup: |
  mkdir -p /home/learner/lab/the-standard-library/structured
hints:
  - 'Copy with `const next = structuredClone(base)`.'
  - 'Set `next.user.visits = 2`.'
  - 'A shallow `{ ...base }` would fail this, because the nested `user` would be shared.'
checks:
  - name: The base is untouched after mutating the clone
    run: cd /home/learner/lab/the-standard-library/structured && node state.ts
    expect: |
      1
      2
  - name: It uses structuredClone
    run: cd /home/learner/lab/the-standard-library/structured && grep -q 'structuredClone' state.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/the-standard-library/structured
  cat > state.ts <<'EOF'
  const base = { user: { name: "Ada", visits: 1 } }
  const next = structuredClone(base)
  next.user.visits = 2
  console.log(base.user.visits)
  console.log(next.user.visits)
  EOF
  node state.ts
```

```task
id: sd-typed-array
title: Pack bytes into a Uint8Array
goal: |
  Still in `~/lab/the-standard-library/structured`, write `pack.ts` that builds a `Uint8Array` from `[10, 20, 300]` and prints its length, then its three elements on one line. Remember that `300` wraps to fit in a byte.

  Since `300` modulo 256 is `44`, the output must be exactly:

  ```
  3
  10 20 44
  ```
setup: |
  mkdir -p /home/learner/lab/the-standard-library/structured
hints:
  - 'Build it with `new Uint8Array([10, 20, 300])`.'
  - 'Print `.length` on one line.'
  - 'Print the three elements with `arr[0], arr[1], arr[2]` on the next.'
checks:
  - name: It prints the length and the wrapped bytes
    run: cd /home/learner/lab/the-standard-library/structured && node pack.ts
    expect: |
      3
      10 20 44
  - name: It uses a Uint8Array
    run: cd /home/learner/lab/the-standard-library/structured && grep -q 'Uint8Array' pack.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/the-standard-library/structured
  cat > pack.ts <<'EOF'
  const bytes = new Uint8Array([10, 20, 300])
  console.log(bytes.length)
  console.log(bytes[0], bytes[1], bytes[2])
  EOF
  node pack.ts
```
