---
id: reference-cycles
title: "Reference cycles"
summary: "An `Rc` frees its value when its count reaches 0, and nothing makes sure the count gets there. This lesson builds the Book's two lists that point at each other, prints them until the stack overflows, and shows that their destructors never run. Valgrind finds the 80 bytes they leave behind. Then it fixes the Book's tree with `Weak`, a pointer that doesn't own: `upgrade` turns it back into an `Rc` while the value exists, and the standard library's source shows the two counts behind it. It ends with a list of `Weak`s that outlive their values, and `Rc::new_cyclic`, for a value that points to itself."
minutes: 50
objectives:
  - "Make two `Rc`s point at each other, and say from their strong counts why neither is ever dropped"
  - "Find the leak with Valgrind, and read its definitely lost, indirectly lost and still reachable blocks"
  - "Make a `Weak` with `Rc::downgrade` and `Weak::new`, and reach the value with `upgrade`"
  - "Build a tree whose nodes own their children and not their parent, and follow its strong and weak counts as it is dropped"
  - "Say from the standard library's source when an `Rc`'s value is dropped and when its memory is freed"
  - "Keep a list of `Weak`s that handles the values that are gone, and build a value that points to itself with `Rc::new_cyclic`"
sources:
  - title: The Rust Programming Language, Reference Cycles Can Leak Memory
    url: https://doc.rust-lang.org/book/ch15-06-reference-cycles.html
  - title: The standard library, module std::rc
    url: https://doc.rust-lang.org/std/rc/index.html
  - title: The standard library, Weak
    url: https://doc.rust-lang.org/std/rc/struct.Weak.html
  - title: The standard library, Rc
    url: https://doc.rust-lang.org/std/rc/struct.Rc.html
  - title: The standard library, std::mem::forget
    url: https://doc.rust-lang.org/std/mem/fn.forget.html
  - title: The Rustonomicon, Leaking
    url: https://doc.rust-lang.org/nomicon/leaking.html
  - title: Valgrind User Manual, Memcheck
    url: https://valgrind.org/docs/manual/mc-manual.html
  - title: Rust error codes, E0614
    url: https://doc.rust-lang.org/error_codes/E0614.html
resources:
  - title: Learning Rust With Entirely Too Many Linked Lists, A Bad but Safe Doubly-Linked Deque
    url: https://rust-unofficial.github.io/too-many-lists/fourth.html
    kind: guide
    note: "A doubly-linked list made of `Rc<RefCell<Node<T>>>`, with strong pointers both ways, so every two neighbours are a cycle, and the list's `Drop` pops each node to break them. The chapter warns: \"this chapter is basically a demonstration that this is a very bad idea.\""
  - title: The standard library, Arc, Breaking cycles with Weak
    url: https://doc.rust-lang.org/std/sync/struct.Arc.html#breaking-cycles-with-weak
    kind: reference
    note: "The same `downgrade`, `Weak` and `new_cyclic` for `Arc`, the `Rc` that can be shared between threads, which [[concurrency]] uses."
---

## Two lists that point at each other

The Book's leak is the cons list from the `Box` and `Rc` lessons, changed once more: the `Rc<List>` in a `Cons` is in a `RefCell`, so the list it points to can be changed after the `Cons` is made. The Book's Listings 15-25 and 15-26, in a package named `cycle`:

```console runnable
$ cargo new cycle
    Creating binary (application) `cycle` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
use crate::List::{Cons, Nil};
use std::cell::RefCell;
use std::rc::Rc;

#[derive(Debug)]
enum List {
    Cons(i32, RefCell<Rc<List>>),
    Nil,
}

impl List {
    fn tail(&self) -> Option<&RefCell<Rc<List>>> {
        match self {
            Cons(_, item) => Some(item),
            Nil => None,
        }
    }
}

fn main() {
    let a = Rc::new(Cons(5, RefCell::new(Rc::new(Nil))));

    println!("a initial rc count = {}", Rc::strong_count(&a));
    println!("a next item = {:?}", a.tail());

    let b = Rc::new(Cons(10, RefCell::new(Rc::clone(&a))));

    println!("a rc count after b creation = {}", Rc::strong_count(&a));
    println!("b initial rc count = {}", Rc::strong_count(&b));
    println!("b next item = {:?}", b.tail());

    if let Some(link) = a.tail() {
        *link.borrow_mut() = Rc::clone(&b);
    }

    println!("b rc count after changing a = {}", Rc::strong_count(&b));
    println!("a rc count after changing a = {}", Rc::strong_count(&a));

    // Uncomment the next line to see that we have a cycle;
    // it will overflow the stack.
    // println!("a next item = {:?}", a.tail());
}
$ cargo run
   Compiling cycle v0.1.0 (/home/learner/lab/cycle)
warning: field `0` is never read
 --> src/main.rs:7:10
  |
7 |     Cons(i32, RefCell<Rc<List>>),
  |     ---- ^^^
  |     |
  |     field in this variant
  |
  = note: `List` has a derived impl for the trait `Debug`, but this is intentionally ignored during dead code analysis
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default
help: consider changing the field to be of unit type to suppress this warning while preserving the field numbering, or remove the field
  |
7 -     Cons(i32, RefCell<Rc<List>>),
7 +     Cons((), RefCell<Rc<List>>),
  |

warning: `cycle` (bin "cycle") generated 1 warning
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.09s
     Running `target/debug/cycle`
a initial rc count = 1
a next item = Some(RefCell { value: Nil })
a rc count after b creation = 2
b initial rc count = 1
b next item = Some(RefCell { value: Cons(5, RefCell { value: Nil }) })
b rc count after changing a = 2
a rc count after changing a = 2
```

- `Cons(i32, RefCell<Rc<List>>)`: the Book: "instead of having the ability to modify the i32 value as we did in Listing 15-24, we want to modify the List value a Cons variant is pointing to."
- `tail` returns the `RefCell` in a `Cons`, and `None` for a `Nil`.
- `a` is 5, then `Nil`. `a next item = Some(RefCell { value: Nil })` is what `tail` returned: a `RefCell`, which prints as `RefCell { value: … }`, holding an `Rc`, which prints as the value it points to.
- `b` is 10, then `a`: `Rc::clone(&a)` takes `a`'s count to 2. `b next item` is `a`'s list, seen from `b`.
- `if let Some(link) = a.tail()` gets `a`'s `RefCell`, and `*link.borrow_mut() = Rc::clone(&b)` puts a clone of `b` where the `Rc` to the `Nil` was. Now `a` points to `b`, and `b` to `a`.
- `b rc count after changing a = 2`: `b`, and the `Rc` in `a`'s `RefCell`. `a`'s is still 2: `a`, and the `Rc` in `b`'s.
- The warning is the one from [[structs-and-methods]]: the `i32` is read only by the derived `Debug`, which "is intentionally ignored during dead code analysis". The help suggests `()` in its place, which keeps the `RefCell` the variant's second field, or removing it. The program prints the `i32`, so it stays.

The Book on the end of `main`: "Rust drops the variable b, which decreases the reference count of the b Rc<List> instance from 2 to 1. The memory that Rc<List> has on the heap won’t be dropped at this point because its reference count is 1, not 0. Then, Rust drops a, which decreases the reference count of the a Rc<List> instance from 2 to 1 as well." Each 1 is the `Rc` inside the other list, and neither list is dropped, so neither 1 ever goes: "The memory allocated to the list will remain uncollected forever."

## Printing the cycle

The listing ends with a `println!` that is commented out: "Uncomment the next line to see that we have a cycle; it will overflow the stack." `sed` takes the `// ` off it, and the program's output goes to a file, since there's a lot of it:

```console runnable
$ sed -i 's|// println|println|' src/main.rs
$ grep -n 'a next item' src/main.rs
24:    println!("a next item = {:?}", a.tail());
41:    println!("a next item = {:?}", a.tail());
$ cargo run -q > out.txt; echo $?
warning: field `0` is never read
 --> src/main.rs:7:10
  |
7 |     Cons(i32, RefCell<Rc<List>>),
  |     ---- ^^^
  |     |
  |     field in this variant
  |
  = note: `List` has a derived impl for the trait `Debug`, but this is intentionally ignored during dead code analysis
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default
help: consider changing the field to be of unit type to suppress this warning while preserving the field numbering, or remove the field
  |
7 -     Cons(i32, RefCell<Rc<List>>),
7 +     Cons((), RefCell<Rc<List>>),
  |


thread 'main' (214067) has overflowed its stack
fatal runtime error: stack overflow, aborting
Aborted
134
$ wc -c out.txt
333800 out.txt
$ cut -c 1-150 out.txt
a initial rc count = 1
a next item = Some(RefCell { value: Nil })
a rc count after b creation = 2
b initial rc count = 1
b next item = Some(RefCell { value: Cons(5, RefCell { value: Nil }) })
b rc count after changing a = 2
a rc count after changing a = 2
a next item = Some(RefCell { value: Cons(10, RefCell { value: Cons(5, RefCell { value: Cons(10, RefCell { value: Cons(5, RefCell { value: Cons(10, Ref
$ rm out.txt
```

