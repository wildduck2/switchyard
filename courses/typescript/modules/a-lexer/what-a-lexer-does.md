---
id: what-a-lexer-does
title: "What a lexer does"
summary: "Before a language can run a line of code it has to stop treating the source as a flat string of characters and start seeing it as a sequence of meaningful pieces — keywords, names, numbers, punctuation — and the lexer is the stage that does exactly that, turning text into a stream of tokens the parser can then shape into a tree. This lesson places lexing in the wider pipeline, shows with a real run why splitting on whitespace is not good enough, and sets the target the rest of the module builds: a hand-written tokeniser for a small SQL dialect."
minutes: 22
objectives:
  - "Define a token and explain what a lexer produces"
  - "Place lexing between raw source and parsing in a language pipeline"
  - "Show why `String.split` is not a lexer"
  - "Read a source string as the token stream it stands for"
  - "Name the SQL subset this module's lexer will handle"
sources:
  - title: "Crafting Interpreters: Scanning"
    url: https://craftinginterpreters.com/scanning.html
  - title: "Wikipedia: Lexical analysis"
    url: https://en.wikipedia.org/wiki/Lexical_analysis
  - title: "MDN: String.prototype.split"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/String/split
resources:
  - title: "Crafting Interpreters: A Map of the Territory"
    url: https://craftinginterpreters.com/a-map-of-the-territory.html
    kind: reference
    note: "The chapter that lays out the whole scanning-parsing-evaluating pipeline this module follows, with the vocabulary every later lesson leans on."
  - title: "Wikipedia: Lexical token"
    url: https://en.wikipedia.org/wiki/Lexical_analysis#Lexical_token_and_lexical_tokenization
    kind: reference
    note: "A one-screen definition of a token and the distinction between a lexeme (the raw text) and the token type the lexer assigns it."
---

## A program is not a string

To you, `SELECT name FROM users` is four words with meaning. To the runtime it starts life as something far dumber: a flat sequence of 23 characters — `S`, `E`, `L`, `E`, `C`, `T`, a space, and so on. Nothing in that sequence says where one word ends and the next begins, which words are keywords and which are names, or that `>=` is a single operator rather than two symbols. Every language that runs text has to bridge that gap, and it does it in stages. The first stage is the **lexer**.

A lexer (also called a *scanner* or *tokeniser*) reads the source left to right and groups the characters into **tokens** — the smallest pieces that still mean something. `SELECT` becomes one keyword token; `name` becomes one identifier token; `>=` becomes one operator token. The lexer throws away what does not matter (the spaces between words, usually) and keeps what does, tagging each piece with a **type** so later stages can reason about kinds of thing instead of raw letters.

Here is the pipeline the rest of this part of the course builds, stage by stage:

```text
source text   -->  lexer  -->  tokens  -->  parser  -->  syntax tree  -->  evaluator  -->  result
"SELECT name          [Select, Ident,         (a SELECT with            (rows)
 FROM users"           From, Ident, EOF]        one column)
```

This module builds the first arrow: **source text to tokens**. The [[a-parser]] module takes the token stream and builds the tree; [[evaluating-the-ast]] walks the tree and produces an answer. Splitting the work this way is the whole trick — the parser never has to think about whitespace or how a number is spelled, because by the time it runs, those decisions are already made and frozen into tokens.

## Why not just split on spaces?

The job sounds like it might be one line. JavaScript already splits a string into pieces:

```console runnable
$ cd ~/lab/a-lexer/intro

$ cat > naive.ts <<'EOF'
console.log("SELECT name FROM users".split(" "))
console.log("SELECT age FROM users WHERE age>=18".split(" "))
console.log("SELECT 'two words' FROM t".split(" "))
EOF

$ tsx naive.ts
[ 'SELECT', 'name', 'FROM', 'users' ]
[ 'SELECT', 'age', 'FROM', 'users', 'WHERE', 'age>=18' ]
[ 'SELECT', "'two", "words'", 'FROM', 't' ]
```

The first line looks fine, and that is the trap — a happy example hides the problem. The next two show why `split` is not a lexer:

- `age>=18` comes back as **one** piece. There were no spaces around `>=`, so splitting on spaces never separated the name, the operator, and the number. A real query lets you write `age>=18` or `age >= 18` and mean the same thing; the lexer has to see three tokens either way.
- `'two words'` comes back as **two** pieces, `'two` and `words'`, because the space inside the quotes is not a separator — it is part of a string value. `split` cannot know that; it has no idea a quote opens a region where spaces stop meaning "break here."

A lexer gets both right because it does not split on a delimiter — it walks the input character by character and decides, at each step, what kind of token is starting. A letter begins an identifier or keyword; a digit begins a number; a quote begins a string and suspends the usual rules until the closing quote; `>` begins an operator that might be `>` or `>=` depending on the next character. That per-character decision is the work the next four lessons build.

