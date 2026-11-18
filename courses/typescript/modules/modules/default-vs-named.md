---
id: default-vs-named
title: "Default versus named exports"
summary: "Each importer picks its own name for a default export, while a named export must be imported under its exported name or renamed on purpose with `as`. Defaults are flexible but drift into different names across a codebase, and named exports stay consistent and rename cleanly with editor tools. This lesson runs both and ends with the rule of thumb many TypeScript projects follow."
minutes: 22
objectives:
  - "Contrast how a default and a named export are imported"
  - "See a default export imported under two different names, with no error"
  - "See a named export reject a misspelled or wrong-cased import"
  - "Explain why named exports are easier for tools to rename"
  - "Apply the rule of thumb of preferring named exports and keeping a default for a module's one obvious thing"
sources:
  - title: "TypeScript Handbook: Modules"
    url: https://www.typescriptlang.org/docs/handbook/2/modules.html
  - title: "MDN: export"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/export
resources:
  - title: "MDN: import"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/import
    kind: docs
    note: "The import side of the contrast. A default import takes a bare name you choose, and a named import takes braces with names that must match."
  - title: "TypeScript Handbook: Modules Reference"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html
    kind: reference
    note: "The full reference for export forms, including how `export =` and default exports work with CommonJS, which is where the edge cases of the rule of thumb come from."
---

## The one difference that matters

You have used both. A named export is imported in braces under its exact name, as in `import { area } from "./math"`. A default export is imported with no braces under a name the importer invents, as in `import anything from "./logger"`. Everything else follows from that. A named export fixes the name, and a default export leaves it open.

That openness is a convenience, and it is also the source of the problems with defaults. Each importer names a default freely, so the same export can go by different names in different files, and nothing complains:

```console runnable
$ mkdir -p ~/lab/modules/defaults

$ cd ~/lab/modules/defaults

$ cat > widget.ts <<'EOF'
export default function render(): string {
  return "<widget/>"
}
EOF

$ cat > useA.ts <<'EOF'
import Button from "./widget"
console.log(Button())
EOF

$ cat > useB.ts <<'EOF'
import Thingy from "./widget"
console.log(Thingy())
EOF

$ tsx useA.ts
<widget/>

$ tsx useB.ts
<widget/>
```

One function, `render`, is imported as `Button` in one file and `Thingy` in another, and both files type-check and run. Across a large codebase, a single default export can collect a dozen different names, and a search for any one of them finds only some of its uses. Neither caller even wrote the function's own name, `render`.

```quiz
id: dn-default-naming
question: "A module has `export default function render() {...}`. How many names can importers use for it?"
options:
  - text: "Any name they like, because each import site chooses its own and none has to match `render`"
    correct: true
  - "Only `render`, the name in the declaration"
  - "Only `default`, the name the export is stored under"
  - "Any name, as long as every file uses the same one"
explain: "A default export has no enforced name at the import site. Every importer picks a name independently, which is flexible but lets the same export be called different things in different files."
```

## Named exports enforce the name

A named export works the other way. The importer must use the exported name, and if you misspell it or get the case wrong, the compiler stops you:

```console runnable
$ cat > panel.ts <<'EOF'
export function render(): string {
  return "<panel/>"
}
EOF

$ cat > use-panel.ts <<'EOF'
import { Render } from "./panel"
console.log(Render())
EOF

$ tsc --noEmit use-panel.ts
use-panel.ts(1,10): error TS2724: '"./panel"' has no exported member named 'Render'. Did you mean 'render'?
```

`import { Render }` with a capital `R` is rejected, because the named export is `render`, and the compiler even suggests the fix. That strictness makes named exports safe to refactor. Rename the export by hand and every importer fails to compile, so none is missed, and an editor's rename command updates them all for you. A default export gets a new name at each import site, which gives tools no single name to follow, so renaming across files and auto-import both work less well. If you want a different local name for a named export, ask for it with `as`, as in `import { render as panelRender }`, which makes the rename visible and deliberate.