- `sed -i 's|// println|println|' src/main.rs` changes the file in place, `-i`, replacing `// println` with `println` on the lines that have it: only line 41, since the two comment lines above it don't contain `// println`.
- `grep -n` finds two lines that print `a next item`: line 24, from before, and line 41, which is code now.
- `cargo run -q > out.txt` sends the program's standard output to `out.txt`, and `echo $?` prints the exit status. The warning and the crash are on standard error, so they still reach the terminal. `-q` hides Cargo's own lines, not the compiler's warnings: the file changed, so it is compiled again, and the warning prints again.
- `thread 'main' (214067) has overflowed its stack` and `fatal runtime error: stack overflow, aborting` are the lines from the `Drop` lesson's list of a million boxes, with the thread's ID. `Aborted` is the shell, and 134 is 128 plus `SIGABRT`'s 6, as in [[error-handling]].
- `{:?}` on `a`'s tail prints `b`'s list, which prints its tail, `a`'s list, which prints `b`'s again, each call to `fmt` inside the one before it, with a stack frame of its own, until the stack is full. The Book: "Rust will try to print this cycle with a pointing to b pointing to a and so forth until it overflows the stack."
- `wc -c` counts the bytes in `out.txt`: 333,800 reached it before the abort.
- `cut -c 1-150` prints the first 150 characters of each line: the seven lines the first run printed too, and the start of an eighth, `Cons(10`, `Cons(5`, `Cons(10`, … the two lists, over and over. It is the file's last line, and it never ended.
- `rm out.txt` removes the file.

## Nothing is dropped

A `Drop` that prints shows which lists are dropped. `List` loses its `Debug` and gets a `drop`, and `main` makes the cycle only when the program is given the argument `cycle`:

```console runnable
$ cat src/main.rs
use crate::List::{Cons, Nil};
use std::cell::RefCell;
use std::env;
use std::rc::Rc;

enum List {
    Cons(i32, RefCell<Rc<List>>),
    Nil,
}

impl List {
    fn tail(&self) -> Option<&RefCell<Rc<List>>> {
        match self {
            Cons(_, item) => Some(item),
            Nil => None,
        }
    }
}

impl Drop for List {
    fn drop(&mut self) {
        match self {
            Cons(value, _) => println!("drop Cons({value}, …)"),
            Nil => println!("drop Nil"),
        }
    }
}

fn main() {
    let make_cycle = env::args().any(|arg| arg == "cycle");

    let a = Rc::new(Cons(5, RefCell::new(Rc::new(Nil))));
    let b = Rc::new(Cons(10, RefCell::new(Rc::clone(&a))));

    if make_cycle && let Some(link) = a.tail() {
        *link.borrow_mut() = Rc::clone(&b);
    }

    println!(
        "a strong = {}, b strong = {}",
        Rc::strong_count(&a),
        Rc::strong_count(&b)
    );
    println!("end of main");
}
$ cargo run -q
a strong = 2, b strong = 1
end of main
drop Cons(10, …)
drop Cons(5, …)
drop Nil
$ cargo run -q -- cycle
drop Nil
a strong = 2, b strong = 2
end of main
```

- `drop` prints the number in a `Cons`, then `…` for the rest of the list: the `…` is part of the message.
- `env::args()` is the program's arguments, as in [[error-handling]], and `any`, from [[closures-and-iterators]], is `true` when one of them is `cycle`.
- `if make_cycle && let Some(link) = a.tail()` is a let chain, from [[enums-and-patterns]]: the block runs when both hold.
- With no argument there is no cycle. `a strong = 2`: `a`, and the `Rc` in `b`'s list. `b strong = 1`.
- After `end of main`, `b` is dropped first, as the variable declared last. Its count reaches 0, so its list is dropped: `drop Cons(10, …)`. The `Rc` to `a` in it goes too, and takes `a`'s count to 1. Then dropping `a` takes it to 0: `drop Cons(5, …)`, and the `Rc` in it drops the `Nil`.
- `cargo run -q -- cycle`: what comes after `--` is the program's, not Cargo's.
- `drop Nil` comes first: the assignment in the `if let` dropped the `Rc` to the `Nil`, its only owner.
- Then 2 and 2, `end of main`, and nothing else. Dropping `b` takes its count from 2 to 1, dropping `a` takes its own from 2 to 1, and neither list's `drop` runs.

```diagram rc-cycle
The two lists after `cargo run -q -- cycle`: at the end of `main`, each strong count is 1, held by the other list.
```

The memory isn't freed until the process ends, when the operating system takes back all of it at once. A program that keeps running keeps each cycle it makes. The Book: "if a more complex program allocated lots of memory in a cycle and held onto it for a long time, the program would use more memory than it needed and might overwhelm the system, causing it to run out of available memory." And a destructor that does more than free memory, such as the `BufWriter`'s in the `Drop` lesson, doesn't run either.

Nothing here is unsafe. The Book: "Preventing memory leaks entirely is not one of Rust’s guarantees, meaning memory leaks are memory safe in Rust." The `forget` docs, from the `Drop` lesson, name this very case: "For example, a program can create a reference cycle using Rc, or call process::exit to exit without running destructors." The Rustonomicon: "The most famous example is creating a cycle of reference-counted pointers using interior mutability." It takes both: "In order to end up with two values that point at each other, one of them needs to be mutable. This is difficult because Rc enforces memory safety by only giving out shared references to the value it wraps, and these don’t allow direct mutation." The `RefCell` is how `a` changed after `b` pointed to it.

## Finding the leak with Valgrind

The lists are on the heap, and nothing reports them. Valgrind runs a program on a simulated processor and watches every allocation and every free. Its default tool is Memcheck, which "is a memory error detector"; it works on any compiled program, and the sandbox has it. First the build from the last run, with no argument, then with `cycle`:

```console runnable
$ valgrind target/debug/cycle
==214159== Memcheck, a memory error detector
==214159== Copyright (C) 2002-2024, and GNU GPL'd, by Julian Seward et al.
==214159== Using Valgrind-3.26.0 and LibVEX; rerun with -h for copyright info
==214159== Command: target/debug/cycle
==214159== 
a strong = 2, b strong = 1
end of main
drop Cons(10, …)
drop Cons(5, …)
drop Nil
==214159== 
==214159== HEAP SUMMARY:
==214159==     in use at exit: 548 bytes in 2 blocks
==214159==   total heap usage: 15 allocs, 13 frees, 3,806 bytes allocated
==214159== 
==214159== LEAK SUMMARY:
==214159==    definitely lost: 0 bytes in 0 blocks
==214159==    indirectly lost: 0 bytes in 0 blocks
==214159==      possibly lost: 0 bytes in 0 blocks
==214159==    still reachable: 548 bytes in 2 blocks
==214159==         suppressed: 0 bytes in 0 blocks
==214159== Rerun with --leak-check=full to see details of leaked memory
==214159== 
==214159== For lists of detected and suppressed errors, rerun with: -s
==214159== ERROR SUMMARY: 0 errors from 0 contexts (suppressed: 0 from 0)
$ valgrind --leak-check=full --num-callers=5 target/debug/cycle cycle
==214161== Memcheck, a memory error detector
==214161== Copyright (C) 2002-2024, and GNU GPL'd, by Julian Seward et al.
==214161== Using Valgrind-3.26.0 and LibVEX; rerun with -h for copyright info
==214161== Command: target/debug/cycle cycle
==214161== 
drop Nil
a strong = 2, b strong = 2
end of main
==214161== 
==214161== HEAP SUMMARY:
==214161==     in use at exit: 628 bytes in 4 blocks
==214161==   total heap usage: 16 allocs, 12 frees, 3,835 bytes allocated
==214161== 
==214161== 80 (40 direct, 40 indirect) bytes in 1 blocks are definitely lost in loss record 3 of 4
==214161==    at 0x48E5618: malloc (vg_replace_malloc.c:447)
==214161==    by 0x4009D53: alloc (alloc.rs:130)
==214161==    by 0x4009D53: <alloc::alloc::Global>::alloc_impl_runtime (alloc.rs:302)
==214161==    by 0x4008D57: alloc_impl (alloc.rs:424)
==214161==    by 0x4008D57: allocate (alloc.rs:541)
==214161==    by 0x4008D57: alloc::boxed::box_new_uninit (boxed.rs:251)
==214161==    by 0x4008A5F: new<alloc::rc::RcInner<cycle::List>> (boxed.rs:290)
==214161==    by 0x4008A5F: <alloc::rc::Rc<cycle::List>>::new (rc.rs:430)
==214161==    by 0x4009747: cycle::main (main.rs:32)
==214161== 
==214161== LEAK SUMMARY:
==214161==    definitely lost: 40 bytes in 1 blocks
==214161==    indirectly lost: 40 bytes in 1 blocks
==214161==      possibly lost: 0 bytes in 0 blocks
==214161==    still reachable: 548 bytes in 2 blocks
==214161==         suppressed: 0 bytes in 0 blocks
==214161== Reachable blocks (those to which a pointer was found) are not shown.
==214161== To see them, rerun with: --leak-check=full --show-leak-kinds=all
==214161== 
==214161== For lists of detected and suppressed errors, rerun with: -s
==214161== ERROR SUMMARY: 1 errors from 1 contexts (suppressed: 0 from 0)
```

