---
id: composition-over-inheritance
title: "Composition over inheritance"
summary: "Inheritance ties a class to its parents forever, and the tree only grows deeper, so the default in TypeScript is to compose behavior from small pieces instead. You build an object out of the functions and collaborators that it needs, wrap one behavior around another and let structural typing accept the result without a single `extends`. This lesson builds the same feature twice, once as a chain of three classes and once as composed functions, runs both and names the point where the chain starts to cost more than it gives."
minutes: 24
objectives:
  - "State the problem with deep inheritance, that a subclass is coupled to every ancestor and cannot be recombined"
  - "Build a behavior by composition, from small functions and injected collaborators, instead of a base class"
  - "Wrap one behavior around another, the decorator shape, to add a concern without subclassing"
  - "Explain why structural typing makes composition cheap, because a composed object satisfies an interface by its shape"
  - "Judge when shallow inheritance is still the right tool and when to reach for composition"
sources:
  - title: "TypeScript Handbook: Classes"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html
  - title: "TypeScript Handbook: Everyday Types (structural typing)"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
  - title: "TypeScript Handbook: Type Compatibility"
    url: https://www.typescriptlang.org/docs/handbook/type-compatibility.html
resources:
  - title: "TypeScript Handbook: Classes (members and modifiers)"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html#class-members
    kind: reference
    note: "The full reference for `extends`, `implements`, visibility and `abstract`. Reach for it when you do keep a class and need the exact rules for its members."
  - title: "MDN: Working with objects"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Working_with_objects
    kind: docs
    note: "How plain objects and functions combine in JavaScript, which is the runtime that composition in TypeScript compiles down to."
---

## Two ways to share behavior

When two parts of a program need to share behavior, there are two ways to arrange it. *Inheritance* puts the shared behavior in a base class, and each specialized class `extends` it. *Composition* puts the shared behavior in its own small piece, a function or an object with a known shape, and hands it to whoever needs it. Both work, but they age very differently.

Inheritance reads beautifully in the first week. `class GuideDog extends Dog` says exactly what you mean, and `GuideDog` gets every method that `Dog` and its parents defined, for free. The trouble is that `extends` is permanent and total. A subclass is welded to the entire chain above it, inherits every method whether it wants it or not, and can belong to only one chain. One day you need a behavior that cuts across the tree, something that a `GuideDog` and a `CashRegister` both need but that has no sensible place in a single hierarchy. The tree cannot express it, so you start widening base classes to hold things that most subclasses ignore. That is the shape of a design that got hard to change.

This lesson builds one small feature both ways, so that the difference is concrete rather than a slogan.

## The inheritance version

This is a chain of three levels. Each class adds one method and inherits the rest.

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

These commands print nothing. Run the file.

```console
$ tsx inherit.ts
moving woof this way
```

`console.log` joins its three arguments with spaces. A `GuideDog` answers `move`, `bark` and `guide`, because it inherits the first two and defines the third. Nothing here is wrong, and for three levels that form a real *is-a* relationship, a chain is fine. The cost is hidden, and it is about change, not correctness.

- `GuideDog` cannot stop being a `Dog`. It carries `bark` even if a particular guide animal should not bark.
- If tomorrow you need a guide horse, there is no `Dog` in its ancestry, so `guide`, which has nothing to do with dogs, has to move up to `Animal` or be copied.
- A concern that cuts across the chain, such as logging every action, has no natural home in it at all. Wherever you put it, some subclasses inherit it that should not.

## The composition version

Composition turns each behavior into a value that you can hold and pass. Instead of a `Dog` being a mover and a barker, an object has the functions that it needs.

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

Read what `withTimestamp` does. It takes a `Logger` and returns a `Logger`, the same shape in and out, whose `log` adds a prefix and then calls the original. The `[t]` stands in for a real timestamp, so the output is the same on every run. That is the *decorator* shape, a behavior wrapped around another behavior of the same type, adding one concern.

You can stack it, and `withTimestamp(withTimestamp(base)).log("ready")` prints `[t] [t] ready`. You can apply it to any `Logger`, wherever that logger came from, and remove it by deleting one line. None of that requires a class. Above all, none of it requires the logger and the thing that decorates it to share an ancestor. They only have to share a shape.

## Why structural typing makes this cheap

In a nominal language, such as Java or C#, two types are compatible only if one explicitly declares that it extends or implements the other. Composition there is wordier, because you are forever writing `implements` to prove kinship. TypeScript is *structural*. A value fits a type when it has the right shape, whatever its named ancestry. The object literal `{ log: (m) => console.log(m) }` is a `Logger` because it has a `log` method that takes a `string` and returns `void`. You never wrote `implements Logger`, and you did not need to.

That is the quiet reason why composition is the default in TypeScript in particular. The language already matches values to interfaces by shape, so assembling an object from parts and handing it to code that expects an interface costs nothing extra. [[type-aliases-vs-interfaces]] covers how to name those shapes, and [[functions-as-types]] covers typing the function pieces that you compose from.

