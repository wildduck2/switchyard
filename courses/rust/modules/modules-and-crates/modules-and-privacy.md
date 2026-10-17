---
id: modules-and-privacy
title: Modules and privacy
summary: "A module is a named group of items inside a crate, and the modules of a crate form a tree rooted at the crate root. Everything in a module is private to it and its descendants until `pub` says otherwise. Build the Book's restaurant, read the E0603 that every private step of a path produces, make struct fields public one by one, and narrow `pub` to the crate, the parent, or any ancestor with `pub(crate)`, `pub(super)` and `pub(in path)`."
minutes: 40
objectives:
  - Define modules with `mod`, nest them, and draw a crate's module tree
  - Apply the two privacy rules, public items through public ancestors and private items to the module and its descendants, and read E0603
  - Make a struct public with some fields private, read E0616 and E0451, and know why enum variants need no `pub`
  - Limit an item's visibility with `pub(crate)`, `pub(super)` and `pub(in path)`, and read E0742
sources:
  - title: The Rust Programming Language, 7.2 Control Scope and Privacy with Modules
    url: https://doc.rust-lang.org/book/ch07-02-defining-modules-to-control-scope-and-privacy.html
  - title: The Rust Programming Language, 7.3 Paths for Referring to an Item in the Module Tree
    url: https://doc.rust-lang.org/book/ch07-03-paths-for-referring-to-an-item-in-the-module-tree.html
  - title: The Rust Reference, Visibility and privacy
    url: https://doc.rust-lang.org/reference/visibility-and-privacy.html
  - title: The Rust Reference, Modules
    url: https://doc.rust-lang.org/reference/items/modules.html
resources:
  - title: Rust by Example, Visibility
    url: https://doc.rust-lang.org/rust-by-example/mod/visibility.html
    kind: reference
    note: "One program with nested modules that tries every kind of `pub`, with the calls that fail commented out."
  - title: Rust by Example, Struct visibility
    url: https://doc.rust-lang.org/rust-by-example/mod/struct_visibility.html
    kind: reference
    note: "Public and private fields, and building a struct with private fields through a constructor."
  - title: The rustc book, private-interfaces
    url: https://doc.rust-lang.org/rustc/lints/listing/warn-by-default.html#private-interfaces
    kind: reference
    note: "The warning for a public function whose signature uses a type that is less public than it."
---

## Modules group items

A crate can hold hundreds of functions and types. A **module** gives a group of them a name, and decides which of them code outside the group may use. The Book builds a library for a restaurant, where the front of house seats and serves customers. In `~/lab/restaurant`, made with `cargo new --lib restaurant`:

```console runnable
$ cat src/lib.rs
mod front_of_house {
    mod hosting {
        fn add_to_waitlist() {}

        fn seat_at_table() {}
    }

    mod serving {
        fn take_order() {}

        fn serve_order() {}

        fn take_payment() {}
    }
}
$ cargo build -q
warning: function `add_to_waitlist` is never used
 --> src/lib.rs:3:12
  |
3 |         fn add_to_waitlist() {}
  |            ^^^^^^^^^^^^^^^
  |
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default

warning: function `seat_at_table` is never used
 --> src/lib.rs:5:12
  |
5 |         fn seat_at_table() {}
  |            ^^^^^^^^^^^^^

warning: function `take_order` is never used
 --> src/lib.rs:9:12
  |
9 |         fn take_order() {}
  |            ^^^^^^^^^^

warning: function `serve_order` is never used
  --> src/lib.rs:11:12
   |
11 |         fn serve_order() {}
   |            ^^^^^^^^^^^

warning: function `take_payment` is never used
  --> src/lib.rs:13:12
   |
13 |         fn take_payment() {}
   |            ^^^^^^^^^^^^
```

- `mod front_of_house { … }` defines a module named `front_of_house`; its items go inside the braces.
- Modules nest: `hosting` and `serving` are modules inside `front_of_house`, and each holds functions.
- Modules can hold any item: functions, structs, enums, constants, traits, other modules.
- The empty bodies keep the example about structure; nothing calls these functions yet.
- So every function draws a dead-code warning. All five are private, as the next section explains, and nothing in the library calls them, so no code anywhere can.

The Book: "the contents of either of these two files form a module named crate at the root of the crate's module structure, known as the module tree." The tree for this file:

```text
crate
 └── front_of_house
     ├── hosting
     │   ├── add_to_waitlist
     │   └── seat_at_table
     └── serving
         ├── take_order
         ├── serve_order
         └── take_payment
```

- `crate` is the root: the module that `src/lib.rs` itself is.
- `hosting` is a **child** of `front_of_house`, and `front_of_house` is its **parent**. `hosting` and `serving` are **siblings**, defined in the same module.
- An item's **ancestors** are its parent, its parent's parent and so on up to `crate`. Its **descendants** are the items inside it, at any depth.

