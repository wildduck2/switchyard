---
id: stacks
title: Stacks
summary: "A stack is a pile: you add to the top and take from the top, so the last thing in is the first thing out. This lesson uses a `Vec` as a stack to undo changes and to check that brackets match, and says what an abstract data type is."
minutes: 35
objectives:
  - Describe a stack by its operations, push, pop and peek, and say what last in, first out means
  - Use a Vec as a stack with push, pop and last, and handle the None that pop and last give on an empty stack
  - Undo changes and check that brackets match with a stack
  - Say what an abstract data type is, and tell the stack apart from the Vec that stores it
sources:
  - title: The standard library, Vec
    url: https://doc.rust-lang.org/std/vec/struct.Vec.html
  - title: Hello Algo, Stack
    url: https://www.hello-algo.com/en/chapter_stack_and_queue/stack/
  - title: CS50x, Week 5 Data Structures
    url: https://cs50.harvard.edu/x/notes/5/
resources:
  - title: Exercism, Matching Brackets
    url: https://exercism.org/tracks/rust/exercises/matching-brackets
    kind: lab
    note: The bracket checker from this lesson as an exercise, with more test cases to pass.
  - title: Reverse Polish notation
    url: https://en.wikipedia.org/wiki/Reverse_Polish_notation
    kind: article
    note: The postfix way of writing sums that the calculator task works out, with its history.
---

## Undo

You are writing a letter in an editor and type a sentence you regret. You press undo, and the last thing you typed
disappears. Press it again, and the change before that goes too. The editor has to remember your changes in order
and always give back the most recent one first. The structure that does that is a **stack**, and it is one of the
most used structures in programming.

So far in this course you have met the collections Rust gives you: lists in [[lists]], maps and sets in
[[maps-and-sets]]. This module builds the classic **data structures**, ways of arranging data in memory so that
certain jobs are fast and simple. Each lesson takes one of them: what it is in plain words, how it works inside,
and how to use it in Rust.

````tip Try the programs yourself
Every program in this module was run in the sandbox. To run one yourself, make a project for it in
`~/lab/data-structures` with `cargo new`, open its `src/main.rs` in the editor, paste the program in, save, and
type `cargo run` in the terminal:

```sh runnable
mkdir -p ~/lab/data-structures
cd ~/lab/data-structures
cargo new plates
cd plates
```
````

## The idea: a pile of plates

Think of a pile of clean plates in a kitchen. You put a washed plate on the top, and you take a plate from the top.
You never pull one from the middle or the bottom. A stack works the same way, with three operations:

- **push**: put an item on the top.
- **pop**: take the top item off, and get it back.
- **peek**: look at the top item without taking it off.

Here is a stack as three plates are pushed and two are popped:

```text
  push blue   push green   push red     pop          pop
                           +-------+
                           |  red  |
              +-------+    +-------+    +-------+
              | green |    | green |    | green |
  +-------+   +-------+    +-------+    +-------+    +-------+
  | blue  |   | blue  |    | blue  |    | blue  |    | blue  |
  +-------+   +-------+    +-------+    +-------+    +-------+
                                        gives red    gives green
```

The plate that went on last, red, is the first to come off. That rule is called **LIFO**, short for **last in,
first out**, and it is the whole point of a stack. Undo is LIFO: the change you made last is the first one undone.

## A Vec is a stack

You already have a stack in Rust: a `Vec`. Its end is the top. `push` adds to the end, `pop` takes from the end,
and `last` peeks at the end. All three work at the end, where nothing else in the `Vec` has to move, so each takes
one step whatever the length of the list. (A `push` that finds the `Vec` full also moves it to a bigger block, but
as [[efficiency]] showed, that averages out to one step per push.)

```rust
fn main() {
    let mut plates = Vec::new();
    plates.push("blue");
    plates.push("green");
    plates.push("red");
    println!("the pile: {:?}", plates);
    println!("on top: {:?}", plates.last());

    println!("took {:?}", plates.pop());
    println!("took {:?}", plates.pop());
    println!("the pile: {:?}", plates);

    println!("took {:?}", plates.pop());
    println!("took {:?}", plates.pop());
    println!("empty: {}", plates.is_empty());
}
```

