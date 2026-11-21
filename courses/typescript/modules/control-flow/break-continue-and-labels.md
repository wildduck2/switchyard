---
id: break-continue-and-labels
title: break, continue and labels
summary: "Two statements steer a loop from inside it. `break` leaves the loop entirely, and `continue` skips to the next pass. Both act on the nearest enclosing loop by default, which is a problem when you are two loops deep and want to escape the outer one. A label fixes that. Name a loop, and `break outer` or `continue outer` targets it by name. This lesson uses all three, including the nested-loop escape that labels exist for."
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
    note: "The guide that shows `break`, `continue` and labels with every kind of loop. Read it once the mechanics here are clear."
  - title: "MDN: label (using a labeled continue)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/label#using_a_labeled_continue_statement
    kind: reference
    note: "How `continue label` works. It skips to the next pass of the named outer loop instead of leaving it, which makes it the subtler of the two labeled jumps."
---

## break leaves, continue skips

`break` ends the loop right away. Nothing after it in the body runs, and the loop does not continue. `continue` only abandons the current pass and jumps to the next one. Together they give you precise control over what a loop does:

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

Follow the passes. `i = 1` prints `1`. `i = 2` hits `continue`, so the `console.log` is skipped and the loop moves on. `i = 3` prints `3`. `i = 4` hits `break`, so the loop ends, `4` never prints and `5` is never reached. That is why the output is only `1` and `3`. `continue` skipped one pass, and `break` ended the loop.

## Labels reach an outer loop

By default, `break` and `continue` act on the nearest loop. Nest two loops, and a plain `break` in the inner one leaves only the inner loop while the outer one keeps going. To break all the way out, give the outer loop a *label*, a name followed by a colon, and break to that label by name:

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

The label `outer:` names the outer `for`. The inner loop prints `i,j` pairs until `i + j` reaches `2`, which first happens at `i = 0, j = 2`. It prints `stop at 0,2` and runs `break outer`, which leaves both loops at once. A plain `break` there would have ended only the inner loop, and the outer loop would have moved `i` to `1` and kept searching. `continue outer` works the same way for skipping. It abandons the current pass of the outer loop and starts the next one. Labels are rare in everyday code, but when you are two loops deep and need to leave the outer one, they are the right tool.

```quiz
id: cf-bc-which
question: "Inside a loop, `continue` does what?"
options:
  - text: "Skips the rest of the current pass and starts the next one"
    correct: true
  - "Ends the loop entirely and runs the code after it"
  - "Restarts the loop from its first pass"
  - "Leaves the function that contains the loop"
explain: "`continue` abandons the current iteration and proceeds to the next. `break` is the one that ends the loop entirely."
```

```quiz
id: cf-bc-label
question: "You have a loop nested in another and want to break out of both from the inner loop. What do you use?"
options:
  - text: "A labeled `break`, like `break outer`, where `outer:` names the outer loop"
    correct: true
  - "Two `break` statements in a row, one for each loop"
  - "A plain `break`, because it always exits every loop"
  - "`return`, because nothing else can leave two loops"
explain: "A plain `break` exits only the nearest loop. Label the outer loop and use `break outer` to leave both. A `return` also works if you mean to leave the whole function."
```

```mistakes
- **Expecting a plain `break` to exit nested loops.** It leaves only the innermost loop. Use a labeled `break` to escape an outer one.
- **Confusing `break` and `continue`.** `break` ends the loop, and `continue` skips one pass. Mixing them up changes the result, not only the style.
- **Overusing labels.** Deeply labeled jumps are hard to follow. Often a helper function with an early `return`, or a different data shape, reads better.
- **Putting code after a `break` in the same block.** That code never runs. Editors show it faded, and with `allowUnreachableCode` set to `false`, tsc reports it as `TS7027`. Code there usually means the logic is muddled.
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
