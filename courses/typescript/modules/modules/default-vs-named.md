---
id: default-vs-named
title: "Default versus named exports"
summary: "A default export lets each importer pick any name for it; a named export forces every importer to use the exported name, or rename it explicitly with `as`. That one difference drives the whole trade-off: defaults are flexible but drift into inconsistent names across a codebase and resist automated rename, while named exports stay consistent, refactor safely, and get better editor tooling. This lesson shows both behaviors running, and lands on the rule of thumb most TypeScript projects follow."
minutes: 22
objectives:
  - "Contrast how a default and a named export are imported"
  - "See a default export imported under two different names, with no error"
  - "See a named export reject a misspelled or wrong-cased import"
  - "Explain why named exports are easier to rename and tool"
  - "Apply the rule of thumb: prefer named exports, reserve default for a module's one obvious thing"
sources:
  - title: "TypeScript Handbook: Modules"
    url: https://www.typescriptlang.org/docs/handbook/2/modules.html
  - title: "MDN: export"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/export
resources:
  - title: "MDN: import"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/import
    kind: docs
    note: "The import side of the contrast — default imports take a bare name you choose, named imports take braces that must match. Seeing both syntaxes together is half the decision."
  - title: "TypeScript Handbook: Modules Reference"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html
    kind: reference
    note: "The full reference for export forms, including how `export =` and default interoperate with older module systems — the edge cases behind the rule of thumb."
---

## The one difference that matters

You have used both. A **named** export is imported in braces, under its exact name: `import { area } from "./math"`. A **default** export is imported with no braces, under a name the importer invents: `import anything from "./logger"`. Everything else about the two follows from that: a named export dictates the name, a default export leaves it open.

That openness is a real convenience — and the source of every problem with defaults. Because each importer names a default freely, the *same* export can go by different names in different files, and nothing complains:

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

One function, `render`, imported as `Button` in one file and `Thingy` in another — both type-check and run. Across a large codebase a single default export can accumulate a dozen different names, and grepping for any one of them finds only some of its uses. The export's real name (`render`) is not even what the callers wrote.

```quiz
id: dn-default-naming
question: "A module has `export default function render() {...}`. How many names can importers use for it?"
options:
  - text: "Any name they like — each import site chooses its own, and none has to match `render`"
    correct: true
  - "Only `render`"
  - "Only `default`"
  - "Any name, but they must all agree"
explain: "A default export has no enforced name at the import site. Every importer picks a name independently, which is flexible but lets the same export be called different things in different files."
```

## Named exports enforce the name

A named export is the opposite. The importer must use the exported name — misspell it, get the case wrong, and the compiler stops you:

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

`import { Render }` with a capital `R` is rejected — the named export is `render`, and the compiler knows it, down to suggesting the fix. That strictness is exactly what makes named exports safe to refactor: rename the export in its source and *every* importer breaks at compile time, so your editor's "rename symbol" can update them all and nothing is silently left behind. A default export, named freshly at each site, gives the tooling no single name to track, so rename-across-files and auto-import both work worse. If you do need a different local name for a named export, you ask for it on purpose with `as` — `import { render as panelRender }` — which is visible and intentional, not an accident of each importer's choice.

```quiz
id: dn-named-rename
question: "Why are named exports easier to rename across a codebase than default exports?"
options:
  - text: "Every importer uses the one exported name, so a rename breaks all of them at compile time and tooling can update each"
    correct: true
  - "Named exports cannot be renamed at all"
  - "Default exports are read-only"
  - "Named exports are faster to import"
explain: "Because named imports must match the export name, the compiler ties every use to that one name. Rename it and all importers error, which is what lets an editor update them safely. A default's per-site names give nothing to track."
```

## The rule of thumb

Put the two behaviors together and a guideline falls out, one most TypeScript codebases now follow: **prefer named exports.** They keep one consistent name everywhere, refactor cleanly, and get the best editor support. Reach for a default only when a module has a single, obvious thing it exists to provide — a React component in its own file, a class that is the whole point of the module — and even then many teams use a named export for the consistency. Some projects ban default exports in their lint rules for exactly this reason.

When you *do* import a default, keep the import name stable and honest: name it after the thing it is. `import Button from "./Button"`, not `import x from "./Button"`. A default gives you naming freedom; spend it on the one obvious, matching name, so your code reads as if the name had been enforced all along.

```mistakes
- **Scattering names for one default export.** `import Btn`, `import Button`, `import TheButton` for the same module across files. Pick one name convention — or use a named export, which enforces it for you.
- **Expecting an editor to rename a default across files.** It often cannot, because each import chose its own name. Named exports rename cleanly; prefer them when refactoring matters.
- **Using a default just to save two braces.** The braces are cheap; the consistency and tooling you give up are not. Default is for the one-obvious-thing case, not a shortcut.
- **Giving a default a throwaway import name.** `import x from "./parser"` hides what `x` is. Name it `parser` — a default's freedom is best spent on the clearest matching name.
```

## Practice

```task
id: dn-prefer-named
title: Convert a default export to a named one
goal: |
  Work in `~/lab/modules/convert`. Start with `money.ts` that **default**-exports a function `format(n: number): string` returning `"$" + n`. Rewrite `money.ts` to export `format` as a **named** export instead, then write `bill.ts` that imports it by name and prints:

  ```
  $42
  ```
setup: |
  mkdir -p /home/learner/lab/modules/convert
hints:
  - 'A named export is `export function format(...)` — drop the `default` keyword.'
  - 'Import it in braces: `import { format } from "./money"`.'
  - 'Call `format(42)` and log it.'
checks:
  - name: It prints the formatted value through a named import
    run: cd /home/learner/lab/modules/convert && tsx bill.ts
    expect: '$42'
  - name: money.ts uses a named export, not a default
    run: cd /home/learner/lab/modules/convert && grep -qE 'export function format' money.ts && grep -qv 'export default' money.ts && echo ok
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
  Work in `~/lab/modules/typo`. Write `api.ts` exporting a named function `fetchUser(): string` returning `"user"`. Then write `caller.ts` that imports it with the **wrong case** — `{ FetchUser }` — and confirm `tsc --noEmit caller.ts` reports `TS2724`. Then fix `caller.ts` so it type-checks and prints:

  ```
  user
  ```
setup: |
  mkdir -p /home/learner/lab/modules/typo
hints:
  - 'First import `{ FetchUser }` (capital F) and run the check to see `TS2724`.'
  - 'Fix the case to `{ fetchUser }`.'
  - 'This catch is the whole point of named exports — the compiler knows the real name.'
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
