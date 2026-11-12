---
id: the-iterable-protocol
title: "The iterable protocol"
summary: "A value is *iterable* when it carries one specific method — `[Symbol.iterator]()` — and that single method is what `for...of`, the spread `...`, and array destructuring all secretly call. This lesson shows what the method must return, makes a class of your own iterable by writing it, confirms that arrays, strings, `Map` and `Set` already have it while a plain object does not, and watches the exact error — `TS2488` at compile time, `is not iterable` at runtime — that a missing `[Symbol.iterator]` produces."
minutes: 25
objectives:
  - "State the one method a value needs to be iterable"
  - "Make a class iterable by giving it a `[Symbol.iterator]` method"
  - "Drive your iterable with `for...of` and the spread operator"
  - "Recognise that arrays, strings, `Map` and `Set` are iterable but a plain object is not"
  - "Read the `TS2488` compile error and the runtime `is not iterable` that a missing method gives"
sources:
  - title: "MDN: Iteration protocols"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Iteration_protocols
  - title: "MDN: Symbol.iterator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Symbol/iterator
resources:
  - title: "TypeScript Handbook: Iterators and Generators"
    url: https://www.typescriptlang.org/docs/handbook/iterators-and-generators.html
    kind: docs
    note: "TypeScript's own page on the iteration protocols and the `Iterable` / `Iterator` types. This module works through it lesson by lesson; start here for the compiler's view."
  - title: "MDN: for...of"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/for...of
    kind: reference
    note: "The loop that consumes any iterable. The reference lists exactly what it calls on the value — the `[Symbol.iterator]` method this lesson is about."
---

## The one method that makes a loop work

You have written `for (const x of something)` many times. What decides whether `something` is allowed there? Not its class, not an interface it declares — one method, stored under a special key. A value is **iterable** if it has a method whose key is the built-in symbol `Symbol.iterator`. `for...of`, the spread `...`, and array destructuring every one call that method to get going. Nothing else qualifies a value; that method is the whole contract.

The method's job is to return an **iterator** — an object that knows how to walk the sequence one step at a time. The next lesson writes an iterator by hand. For now the quickest way to make something iterable is to borrow an iterator that already exists: an array has one, so a class that wraps an array can hand back the array's own iterator.

## Making a class iterable

Here is a tiny `Bag` that holds items in a private array. The line that matters is `[Symbol.iterator]()` — a computed method name, the symbol in brackets — which returns the array's iterator:

```console runnable
$ mkdir -p ~/lab/iterators-and-generators

$ cd ~/lab/iterators-and-generators

$ cat > bag.ts <<'EOF'
class Bag<T> {
  private items: T[] = []
  add(item: T): void {
    this.items.push(item)
  }
  [Symbol.iterator](): Iterator<T> {
    return this.items[Symbol.iterator]()
  }
}

const bag = new Bag<string>()
bag.add("ada")
bag.add("linus")

for (const name of bag) {
  console.log(name)
}

console.log([...bag])
EOF

$ node bag.ts
ada
linus
[ 'ada', 'linus' ]
```

The `for...of` loop called `bag[Symbol.iterator]()`, got the array's iterator back, and walked it — printing `ada` then `linus`. The spread `[...bag]` did the same thing: it drives the iterator to the end and collects the values into a new array. Neither one knows or cares that `Bag` is a class; they only asked for `[Symbol.iterator]`, and it was there.

The return type `Iterator<T>` is TypeScript's name for "an object that walks a sequence of `T`." You did not have to build one — `this.items[Symbol.iterator]()` already is one — but naming the type is what lets the compiler check that your method honours the protocol.

```quiz
id: ip-which-method
question: "What makes a value usable in a `for...of` loop?"
options:
  - text: "It has a `[Symbol.iterator]()` method that returns an iterator"
    correct: true
  - "It is an instance of a class that `extends Array`"
  - "It has a `.length` property and numeric indexes"
  - "It implements an `Iterable` interface you import and declare"
explain: "Iterability is structural and runtime-based: the single requirement is a method keyed by `Symbol.iterator` that returns an iterator. `for...of`, spread and destructuring all call it. A `.length` and indexes make something *array-like*, which is not the same as iterable."
```

## What iterable looks like to the compiler

TypeScript bakes the protocol into its lib types. `Iterable<T>` is exactly "has a `[Symbol.iterator]` returning an `Iterator<T>`," and the built-in collections are declared to satisfy it. Ask at runtime whether the method is present on a few values:

```console runnable
$ cat > builtins.ts <<'EOF'
console.log(typeof "hi"[Symbol.iterator])
console.log(typeof [1, 2][Symbol.iterator])
console.log(typeof new Map()[Symbol.iterator])
console.log(typeof new Set()[Symbol.iterator])
console.log(typeof ({})[Symbol.iterator as any])
EOF

$ node builtins.ts
function
function
function
function
undefined
```

A string, an array, a `Map` and a `Set` each report `function` — they all carry the method, which is why you can spread a string into characters or loop a `Map`. The plain object `{}` reports `undefined`: it has no such method, so it is **not** iterable. That last line needed `as any` only to ask the question without a type error, which is the compiler's whole point — it would have stopped you first.

## The two errors a missing method gives

Try to loop a plain object and you meet the protocol from the other side. The compiler refuses:

```console runnable
$ cat > notiter.ts <<'EOF'
const point = { x: 1, y: 2 }
for (const v of point) {
  console.log(v)
}
EOF

$ tsc --noEmit notiter.ts
notiter.ts(2,17): error TS2488: Type '{ x: number; y: number; }' must have a '[Symbol.iterator]()' method that returns an iterator.
```

