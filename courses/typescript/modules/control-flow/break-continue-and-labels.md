---
id: break-continue-and-labels
title: break, continue and labels
summary: "Two statements steer a loop from inside it: `break` leaves the loop entirely, and `continue` skips to the next pass. Both act on the nearest enclosing loop by default — which is a problem when you are two loops deep and want to escape the outer one. A label fixes that: name a loop, and `break outer` or `continue outer` targets it by name. This lesson uses all three, including the nested-loop escape that labels exist for."
minutes: 15
objectives:
  - "Leave a loop immediately with `break`"
  - "Skip to the next pass with `continue`"
  - "Name a loop with a label"
  - "Break or continue an outer loop from inside a nested one with a labeled statement"
sources:
  - title: "MDN: break"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/break
  - title: "MDN: continue"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/continue
  - title: "MDN: label"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/label
resources:
  - title: "MDN: Loops and iteration"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Loops_and_iteration
    kind: docs
    note: "The guide that puts `break`, `continue` and labels in the context of every loop form. A good second read once the mechanics here are clear."
  - title: "MDN: label — using a labeled continue"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/label#using_a_labeled_continue_statement
    kind: reference
    note: "The exact semantics of `continue label`, which skips to the next pass of the named outer loop rather than leaving it. The subtler of the two labeled jumps."
---

## break leaves, continue skips

`break` ends the loop right away; nothing after it in the body runs, and the loop does not continue. `continue` is gentler: it abandons the current pass and jumps to the next one. Use them together and you can carve a loop's behaviour precisely:

```console runnable
$ mkdir -p ~/lab/control-flow/jumps

$ cd ~/lab/control-flow/jumps

$ cat > bc.ts <<'EOF'
for (let i = 1; i <= 5; i++) {
  if (i === 2) continue
  if (i === 4) break
  console.log(i)
}
EOF

$ node bc.ts
1
3
```

Walk the passes: `i = 1` prints `1`. `i = 2` hits `continue`, so the `console.log` is skipped and the loop moves on. `i = 3` prints `3`. `i = 4` hits `break`, so the loop ends — `4` never prints and `5` is never reached. That is why the output is just `1` and `3`. `continue` skipped one pass; `break` ended the loop.

## Labels reach an outer loop

By default `break` and `continue` act on the **nearest** loop. Nest two loops and a plain `break` in the inner one escapes only the inner loop — the outer keeps going. When you need to break all the way out, give the outer loop a **label** (a name followed by a colon) and break that label by name:

```console runnable
$ cat > labels.ts <<'EOF'
outer: for (let i = 0; i < 3; i++) {
  for (let j = 0; j < 3; j++) {
    if (i + j === 2) {
      console.log("stop at " + i + "," + j)
      break outer
    }
    console.log(i + "," + j)
  }
}
EOF

$ node labels.ts
0,0
0,1
stop at 0,2
```

The label `outer:` names the outer `for`. The inner loop prints `i,j` pairs until `i + j` reaches `2`, which first happens at `i = 0, j = 2`: it prints `stop at 0,2` and runs `break outer`, which leaves *both* loops at once. A plain `break` there would have ended only the inner loop, and the outer loop would have ticked `i` to `1` and kept searching. `continue outer` works the same way for skipping — it abandons the current outer pass and starts the next one. Labels are rare in everyday code; when you do reach two loops deep and need to escape the outer one, they are exactly the tool.

```quiz
id: cf-bc-which
question: "Inside a loop, `continue` does what?"
options:
  - text: "Skips the rest of the current pass and starts the next one"
    correct: true
  - "Ends the loop entirely"
  - "Restarts the loop from the beginning"
  - "Jumps out of the function"
explain: "`continue` abandons the current iteration and proceeds to the next. `break` is the one that ends the loop entirely."
```

```quiz
id: cf-bc-label
question: "You have a loop nested in another and want to break out of BOTH from the inner loop. What do you use?"
options:
  - text: "A labeled `break`, like `break outer`, where `outer:` names the outer loop"
    correct: true
  - "Two `break` statements in a row"
  - "A plain `break` — it always exits all loops"
  - "`return`, which is the only way"
explain: "A plain `break` exits only the nearest loop. Label the outer loop and `break outer` to leave both. (`return` also works if you are willing to exit the whole function.)"
```

```mistakes
- **Expecting a plain `break` to exit nested loops.** It leaves only the innermost loop. Use a labeled `break` to escape an outer one.
- **Confusing `break` and `continue`.** `break` ends the loop; `continue` skips one pass. Mixing them up changes the result, not just the style.
- **Overusing labels.** Deeply labeled jumps are hard to follow. Often a helper function with an early `return`, or a different data shape, reads better.
- **Putting code after a `break` in the same block.** It is unreachable. The compiler can warn, and it signals muddled logic.
```

## Practice

```task
id: cf-bc-first
title: Find the first match, then stop
goal: |
  Work in `~/lab/control-flow/jumps`. Write `first.ts` that declares `const nums = [3, 7, 12, 20]`, walks it with a `for...of` loop, and finds the first value greater than `10`. Store it in a `let found` (start it at `-1`), `break` as soon as you find one, and print it:

  ```
  12
  ```
setup: |
  mkdir -p /home/learner/lab/control-flow/jumps
hints:
  - 'Start `let found = -1` before the loop.'
  - 'Inside, `if (n > 10) { found = n; break }`.'
  - 'The `break` stops the search at the first match, `12`.'
checks:
  - name: The first value over 10 is found
    run: cd /home/learner/lab/control-flow/jumps && node first.ts
    expect: '12'
  - name: It stops early with break
    run: cd /home/learner/lab/control-flow/jumps && grep -q 'break' first.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/control-flow/jumps
  cat > first.ts <<'EOF'
  const nums = [3, 7, 12, 20]
  let found = -1
  for (const n of nums) {
    if (n > 10) {
      found = n
      break
    }
  }
  console.log(found)
  EOF
  node first.ts
```