- `valgrind target/debug/cycle` runs the program `cargo run` built, a debug build, which keeps the line numbers Valgrind uses below.
- Valgrind's lines start with the process's ID, `==214159==`. The lines without it are the program's own.
- `HEAP SUMMARY`: 15 allocations and 13 frees, 3,806 bytes in all. `in use at exit: 548 bytes in 2 blocks` are the two never freed.
- `LEAK SUMMARY` sorts the blocks left at exit by whether a pointer to them can still be found. Memcheck looks in "the root-set", which "consists of (a) general purpose registers of all threads, and (b) initialised, aligned, pointer-sized data words in accessible client memory, including stacks", then in the blocks those point to.
- `still reachable: 548 bytes in 2 blocks`: "A start-pointer or chain of start-pointers to the block is found." Valgrind: "\"Still reachable\" blocks are very common and arguably not a problem." They aren't the lists: all three were dropped.
- `definitely lost`, `indirectly lost` and `possibly lost` are 0, and so is `suppressed`, reports Valgrind is set to ignore.
- `Rerun with --leak-check=full to see details of leaked memory`: the default is `--leak-check=<no|summary|yes|full> [default: summary]`, counts only.
- `ERROR SUMMARY: 0 errors`: the problems Memcheck looks for, such as "accessing memory after it has been freed". There are none, as there should be none in a program without `unsafe`.

The second run:

- `--leak-check=full`: "If set to full or yes, each individual leak will be shown in detail and/or counted as an error". `--num-callers=5` keeps the five innermost calls of each stack trace. Valgrind's options come before the program, and the program's arguments after it: `cycle`.
- `drop Nil` and the two counts of 2: the run with the cycle.
- `16 allocs, 12 frees`: one allocation more than the first run, the argument `cycle`, which is freed, and two lists that aren't: 13 + 1 − 2 = 12 frees. `in use at exit: 628 bytes in 4 blocks`: the 548 bytes from before, and 80.
- `80 (40 direct, 40 indirect) bytes in 1 blocks are definitely lost in loss record 3 of 4`: one record for the whole cycle. The block is 40 bytes, one `RcInner<List>`: the two counts, 8 bytes each, and 24 bytes of `List`. The 40 indirect bytes are the other list.
- The stack trace, innermost first: `malloc`, the allocator's functions, `Box::new` for an `RcInner<cycle::List>`, `Rc::new` at `rc.rs:430`, and `cycle::main` at `main.rs:32`: `let a = Rc::new(…)`. Lines with the same address, such as `0x4009D53` twice, are one frame: functions the compiler inlined into the one below them.
- Valgrind's definitions: definitely lost "means that no pointer to the block can be found", and indirectly lost "means that the block is lost, not because there are no pointers to it, but rather because all the blocks that point to it are themselves lost." Each list is pointed to by the other, and nothing outside the pair points to either. Valgrind reports `a`'s list as lost, and `b`'s as lost through it, the shape of the manual's own example: "a further 80 bytes in other blocks are indirectly lost because of this lost block."
- `LEAK SUMMARY`: 40 bytes definitely lost and 40 indirectly. `possibly lost` is for blocks found only through a pointer into their middle.
- `Reachable blocks (those to which a pointer was found) are not shown`: `--show-leak-kinds` chooses which kinds get records.
- `ERROR SUMMARY: 1 errors from 1 contexts`: the lost block. "First, a leak is only counted as a true \"error\" if --leak-check=full is specified", and only some kinds: "The default value is --errors-for-leak-kinds=definite,possible".

The 548 bytes still reachable, with a record each, `--show-leak-kinds=reachable`, and `grep` for the record lines and two of the calls under them:

```console runnable
$ valgrind --leak-check=full --show-leak-kinds=reachable --num-callers=30 target/debug/cycle 2>&1 | grep -E 'still reachable in|set_current_info \(|init \(rt\.rs'
==216472== 4 bytes in 1 blocks are still reachable in loss record 1 of 2
==216472==    by 0x4025687: std::sys::pal::unix::stack_overflow::thread_info::set_current_info (thread_info.rs:114)
==216472==    by 0x4022D5B: init (rt.rs:118)
==216472== 544 bytes in 1 blocks are still reachable in loss record 2 of 2
==216472==    by 0x402586F: std::sys::pal::unix::stack_overflow::thread_info::set_current_info (thread_info.rs:122)
==216472==    by 0x4022D5B: init (rt.rs:118)
```

- `2>&1` sends Valgrind's output, on standard error, into the pipe with the program's, and `grep -E` keeps the lines with `still reachable in`, `set_current_info (` or `init (rt.rs`. `--num-callers=30` makes the traces long enough to reach `init`.
- 4 bytes and 544 bytes, both allocated in `set_current_info`, in the standard library's `stack_overflow::thread_info`, called from `init` in `rt.rs`: the runtime's start-up, which runs before `main`. They are the record of the main thread for the handler that printed `has overflowed its stack` above, and they are kept until the process ends, with a pointer to them.

## `Weak<T>`

The fix is a pointer that doesn't own. The Book: "Strong references are how you can share ownership of an Rc<T> instance. Weak references don’t express an ownership relationship, and their count doesn’t affect when an Rc<T> instance is cleaned up." `Rc::downgrade` makes one, in a package named `weak`:

```console runnable
$ cargo new weak
    Creating binary (application) `weak` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
use std::rc::{Rc, Weak};

fn main() {
    let five = Rc::new(5);
    let weak_five: Weak<i32> = Rc::downgrade(&five);
    println!(
        "strong = {}, weak = {}",
        Rc::strong_count(&five),
        Rc::weak_count(&five)
    );
    println!("{weak_five:?}");

    let strong_five: Option<Rc<i32>> = weak_five.upgrade();
    println!(
        "upgrade: {strong_five:?}, strong = {}",
        Rc::strong_count(&five)
    );
    drop(strong_five);

    drop(five);
    println!("after drop: {:?}", weak_five.upgrade());
    println!(
        "strong = {}, weak = {}",
        weak_five.strong_count(),
        weak_five.weak_count()
    );

    let empty: Weak<i32> = Weak::new();
    println!(
        "Weak::new: {:?}, strong = {}",
        empty.upgrade(),
        empty.strong_count()
    );
}
$ cargo run -q
strong = 1, weak = 1
(Weak)
upgrade: Some(5), strong = 2
after drop: None
strong = 0, weak = 0
Weak::new: None, strong = 0
```

- `Rc::downgrade(&five)` returns a `Weak<i32>` to the same allocation. It counts in the weak count, not the strong: `strong = 1, weak = 1`. The Book: "The difference is the weak_count doesn’t need to be 0 for the Rc<T> instance to be cleaned up."
- `{weak_five:?}` prints `(Weak)`, never the value.
- `weak_five.upgrade()` returns an `Option<Rc<i32>>`: while the value exists, `Some` with a new strong pointer, so the strong count is 2 while `strong_five` lives. The Book: "You’ll get a result of Some if the Rc<T> value has not been dropped yet and a result of None if the Rc<T> value has been dropped."
- `drop(strong_five)` and `drop(five)` drop both strong pointers, and the 5 with the last. `upgrade` is `None` now: `weak_five` still exists, and points to an allocation with no value in it.
- `weak_five.strong_count()` is 0, and `weak_five.weak_count()` is 0 as well, though `weak_five` is a `Weak`. The docs: "If no strong pointers remain, this will return zero."
- On a `Weak`, `strong_count` is a method. On an `Rc` it is `Rc::strong_count(&five)`: "The inherent methods of Rc are all associated functions, which means that you have to call them as e.g., Rc::get_mut(&mut value) instead of value.get_mut(). This avoids conflicts with methods of the inner type T." A `Weak` doesn't deref to its value, so its methods can't clash with the value's.
- `Weak::new()` is a `Weak` to nothing: "Constructs a new Weak<T>, without allocating any memory. Calling upgrade on the return value always gives None." Its strong count is 0.

That a `Weak` doesn't deref is on purpose:

```console runnable
$ cat src/main.rs
use std::rc::Rc;

fn main() {
    let five = Rc::new(5);
    let weak_five = Rc::downgrade(&five);
    println!("{}", *weak_five + 1);
}
$ cargo build -q
error[E0614]: type `std::rc::Weak<{integer}>` cannot be dereferenced
 --> src/main.rs:6:20
  |
6 |     println!("{}", *weak_five + 1);
  |                    ^^^^^^^^^^ can't be dereferenced

For more information about this error, try `rustc --explain E0614`.
error: could not compile `weak` (bin "weak") due to 1 previous error
```

- E0614, "type `std::rc::Weak<{integer}>` cannot be dereferenced". `{integer}` is an integer type the compiler hadn't settled yet.
- The error code's page: "Attempted to dereference a variable which cannot be dereferenced." and "Only types implementing std::ops::Deref can be dereferenced (such as &T)."
- The `std::rc` docs: "Weak<T> does not auto-dereference to T, because the inner value may have already been dropped."

`upgrade` first, and the value through the `Option`:

```console runnable
$ cat src/main.rs
use std::rc::Rc;

fn main() {
    let five = Rc::new(5);
    let weak_five = Rc::downgrade(&five);
    println!("{:?}", weak_five.upgrade().map(|n| *n + 1));
    drop(five);
    println!("{:?}", weak_five.upgrade().map(|n| *n + 1));
}
$ cargo run -q
Some(6)
None
```

- `upgrade().map(|n| *n + 1)`: `map` calls the closure on the `Rc<i32>` in a `Some`, and `*n` is the `i32`: `Some(6)`. The `Rc` from `upgrade` is dropped when the closure returns, so the count goes back to 1.
- After `drop(five)`, `upgrade` returns `None`, `map` doesn't call the closure, and the result is `None`.

## A tree that knows its parent

The Book's second example is a tree. A `Node` has a `value` and `children`, a `RefCell<Vec<Rc<Node>>>`: `Rc`, so that a variable can share a node with its parent, and `RefCell`, so that the children can change. A node that knows its parent needs one more field. With an `Rc` in it, in a package named `tree`, and a `Drop` that prints:

