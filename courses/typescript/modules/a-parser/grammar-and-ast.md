---
id: grammar-and-ast
title: "Grammar and AST"
summary: "A parser's job is to turn a flat stream of tokens into a tree that mirrors the structure of the language, and before you write a line of it you need two things on paper: a grammar that says what a valid statement looks like, and an abstract syntax tree that says what shape the parser will build. This lesson writes a small SQL grammar in EBNF, models its AST as a set of discriminated unions, and shows the compiler rejecting a tree that does not fit — so the types are the specification the rest of the module is written against."
minutes: 26
objectives:
  - "Read and write a small grammar in EBNF, with its rules and alternatives"
  - "Explain what an AST is and how it differs from the token stream"
  - "Model each grammar rule as a TypeScript type, using discriminated unions for choices"
  - "Write a statement's AST by hand and have it type-check"
  - "See the compiler reject a tree whose `kind` is not a member of the union"
sources:
  - title: "Crafting Interpreters: Representing Code"
    url: https://craftinginterpreters.com/representing-code.html
  - title: "TypeScript Handbook: Discriminated Unions"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#discriminated-unions
  - title: "PostgreSQL: SELECT syntax"
    url: https://www.postgresql.org/docs/current/sql-select.html
resources:
  - title: "Extended Backus–Naur form (EBNF)"
    url: https://en.wikipedia.org/wiki/Extended_Backus%E2%80%93Naur_form
    kind: reference
    note: "The notation this lesson uses for the grammar: rules, sequencing, alternation with the vertical bar, and the suffixes for optional and repeated parts. A short read that explains every symbol in the grammar block."
  - title: "Crafting Interpreters: Parsing Expressions"
    url: https://craftinginterpreters.com/parsing-expressions.html
    kind: docs
    note: "The chapter the next lessons draw on. Here it is useful for its picture of how a grammar rule and a tree node line up one for one."
---

## From tokens to a tree

The previous module, [[a-lexer]], turned source text into a flat list of **tokens** — `SELECT`, the identifier `age`, the operator `>=`, the number `18`. A list is all a lexer can give you, because scanning characters one at a time cannot see structure: it does not know that `age >= 18` is a comparison, or that the comparison belongs to a `WHERE` clause. Recovering that structure is the parser's job, and the thing it builds is an **abstract syntax tree** — an AST.

"Abstract" means the tree keeps what matters for meaning and drops what does not. The parentheses in `(age >= 18)` guide how the tree is built, but once it is built the grouping is captured by the tree's shape, so there is no parenthesis node. "Syntax tree" means its shape mirrors the grammar of the language: a `SELECT` node with a list of columns, a table name, and an optional condition hanging off it.

Before building the tree you have to say precisely what trees are legal. Two documents do that, and this lesson writes both: a **grammar**, which describes valid input, and a set of **AST types**, which describe the valid output. Everything in the rest of the module is written to satisfy these two.

## A grammar in EBNF

A grammar is a set of **rules**. Each rule names a piece of the language and says what it is made of — either concrete tokens, or other rules. The notation here is EBNF: `|` separates alternatives, `( ... )` groups, `?` means optional, `*` means zero or more. This is the grammar for the SQL subset the whole module parses:

```text
select  := "SELECT" columns "FROM" Ident ( "WHERE" expr )?
columns := "*" | Ident ( "," Ident )*
expr    := orExpr
orExpr  := andExpr ( "OR" andExpr )*
andExpr := compare ( "AND" compare )*
compare := primary ( ( "=" | "!=" | "<" | ">" | "<=" | ">=" ) primary )?
primary := Ident | Number | String | "(" expr ")"
```

Read the first rule aloud: a `select` is the word `SELECT`, then `columns`, then the word `FROM`, then an identifier (the table), then **optionally** the word `WHERE` followed by an `expr`. The `columns` rule is a choice: either a single `*`, or one identifier followed by zero or more `", Ident"` pairs — a comma-separated list.

