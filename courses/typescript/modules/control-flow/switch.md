---
id: switch
title: switch
summary: "A `switch` compares one value against a list of `case` labels and runs the matching branch. Its best-known quirk is fall-through. Without a `break` or a `return`, execution continues from one case into the next. That is a bug when it happens by accident and a tool when you want several labels to share one body. This lesson writes a `switch`, groups cases on purpose, shows the bug a missing `break` causes, and shows that a `switch` narrows a union the way an `if` does."
minutes: 20
objectives:
  - "Match a value against `case` labels with `switch`"
  - "End a case with `break` or `return`, and know what fall-through does"
  - "Group several labels under one body on purpose"
  - "Use `default` for the unmatched case, and see a `switch` narrow a union"
sources:
  - title: "MDN: switch"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/switch
  - title: "TypeScript Handbook: Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
  - title: "MDN: break"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/break
resources:
  - title: "MDN: switch (breaking and fall-through)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/switch#breaking_and_fall-through
    kind: docs
    note: "The rules for how execution leaves a case or carries on into the next one, which is where the fall-through bug comes from."
  - title: "TypeScript Handbook: Discriminated unions"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#discriminated-unions
    kind: reference
    note: "Why a `switch` on a tag field is the usual way to handle a union. The last lesson of this module builds on it."
---

## Matching with switch

A `switch` takes a value and compares it, with strict equality (`===`), against each `case` label in turn. The matching case's statements run until a `break` or `return` stops them. Group labels by stacking them with no body between, and catch everything else with `default`:

```console runnable
$ mkdir -p ~/lab/control-flow/switch

$ cd ~/lab/control-flow/switch

$ cat > daykind.ts <<'EOF'
function kind(day: string): string {
  switch (day) {
    case "Sat":
    case "Sun":
      return "weekend"
    default:
      return "weekday"
  }
}
console.log(kind("Sat"))
console.log(kind("Sun"))
console.log(kind("Mon"))
EOF

$ node daykind.ts
weekend
weekend
weekday
```

`"Sat"` matches the empty `case "Sat":`, and with no `break` or `return` there it *falls through* into `case "Sun":`, whose body returns `"weekend"`. `"Sun"` matches `case "Sun":` directly and returns `"weekend"` too. `"Mon"` matches no label and takes `default`. Stacking `case "Sat":` directly above `case "Sun":` with no body between them is deliberate fall-through. It says that these labels share one outcome.

## The fall-through trap

Fall-through is useful when you mean it and a bug when you do not. Forget a `break` between two cases that each have a body, and the first case spills into the second:

```console runnable
$ cat > fallbug.ts <<'EOF'
function size(n: number): string {
  let label = ""
  switch (n) {
    case 1:
      label = "one"
    case 2:
      label = "two"
      break
    default:
      label = "many"
  }
  return label
}
console.log(size(1))
console.log(size(2))
console.log(size(9))
EOF

$ node fallbug.ts
two
two
many
```

`size(1)` matches `case 1` and sets `label` to `"one"`. With no `break`, it then falls into `case 2`, which overwrites `label` with `"two"` and breaks. So `size(1)` is `"two"`, which is almost certainly not what the author wanted. `size(2)` matches `case 2` straight away and is `"two"`. `size(9)` takes `default`. The fix is a `break` or `return` at the end of every case that has its own body. The compiler can catch this bug too. Turn on `noFallthroughCasesInSwitch`, which `strict` does not include, and a case that falls into the next is reported as `TS7029`.

```quiz
id: cf-sw-fallthrough
question: "A `case` has statements but no `break` or `return` at its end. What happens after its statements run?"
options:
  - text: "Execution continues into the next case's statements"
    correct: true
  - "The `switch` ends after the last statement of the case"
  - "Execution jumps to the `default` case"
  - "The program stops with an error at runtime"
explain: "Without `break` or `return`, control continues into the following case and runs its body too. That is fall-through. It is deliberate when cases are stacked with no body between them, and usually a bug when a case has its own body."
```

## switch narrows, too

Like an `if`, a `switch` narrows the value inside each case. When you switch on a string, the compiler knows that inside `case "Sat":` the value is the literal type `"Sat"`. This matters most when you switch on the tag of a discriminated union. The last lesson of this module covers that pattern, including a `default` case that makes the compiler check you handled every variant. For now, use a `switch` when you compare one value against a handful of constants, because it reads more clearly than a chain of `else if`.

```quiz
id: cf-sw-group
question: "How do you make two `case` labels run the same body?"
options:
  - text: "Stack the labels with no statements between them, then one shared body"
    correct: true
  - "Separate them with a comma, as in `case \"Sat\", \"Sun\"`"
  - "Put `||` between them, as in `case \"Sat\" || \"Sun\"`"
  - "You cannot; each case needs its own body"
explain: "Deliberate fall-through groups labels: write `case \"Sat\":` directly above `case \"Sun\":` with the body under the second. There is no comma or `||` syntax for case labels."
```

```mistakes
- **Forgetting `break`.** A case with a body and no `break` or `return` falls into the next one. End every such case on purpose.
- **Expecting loose matching.** `case` uses `===`. `case 1:` does not match the string `"1"`.
- **Declaring a `const` in a bare case.** The cases of a `switch` share one block, so a `let` or `const` in one case is in scope in the others, and declaring the same name in two cases is `TS2451`. Wrap the case body in `{ }` to give it its own block.
- **Leaving out `default`.** Without it, an unmatched value runs nothing. Add a `default`, or, for a union, use the exhaustiveness check from the last lesson.
```

## Practice

```task
id: cf-sw-kind
title: Weekend or weekday
goal: |
  Work in `~/lab/control-flow/switch`. Write `kind.ts` with a function `kind(day: string)` that returns `"weekend"` for `"Sat"` or `"Sun"` and `"weekday"` for anything else, using a `switch` with grouped cases and a `default`. Print `kind("Sun")` then `kind("Wed")`:

  ```
  weekend
  weekday
  ```
setup: |
  mkdir -p /home/learner/lab/control-flow/switch
hints:
  - 'Stack `case "Sat":` directly above `case "Sun":` with the shared body under the second.'
  - 'Return `"weekend"` from the grouped case and `"weekday"` from `default`.'
  - 'A `return` ends the case, so you need no `break`.'
checks:
  - name: Weekend and weekday are matched
    run: cd /home/learner/lab/control-flow/switch && node kind.ts
    expect: |
      weekend
      weekday
  - name: It uses a switch
    run: cd /home/learner/lab/control-flow/switch && grep -q 'switch' kind.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/control-flow/switch
  cat > kind.ts <<'EOF'
  function kind(day: string): string {
    switch (day) {
      case "Sat":
      case "Sun":
        return "weekend"
      default:
        return "weekday"
    }
  }
  console.log(kind("Sun"))
  console.log(kind("Wed"))
  EOF
  node kind.ts
```