```console runnable
$ cargo new tree
    Creating binary (application) `tree` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
use std::cell::RefCell;
use std::rc::Rc;

struct Node {
    value: i32,
    parent: RefCell<Option<Rc<Node>>>,
    children: RefCell<Vec<Rc<Node>>>,
}

impl Drop for Node {
    fn drop(&mut self) {
        println!("drop node {}", self.value);
    }
}

fn main() {
    let leaf = Rc::new(Node {
        value: 3,
        parent: RefCell::new(None),
        children: RefCell::new(vec![]),
    });

    let branch = Rc::new(Node {
        value: 5,
        parent: RefCell::new(None),
        children: RefCell::new(vec![Rc::clone(&leaf)]),
    });

    *leaf.parent.borrow_mut() = Some(Rc::clone(&branch));

    println!("branch children = {}", branch.children.borrow().len());
    println!("leaf strong = {}", Rc::strong_count(&leaf));
    println!("branch strong = {}", Rc::strong_count(&branch));
    println!("end of main");
}
$ cargo run -q
branch children = 1
leaf strong = 2
branch strong = 2
end of main
```

- `branch` has `leaf` in its `children`: `branch children = 1`. Then `*leaf.parent.borrow_mut() = Some(Rc::clone(&branch))` sets `leaf`'s parent. `parent` is in a `RefCell` because it is set after `leaf` is made, through an `Rc`, which lends only `&`.
- `leaf strong = 2`: `leaf`, and `branch`'s `children`. `branch strong = 2`: `branch`, and `leaf`'s `parent`.
- After `end of main`, no `drop node` line: the lists' cycle again. The Book on this field: "We know it can’t contain an Rc<T>, because that would create a reference cycle with leaf.parent pointing to branch and branch.children pointing to leaf, which would cause their strong_count values to never be 0."

Which way should own? The Book: "a parent node should own its children: If a parent node is dropped, its child nodes should be dropped as well. However, a child should not own its parent: If we drop a child node, the parent should still exist. This is a case for weak references!" Listing 15-28 makes `parent` a `RefCell<Weak<Node>>`:

```console runnable
$ cat src/main.rs
use std::cell::RefCell;
use std::rc::{Rc, Weak};

#[derive(Debug)]
struct Node {
    value: i32,
    parent: RefCell<Weak<Node>>,
    children: RefCell<Vec<Rc<Node>>>,
}

fn main() {
    let leaf = Rc::new(Node {
        value: 3,
        parent: RefCell::new(Weak::new()),
        children: RefCell::new(vec![]),
    });

    println!("leaf parent = {:?}", leaf.parent.borrow().upgrade());

    let branch = Rc::new(Node {
        value: 5,
        parent: RefCell::new(Weak::new()),
        children: RefCell::new(vec![Rc::clone(&leaf)]),
    });

    *leaf.parent.borrow_mut() = Rc::downgrade(&branch);

    println!("leaf parent = {:?}", leaf.parent.borrow().upgrade());
}
$ cargo run
   Compiling tree v0.1.0 (/home/learner/lab/tree)
warning: fields `value` and `children` are never read
 --> src/main.rs:6:5
  |
5 | struct Node {
  |        ---- fields in this struct
6 |     value: i32,
  |     ^^^^^
7 |     parent: RefCell<Weak<Node>>,
8 |     children: RefCell<Vec<Rc<Node>>>,
  |     ^^^^^^^^
  |
  = note: `Node` has a derived impl for the trait `Debug`, but this is intentionally ignored during dead code analysis
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default

warning: `tree` (bin "tree") generated 1 warning
    Finished `dev` profile [unoptimized + debuginfo] target(s) in 0.09s
     Running `target/debug/tree`
leaf parent = None
leaf parent = Some(Node { value: 5, parent: RefCell { value: (Weak) }, children: RefCell { value: [Node { value: 3, parent: RefCell { value: (Weak) }, children: RefCell { value: [] } }] } })
```

- `parent: RefCell::new(Weak::new())`: a node with no parent holds a `Weak` to nothing, so the field needs no `Option`.
- The first `leaf parent = None`: `upgrade` on a `Weak::new`.
- `*leaf.parent.borrow_mut() = Rc::downgrade(&branch)` makes `leaf`'s parent a `Weak` to `branch`.
- The second print is `Some`, `branch`'s node, on one line. Its `children` print `leaf`'s node, whose parent prints as `(Weak)`, not as `branch` again, so the printing ends. The Book: "the Weak<Node> references are printed as (Weak)".
- The warning: `value` and `children` are read only by the derived `Debug`. `parent` isn't in it, since `main` reads it.

## Watching the counts

Listing 15-29 makes `branch` in an inner scope, and prints both counts as it is made and dropped. With the `Drop` from before:

```console runnable
$ cat src/main.rs
use std::cell::RefCell;
use std::rc::{Rc, Weak};

#[derive(Debug)]
struct Node {
    value: i32,
    parent: RefCell<Weak<Node>>,
    children: RefCell<Vec<Rc<Node>>>,
}

impl Drop for Node {
    fn drop(&mut self) {
        println!("drop node {}", self.value);
    }
}

fn main() {
    let leaf = Rc::new(Node {
        value: 3,
        parent: RefCell::new(Weak::new()),
        children: RefCell::new(vec![]),
    });

    println!(
        "leaf strong = {}, weak = {}",
        Rc::strong_count(&leaf),
        Rc::weak_count(&leaf),
    );

    {
        let branch = Rc::new(Node {
            value: 5,
            parent: RefCell::new(Weak::new()),
            children: RefCell::new(vec![Rc::clone(&leaf)]),
        });

        *leaf.parent.borrow_mut() = Rc::downgrade(&branch);

        println!(
            "branch strong = {}, weak = {}",
            Rc::strong_count(&branch),
            Rc::weak_count(&branch),
        );

        println!(
            "leaf strong = {}, weak = {}",
            Rc::strong_count(&leaf),
            Rc::weak_count(&leaf),
        );
    }

    println!("leaf parent = {:?}", leaf.parent.borrow().upgrade());
    println!(
        "leaf strong = {}, weak = {}",
        Rc::strong_count(&leaf),
        Rc::weak_count(&leaf),
    );
}
$ cargo run -q
warning: field `children` is never read
 --> src/main.rs:8:5
  |
5 | struct Node {
  |        ---- field in this struct
...
8 |     children: RefCell<Vec<Rc<Node>>>,
  |     ^^^^^^^^
  |
  = note: `Node` has a derived impl for the trait `Debug`, but this is intentionally ignored during dead code analysis
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default

leaf strong = 1, weak = 0
branch strong = 1, weak = 1
leaf strong = 2, weak = 0
drop node 5
leaf parent = None
leaf strong = 1, weak = 0
drop node 3
```

- `leaf strong = 1, weak = 0`: `leaf` alone.
- In the inner scope, `branch strong = 1, weak = 1`: `branch`, and the `Weak` in `leaf.parent`.
- `leaf strong = 2, weak = 0`: `leaf`, and the clone in `branch`'s `children`.
- At the inner `}`, `branch` is dropped. Its strong count reaches 0, so its node is dropped, `drop node 5`, with a weak count of 1. The node's `children` go with it, and `leaf`'s strong count is back to 1. The Book: "The weak count of 1 from leaf.parent has no bearing on whether or not Node is dropped, so we don’t get any memory leaks!"
- `leaf parent = None`: the `Weak` in `leaf.parent` is still there, and `upgrade` finds no value.
- `leaf strong = 1, weak = 0`, and `drop node 3` when `main` ends.
- The warning names only `children`: `drop` reads `value`.

```diagram weak-tree
Listing 15-29 in the inner scope: the solid arrows are `Rc`s, counted in `strong`; the dashed one, `leaf.parent`, is a `Weak`, counted in `weak`.
```

The `weak` fields in the diagram are what the allocations hold: 2 for `branch`, the 1 every allocation starts with and `leaf.parent`, and 1 for `leaf`. `Rc::weak_count` takes the 1 away, as the `Rc` lesson's source showed, and prints 1 and 0.

## Inside `upgrade` and `drop`

All of it is in `rc.rs`, the file the `Rc` lesson read:

```console runnable
$ RC=$(rustc --print sysroot)/lib/rustlib/src/rust/library/alloc/src/rc.rs
$ grep -n -A 14 "pub fn upgrade(&self)" "$RC"
3555:    pub fn upgrade(&self) -> Option<Rc<T, A>>
3556-    where
3557-        A: AllocatorClone,
3558-    {
3559-        let inner = self.inner()?;
3560-
3561-        if inner.strong() == 0 {
3562-            None
3563-        } else {
3564-            unsafe {
3565-                inner.inc_strong();
3566-                Some(Rc::from_inner_in(self.ptr, self.alloc.clone()))
3567-            }
3568-        }
3569-    }
$ grep -n -B 2 -A 5 "self.inner().dec_strong();" "$RC"
2497-    fn drop(&mut self) {
2498-        unsafe {
2499:            self.inner().dec_strong();
2500-            if self.inner().strong() == 0 {
2501-                self.drop_slow();
2502-            }
2503-        }
2504-    }
$ grep -n -A 12 "unsafe fn drop_slow" "$RC"
397:    unsafe fn drop_slow(&mut self) {
398-        // Reconstruct the "strong weak" pointer and drop it when this
399-        // variable goes out of scope. This ensures that the memory is
400-        // deallocated even if the destructor of `T` panics.
401-        let _weak = Weak { ptr: self.ptr, alloc: &self.alloc };
402-
403-        // Destroy the contained object.
404-        // We cannot use `get_mut_unchecked` here, because `self.alloc` is borrowed.
405-        unsafe {
406-            ptr::drop_in_place(&mut (*self.ptr.as_ptr()).value);
407-        }
408-    }
409-}
$ grep -n -B 3 -A 9 "inner.dec_weak();" "$RC"
3687-    fn drop(&mut self) {
3688-        let inner = if let Some(inner) = self.inner() { inner } else { return };
3689-
3690:        inner.dec_weak();
3691-        // the weak count starts at 1, and will only go to zero if all
3692-        // the strong pointers have disappeared.
3693-        if inner.weak() == 0 {
3694-            unsafe {
3695-                self.alloc.deallocate(self.ptr.cast(), Layout::for_value_raw(self.ptr.as_ptr()));
3696-            }
3697-        }
3698-    }
3699-}
```

