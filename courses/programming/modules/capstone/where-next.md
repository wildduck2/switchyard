---
id: where-next
title: Where to go next
summary: "You can program now. This last lesson takes stock of what you can do, shows the same ideas in two other tools, the shell and SQL, where the tracker's report is one line, and maps what you might want to build next to the course in the catalog that teaches it."
minutes: 25
objectives:
  - Say what you can now do, in the words of the ideas this course taught
  - Recognize the tracker's ideas in the shell and in SQL
  - Choose the next course in the catalog for what you want to build
sources:
  - title: GNU Coreutils, uniq invocation
    url: https://www.gnu.org/software/coreutils/manual/html_node/uniq-invocation.html
  - title: The GNU Awk User's Guide, Getting Started with awk
    url: https://www.gnu.org/software/gawk/manual/html_node/Getting-Started.html
  - title: SQLite, The SELECT statement
    url: https://www.sqlite.org/lang_select.html
resources:
  - title: The Missing Semester of Your CS Education
    url: https://missing.csail.mit.edu/
    kind: guide
    note: The shell, editors, Git and debugging, the tools around programming that courses tend to skip.
  - title: Teach Yourself Programming in Ten Years
    url: https://norvig.com/21-days.html
    kind: article
    note: A short essay on how long getting good takes, and what to do along the way.
---

## You can program

At the start of this course, a program was a mystery and a terminal was a blank window. Now you have built a tool that someone could use every week: it reads what they type, checks it, keeps their records in a file, refuses bad input with a message they can act on, adds up their spending, and proves all of that with tests. Look at what went into it:

| In the tracker | The idea, and where you learned it |
| --- | --- |
| amounts in cents, never `f64` | how numbers are stored, [[how-computers-store-data]] |
| `Category`, `Date`, `Entry` | enums and structs, [[enums-and-options]] and [[structs]] |
| `parse_amount`, `Date::parse`, `parse_line` | text, [[text]], and errors as values, [[errors-as-values]] |
| the totals by month and category | maps, [[maps-and-sets]] |
| `remove(&mut entries, number)` | borrowing to change, [[memory-and-ownership]] |
| the spec, the plan, the examples tables | the design recipe, [[problem-solving]] |
| every function's tests, written first | [[testing]] |
| `budget.txt`, the arguments, exit code 1 | [[input-and-output]] |
| five modules, a library and a thin `main` | [[organizing-code]] |

Those ideas are not Rust's. Every language has numbers that are not exact, records with named fields, lists, maps, errors, files and tests; only the spelling changes. That is why this course taught them first, and why the next language is far easier than the first.

## The same ideas, other tools

The tracker's report adds up amounts by category. Here is the same kind of question asked in two other tools, on the file the Reports lesson left: rent, a bus fare, and two food entries.

In the **shell**, the subject of the Linux course, small programs that each do one job are joined with `|` into a **shell pipeline**, as in [[input-and-output]]: each takes the last one's output as its input. **`cut`** takes fields out of each line: `-d,` says the fields are separated by commas, and `-f2` takes field 2, the category. `sort` puts equal lines next to each other, and **`uniq -c`** counts each run of equal lines:

```console runnable
$ cd ~/lab/capstone/budget
$ cut -d, -f2 budget.txt | sort | uniq -c
      2 food
      1 rent
      1 transport
```

**awk** is a small language made for files of fields. This line splits each line at commas (`-F,`) and adds field 3, `$3`, the amount, to a total kept for field 2, `$2`, the category. `END { ... }` runs once after the last line and prints every total with `printf`, where `%.2f` is a number with two decimal places. Then `sort` puts the lines in order:

```console runnable
$ awk -F, '{ total[$2] += $3 } END { for (c in total) printf "%s %.2f\n", c, total[c] }' budget.txt | sort
food 32.50
rent 650.00
transport 2.75
```

`total[$2]` is a map, the same idea as `totals.entry(entry.category)`, and `+=` adds to it. One line instead of a module, and good for a quick answer at the terminal. It also keeps its numbers as decimals in binary, so on a big enough file the cents drift, the problem [[how-computers-store-data]] showed and the tracker's cents avoid.

