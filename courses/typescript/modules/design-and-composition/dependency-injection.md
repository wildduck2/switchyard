---
id: dependency-injection
title: "Dependency injection"
summary: "Code that builds its own dependencies — calls `Date.now()`, opens a real mailer, constructs a database client — cannot be tested or swapped without reaching into its guts, so you invert it: name the dependency as a small interface, the *port*, and pass an implementation in through a function parameter or a constructor. This lesson injects a clock and a mailer, proves the type checker rejects a wrong-shaped dependency, swaps a real implementation for a fake with no change to the code under test, and shows that in TypeScript dependency injection is nothing more exotic than passing a well-typed argument."
minutes: 24
objectives:
  - "Explain why self-constructed dependencies make code rigid and untestable"
  - "Define a dependency as a port — a small interface — and inject it by parameter or constructor"
  - "Swap a real implementation for a fake without touching the code that uses it"
  - "Rely on the type checker to reject an injected value of the wrong shape"
  - "See that DI in TypeScript needs no framework or container — it is a typed argument"
sources:
  - title: "TypeScript Handbook: Classes — parameter properties"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html#parameter-properties
  - title: "TypeScript Handbook: More on Functions"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html
  - title: "TypeScript Handbook: Object Types"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html
resources:
  - title: "TypeScript Handbook: Classes — member visibility"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html#member-visibility
    kind: reference
    note: "The `private`/`public`/`readonly` rules that parameter properties use, so an injected collaborator can be stored on the instance in one line."
  - title: "MDN: Date.now()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Date/now
    kind: docs
    note: "The real clock most code reaches for directly — the exact call that dependency injection replaces with an injected port so time becomes controllable in a test."
---

## The dependency that will not hold still

Some values are easy to depend on: a number, a config object. Others reach outside the program — the current time, the network, the filesystem, a database. When a function *constructs* one of those itself, it welds the awkward thing into place:

```console
$ cat bad.ts
function greet(name: string): string {
  return `hi ${name} at ${Date.now()}`
}
```

`greet` works, but it has a hidden dependency on the real clock. You cannot test what it returns, because `Date.now()` is different every millisecond. You cannot make it use a different time source. The dependency is *inside* the function, and the only way to control it is to control the global clock — which is exactly the kind of action-at-a-distance that makes tests flaky and code hard to reason about. The same problem, worse, applies to a function that constructs a real mailer or opens a real database connection: now the test sends email or needs a database.

**Dependency injection** is the fix, and the name is grander than the idea. Instead of building the dependency inside, you name its shape and accept it as an argument. The caller decides what to pass.

## Injecting through a parameter

Name the dependency as a small interface — a **port** — and take it as a parameter:

```console runnable
$ mkdir -p ~/lab/design/di

$ cd ~/lab/design/di

$ cat > di.ts <<'EOF'
type Clock = { now: () => number }

function greet(clock: Clock, name: string): string {
  return `hi ${name} at ${clock.now()}`
}

const systemClock: Clock = { now: () => Date.now() }
const fakeClock: Clock = { now: () => 1000 }

console.log(greet(fakeClock, "ada"))
console.log(greet(fakeClock, "linus"))
EOF
```

```console
$ tsx di.ts
hi ada at 1000
hi linus at 1000
```

`greet` no longer knows where the time comes from. It depends on `Clock`, an interface with a single method, and the caller supplies the implementation. In production you pass `systemClock`, which wraps the real `Date.now()`. In a test you pass `fakeClock`, which returns a fixed `1000`, and now `greet(fakeClock, "ada")` is a pure function of its inputs — the output is exactly `hi ada at 1000`, every run, which is why both lines are predictable. Nothing inside `greet` changed between the two uses; only the argument did. That is the whole mechanism.

The port is deliberately tiny. `Clock` describes just the slice of "the clock" that `greet` needs — one `now()` — not the entire `Date` API. A narrow port is easy to implement for a test and documents exactly which capability the code reaches for. This is the boundary idea from `[[interfaces-and-boundaries]]`, applied to a dependency.

## The type checker guards the seam

Injection only helps if the thing you inject actually fits. Pass the wrong shape and the compiler stops you before anything runs:

```console
$ cat > di-wrong.ts <<'EOF'
type Clock = { now: () => number }

function greet(clock: Clock, name: string): string {
  return `hi ${name} at ${clock.now()}`
}

greet({ tick: () => 1 }, "ada")
EOF

$ tsc --noEmit di-wrong.ts
di-wrong.ts(7,9): error TS2353: Object literal may only specify known properties, and 'tick' does not exist in type 'Clock'.
```

The object `{ tick: () => 1 }` is not a `Clock` — it has a `tick`, not a `now` — and `tsc` reports **TS2353** at the call site. The seam between a component and its dependency is a place where a wrong wiring could otherwise slip through silently; the port's type turns that wiring into a checked contract. Swap in anything that really has `now(): number` and it compiles; swap in anything else and it does not.

```quiz
id: di-why
question: "What does injecting a `Clock` port instead of calling `Date.now()` directly inside `greet` buy you?"
options:
  - text: "The caller chooses the time source, so a test can pass a fixed clock and `greet` becomes a pure function of its arguments"
    correct: true
  - "It makes `greet` run faster because the clock is cached"
  - "It removes the need to type-check the dependency"
  - "It lets `greet` run without any clock at all"
explain: "The point is control at the seam: `greet` depends on the `Clock` interface, not on the global clock, so production passes a real clock and a test passes a fixed one. The function's behaviour is then fully determined by what is passed in."
```

## Injecting through a constructor

For an object that holds a dependency across many calls, inject it once in the constructor and store it. TypeScript's **parameter properties** make that a single line — a `private` (or `readonly`) modifier on a constructor parameter both declares the field and assigns it:

```console runnable
$ cat > ctor.ts <<'EOF'
type Clock = { now: () => number }

class Session {
  constructor(private clock: Clock) {}
  stamp(label: string): string {
    return `${label}@${this.clock.now()}`
  }
}

const fixed: Clock = { now: () => 1000 }
const s = new Session(fixed)
console.log(s.stamp("login"))
console.log(s.stamp("logout"))
EOF
```

```console
$ tsx ctor.ts
login@1000
logout@1000
```

`constructor(private clock: Clock)` is the parameter-property shorthand: it is the same as declaring `private clock: Clock` as a field and writing `this.clock = clock` in the body, collapsed into the parameter list. `Session` depends on the `Clock` interface, the real clock is handed in at construction, and every `stamp` call reads it through `this.clock`. A test constructs `new Session(fixedClock)` and gets deterministic stamps. `[[classes]]` has the full parameter-property rules.