- `upgrade`: `self.inner()?` returns `None` for a `Weak` with no allocation, a `Weak::new`. With a strong count of 0 it returns `None` too. Otherwise it adds 1 to the strong count, and makes an `Rc` from the same pointer, `self.ptr`. `A` is the allocator, `Global` unless a program picks another.
- `Rc`'s `drop` takes 1 off the strong count, and at 0 calls `drop_slow`.
- `drop_slow` first makes `_weak`, a `Weak` from the `Rc`'s own pointer: the "strong weak" pointer, the implicit one that all the strong pointers share. Then `ptr::drop_in_place` drops the value where it is, in the allocation: its `drop` and its drop glue run. `_weak` is dropped when `drop_slow` returns, and also when a panic in the value's `drop` unwinds out of it: the comment says this "ensures that the memory is deallocated even if the destructor of `T` panics."
- `Weak`'s `drop` returns at once for a `Weak::new`. Otherwise it takes 1 off the weak count, and at 0, `deallocate` frees the memory: "the weak count starts at 1, and will only go to zero if all the strong pointers have disappeared."

So the value goes when the strong count reaches 0, and the memory when the weak count does. With no `Weak`s both happen in the last `Rc`'s `drop`: `drop_slow` drops the value, and `_weak` takes the weak count from 1 to 0. Each `Weak` left keeps the memory: "Note however that a Weak reference does prevent the allocation itself (the backing store) from being deallocated." `branch`'s allocation stayed after `drop node 5`, until `leaf` was dropped at the end of `main` with the `Weak` in its `parent`. The cycle's lists never got to the first step.

`Weak` itself:

```console runnable
$ grep -n -A 11 "^pub struct Weak<" "$RC"
3203:pub struct Weak<
3204-    T: ?Sized,
3205-    #[unstable(feature = "allocator_api", issue = "32838")] A: Allocator = Global,
3206-> {
3207-    // This is a `NonNull` to allow optimizing the size of this type in enums,
3208-    // but it is not necessarily a valid pointer.
3209-    // `Weak::new` sets this to `usize::MAX` so that it doesn’t need
3210-    // to allocate space on the heap. That's not a value a real pointer
3211-    // will ever have because RcInner has alignment at least 2.
3212-    ptr: NonNull<RcInner<T>>,
3213-    alloc: A,
3214-}
$ grep -n -A 2 "pub const fn new() -> Weak<T>" "$RC"
3249:    pub const fn new() -> Weak<T> {
3250-        Weak { ptr: NonNull::without_provenance(NonZeroUsize::MAX), alloc: Global }
3251-    }
$ grep -n -A 10 "pub fn weak_count(&self) -> usize" "$RC"
3585:    pub fn weak_count(&self) -> usize {
3586-        if let Some(inner) = self.inner() {
3587-            if inner.strong() > 0 {
3588-                inner.weak() - 1 // subtract the implicit weak ptr
3589-            } else {
3590-                0
3591-            }
3592-        } else {
3593-            0
3594-        }
3595-    }
$ grep -n -B 2 -A 1 "write!(f, \"(Weak)\")" "$RC"
3727-impl<T: ?Sized, A: Allocator> fmt::Debug for Weak<T, A> {
3728-    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
3729:        write!(f, "(Weak)")
3730-    }
```

- A `Weak` is a pointer to the `RcInner`, `ptr`, and the allocator. `NonNull` is a pointer that is never null, which lets an `Option<Weak<T>>` be the size of a `Weak<T>`.
- The comment: "`Weak::new` sets this to `usize::MAX` so that it doesn’t need to allocate space on the heap. That's not a value a real pointer will ever have because RcInner has alignment at least 2." An `RcInner` starts at an even address, and `usize::MAX` is odd.
- `Weak::new` is that pointer: `NonNull::without_provenance(NonZeroUsize::MAX)`, made from the number alone, pointing into no allocation.
- `weak_count` on a `Weak`: `inner.weak() - 1`, to "subtract the implicit weak ptr", and 0 once the strong count is 0.
- `Debug` for `Weak` writes `(Weak)`, and never looks at the value.

And `inner`, where `upgrade` and `drop` start:

```console runnable
$ grep -n -B 3 -A 12 "fn inner(&self) -> Option<WeakInner" "$RC"
3597-    /// Returns `None` when the pointer is dangling and there is no allocated `RcInner`,
3598-    /// (i.e., when this `Weak` was created by `Weak::new`).
3599-    #[inline]
3600:    fn inner(&self) -> Option<WeakInner<'_>> {
3601-        if is_dangling(self.ptr.as_ptr()) {
3602-            None
3603-        } else {
3604-            // We are careful to *not* create a reference covering the "data" field, as
3605-            // the field may be mutated concurrently (for example, if the last `Rc`
3606-            // is dropped, the data field will be dropped in-place).
3607-            Some(unsafe {
3608-                let ptr = self.ptr.as_ptr();
3609-                WeakInner { strong: &(*ptr).strong, weak: &(*ptr).weak }
3610-            })
3611-        }
3612-    }
$ grep -n -A 2 "fn is_dangling" "$RC"
3276:pub(crate) fn is_dangling<T: ?Sized>(ptr: *const T) -> bool {
3277-    (ptr.cast::<()>()).addr() == usize::MAX
3278-}
```

- `is_dangling` compares the pointer's address with `usize::MAX`: true for a `Weak::new`, and then `inner` returns `None`.
- Otherwise `inner` returns a `WeakInner`, references to the two counts and nothing else. The comment says why not the value: "the field may be mutated concurrently (for example, if the last `Rc` is dropped, the data field will be dropped in-place)."

## A list of `Weak` pointers

In the `Rc` lesson, each gadget owned its owner through an `Rc<Owner>`. The `std::rc` docs go on: "If our requirements change, and we also need to be able to traverse from Owner to Gadget, we will run into problems. An Rc pointer from Owner to Gadget introduces a cycle." Their next example gives the owner `Weak`s to its gadgets. It's here in a package named `gadgets`, with one line added: `drop(gadget1)`, before the loop.

```console runnable
$ cargo new gadgets
    Creating binary (application) `gadgets` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
use std::cell::RefCell;
use std::rc::{Rc, Weak};

struct Owner {
    name: String,
    gadgets: RefCell<Vec<Weak<Gadget>>>,
}

struct Gadget {
    id: i32,
    owner: Rc<Owner>,
}

fn main() {
    let gadget_owner: Rc<Owner> = Rc::new(Owner {
        name: "Gadget Man".to_string(),
        gadgets: RefCell::new(vec![]),
    });

    let gadget1 = Rc::new(Gadget {
        id: 1,
        owner: Rc::clone(&gadget_owner),
    });
    let gadget2 = Rc::new(Gadget {
        id: 2,
        owner: Rc::clone(&gadget_owner),
    });

    {
        let mut gadgets = gadget_owner.gadgets.borrow_mut();
        gadgets.push(Rc::downgrade(&gadget1));
        gadgets.push(Rc::downgrade(&gadget2));
    }

    drop(gadget1);

    for gadget_weak in gadget_owner.gadgets.borrow().iter() {
        let gadget = gadget_weak.upgrade().unwrap();
        println!("Gadget {} owned by {}", gadget.id, gadget.owner.name);
    }
}
$ cargo run -q

thread 'main' (214466) panicked at src/main.rs:38:44:
called `Option::unwrap()` on a `None` value
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

- `gadgets: RefCell<Vec<Weak<Gadget>>>`: the owner can reach its gadgets without owning them, and each gadget still owns the owner.
- The block with `borrow_mut` pushes a `Weak` to each gadget, and its `}` ends the `RefMut` before the loop borrows the `Vec` again.
- `drop(gadget1)` drops the only `Rc<Gadget>` to gadget 1. The `Weak` in the `Vec` doesn't keep it.
- The loop's `upgrade().unwrap()` panics on that `Weak`, at line 38, column 44: the `unwrap`. The docs' comment on it: "In this case we know the allocation still exists, so we simply `unwrap` the `Option`. In a more complicated program, you might need graceful error handling for a `None` result."

The `None` handled, and the `Weak`s that lead nowhere taken out of the `Vec`:

```console runnable
$ cat src/main.rs
use std::cell::RefCell;
use std::rc::{Rc, Weak};

struct Owner {
    name: String,
    gadgets: RefCell<Vec<Weak<Gadget>>>,
}

struct Gadget {
    id: i32,
    owner: Rc<Owner>,
}

