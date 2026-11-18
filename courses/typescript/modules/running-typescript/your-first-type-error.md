---
id: your-first-type-error
title: Your first type error
summary: "A type error is the compiler pointing at a real mismatch before your program runs. This lesson teaches you to read one: the file, line and column, the TSxxxx code that names the category, and the message that says what is wrong. Then you meet the five errors beginners hit most, and fix each one."
minutes: 25
objectives:
  - "Read the parts of a compiler error that matter: location, code, and message"
  - Recognize the five most common beginner type errors by their codes
  - Fix each one and confirm the file type-checks
  - Understand that a type error is caught before the program runs
  - Look up an error code when the message is not enough
sources:
  - title: "TypeScript Handbook: The Basics"
    url: https://www.typescriptlang.org/docs/handbook/2/basic-types.html
  - title: "TypeScript error reference"
    url: https://typescript.tv/errors/
  - title: "tsconfig reference: noEmit"
    url: https://www.typescriptlang.org/tsconfig/#noEmit
resources:
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: docs
    note: "The types behind the errors in this lesson (number, string, object shapes, optional properties). When a message names a type you do not recognize, this is where it is defined."
  - title: "Searchable TypeScript error reference"
    url: https://typescript.tv/errors/#TS2322
    kind: reference
    note: "Looks up a TSxxxx code and explains it with examples. Keep it open while the codes are new. The message and this page together are usually enough to fix an error."
---

## How to read an error

Here is a two-line file with one mistake, and the error the compiler gives for it:

```console runnable
$ mkdir -p ~/lab/running-typescript/errors

$ cd ~/lab/running-typescript/errors

$ cat > age.ts <<'EOF'
let age: number = 30
age = "thirty"
EOF

$ tsc --noEmit age.ts
age.ts(2,1): error TS2322: Type 'string' is not assignable to type 'number'.
```

That line of output has four parts:

- **`age.ts(2,1)`**: the location (file `age.ts`, line 2, column 1). That is where `age = "thirty"` starts.
- **`error`**: the severity. An error fails the type-check. Other tools also report a `warning` severity, which you will meet later.
- **`TS2322`**: the code. Every kind of type error has a stable number. `TS2322` is *this value's type does not fit where you are putting it*, the most common error there is. The code is searchable, which matters when the message alone is cryptic.
- **`Type 'string' is not assignable to type 'number'.`**: the message. You declared `age` a `number`, then tried to put a `string` in it. `"thirty"` is a string, and `age` only holds numbers. Either assign a number (`age = 30`) or, if `age` should hold text, declare it `string` in the first place.

`tsc --noEmit` caught the mistake before the program ran. A type error is a bug found at your desk instead of in production.

```quiz
id: error-anatomy
question: "In `greet.ts(4,8): error TS2345: Argument of type 'string' is not assignable to parameter of type 'number'.`, what is `(4,8)`?"
options:
  - The error code
  - text: The location (line 4, column 8) where the problem is
    correct: true
  - The number of errors found
  - The TypeScript version
explain: "`file(line,column)` is where the compiler found the problem. Here it is line 4, column 8. `TS2345` is the code, and the sentence after it is the message. Reading location first takes you straight to the spot to fix."
```

## The five you will meet first

Most errors a beginner hits are one of these five. Learn each code and the shape of its message, and you will recognize them on sight.

**TS2322: a value does not fit where you put it.** You already saw it when a `string` was assigned to a `number`. It fires on any assignment where the right-hand type is not allowed in the left-hand slot.

**TS2345: an argument does not fit a parameter.** The same mismatch, but at a function call:

```console runnable
$ cat > double.ts <<'EOF'
function double(n: number) {
  return n * 2
}
double("5")
EOF

$ tsc --noEmit double.ts
double.ts(4,8): error TS2345: Argument of type 'string' is not assignable to parameter of type 'number'.
```

`double` wants a `number`, and you passed the string `"5"`. Pass a number (`double(5)`), or, if you have a string in hand, convert it: `double(Number("5"))`.

**TS2339: a property does not exist on the type.** You read a property the object's type does not have:

```console runnable
$ cat > user.ts <<'EOF'
const user = { name: "duck" }
console.log(user.email)
EOF

$ tsc --noEmit user.ts
user.ts(2,18): error TS2339: Property 'email' does not exist on type '{ name: string; }'.
```

The compiler inferred `user` to be `{ name: string }` (a `name` and nothing else), so `user.email` cannot exist. The message prints the type it inferred. Either you meant `user.name`, or `email` belongs on the object and you need to add it.

**TS2554: wrong number of arguments.** You called a function with too few or too many:

```console runnable
$ cat > greet.ts <<'EOF'
function greet(first: string, last: string) {
  return first + " " + last
}
greet("duck")
EOF

$ tsc --noEmit greet.ts
greet.ts(4,1): error TS2554: Expected 2 arguments, but got 1.
```

`greet` has two required parameters, and you passed one. TypeScript checks the count exactly, so either pass the second argument or make the parameter optional (`last?: string`), as the [[functions]] module shows.