```quiz
id: coi-structural
question: "Why does composition need less boilerplate in TypeScript than in a nominal language such as Java?"
options:
  - text: "A value satisfies an interface by having the right shape, with no `implements` declaration, because TypeScript is structurally typed"
    correct: true
  - "Inheritance and composition produce identical output, because TypeScript compiles classes away"
  - "Deep chains are impossible, because TypeScript forbids inheritance deeper than two levels"
  - "Composition is forced, because TypeScript interfaces cannot describe functions"
explain: "In a structural system, an object literal with the right members already satisfies an interface, with no named kinship required. That makes it cheap to assemble an object from parts and pass it where an interface is expected, which is exactly what composition does."
```

## Composing collaborators, not just wrappers

Decoration wraps one behavior in another of the same type. The broader move is to build an object out of the collaborators that it needs, passed in rather than inherited. A service that has a logger and a clock is more flexible than one that extends a base `Service` that happens to provide them. You can give it a real logger in production and a silent one in a test, and the service never changes. That handing in of collaborators is *dependency injection*, the subject of the next lesson. For the cases where you do keep classes, [[this-prototypes-and-mixins]] covers mixins, which fold a reusable slice of behavior into a class without a full chain.

## When inheritance is still right

Preferring composition is a default, not a ban. Inheritance earns its place when the relationship is a true, stable *is-a* and the tree is shallow, such as an `abstract class Component` from a framework that you extend once, or an `Error` subclass that adds a field. The warning signs are depth and reuse by accident.

- A chain three or four levels deep.
- A base class that keeps growing to feed subclasses that each use a different slice of it.
- A subclass that overrides a parent method to disable it.

Those are the moments to stop and ask whether the shared behavior wants to be a piece that is passed in instead. [[classes]] has the mechanics of `extends` and `abstract` for the cases where a class is the right answer.

```mistakes
- **Reaching for `extends` to reuse code.** Inheritance is for *is-a*, not for a class that happens to have a method that you also want. If you only want the method, make it a function or an injected collaborator, and compose it in.
- **Growing a base class to feed its subclasses.** When a base class gathers members that only some subclasses use, the hierarchy is being used as a junk drawer. Those members want to be separate pieces, composed where they are needed.
- **Overriding a method to turn it off.** A subclass that overrides an inherited method to throw or do nothing is telling you that it is not a true *is-a*. That is the clearest signal to switch to composition.
- **Thinking that a composed object needs `implements` to fit an interface.** It does not. TypeScript accepts a value by its shape, so an object literal with the right members already satisfies the interface.
- **Building deep chains for code that you expect to change.** Inheritance three or more levels deep is rigid by construction. If the domain is still moving, a deep chain locks in decisions that you have not earned yet.
```

## Practice

```task
id: coi-decorate
title: Add a concern by wrapping, not subclassing
goal: |
  Work in `~/lab/design/task-compose`, in a file named `shout.ts`. Define `type Greeter = { greet: (name: string) => string }`, and create a base greeter whose `greet` returns `"hi " + name`. Then write a function, `withShout(inner: Greeter): Greeter`, that returns a `Greeter` whose `greet` upper-cases whatever the inner greeter returns. Log `withShout(base).greet("ada")`.

  One check runs the file, and must print exactly:

  ```
  HI ADA
  ```

  The other checks that `withShout` declares `Greeter` as its return type, and prints `ok`.
setup: |
  mkdir -p /home/learner/lab/design/task-compose
hints:
  - 'A decorator returns the type that it takes, so `withShout` takes a `Greeter` and returns a `Greeter`.'
  - 'Call the inner greeter first, then transform its result, with `inner.greet(name).toUpperCase()`.'
  - 'The base greeter is a plain object literal, `{ greet: (name) => "hi " + name }`, and needs no class.'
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
  Work in `~/lab/design/task-flatten`, in a file named `report.ts`. A report needs a title line and a body line. Instead of `class PdfReport extends Report`, build it by composition.

  - Define `type Renderer = { render: (text: string) => string }`.
  - Make a `plain` renderer that returns the text unchanged, and an `upper` renderer that upper-cases it.
  - Write `function makeReport(r: Renderer, title: string, body: string): string`, which passes each line through the renderer and joins the two with a newline.

  Log `makeReport(upper, "sales", "all good")`. One check runs the file, and must print exactly:

  ```
  SALES
  ALL GOOD
  ```

  The other checks that `makeReport` takes the renderer as its first parameter, `r: Renderer`, and prints `ok`.
setup: |
  mkdir -p /home/learner/lab/design/task-flatten
hints:
  - 'The renderer is the injected piece, so `makeReport` takes it as its first parameter and never hard-codes which one.'
  - 'Join the lines with a newline, as in `r.render(title) + "\n" + r.render(body)`.'
  - 'A `Renderer` is only an object with a `render` method, and `upper` returns `text.toUpperCase()`.'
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