The four expression rules look repetitive on purpose. They are layered so that precedence falls out of the structure: `orExpr` is built from `andExpr`s, `andExpr` from `compare`s, `compare` from `primary`s. That layering is what makes `AND` bind tighter than `OR`, and it is the subject of a later lesson — for now just notice that the grammar has a rule per level. The bottommost rule, `primary`, is where a parenthesised `expr` loops back to the top, which is how grouping gets in.

```quiz
id: gaa-ebnf-optional
question: "In the rule `select := \"SELECT\" columns \"FROM\" Ident ( \"WHERE\" expr )?`, what does the `?` mean?"
options:
  - text: "The `WHERE` clause is optional — a valid select may have it or omit it"
    correct: true
  - "The `WHERE` clause may appear any number of times"
  - "The whole rule is uncertain and the parser should guess"
  - "`expr` is optional but `WHERE` is required"
explain: "`?` marks the group before it as optional: zero or one occurrence. So `SELECT * FROM users` is legal with no `WHERE`, and `SELECT * FROM users WHERE age > 18` is legal with one. `*` would mean zero or more; here it is a single optional clause."
```

## The AST as types

Each grammar rule becomes a TypeScript type, and the tree the parser returns is a value of those types. Where a rule offers a **choice** — `columns` is `*` or a list, a `primary` is one of four things — the type is a **discriminated union**: several object shapes that share a single literal field, the `kind`, that says which one it is. That shared field is what lets later code switch on the node and have the compiler narrow to the right shape.

Here is the whole AST, one file. A `SelectStatement` is the root; a `Column` is a star or a named column; an `Expr` is one of four node kinds; `BinaryOp` is the closed set of operators a `Binary` node may hold.

```ts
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
```

Lay this beside the grammar and the correspondence is exact. `select` → `SelectStatement`, with `where?` optional because the grammar's `WHERE` clause was optional. `columns` → `Column[]`, the array being the rule's repetition. The whole expression hierarchy — `orExpr`, `andExpr`, `compare` — collapses into a single recursive `Expr`: a `Binary` node holds an `op` and a `left` and `right` that are themselves `Expr`s, so a tree of any depth is just `Binary` nodes with other nodes hanging off them. The grammar's **levels** are a parsing concern; the **tree** only needs to record which operator joined which two operands, and `BinaryOp` is the closed union of operators it may be. This is the discriminated-union modelling from [[unions-and-literals]] applied to a real tree.

## Writing a tree by hand

Because the AST is just types, you can write a tree literally, with no parser involved, and the compiler will tell you whether it is a legal tree. This is `SELECT name FROM users WHERE age > 18` as a hand-written value:

```ts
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
```

It type-checks, and running it confirms the value is real:

```console runnable
$ cd ~/lab/a-parser

$ tsx hand.ts
users: 1 column(s)
```

The point is not the output — it is that the types accepted this shape and would reject a wrong one. The AST is not documentation that drifts from the code; it **is** the code, enforced on every tree the parser returns.

## The types reject a bad tree

Change one discriminant to something that is not in the union — a `"Col"` where only `"Column"` is legal — and the compiler stops you before the program ever runs:

```ts
import type { Expr } from "./ast.ts"

