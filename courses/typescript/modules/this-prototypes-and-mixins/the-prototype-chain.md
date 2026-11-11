---
id: the-prototype-chain
title: "The prototype chain"
summary: "Every JavaScript object has a hidden link to another object called its prototype, and property lookup follows that link: if a property is not on the object itself, the engine looks on its prototype, then that object's prototype, and so on until the chain ends at `null`. This lesson builds a chain by hand with `Object.create`, watches a method found three links up run with `this` still bound to the original object, tells an own property from an inherited one with `hasOwnProperty`, and reaches the top of every chain — `Object.prototype`, then `null`."
minutes: 25
objectives:
  - "Explain prototype-based property lookup as a walk up a chain of objects"
  - "Build a prototype link with `Object.create`"
  - "See an inherited method run with `this` bound to the original object"
  - "Tell an own property from an inherited one with `hasOwnProperty`"
  - "Find the top of the chain: `Object.prototype`, then `null`"
sources:
  - title: "MDN: Inheritance and the prototype chain"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Inheritance_and_the_prototype_chain
  - title: "MDN: Object.create"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Object/create
  - title: "MDN: Object.getPrototypeOf"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Object/getPrototypeOf
resources:
  - title: "MDN: Object.prototype.hasOwnProperty"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Object/hasOwnProperty
    kind: reference
    note: "The method that answers 'is this property the object's own, or inherited?' — the clean way to see where in the chain a property actually lives."
  - title: "MDN: Object.hasOwn"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Object/hasOwn
    kind: reference
    note: "The modern replacement, `Object.hasOwn(obj, key)`, which works even on prototype-less objects where `obj.hasOwnProperty` would not exist."
---

## Lookup walks a chain

A JavaScript object is not a closed box of its own properties. Each one carries a hidden internal link — its **prototype** — to another object. When you read `obj.x`, the engine first checks `obj` itself; if `x` is not there, it follows the prototype link and checks that object, and keeps going up the chain until it finds `x` or runs out of links. `Object.create(proto)` makes a new object whose prototype is `proto`, which lets us build a chain by hand and watch the lookup fall through:

```console runnable
$ cd ~/lab/this-prototypes-and-mixins

$ cat > chain.ts <<'EOF'
const animal = {
  legs: 4,
  describe() {
    return "an animal with " + this.legs + " legs"
  },
}

// dog's prototype is animal: lookup falls through to it
const dog = Object.create(animal)
dog.name = "Rex"

console.log(dog.name)          // own property
console.log(dog.legs)          // found on animal
console.log(dog.describe())    // method found on animal, this is dog

console.log(dog.hasOwnProperty("name"))
console.log(dog.hasOwnProperty("legs"))
console.log(Object.getPrototypeOf(dog) === animal)
EOF

$ tsx chain.ts
Rex
4
an animal with 4 legs
true
false
true
```

Read it line by line. `dog.name` is `Rex` — found directly on `dog`. `dog.legs` is `4` — not on `dog`, so lookup walks up to `animal` and finds it there. `dog.describe()` is the important one: `describe` lives on `animal`, but it is called *as a method of `dog`*, so the method rule from two lessons back binds `this` to `dog` — and because `dog` has no `legs` of its own, `this.legs` itself walks up to `animal` and reads `4`. The method is inherited; the `this` is still the original object. Then `hasOwnProperty` tells the two apart: `name` is `dog`'s own (`true`), `legs` is not (`false`, it is inherited), and `getPrototypeOf(dog)` confirms the link points straight at `animal`.

```quiz
id: tpc-lookup
question: "`dog` has prototype `animal`. `animal` has a method `describe` that reads `this.legs`. `dog` has no `legs`, but `animal` does. What does `dog.describe()` read for `this.legs`?"
options:
  - text: "`animal.legs` — `this` is `dog`, and `this.legs` walks the chain up to `animal`"
    correct: true
  - "`undefined` — `this` is `dog`, which has no `legs`"
  - "It throws, because `describe` is not `dog`'s own method"
  - "`animal` itself, not a number"
explain: "Calling `dog.describe()` binds `this` to `dog` (the method rule). Reading `this.legs` then does its own chain walk: not on `dog`, so up to `animal`, where it finds `4`. Inherited methods run with `this` as the calling object, and every property read inside them walks the chain too."
```

## The top of the chain

A chain cannot go up forever. A plain object literal's prototype is `Object.prototype` — the object that supplies `toString`, `hasOwnProperty`, and the other methods every object seems to have — and `Object.prototype`'s own prototype is `null`, the end of every chain. You can also make an object with *no* prototype at all, which has none of those inherited methods:

