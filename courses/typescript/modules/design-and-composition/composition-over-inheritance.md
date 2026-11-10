---
id: composition-over-inheritance
title: "Composition over inheritance"
summary: "Inheritance ties a class to its parents forever and the tree only ever grows deeper, so the default in TypeScript is to compose behaviour from small pieces instead — build an object out of the functions and collaborators it needs, wrap one behaviour around another, and let structural typing accept the result without a single `extends`. This lesson builds the same feature twice, once as a three-level class chain and once as composed functions, runs both, and names the exact point where the chain starts to cost more than it gives."
minutes: 24
objectives:
  - "State the problem with deep inheritance: a subclass is coupled to every ancestor and cannot be recombined"
  - "Build a behaviour by composition — small functions and injected collaborators — instead of a base class"
  - "Wrap one behaviour around another (the decorator shape) to add a concern without subclassing"
  - "Explain why structural typing makes composition cheap: a composed object satisfies an interface by shape"
  - "Judge when shallow inheritance is still the right tool and when to reach for composition"
sources:
  - title: "TypeScript Handbook: Classes"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html
  - title: "TypeScript Handbook: Everyday Types — structural typing"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
  - title: "TypeScript Handbook: Type Compatibility"
    url: https://www.typescriptlang.org/docs/handbook/type-compatibility.html
resources:
  - title: "TypeScript Handbook: Classes — members and modifiers"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html#class-members
    kind: reference
    note: "The full reference for `extends`, `implements`, visibility and `abstract`. Reach for it when you do keep a class and need the exact rules for its members."
  - title: "MDN: Object composition"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Working_with_objects
    kind: docs
    note: "How plain objects and functions combine in JavaScript, which is the runtime that composition in TypeScript compiles down to."
---

## Two ways to share behaviour

When two parts of a program need to share behaviour, there are two ways to arrange it. **Inheritance** puts the shared behaviour in a base class and has each specialised class `extends` it. **Composition** puts the shared behaviour in its own small piece — a function, or an object with a known shape — and hands it to whoever needs it. Both work. They age very differently.

Inheritance reads beautifully in the first week. `class GuideDog extends Dog` says exactly what you mean, and `GuideDog` gets every method `Dog` and its parents defined, for free. The trouble is that `extends` is permanent and total: a subclass is welded to the entire chain above it, inherits every method whether it wants it or not, and can belong to only one chain. The day you need a behaviour that cuts across the tree — something a `GuideDog` and a `CashRegister` both need but that lives nowhere sensible in a single hierarchy — the tree cannot express it, and you start widening base classes to hold things most subclasses ignore. That is the shape of a design that got hard to change.

This lesson builds one small feature both ways so the difference is concrete rather than a slogan.

## The inheritance version

Here is a three-level chain. Each class adds one method and inherits the rest:

```console runnable
$ mkdir -p ~/lab/design/compose

$ cd ~/lab/design/compose

$ cat > inherit.ts <<'EOF'
class Animal {
  move(): string { return "moving" }
}
class Dog extends Animal {
  bark(): string { return "woof" }
}
class GuideDog extends Dog {
  guide(): string { return "this way" }
}

const g = new GuideDog()
console.log(g.move(), g.bark(), g.guide())
EOF
```

Run it:

```console
$ tsx inherit.ts
moving woof this way
```

A `GuideDog` instance answers `move`, `bark` and `guide` because it inherits the first two and defines the third. Nothing here is wrong — for three levels that genuinely form an *is-a* relationship, a chain is fine. The cost is hidden and it is about change, not correctness. `GuideDog` cannot *not* be a `Dog`: it carries `bark` even if a particular guide animal should not bark. If tomorrow you need a guide *horse*, there is no `Dog` in its ancestry, so `guide` — which has nothing to do with dogs — has to move up to `Animal` or be duplicated. And a cross-cutting concern such as "log every action" has no natural home in the chain at all; wherever you put it, some subclasses inherit it that should not.

## The composition version

Composition turns each behaviour into a value you can hold and pass. Instead of a `Dog` *being* a mover and a barker, an object *has* the functions it needs:

```console runnable
$ cat > compose.ts <<'EOF'
type Logger = { log: (m: string) => void }

function withTimestamp(inner: Logger): Logger {
  return { log: (m) => inner.log(`[t] ${m}`) }
}

const base: Logger = { log: (m) => console.log(m) }
const stamped = withTimestamp(base)
stamped.log("ready")
EOF
```

```console
$ tsx compose.ts
[t] ready
```

Read what `withTimestamp` does. It takes a `Logger` and returns a `Logger` — the same shape in and out — whose `log` adds a prefix and then calls the original. That is the **decorator** shape: a behaviour wrapped around another behaviour of the same type, adding one concern. You can stack it (`withTimestamp(withTimestamp(base))`), apply it to *any* `Logger` regardless of where that logger came from, and remove it by deleting one line. None of that requires a class, and crucially none of it requires the logger and the thing being decorated to share an ancestor. They only have to share a *shape*.

## Why structural typing makes this cheap

In a nominal language — Java, C# — two types are compatible only if one explicitly declares it extends or implements the other. Composition there is wordier because you are forever writing `implements` to prove kinship. TypeScript is **structural**: a value fits a type when it *has the right shape*, named ancestry or not. The object literal `{ log: (m) => console.log(m) }` is a `Logger` because it has a `log(string): void` method, full stop. You never wrote `implements Logger`, and you did not need to.

That is the quiet reason composition is the default in TypeScript specifically. The language already matches values to interfaces by shape, so assembling an object from parts and handing it to code that expects an interface is friction-free. `[[type-aliases-vs-interfaces]]` covers how to name those shapes, and `[[functions-as-types]]` covers typing the function pieces you compose from.

```quiz
id: coi-structural
question: "Why does composition cost less boilerplate in TypeScript than in a nominal language like Java?"
options:
  - text: "TypeScript is structurally typed — a value satisfies an interface by having the right shape, with no `implements` declaration needed"
    correct: true
  - "TypeScript compiles classes away, so inheritance and composition produce identical output"
  - "TypeScript forbids inheritance deeper than two levels"
  - "TypeScript interfaces cannot describe functions, forcing composition"
explain: "In a structural system an object literal with the right members already satisfies an interface — no named kinship required. That makes assembling an object from parts and passing it where an interface is expected friction-free, which is exactly what composition does."
```

## Composing collaborators, not just wrappers

Decoration wraps one behaviour in another of the same type. The broader move is to build an object out of the collaborators it needs, passed in rather than inherited. A service that *has* a logger and a clock is more flexible than one that *extends* a base `Service` that happens to provide them: you can give it a real logger in production and a silent one in a test, and the service never changes. That handing-in of collaborators is **dependency injection**, which is the whole of the next lesson `[[dependency-injection]]`; mixins — folding a reusable slice of behaviour into a class without a full chain — are covered in `[[this-prototypes-and-mixins]]` for the cases where you do keep classes.

## When inheritance is still right

"Favour composition" is a default, not a ban. Inheritance earns its place when the relationship is a true, stable *is-a* and the tree is shallow: a framework's `abstract class Component` that you extend once, an `Error` subclass that adds a field. The warning signs are depth and reuse-by-accident — a chain three or four levels deep, a base class that keeps growing to feed subclasses that each use a different slice of it, or a subclass that overrides a parent method to *disable* it. Those are the moments to stop and ask whether the shared behaviour wants to be a passed-in piece instead. `[[classes]]` has the mechanics of `extends` and `abstract` for the cases where a class is the right answer.

## Mistakes

```mistakes
- **Reaching for `extends` to reuse code.** Inheritance is for *is-a*, not for "this class has a method I also want." If you only want the method, make it a function or an injected collaborator and compose it in.
- **Growing a base class to feed its subclasses.** When a base class accumulates members that only some subclasses use, the hierarchy is being used as a junk drawer. Those members want to be separate pieces composed where needed.
- **Overriding a method to turn it off.** A subclass that overrides an inherited method to throw or do nothing is telling you it is not really an *is-a*. That is the clearest signal to switch to composition.
- **Thinking you need `implements` for a composed object to fit an interface.** You do not. TypeScript accepts a value by shape; an object literal with the right members already satisfies the interface.
- **Deep chains for code you expect to change.** Three-plus levels of inheritance is rigid by construction. If the domain is still moving, a deep chain locks in decisions you have not earned yet.
```