const wrong: Expr = { kind: "Col", name: "age" }
console.log(wrong)
```

```console
$ tsc --noEmit --strict --allowImportingTsExtensions ast.ts bad.ts
bad.ts(4,23): error TS2322: Type '"Col"' is not assignable to type '"Binary" | "Column" | "Number" | "String"'.
```

`TS2322` lists every legal `kind` in the message — `"Binary" | "Column" | "Number" | "String"` — because the union's discriminants are the only values that field may take. A typo in a node's `kind`, a node that forgets its `kind`, a `Binary` missing its `right`: each is a compile error, not a surprise at runtime. That is the payoff of writing the AST as types first. The parser you build in the coming lessons has to produce values of exactly these shapes, and the moment it builds a malformed node, the compiler says so.

(The `--allowImportingTsExtensions` flag is here because the import writes the `.ts` on the path; the native compiler wants that flag before it will type-check a `.ts` specifier. Running the same file with `tsx` needs no flag — it strips types and resolves the path itself.)

```quiz
id: gaa-why-discriminated
question: "Why is `Expr` modelled as a union of objects that each carry a `kind` field, rather than one object with optional fields for every node type?"
options:
  - text: "The shared `kind` field lets code switch on it and have the compiler narrow to exactly that node's shape, and makes an illegal node a compile error"
    correct: true
  - "It makes the JSON smaller when the tree is printed"
  - "Optional fields are not allowed in TypeScript interfaces"
  - "It is the only way to make the type recursive"
explain: "A discriminated union ties each shape to a `kind` tag. Downstream code narrows on `kind` and sees only the fields that node actually has, and a malformed node — wrong tag, missing field — fails to type-check. One object with every field optional would type-check nonsense like a `Number` node that also has a `left`."
```

## Mistakes

```mistakes
- **Confusing the token stream with the AST.** Tokens are flat — `[SELECT, *, FROM, users]`. The AST is a tree with a root and children. The parser is exactly the step that turns one into the other; do not expect the lexer to produce structure.
- **Putting parsing concerns into the AST.** The grammar has four expression levels for precedence, but the tree has one `Expr` type. The levels guide how the tree is built; they are not nodes. A tree with an `OrExpr` and an `AndExpr` node would be harder to walk for no gain.
- **Making every field optional.** `{ kind?: string; name?: string; op?: BinaryOp; ... }` type-checks every malformed node. Model each node as its own shape in the union so the compiler enforces that a `Number` has a `value` and nothing else.
- **Forgetting `?` on `where`.** The grammar's `WHERE` clause is optional, so `where?: Expr` must be optional too. If it is required, `SELECT * FROM users` cannot be represented and the parser is forced to invent a condition.
- **Widening `BinaryOp` to `string`.** Typing `op: string` throws away the check that only the eight real operators are legal. Keep it the closed literal union so a typo like `op: "=="` is a compile error.
```

## Practice

```task
id: gaa-hand-tree
title: Write a statement's AST by hand
goal: |
  Work in `~/lab/a-parser`. The setup writes `ast.ts` with the AST types. Create `q.ts` that imports the `SelectStatement` type and declares a `const query: SelectStatement` holding the tree for:

  ```
  SELECT email FROM people WHERE age >= 21
  ```

  so one named column `email`, table `people`, and a `WHERE` that is a `Binary` with op `>=`, a `Column` named `age` on the left and a `Number` `21` on the right. End the file with `console.log(query.from)`.

  It must type-check under strict, and running it must print `people`.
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
  - 'A named column is `{ kind: "Named", name: "email" }`; `columns` is an array of them.'
  - 'The `WHERE` value is one `Binary` node: `{ kind: "Binary", op: ">=", left: ..., right: ... }`.'
  - 'The left side is a `Column` node, the right side a `Number` node with `value: 21`.'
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
  Work in `~/lab/a-parser` (the previous task's `ast.ts` is here; the setup rewrites it so this task stands alone). Create `oops.ts` that declares `const node: Expr = { kind: "Str", value: "hi" }` — using the type `Expr` and a deliberately wrong `kind` of `"Str"` (the real kind is `"String"`).

  Type-checking it must FAIL with `TS2322`. Your job is only to confirm the compiler catches the bad discriminant.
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
  - 'Import the type: `import type { Expr } from "./ast.ts"`.'
  - 'The wrong discriminant is `"Str"`; the real one is `"String"`.'
  - 'The error is on the `kind` field; `tsc` prints `TS2322`.'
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
  # type-checking fails on purpose — that is the point
  tsc --noEmit --strict --allowImportingTsExtensions ast.ts oops.ts || echo "rejected, as expected"
```