Function injection and constructor injection are the same idea at different granularities: pass the port as an argument (per call) or hold it on the instance (once, for the object's life). Reach for the function form when a single function needs the dependency, the constructor form when an object uses it across several methods.

## Swapping a real collaborator for a fake

The payoff is clearest with a dependency you never want a test to actually exercise — one that sends email, writes a file, charges a card. Inject it, and the test substitutes a fake that records what it was asked to do instead of doing it:

```console runnable
$ cat > send.ts <<'EOF'
type Mailer = { send: (to: string, body: string) => void }

function notify(mailer: Mailer, user: string): void {
  mailer.send(user, "your report is ready")
}

const sent: string[] = []
const fakeMailer: Mailer = { send: (to, body) => sent.push(`${to}: ${body}`) }

notify(fakeMailer, "ada@example.com")
console.log(sent.length, sent[0])
EOF
```

```console
$ tsx send.ts
1 ada@example.com: your report is ready
```

`notify` depends on the `Mailer` port. The real implementation would open an SMTP connection; the `fakeMailer` here pushes the message into an array, so the test can assert that `notify` asked to send exactly one message, to the right address, with the right body — `sent.length` is `1` and `sent[0]` is the recorded call — without a byte leaving the machine. That recording fake is a **spy**, and swapping real collaborators for spies and stubs is a core testing move; `[[testing]]` covers building them properly, including the matchers that assert on recorded calls.

## No framework required

In some ecosystems "dependency injection" means a container, decorators, and a configuration graph that wires everything at startup. In TypeScript you do not need any of that to get the benefit. A port is an interface, an injected dependency is an argument, and the wiring is the ordinary code that constructs your objects near the program's entry point — the **composition root**. A container can help once a graph gets large, but it is an optimisation, not the mechanism. The mechanism is: depend on an interface, accept it as a parameter, and let the caller decide. Everything in this lesson is plain functions, classes and object literals.

## Mistakes

```mistakes
- **Constructing the dependency inside the unit.** The moment a function calls `new DbClient()` or `Date.now()` itself, it has baked in a choice the caller can no longer change. Accept the collaborator as a parameter instead.
- **Making the port too wide.** Injecting the whole `Date` object, or a full database client interface, when the code uses one method forces every fake to implement surface it never calls. Depend on the narrowest interface that covers what you use.
- **Injecting concretions, not interfaces.** Typing the parameter as the real `SmtpMailer` class instead of a `Mailer` interface re-couples you to the implementation. Depend on the shape, so any implementation — real or fake — fits.
- **Reaching for a DI framework first.** A container is useful for a large wiring graph, not for making code testable. Start with plain parameters and constructor injection; add a container only if the wiring itself becomes the problem.
- **Wiring dependencies deep in the call tree.** Construct the real implementations once, near `main`, and pass them down. Scattering `new` calls through the layers recreates the rigidity injection was meant to remove.
```

## Practice

```task
id: di-inject-clock
title: Inject a clock so a function becomes testable
goal: |
  Work in `~/lab/design/task-di`. Define `type Clock = { now: () => number }`. Write `function ticket(clock: Clock, id: string): string` that returns `id + "@" + clock.now()`. Then call it with a fake clock that always returns `42`.

  Put it in `ticket.ts`. Logging `ticket(fake, "abc")` must print `abc@42`.
setup: |
  mkdir -p /home/learner/lab/design/task-di
hints:
  - 'The clock is a parameter, not something `ticket` constructs — `ticket` must never call `Date.now()` itself.'
  - 'A fake clock is just `{ now: () => 42 }` typed as `Clock`.'
  - 'Build the string with `id + "@" + clock.now()`.'
checks:
  - name: The function reads time from the injected clock
    run: 'cd /home/learner/lab/design/task-di && tsx ticket.ts'
    expect: 'abc@42'
  - name: ticket takes the clock as a parameter
    run: 'cd /home/learner/lab/design/task-di && grep -qE "ticket\s*\(\s*clock\s*:\s*Clock" ticket.ts && echo ok'
    expect: ok
  - name: ticket does not call the real clock itself
    run: 'cd /home/learner/lab/design/task-di && grep -q "Date.now" ticket.ts && echo found || echo clean'
    expect: clean
solution: |
  cd ~/lab/design/task-di
  cat > ticket.ts <<'EOF'
  type Clock = { now: () => number }

  function ticket(clock: Clock, id: string): string {
    return id + "@" + clock.now()
  }

  const fake: Clock = { now: () => 42 }
  console.log(ticket(fake, "abc"))
  EOF
  tsx ticket.ts
```

```task
id: di-spy-mailer
title: Swap a real sender for a recording fake
goal: |
  Work in `~/lab/design/task-spy`. Define `type Mailer = { send: (to: string, body: string) => void }`. Write `function alert(mailer: Mailer, to: string): void` that calls `mailer.send(to, "disk full")`. Then inject a fake mailer that records each call into an array, call `alert` twice (to `"a"` and `"b"`), and log how many messages were recorded.

  Put it in `alert.ts`. The program must print `2`.
setup: |
  mkdir -p /home/learner/lab/design/task-spy
hints:
  - 'The fake records instead of sending: `{ send: (to, body) => log.push(to) }`.'
  - 'Keep an array `const log: string[] = []` and push inside the fake.'
  - 'After two `alert` calls, log `log.length`.'
checks:
  - name: Two alerts are recorded by the fake
    run: 'cd /home/learner/lab/design/task-spy && tsx alert.ts'
    expect: '2'
  - name: alert depends on the Mailer port
    run: 'cd /home/learner/lab/design/task-spy && grep -qE "alert\s*\(\s*mailer\s*:\s*Mailer" alert.ts && echo ok'
    expect: ok
solution: |
  cd ~/lab/design/task-spy
  cat > alert.ts <<'EOF'
  type Mailer = { send: (to: string, body: string) => void }

  function alert(mailer: Mailer, to: string): void {
    mailer.send(to, "disk full")
  }

  const log: string[] = []
  const fake: Mailer = { send: (to, body) => log.push(to) }

  alert(fake, "a")
  alert(fake, "b")
  console.log(log.length)
  EOF
  tsx alert.ts
```