```console
$ cargo run
   Compiling plates v0.1.0 (/home/learner/lab/data-structures/plates)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/plates`
the pile: ["blue", "green", "red"]
on top: Some("red")
took Some("red")
took Some("green")
the pile: ["blue"]
took Some("blue")
took None
empty: true
```

- `{:?}` prints the `Vec` from the bottom of the pile to the top: `"blue"` went in first, so it is at the front.
- `plates.last()` is the peek. It gives `Some("red")`, an `Option` as in [[enums-and-options]], because an empty
  pile has no top.
- `plates.pop()` takes the top item off and gives it back, also as an `Option`. The fourth `pop` finds the pile
  empty and gives `None` instead of crashing. Taking from an empty stack is called **underflow**, and in Rust it is
  a `None` you have to handle, never a surprise.

The front of a `Vec` is the wrong end for a stack. `remove(0)` takes the first item, and every item after it has to
move one place to the left to fill the gap, so it costs as many steps as there are items: O(n), in the words of
[[efficiency]]. The end costs one step: O(1).

## A stack is an idea, a Vec is a way to build it

A stack is defined by what you can do with it, push, pop and peek, and by the LIFO rule, not by how it is stored.
A description like that is called an **abstract data type**, or **ADT**: a list of operations and what each one
does, with the storage left out. "Stack" is an ADT, and a `Vec` is one way to build it. A map is another ADT you
know, the **dictionary**, with the operations insert, find and delete by key; in [[maps-and-sets]] you used two
ways to build it, `HashMap` and `BTreeMap`, which keep the same promises in different ways.

A `Vec` can do much more than a stack should: you can index into the middle or remove the first item. To make a
type that is only a stack, wrap the `Vec` in a struct, as in [[structs]], and give the struct the stack's
operations and nothing else:

```rust
struct Stack {
    items: Vec<String>,
}

impl Stack {
    fn new() -> Stack {
        Stack { items: Vec::new() }
    }

    fn push(&mut self, item: &str) {
        self.items.push(item.to_string());
    }

    fn pop(&mut self) -> Option<String> {
        self.items.pop()
    }

    fn peek(&self) -> Option<&String> {
        self.items.last()
    }

    fn len(&self) -> usize {
        self.items.len()
    }

    fn is_empty(&self) -> bool {
        self.items.is_empty()
    }
}

fn main() {
    let mut pancakes = Stack::new();
    pancakes.push("plain");
    pancakes.push("banana");
    pancakes.push("blueberry");

    println!("{} pancakes, {:?} on top", pancakes.len(), pancakes.peek());
    while let Some(pancake) = pancakes.pop() {
        println!("eat the {pancake} one");
    }
    println!("all gone: {}", pancakes.is_empty());
}
```

```console
$ cargo run
   Compiling pancakes v0.1.0 (/home/learner/lab/data-structures/pancakes)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.05s
     Running `target/debug/pancakes`
3 pancakes, Some("blueberry") on top
eat the blueberry one
eat the banana one
eat the plain one
all gone: true
```

- Each method passes the job to the `Vec` inside: `push` to `push`, `peek` to `last`.
- `while let Some(pancake) = pancakes.pop()` from [[enums-and-options]] pops until the stack is empty: the loop
  stops at the first `None`.
- Code that uses a `Stack` can only push, pop, peek and ask the size. If the inside changed one day to some other
  storage, that code would not notice. In [[organizing-code]] you will make `items` private, so that nothing
  outside can reach past the methods.

## Undo with a stack

An editor can undo by saving the text before every change. The saved texts go on a stack, and undo pops the most
recent one and puts it back:

```rust
fn main() {
    let mut text = String::new();
    let mut history: Vec<String> = Vec::new();

    for word in ["Dear", " Sam,", " thanks", " for", " the", " cake"] {
        history.push(text.clone());
        text.push_str(word);
        println!("typed: {text}");
    }

    for _ in 0..3 {
        match history.pop() {
            Some(before) => {
                text = before;
                println!("undo:  {text}");
            }
            None => println!("nothing to undo"),
        }
    }
    println!("{} changes left to undo", history.len());
}
```

```console
$ cargo run
   Compiling editor v0.1.0 (/home/learner/lab/data-structures/editor)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/editor`
typed: Dear
typed: Dear Sam,
typed: Dear Sam, thanks
typed: Dear Sam, thanks for
typed: Dear Sam, thanks for the
typed: Dear Sam, thanks for the cake
undo:  Dear Sam, thanks for the
undo:  Dear Sam, thanks for
undo:  Dear Sam, thanks
3 changes left to undo
```