fn main() {
    let gadget_owner: Rc<Owner> = Rc::new(Owner {
        name: "Gadget Man".to_string(),
        gadgets: RefCell::new(vec![]),
    });

    let gadget1 = Rc::new(Gadget {
        id: 1,
        owner: Rc::clone(&gadget_owner),
    });
    let gadget2 = Rc::new(Gadget {
        id: 2,
        owner: Rc::clone(&gadget_owner),
    });

    {
        let mut gadgets = gadget_owner.gadgets.borrow_mut();
        gadgets.push(Rc::downgrade(&gadget1));
        gadgets.push(Rc::downgrade(&gadget2));
    }

    drop(gadget1);

    for gadget_weak in gadget_owner.gadgets.borrow().iter() {
        match gadget_weak.upgrade() {
            Some(gadget) => println!("Gadget {} owned by {}", gadget.id, gadget.owner.name),
            None => println!("a gadget was dropped"),
        }
    }

    gadget_owner
        .gadgets
        .borrow_mut()
        .retain(|g| g.strong_count() > 0);
    println!("gadgets left: {}", gadget_owner.gadgets.borrow().len());
    println!("owner strong = {}", Rc::strong_count(&gadget_owner));
}
$ cargo run -q
a gadget was dropped
Gadget 2 owned by Gadget Man
gadgets left: 1
owner strong = 2
```

- `match` on `upgrade`: `a gadget was dropped` for the first, `Gadget 2 owned by Gadget Man` for the second.
- `retain` keeps the `Weak`s whose `strong_count` is above 0: `gadgets left: 1`. A `Weak` whose value is gone still keeps its allocation, so an owner that only ever adds `Weak`s keeps the memory of every gadget it ever had.
- `owner strong = 2`: `gadget_owner`, and gadget 2's `owner`. Gadget 1's `Rc<Owner>` went when gadget 1 was dropped.

## `Rc::new_cyclic`

A value that keeps a `Weak` to itself, to hand out `Rc`s to itself later, needs that `Weak` while it is being made, before there is an `Rc` to downgrade. `Rc::new_cyclic` "Constructs a new Rc<T> while giving you a Weak<T> to the allocation, to allow you to construct a T which holds a weak pointer to itself." The docs' example, with an `id` and some prints, in a package named `cyclic`:

```console runnable
$ cargo new cyclic
    Creating binary (application) `cyclic` package
note: see more `Cargo.toml` keys and their definitions at https://doc.rust-lang.org/cargo/reference/manifest.html
$ cat src/main.rs
use std::rc::{Rc, Weak};

struct Gadget {
    id: i32,
    me: Weak<Gadget>,
}

impl Gadget {
    fn new(id: i32) -> Rc<Gadget> {
        Rc::new_cyclic(|me| {
            println!(
                "inside new_cyclic, upgrade is None: {}",
                me.upgrade().is_none()
            );
            Gadget { id, me: me.clone() }
        })
    }

    fn me(&self) -> Rc<Gadget> {
        self.me.upgrade().unwrap()
    }
}

fn main() {
    let gadget = Gadget::new(7);
    println!(
        "strong = {}, weak = {}",
        Rc::strong_count(&gadget),
        Rc::weak_count(&gadget)
    );

    let again = gadget.me();
    println!("same allocation: {}", Rc::ptr_eq(&gadget, &again));
    println!("id {}, strong = {}", again.id, Rc::strong_count(&gadget));
}
$ cargo run -q
inside new_cyclic, upgrade is None: true
strong = 1, weak = 1
same allocation: true
id 7, strong = 2
```

- The closure gets `me`, a `&Weak<Gadget>` to the allocation, and returns the `Gadget`. "new_cyclic first allocates the managed allocation for the Rc<T>, then calls your closure, giving it a Weak<T> to this allocation, and only afterwards completes the construction of the Rc<T> by placing the T returned from your closure into the allocation."
- `inside new_cyclic, upgrade is None: true`: the value isn't there yet. The docs: "calling upgrade on the weak reference inside your closure will fail and result in a None value."
- `me.clone()` is the `Weak` the `Gadget` keeps. `strong = 1, weak = 1`: `gadget`, and the `me` field.
- `gadget.me()` upgrades it. `Rc::ptr_eq` says `again` points to the same allocation as `gadget`, and the strong count is 2.

Cycles are the leak `Rc` lets through, and the fix is a decision: which pointers own, and which are `Weak`. The Book: "Creating a reference cycle would be a logic bug in your program that you should use automated tests, code reviews, and other software development practices to minimize." The next lesson, the module's last, is about values set only once, with `OnceCell`, `OnceLock`, `LazyCell` and `LazyLock`, and `Cow`, which copies a borrowed value only when it has to change it.

## Check yourself

```quiz
id: cycle-counts-at-exit
question: "In Listing 15-26, `a` and `b` point at each other, each with a strong count of 2. What are the counts once `main` has dropped `b` and `a`?"
options:
  - text: "1 and 1, so neither list is dropped"
    correct: true
  - text: "0 and 0: dropping a variable drops what it owns"
    why: "Dropping an `Rc` takes 1 off the count. Each list still holds an `Rc` to the other, and nothing drops that one."
  - text: "1 for `b`'s list and 0 for `a`'s, so `a`'s list is dropped"
    why: "Dropping `a` took its count from 2 to 1. The 1 left is the `Rc` in `b`'s list, which is never dropped."
explain: "The Book: \"The memory allocated to the list will remain uncollected forever.\" With the `Drop` that prints, `cargo run -q -- cycle` printed nothing after `end of main`."
```

```quiz
id: upgrade-after-drop
question: "`five` was the only `Rc`, and it has been dropped. What does `weak_five.upgrade()` return?"
options:
  - text: "`None`"
    correct: true
  - text: "`Some(5)`, since the `Weak` keeps the allocation"
    why: "It keeps the allocation, not the value. The 5 was dropped when the strong count reached 0."
  - text: "It panics"
    why: "`upgrade` returns an `Option`, and a value that is gone is a `None`. What panicked in `gadgets` was the `unwrap` after it."
explain: "`upgrade` checks the strong count: 0 is `None`, anything else is `Some` with a new `Rc`."
```

```quiz
id: weak-keeps-allocation
question: "What does a `Weak` that outlives every `Rc` keep?"
options:
  - text: "The allocation, with the counts, but not the value"
    correct: true
  - text: "The value, until the `Weak` is dropped"
    why: "The value is dropped when the strong count reaches 0: `drop node 5` printed while `leaf.parent` still pointed to it."
  - text: "Nothing: the memory is freed with the last `Rc`"
    why: "The memory is freed when the weak count reaches 0, in the last `Weak`'s `drop`, which calls `deallocate`."
explain: "The docs: \"Note however that a Weak reference does prevent the allocation itself (the backing store) from being deallocated.\""
```

```quiz
id: tree-which-is-weak
question: "In the Book's tree, which pointer is a `Weak`?"
options:
  - text: "A node's `parent`"
    correct: true
  - text: "A node's `children`"
    why: "Then a child would have no owner but its variable, and would be dropped with it while still in its parent's list."
  - text: "Both"
    why: "Then no node owns another, and each node is dropped with the variable that holds it."
explain: "The Book: \"a parent node should own its children: If a parent node is dropped, its child nodes should be dropped as well. However, a child should not own its parent\"."
```

```quiz
id: weak-has-no-deref
question: "Why does `*weak_five + 1` fail with E0614?"
options:
  - text: "`Weak` doesn't implement `Deref`: its value may be gone, and `upgrade` is how to find out"
    correct: true
  - text: "`*` needs `Copy`, and `Weak<i32>` isn't `Copy`"
    why: "`*` on an `Rc<i32>` works, and `Rc` isn't `Copy` either. What `*` needs is `Deref`."
  - text: "`*weak_five` is an `Option<i32>`, and `+ 1` needs an `i32`"
    why: "`*` isn't defined for a `Weak` at all: \"type `std::rc::Weak<{integer}>` cannot be dereferenced\"."
explain: "The `std::rc` docs: \"Weak<T> does not auto-dereference to T, because the inner value may have already been dropped.\""
```

```quiz
id: valgrind-indirectly-lost
question: "Valgrind reports `80 (40 direct, 40 indirect) bytes in 1 blocks are definitely lost` for the cycle. What are the 40 indirect bytes?"
options:
  - text: "`b`'s list: the only pointer to it is in `a`'s list, which is lost"
    correct: true
  - text: "The two counts of `a`'s `RcInner`"
    why: "The counts are in the 40-byte block: an `RcInner` is the counts and the value, in one allocation."
  - text: "The standard library's record of the main thread"
    why: "Those 548 bytes are still reachable, in both runs: a pointer to them is still there at exit."
explain: "Valgrind: indirectly lost \"means that the block is lost, not because there are no pointers to it, but rather because all the blocks that point to it are themselves lost.\""
```

```quiz
id: new-cyclic-upgrade
question: "Inside the closure given to `Rc::new_cyclic`, what does `me.upgrade()` return?"
options:
  - text: "`None`"
    correct: true
  - text: "`Some`, with a strong count of 1"
    why: "There's no value yet: the closure is making it, and the `Rc` is finished only after it returns."
  - text: "It doesn't compile: the closure can't use `me`"
    why: "`me` is a `&Weak<T>`, and the closure can clone it: that clone is the `Weak` the `Gadget` keeps."
explain: "The docs: \"calling upgrade on the weak reference inside your closure will fail and result in a None value.\""
```

```quiz
id: leaks-are-safe
question: "Why doesn't the compiler stop a program from making a reference cycle?"
options:
  - text: "A leak can't make a program use memory wrongly, and running every destructor isn't one of Rust's guarantees"
    correct: true
  - text: "It does, when both `Rc`s are made in the same function"
    why: "`cycle` made both lists in `main`, and compiled with a warning about an unread field only."
  - text: "`RefCell` checks for cycles while the program runs"
    why: "`RefCell` checks borrows only. The cycle ran without a panic, and it took Valgrind to find it."
