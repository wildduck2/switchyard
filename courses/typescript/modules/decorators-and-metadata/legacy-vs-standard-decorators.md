---
id: legacy-vs-standard-decorators
title: "Legacy versus standard decorators"
summary: "TypeScript has two decorator systems. The standard ones — the Stage-3 ECMAScript decorators, on by default since 5.0 — are what the rest of this module taught: `(value, context)`. The legacy ones — the older experimental design, turned on with `experimentalDecorators` — have a different signature, `(target, propertyKey, descriptor)`, and they add a feature the standard model does not have at all: parameter decorators. The two are not interchangeable, and feeding one a decorator written for the other produces specific errors: `TS1241` and `TS1206` when legacy shapes meet standard mode, `TS1238` the other way. This lesson puts both models side by side, triggers each error on purpose, compiles and runs a legacy decorator under the flag, and gives the rule for which to reach for — standard for new code, legacy when a framework like Angular, NestJS or TypeORM requires it along with `emitDecoratorMetadata`."
minutes: 26
objectives:
  - "Tell the standard `(value, context)` shape from the legacy `(target, key, descriptor)` shape"
  - "Recognise `TS1241`, `TS1206` and `TS1238` as model mismatches"
  - "Turn on legacy decorators with `experimentalDecorators` and compile them"
  - "Explain parameter decorators as a legacy-only feature"
  - "Choose a model: standard for new code, legacy when a framework needs it"
sources:
  - title: "TypeScript tsconfig reference: experimentalDecorators"
    url: https://www.typescriptlang.org/tsconfig/#experimentalDecorators
  - title: "TypeScript 5.0 release notes: Decorators"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-0.html#writing-well-typed-decorators
resources:
  - title: "TypeScript tsconfig reference: emitDecoratorMetadata"
    url: https://www.typescriptlang.org/tsconfig/#emitDecoratorMetadata
    kind: docs
    note: "The legacy-only option that emits runtime type information for decorated members, consumed through `reflect-metadata`. Dependency-injection frameworks rely on it; the standard model has no equivalent."
  - title: "MDN: Reflect"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Reflect
    kind: reference
    note: "Legacy metadata is read through the `Reflect.metadata` API that the `reflect-metadata` polyfill adds. MDN's `Reflect` page is the base object that polyfill extends."
---

## Two models, two signatures

Decorators have existed in TypeScript twice. The **legacy** model — the one shipped for years behind the `experimentalDecorators` flag — follows an older proposal. The **standard** model — the Stage-3 ECMAScript decorators this module has taught — has been the default since TypeScript 5.0 and needs no flag. They look alike at the `@name` site but hand your function completely different arguments:

```text
standard method decorator:   (value, context)              context.kind, context.name, ...
legacy method decorator:     (target, propertyKey, descriptor)   a property descriptor to mutate
```

A standard method decorator receives the method and a rich `context`. A legacy one receives the prototype (`target`), the member name (`propertyKey`), and the property *descriptor*, which it mutates in place. Writing a decorator for the wrong model is not a subtle type mismatch you can ignore — the compiler blocks it, because the runtime would call your function with the wrong number of arguments.

## Legacy shapes in standard mode: TS1241 and TS1206

Here is a legacy-style method decorator — three parameters, descriptor-mutating — in the default (standard) mode:

```console runnable
$ mkdir -p ~/lab/decorators-and-metadata/legacy-vs-standard-decorators

$ cd ~/lab/decorators-and-metadata/legacy-vs-standard-decorators

$ cat > legacymethod.ts <<'EOF'
function log(target: object, propertyKey: string, descriptor: PropertyDescriptor) {
  const original = descriptor.value
  descriptor.value = function (this: unknown, ...args: unknown[]) {
    console.log("call " + propertyKey)
    return original.apply(this, args)
  }
}

class Service {
  @log
  run(n: number) {
    return n * 2
  }
}

console.log(new Service().run(3))
EOF

$ tsc --noEmit legacymethod.ts
legacymethod.ts(10,3): error TS1241: Unable to resolve signature of method decorator when called as an expression.
  The runtime will invoke the decorator with 2 arguments, but the decorator expects 3.
```

`TS1241` is blunt about the cause: standard mode will call the decorator with **2** arguments (`value`, `context`), but this function expects **3**. The decorator is written for the other model. There is a second legacy-only shape the standard model rejects outright — the **parameter decorator**, which marks a constructor or method parameter:

```console runnable
$ cd ~/lab/decorators-and-metadata/legacy-vs-standard-decorators

$ cat > param.ts <<'EOF'
function inject(target: object, key: string | symbol | undefined, index: number) {
  console.log("param " + String(index))
}

class Service {
  run(@inject id: number) {
    return id
  }
}

new Service().run(1)
EOF

$ tsc --noEmit param.ts
param.ts(6,7): error TS1206: Decorators are not valid here.
```

`TS1206` — "Decorators are not valid here" — is the standard model saying it has **no such thing** as a parameter decorator. The standard decorators cover classes, methods, accessors, fields and auto-accessors; decorating a *parameter* exists only in the legacy model. If you need parameter decorators — dependency-injection frameworks lean on them heavily — you must turn on legacy mode.

## Turning on legacy mode

Legacy decorators are opt-in through `experimentalDecorators`. On the command line that is `--experimentalDecorators`; in a `tsconfig.json` it is `"experimentalDecorators": true`. Under the flag, both files above type-check, and the method decorator compiles to runnable JavaScript:

```console runnable
$ cd ~/lab/decorators-and-metadata/legacy-vs-standard-decorators

$ tsc --experimentalDecorators --target es2022 legacymethod.ts

$ node legacymethod.js
call run
6
```

With the flag, `legacymethod.ts` is valid: `tsc` emits `legacymethod.js`, and `node` runs it. Calling `run(3)` prints `call run` (the wrapper the legacy decorator installed by reassigning `descriptor.value`) and then `6` (the doubled result). The legacy model works — it is not deprecated or removed — it is simply the *other* system, and you reach it only by asking for it explicitly.

```quiz
id: lvs-ts1241
question: "A method decorator written as `(target, propertyKey, descriptor)` gives `TS1241` in a default TypeScript 5 project. What does the error mean and how do you resolve it?"
options:
  - text: "It is a legacy decorator in standard mode — the runtime passes 2 arguments but it expects 3; enable `experimentalDecorators`, or rewrite it as `(value, context)`"
    correct: true
  - "The method is private; make it public"
  - "`descriptor` must be typed `any`"
  - "Standard decorators forbid wrapping methods; use a class decorator instead"
explain: "`TS1241` flags a model mismatch: the three-parameter descriptor shape is the legacy design, but the project is using standard decorators, which call with `(value, context)`. Turn on `experimentalDecorators` to use the legacy decorator, or port it to the standard signature."
```

## Standard shapes in legacy mode: TS1238

The mismatch runs both ways. A standard decorator — one that reads `context` — is rejected once you turn `experimentalDecorators` on, because legacy mode calls it with the old argument list:

```console runnable
$ cd ~/lab/decorators-and-metadata/legacy-vs-standard-decorators

$ cat > standard.ts <<'EOF'
function logged<T extends new (...args: any[]) => any>(value: T, context: ClassDecoratorContext): T {
  console.log("decorating " + String(context.name))
  return value
}

@logged
class Point {}

void Point
EOF

$ tsc --experimentalDecorators --noEmit standard.ts
standard.ts(6,1): error TS1238: Unable to resolve signature of class decorator when called as an expression.
  The runtime will invoke the decorator with 1 arguments, but the decorator expects 2.
```

`TS1238` is `TS1241`'s mirror: legacy mode invokes a class decorator with **1** argument (the constructor), but this standard decorator expects **2** (`value`, `context`). So the flag is not a superset switch you can leave on for safety — it changes which model is in force, and code written for the standard model breaks under it. A project picks one model.

```quiz
id: lvs-which-model
question: "You are starting a new TypeScript project with no framework that mandates decorators. Which decorator model should you use?"
options:
  - text: "The standard (Stage-3) decorators — the default, no flag; `(value, context)`"
    correct: true
  - "The legacy decorators, by turning on `experimentalDecorators`"
  - "Neither; decorators cannot be used without a framework"
  - "Both at once, to stay compatible"
explain: "New code should use the standard decorators: they are the ECMAScript direction, on by default, and need no flag. Reach for legacy `experimentalDecorators` only when a framework (Angular, NestJS, TypeORM) requires it — and you cannot have both models on at once."
```

## When legacy is still the answer: frameworks and emitDecoratorMetadata

