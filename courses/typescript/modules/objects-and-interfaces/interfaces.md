---
id: interfaces
title: Interfaces
summary: "An `interface` gives an object shape a name, so you write the shape once and refer to it everywhere instead of repeating the braces. This lesson declares an interface and uses it as a type. It extends one interface from another to build a larger shape from a smaller one, and implements an interface on a class so the compiler checks that the class has everything the interface promises."
minutes: 20
objectives:
  - "Declare an `interface` and use it as a type"
  - "Build a larger shape by extending one interface from another"
  - "Make a class satisfy an interface with `implements`"
  - "Explain that an interface is erased and adds no runtime code"
  - "Read the TS2420 error when a class is missing a member"
sources:
  - title: "TypeScript Handbook: Interfaces"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#interfaces
  - title: "TypeScript Handbook: Extending types"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html#extending-types
  - title: "TypeScript Handbook: implements clauses"
    url: https://www.typescriptlang.org/docs/handbook/2/classes.html#implements-clauses
resources:
  - title: "TypeScript Handbook: Object Types"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html
    kind: docs
    note: "The full chapter on object types, interfaces among them. Read it once you want the whole picture: extending, readonly, index signatures and generics in one place."
  - title: "TypeScript Handbook: aliases versus interfaces"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#differences-between-type-aliases-and-interfaces
    kind: reference
    note: "The short official comparison of `interface` and `type`, and a preview of [[type-aliases-vs-interfaces]], which treats the choice in full."
---

## Naming a shape

The previous lesson wrote object shapes inline. That works, but repeating `{ x: number; y: number }` everywhere is noise, and a change means editing every copy. An `interface` names the shape once:

```console runnable
$ mkdir -p ~/lab/objects-and-interfaces/interfaces

$ cd ~/lab/objects-and-interfaces/interfaces

$ cat > iface.ts <<'EOF'
interface Point { x: number; y: number }
const p: Point = { x: 1, y: 2 }
console.log(p.x, p.y)
EOF

$ node iface.ts
1 2
```

`interface Point { ... }` declares a type named `Point`. From then on `Point` means that shape, and `const p: Point` is shorter and clearer than spelling the braces out. Like every type, the interface is erased when the code is compiled. `node` strips it before running the file, which is why the file runs at all. An interface adds no runtime code. It only describes a shape.

## Extending an interface

One interface can build on another with `extends`, inheriting all its members and adding more. This is how you grow a small shape into a bigger one without repeating the shared part:

```console runnable
$ cat > extend.ts <<'EOF'
interface Point { x: number; y: number }
interface Point3D extends Point { z: number }
const p: Point3D = { x: 1, y: 2, z: 3 }
console.log(p.x, p.y, p.z)
EOF

$ node extend.ts
1 2 3
```

`Point3D extends Point` means a `Point3D` has `x`, `y` and `z`. You did not re-list `x` and `y`, because they came from `Point`. An interface can extend several at once, as in `extends A, B`, and gathers every member. Extending keeps related shapes in sync: change `Point` and every interface built on it follows.

```quiz
id: if-extends
question: "`interface Point3D extends Point { z: number }`, what members does a `Point3D` have?"
options:
  - text: "`x`, `y` and `z`, because the members of `Point` come along with `z`"
    correct: true
  - "Only `z`, because the base members stay on `Point`"
  - "Only `x` and `y`, because the base interface's members take priority"
  - "None until you list them again, because extending only links the two names"
explain: "`extends` inherits every member of the base interface, so `Point3D` has `x` and `y` from `Point` and adds `z`. You never repeat the inherited members."
```

## Implementing an interface on a class

An interface is also a contract a class can promise to meet. Write `implements` and the compiler checks the class has every member the interface requires:

```console runnable
$ cat > impl.ts <<'EOF'
interface Named { name: string }
class User implements Named {
  name = "Ada"
}
console.log(new User().name)
EOF

$ node impl.ts
Ada
```

`class User implements Named` tells the compiler to verify that `User` has a `string` member `name`. It does, so this compiles. Remove the field and the compiler points at the class:

```console runnable
$ cat > broken.ts <<'EOF'
interface Named { name: string }
class User implements Named {}
EOF

$ tsc --noEmit broken.ts
broken.ts(2,7): error TS2420: Class 'User' incorrectly implements interface 'Named'.
  Property 'name' is missing in type 'User' but required in type 'Named'.
```

`TS2420` names the class, the interface and the missing member. `implements` is only a check. It adds nothing to the class and, like the interface, is erased at runtime, which is why `node` ran `impl.ts` with no trace of `Named`. [[classes]] goes deeper into `implements`.

```mistakes
- **Expecting an interface at runtime.** An interface is erased. You cannot `console.log` it, check `instanceof` against it or read it with reflection. It exists only for the compiler.
- **Re-listing inherited members.** With `extends`, the base members are already included. Repeating them adds noise, and the copies can drift apart.
- **Thinking `implements` changes the class.** It only checks the class against the interface. It copies no members in and emits no code, so you still write every member yourself.
- **Using a type alias for an object shape out of habit.** Both work. The handbook suggests an interface until you need something only a type alias can do, and [[type-aliases-vs-interfaces]] compares the two.
```

## Practice

```task
id: if-declare
title: Declare and extend an interface
goal: |
  Work in `~/lab/objects-and-interfaces/interfaces`. Write `shapes.ts` that declares `interface Animal { name: string }`, then `interface Dog extends Animal { breed: string }`. Make a `const d: Dog` with a name and a breed, and print them on one line separated by a space.

  For `{ name: "Rex", breed: "corgi" }` the output is:

  ```
  Rex corgi
  ```
setup: |
  mkdir -p /home/learner/lab/objects-and-interfaces/interfaces
hints:
  - '`interface Dog extends Animal { breed: string }` inherits `name`.'
  - 'A `Dog` value needs both `name` and `breed`.'
  - 'Print with `console.log(d.name, d.breed)`.'
checks:
  - name: The extended interface carries both members
    run: cd /home/learner/lab/objects-and-interfaces/interfaces && node shapes.ts
    expect: 'Rex corgi'
solution: |
  cd ~/lab/objects-and-interfaces/interfaces
  cat > shapes.ts <<'EOF'
  interface Animal { name: string }
  interface Dog extends Animal { breed: string }
  const d: Dog = { name: "Rex", breed: "corgi" }
  console.log(d.name, d.breed)
  EOF
  node shapes.ts
```

```task
id: if-implements
title: Implement an interface on a class
goal: |
  Still in `~/lab/objects-and-interfaces/interfaces`, write `greeter.ts` with `interface Greeter { greet(): string }` and a `class Hello implements Greeter` whose `greet()` returns `"hello"`. Construct one and print the result of `greet()`:

  ```
  hello
  ```
setup: |
  mkdir -p /home/learner/lab/objects-and-interfaces/interfaces
hints:
  - 'The class must have a `greet()` method returning a string.'
  - '`class Hello implements Greeter { greet() { return "hello" } }`.'
  - 'Print `new Hello().greet()`.'
checks:
  - name: The class satisfies the interface and runs
    run: cd /home/learner/lab/objects-and-interfaces/interfaces && node greeter.ts
    expect: 'hello'
solution: |
  cd ~/lab/objects-and-interfaces/interfaces
  cat > greeter.ts <<'EOF'
  interface Greeter { greet(): string }
  class Hello implements Greeter {
    greet() {
      return "hello"
    }
  }
  console.log(new Hello().greet())
  EOF
  node greeter.ts
```