explain: "The Book: \"Preventing memory leaks entirely is not one of Rust’s guarantees, meaning memory leaks are memory safe in Rust.\""
```

```command
id: valgrind-leak-check
question: "`target/debug/cycle` leaks when it is given the argument `cycle`. Run it that way under Valgrind, with each leak shown in detail."
accept: [valgrind --leak-check=full target/debug/cycle cycle]
pattern: '^valgrind( --[a-z-]+(=[^ ]+)?)* --leak-check=(full|yes)( --[a-z-]+(=[^ ]+)?)* (\./)?target/debug/cycle cycle$'
placeholder: valgrind …
```

## Practice

```task
id: clubs-that-let-go
title: Clubs that let go
goal: |
  `~/lab/crates/clubs` keeps clubs and the people in them. A club holds its members, and a member holds their club, both through `Rc`s, so a club and its members keep each other alive: once the program lets go of them, none of them is ever dropped. Make the member's side a `Weak<Club>`, and keep what each function does:

  - `join(club, member)` puts the member in the club, and takes them out of the club they were in before. Joining the club they are in already changes nothing
  - `roster()` returns the names of a club's members, in the order they joined
  - `club_name()` returns the name of the member's club, or `None` when they are in no club, which now includes a club that has been dropped
hints:
  - "In the starter, `Rc::strong_count(&chess)` is 2 after one `join`: the variable `chess`, and the member's `club` field."
  - "`club: RefCell<Weak<Club>>`, made with `RefCell::new(Weak::new())`, and `Rc::downgrade(club)` in `join`."
  - "`self.club.borrow().upgrade()` gives an `Option<Rc<Club>>`: `None` for a member in no club, and for one whose club is gone."
  - "`if let Some(old) = member.club.borrow().upgrade()` keeps its `Ref` until the end of the block. Inside, borrow only `old.members`, a different `RefCell`, and set the member's `club` after the block."
folder: /home/learner/lab/crates/clubs
setup: |
  @include shared/reference-cycles.sh