## Everything is private until pub

The Reference states the default: "By default, everything is private". And the two rules that decide whether a use is allowed:

- "If an item is public, then it can be accessed externally from some module m if you can access all the item's ancestor modules from m."
- "If an item is private, it may be accessed by the current module and its descendants."

A public function at the crate root that calls `add_to_waitlist`, by two paths that the next lesson explains, `crate::…` from the root and `front_of_house::…` from here:

```console runnable
$ cat src/lib.rs
mod front_of_house {
    mod hosting {
        fn add_to_waitlist() {}
    }
}

pub fn eat_at_restaurant() {
    // Absolute path
    crate::front_of_house::hosting::add_to_waitlist();

    // Relative path
    front_of_house::hosting::add_to_waitlist();
}
$ cargo build -q
error[E0603]: module `hosting` is private
 --> src/lib.rs:9:28
  |
9 |     crate::front_of_house::hosting::add_to_waitlist();
  |                            ^^^^^^^  --------------- function `add_to_waitlist` is not publicly re-exported
  |                            |
  |                            private module
  |
note: the module `hosting` is defined here
 --> src/lib.rs:2:5
  |
2 |     mod hosting {
  |     ^^^^^^^^^^^

error[E0603]: module `hosting` is private
  --> src/lib.rs:12:21
   |
12 |     front_of_house::hosting::add_to_waitlist();
   |                     ^^^^^^^  --------------- function `add_to_waitlist` is not publicly re-exported
   |                     |
   |                     private module
   |
note: the module `hosting` is defined here
  --> src/lib.rs:2:5
   |
 2 |     mod hosting {
   |     ^^^^^^^^^^^

For more information about this error, try `rustc --explain E0603`.
error: could not compile `restaurant` (lib) due to 2 previous errors
```

