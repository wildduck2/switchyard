---
id: switch
title: switch
summary: "A `switch` compares one value against a list of `case` labels and runs the matching branch. Its defining quirk is fall-through: without a `break` (or a `return`), execution slides from one case into the next — a trap when it is an accident, and a tool when it is deliberate, for grouping several labels under one body. This lesson writes a `switch`, groups cases on purpose, shows the bug a missing `break` causes, and notes that `switch` narrows a union just as `if` does."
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
  - title: "MDN: switch — breaking and fall-through"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/switch#breaking_and_fall-through
    kind: docs
    note: "The precise rules for how execution leaves a case, or does not. Read this once and the fall-through bug stops surprising you."
  - title: "TypeScript Handbook: Discriminated unions"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#discriminated-unions
    kind: reference
    note: "Why a `switch` on a tag field is the idiomatic way to handle a union. The pattern that pays off in the last lesson of this module."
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

Read what happened. `"Sat"` matches the empty `case "Sat":`, and with no `break` or `return` there it **falls through** into `case "Sun":`, whose body returns `"weekend"`. `"Sun"` matches `case "Sun":` directly and returns `"weekend"` too. `"Mon"` matches no label and takes `default`. Stacking `case "Sat":` directly above `case "Sun":` with no body between is *deliberate* fall-through: it is how you say "these labels share one outcome."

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

`size(1)` matches `case 1`, sets `label` to `"one"` — and then, with no `break`, falls into `case 2`, which overwrites `label` with `"two"` and finally breaks. So `size(1)` is `"two"`, almost certainly not what the author wanted. `size(2)` matches `case 2` straight away and is `"two"`. `size(9)` takes `default`. The fix is a `break` (or `return`) at the end of every case that has its own body. Because this trap is so easy to hit, many teams lint against unintended fall-through.

```quiz
id: cf-sw-fallthrough
question: "A `case` has statements but no `break` or `return` at its end. What happens after its statements run?"
options:
  - text: "Execution falls through into the next case's statements"
    correct: true
  - "The `switch` ends"
  - "It jumps to `default`"
  - "A compile error"
explain: "Without `break` or `return`, control slides into the following case and runs its body too. That is fall-through — deliberate when cases are stacked with no body, a bug when a case has its own body."
```

## switch narrows, too

Like an `if`, a `switch` narrows the value inside each case. Switching on a string, the compiler knows that inside `case "Sat":` the value is exactly `"Sat"`. This matters most when you switch on the tag of a discriminated union — a pattern so central it gets its own lesson at the end of this module, where a `default` case can make the compiler *prove* you handled every variant. For now, reach for `switch` whenever you are comparing one value against a handful of constants: it reads more clearly than a ladder of `else if`.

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
- **Forgetting `break`.** A case with a body and no `break`/`return` falls into the next one. End every such case deliberately.
- **Expecting loose matching.** `case` uses `===`. `case 1:` does not match the string `"1"`.
- **Declaring a `const` in a bare case.** A `let`/`const` in one case leaks into sibling cases' scope; wrap the case body in `{ }` to give it its own block.
- **Leaving out `default`.** Without it, an unmatched value runs nothing. Add a `default`, or — for a union — use the exhaustiveness check from the last lesson.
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