- `history.push(text.clone())` saves a copy of the text as it is before the change. It has to be a copy, as in
  [[memory-and-ownership]], because `text` goes on changing.
- Each undo pops the newest saved text and makes it the text again. Six changes were saved and three undone, so
  three are left.
- When the history is empty, `pop` gives `None` and the program says so instead of failing.

## Matching brackets

A stack also answers a question every compiler asks about your code: do the brackets match? In `(1 + 2) * [3 - 4]`
they do. In `( [ ) ]` they do not, even though there are two of each kind, because the `)` closes the `(` while the
`[` inside it is still open. The rule is that the bracket you close must be the one you opened most recently: LIFO
again.

In plain words, the checker reads the text one character at a time:

1. An opening bracket, `(`, `[` or `{`, is pushed on the stack.
2. A closing bracket pops the stack. If the stack was empty, or the popped bracket is not its partner, the brackets
   do not match.
3. Any other character is skipped.
4. At the end, every bracket must have been closed: the stack must be empty.

Here is the stack after each bracket of `{ [ ( ) ] }` and of `( [ ) ]`, the top on the right:

```text
  { [ ( ) ] }                          ( [ ) ]
  read  stack after it                 read  stack after it
  {     {                              (     (
  [     { [                            [     ( [
  (     { [ (                          )     pop gives [, not ( : no match
  )     { [      pop gave ( : ok
  ]     {        pop gave [ : ok
  }     (empty)  pop gave { : ok
  end: empty, so they match
```

In Rust, with a `Vec<char>` as the stack and a `match` on each character:

```rust
fn balanced(text: &str) -> bool {
    let mut open = Vec::new();
    for c in text.chars() {
        match c {
            '(' | '[' | '{' => open.push(c),
            ')' | ']' | '}' => {
                let partner = match c {
                    ')' => '(',
                    ']' => '[',
                    _ => '{',
                };
                if open.pop() != Some(partner) {
                    return false;
                }
            }
            _ => {}
        }
    }
    open.is_empty()
}

fn main() {
    for text in ["(1 + 2) * [3 - 4]", "{ [ ( ) ] }", "( [ ) ]", "(()", "())", "no brackets"] {
        println!("{text:?} {}", balanced(text));
    }
}
```

```console
$ cargo run
   Compiling brackets v0.1.0 (/home/learner/lab/data-structures/brackets)
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.06s
     Running `target/debug/brackets`
"(1 + 2) * [3 - 4]" true
"{ [ ( ) ] }" true
"( [ ) ]" false
"(()" false
"())" false
"no brackets" true
```

- `'(' | '[' | '{'` is an or-pattern from [[decisions]]: any of the three opening brackets is pushed.
- For a closing bracket, the inner `match` finds its partner, and `open.pop() != Some(partner)` covers both ways to
  fail at once: an empty stack gives `None`, which is not `Some(partner)`, and the wrong bracket gives a different
  `Some`.
- `"(()"` fails at the end, because one `(` is still on the stack. `"())"` fails at the last `)`, which finds the
  stack empty.
- `_ => {}` skips every other character, so text with no brackets at all is balanced.

A counter would be enough for one kind of bracket: add 1 for `(` and take 1 for `)`. With three kinds it is not,
because `( [ ) ]` has the right counts in the wrong order. Only a stack remembers the order.

## The stack you already met

In [[functions]] you drew the **call stack**: each function call puts a frame on top, and a return takes the top
frame off. It is a stack in exactly this sense. The function called last is the first to return, and in
[[recursion]] you watched it grow and shrink one frame at a time.

## Another stack job: a calculator

