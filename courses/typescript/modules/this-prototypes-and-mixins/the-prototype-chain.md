---
id: the-prototype-chain
title: "The prototype chain"
summary: "Every JavaScript object has a hidden link to another object, called its prototype, and property lookup follows that link. If a property is not on the object itself, the engine looks on its prototype, then on that object's prototype, and so on until the chain ends at `null`. This lesson builds a chain by hand with `Object.create` and runs an inherited method, which still has `this` bound to the original object. It tells an own property from an inherited one with `hasOwnProperty`, and it reaches the top of every chain, `Object.prototype` and then `null`."
minutes: 25
objectives:
  - "Explain prototype-based property lookup as a walk up a chain of objects"
  - "Build a prototype link with `Object.create`"
  - "See an inherited method run with `this` bound to the original object"
  - "Tell an own property from an inherited one with `hasOwnProperty`"
  - "Find the top of the chain, `Object.prototype` and then `null`"
sources:
  - title: "MDN: Inheritance and the Prototype Chain"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Inheritance_and_the_prototype_chain
  - title: "MDN: Object.create"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Object/create
  - title: "MDN: Object.getPrototypeOf"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Object/getPrototypeOf
resources:
  - title: "MDN: Object.prototype.hasOwnProperty"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Object/hasOwnProperty
    kind: reference
    note: "The method that tells whether a property is the object's own or inherited, which shows where in the chain the property lives."
  - title: "MDN: Object.hasOwn"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Object/hasOwn
    kind: reference
    note: "MDN recommends `Object.hasOwn(obj, key)` over `hasOwnProperty`, because it works on objects with a `null` prototype, where `obj.hasOwnProperty` does not exist, and on objects that override `hasOwnProperty`."
---

## Lookup walks a chain

A JavaScript object is not a closed box of its own properties. Each one carries a hidden internal link to another object, called its *prototype*. When you read `obj.x`, the engine first checks `obj` itself. If `x` is not there, it follows the prototype link and checks that object, and it keeps going up the chain until it finds `x` or runs out of links. `Object.create(proto)` makes a new object whose prototype is `proto`, so you can build a chain by hand and watch the lookup fall through:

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

Read the output line by line. `dog.name` is `Rex`, found directly on `dog`. `dog.legs` is `4`. It is not on `dog`, so lookup walks up to `animal` and finds it there. `dog.describe()` is the important one. `describe` lives on `animal`, but it is called as a method of `dog`, so the method rule from the how-this-is-bound lesson binds `this` to `dog`. `dog` has no `legs` of its own, so `this.legs` walks up to `animal` too and reads `4`. The method is inherited, but `this` is still the original object. Then `hasOwnProperty` tells the two kinds apart. `name` is an own property of `dog`, so the first check prints `true`, and `legs` is inherited, so the second prints `false`. The last line prints `true`, because `getPrototypeOf(dog)` returns `animal` itself.

```quiz
id: tpc-lookup
question: "`dog` has prototype `animal`. `animal` has a method `describe` that reads `this.legs`. `dog` has no `legs`, but `animal` does. What does `dog.describe()` read for `this.legs`?"
options:
  - text: "`animal.legs`, because `this` is `dog` and `this.legs` walks the chain up to `animal`"
    correct: true
  - "`undefined`, because `this` is `dog`, which has no `legs`"
  - "Nothing, because the call throws when `describe` is not an own method of `dog`"
  - "The object `animal`, because an inherited method reads its properties from where it is defined"
explain: "Calling `dog.describe()` binds `this` to `dog` by the method rule. Reading `this.legs` then walks the chain on its own. `legs` is not on `dog`, so lookup goes up to `animal` and finds `4`. Inherited methods run with `this` as the calling object, and every property read inside them walks the chain too."
```

## The top of the chain

