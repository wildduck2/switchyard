---
id: dependency-injection
title: "Dependency injection"
summary: "Code that builds its own dependencies, such as a call to `Date.now()`, a real mailer or a database client, cannot be tested or swapped without reaching into its insides. So you invert it. You name the dependency as a small interface, the port, and pass an implementation in through a function parameter or a constructor. This lesson injects a clock and a mailer, shows the type checker rejecting a dependency of the wrong shape and swaps a real implementation for a fake with no change to the code under test. In TypeScript, dependency injection is nothing more exotic than passing a well-typed argument."
minutes: 24
objectives:
  - "Explain why self-constructed dependencies make code rigid and untestable"
  - "Define a dependency as a port, a small interface, and inject it by parameter or constructor"
  - "Swap a real implementation for a fake without touching the code that uses it"
  - "Rely on the type checker to reject an injected value of the wrong shape"
  - "See that dependency injection in TypeScript needs no framework or container, because it is a typed argument"
sources:
  - title: "TypeScript Handbook: Classes (parameter properties)"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html#parameter-properties
  - title: "TypeScript Handbook: More on Functions"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html
  - title: "TypeScript Handbook: Object Types"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html
resources:
  - title: "TypeScript Handbook: Classes (member visibility)"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html#member-visibility
    kind: reference
    note: "The rules for `private`, `public` and `readonly` that parameter properties use, so that an injected collaborator can be stored on the instance in one line."
  - title: "MDN: Date.now()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Date/now
    kind: docs
    note: "The real clock that most code reaches for directly. Dependency injection replaces this call with an injected port, so that a test can control time."
---

## The dependency that will not hold still

Some values are easy to depend on, such as a number or a config object. Others reach outside the program, such as the current time, the network, the file system or a database. When a function constructs one of those itself, it welds the awkward thing into place.

```ts
function greet(name: string): string {
  return `hi ${name} at ${Date.now()}`
}
```

`greet` works, but it has a hidden dependency on the real clock. You cannot test what it returns, because `Date.now()` changes every millisecond, and you cannot make it use a different source of time. The dependency is inside the function, and the only way to control it is to control the global clock. Reaching into global state from a distance like that makes tests flaky and code hard to reason about. The problem is worse for a function that constructs a real mailer or opens a real database connection, because now the test sends email or needs a database.

*Dependency injection* is the fix, and the name is grander than the idea. Instead of building the dependency inside, you name its shape and accept it as an argument. The caller decides what to pass.

## Injecting through a parameter

Name the dependency as a small interface, called a *port*, and take it as a parameter.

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

These commands print nothing. Run the file.

```console
$ tsx di.ts
hi ada at 1000
hi linus at 1000
```

`greet` no longer knows where the time comes from. It depends on `Clock`, an interface with a single method, and the caller supplies the implementation. In production, you pass `systemClock`, which wraps the real `Date.now()`. In a test, you pass `fakeClock`, which always returns `1000`, so both lines end in `at 1000` on every run. `greet(fakeClock, "ada")` is now a pure function of its inputs. Nothing inside `greet` changed between the two uses, only the argument did, and that is the entire mechanism.

The port is small on purpose. `Clock` describes only the slice of a clock that `greet` needs, one `now()`, not the entire `Date` API. A narrow port is easy to implement for a test, and it documents exactly which capability the code reaches for. The lesson on interfaces and boundaries, later in this module, applies the same idea to the edges of a whole module.

## The type checker guards the seam

Injection only helps if the thing that you inject fits. Pass the wrong shape, and the compiler stops you before anything runs.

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

The object `{ tick: () => 1 }` is not a `Clock`, because it has a `tick` and no `now`. `tsc` points at line 7, column 9, which is `tick` in the call, and reports TS2353. That error is the excess property check, which applies only to an object literal written straight into the call. Build the same object in a variable first, and pass the variable, and the error becomes `error TS2741: Property 'now' is missing in type '{ tick: () => number; }' but required in type 'Clock'`. Either way, the call does not compile.

The seam between a component and its dependency is a place where wrong wiring could otherwise slip through silently. The type of the port turns that wiring into a checked contract. Anything that has `now(): number` compiles, and anything else does not.

```quiz
id: di-why
question: "What does injecting a `Clock` port, instead of calling `Date.now()` inside `greet`, buy you?"
options:
  - text: "A test can pass a fixed clock, so `greet` becomes a pure function of its arguments, because the caller chooses the source of time"
    correct: true
  - "`greet` runs faster, because the clock is cached"
  - "The dependency no longer needs type-checking, because ports are untyped"
  - "`greet` can run without any clock at all, because the port is optional"
explain: "The point is control at the seam. `greet` depends on the `Clock` interface, not on the global clock, so production passes a real clock and a test passes a fixed one. The behavior of the function is then fully decided by what is passed in."
```

## Injecting through a constructor

For an object that holds a dependency across many calls, inject it once in the constructor and store it. TypeScript *parameter properties* make that a single line. A `private` or `readonly` modifier on a constructor parameter both declares the field and assigns it.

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