In **SQL**, the language for asking a database questions and the subject of the SQL course, the entries would be rows in a table, and the report by category is one query:

```sql
SELECT category, SUM(cents) FROM entries GROUP BY category ORDER BY category;
```

**`GROUP BY`** makes one group per category, `SUM` adds up each group, and `ORDER BY` sorts them: the `BTreeMap` and its loop, in one line. A database also does what `load` and `save` do, for millions of rows and many people at once. The SQL course's [Grouping and aggregates](#/learn/sql/grouping-and-aggregates) module is this query and everything around it.

## Where to go next

Pick by what you want to build. Every course below starts from what you know now.

| You want to | Take | Start at |
| --- | --- | --- |
| go deeper into Rust: ownership in full, traits, closures, threads, async | the [Rust course](#/learn/rust) | [Ownership](#/learn/rust/ownership), its third module; the two before it repeat this course, faster |
| build command-line tools like the tracker, for real | the Rust course's [Project: minigrep](#/learn/rust/project-minigrep) and [Capstone: a command-line tool](#/learn/rust/capstone-cli) | after its Testing module |
| keep data in a real database instead of a text file | the [SQL course](#/learn/sql) | [Getting started](#/learn/sql/getting-started) |
| build for the web, in the language browsers run | the [TypeScript course](#/learn/typescript) | [Running TypeScript](#/learn/typescript/running-typescript) |
| feel at home in the terminal, and write scripts | the [Linux course](#/learn/linux-and-networking) | [Getting started](#/learn/linux-and-networking/getting-started), then [Text processing](#/learn/linux-and-networking/text-processing) |
| keep every version of your code, and share it | the [Git course](#/learn/git-and-ci) | [Getting started](#/learn/git-and-ci/getting-started) |
| run your program the same way on any machine | the [Docker course](#/learn/docker) | [Containers from zero](#/learn/docker/containers-from-zero) |

If you are unsure, take Git next, whatever else you take: your tracker has been a Git repository since `cargo new` made it, and the Git course shows you how to keep its history and put it online. Then the Rust course, starting at Ownership, which picks up exactly where [[memory-and-ownership]] stopped.

## Grow the tracker

The best practice is a program you care about. Version 1's spec listed what it leaves out; each is a version 2 feature, and each goes the same way the whole tracker did: write the spec's new lines and examples, write the tests, then the code, then check it from the terminal.

- `budget report 2026-11`: the report for one month only.
- A budget per category, set with `budget limit food 300`, and a warning when a month passes it.
- Money coming in as well as going out, with a balance.
- `budget edit 2` to change an entry in place.
- The months' real lengths, so `2026-02-30` is refused.

The checks are gone after this lesson, but your tests are not: they are the checks now.

## Check yourself

````quiz
id: uniq-count
question: |
  `budget.txt` holds these four lines:

  ```text
  2026-11-01,rent,650.00,November rent
  2026-11-04,transport,2.75,
  2026-10-28,food,20.00,Market
  2026-11-03,food,12.50,Lunch with Sam
  ```

  What does `cut -d, -f2 budget.txt | sort | uniq -c` print?
shuffle: false
options:
  - text: "`2 food`, `1 rent` and `1 transport`, each count on the right of a few spaces"
    correct: true
  - text: "`1 rent`, `1 transport` and `2 food`, in the order of the file"
    why: "`sort` runs before `uniq`, so the lines come out in sorted order, and `food` is first."
  - text: "`1 rent`, `1 transport`, `1 food` and `1 food`"
    why: "`uniq -c` counts a run of equal lines next to each other as one; `sort` put the two `food` lines together."
explain: "`cut` picks a field, `sort` groups equal lines, `uniq -c` counts each group: a map's count, as a pipeline."
````

````quiz
id: recap-count
question: |
  This program uses ideas from all over the course. What does it print?

  ```rust
  use std::collections::BTreeMap;

  fn main() {
      let lines = ["2026-11-01,rent,650.00,", "2026-11-03,food,12.50,Lunch", "2026-10-28,food,20.00,"];
      let mut count: BTreeMap<&str, u32> = BTreeMap::new();
      for line in lines {
          let fields: Vec<&str> = line.splitn(4, ',').collect();
          *count.entry(fields[1]).or_insert(0) += 1;
      }
      println!("{count:?}");
  }
  ```
shuffle: false
options:
  - text: "`{\"food\": 2, \"rent\": 1}`"
    correct: true
  - text: "`{\"rent\": 1, \"food\": 2}`"
    why: "A `BTreeMap` gives its keys in sorted order, and `food` sorts before `rent`."
  - text: "`{\"food\": 3250, \"rent\": 65000}`"
    why: "Each entry adds 1, not its amount: this counts entries, as `uniq -c` does."
explain: "The same answer as the shell pipeline, in the language you know: split, take the field, count in a map."
````

```quiz
id: next-for-data
question: You want the tracker's records to live in a database that several people can use at once. Which course is the next step?
options:
  - text: The SQL course
    correct: true
  - text: The Docker course
    why: "Docker runs programs in containers, which helps you ship the tracker. Storing and querying the records is what SQL does."
  - text: The Rust course's Concurrency module
    why: "Threads let one program do several things at once. Many people sharing data safely is a database's job."
explain: "A database does what `load`, `save` and the report do, at any size; the SQL course starts from zero."
```

```quiz
id: same-ideas
question: Why does this course say the next language will be far easier than the first?
options:
  - text: The ideas, such as values, types, decisions, loops, functions, lists, maps, errors and tests, are the same in every language; only their spelling changes
    correct: true
  - text: Every language is Rust underneath
    why: "Languages differ a great deal under the surface, but they all give you the same ideas to build with."
  - text: The compiler will be the same
    why: "Each language has its own compiler or interpreter. What carries over is how you think about a problem."
explain: "You learned to program, in Rust. Learning another language is learning its spelling of ideas you already have."
```

````mistakes
- **`cut` without `-d,`.** Without it, `cut` splits at tabs, which the file has none of, so every line comes out whole, and each whole line is counted once:

  ```console
  $ cut -f2 budget.txt | sort | uniq -c
        1 2026-10-28,food,20.00,Market
        1 2026-11-01,rent,650.00,November rent
        1 2026-11-03,food,12.50,Lunch with Sam
        1 2026-11-04,transport,2.75,
  ```

- **awk without `-F,`.** awk then splits at spaces, so `$2` and `$3` are words from the notes, or nothing at all. It reports no error, only totals that are wrong:

  ```console
  $ awk '{ total[$2] += $3 } END { for (c in total) printf "%s %.2f\n", c, total[c] }' budget.txt | sort
   0.00
  rent 0.00
  with 0.00
  ```

  Where your tracker refuses a line it cannot read, awk guesses and goes on. That is why a quick one-liner is fine for a look, and your tests are what you trust.
- **Running the pipeline in another folder.** `cut` says the file is not there, and the pipeline still ends with exit code 0, because the exit code of a pipeline is the last command's, `uniq`'s:

  ```console
  $ cd ~
  $ cut -d, -f2 budget.txt | sort | uniq -c
  cut: budget.txt: No such file or directory
  $ echo $?
  0
  ```

  `cd ~/lab/capstone/budget` first, where the tracker keeps its file.
- **Starting the next course from its very first lesson when it repeats what you know.** The table's last column says where to start. Skim what comes before it; do not skip a module whose words you cannot explain.
````

```checklist
id: next-steps
title: Your next steps
intro: Tick each one when you have done it. There is nothing to check but your own word.
items:
  - id: run-it
    text: Run your tracker once more, `cargo run -q -- report` in `~/lab/capstone/budget`, and read what it says.
  - id: pick
    text: Pick your next course from the table, and open the module its last column names.
  - id: version-two
    text: Write the spec lines for one version 2 feature from the list, with its examples, before any code.
```

## Words from this lesson

- **shell pipeline**: commands joined with `|`, each taking the last one's output as its input.
- **`cut`**: a command that takes fields out of each line, split at a character you choose.
- **`uniq -c`**: a command that counts each run of equal lines.
- **awk**: a small language for files of fields, good for one-line answers at the terminal.
- **SQL**: the language for asking a database questions, such as totals by group.
- **`GROUP BY`**: SQL's way of making one group per value and adding up each group.