```quiz
id: dn-named-rename
question: "Why are named exports easier to rename across a codebase than default exports?"
options:
  - text: "Every importer uses the one exported name, so a rename breaks all of them at compile time and tooling can update each"
    correct: true
  - "Named exports are resolved at runtime, so a rename takes effect everywhere at once"
  - "Default exports are read-only, so an editor cannot change them"
  - "Named exports load faster, so tools can index them sooner"
explain: "Named imports must match the export name, so the compiler ties every use to that one name. Rename it and every importer fails to compile, and an editor can update them all safely. A default's names are chosen per import site, so there is no single name to follow."
```

## The rule of thumb

Put the two behaviors together and you get a guideline many TypeScript codebases follow, which is to prefer named exports. They keep one name everywhere, refactor cleanly and get the best editor support. Use a default only when a module exists to provide one obvious thing, such as a React component in its own file or a class that the module is built around. Even then, many teams use a named export for consistency, and some ban default exports with a lint rule such as `import/no-default-export`. A few frameworks require a default, such as a Next.js page file or a component loaded with `React.lazy`.

When you do import a default, name it after the thing it is, as in `import Button from "./Button"` instead of `import x from "./Button"`. Use the one obvious matching name in every file, so the code reads as if the name were enforced.

```mistakes
- **Scattering names for one default export.** `import Btn`, `import Button` and `import TheButton` for the same module across files make it hard to find every use. Pick one name, or use a named export, which enforces it for you.
- **Expecting an editor to rename a default across files.** It often cannot, because each import chose its own name. Named exports rename cleanly, so prefer them when refactoring matters.
- **Using a default to save two braces.** The braces cost nothing, and the consistency and tool support you give up are worth more. Keep a default for a module's one obvious thing.
- **Giving a default a throwaway import name.** `import x from "./parser"` hides what `x` is. Name it `parser`, the clearest name that matches the module.
```

## Practice

```task
id: dn-prefer-named
title: Convert a default export to a named one
goal: |
  Work in `~/lab/modules/convert`. Start with a `money.ts` that default-exports a function `format(n: number): string` returning `"$" + n`. Rewrite `money.ts` to make `format` a named export instead, then write `bill.ts`, which imports it by name and prints:

  ```
  $42
  ```
setup: |
  mkdir -p /home/learner/lab/modules/convert
hints:
  - 'A named export is `export function format(...)`, without the `default` keyword.'
  - 'Import it in braces: `import { format } from "./money"`.'
  - 'Call `format(42)` and log it.'
checks:
  - name: It prints the formatted value through a named import
    run: cd /home/learner/lab/modules/convert && tsx bill.ts
    expect: '$42'
  - name: money.ts uses a named export, not a default
    run: cd /home/learner/lab/modules/convert && grep -qE 'export function format' money.ts && ! grep -q 'export default' money.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/modules/convert
  cat > money.ts <<'EOF'
  export function format(n: number): string {
    return "$" + n
  }
  EOF
  cat > bill.ts <<'EOF'
  import { format } from "./money"
  console.log(format(42))
  EOF
  tsx bill.ts
```

```task
id: dn-catch-the-typo
title: Let a named import catch a typo
goal: |
  Work in `~/lab/modules/typo`. Write `api.ts`, which exports a named function `fetchUser(): string` returning `"user"`. Then write `caller.ts`, which imports it with the wrong case, as `{ FetchUser }`, and confirm that `tsc --noEmit caller.ts` reports `TS2724`. Then fix `caller.ts` so it type-checks and prints:

  ```
  user
  ```
setup: |
  mkdir -p /home/learner/lab/modules/typo
hints:
  - 'First import `{ FetchUser }` (capital F) and run the check to see `TS2724`.'
  - 'Fix the case to `{ fetchUser }`.'
  - 'The compiler catches this because a named export has one real name.'
checks:
  - name: The fixed caller type-checks and runs
    run: cd /home/learner/lab/modules/typo && tsx caller.ts
    expect: 'user'
  - name: It imports the correctly-named export
    run: cd /home/learner/lab/modules/typo && grep -qE 'import \{ fetchUser \}' caller.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/modules/typo
  cat > api.ts <<'EOF'
  export function fetchUser(): string {
    return "user"
  }
  EOF
  cat > caller.ts <<'EOF'
  import { fetchUser } from "./api"
  console.log(fetchUser())
  EOF
  tsx caller.ts
```