Plenty of real projects still run legacy decorators, for one reason: major frameworks were built on them and on a companion option, `emitDecoratorMetadata`. With both flags on, the compiler emits runtime *type* information for decorated members — the parameter types of a constructor, say — which a dependency-injection container reads back through the `reflect-metadata` library to decide what to construct. Angular, NestJS and TypeORM all depend on this, and the standard model has no equivalent: it deliberately left design-type metadata out.

So the rule is practical, not ideological:

- **New code, no framework mandate:** use the standard decorators. Default settings, `(value, context)`, the `Symbol.metadata` from the previous lesson when you need metadata.
- **A framework that documents `experimentalDecorators` and `emitDecoratorMetadata`:** turn both on and use the legacy model, the parameter decorators, and `reflect-metadata` as that framework expects.

Migrating an existing codebase from legacy to standard is real work — the signatures differ, parameter decorators have no direct replacement, and `emitDecoratorMetadata` has no standard counterpart — so it is done deliberately, framework support permitting, not casually. Knowing which model a file is in starts with one question: is `experimentalDecorators` on? That single flag decides which signature your decorators must have, and which of these errors you will see if you get it wrong. See [[tsconfig-in-depth]] for where that flag lives and how a project's options fit together.

```mistakes
- **Leaving `experimentalDecorators` on "to be safe".** It is not additive. It switches the model, and standard decorators break under it with `TS1238`. Pick one model per project.
- **Expecting parameter decorators in standard mode.** They are legacy-only; standard mode answers `TS1206`. A DI framework that needs them needs the flag.
- **Assuming `emitDecoratorMetadata` works with standard decorators.** It is a legacy companion read via `reflect-metadata`. The standard model has no design-type metadata; use `Symbol.metadata` for your own notes instead.
- **Reading an error code as a bug in your decorator.** `TS1241`, `TS1238` and `TS1206` are model mismatches, not logic errors. The fix is choosing the right model, not rewriting the body.
```

## Practice

```task
id: lvs-legacy-run
title: Compile and run a legacy decorator under the flag
goal: |
  Work in `~/lab/decorators-and-metadata/legacy-vs-standard-decorators`.
  Write `audit.ts` with a legacy-style method decorator `audit` using the
  three-parameter shape `(target, propertyKey, descriptor)` that wraps the
  method so each call prints `audit ` followed by `propertyKey` before
  running the original. Apply it to a `save(): number` method on a class
  `Store` that returns `42`. Construct a `new Store()`, call `save()`, and
  print the result.

  Compile it with `tsc --experimentalDecorators --target es2022 audit.ts`
  and run the emitted `audit.js` with `node`. The output must be exactly:

  ```
  audit save
  42
  ```
setup: |
  mkdir -p /home/learner/lab/decorators-and-metadata/legacy-vs-standard-decorators
hints:
  - 'Legacy shape: `function audit(target: object, propertyKey: string, descriptor: PropertyDescriptor) { ... }`.'
  - 'Inside, save `const original = descriptor.value`, then set `descriptor.value` to a wrapper that logs `"audit " + propertyKey` and returns `original.apply(this, args)`.'
  - 'This decorator needs the flag: `tsc --experimentalDecorators --target es2022 audit.ts`, then `node audit.js`.'
checks:
  - name: It uses the legacy three-parameter shape
    run: cd /home/learner/lab/decorators-and-metadata/legacy-vs-standard-decorators && grep -qE 'PropertyDescriptor' audit.ts && echo ok
    expect: ok
  - name: It compiles under experimentalDecorators and runs
    run: cd /home/learner/lab/decorators-and-metadata/legacy-vs-standard-decorators && tsc --experimentalDecorators --target es2022 audit.ts && node audit.js
    expect: |
      audit save
      42
  - name: Without the flag it is rejected as a model mismatch
    run: cd /home/learner/lab/decorators-and-metadata/legacy-vs-standard-decorators && tsc --noEmit audit.ts 2>&1 | grep -qE 'TS1241' && echo mismatch
    expect: mismatch
solution: |
  cd ~/lab/decorators-and-metadata/legacy-vs-standard-decorators
  cat > audit.ts <<'EOF'
  function audit(target: object, propertyKey: string, descriptor: PropertyDescriptor) {
    const original = descriptor.value
    descriptor.value = function (this: unknown, ...args: unknown[]) {
      console.log("audit " + propertyKey)
      return original.apply(this, args)
    }
  }

  class Store {
    @audit
    save(): number {
      return 42
    }
  }

  const s = new Store()
  console.log(s.save())
  EOF
  tsc --experimentalDecorators --target es2022 audit.ts
  node audit.js
```