- [E0603](https://doc.rust-lang.org/error_codes/E0603.html), "module \`hosting\` is private", once per path.
- `eat_at_restaurant` is in `crate`. It may use `front_of_house`, a private item of its own module: the second rule. It may not look inside `hosting`, a private item of `front_of_house`, since `crate` is not `front_of_house` or one of its descendants.
- The note "function \`add_to_waitlist\` is not publicly re-exported" refers to `pub use`, a way to make an item reachable by another path, which this module's lesson on `use` covers.

`pub mod hosting` makes the module public:

```console runnable
$ cat src/lib.rs
mod front_of_house {
    pub mod hosting {
        fn add_to_waitlist() {}
    }
}

pub fn eat_at_restaurant() {
    // Absolute path
    crate::front_of_house::hosting::add_to_waitlist();

    // Relative path
    front_of_house::hosting::add_to_waitlist();
}
$ cargo build -q
error[E0603]: function `add_to_waitlist` is private
 --> src/lib.rs:9:37
  |
9 |     crate::front_of_house::hosting::add_to_waitlist();
  |                                     ^^^^^^^^^^^^^^^ private function
  |
note: the function `add_to_waitlist` is defined here
 --> src/lib.rs:3:9
  |
3 |         fn add_to_waitlist() {}
  |         ^^^^^^^^^^^^^^^^^^^^

error[E0603]: function `add_to_waitlist` is private
  --> src/lib.rs:12:30
   |
12 |     front_of_house::hosting::add_to_waitlist();
   |                              ^^^^^^^^^^^^^^^ private function
   |
note: the function `add_to_waitlist` is defined here
  --> src/lib.rs:3:9
   |
 3 |         fn add_to_waitlist() {}
   |         ^^^^^^^^^^^^^^^^^^^^

For more information about this error, try `rustc --explain E0603`.
error: could not compile `restaurant` (lib) due to 2 previous errors
```

- Now the error moves one step along the path: "function \`add_to_waitlist\` is private".
- `pub` on a module lets code see the module, not its contents. Each item inside keeps its own privacy.

`pub fn` as well, and a binary in the same package to call the library:

```console runnable
$ cat src/lib.rs
mod front_of_house {
    pub mod hosting {
        pub fn add_to_waitlist() {
            println!("added to the waitlist");
        }
    }
}

pub fn eat_at_restaurant() {
    // Absolute path
    crate::front_of_house::hosting::add_to_waitlist();

    // Relative path
    front_of_house::hosting::add_to_waitlist();
}
$ cat src/main.rs
fn main() {
    restaurant::eat_at_restaurant();
}
$ cargo run -q
added to the waitlist
added to the waitlist
```

- Every step of the path is now allowed: `front_of_house` because it is a sibling of `eat_at_restaurant`, `hosting` because it is `pub` and its parent is reachable, `add_to_waitlist` because it is `pub` and its ancestors are reachable.
- Both calls run, so the line prints twice.

The binary, `src/main.rs`, is another crate. From there, the path must pass through `front_of_house`:

```console runnable
$ cat src/main.rs
fn main() {
    restaurant::front_of_house::hosting::add_to_waitlist();
}
$ cargo build -q
error[E0603]: module `front_of_house` is private
 --> src/main.rs:2:17
  |
2 |     restaurant::front_of_house::hosting::add_to_waitlist();
  |                 ^^^^^^^^^^^^^^           --------------- function `add_to_waitlist` is not publicly re-exported
  |                 |
  |                 private module
  |
note: the module `front_of_house` is defined here
 --> src/lib.rs:1:1
  |
1 | mod front_of_house {
  | ^^^^^^^^^^^^^^^^^^

For more information about this error, try `rustc --explain E0603`.
error: could not compile `restaurant` (bin "restaurant") due to 1 previous error
```

- "module \`front_of_house\` is private". `front_of_house` is not `pub`, and `main` is not in `restaurant`'s root module or below it, so the first step fails.
- This is the first rule at work: `add_to_waitlist` is `pub`, but anything outside `crate::front_of_house` would need every ancestor to be reachable, and one is not.
- `restaurant::eat_at_restaurant` stays the way in: it is `pub` and its only ancestor is the crate root.

## Children see their ancestors

The rule runs one way. A module's descendants can use its private items:

```console runnable
$ cat src/lib.rs
fn deliver_order() {
    println!("order delivered");
}

mod back_of_house {
    fn cook_order() {
        println!("order cooked again");
    }

    pub fn fix_incorrect_order() {
        cook_order();
        crate::deliver_order();
    }
}

pub fn eat_at_restaurant() {
    back_of_house::fix_incorrect_order();
}
$ cat src/main.rs
fn main() {
    restaurant::eat_at_restaurant();
}
$ cargo run -q
order cooked again
order delivered
```

- `deliver_order` is a private function at the root. `fix_incorrect_order`, two levels down, calls it with `crate::deliver_order()`: the root is its ancestor, and private items of an ancestor are open to everything below it.
- `cook_order` is private to `back_of_house`, and `fix_incorrect_order` is in `back_of_house`, so it may call it too.

The parent cannot see into a child:

```console runnable
$ cat src/lib.rs
mod back_of_house {
    fn cook_order() {}
}

pub fn eat_at_restaurant() {
    back_of_house::cook_order();
}
$ cargo build -q
error[E0603]: function `cook_order` is private
 --> src/lib.rs:6:20
  |
6 |     back_of_house::cook_order();
  |                    ^^^^^^^^^^ private function
  |
note: the function `cook_order` is defined here
 --> src/lib.rs:2:5
  |
2 |     fn cook_order() {}
  |     ^^^^^^^^^^^^^^^

For more information about this error, try `rustc --explain E0603`.
error: could not compile `restaurant` (lib) due to 1 previous error
```

- "function \`cook_order\` is private": `eat_at_restaurant` is in `crate`, the parent of `back_of_house`, not inside it.
- The Book puts it this way: "child modules wrap and hide their implementation details, but the child modules can see the context in which they're defined."

## Public structs, private fields

`pub` on a struct makes the type public, not its fields. Each field gets its own `pub` or not. The Book's breakfast, where the customer picks the toast and the chef picks the fruit:

```console runnable
$ cat src/lib.rs
mod back_of_house {
    pub struct Breakfast {
        pub toast: String,
        seasonal_fruit: String,
    }

    impl Breakfast {
        pub fn summer(toast: &str) -> Breakfast {
            Breakfast {
                toast: String::from(toast),
                seasonal_fruit: String::from("peaches"),
            }
        }

        pub fn fruit(&self) -> &str {
            &self.seasonal_fruit
        }
    }
}

pub fn eat_at_restaurant() {
    // Order a breakfast in the summer with Rye toast.
    let mut meal = back_of_house::Breakfast::summer("Rye");
    // Change our mind about what bread we'd like.
    meal.toast = String::from("Wheat");
    println!("I'd like {} toast please", meal.toast);
    println!("The fruit today is {}", meal.fruit());
}
$ cargo run -q
I'd like Wheat toast please
The fruit today is peaches
```

- `pub struct Breakfast` can be named outside `back_of_house`. `pub toast` can be read and written there; `seasonal_fruit`, with no `pub`, cannot.
- `summer` is a public constructor. Code outside the module can't write a `Breakfast { … }` literal, since that means setting the private field, so it calls `summer`, which sets the fruit itself.
- `fruit(&self) -> &str` is a public getter: code outside can read the fruit, but only through a method the module chose to provide.

Writing the private field from outside:

```console runnable
$ sed -n 22,30p src/lib.rs
    // Order a breakfast in the summer with Rye toast.
    let mut meal = back_of_house::Breakfast::summer("Rye");
    // Change our mind about what bread we'd like.
    meal.toast = String::from("Wheat");
    println!("I'd like {} toast please", meal.toast);
    meal.seasonal_fruit = String::from("blueberries");
    println!("The fruit today is {}", meal.fruit());
}
$ cargo build -q
error[E0616]: field `seasonal_fruit` of struct `Breakfast` is private
  --> src/lib.rs:27:10
   |
27 |     meal.seasonal_fruit = String::from("blueberries");
   |          ^^^^^^^^^^^^^^ private field

For more information about this error, try `rustc --explain E0616`.
error: could not compile `restaurant` (lib) due to 1 previous error
```

[E0616](https://doc.rust-lang.org/error_codes/E0616.html), "field \`seasonal_fruit\` of struct \`Breakfast\` is private": `meal.seasonal_fruit` is a field access from `crate`, outside `back_of_house`.

Building the struct with a literal from outside:

```console runnable
$ sed -n 22,33p src/lib.rs
    // Order a breakfast in the summer with Rye toast.
    let mut meal = back_of_house::Breakfast {
        toast: String::from("Rye"),
        seasonal_fruit: String::from("blueberries"),
    };
    // Change our mind about what bread we'd like.
    meal.toast = String::from("Wheat");
    println!("I'd like {} toast please", meal.toast);
    println!("The fruit today is {}", meal.fruit());
}
$ cargo build -q
warning: associated function `summer` is never used
 --> src/lib.rs:8:16
  |
7 |     impl Breakfast {
  |     -------------- associated function in this implementation
8 |         pub fn summer(toast: &str) -> Breakfast {
  |                ^^^^^^
  |
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default

error[E0451]: field `seasonal_fruit` of struct `Breakfast` is private
  --> src/lib.rs:25:9
   |
23 |     let mut meal = back_of_house::Breakfast {
   |                    ------------------------ in this type
24 |         toast: String::from("Rye"),
25 |         seasonal_fruit: String::from("blueberries"),
   |         ^^^^^^^^^^^^^^ private field

For more information about this error, try `rustc --explain E0451`.
error: could not compile `restaurant` (lib) due to 1 previous error; 1 warning emitted
```

- [E0451](https://doc.rust-lang.org/error_codes/E0451.html), "field \`seasonal_fruit\` of struct \`Breakfast\` is private", now pointing at the literal.
- The warning is a side effect: with the literal, nothing calls `summer` any more.

So a struct with a private field can only be made inside its module, and outside code goes through the constructors the module offers. That is how a type keeps a rule about its data, such as an account balance that never goes negative.

An enum is the other way round:

```console runnable
$ cat src/lib.rs
mod back_of_house {
    pub enum Appetizer {
        Soup,
        Salad,
    }
}

pub fn eat_at_restaurant() {
    let orders = [back_of_house::Appetizer::Soup, back_of_house::Appetizer::Salad];
    for order in &orders {
        match order {
            back_of_house::Appetizer::Soup => println!("one soup"),
            back_of_house::Appetizer::Salad => println!("one salad"),
        }
    }
}
$ cargo run -q
one soup
one salad
```

- `pub enum Appetizer` makes the variants public too: `Soup` and `Salad` need no `pub` of their own.
- The Reference lists it as one of two exceptions to "everything is private": "Enum variants in a pub enum are also public by default." The Book's reason: "Enums aren't very useful unless their variants are public".

## pub with a scope

Plain `pub` means public to every module that can reach the item's parents, including other crates. Often an item should be shared inside the crate but kept out of its public API. The Reference lists four forms that limit `pub` to a scope:

- `pub(crate)` "makes an item visible within the current crate."
- `pub(super)` "makes an item visible to the parent module."
- `pub(in path)` "makes an item visible within the provided path", which must be an ancestor of the item.
- `pub(self)` "makes an item visible to the current module", the same as no `pub`.

`pub(crate)` shares a helper with the whole library, but not with the binary:

```console runnable
$ cat src/lib.rs
pub mod kitchen {
    pub(crate) fn order_count() -> u32 {
        3
    }

    pub fn status() -> String {
        format!("{} orders cooking", order_count())
    }
}

pub fn summary() -> String {
    format!("kitchen has {} orders", kitchen::order_count())
}
$ cat src/main.rs
fn main() {
    println!("{}", restaurant::summary());
    println!("{}", restaurant::kitchen::status());
}
$ cargo run -q
kitchen has 3 orders
3 orders cooking
```

- `kitchen` is `pub`, and `status` in it is `pub`: the binary calls `restaurant::kitchen::status()`.
- `order_count` is `pub(crate)`: `status` in the same module uses it, and so does `summary` at the root.

From the binary, the same function is private:

```console runnable
$ cat src/main.rs
fn main() {
    println!("{}", restaurant::kitchen::order_count());
}
$ cargo build -q
error[E0603]: function `order_count` is private
 --> src/main.rs:2:41
  |
2 |     println!("{}", restaurant::kitchen::order_count());
  |                                         ^^^^^^^^^^^ private function
  |
note: the function `order_count` is defined here
 --> src/lib.rs:2:5
  |
2 |     pub(crate) fn order_count() -> u32 {
  |     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

For more information about this error, try `rustc --explain E0603`.
error: could not compile `restaurant` (bin "restaurant") due to 1 previous error
```

- E0603, "function \`order_count\` is private". The binary is a different crate, and `pub(crate)` stops at the crate's edge.
- To any other crate, a `pub(crate)` item is exactly as hidden as a private one.

`pub(super)` shares an item with the parent module only:

```console runnable
$ cat src/lib.rs
pub mod front_of_house {
    pub mod hosting {
        pub(super) fn free_tables() -> u32 {
            4
        }
    }

    pub fn can_seat(party: u32) -> bool {
        party <= hosting::free_tables()
    }
}

pub fn tables_left() -> u32 {
    front_of_house::hosting::free_tables()
}
$ cargo build -q
error[E0603]: function `free_tables` is private
  --> src/lib.rs:14:30
   |
14 |     front_of_house::hosting::free_tables()
   |                              ^^^^^^^^^^^ private function
   |
note: the function `free_tables` is defined here
  --> src/lib.rs:3:9
   |
 3 |         pub(super) fn free_tables() -> u32 {
   |         ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

For more information about this error, try `rustc --explain E0603`.
error: could not compile `restaurant` (lib) due to 1 previous error
```

- `free_tables` is `pub(super)` in `hosting`, so `front_of_house`, its parent, may call it: `can_seat` does.
- `tables_left` is at the root, the parent's parent, so for it the function is private.

`pub(in path)` names the ancestor where visibility stops. Here `card_fee` is in `front_of_house::serving::payments`, and it is visible from `front_of_house` down:

```console runnable
$ cat src/lib.rs
pub mod front_of_house {
    pub mod serving {
        pub mod payments {
            pub(in crate::front_of_house) fn card_fee(cents: u32) -> u32 {
                cents / 50
            }
        }

        pub fn bill(cents: u32) -> u32 {
            cents + payments::card_fee(cents)
        }
    }

    pub mod hosting {
        pub fn quote(cents: u32) -> u32 {
            cents + crate::front_of_house::serving::payments::card_fee(cents)
        }
    }
}

pub fn fee_for(cents: u32) -> u32 {
    front_of_house::serving::payments::card_fee(cents)
}
$ cargo build -q
error[E0603]: function `card_fee` is private
  --> src/lib.rs:22:40
   |
22 |     front_of_house::serving::payments::card_fee(cents)
   |                                        ^^^^^^^^ private function
   |
note: the function `card_fee` is defined here
  --> src/lib.rs:4:13
   |
 4 |             pub(in crate::front_of_house) fn card_fee(cents: u32) -> u32 {
   |             ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

For more information about this error, try `rustc --explain E0603`.
error: could not compile `restaurant` (lib) due to 1 previous error
```

- `pub(in crate::front_of_house) fn card_fee` is visible in `front_of_house` and everything inside it.
- `serving::bill` uses it, as `pub(super)` would allow too. So does `hosting::quote`, which `pub(super)` would not: `hosting` is not the parent of `payments`, but it is inside `front_of_house`.
- `fee_for` at the root is outside `front_of_house`, so for it `card_fee` is private.

Without `fee_for`, the library builds, and both the bill and the quote add the fee:

```console runnable
$ cat src/main.rs
fn main() {
    println!("bill {}", restaurant::front_of_house::serving::bill(1000));
    println!("quote {}", restaurant::front_of_house::hosting::quote(1000));
}
$ cargo run -q
bill 1020
quote 1020
```

The path must be an ancestor of the item. `hosting` is a sibling branch, not on the way up from `payments`:

```console runnable
$ grep -n card_fee src/lib.rs
4:            pub(in crate::front_of_house::hosting) fn card_fee(cents: u32) -> u32 {
10:            cents + payments::card_fee(cents)
16:            cents + crate::front_of_house::serving::payments::card_fee(cents)
$ cargo build -q
error[E0742]: visibilities can only be restricted to ancestor modules
 --> src/lib.rs:4:20
  |
4 |             pub(in crate::front_of_house::hosting) fn card_fee(cents: u32) -> u32 {
  |                    ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

For more information about this error, try `rustc --explain E0742`.
error: could not compile `restaurant` (lib) due to 1 previous error
```

[E0742](https://doc.rust-lang.org/error_codes/E0742.html), "visibilities can only be restricted to ancestor modules". Visibility can be narrowed along the item's own line of parents, never moved to some other part of the tree.

## A public item and a private type

A `pub` struct inside a private module is a subtle case. Here the module `tickets` is private, its `Ticket` is `pub`, and the public `next_ticket` returns one:

```console runnable
$ cat src/lib.rs
mod tickets {
    pub struct Ticket {
        pub table: u32,
    }
}

pub fn next_ticket() -> tickets::Ticket {
    tickets::Ticket { table: 7 }
}
$ cat src/main.rs
fn main() {
    let ticket = restaurant::next_ticket();
    println!("table {}", ticket.table);
}
$ cargo run -q
table 7
```

- It builds and runs. The binary can't write `restaurant::tickets::Ticket`, since `tickets` is private, but it can hold the value that `next_ticket` returns and read its `pub` field.
- The `pub` on `Ticket` says the type itself may go anywhere; the private module only hides the path to it.

Make the type `pub(crate)`, and a public function now hands out a value of a type outside crates may not use:

```console runnable
$ cargo build -q
warning: type `Ticket` is more private than the item `next_ticket`
 --> src/lib.rs:7:1
  |
7 | pub fn next_ticket() -> tickets::Ticket {
  | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ function `next_ticket` is reachable at visibility `pub`
  |
note: but type `Ticket` is only usable at visibility `pub(crate)`
 --> src/lib.rs:2:5
  |
2 |     pub(crate) struct Ticket {
  |     ^^^^^^^^^^^^^^^^^^^^^^^^
  = note: `#[warn(private_interfaces)]` on by default

warning: field `table` is never read
 --> src/lib.rs:3:13
  |
2 |     pub(crate) struct Ticket {
  |                       ------ field in this struct
3 |         pub table: u32,
  |             ^^^^^
  |
  = note: `#[warn(dead_code)]` (part of `#[warn(unused)]`) on by default

error: type `restaurant::tickets::Ticket` is private
 --> src/main.rs:2:18
  |
2 |     let ticket = restaurant::next_ticket();
  |                  ^^^^^^^^^^^^^^^^^^^^^^^^^ private type

error: type `restaurant::tickets::Ticket` is private
 --> src/main.rs:3:26
  |
3 |     println!("table {}", ticket.table);
  |                          ^^^^^^ private type

error: could not compile `restaurant` (bin "restaurant") due to 2 previous errors
```

- The warning "type \`Ticket\` is more private than the item \`next_ticket\`" is the `private_interfaces` lint, warned by default. It points at both sides: `next_ticket` is reachable at `pub`, `Ticket` only at `pub(crate)`.
- The binary's uses are errors without a code, "type \`restaurant::tickets::Ticket\` is private", at the call and at the field read.
- "field \`table\` is never read" follows from the same change: inside the library nobody reads `table`, and no other crate may.
- The fix is to make the type as public as the functions that return it, or to make those functions as private as the type.

## Check yourself

```quiz
id: privacy-rules
question: "`mod a { pub mod b { pub fn f() {} } }` is in `src/lib.rs` of the package `menu`. Which call compiles?"
options:
  - text: "`a::b::f()` from a function at the root of the same crate"
    correct: true
  - text: "`menu::a::b::f()` from the package's `src/main.rs`"
    why: "`a` is private, and the binary is another crate: E0603, module `a` is private."
  - text: "Both, since `f` is `pub`"
    why: "A public item is only reachable when every ancestor is reachable from the caller."
explain: "From the root, `a` is a private item of the caller's own module, so it is allowed; `b` and `f` are `pub`. From another crate, the private `a` blocks the path."
```

```quiz
id: child-and-parent
question: "Which of these is allowed?"
options:
  - text: "A function in a child module calls a private function of its parent"
    correct: true
  - text: "A function in a parent module calls a private function of its child"
    why: "Private items are open to their own module and its descendants; the parent is neither: E0603."
  - text: "A function in a sibling module calls a private function of the other sibling"
    why: "A sibling is not inside the other module, so its private items are hidden: E0603."
explain: "Privacy flows down: a module's private items are visible to everything inside it, and to nothing outside it."
```

```quiz
id: struct-fields
question: "`pub struct Point { pub x: i32, y: i32 }` is in a module `geo`. What can code outside `geo` do?"
options:
  - text: "Read and write `p.x`, but neither read `p.y` nor write a `geo::Point { x: 1, y: 2 }` literal"
    correct: true
  - text: "Everything, since the struct is `pub`"
    why: "`pub` on the struct does not make its fields public; `y` stays private."
  - text: "Build it with a literal, but not read `y`"
    why: "A literal sets every field, including the private `y`: E0451."
explain: "Fields are private by default even in a public struct, so outside code needs the module's constructors and getters for the private ones."
```

```quiz
id: enum-variants
question: "Why can code outside a module write `kitchen::Order::Pickup` when `pub enum Order { Pickup, Delivery }` has no `pub` on its variants?"
options:
  - text: "The variants of a public enum are public by default"
    correct: true
  - text: "Enum variants are always public, even in a private enum"
    why: "In a private enum the whole type, variants included, is hidden from outside its module."
  - text: "It can't; each variant needs `pub`"
    why: "Variants can't take `pub` at all; they share the enum's visibility."
explain: "Variants are the whole point of an enum, so the Reference makes them public with the enum, one of the two exceptions to everything being private."
```

```quiz
id: scoped-pub
question: "`fn card_fee` is in `crate::front_of_house::serving::payments`. Which visibility lets `crate::front_of_house::hosting::quote` call it, but not a function at the crate root?"
options:
  - text: "`pub(in crate::front_of_house)`"
    correct: true
  - text: "`pub(super)`"
    why: "That reaches `serving`, the parent of `payments`, but not `hosting`."
  - text: "`pub(crate)`"
    why: "That reaches the whole crate, the root included."
explain: "`pub(in path)` names the ancestor where visibility stops; everything inside `front_of_house` can see it, the root cannot."
```

```quiz
id: private-interfaces
question: "A library has `pub fn next_ticket() -> tickets::Ticket` where `Ticket` is `pub(crate)`. What happens?"
options:
  - text: "The library warns — the type is more private than the item, from the `private_interfaces` lint — and another crate calling the function is an error, because the type it hands back is private to the library"
    correct: true
  - text: "The library fails to compile: a public function may not name a `pub(crate)` type"
    correct: false
  - text: "Both compile: the caller can hold the value without being able to name its type"
    correct: false
  - text: "The function is silently demoted to `pub(crate)`"
    correct: false
explain: "The fix is to make the type as public as the functions that return it, or those functions as private as the type. A `pub` type inside a private module is the case that does work: the module hides the path, not the type."
```

```command
id: explain-e0603
question: Ask the compiler to explain E0603, the error for using a private item.
accept: [rustc --explain E0603]
pattern: '^rustc --explain E0603$'
placeholder: rustc …
```

## Practice

```task
id: open-the-kitchen
title: Open the kitchen, just enough
goal: |
  `~/lab/crates/bakery` does not build: `order` at the crate root can't call `kitchen::prepare`, and `prepare` can't call `oven::bake`, because both functions are private. Make them visible as far as needed and no further: give each a `pub` with a scope, such as `pub(super)` or `pub(crate)`, not a plain `pub`, and keep the modules `kitchen` and `oven` private. The program must print `baked bread` and `baked rolls`.
hints:
  - "Read the errors: each names a function and the path that can't reach it."
  - "`bake` is called from `kitchen`, the parent of `oven`; `prepare` is called from the crate root, the parent of `kitchen`."
  - "`pub(super)` on both is the narrowest visibility that works; `pub(crate)` works too."
folder: /home/learner/lab/crates/bakery
setup: |
  @include shared/privacy.sh
checks:
  - name: cargo run prints both orders
    run: sy-run /home/learner/lab/crates/bakery
    expect: |
      baked bread
      baked rolls
  - name: neither function is plain pub
    run: grep -c -E 'pub fn (bake|prepare)' /home/learner/lab/crates/bakery/src/lib.rs
    expect: "0"
  - name: the modules stay private
    run: grep -c -E 'pub(\(.*\))? mod' /home/learner/lab/crates/bakery/src/lib.rs
    expect: "0"
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/bakery
    expect: ok
solution: |
  cd /home/learner/lab/crates/bakery
  cat > src/lib.rs <<'RS'
  mod kitchen {
      mod oven {
          pub(super) fn bake(item: &str) -> String {
              format!("baked {item}")
          }
      }

      pub(super) fn prepare(item: &str) -> String {
          oven::bake(item)
      }
  }

  pub fn order(item: &str) -> String {
      kitchen::prepare(item)
  }
  RS
  cargo build
```

```task
id: guard-the-balance
title: Guard the balance
goal: |
  In `~/lab/crates/accounts`, `Account`'s `balance` field is `pub`, so `main` takes money that `withdraw` refused, and the account ends at `-150`. Make `balance` private, so that only `deposit` and `withdraw` can change it. Code outside `bank` then can't build an `Account` or read its balance, so add a constructor `pub fn new(owner: &str) -> Account` that starts at 0, and a getter `pub fn balance(&self) -> i64`. Update `main` to use them and to drop the line that takes the money anyway. It must print the refusal and then `ana: 100`. `owner` stays `pub`.
hints:
  - "Remove `pub` from `balance` and build: the errors in `main` are E0451, at the literal, and E0616, at each use of the field."
  - "Inside `impl Account`, `Account { owner: owner.to_string(), balance: 0 }` is allowed: the impl is in `bank`."
  - "In `main`: `accounts::bank::Account::new(\"ana\")`, and `account.balance()` with parentheses."
folder: /home/learner/lab/crates/accounts
setup: |
  @include shared/privacy.sh
checks:
  - name: cargo run refuses the overdraft and keeps 100
    run: sy-run /home/learner/lab/crates/accounts
    expect: |
      insufficient funds: balance 100, asked 250
      ana: 100
  - name: balance is not a public field
    run: grep -c 'pub balance' /home/learner/lab/crates/accounts/src/lib.rs
    expect: "0"
  - name: other crates use new, deposit, withdraw and balance
    run: |
      sy-test /home/learner/lab/crates/accounts <<'RS'
      #[test]
      fn starts_empty_and_refuses_an_overdraft() {
          let mut account = accounts::bank::Account::new("bo");
          assert_eq!(account.owner, "bo");
          assert_eq!(account.balance(), 0);
          account.deposit(40);
          assert!(account.withdraw(50).is_err());
          assert_eq!(account.balance(), 40);
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/accounts
    expect: ok
solution: |
  cd /home/learner/lab/crates/accounts
  cat > src/lib.rs <<'RS'
  pub mod bank {
      pub struct Account {
          pub owner: String,
          balance: i64,
      }

      impl Account {
          pub fn new(owner: &str) -> Account {
              Account {
                  owner: owner.to_string(),
                  balance: 0,
              }
          }

          pub fn balance(&self) -> i64 {
              self.balance
          }

          pub fn deposit(&mut self, amount: i64) {
              self.balance += amount;
          }

          pub fn withdraw(&mut self, amount: i64) -> Result<(), String> {
              if amount > self.balance {
                  return Err(format!(
                      "insufficient funds: balance {}, asked {amount}",
                      self.balance
                  ));
              }
              self.balance -= amount;
              Ok(())
          }
      }
  }
  RS
  cat > src/main.rs <<'RS'
  fn main() {
      let mut account = accounts::bank::Account::new("ana");
      account.deposit(100);
      if let Err(e) = account.withdraw(250) {
          println!("{e}");
      }
      println!("{}: {}", account.owner, account.balance());
  }
  RS
  cargo build
```

```task
id: keep-pricing-in-the-crate
title: Keep pricing in the crate
goal: |
  In `~/lab/crates/shop`, `checkout::pricing` is a helper that both `checkout` and `receipt` use. It is `pub`, so any crate that depends on `shop` can call `shop::checkout::pricing::with_tax` and come to rely on it. Make `pricing` visible inside the `shop` crate only. `checkout::total` and `receipt::line` stay public, and the program prints the same three lines.
hints:
  - "Try a private `mod pricing` first, and read whose call breaks: `receipt` is not inside `checkout`."
  - "The module needs a visibility that covers the whole crate but stops at its edge."
  - "`pub(crate) mod pricing`, and `with_tax` inside it can stay `pub`: it is reachable only as far as its module is."
folder: /home/learner/lab/crates/shop
setup: |
  @include shared/privacy.sh
checks:
  - name: cargo run prints the receipt and the total
    run: sy-run /home/learner/lab/crates/shop
    expect: |
      tea: 3.00
      cake: 4.80
      total: 780
  - name: another crate can't reach pricing
    run: |
      sy-test /home/learner/lab/crates/shop <<'RS' | grep -q E0603 && echo private || echo "pricing is still reachable"
      #[test]
      fn reaches_pricing() {
          assert_eq!(shop::checkout::pricing::with_tax(100), 120);
      }
      RS
    expect: private
  - name: total and line stay public
    run: |
      sy-test /home/learner/lab/crates/shop <<'RS'
      #[test]
      fn public_api() {
          assert_eq!(shop::checkout::total(&[100, 200]), 360);
          assert_eq!(shop::receipt::line("tea", 250), "tea: 3.00");
      }
      RS
    expect: ok
  - name: Clippy and rustfmt are clean
    run: sy-lint /home/learner/lab/crates/shop
    expect: ok
solution: |
  cd /home/learner/lab/crates/shop
  sed -i 's/^    pub mod pricing {/    pub(crate) mod pricing {/' src/lib.rs
  cargo build
```