`TS2488` says it in full: to appear after `of`, the value *must have* `[Symbol.iterator]`. The object does not, so the loop is rejected before it ever runs. Push past the compiler with `as any` and the same fact surfaces at runtime instead:

```console runnable
$ cat > notiter-run.ts <<'EOF'
const point = { x: 1, y: 2 }
for (const v of point as any) {
  console.log(v)
}
EOF

$ node notiter-run.ts
```
```text
TypeError: point is not iterable
```

Same rule, two moments. The type error is the one you want — it stops the mistake at compile time. The runtime `TypeError: point is not iterable` is what you get if you silence the compiler and ship it anyway.

```quiz
id: ip-ts2488
question: "`for (const v of point)` where `point` is `{ x: 1, y: 2 }` gives `TS2488`. What is the fix the error points to?"
options:
  - text: "Give the value a `[Symbol.iterator]()` method (or loop something already iterable, like `Object.values(point)`)"
    correct: true
  - "Add a `.length` property to `point`"
  - "Cast `point` to `any` to make the error go away"
  - "Wrap `point` in another object"
explain: "`TS2488` means the value lacks `[Symbol.iterator]`. The real fix is to make it iterable, or to loop something that already is — `Object.values(point)` gives an iterable array. Casting to `any` only hides the problem; the runtime then throws `is not iterable`."
```

```mistakes
- **Confusing array-like with iterable.** A `{ length: 2, 0: "a", 1: "b" }` object has indexes and a length but no `[Symbol.iterator]`, so `for...of` rejects it with `TS2488`. Only a real `[Symbol.iterator]` makes a value iterable.
- **Expecting a plain object to be iterable.** `{}` has no iterator method. Loop `Object.keys`, `Object.values` or `Object.entries` of it — those return iterable arrays.
- **Writing `[Symbol.iterator]` as a string key.** The key is the symbol `Symbol.iterator`, written in computed-property brackets `[Symbol.iterator]()`. A method literally named `"Symbol.iterator"` does nothing.
- **Silencing `TS2488` with `as any`.** The cast removes the check, not the cause. The value is still not iterable, and the loop throws `is not iterable` at runtime.
```

## Practice

```task
id: ip-make-iterable
title: Make a class iterable
goal: |
  Work in `~/lab/iterators-and-generators`. Write `deck.ts` with a class `Deck` that stores a private `cards: string[]`, has an `add(card: string): void` method, and is iterable by giving it a `[Symbol.iterator]()` method that returns the array's own iterator (`return this.cards[Symbol.iterator]()`).

  Add `"ace"`, `"king"` and `"queen"`, then loop the deck with `for...of` and print each card on its own line:

  ```
  ace
  king
  queen
  ```
setup: |
  mkdir -p /home/learner/lab/iterators-and-generators
hints:
  - 'The method name is the computed key `[Symbol.iterator]()`, not a string.'
  - 'Return the backing array''s iterator: `return this.cards[Symbol.iterator]()`.'
  - 'Give the method the return type `Iterator<string>`.'
checks:
  - name: It loops the deck in insertion order
    run: cd /home/learner/lab/iterators-and-generators && node deck.ts
    expect: |
      ace
      king
      queen
  - name: It implements the Symbol.iterator method
    run: cd /home/learner/lab/iterators-and-generators && grep -qE '\[Symbol.iterator\]' deck.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/iterators-and-generators
  cat > deck.ts <<'EOF'
  class Deck {
    private cards: string[] = []
    add(card: string): void {
      this.cards.push(card)
    }
    [Symbol.iterator](): Iterator<string> {
      return this.cards[Symbol.iterator]()
    }
  }

  const deck = new Deck()
  deck.add("ace")
  deck.add("king")
  deck.add("queen")
  for (const card of deck) {
    console.log(card)
  }
  EOF
  node deck.ts
```

```task
id: ip-spread-iterable
title: Spread an iterable into an array
goal: |
  Still in `~/lab/iterators-and-generators`, write `collect.ts` that reuses the same `Deck` class (private `cards`, `add`, and `[Symbol.iterator]()`), adds `"ace"`, `"king"` and `"queen"`, and then uses the spread operator to copy the deck into a plain array named `all` and prints it.

  The output must be exactly:

  ```
  [ 'ace', 'king', 'queen' ]
  ```
setup: |
  mkdir -p /home/learner/lab/iterators-and-generators
hints:
  - 'Spread works on anything iterable: `const all = [...deck]`.'
  - 'The spread calls `[Symbol.iterator]()` under the hood, the same method `for...of` uses.'
  - 'Print the array directly with `console.log(all)`.'
checks:
  - name: It spreads the deck into an array
    run: cd /home/learner/lab/iterators-and-generators && node collect.ts
    expect: "[ 'ace', 'king', 'queen' ]"
  - name: It uses the spread operator
    run: cd /home/learner/lab/iterators-and-generators && grep -qE '\[\.\.\.' collect.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/iterators-and-generators
  cat > collect.ts <<'EOF'
  class Deck {
    private cards: string[] = []
    add(card: string): void {
      this.cards.push(card)
    }
    [Symbol.iterator](): Iterator<string> {
      return this.cards[Symbol.iterator]()
    }
  }

  const deck = new Deck()
  deck.add("ace")
  deck.add("king")
  deck.add("queen")
  const all = [...deck]
  console.log(all)
  EOF
  node collect.ts
```
