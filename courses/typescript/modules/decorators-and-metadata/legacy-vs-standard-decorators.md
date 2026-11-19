---
id: legacy-vs-standard-decorators
title: "Legacy versus standard decorators"
summary: "TypeScript has two decorator systems. The standard ones, the Stage 3 ECMAScript decorators that are on by default since 5.0, are what the rest of this module taught, with the `(value, context)` shape. The legacy ones, the older experimental design turned on with `experimentalDecorators`, have a different signature, `(target, propertyKey, descriptor)`. They also have a feature that the standard model does not have at all, which is parameter decorators. The two are not interchangeable, and giving one model a decorator written for the other produces specific errors. Legacy shapes in standard mode give `TS1241` and `TS1206`, and the other way round gives `TS1238`. This lesson puts both models side by side, causes each error on purpose, compiles and runs a legacy decorator under the flag and gives the rule for choosing. Use standard decorators for new code, and legacy ones when a framework such as NestJS or TypeORM requires them along with `emitDecoratorMetadata`."
minutes: 26
objectives:
  - "Tell the standard `(value, context)` shape from the legacy `(target, key, descriptor)` shape"
  - "Recognize `TS1241`, `TS1206` and `TS1238` as model mismatches"
  - "Turn on legacy decorators with `experimentalDecorators` and compile them"
  - "Explain why parameter decorators exist only in the legacy model"
  - "Choose standard decorators for new code and legacy ones when a framework needs them"
sources:
  - title: "TSConfig Reference: experimentalDecorators"
    url: https://www.typescriptlang.org/tsconfig/#experimentalDecorators
  - title: "TypeScript 5.0 release notes: Decorators"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-0.html#writing-well-typed-decorators
resources:
  - title: "TSConfig Reference: emitDecoratorMetadata"
    url: https://www.typescriptlang.org/tsconfig/#emitDecoratorMetadata
    kind: docs
    note: "The legacy option that emits runtime type information for decorated members, which code reads through `reflect-metadata`. Dependency injection frameworks rely on it, and the standard model has no equivalent."
  - title: "MDN: Reflect"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Reflect
    kind: reference
    note: "Legacy metadata is read through the `Reflect.getMetadata` family of functions that the `reflect-metadata` polyfill adds. This page describes the built-in `Reflect` object that the polyfill extends."
---

## Two models, two signatures

Decorators have existed in TypeScript twice. The legacy model, which shipped for years behind the `experimentalDecorators` flag, follows an older proposal. The standard model, the Stage 3 ECMAScript decorators that this module has taught, has been the default since TypeScript 5.0 and needs no flag. The two look alike where you write `@name`, but they hand your function completely different arguments:

```text
standard method decorator:   (value, context)                    context.kind, context.name, ...
legacy method decorator:     (target, propertyKey, descriptor)   a property descriptor to change
```

A standard method decorator receives the method and a `context` with many fields. A legacy one receives the prototype as `target`, the member name as `propertyKey` and the property *descriptor*, an object that holds the method and its settings, which the decorator changes in place. A decorator written for the wrong model is not a small type mismatch that you can ignore. The compiler blocks it, because the runtime would call your function with the wrong number of arguments.

## Legacy shapes in standard mode: TS1241 and TS1206

Here is a legacy method decorator, with three parameters and a descriptor that it changes, in the default standard mode:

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

The error points at `(10,3)`, line 10, column 3, which is the `@log` line. `TS1241` names the cause plainly. Standard mode will call the decorator with 2 arguments, `value` and `context`, but this function expects 3. The decorator is written for the other model. The standard model also rejects a second legacy shape outright. That is the *parameter decorator*, which marks a parameter of a constructor or method:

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

The error points at `(6,7)`, the `@` of `@inject` inside the parameter list. `TS1206: Decorators are not valid here.` is the standard model saying that it has no parameter decorators. The standard decorators cover classes, methods, getters, setters, fields and auto-accessors, and decorating a parameter exists only in the legacy model. If you need parameter decorators, which dependency injection frameworks use heavily, you must turn on legacy mode.

## Turning on legacy mode

You opt in to legacy decorators with `experimentalDecorators`. On the command line, that is `--experimentalDecorators`, and in a `tsconfig.json` it is `"experimentalDecorators": true`. Under the flag, both files above type-check, and the method decorator compiles to runnable JavaScript:

```console runnable
$ cd ~/lab/decorators-and-metadata/legacy-vs-standard-decorators

$ tsc --experimentalDecorators --target es2022 legacymethod.ts

$ node legacymethod.js
call run
6
```

With the flag, `legacymethod.ts` is valid. `tsc` prints nothing and writes `legacymethod.js`, and `node` runs it. Calling `run(3)` prints `call run`, from the wrapper that the legacy decorator installed by reassigning `descriptor.value`, and then `6`, the doubled result. The legacy model works. It is not deprecated or removed. It is the other system, and you get it only by asking for it.