A chain cannot go up forever. The prototype of a plain object literal is `Object.prototype`, the object that supplies `toString`, `hasOwnProperty` and the other methods that every object seems to have. The prototype of `Object.prototype` is `null`, the end of every chain. You can also make an object with no prototype at all, which has none of those inherited methods:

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

The first line prints `true`, because the prototype of `obj` is `Object.prototype`. The second prints `null`, the prototype of `Object.prototype`, so the chain ends two links up. That is why `({}).toString()` works, because `toString` is found on `Object.prototype`. The `bare` object made with `Object.create(null)` has the prototype `null` from the start, so the third line prints `null`. The last line prints `undefined`, because `bare.toString` does not exist. There is no chain to walk and nothing to inherit. Objects with no prototype are sometimes useful as dictionaries, because no inherited keys can collide with yours. But `bare.hasOwnProperty` is missing too, so use `Object.hasOwn(bare, key)` instead.

```quiz
id: tpc-top
question: "What is at the very top of a normal object's prototype chain?"
options:
  - text: "`Object.prototype`, because its own prototype is `null`, which ends the chain"
    correct: true
  - "`globalThis`, because every object inherits from the global object"
  - "The object itself, because the chain loops back to where it started"
  - "`undefined`, because a missing prototype reads as `undefined`"
explain: "The prototype of a plain object is `Object.prototype`, which supplies `toString`, `hasOwnProperty` and the other shared methods. The prototype of `Object.prototype` is `null`, and `null` ends every chain. That is where lookup stops and returns `undefined` for a missing property."
```

```mistakes
- **Thinking inherited properties are copied onto the object.** They are not. Lookup walks the chain on every read, so `hasOwnProperty` returns `false` for them, and changing the prototype changes what every linked object sees.
- **Calling `obj.hasOwnProperty` on an `Object.create(null)` object.** It has no prototype, so `hasOwnProperty` is `undefined` and the call throws. Use `Object.hasOwn(obj, key)`.
- **Confusing `__proto__` with `prototype`.** The link of an instance is its `[[Prototype]]`, which you read with `Object.getPrototypeOf`. `.prototype` is a property of constructor functions, and it becomes the prototype of the instances they create. The classes-over-prototypes lesson, next in this module, separates the two.
- **Changing `Object.prototype`.** Adding to it changes lookup for every object in the program and is a common source of bugs. Build your own prototype object instead.
```

## Practice

```task
id: tpc-build-chain
title: Build and read a two-link chain
goal: |
  Work in `~/lab/this-prototypes-and-mixins`. Write `base.ts` with three parts:

  - An object `base` with a property `kind: "tool"` and a method `describe(): string` that returns `this.kind + ": " + (this as any).label`.
  - An object `hammer` made with `Object.create(base)`, so its prototype is `base`, with its own property `label = "hammer"`.
  - Two `console.log` calls that print `hammer.describe()` and `hammer.hasOwnProperty("kind")`.

  The output of `tsx base.ts` must be exactly:

  ```
  tool: hammer
  false
  ```
setup: |
  mkdir -p /home/learner/lab/this-prototypes-and-mixins
hints:
  - '`const hammer = Object.create(base)` links `hammer` to `base`.'
  - '`hammer.describe()` runs `base.describe` with `this` set to `hammer`, so `this.kind` walks up the chain and `label` is an own property.'
  - '`base` itself has no `label`, so `this.label` alone is `TS2339`. The cast to `any` lets the file type-check.'
  - '`kind` lives on `base`, so `hammer.hasOwnProperty("kind")` is `false`.'
checks:
  - name: The inherited method and the own property check print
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
  Work in `~/lab/this-prototypes-and-mixins`. Write `dict.ts` with two parts:

  - An object `obj` with no prototype, made with `Object.create(null)`, with a key `count = 3`.
  - Two `console.log` calls. The first prints `obj.count`, and the second prints `typeof obj.toString`, which shows that the object inherited nothing.

  The output of `tsx dict.ts` must be exactly:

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