## Practice

```task
id: coi-decorate
title: Add a concern by wrapping, not subclassing
goal: |
  Work in `~/lab/design/task-compose`. Define `type Greeter = { greet: (name: string) => string }`. Create a base greeter whose `greet` returns `"hi " + name`. Then write a function `withShout(inner: Greeter): Greeter` that returns a `Greeter` whose `greet` upper-cases whatever the inner greeter returns.

  Put it in `shout.ts`. Logging `withShout(base).greet("ada")` must print `HI ADA`.
setup: |
  mkdir -p /home/learner/lab/design/task-compose
hints:
  - 'A decorator returns the same type it takes: `withShout` takes a `Greeter` and returns a `Greeter`.'
  - 'Call the inner greeter first, then transform its result: `inner.greet(name).toUpperCase()`.'
  - 'The base greeter is a plain object literal `{ greet: (name) => "hi " + name }` — no class needed.'
checks:
  - name: The wrapped greeter upper-cases the base output
    run: 'cd /home/learner/lab/design/task-compose && tsx shout.ts'
    expect: 'HI ADA'
  - name: withShout returns a Greeter, not void
    run: 'cd /home/learner/lab/design/task-compose && grep -qE "withShout\s*\(.*\)\s*:\s*Greeter" shout.ts && echo ok'
    expect: ok
solution: |
  cd ~/lab/design/task-compose
  cat > shout.ts <<'EOF'
  type Greeter = { greet: (name: string) => string }

  const base: Greeter = { greet: (name) => "hi " + name }

  function withShout(inner: Greeter): Greeter {
    return { greet: (name) => inner.greet(name).toUpperCase() }
  }

  console.log(withShout(base).greet("ada"))
  EOF
  tsx shout.ts
```

```task
id: coi-replace-chain
title: Flatten a two-level chain into composition
goal: |
  Work in `~/lab/design/task-flatten`. A `Report` needs to produce a title line and a body line. Instead of `class PdfReport extends Report`, build it by composition: define `type Renderer = { render: (text: string) => string }`, make a `plain` renderer that returns the text unchanged and an `upper` renderer that upper-cases it, and write `function makeReport(r: Renderer, title: string, body: string): string` that returns the two lines joined by a newline, each passed through the renderer.

  Put it in `report.ts`. Logging `makeReport(upper, "sales", "all good")` must print `SALES` then `ALL GOOD` on two lines.
setup: |
  mkdir -p /home/learner/lab/design/task-flatten
hints:
  - 'The renderer is the injected piece — `makeReport` takes it as its first parameter and never hard-codes which one.'
  - 'Join with a newline: `r.render(title) + "\n" + r.render(body)`.'
  - 'A `Renderer` is just an object with a `render` method; `upper` returns `text.toUpperCase()`.'
checks:
  - name: The report renders both lines through the upper renderer
    run: 'cd /home/learner/lab/design/task-flatten && tsx report.ts'
    expect: |
      SALES
      ALL GOOD
  - name: makeReport takes the renderer as a parameter, not a subclass
    run: 'cd /home/learner/lab/design/task-flatten && grep -qE "makeReport\s*\(\s*r\s*:\s*Renderer" report.ts && echo ok'
    expect: ok
solution: |
  cd ~/lab/design/task-flatten
  cat > report.ts <<'EOF'
  type Renderer = { render: (text: string) => string }

  const plain: Renderer = { render: (text) => text }
  const upper: Renderer = { render: (text) => text.toUpperCase() }

  function makeReport(r: Renderer, title: string, body: string): string {
    return r.render(title) + "\n" + r.render(body)
  }

  console.log(makeReport(upper, "sales", "all good"))
  EOF
  tsx report.ts
```