```console runnable
$ cat > top.ts <<'EOF'
const obj = { a: 1 }
const p1 = Object.getPrototypeOf(obj)
console.log(p1 === Object.prototype)
console.log(Object.getPrototypeOf(p1))

// a prototype-less object: lookup has nowhere to fall through to
const bare = Object.create(null)
console.log(Object.getPrototypeOf(bare))
console.log(typeof bare.toString)
EOF

$ tsx top.ts
true
null
null
undefined
```

`obj`'s prototype is `Object.prototype` (`true`), and *its* prototype is `null` — two links up, the chain ends. That is why `({}).toString()` works: `toString` is found on `Object.prototype`. The `bare` object made with `Object.create(null)` has prototype `null` from the start, so `bare.toString` is `undefined` — there is no chain to walk, nothing to inherit. Prototype-less objects are occasionally useful as clean dictionaries with no inherited keys to collide with, but note that `bare.hasOwnProperty(...)` would also be `undefined`; use `Object.hasOwn(bare, key)` instead.

```quiz
id: tpc-top
question: "What is at the very top of a normal object's prototype chain?"
options:
  - text: "`Object.prototype`, whose own prototype is `null`"
    correct: true
  - "`globalThis`"
  - "The object loops back to itself"
  - "`undefined`"
explain: "A plain object's prototype is `Object.prototype` (source of `toString`, `hasOwnProperty`, etc.), and `Object.prototype`'s prototype is `null`. `null` ends every chain — that is where lookup stops and returns `undefined`."
```

```mistakes
- **Thinking inherited properties are copied onto the object.** They are not. Lookup walks the chain live every time; `hasOwnProperty` returns `false` for them, and changing the prototype changes what every linked object sees.
- **Calling `obj.hasOwnProperty` on a `Object.create(null)` object.** It has no prototype, so `hasOwnProperty` is `undefined` and the call throws. Use `Object.hasOwn(obj, key)`.
- **Confusing `__proto__` with `prototype`.** An instance's link is its `[[Prototype]]` (read it with `Object.getPrototypeOf`); `.prototype` is a property on *constructor functions* that becomes the instances' prototype. The next lesson untangles this.
- **Mutating `Object.prototype`.** Adding to it changes lookup for every object in the program and is a classic source of bugs. Build your own prototype object instead.
```

## Practice

```task
id: tpc-build-chain
title: Build and read a two-link chain
goal: |
  Work in `~/lab/this-prototypes-and-mixins`. Write `base.ts` that makes an object `base = { kind: "tool", describe() { return this.kind + ": " + this.label } }`, then an object `hammer` whose prototype is `base` (use `Object.create(base)`) and which sets its own `label = "hammer"`. Call `hammer.describe()` and print it, then print whether `hammer` owns `kind` with `hammer.hasOwnProperty("kind")`.

  The output must be exactly:

  ```
  tool: hammer
  false
  ```
setup: |
  mkdir -p /home/learner/lab/this-prototypes-and-mixins
hints:
  - '`const hammer = Object.create(base)` links `hammer` to `base`.'
  - '`hammer.describe()` runs `base.describe` with `this` = `hammer`, so `this.kind` walks up and `this.label` is own.'
  - '`kind` lives on `base`, so `hammer.hasOwnProperty("kind")` is `false`.'
checks:
  - name: The inherited method and own-property check print
    run: cd /home/learner/lab/this-prototypes-and-mixins && tsx base.ts
    expect: |
      tool: hammer
      false
solution: |
  cd ~/lab/this-prototypes-and-mixins
  cat > base.ts <<'EOF'
  const base = {
    kind: "tool",
    describe(): string {
      return this.kind + ": " + (this as any).label
    },
  }

  const hammer = Object.create(base)
  hammer.label = "hammer"

  console.log(hammer.describe())
  console.log(hammer.hasOwnProperty("kind"))
  EOF
  tsx base.ts
```

```task
id: tpc-bare-object
title: A dictionary with no prototype
goal: |
  Still in `~/lab/this-prototypes-and-mixins`, write `dict.ts` that makes a prototype-less object with `Object.create(null)`, sets a key `count = 3` on it, and prints the key's value, then prints `typeof obj.toString` to prove the object inherited nothing.

  The output must be exactly:

  ```
  3
  undefined
  ```
setup: |
  mkdir -p /home/learner/lab/this-prototypes-and-mixins
hints:
  - '`const obj = Object.create(null)` has no prototype at all.'
  - 'Set `obj.count = 3` and print it.'
  - '`typeof obj.toString` is `undefined` because there is no chain to inherit it from.'
checks:
  - name: The bare object has a value but no inherited toString
    run: cd /home/learner/lab/this-prototypes-and-mixins && tsx dict.ts
    expect: |
      3
      undefined
solution: |
  cd ~/lab/this-prototypes-and-mixins
  cat > dict.ts <<'EOF'
  const obj: any = Object.create(null)
  obj.count = 3

  console.log(obj.count)
  console.log(typeof obj.toString)
  EOF
  tsx dict.ts
```
