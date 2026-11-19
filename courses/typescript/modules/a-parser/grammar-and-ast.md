---
id: grammar-and-ast
title: "Grammar and AST"
summary: "A parser turns a flat stream of tokens into a tree that mirrors the structure of the language. Before you write a line of it, you need two things on paper, a grammar that says what a valid statement looks like and an abstract syntax tree that says what shape the parser builds. This lesson writes a small grammar for SQL in EBNF, models its AST as discriminated unions and shows the compiler rejecting a tree that does not fit, so that the types are the specification that the rest of the module is written against."
minutes: 26
objectives:
  - "Read and write a small grammar in EBNF, with its rules and alternatives"
  - "Explain what an AST is and how it differs from the token stream"
  - "Model each grammar rule as a TypeScript type, with discriminated unions for choices"
  - "Write the AST of a statement by hand and have it type-check"
  - "See the compiler reject a tree whose `kind` is not a member of the union"
sources:
  - title: "Crafting Interpreters: Representing Code"
    url: https://craftinginterpreters.com/representing-code.html
  - title: "TypeScript Handbook: Discriminated Unions"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#discriminated-unions
  - title: "PostgreSQL: SELECT syntax"
    url: https://www.postgresql.org/docs/current/sql-select.html
resources:
  - title: "Extended Backus-Naur form (EBNF)"
    url: https://en.wikipedia.org/wiki/Extended_Backus%E2%80%93Naur_form
    kind: reference
    note: "The notation that this lesson uses for the grammar, with rules, sequencing, alternation with the vertical bar and the suffixes for optional and repeated parts. A short read that explains every symbol in the grammar block."
  - title: "Crafting Interpreters: Parsing Expressions"
    url: https://craftinginterpreters.com/parsing-expressions.html
    kind: docs
    note: "The chapter that the next lessons draw on. Here it is useful for its picture of how a grammar rule and a tree node line up one for one."
---

## From tokens to a tree

The previous module, [[a-lexer]], turned source text into a flat list of *tokens*, such as `SELECT`, the identifier `age`, the operator `>=` and the number `18`. A list is all that a lexer can give you, because scanning one character at a time cannot see structure. It does not know that `age >= 18` is a comparison, or that the comparison belongs to a `WHERE` clause. Recovering that structure is the job of the parser, and what it builds is an *abstract syntax tree*, or AST.

"Abstract" means that the tree keeps what matters for the meaning and drops what does not. The parentheses in `(age >= 18)` guide how the tree is built, but once it is built, the shape of the tree records the grouping, so there is no node for a parenthesis. "Syntax tree" means that its shape mirrors the grammar of the language, with a `SELECT` node that holds a list of columns, a table name and an optional condition.

Before building the tree, you have to say precisely which trees are legal. Two documents do that, and this lesson writes both. A *grammar* describes the valid input, and a set of AST types describes the valid output. Everything in the rest of the module is written to satisfy these two.

## A grammar in EBNF

A grammar is a set of *rules*. Each rule names a piece of the language and says what it is made of, either concrete tokens or other rules. The notation here is EBNF.

- `|` separates alternatives.
- `( ... )` groups.
- `?` means optional.
- `*` means zero or more.

This is the grammar for the subset of SQL that the whole module parses.

```text
select  := "SELECT" columns "FROM" Ident ( "WHERE" expr )?
columns := "*" | Ident ( "," Ident )*
expr    := orExpr
orExpr  := andExpr ( "OR" andExpr )*
andExpr := compare ( "AND" compare )*
compare := primary ( ( "=" | "!=" | "<" | ">" | "<=" | ">=" ) primary )?
primary := Ident | Number | String | "(" expr ")"
```

Read the first rule aloud. A `select` is the word `SELECT`, then `columns`, then the word `FROM`, then an identifier, which is the table, and then, optionally, the word `WHERE` followed by an `expr`. The `columns` rule is a choice. It is either a single `*`, or one identifier followed by zero or more pairs of a comma and an identifier, which is a list separated by commas.

The four rules for expressions look repetitive on purpose. They are layered so that precedence falls out of the structure. `orExpr` is built from `andExpr`, `andExpr` from `compare` and `compare` from `primary`. That layering is what makes `AND` bind tighter than `OR`, and it is the subject of a later lesson. For now, notice that the grammar has one rule for each level. The rule at the bottom, `primary`, is where an `expr` in parentheses loops back to the top, which is how grouping gets in.