```quiz
id: lvs-ts1241
question: "A method decorator written as `(target, propertyKey, descriptor)` gives `TS1241` in a default TypeScript 5 project. What does the error mean and how do you resolve it?"
options:
  - text: "It is a legacy decorator in standard mode, because the runtime passes 2 arguments and it expects 3, so turn on `experimentalDecorators` or rewrite it as `(value, context)`"
    correct: true
  - "The method is private, because decorators only see public methods, so make it public"
  - "`descriptor` has the wrong type, because the runtime passes `any`, so type it as `any`"
  - "Standard decorators cannot wrap methods, because only classes can be replaced, so use a class decorator"
explain: "`TS1241` reports a model mismatch. The three-parameter descriptor shape is the legacy design, but the project uses standard decorators, which are called with `(value, context)`. Turn on `experimentalDecorators` to use the legacy decorator, or port it to the standard signature."
```

## Standard shapes in legacy mode: TS1238

The mismatch runs both ways. A standard decorator, one that reads `context`, is rejected once you turn on `experimentalDecorators`, because legacy mode calls it with the old argument list:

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

`TS1238` is the mirror of `TS1241`. Legacy mode calls a class decorator with 1 argument, the constructor, but this standard decorator expects 2, `value` and `context`. So the flag does not add to the standard model, and you cannot leave it on to be safe. It changes which model is in force, and code written for the standard model breaks under it. A project picks one model.

```quiz
id: lvs-which-model
question: "You are starting a new TypeScript project with no framework that mandates decorators. Which decorator model should you use?"
options:
  - text: "The standard decorators with `(value, context)`, because they are the default and need no flag"
    correct: true
  - "The legacy decorators, because `experimentalDecorators` turns on more features"
  - "Neither, because decorators only work inside a framework"
  - "Both at once, because that keeps the code compatible with every library"
explain: "New code should use the standard decorators. They are where ECMAScript is going, they are on by default and they need no flag. Turn on the legacy `experimentalDecorators` only when a framework such as NestJS or TypeORM requires it. You cannot have both models on at once."
```

## When legacy is still the answer: frameworks and emitDecoratorMetadata

Plenty of real projects still run legacy decorators, for one reason. Major frameworks were built on them and on a companion option, `emitDecoratorMetadata`. With both flags on, the compiler emits runtime type information for decorated members, such as the parameter types of a constructor. A dependency injection container reads that back through the `reflect-metadata` library to decide what to construct. NestJS and TypeORM both document the two flags as required. The standard model has no equivalent, because it left this type metadata out on purpose.

So the rule is practical:

- **New code with no framework requirement:** use the standard decorators, with default settings, `(value, context)` and the `Symbol.metadata` from the previous lesson when you need metadata.
- **A framework that documents `experimentalDecorators` and `emitDecoratorMetadata`:** turn both on, and use the legacy model, parameter decorators and `reflect-metadata` as that framework expects.

Moving an existing codebase from legacy to standard decorators is real work. The signatures differ, parameter decorators have no direct replacement and `emitDecoratorMetadata` has no standard counterpart. So it is done on purpose, when the framework supports it. To know which model a file is in, ask one question: is `experimentalDecorators` on? That single flag decides which signature your decorators must have, and which of these errors you see if you get it wrong. [[tsconfig-in-depth]] covers where that flag lives and how the options of a project fit together.

```mistakes
- **Leaving `experimentalDecorators` on to be safe.** It does not add features. It switches the model, and standard decorators break under it with `TS1238`. Pick one model for each project.
- **Expecting parameter decorators in standard mode.** They exist only in the legacy model, and standard mode answers with `TS1206`. A dependency injection framework that needs them needs the flag.
- **Assuming that `emitDecoratorMetadata` works with standard decorators.** It belongs to the legacy model, and code reads its output through `reflect-metadata`. The standard model has no emitted type metadata, so use `Symbol.metadata` for your own notes instead.
- **Reading one of these error codes as a bug in your decorator.** `TS1241`, `TS1238` and `TS1206` are model mismatches, not logic errors. The fix is to choose the right model, not to rewrite the body.
```

## Practice

```task
id: lvs-legacy-run
title: Compile and run a legacy decorator under the flag
goal: |
  Work in `~/lab/decorators-and-metadata/legacy-vs-standard-decorators`.
  Write `audit.ts` with a legacy method decorator `audit` that uses the
  three-parameter shape `(target, propertyKey, descriptor)`. It wraps the
  method, so that each call prints `audit ` followed by `propertyKey`
  before it runs the original. Apply it to a `save(): number` method on a
  class `Store` that returns `42`. Construct a `new Store()`, call
  `save()` and print the result.

  One check looks for `PropertyDescriptor` in `audit.ts`. Another runs
  `tsc --noEmit audit.ts` without the flag and expects `TS1241`. The last
  compiles the file with
  `tsc --experimentalDecorators --target es2022 audit.ts` and runs the
  emitted `audit.js` with `node`, and its output must be exactly:

  ```
  audit save
  42
  ```
setup: |
  mkdir -p /home/learner/lab/decorators-and-metadata/legacy-vs-standard-decorators
hints:
  - 'The legacy shape is `function audit(target: object, propertyKey: string, descriptor: PropertyDescriptor) { ... }`.'
  - 'Inside it, save `const original = descriptor.value`, and then set `descriptor.value` to a wrapper that logs `"audit " + propertyKey` and returns `original.apply(this, args)`.'
  - 'This decorator needs the flag, so run `tsc --experimentalDecorators --target es2022 audit.ts` and then `node audit.js`.'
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
