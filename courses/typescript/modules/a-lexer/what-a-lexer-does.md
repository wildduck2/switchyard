---
id: what-a-lexer-does
title: "What a lexer does"
summary: "Before a language can run a line of code, it has to stop seeing the source as a flat string of characters and see it as a sequence of pieces that mean something, such as keywords, names, numbers and punctuation. The lexer is the stage that does this. It turns text into a stream of tokens, and the parser then shapes that stream into a tree. This lesson places lexing in the pipeline, shows with a real run why splitting on spaces is not enough and sets the target that the rest of the module builds, a tokenizer written by hand for a small dialect of SQL."
minutes: 22
objectives:
  - "Define a token and explain what a lexer produces"
  - "Place lexing between the source text and parsing in a language pipeline"
  - "Show why `String.split` is not a lexer"
  - "Read a source string as the token stream that it stands for"
  - "Name the subset of SQL that the lexer of this module handles"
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
    note: "The chapter that lays out the whole pipeline of scanning, parsing and evaluating that this module follows, with the words that every later lesson uses."
  - title: "Wikipedia: Lexical token"
    url: https://en.wikipedia.org/wiki/Lexical_analysis#Lexical_token_and_lexical_tokenization
    kind: reference
    note: "A short definition of a token, and of the difference between a lexeme, the raw text, and the token type that the lexer gives it."
---

## A program is not a string

To you, `SELECT name FROM users` is four words with a meaning. To the runtime, it starts as something much simpler, a flat sequence of 22 characters, `S`, `E`, `L`, `E`, `C`, `T`, a space and so on. Nothing in that sequence says where one word ends and the next begins, which words are keywords and which are names, or that `>=` is one operator and not two symbols. Every language that runs text has to bridge that gap, and it does so in stages. The first stage is the lexer.

A lexer, also called a scanner or a tokenizer, reads the source from left to right and groups the characters into *tokens*, the smallest pieces that still mean something. `SELECT` becomes one keyword token, `name` becomes one identifier token, and `>=` becomes one operator token. The lexer throws away what does not matter, usually the spaces between words, and keeps what does. It tags each piece with a type, so that later stages can reason about kinds of things instead of raw letters.

This is the pipeline that the rest of this part of the course builds, one stage at a time.

```text
source text   -->  lexer  -->  tokens  -->  parser  -->  syntax tree  -->  evaluator  -->  result
"SELECT name          [Select, Ident,         (a SELECT with            (rows)
 FROM users"           From, Ident, EOF]        one column)
```

This module builds the first step, from source text to tokens. [[a-parser]] builds the parser, which takes the token stream and builds the tree, and [[evaluating-the-ast]] builds the evaluator, which walks the tree and produces an answer. Splitting the work this way keeps each stage simple. The parser never has to think about whitespace or about how a number is spelled, because by the time it runs, those decisions are made and fixed in the tokens.

## Why not split on spaces?

The job sounds as if it might take one line, because JavaScript can already split a string into pieces.

```console runnable
$ mkdir -p ~/lab/a-lexer/intro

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

`tsx` runs a TypeScript file directly, and each `console.log` prints one array in the format that Node uses for arrays. The first line looks fine, and that is the trap, because an easy example hides the problem. The next two lines show why `split` is not a lexer.

- `age>=18` comes back as one piece. There were no spaces around `>=`, so splitting on spaces never separated the name, the operator and the number. A real query can say `age>=18` or `age >= 18` and mean the same thing, so the lexer has to see three tokens either way.
- `'two words'` comes back as two pieces, `'two` and `words'`, because the space inside the quotes is not a separator. It is part of a string value. `split` cannot know that, because it has no idea that a quote opens a region where a space stops meaning "break here". Node prints those two pieces in double quotes because each one contains a single quote.

A lexer gets both right because it does not split on a separator. It walks the input one character at a time and decides at each step what kind of token is starting. A letter starts an identifier or a keyword, and a digit starts a number. A quote starts a string and suspends the usual rules until the closing quote. A `>` starts an operator that is `>` or `>=`, depending on the next character. That decision at each character is the work that the next four lessons build.

## The tokens we are aiming for

At the end of this module, the finished lexer turns `SELECT name, age FROM users WHERE age >= 18` into these tokens, printed one per line.

```text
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