```quiz
id: gaa-ebnf-optional
question: "In the rule `select := \"SELECT\" columns \"FROM\" Ident ( \"WHERE\" expr )?`, what does the `?` mean?"
options:
  - text: "The `WHERE` clause is optional, because `?` marks the group before it as appearing zero times or once"
    correct: true
  - "The `WHERE` clause may appear any number of times, because `?` repeats the group"
  - "The whole rule is uncertain and the parser should guess, because `?` marks a question"
  - "`expr` is optional but `WHERE` is required, because `?` applies to the last item only"
explain: "`?` marks the group before it as optional, zero times or once. So `SELECT * FROM users` is legal with no `WHERE`, and `SELECT * FROM users WHERE age > 18` is legal with one. `*` would mean zero or more, and here the group is a single optional clause."
```

## The AST as types

Each grammar rule becomes a TypeScript type, and the tree that the parser returns is a value of those types. Where a rule offers a choice, such as `columns`, which is `*` or a list, or `primary`, which is one of four things, the type is a *discriminated union*. That is several object shapes that share one literal field, the `kind`, which says which shape it is. The shared field is what lets later code switch on the node and have the compiler narrow it to the right shape.

The whole AST fits in one file. Write it in a new folder for this module.

```console runnable
$ mkdir -p ~/lab/a-parser

$ cd ~/lab/a-parser

$ cat > ast.ts <<'EOF'
export interface SelectStatement {
  kind: "Select"
  columns: Column[]
  from: string
  where?: Expr
}

export type Column =
  | { kind: "Star" }
  | { kind: "Named"; name: string }

export type Expr =
  | { kind: "Binary"; op: BinaryOp; left: Expr; right: Expr }
  | { kind: "Column"; name: string }
  | { kind: "Number"; value: number }
  | { kind: "String"; value: string }

export type BinaryOp = "=" | "!=" | "<" | ">" | "<=" | ">=" | "AND" | "OR"
EOF
```

These commands print nothing. The file declares four types.

- `SelectStatement` is the root.
- `Column` is a star or a named column.
- `Expr` is one of four kinds of node.
- `BinaryOp` is the closed set of operators that a `Binary` node may hold.

Lay this beside the grammar, and the correspondence is exact.

- `select` becomes `SelectStatement`, with `where?` optional, because the `WHERE` clause of the grammar is optional.
- `columns` becomes `Column[]`, and the array stands for the repetition in the rule.
- The whole hierarchy of expression rules, `orExpr`, `andExpr` and `compare`, collapses into a single recursive `Expr`. A `Binary` node holds an `op`, and a `left` and a `right` that are themselves `Expr` values, so a tree of any depth is `Binary` nodes with other nodes hanging off them.

The levels of the grammar are a concern of the parser. The tree only needs to record which operator joined which two operands, and `BinaryOp` is the closed union of operators that it may be. This is the modeling with discriminated unions from [[unions-and-literals]], applied to a real tree.

## Writing a tree by hand

Because the AST is only types, you can write a tree literally, with no parser involved, and the compiler tells you whether it is a legal tree. This is `SELECT name FROM users WHERE age > 18` as a value written by hand.

```console runnable
$ cat > hand.ts <<'EOF'
import type { SelectStatement } from "./ast.ts"

const stmt: SelectStatement = {
  kind: "Select",
  columns: [{ kind: "Named", name: "name" }],
  from: "users",
  where: {
    kind: "Binary",
    op: ">",
    left: { kind: "Column", name: "age" },
    right: { kind: "Number", value: 18 },
  },
}

console.log(`${stmt.from}: ${stmt.columns.length} column(s)`)
EOF

$ tsc --noEmit hand.ts && echo "type-checks"
type-checks