checks:
  - name: clubs passes the tests
    run: |
      sy-test /home/learner/lab/crates/clubs <<'RS'
      use clubs::{club, join, member};
      use std::rc::Rc;

      #[test]
      fn members_join_a_club() {
          let chess = club("chess");
          let ana = member("ana");
          let bo = member("bo");
          assert_eq!(ana.club_name(), None);
          join(&chess, &ana);
          join(&chess, &bo);
          assert_eq!(chess.roster(), ["ana", "bo"]);
          assert_eq!(ana.club_name().as_deref(), Some("chess"));
          assert_eq!(bo.club_name().as_deref(), Some("chess"));
      }

      #[test]
      fn only_the_club_owns() {
          let chess = club("chess");
          let ana = member("ana");
          join(&chess, &ana);
          assert_eq!(Rc::strong_count(&chess), 1, "a member's club must not be an Rc");
          assert_eq!(Rc::weak_count(&chess), 1, "a member's club is a Weak");
          assert_eq!(Rc::strong_count(&ana), 2, "the club owns its members");
      }

      #[test]
      fn a_dropped_club_frees_everything() {
          let chess = club("chess");
          let ana = member("ana");
          join(&chess, &ana);
          let chess_weak = Rc::downgrade(&chess);
          let ana_weak = Rc::downgrade(&ana);
          drop(chess);
          assert!(chess_weak.upgrade().is_none(), "the club was never dropped");
          assert_eq!(ana.club_name(), None, "ana's club is gone");
          assert_eq!(Rc::strong_count(&ana), 1);
          drop(ana);
          assert!(ana_weak.upgrade().is_none(), "ana was never dropped");
      }

      #[test]
      fn moving_to_another_club() {
          let chess = club("chess");
          let choir = club("choir");
          let ana = member("ana");
          let bo = member("bo");
          let cy = member("cy");
          join(&chess, &ana);
          join(&chess, &bo);
          join(&choir, &ana);
          assert_eq!(chess.roster(), ["bo"]);
          assert_eq!(choir.roster(), ["ana"]);
          assert_eq!(ana.club_name().as_deref(), Some("choir"));
          assert_eq!(Rc::weak_count(&chess), 1, "only bo is in chess now");
          join(&choir, &cy);
          join(&choir, &ana);
          assert_eq!(choir.roster(), ["ana", "cy"], "joining your own club changes nothing");
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/clubs
    expect: ok
solution: |
  cd /home/learner/lab/crates/clubs
  cat > src/lib.rs <<'RS'
  //! Clubs and the people in them.

  use std::cell::RefCell;
  use std::rc::{Rc, Weak};

  /// A club, and its members in the order they joined.
  pub struct Club {
      pub name: String,
      members: RefCell<Vec<Rc<Member>>>,
  }

  /// A person, and the club they are in.
  pub struct Member {
      pub name: String,
      club: RefCell<Weak<Club>>,
  }

  /// A new club named `name`, with no members.
  pub fn club(name: &str) -> Rc<Club> {
      Rc::new(Club {
          name: name.to_string(),
          members: RefCell::new(Vec::new()),
      })
  }

  /// A new person named `name`, in no club.
  pub fn member(name: &str) -> Rc<Member> {
      Rc::new(Member {
          name: name.to_string(),
          club: RefCell::new(Weak::new()),
      })
  }

  /// Puts `member` in `club`, and takes them out of the club they were in before. Joining the
  /// club they are in already changes nothing.
  pub fn join(club: &Rc<Club>, member: &Rc<Member>) {
      if let Some(old) = member.club.borrow().upgrade() {
          if Rc::ptr_eq(&old, club) {
              return;
          }
          old.members.borrow_mut().retain(|m| !Rc::ptr_eq(m, member));
      }
      club.members.borrow_mut().push(Rc::clone(member));
      *member.club.borrow_mut() = Rc::downgrade(club);
  }

  impl Club {
      /// The members' names, in the order they joined.
      pub fn roster(&self) -> Vec<String> {
          self.members
              .borrow()
              .iter()
              .map(|m| m.name.clone())
              .collect()
      }
  }

  impl Member {
      /// The name of the member's club, or `None` when they are in no club.
      pub fn club_name(&self) -> Option<String> {
          self.club.borrow().upgrade().map(|c| c.name.clone())
      }
  }
  RS
  cargo build
```

```task
id: folder-paths
title: Folders that know where they are
goal: |
  `~/lab/crates/folders` is a tree of folders, built the way the Book builds its tree: a folder owns the folders in it through `Rc`s, and points to the folder it is in through a `Weak`. Write the methods that are `todo!()`:

  - `Folder::make(parent, name)` makes a folder named `name` inside `parent`, and returns it
  - `path()` returns the name of every folder from the top one down to this one, each after a `/`: `/home/learner/lab`. A folder in no folder is `/{name}`, which includes a folder whose parent has been dropped
  - `depth()` returns how many folders this one is inside: 0 for the top one
  - `list()` returns the names of the folders in this one, in the order they were made
  - `remove(name)` takes the folder named `name` out of this one and returns it, in no folder now, or returns `None` when there is none
hints:
  - "In `make`, set the new folder's parent with `Rc::downgrade(parent)`, then push an `Rc::clone` of it into `parent.children`."
  - "`match self.parent.borrow().upgrade()` gives `Some(parent)` or `None`. The `Some` arm can call `parent.path()`: that borrows the parent's own `parent` cell, a different `RefCell`, so the `Ref` held by the `match` is in nobody's way."
  - "In `remove`, `children.iter().position(|c| c.name == name)?` finds the index or returns `None`, `children.remove(i)` takes the `Rc` out, and `Weak::new()` puts the folder in no folder."
folder: /home/learner/lab/crates/folders
setup: |
  @include shared/reference-cycles.sh
checks:
  - name: folders passes the tests
    run: |
      sy-test /home/learner/lab/crates/folders <<'RS'
      use folders::Folder;
      use std::rc::Rc;

      #[test]
      fn paths_from_the_top() {
          let home = Folder::new("home");
          let learner = Folder::make(&home, "learner");
          let lab = Folder::make(&learner, "lab");
          assert_eq!(home.path(), "/home");
          assert_eq!(learner.path(), "/home/learner");
          assert_eq!(lab.path(), "/home/learner/lab");
          assert_eq!((home.depth(), learner.depth(), lab.depth()), (0, 1, 2));
      }

      #[test]
      fn lists_in_the_order_made() {
          let lab = Folder::new("lab");
          Folder::make(&lab, "tree");
          Folder::make(&lab, "cycle");
          Folder::make(&lab, "weak");
          assert_eq!(lab.list(), ["tree", "cycle", "weak"]);
          assert!(Folder::new("empty").list().is_empty());
      }

      #[test]
      fn a_folder_owns_what_is_in_it() {
          let home = Folder::new("home");
          let learner = Folder::make(&home, "learner");
          Folder::make(&home, "guest");
          assert_eq!(Rc::strong_count(&home), 1, "a folder's parent must not be an Rc");
          assert_eq!(Rc::weak_count(&home), 2);
          assert_eq!(Rc::strong_count(&learner), 2, "home owns learner");
          let learner_weak = Rc::downgrade(&learner);
          drop(learner);
          assert!(learner_weak.upgrade().is_some(), "home still owns learner");
          drop(home);
          assert!(learner_weak.upgrade().is_none(), "dropping home drops what is in it");
      }

      #[test]
      fn a_folder_outlives_its_parent() {
          let home = Folder::new("home");
          let lab = Folder::make(&Folder::make(&home, "learner"), "lab");
          assert_eq!(lab.path(), "/home/learner/lab");
          drop(home);
          assert_eq!(lab.path(), "/lab");
          assert_eq!(lab.depth(), 0);
      }

      #[test]
      fn remove_takes_a_folder_out() {
          let home = Folder::new("home");
          let learner = Folder::make(&home, "learner");
          Folder::make(&home, "guest");
          let lab = Folder::make(&learner, "lab");
          let taken = home.remove("learner").expect("home has a learner folder");
          assert!(Rc::ptr_eq(&taken, &learner));
          assert_eq!(home.list(), ["guest"]);
          assert_eq!(learner.path(), "/learner");
          assert_eq!(lab.path(), "/learner/lab");
          assert!(home.remove("learner").is_none());
          assert!(home.remove("nobody").is_none());
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/folders
    expect: ok
solution: |
  cd /home/learner/lab/crates/folders
  cat > src/lib.rs <<'RS'
  //! A tree of folders, each of which knows the folder it is in.

  use std::cell::RefCell;
  use std::rc::{Rc, Weak};

  /// A folder: its name, the folder it is in, and the folders in it.
  pub struct Folder {
      pub name: String,
      parent: RefCell<Weak<Folder>>,
      children: RefCell<Vec<Rc<Folder>>>,
  }

  impl Folder {
      /// A new folder named `name`, in no folder, with nothing in it.
      pub fn new(name: &str) -> Rc<Folder> {
          Rc::new(Folder {
              name: name.to_string(),
              parent: RefCell::new(Weak::new()),
              children: RefCell::new(Vec::new()),
          })
      }

      /// Makes a folder named `name` inside `parent`, and returns it.
      pub fn make(parent: &Rc<Folder>, name: &str) -> Rc<Folder> {
          let folder = Folder::new(name);
          *folder.parent.borrow_mut() = Rc::downgrade(parent);
          parent.children.borrow_mut().push(Rc::clone(&folder));
          folder
      }

      /// The folder's path: the name of every folder from the top one down to this one, each
      /// after a `/`. A folder in no folder is `/{name}`.
      pub fn path(&self) -> String {
          match self.parent.borrow().upgrade() {
              Some(parent) => format!("{}/{}", parent.path(), self.name),
              None => format!("/{}", self.name),
          }
      }

      /// How many folders this one is inside.
      pub fn depth(&self) -> usize {
          match self.parent.borrow().upgrade() {
              Some(parent) => parent.depth() + 1,
              None => 0,
          }
      }

      /// The names of the folders in this one, in the order they were made.
      pub fn list(&self) -> Vec<String> {
          self.children
              .borrow()
              .iter()
              .map(|c| c.name.clone())
              .collect()
      }

      /// Takes the folder named `name` out of this one and returns it, in no folder now, or
      /// returns `None` when there is no such folder.
      pub fn remove(&self, name: &str) -> Option<Rc<Folder>> {
          let mut children = self.children.borrow_mut();
          let i = children.iter().position(|c| c.name == name)?;
          let folder = children.remove(i);
          *folder.parent.borrow_mut() = Weak::new();
          Some(folder)
      }
  }
  RS
  cargo build
```

```task
id: newsletter-readers
title: A newsletter that doesn't hold on
goal: |
  `~/lab/crates/newsletter` delivers a newsletter to its readers' inboxes. An inbox is an `Rc<RefCell<Vec<String>>>` that its reader owns, and the newsletter keeps only `Weak`s to them: a reader who drops their inbox stops being a reader, with no call to the newsletter. Write the methods that are `todo!()`:

  - `subscribe(inbox)` adds the inbox to the readers, unless it is one already
  - `unsubscribe(inbox)` takes the inbox off the readers, and says whether it was one
  - `publish(text)` delivers `{title}: {text}` to every reader whose inbox still exists, forgets the inboxes that are gone, and returns how many it delivered to
  - `readers()` returns how many readers' inboxes still exist
hints:
  - "`Rc::downgrade(inbox)` makes the `Weak` to keep. `Weak::ptr_eq` says whether two `Weak`s point to the same allocation: `self.readers.iter().any(|r| r.ptr_eq(&reader))`."
  - "`retain` keeps the elements its closure returns `true` for, and the closure can do more than decide: `match r.upgrade()` can deliver in the `Some` arm and return `true`, and return `false` for `None`."
  - "`r.strong_count() > 0` says whether a `Weak`'s value still exists, without making an `Rc`."
folder: /home/learner/lab/crates/newsletter
setup: |
  @include shared/reference-cycles.sh
checks:
  - name: newsletter passes the tests
    run: |
      sy-test /home/learner/lab/crates/newsletter <<'RS'
      use newsletter::{inbox, Newsletter};
      use std::rc::Rc;

      #[test]
      fn delivers_to_every_reader() {
          let mut news = Newsletter::new("Rust Weekly");
          let ana = inbox();
          let bo = inbox();
          news.subscribe(&ana);
          news.subscribe(&bo);
          assert_eq!(news.publish("issue 1"), 2);
          assert_eq!(*ana.borrow(), ["Rust Weekly: issue 1"]);
          assert_eq!(*bo.borrow(), ["Rust Weekly: issue 1"]);
          assert_eq!(news.readers(), 2);
      }

      #[test]
      fn subscribing_twice_delivers_once() {
          let mut news = Newsletter::new("Rust Weekly");
          let ana = inbox();
          news.subscribe(&ana);
          news.subscribe(&ana);
          assert_eq!(news.readers(), 1);
          assert_eq!(news.publish("issue 1"), 1);
          assert_eq!(ana.borrow().len(), 1);
      }

      #[test]
      fn the_newsletter_keeps_no_inbox_alive() {
          let mut news = Newsletter::new("Rust Weekly");
          let ana = inbox();
          news.subscribe(&ana);
          assert_eq!(Rc::strong_count(&ana), 1, "the newsletter must keep a Weak");
          assert_eq!(Rc::weak_count(&ana), 1);
      }

      #[test]
      fn a_dropped_inbox_stops_being_a_reader() {
          let mut news = Newsletter::new("Rust Weekly");
          let ana = inbox();
          let bo = inbox();
          news.subscribe(&ana);
          news.subscribe(&bo);
          drop(ana);
          assert_eq!(news.readers(), 1);
          assert_eq!(news.publish("issue 2"), 1);
          assert_eq!(*bo.borrow(), ["Rust Weekly: issue 2"]);
          assert_eq!(news.publish("issue 3"), 1);
      }

      #[test]
      fn unsubscribing() {
          let mut news = Newsletter::new("Rust Weekly");
          let ana = inbox();
          news.subscribe(&ana);
          assert!(news.unsubscribe(&ana));
          assert!(!news.unsubscribe(&ana), "ana is no longer a reader");
          assert_eq!(Rc::weak_count(&ana), 0);
          assert_eq!(news.publish("issue 1"), 0);
          assert!(ana.borrow().is_empty());
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/newsletter
    expect: ok
solution: |
  cd /home/learner/lab/crates/newsletter
  cat > src/lib.rs <<'RS'
  //! A newsletter that delivers to its readers' inboxes without keeping them alive.

  use std::cell::RefCell;
  use std::rc::{Rc, Weak};

  /// A reader's inbox, shared by the reader and the newsletters they read.
  pub type Inbox = Rc<RefCell<Vec<String>>>;

  /// A new, empty inbox.
  pub fn inbox() -> Inbox {
      Rc::new(RefCell::new(Vec::new()))
  }

  /// A newsletter, and the inboxes it delivers to.
  pub struct Newsletter {
      title: String,
      readers: Vec<Weak<RefCell<Vec<String>>>>,
  }

  impl Newsletter {
      /// A newsletter named `title`, with no readers.
      pub fn new(title: &str) -> Newsletter {
          Newsletter {
              title: title.to_string(),
              readers: Vec::new(),
          }
      }

      /// Adds `inbox` to the readers, unless it is one already. The newsletter doesn't keep the
      /// inbox alive: once its reader drops it, it is no longer a reader.
      pub fn subscribe(&mut self, inbox: &Inbox) {
          let reader = Rc::downgrade(inbox);
          if !self.readers.iter().any(|r| r.ptr_eq(&reader)) {
              self.readers.push(reader);
          }
      }

      /// Takes `inbox` off the readers, and says whether it was one.
      pub fn unsubscribe(&mut self, inbox: &Inbox) -> bool {
          let reader = Rc::downgrade(inbox);
          let before = self.readers.len();
          self.readers.retain(|r| !r.ptr_eq(&reader));
          self.readers.len() < before
      }

      /// Delivers `{title}: {text}` to every reader whose inbox still exists, forgets the ones
      /// that are gone, and returns how many it delivered to.
      pub fn publish(&mut self, text: &str) -> usize {
          let message = format!("{}: {text}", self.title);
          let mut delivered = 0;
          self.readers.retain(|r| match r.upgrade() {
              Some(inbox) => {
                  inbox.borrow_mut().push(message.clone());
                  delivered += 1;
                  true
              }
              None => false,
          });
          delivered
      }

      /// How many readers' inboxes still exist.
      pub fn readers(&self) -> usize {
          self.readers.iter().filter(|r| r.strong_count() > 0).count()
      }
  }
  RS
  cargo build
```