`constructor(private clock: Clock)` is the shorthand for a parameter property. It does the same as declaring `private clock: Clock` as a field and writing `this.clock = clock` in the body, collapsed into the parameter list. `Session` depends on the `Clock` interface, the clock is handed in at construction, and every `stamp` call reads it through `this.clock`. Here that is the fixed clock, so both stamps end in `@1000`. A test constructs `new Session(fixedClock)` and gets the same stamps on every run. [[classes]] has the full rules for parameter properties.

Function injection and constructor injection are the same idea at different sizes. You pass the port as an argument for each call, or you hold it on the instance once, for the life of the object. Reach for the function form when a single function needs the dependency, and for the constructor form when an object uses it across several methods.

## Swapping a real collaborator for a fake

The payoff is clearest with a dependency that you never want a test to exercise for real, one that sends email, writes a file or charges a card. Inject it, and the test substitutes a fake that records what it was asked to do instead of doing it.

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

`notify` depends on the `Mailer` port. The real implementation would open an SMTP connection, and `fakeMailer` here pushes the message into an array instead. The output shows `sent.length`, which is `1`, then `sent[0]`, the recorded call. So the test can assert that `notify` asked to send exactly one message, to the right address, with the right body, without a byte leaving the machine.

`push` returns a number, while `send` is typed to return `void`, and the compiler accepts it. A function type that returns `void` accepts a function that returns anything, and callers ignore the result. A recording fake like this one is called a *spy*. Swapping real collaborators for spies and stubs is a core move in testing, and [[testing]] covers building them properly, including the matchers that assert on recorded calls.

## No framework required

In some ecosystems, dependency injection means a container, decorators and a configuration graph that wires everything at startup. In TypeScript, you need none of that to get the benefit. A port is an interface, an injected dependency is an argument, and the wiring is the ordinary code that constructs your objects near the entry point of the program, called the *composition root*. A container can help once a graph gets large, but it is an optimization, not the mechanism. The mechanism is to depend on an interface, accept it as a parameter and let the caller decide. Everything in this lesson is plain functions, classes and object literals.

```mistakes
- **Constructing the dependency inside the unit.** The moment a function calls `new DbClient()` or `Date.now()` itself, it has baked in a choice that the caller can no longer change. Accept the collaborator as a parameter instead.
- **Making the port too wide.** Injecting the whole `Date` object, or the full interface of a database client, when the code uses one method forces every fake to implement methods that it never calls. Depend on the narrowest interface that covers what you use.
- **Injecting a concrete class, not an interface.** Typing the parameter as the real `SmtpMailer` class instead of a `Mailer` interface couples you to the implementation again. Depend on the shape, so that any implementation fits, real or fake.
- **Reaching for a DI framework first.** A container is useful for a large wiring graph, not for making code testable. Start with plain parameters and constructor injection, and add a container only if the wiring itself becomes the problem.
- **Wiring dependencies deep in the call tree.** Construct the real implementations once, near `main`, and pass them down. Scattering `new` calls through the layers brings back the rigidity that injection was meant to remove.
```

## Practice

```task
id: di-inject-clock
title: Inject a clock so a function becomes testable
goal: |
  Work in `~/lab/design/task-di`, in a file named `ticket.ts`. Define `type Clock = { now: () => number }`, and write `function ticket(clock: Clock, id: string): string`, which returns `id + "@" + clock.now()`. Then create a fake clock, `fake`, that always returns `42`, and log `ticket(fake, "abc")`.

  One check runs the file, and must print exactly:

  ```
  abc@42
  ```

  One checks that `ticket` takes the clock as its first parameter, `clock: Clock`, and prints `ok`. The last checks that the file never calls `Date.now`, and prints `clean`.
setup: |
  mkdir -p /home/learner/lab/design/task-di
hints:
  - 'The clock is a parameter, not something that `ticket` constructs, so `ticket` must never call `Date.now()` itself.'
  - 'A fake clock is only `{ now: () => 42 }`, typed as `Clock`.'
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
  Work in `~/lab/design/task-spy`, in a file named `alert.ts`. Define `type Mailer = { send: (to: string, body: string) => void }`, and write `function alert(mailer: Mailer, to: string): void`, which calls `mailer.send(to, "disk full")`. Then inject a fake mailer that records each call into an array, call `alert` twice, to `"a"` and to `"b"`, and log how many messages were recorded.

  One check runs the file, and must print exactly:

  ```
  2
  ```

  The other checks that `alert` takes the `Mailer` as its first parameter, `mailer: Mailer`, and prints `ok`.
setup: |
  mkdir -p /home/learner/lab/design/task-spy
hints:
  - 'The fake records instead of sending, as in `{ send: (to, body) => log.push(to) }`.'
  - 'Keep an array, `const log: string[] = []`, and push to it inside the fake.'
  - 'After the two `alert` calls, log `log.length`.'
  - 'The checks run the file with `tsx`. If you also check it with `tsc`, put `export {}` at the top, because without an import or export, the file is a script, and its `alert` clashes with the `alert` that the DOM library declares, with error TS2394.'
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