$ tsx hand.ts
users: 1 column(s)
```

`tsc --noEmit` checks `hand.ts` and the `ast.ts` that it imports, and writes nothing. `&& echo` prints `type-checks` only when the check passes. A bare `tsc` accepts the `.ts` at the end of the import path, because `import type` brings in only types and disappears from the output. `tsx` then runs the file, and the template string prints the table, `users`, and the length of the `columns` array, `1`.

The point is not the output. The point is that the types accepted this shape and would reject a wrong one. The AST is not documentation that drifts away from the code. It is the code, enforced on every tree that the parser returns.

## The types reject a bad tree

Change one discriminant to something that is not in the union, a `"Col"` where only `"Column"` is legal, and the compiler stops you before the program ever runs.

```console runnable
$ cat > bad.ts <<'EOF'
import type { Expr } from "./ast.ts"

const wrong: Expr = { kind: "Col", name: "age" }
console.log(wrong)
EOF

$ tsc --noEmit bad.ts
bad.ts(3,23): error TS2322: Type '"Col"' is not assignable to type '"Binary" | "Column" | "Number" | "String"'.
```

The error is at line 3, column 23, which is the `kind` field of the object literal. TS2322 lists every legal `kind` in the message, `"Binary" | "Column" | "Number" | "String"`, because the discriminants of the union are the only values that the field may take. A typo in the `kind` of a node, a node that forgets its `kind` or a `Binary` without its `right` are all compile errors, not surprises at runtime.

That is the payoff of writing the AST as types first. The parser that you build in the coming lessons has to produce values of exactly these shapes, and the moment that it builds a malformed node, the compiler says so.

```quiz
id: gaa-why-discriminated
question: "Why is `Expr` modeled as a union of objects that each carry a `kind` field, instead of one object with optional fields for every type of node?"
options:
  - text: "The shared `kind` field lets code switch on it and have the compiler narrow to exactly the shape of that node, because each tag has its own fields, and it makes an illegal node a compile error"
    correct: true
  - "It makes the JSON smaller when the tree is printed, because unions compress"
  - "Optional fields are not allowed in TypeScript interfaces, because every field is required"
  - "It is the only way to make the type recursive, because optional fields cannot refer to their own type"
explain: "A discriminated union ties each shape to a `kind` tag. Code downstream narrows on `kind` and sees only the fields that the node actually has, and a malformed node, with a wrong tag or a missing field, fails to type-check. One object with every field optional would type-check nonsense, such as a `Number` node that also has a `left`."
```

## Mistakes

```mistakes
- **Confusing the token stream with the AST.** Tokens are flat, as in `[SELECT, *, FROM, users]`. The AST is a tree with a root and children. The parser is exactly the step that turns one into the other, so do not expect the lexer to produce structure.
- **Putting the concerns of the parser into the AST.** The grammar has four levels of expressions for precedence, but the tree has one `Expr` type. The levels guide how the tree is built, and they are not nodes. A tree with an `OrExpr` node and an `AndExpr` node would be harder to walk for no gain.
- **Making every field optional.** `{ kind?: string; name?: string; op?: BinaryOp; ... }` type-checks every malformed node. Model each node as its own shape in the union, so that the compiler enforces that a `Number` has a `value` and nothing else.
- **Forgetting the `?` on `where`.** The `WHERE` clause of the grammar is optional, so `where?: Expr` must be optional too. If it is required, `SELECT * FROM users` cannot be represented, and the parser is forced to invent a condition.
- **Widening `BinaryOp` to `string`.** Typing `op: string` throws away the check that only the eight real operators are legal. Keep it the closed union of literals, so that a typo such as `op: "=="` is a compile error.
```

## Practice

```task
id: gaa-hand-tree
title: Write the AST of a statement by hand
goal: |
  Work in `~/lab/a-parser`. The setup writes `ast.ts` with the AST types. Create `q.ts`, which imports the `SelectStatement` type and declares a `const query: SelectStatement` that holds the tree for this query.

  ```
  SELECT email FROM people WHERE age >= 21
  ```

  The tree has one named column, `email`, the table `people` and a `WHERE` that is a `Binary` with the op `>=`, a `Column` named `age` on the left and a `Number` with the value `21` on the right. End the file with `console.log(query.from)`.

  The first check type-checks `ast.ts` and `q.ts` with `tsc` and prints `clean` when it passes. The second prints `ok` when `q.ts` contains `"people"` and `">="`. The third runs `tsx q.ts` and expects `people`.