Calculators in the 1970s used a way of writing sums with no brackets at all, called **postfix**: the operator comes
after the two numbers it works on. `3 4 +` means 3 + 4, and `3 4 + 2 *` means (3 + 4) * 2. A stack works it out.
Read the tokens one by one: a number is pushed; an operator pops two numbers, works them out, and pushes the
answer. At the end, one number is left, the result:

```text
  read   stack after it      what happened
  3      3                   push 3
  4      3 4                 push 4
  +      7                   pop 4 and 3, push 3 + 4
  2      7 2                 push 2
  *      14                  pop 2 and 7, push 7 * 2
  end    14                  one number left: the answer is 14
```

The first number popped is the right-hand one: for `9 2 -`, the pops give 2, then 9, and the answer is 9 - 2. The
second task asks you to write this calculator.

## Check yourself

Read each program and work out what it prints before you pick an answer.

```rust
let mut stack = vec![1, 2];
stack.push(3);
stack.pop();
stack.push(4);
println!("{:?} {:?}", stack.last(), stack);
```

```quiz
id: predict-push-pop
question: What does the program above print?
options:
  - text: "`Some(4) [1, 2, 4]`"
    correct: true
  - text: "`Some(1) [1, 2, 4]`"
    why: "`last` peeks at the end of the `Vec`, the top of the stack, where 4 went."
  - text: "`Some(4) [1, 2, 3, 4]`"
    why: "`pop` took the 3 off before the 4 was pushed."
explain: "The `pop` removes the 3 that was just pushed, so the stack is 1, 2, then 4 on top."
```

```rust
let mut tray = Vec::new();
for cup in ["red", "blue", "green"] {
    tray.push(cup);
}
let first = tray.pop();
let second = tray.pop();
println!("{first:?} {second:?} {}", tray.len());
```