## The tokens we are aiming for

By the end of this module, running the finished lexer on `SELECT name, age FROM users WHERE age >= 18` produces this:

```console
Select  "SELECT"
Ident   "name"
Comma   ","
Ident   "age"
From    "FROM"
Ident   "users"
Where   "WHERE"
Ident   "age"
GtEq    ">="
Number  "18"
EOF     ""
```

Read the two columns. The left is each token's **type** — `Select`, `Ident`, `Comma`, and so on — a fixed, closed set of kinds. The right is its **text**, the exact slice of source it came from: the keyword keeps its original `"SELECT"`, the identifier keeps `"name"`, the operator is the two characters `">="`. The last token, `EOF`, is one the source never contained — the lexer adds it to mark *end of input*, so the parser always has a definite "nothing more" signal instead of running off the end of an array.

That closed set of types is the SQL subset this whole part of the course handles: the keywords `SELECT`, `FROM`, `WHERE`, `AND`, `OR`; identifiers, numbers, and single-quoted strings; the punctuation `*`, `,`, `(`, `)`; and the comparison operators `=`, `!=`, `<`, `>`, `<=`, `>=`. Small, but enough to lex, parse, and run a real query — and enough to meet every problem a bigger language's lexer has.

```quiz
id: wld-what-is-a-token
question: "What is a token, in the sense a lexer produces?"
options:
  - text: "A small piece of the source tagged with a type — a keyword, a name, a number, an operator"
    correct: true
  - "A single character of the source"
  - "A node in the parse tree"
  - "A compiled machine instruction"
explain: "A token groups one or more characters (`SELECT`, `name`, `>=`) into one meaningful unit and labels it with a type. It sits below the parse tree (the parser builds that from tokens) and above individual characters (the lexer groups characters into tokens)."
```

```quiz
id: wld-why-not-split
question: "Why can `\"SELECT age FROM t WHERE age>=18\".split(\" \")` not serve as a lexer?"
options:
  - text: "It leaves `age>=18` as one piece (no spaces to split on) and would split a quoted string that contains a space"
    correct: true
  - "It is too slow for large inputs"
  - "`split` is not available in TypeScript's standard library"
  - "It returns a string instead of an array"
explain: "Splitting on a space separator cannot see token boundaries that are not spaces (`age>=18` stays glued) and wrongly separates spaces that are inside a string literal. A lexer decides boundaries character by character, not by a fixed delimiter."
```

## Mistakes

```mistakes
- **Thinking the lexer understands grammar.** It does not. A lexer knows `SELECT` is a keyword and `>=` is an operator, but it has no idea whether they appear in a sensible order. "Is this a valid query?" is the parser's question; the lexer only chops the text into labelled pieces.
- **Reaching for a regex `split` or one big regular expression.** It feels shorter and handles the easy cases, then falls apart on strings-with-spaces, two-character operators, and position tracking. A hand-written character scanner is longer but it is the thing that actually works, and it is what this module teaches.
- **Forgetting the end-of-input token.** The source never contains `EOF`, but the parser needs a definite end marker so it is not forever checking array lengths. The lexer's job includes appending it.
- **Confusing a token's type with its text.** `SELECT` and `select` can be the *same* token type (a keyword) while keeping *different* text. The type is the category; the text is the exact characters. Both travel on every token, for different reasons.
```

## Practice

```task
id: wld-split-falls-short
title: Show that splitting on spaces is not lexing
goal: |
  Work in `~/lab/a-lexer/intro`. Write `split.ts` that takes the query
  `SELECT age FROM t WHERE age>=18`, splits it on runs of whitespace with
  `.split(/\s+/)`, and prints each resulting piece on its own line (use
  `.join("\n")`).

  Running it with `tsx split.ts` must show `age>=18` as a single line — proof
  that whitespace splitting glues the name, operator, and number into one piece
  a real lexer would have to separate.
setup: |
  mkdir -p /home/learner/lab/a-lexer/intro
hints:
  - "`/\\s+/` matches one or more whitespace characters."
  - 'Print the array with `console.log(pieces.join("\n"))` so each piece is its own line.'
  - "The last piece will be the glued `age>=18`."
checks:
  - name: The glued operator survives as one piece
    run: 'cd /home/learner/lab/a-lexer/intro && tsx split.ts | grep -qx "age>=18" && echo ok'
    expect: ok
  - name: SELECT is separated out
    run: 'cd /home/learner/lab/a-lexer/intro && tsx split.ts | grep -qx "SELECT" && echo ok'
    expect: ok
solution: |
  cd ~/lab/a-lexer/intro
  cat > split.ts <<'EOF'
  const query = "SELECT age FROM t WHERE age>=18"
  const pieces = query.split(/\s+/)
  console.log(pieces.join("\n"))
  EOF
  tsx split.ts
```