setup: |
  mkdir -p /home/learner/lab/a-parser
  cat > /home/learner/lab/a-parser/ast.ts <<'EOF'
  export interface SelectStatement {
    kind: "Select"
    columns: Column[]
    from: string
    where?: Expr
  }

  export type Column =
    | { kind: "Star" }
    | { kind: "Named"; name: string }

  export type Expr =
    | { kind: "Binary"; op: BinaryOp; left: Expr; right: Expr }
    | { kind: "Column"; name: string }
    | { kind: "Number"; value: number }
    | { kind: "String"; value: string }

  export type BinaryOp = "=" | "!=" | "<" | ">" | "<=" | ">=" | "AND" | "OR"
  EOF
hints:
  - 'A named column is `{ kind: "Named", name: "email" }`, and `columns` is an array of them.'
  - 'The `WHERE` value is one `Binary` node, `{ kind: "Binary", op: ">=", left: ..., right: ... }`.'
  - 'The left side is a `Column` node, and the right side is a `Number` node with `value: 21`.'
checks:
  - name: The file type-checks under strict
    run: 'cd /home/learner/lab/a-parser && tsc --noEmit --strict --allowImportingTsExtensions ast.ts q.ts && echo clean'
    expect: clean
  - name: The tree has the right table and operator
    run: 'cd /home/learner/lab/a-parser && grep -q ''"people"'' q.ts && grep -q ''">="'' q.ts && echo ok'
    expect: ok
  - name: Running it prints the table name
    run: 'cd /home/learner/lab/a-parser && tsx q.ts'
    expect: people
solution: |
  cd ~/lab/a-parser
  cat > q.ts <<'EOF'
  import type { SelectStatement } from "./ast.ts"

  const query: SelectStatement = {
    kind: "Select",
    columns: [{ kind: "Named", name: "email" }],
    from: "people",
    where: {
      kind: "Binary",
      op: ">=",
      left: { kind: "Column", name: "age" },
      right: { kind: "Number", value: 21 },
    },
  }

  console.log(query.from)
  EOF
  tsx q.ts
```

```task
id: gaa-reject-bad-node
title: Watch the union reject a bad node
goal: |
  Work in `~/lab/a-parser`. The setup writes `ast.ts` again, so this task stands alone. Create `oops.ts`, which imports the `Expr` type and declares `const node: Expr = { kind: "Str", value: "hi" }`. The kind `"Str"` is wrong on purpose, because the real kind is `"String"`.

  The check type-checks `ast.ts` and `oops.ts` with `tsc` and prints `caught` when the output contains `TS2322`, so the task passes only when type-checking fails.
setup: |
  mkdir -p /home/learner/lab/a-parser
  cat > /home/learner/lab/a-parser/ast.ts <<'EOF'
  export interface SelectStatement {
    kind: "Select"
    columns: Column[]
    from: string
    where?: Expr
  }

  export type Column =
    | { kind: "Star" }
    | { kind: "Named"; name: string }

  export type Expr =
    | { kind: "Binary"; op: BinaryOp; left: Expr; right: Expr }
    | { kind: "Column"; name: string }
    | { kind: "Number"; value: number }
    | { kind: "String"; value: string }

  export type BinaryOp = "=" | "!=" | "<" | ">" | "<=" | ">=" | "AND" | "OR"
  EOF
hints:
  - 'Import the type with `import type { Expr } from "./ast.ts"`.'
  - 'The wrong discriminant is `"Str"`, and the real one is `"String"`.'
  - 'The error is on the `kind` field, and `tsc` prints `TS2322`.'
checks:
  - name: Type-checking reports TS2322 on the bad kind
    run: 'cd /home/learner/lab/a-parser && tsc --noEmit --strict --allowImportingTsExtensions ast.ts oops.ts 2>&1 | grep -q "TS2322" && echo caught'
    expect: caught
solution: |
  cd ~/lab/a-parser
  cat > oops.ts <<'EOF'
  import type { Expr } from "./ast.ts"

  const node: Expr = { kind: "Str", value: "hi" }
  console.log(node)
  EOF
  # type-checking fails on purpose, which is the point
  tsc --noEmit --strict --allowImportingTsExtensions ast.ts oops.ts || echo "rejected, as expected"
```