```quiz
id: predict-two-pops
question: What does the program above print?
options:
  - text: "`Some(\"green\") Some(\"blue\") 1`"
    correct: true
  - text: "`Some(\"red\") Some(\"blue\") 1`"
    why: "A stack is last in, first out. Green went on last, so it comes off first."
  - text: "`Some(\"green\") Some(\"blue\") 3`"
    why: "`pop` takes the item off the stack. Two pops leave one cup."
explain: Green was pushed last and popped first, then blue. Red is still on the tray.
```

```rust
let mut open = Vec::new();
let mut most = 0;
for c in "(()(()))".chars() {
    if c == '(' {
        open.push(c);
    } else {
        open.pop();
    }
    if open.len() > most {
        most = open.len();
    }
}
println!("{most}");
```

```quiz
id: predict-deepest
question: What does the program above print?
options:
  - text: "`3`"
    correct: true
  - text: "`4`"
    why: "There are four `(`, but one is closed before the last two are opened, so at most three are open at once."
  - text: "`8`"
    why: "`most` is the largest size of the stack, not the number of characters."
explain: "After `(()(` the stack holds two, and the next `(` makes three. The largest size of the stack is how deeply the brackets nest."
```

```rust
let mut seen = Vec::new();
for word in ["one", "two", "three"] {
    seen.push(word);
}
while let Some(word) = seen.pop() {
    print!("{word} ");
}
println!();
```

```quiz
id: predict-reverse
question: What does the program above print?
options:
  - text: "`three two one`"
    correct: true
  - text: "`one two three`"
    why: Popping gives the items back from the top, the last one pushed first.
  - text: "`three`"
    why: "`while let` keeps popping until the stack gives `None`."
explain: Pushing everything and then popping everything turns a list around. It is the simplest thing a stack can do.
```

```quiz
id: which-is-a-stack
question: Which of these works last in, first out?
options:
  - text: The back button of a web browser
    correct: true
    why: It takes you to the page you visited most recently, then the one before it.
  - text: A queue at a bakery
    why: The first person to arrive is served first. That is the next lesson's structure, the queue.
  - text: A dictionary looked up by word
    why: A dictionary finds an entry by its key, whatever order the entries were added in.
explain: The back button keeps the pages you visited on a stack, and each press pops one.
```

## Practice

**Prepare the sandbox for this task** makes `undo` and `postfix` in `~/lab/data-structures`, if they are not there
yet.

```task
id: fix-undo
title: Undo the newest change first
goal: |
  `~/lab/data-structures/undo` adds four items to a shopping list, saving the list before each change, and then
  presses undo five times. But its undo gives back the oldest saved list instead of the newest, so the first undo
  empties the list. Make undo take the newest saved list, so that `cargo run` prints the four `add` lines and
  then:

      undo: ["milk", "eggs", "bread"]
      undo: ["milk", "eggs"]
      undo: ["milk"]
      undo: []
      nothing to undo

  with no warnings.
hints:
  - "`history.remove(0)` takes the first item of the `Vec`, the oldest saved list. The newest is at the end."
  - "A stack takes from the end with `pop`, which gives an `Option`: `if let Some(before) = history.pop() { ... }`, or a `match` with a `None` arm for `nothing to undo`."
folder: /home/learner/lab/data-structures/undo
setup: |
  @include shared/stacks.sh
checks:
  - name: The program undoes the newest change first
    run: sy-run /home/learner/lab/data-structures/undo
    expect: |-
      add milk: ["milk"]
      add eggs: ["milk", "eggs"]
      add bread: ["milk", "eggs", "bread"]
      add jam: ["milk", "eggs", "bread", "jam"]
      undo: ["milk", "eggs", "bread"]
      undo: ["milk", "eggs"]
      undo: ["milk"]
      undo: []
      nothing to undo
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/data-structures/undo
    expect: no warnings
solution: |
  cd /home/learner/lab/data-structures/undo
  cat > src/main.rs <<'RS'
  fn main() {
      let mut list: Vec<String> = Vec::new();
      // each change saves the list as it was before it, so the change can be undone
      let mut history: Vec<Vec<String>> = Vec::new();

      for item in ["milk", "eggs", "bread", "jam"] {
          history.push(list.clone());
          list.push(item.to_string());
          println!("add {item}: {list:?}");
      }

      for _ in 0..5 {
          match history.pop() {
              Some(before) => {
                  list = before;
                  println!("undo: {list:?}");
              }
              None => println!("nothing to undo"),
          }
      }
  }
  RS
  cargo run
```

```task
id: postfix-calculator
title: A postfix calculator
goal: |
  `~/lab/data-structures/postfix` is a library package: the checks call its function from tests, as in
  [[testing]]. Replace the `todo!(...)` in `evaluate(expression)` so that it works out a sum written in postfix,
  with a stack, as the lesson describes:

  - The tokens are separated by spaces. A token that is a whole number, such as `12` or `-3`, is pushed.
  - A token `+`, `-`, `*` or `/` pops two numbers, the right-hand one first, and pushes the answer. `"3 4 +"` is
    `Some(7)`, `"9 2 -"` is `Some(7)`, `"3 4 + 2 *"` is `Some(14)`, and `"7 2 /"` is `Some(3)`, whole-number
    division as in [[expressions-and-operators]].
  - It gives `None` when the sum cannot be worked out: an operator with fewer than two numbers on the stack
    (`"1 +"`), any other token (`"2 x +"`), dividing by zero (`"4 0 /"`), or anything but exactly one number left
    at the end (`""` or `"1 2"`).
hints:
  - "`expression.split_whitespace()` gives the tokens, and `token.parse::<i64>()` is `Ok` for a number."
  - "`let right = numbers.pop()?;` pops a number or returns `None` from the function at once, the `?` from [[errors-as-values]] on an `Option`."
  - "At the end, `if numbers.len() == 1 { numbers.pop() } else { None }`."
folder: /home/learner/lab/data-structures/postfix
setup: |
  @include shared/stacks.sh
checks:
  - name: It works out sums with one operator and with several
    run: |
      sy-test /home/learner/lab/data-structures/postfix <<'RS'
      use postfix::evaluate;
      #[test]
      fn one_operator() {
          assert_eq!(evaluate("3 4 +"), Some(7));
          assert_eq!(evaluate("6 7 *"), Some(42));
          assert_eq!(evaluate("42"), Some(42));
      }
      #[test]
      fn several() {
          assert_eq!(evaluate("3 4 + 2 *"), Some(14));
          assert_eq!(evaluate("5 1 2 + 4 * + 3 -"), Some(14));
          assert_eq!(evaluate("  2   3  4 * + "), Some(14));
      }
      RS
    expect: ok
  - name: The right-hand number is the one popped first
    run: |
      sy-test /home/learner/lab/data-structures/postfix <<'RS'
      use postfix::evaluate;
      #[test]
      fn order() {
          assert_eq!(evaluate("9 2 -"), Some(7));
          assert_eq!(evaluate("2 9 -"), Some(-7));
          assert_eq!(evaluate("7 2 /"), Some(3));
          assert_eq!(evaluate("-3 4 *"), Some(-12));
      }
      RS
    expect: ok
  - name: It gives None for sums it cannot work out, without panicking
    run: |
      sy-test /home/learner/lab/data-structures/postfix <<'RS'
      use postfix::evaluate;
      #[test]
      fn bad() {
          assert_eq!(evaluate("1 +"), None);
          assert_eq!(evaluate("+"), None);
          assert_eq!(evaluate("2 x +"), None);
          assert_eq!(evaluate("4 0 /"), None);
          assert_eq!(evaluate(""), None);
          assert_eq!(evaluate("1 2"), None);
          assert_eq!(evaluate("1 2 3 +"), None);
      }
      RS
    expect: ok
  - name: The build has no warnings
    run: |
      @include shared/warns.sh
      warns /home/learner/lab/data-structures/postfix
    expect: no warnings
solution: |
  cd /home/learner/lab/data-structures/postfix
  cat > src/lib.rs <<'RS'
  // Works out a sum written in postfix, such as "3 4 + 2 *", which is 14. Numbers and the
  // operators + - * / are separated by spaces. Gives None when the sum cannot be worked out.
  pub fn evaluate(expression: &str) -> Option<i64> {
      let mut numbers: Vec<i64> = Vec::new();
      for token in expression.split_whitespace() {
          if let Ok(number) = token.parse::<i64>() {
              numbers.push(number);
              continue;
          }
          let right = numbers.pop()?;
          let left = numbers.pop()?;
          let answer = match token {
              "+" => left + right,
              "-" => left - right,
              "*" => left * right,
              "/" => {
                  if right == 0 {
                      return None;
                  }
                  left / right
              }
              _ => return None,
          };
          numbers.push(answer);
      }
      if numbers.len() == 1 { numbers.pop() } else { None }
  }
  RS
```

```mistakes Common mistakes
- **Using what `pop` gives as the item itself.** `let text: String = history.pop();` gives
  ``error[E0308]: mismatched types`` with ``expected `String`, found `Option<String>` ``. `pop` gives `None` on an
  empty stack, so it hands back an `Option`: take the item out with `match`, `if let` or `while let`.
- **A stack that is not `mut`.** `let history = Vec::new();` and then `history.push(...)` gives
  ``error[E0596]: cannot borrow `history` as mutable, as it is not declared as mutable``. Pushing and popping change
  the stack, so it needs `let mut`.
- **Peeking with an index.** `&history[history.len() - 1]` on an empty stack panics with
  `attempt to subtract with overflow`, because `len()` is 0 and a `usize` cannot go below 0. `last()` gives `None`
  instead.
- **Taking from the wrong end.** `remove(0)` builds and runs, and takes the oldest item: the stack has become a
  queue, and every `remove(0)` moves all the other items. The top of a `Vec` stack is its end.
- **Counting brackets instead of stacking them.** A counter says `( [ ) ]` is fine. Only a stack notices that the
  `)` arrived while the `[` was still open.
```

## Words from this lesson

- **data structure**: a way of arranging data in memory so that certain jobs are fast and simple.
- **stack**: a collection where items are added to and taken from one end only, the top.
- **push**: put an item on the top of a stack.
- **pop**: take the top item off a stack and get it back; `None` when the stack is empty.
- **peek**: look at the top item without taking it off; `last()` on a `Vec`.
- **LIFO** (last in, first out): the rule that the item added last is the first to come out.
- **underflow**: trying to pop or peek an empty stack.
- **abstract data type** (ADT): a description of a collection by its operations and what they do, leaving out how
  it is stored.
- **dictionary**: the ADT of a map, with insert, find and delete by key.
- **postfix**: a way of writing sums with the operator after its two numbers, such as `3 4 +`.