Read the two columns. The left column is the type of each token, such as `Select`, `Ident` or `Comma`, taken from a fixed, closed set of kinds. The right column is its text, the exact slice of the source that it came from, printed as JSON. The keyword keeps its original `"SELECT"`, the identifier keeps `"name"`, and the operator is the two characters `">="`. The source never contained the last token, `EOF`. The lexer adds it to mark the end of the input, so that the parser always has a definite signal that nothing more follows, instead of running off the end of an array.

That closed set of types covers the subset of SQL that this whole part of the course handles.

- The keywords `SELECT`, `FROM`, `WHERE`, `AND` and `OR`
- Identifiers, numbers and strings in single quotes
- The punctuation `*`, `,`, `(` and `)`
- The comparison operators `=`, `!=`, `<`, `>`, `<=` and `>=`

It is small, but it is enough to lex, parse and run a real query, and enough to meet every problem that the lexer of a bigger language meets.

```quiz
id: wld-what-is-a-token
question: "What is a token, in the sense that a lexer produces?"
options:
  - text: "A small piece of the source tagged with a type, such as a keyword, a name, a number or an operator, because the lexer groups characters into units that mean something"
    correct: true
  - "A single character of the source, because the lexer reads one character at a time"
  - "A node in the syntax tree, because the lexer builds the tree"
  - "A compiled machine instruction, because the lexer is part of a compiler"
explain: "A token groups one or more characters, such as `SELECT`, `name` or `>=`, into one unit that means something, and labels it with a type. It sits below the syntax tree, which the parser builds from tokens, and above single characters, which the lexer groups into tokens."
```

```quiz
id: wld-why-not-split
question: "Why can `\"SELECT age FROM t WHERE age>=18\".split(\" \")` not serve as a lexer?"
options:
  - text: "It leaves `age>=18` as one piece, because there are no spaces to split on, and it would also split a quoted string that contains a space"
    correct: true
  - "It is too slow for large inputs, because `split` copies the string"
  - "`split` is missing from the standard library, because it is a feature of Node"
  - "It returns a string instead of an array, because `split` joins the pieces"
explain: "Splitting on a space cannot see the boundaries between tokens that are not spaces, so `age>=18` stays in one piece, and it wrongly splits at the spaces inside a string literal. A lexer decides the boundaries one character at a time, not by a fixed separator."
```

## Mistakes

```mistakes
- **Thinking that the lexer understands grammar.** It does not. A lexer knows that `SELECT` is a keyword and `>=` is an operator, but it has no idea whether they appear in a sensible order. Whether the query is valid is a question for the parser, and the lexer only cuts the text into labeled pieces.
- **Reaching for `split` or one big regular expression.** It feels shorter and handles the easy cases, then falls apart on strings with spaces, operators of two characters and position tracking. A scanner written by hand is longer, but it is what works, and it is what this module teaches.
- **Forgetting the token for the end of the input.** The source never contains `EOF`, but the parser needs a definite end marker, so that it does not keep checking the length of the array. Appending it is part of the job of the lexer.
- **Confusing the type of a token with its text.** `SELECT` and `select` get the same type, the keyword `Select`, but keep different text. The type is the category, and the text is the exact characters. Every token carries both, for different reasons.
```

## Practice

```task
id: wld-split-falls-short
title: Show that splitting on spaces is not lexing
goal: |
  Work in `~/lab/a-lexer/intro`. Write `split.ts`, which takes the query `SELECT age FROM t WHERE age>=18`, splits it on runs of whitespace with `.split(/\s+/)` and prints each piece on its own line with `.join("\n")`.

  Both checks run `tsx split.ts`. One prints `ok` when a line of the output is exactly `age>=18`, which shows that splitting on whitespace glues the name, the operator and the number into one piece. The other prints `ok` when a line is exactly `SELECT`.
setup: |
  mkdir -p /home/learner/lab/a-lexer/intro
hints:
  - "`/\\s+/` matches one or more whitespace characters."
  - 'Print the array with `console.log(pieces.join("\n"))`, so that each piece is on its own line.'
  - "The last piece is the glued `age>=18`."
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