**TS18048: a value might be undefined.** You used a value that could be missing without first checking:

```console runnable
$ cat > initial.ts <<'EOF'
function initial(name?: string) {
  return name.charAt(0)
}
EOF

$ tsc --noEmit initial.ts
initial.ts(2,10): error TS18048: 'name' is possibly 'undefined'.
```

The `?` makes `name` optional, so inside the function it is `string | undefined`, and you cannot call `.charAt` on `undefined`. TypeScript is catching the crash ("cannot read properties of undefined") that would otherwise happen at run time. Handle the missing case, with `name?.charAt(0)` or a guard like `if (name) { ... }`. [[narrowing]] covers both.

```quiz
id: error-ts2339
question: "You get `Property 'email' does not exist on type '{ name: string; }'`. What is the compiler telling you?"
options:
  - "The program crashed while reading `email` at run time"
  - text: "The object's type has only a `name` property, so reading `.email` is not allowed"
    correct: true
  - "`email` is a reserved word in TypeScript"
  - The object needs a type annotation before any of its properties can be read
explain: "TS2339 means the property is not part of the value's type. The message prints the type it inferred, `{ name: string }`, which has no `email`. Either the name is a typo, or `email` belongs on the object and needs adding there."
```

## When the message is not enough

Most messages are clear once you have seen them a few times. When one is not, because it involves a long union type or a deeply nested mismatch, search for the code. Searching `TS2345`, or any code, finds the error reference and many worked examples. The code does not change between versions, so it is a better search term than the wording of one message. Keep a reference like `typescript.tv/errors` open while the numbers are still new.

```mistakes
- **Reading the message and skipping the location.** `file(line,column)` takes you straight to the spot. Jump there first. The fix is usually obvious once you are on the right line.
- **Treating a type error as the compiler being fussy.** Every error here is a real runtime bug the compiler caught early: a crash, a wrong value, a missing argument. It is doing the work you would otherwise do in a debugger.
- **Silencing an error with `any` or `// @ts-ignore`.** That hides the message without fixing the mismatch, and the bug ships. Fix the cause. The suppression tools have narrow uses, covered later in [[typing-an-untyped-library]].
- **Ignoring the code.** The TSxxxx number is stable and searchable. When the message is dense, the code is the fastest route to an explanation with examples.
```

## Practice

```task
id: error-fix-it
title: Read an error and fix it
goal: |
  Work in `~/lab/running-typescript/errors`. Create `prices.ts` with exactly this content, which has one type error:

  ```
  function total(quantity: number, price: number) {
    return quantity * price
  }
  const bill = total(3, "4.99")
  console.log(bill)
  ```

  Run `tsc --noEmit prices.ts`, read the error (it will be a `TS2345`), and fix the file so it type-checks cleanly: the price should be the number `4.99`. A clean `tsc --noEmit` prints nothing and exits 0.
setup: |
  mkdir -p /home/learner/lab/running-typescript/errors
hints:
  - 'The error points at the argument `"4.99"`, a string where a `number` is expected.'
  - 'Change the string `"4.99"` to the number `4.99`.'
  - 'Confirm with `tsc --noEmit prices.ts`; silence means it passed.'
checks:
  - name: prices.ts type-checks cleanly
    run: cd /home/learner/lab/running-typescript/errors && tsc --noEmit prices.ts && echo clean
    expect: clean
  - name: The total is computed from a numeric price, not a string
    run: cd /home/learner/lab/running-typescript/errors && node prices.ts
    match: '^14\.97$'
solution: |
  cd ~/lab/running-typescript/errors
  cat > prices.ts <<'EOF'
  function total(quantity: number, price: number) {
    return quantity * price
  }
  const bill = total(3, 4.99)
  console.log(bill)
  EOF
  tsc --noEmit prices.ts && echo clean
  node prices.ts
```

```task
id: error-trigger
title: Trigger an error on purpose
goal: |
  Still in `~/lab/running-typescript/errors`, write `missing.ts` that defines an object with a single property and then reads a different property that the object does not have, so the compiler raises `TS2339` (property does not exist).

  Capture the compiler's output into `report.txt`, and confirm it names `TS2339`.
setup: |
  mkdir -p /home/learner/lab/running-typescript/errors
hints:
  - 'An object like `const cfg = { host: "localhost" }` then reading `cfg.port` triggers it.'
  - 'Redirect both streams: `tsc --noEmit missing.ts > report.txt 2>&1`.'
  - 'The compiler exits non-zero on an error, so add `|| true` if you chain commands.'
checks:
  - name: The captured output names the property-does-not-exist error
    run: cd /home/learner/lab/running-typescript/errors && grep -q 'TS2339' report.txt && echo ok
    expect: ok
solution: |
  cd ~/lab/running-typescript/errors
  cat > missing.ts <<'EOF'
  const cfg = { host: "localhost" }
  console.log(cfg.port)
  EOF
  tsc --noEmit missing.ts > report.txt 2>&1 || true
  cat report.txt
```
