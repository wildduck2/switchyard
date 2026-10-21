---
id: workflows-and-triggers
title: "Workflows and triggers"
summary: "The `on:` block decides whether a run happens at all, and it is the one part of a workflow a local runner will not check for you — act selects on the event's name and ignores every filter inside it. This lesson writes the filters properly: the three shapes of `on:`, ordered branch patterns with negations, the asymmetry between `paths` and `paths-ignore`, tags as a separate namespace, pull request types and bases, typed dispatch inputs, and a cron that promises less than it looks like. Then it closes the gap act leaves with a trigger-contract checker — the documented rules, written out, applied to event fixtures — and turns a table of twenty-three expectations into a suite that catches a widened filter the moment somebody widens it."
minutes: 110
objectives:
  - "Write `on:` in all three shapes and say which one can carry filters"
  - "Apply ordered branch patterns with `!` negations, and explain why `branches` and `branches-ignore` cannot be combined"
  - "Distinguish `paths` from `paths-ignore`, including the rule that an ignore list only skips a push whose every file it covers"
  - "Treat tags as a namespace of their own, where branch filters never match and path filters are not evaluated"
  - "Declare `pull_request` types and a base-branch filter, and name the three types that apply when you declare none"
  - "Validate `workflow_dispatch` inputs against their declarations, and check a cron expression with actionlint"
  - "Use `act --eventpath` to supply a workflow's event context, and say why that is not a test of the `on:` block"
  - "Run a trigger-contract suite over event fixtures and read the disagreement a widened filter produces"
sources:
  - title: "Events that trigger workflows"
    url: https://docs.github.com/en/actions/using-workflows/events-that-trigger-workflows
  - title: "Workflow syntax for GitHub Actions"
    url: https://docs.github.com/en/actions/using-workflows/workflow-syntax-for-github-actions
  - title: "Triggering a workflow"
    url: https://docs.github.com/en/actions/using-workflows/triggering-a-workflow
resources:
  - title: "actionlint: the checks it makes"
    url: https://github.com/rhysd/actionlint/blob/main/docs/checks.md
    kind: tool
    note: "Every rule the linter knows, including the filter rules a runner never applies."
  - title: "yq"
    url: https://mikefarah.gitbook.io/yq/
    kind: tool
    note: "The YAML processor the lab's checker reads an `on:` block with, and edits one with."
  - title: "Manually running a workflow"
    url: https://docs.github.com/en/actions/managing-workflow-runs/manually-running-a-workflow
    kind: docs
    note: "What a dispatch form does with the inputs you declared, including the ones it refuses to submit."
---

## A workflow, and the three shapes of `on:`

```console runnable
$ ls .github/workflows
ci.yml
docs.yml
mainline.yml
manual.yml
nightly.yml
quiet.yml
review.yml
simple.yml
tags.yml

$ yq ".on" .github/workflows/simple.yml
push

$ yq -o=json ".on" .github/workflows/ci.yml
[
  "push",
  "pull_request"
]

$ yq ".on" .github/workflows/review.yml
pull_request:
  types: [opened, reopened]
  branches: [main]
  paths: ["src/**"]
```

A workflow is one YAML file in `.github/workflows`. The filename is yours to choose and means nothing to the service; `name:` is the label that appears in the interface, and if you leave it out the file path is used instead. The lab holds nine of them, each triggered differently, so that the rest of this lesson has something to be specific about.

`on:` comes in three shapes, and `yq` shows exactly what each one parses to.

A **string**: `on: push`, which is one event and no filters. A **list**: `on: [push, pull_request]`, which is several events and no filters. A **map**: the shape `review.yml` uses, where each event is a key whose value holds that event's filters — `types`, `branches`, `paths`. Only the map can carry filters, which is the whole reason it exists; `on: [push]` and `on: { push: {} }` mean the same thing.

One small YAML note worth having: `on` is a word some YAML parsers of an older vintage read as the boolean `true`. GitHub's parser does not, and neither does `yq`, which is why you see `on:` unquoted in every workflow ever published — but it is the reason you may occasionally see `"on":` in a file written by a tool that had to be careful.

## Branches, and the order patterns are read in

```console runnable
$ yq ".on.push" .github/workflows/mainline.yml
branches:
  - main
  - "release/**"
  - "!release/old-*"

$ python3 ../tools/triggers.py .github/workflows/mainline.yml push ../events/main-push.json
event: push is declared
ref: refs/heads/main is the branch main
branches: main against main release/** !release/old-* -> included
verdict: would run

$ python3 ../tools/triggers.py .github/workflows/mainline.yml push ../events/branch-push.json | tail -2
branches: release/2.1 against main release/** !release/old-* -> included
verdict: would run

$ python3 ../tools/triggers.py .github/workflows/mainline.yml push ../events/old-push.json | tail -2
branches: release/old-1.9 against main release/** !release/old-* -> no match
verdict: would not run

$ python3 ../tools/triggers.py .github/workflows/mainline.yml push ../events/tag-push.json | tail -2
branches: a tag push never matches a branch filter
verdict: would not run

$ python3 ../tools/triggers.py extra/both.yml push ../events/main-push.json | tail -2
invalid: branches and branches-ignore cannot both be used
verdict: would not run

$ actionlint extra/both.yml; echo "actionlint exit status $?"
extra/both.yml:5:5: both "branches" and "branches-ignore" filters cannot be used for the same event "push". note: use '!' to negate patterns [events]
  |
5 |     branches-ignore: ["wip/**"]
  |     ^~~~~~~~~~~~~~~~
actionlint exit status 1
```

`mainline.yml` filters a push to three patterns: `main`, `release/**`, and `!release/old-*`. The checker takes an event payload and says what the service would have decided, printing the reason as it goes.

A push to `main` is included by the first pattern. A push to `release/2.1` is included by the second. A push to `release/old-1.9` is matched by the second **and** by the third, and the third wins — because the list is evaluated **in order and the last match decides**. That is the rule for every filter list in a workflow: positives include, negations exclude, and a later entry overrides an earlier one. A list of nothing but negations is the one special case: anything that matches none of them is included, which is how `branches: ["!wip/**"]` means "everything except work branches".

The fourth case is a different kind of answer: a push of the tag `v1.2.0` against a `branches` filter is not merely unmatched, it is **inapplicable**, and the next section explains why.

The last two commands are about a mistake. `extra/both.yml` declares `branches` and `branches-ignore` for the same event, which looks like a tightening and is in fact a contradiction: the service rejects it, the checker refuses it as `invalid`, and `actionlint` names both keys, points at the second one, and tells you what to do instead — `use '!' to negate patterns` — with exit status 1. One list, ordered, with negations where you need them. There is no case where you need both keys.

## Paths, and the two ways to say them

```console runnable
$ yq ".on.push" .github/workflows/docs.yml
branches: [release]
paths:
  - "docs/**"
  - "!docs/drafts/**"

$ python3 ../tools/triggers.py .github/workflows/docs.yml push ../events/docs-push.json
event: push is declared
ref: refs/heads/release is the branch release
branches: release against release -> included
paths: docs/guide.md against docs/** !docs/drafts/** -> included
verdict: would run

$ python3 ../tools/triggers.py .github/workflows/docs.yml push ../events/release-push.json | tail -2
paths: src/app.js against docs/** !docs/drafts/** -> no match
verdict: would not run

$ python3 ../tools/triggers.py .github/workflows/docs.yml push ../events/draft-push.json | tail -2
paths: docs/drafts/next.md against docs/** !docs/drafts/** -> no match
verdict: would not run

$ yq ".on.push" .github/workflows/quiet.yml
paths-ignore:
  - "docs/**"
  - "**.md"

$ python3 ../tools/triggers.py .github/workflows/quiet.yml push ../events/main-push.json | tail -2
paths-ignore: src/app.js against docs/** **.md -> something is left
verdict: would run

$ python3 ../tools/triggers.py .github/workflows/quiet.yml push ../events/docs-push.json | tail -2
paths-ignore: docs/guide.md against docs/** **.md -> everything is ignored
verdict: would not run
```

`docs.yml` combines two kinds of filter: `branches: [release]` and a path list of `docs/**` with `!docs/drafts/**`. Filters of **different** kinds are ANDed — the branch must match *and* a path must match — while patterns **within** one kind are the ordered list from the last section.

Three pushes make that concrete. A change to `docs/guide.md` on `release`: the branch matches, the path matches, it runs. A change to `src/app.js` on `release`: the branch matched, no path did, it does not run. A change to `docs/drafts/next.md`: `docs/**` matched and then the negation overrode it, so it does not run.

`quiet.yml` says it the other way round with `paths-ignore: ["docs/**", "**.md"]`, and the asymmetry here is the thing people get wrong. A push of `src/app.js` runs, because something is left after the ignore list is applied. A push of `docs/guide.md` does not, because everything was ignored. So `paths-ignore` does **not** mean "skip pushes that touch the docs" — it means "skip pushes that touch **nothing but** the docs". A commit that edits a document and a source file runs the workflow, which is almost always what you wanted, and never what the name suggests.

Two hosted details to keep in mind. The files a push is filtered against come from the event, which carries the commits' added, modified and removed paths — and for a push of more than a few hundred files the service stops listing them and runs the workflow rather than guessing. And a pull request's paths are evaluated against the whole diff of the branch, not one commit, which is why the lab's pull request payloads carry a `changed` array of their own: a real payload does not list files, because the service computes the diff.

## Tags are not branches

```console runnable
$ yq ".on.push" .github/workflows/tags.yml
tags:
  - "v*.*.*"
  - "!v*.*.*-rc*"

$ python3 ../tools/triggers.py .github/workflows/tags.yml push ../events/tag-push.json
event: push is declared
ref: refs/tags/v1.2.0 is the tag v1.2.0
tags: v1.2.0 against v*.*.* !v*.*.*-rc* -> included
verdict: would run

$ python3 ../tools/triggers.py .github/workflows/tags.yml push ../events/rc-push.json | tail -2
tags: v1.3.0-rc1 against v*.*.* !v*.*.*-rc* -> no match
verdict: would not run

$ python3 ../tools/triggers.py .github/workflows/tags.yml push ../events/main-push.json | tail -2
tags: a branch push never matches a tag filter
verdict: would not run
```

`tags.yml` filters on `v*.*.*` with `!v*.*.*-rc*`: version tags, except candidates. The tag `v1.2.0` is included. The tag `v1.3.0-rc1` matches the first pattern and is then excluded by the second, the ordered rule again.

The third case is the one worth internalising. A push event carries exactly one ref, and that ref is either a branch or a tag — there is no event that is both. So `branches` and `tags` filter two disjoint namespaces, and the checker answers accordingly: a branch push against a tag filter is `a branch push never matches a tag filter`, and a tag push against a branch filter is its mirror image. A workflow that declares only `tags:` therefore never runs when you push a commit, and a workflow that declares only `branches:` never runs when you push a tag.

That has a practical consequence on release day. `git push` sends your commit, which is one event; `git push --follow-tags`, or a separate `git push origin v1.2.0`, sends the tag, which is a second event with a second run. If your release workflow is filtered on tags and nothing happened when you pushed the branch, nothing is wrong — the tag has not arrived yet. And one more documented rule, which the checker prints when it applies: path filters are not evaluated for a push of a tag at all, so `tags:` plus `paths:` is a filter list with a dead half.

## A pull request has types

```console runnable
$ yq ".on.pull_request" .github/workflows/review.yml
types: [opened, reopened]
branches: [main]
paths: ["src/**"]

$ python3 ../tools/triggers.py .github/workflows/review.yml pull_request ../events/pr-opened.json
event: pull_request is declared
types: opened against opened reopened -> included
base: the pull request targets main
branches: main against main -> included
paths: src/app.js against src/** -> included
verdict: would run

$ python3 ../tools/triggers.py .github/workflows/review.yml pull_request ../events/pr-synchronize.json | tail -2
types: synchronize against opened reopened -> no match
verdict: would not run

$ python3 ../tools/triggers.py .github/workflows/review.yml pull_request ../events/pr-docs.json | tail -2
paths: docs/guide.md against src/** -> no match
verdict: would not run

$ python3 ../tools/triggers.py .github/workflows/review.yml push ../events/main-push.json
event: push is not declared in this workflow
verdict: would not run

$ python3 ../tools/triggers.py .github/workflows/ci.yml pull_request ../events/pr-synchronize.json | tail -3
types: synchronize against opened synchronize reopened -> included
base: the pull request targets main
verdict: would run
```

`review.yml` declares three filters for `pull_request`, and each one means something slightly different from its push equivalent.

`types: [opened, reopened]` filters the payload's `action`. `branches: [main]` filters the **base** — the branch the pull request wants to merge *into*, not the branch it was written on, which is the opposite of what the word suggests the first few times you read it. `paths: ["src/**"]` filters the diff.

The four verdicts walk through all of it: an opened pull request into `main` changing `src/app.js` runs; the same pull request *synchronized* — that is, pushed to again — does not, because `synchronize` is not in the declared list; a pull request that only touches a document does not, because no path matched; and the `push` event does not even reach the filters, because this workflow declares only `pull_request`.

The second of those is the expensive one. Declaring `types: [opened]` means your checks run once, on the first commit, and never again as the author pushes fixes — the pull request stays green while the code changes underneath it. Which is why the default matters: declare no `types:` at all, as `ci.yml` does, and you get `[opened, synchronize, reopened]`, exactly the three that keep a pull request's checks honest. The checker prints that default when it applies it, and the right reason to override it is to *add* a type like `closed` or `ready_for_review`, not to remove `synchronize`.

## A manual trigger with typed inputs

```console runnable
$ yq ".on.workflow_dispatch.inputs" .github/workflows/manual.yml
level:
  description: "how much to do"
  type: choice
  required: true
  options: [quick, full]
dry:
  description: "stop before writing anything"
  type: boolean
  default: true
note:
  description: "a line for the log"
  type: string
  default: none

$ cat ../events/dispatch.json
{
  "inputs": { "level": "full", "dry": "true" }
}

$ python3 ../tools/triggers.py .github/workflows/manual.yml workflow_dispatch ../events/dispatch.json
event: workflow_dispatch is declared
inputs: level=full is one of quick full
inputs: dry=true is a boolean
inputs: note was not supplied, so the default none is used
verdict: would run

$ cat ../events/dispatch-bad.json
{
  "inputs": { "level": "everything" }
}

$ python3 ../tools/triggers.py .github/workflows/manual.yml workflow_dispatch ../events/dispatch-bad.json
event: workflow_dispatch is declared
inputs: level=everything is not one of quick full
inputs: dry was not supplied, so the default true is used
inputs: note was not supplied, so the default none is used
verdict: would not run
```

`workflow_dispatch` is the one trigger a person operates, and its `inputs:` are a small typed form. `manual.yml` declares three: `level`, a `choice` with two options and `required: true`; `dry`, a `boolean` with a default of true; `note`, a `string` with a default.

The checker validates a payload against those declarations, which is a kind of checking neither act nor the service's own log can do for you. A good payload — `level=full`, `dry=true` — gets one line per input: the choice is one of the options, the boolean is a boolean, and `note` falls back to its default. A payload with `level=everything` gets `is not one of quick full`, and a verdict of `would not run`.

That failure is worth more than it looks. On the service a bad input is caught by the form, which offers a drop-down for a `choice` and a checkbox for a `boolean`, or by the API, which refuses the request. Locally there is nothing: the `--input` flag of the previous module takes any name and any value, so a workflow that only accepts `quick` or `full` will cheerfully run locally with `level=everything` and fail somewhere inside a step. Checking the payload against the declaration is the only way to find that before it matters.

Two shapes to remember. Inputs arrive as **strings** — a `boolean` input is the text `true`, which is why `if: inputs.dry == 'true'` is written with quotes and `if: inputs.dry` is a bug that is always truthy. And a `required: true` input with no `default` is a form that cannot be submitted empty, which is the cheapest validation available: declare the choices and let the interface enforce them.

## A schedule, and what it promises

```console runnable
$ yq ".on" .github/workflows/nightly.yml
schedule:
  - cron: "17 3 * * *"

$ python3 ../tools/triggers.py .github/workflows/nightly.yml schedule ../events/schedule.json
event: schedule is declared
schedule: the service runs this on the default branch, at best effort
verdict: would run

$ actionlint .github/workflows/nightly.yml; echo "actionlint exit status $?"
actionlint exit status 0
```

`nightly.yml` carries one cron expression: `17 3 * * *`. Five fields — minute, hour, day of month, month, day of week — in **UTC**, with no timezone option, which means your nightly job moves by an hour relative to anywhere that keeps summer time.

There are no filters for `schedule`, so the checker's only answer is a reminder of what the trigger actually promises, and `actionlint` provides the other half: a valid expression produces no output and exit status 0. The previous module showed the other side of that — a cron of `every night at three` which no local run objects to and the linter rejects immediately.

What the service promises is less than the syntax suggests, and all of it is in the documentation. A scheduled workflow runs on the **default branch** only, from whatever the file says there; a schedule you add on a feature branch does nothing until it is merged. Delivery is **best effort**: the queue is heaviest on the hour and at midnight, runs can arrive minutes late, and the shortest interval the service accepts is five minutes. And a repository with no activity for sixty days has its scheduled workflows **disabled** until somebody pushes or re-enables them, which is a sensible rule that has surprised every team that keeps an archive repository with a nightly check in it.

So: pick a minute that is not zero, write the hour in UTC, and never build anything whose correctness depends on the run happening at the moment you asked for.

## The pattern rules, exactly

```console runnable
$ python3 ../tools/triggers.py --match 'release/*' release/2.1
release/2.1 matches release/*

$ python3 ../tools/triggers.py --match 'release/*' release/2.1/hotfix
release/2.1/hotfix does not match release/*

$ python3 ../tools/triggers.py --match 'release/**' release/2.1/hotfix
release/2.1/hotfix matches release/**

$ python3 ../tools/triggers.py --match 'v1.?' v1
v1 matches v1.?

$ python3 ../tools/triggers.py --match 'v1.+' v1.22
v1.22 does not match v1.+

$ python3 ../tools/triggers.py --match 'v[0-9]' v7
v7 matches v[0-9]
```

Filter patterns look like shell globs and are not shell globs. The checker's `--match` mode takes a pattern and a name and says whether they match, which makes the six rules testable one at a time.

`*` matches any run of characters **except a slash**: `release/*` matches `release/2.1` and does not match `release/2.1/hotfix`. `**` matches anything at all, slashes included, which is why `release/**` matches both and why nearly every real filter you will write uses it.

Then the two that catch everybody. `?` and `+` are **quantifiers on the character before them**, exactly as in a regular expression — not wildcards. So `v1.?` matches `v1`, because the dot is optional, and `v1.+` does **not** match `v1.22`, because it asks for one or more dots and gets one dot followed by digits. If you wrote `v1.?` meaning "v1 and one more character", you wrote something else.

`[0-9]` is a character range, matching one character from the set, and `!` at the start of a pattern negates it as the earlier sections showed.

The honest summary: this is a small language of GitHub's own, it is neither globbing nor regular expressions, and the only patterns worth writing in it are literal text plus `*` and `**`. Anything cleverer belongs in an `if:` condition inside the job, where the expression language is documented, testable and far more capable.

## The runner and the rule book

```console runnable
$ git branch --show-current
main

$ act push -W .github/workflows/docs.yml 2>/dev/null | grep -E "^.docs.*(\| |succeeded)"
[docs/publish]   | docs ran
[docs/publish] 🏁  Job succeeded

$ act push -W .github/workflows/mainline.yml --eventpath ../events/old-push.json 2>/dev/null | grep -E "^.mainline.*(\| |succeeded)"
[mainline/build]   | mainline ran for refs/heads/release/old-1.9
[mainline/build] 🏁  Job succeeded

$ python3 ../tools/triggers.py .github/workflows/mainline.yml push ../events/old-push.json | tail -2
branches: release/old-1.9 against main release/** !release/old-* -> no match
verdict: would not run

$ python3 ../tools/triggers.py .github/workflows/docs.yml push ../events/main-push.json > ../verdict.txt 2>&1; echo "the rules say exit status $?"
the rules say exit status 1

$ tail -2 ../verdict.txt
branches: main against release -> no match
verdict: would not run
```

Here is the gap this lesson exists to close, in two commands.

The branch is `main`. `act push -W .github/workflows/docs.yml` runs the `publish` job and reports a succeeded job — because the runner on this machine selects workflows by the event's **name** and nothing else, a fact the previous module proved by trying it both with and without an event payload. The filters are not consulted, so a workflow restricted to `release` and `docs/**` runs on `main` after a source change.

Supplying a payload does not change that, and the second pair of commands shows exactly what it does change. `act push --eventpath ../events/old-push.json` on the branch workflow prints `mainline ran for refs/heads/release/old-1.9` — the payload's `ref` reached `github.ref`, so the **context** came from the file. The job ran anyway. The checker, handed the same workflow and the same payload, says `release/old-1.9 against main release/** !release/old-* -> no match` and `would not run`: that ref is excluded by the negation, and the service would never have started this run at all.

So `--eventpath` is how you give a workflow a realistic context — the ref, the commit message, the pull request number, whatever your steps read out of `github.event` — and it is not a way to test the `on:` block. Both tools read the same payload and answer different questions about it.

The checker, given the documentation workflow and a push payload for `main`, prints `branches: main against release -> no match`, a verdict of `would not run`, and **exit status 1**.

Two tools, two questions. act answers *do my steps work*, which is the question you cannot answer by reading. The checker answers *would this have started*, which is the question you cannot answer by running. A workflow is ready when both have been asked, and the exit status is what lets the second one live in a script — a pre-commit hook, a make target, or a job in the pipeline itself. [[ci-fundamentals]] is the module that establishes what else local execution cannot prove; triggers are simply the part of that list you can do something about.

## A contract you can run

```console runnable
$ wc -l < ../tools/cases.txt
23

$ head -6 ../tools/cases.txt
simple.yml push main-push.json run
ci.yml push main-push.json run
ci.yml pull_request pr-opened.json run
mainline.yml push main-push.json run
mainline.yml push branch-push.json run
mainline.yml push old-push.json skip

$ sh ../tools/contract.sh
23 of 23 as the table says

$ yq -i '.on.push.paths = ["**"]' .github/workflows/docs.yml

$ yq ".on.push" .github/workflows/docs.yml
branches: [release]
paths:
  - '**'

$ sh ../tools/contract.sh; echo "suite exit status $?"
disagrees: docs.yml push release-push.json wanted skip got run
disagrees: docs.yml push draft-push.json wanted skip got run
21 of 23 as the table says
suite exit status 1

$ git checkout -- .github/workflows/docs.yml

$ sh ../tools/contract.sh
23 of 23 as the table says
```

`tools/cases.txt` holds twenty-three lines, each naming a workflow, an event, a payload and the word `run` or `skip`. That is a **trigger contract**: the filters are a specification, the payloads are its inputs, and the table is the expected output.

`tools/contract.sh` runs the checker for every line, compares the verdict with the table, prints any disagreement and tallies the rest. Twenty-three of twenty-three, and exit status 0.

Now widen a filter the way a well-meaning change does — `yq -i '.on.push.paths = ["**"]'` on the documentation workflow, which is the sort of edit that happens when somebody wants "the docs job to run a bit more often". The suite names the two cases that changed: a source-only push to `release` and a draft push now both start a workflow that the table says should skip them. Twenty-one of twenty-three, exit status 1. `git checkout` puts the file back and the suite is green again.

This is a test, in the ordinary sense, over a part of a workflow that usually has none. Keep the table beside the workflows; add a line to it whenever you add a filter; run it in the pipeline, where a job that checks its own repository's triggers costs a couple of seconds. The failure it prevents is not a crash — it is a workflow that silently starts running on every push for three months, or one that silently stops running at all and takes your test coverage with it. Both of those are invisible in a log, and both of them are one line in a table.

The next lesson goes inside the job: steps, the actions a step can call, the files a step writes to pass values on, and the contexts and expressions that read them. That is where [[testing-in-pipelines]] will eventually put its test runs — but first, the mechanics of a step.

```task
id: trig-order-decides
title: Write a filter that is nothing but a negation
goal: |
  `~/lab/github-actions/ordering` holds the lab: a clone `work` with nine workflows, an `extra` directory, and `../events` full of push payloads.

  Make a new workflow `extra/order.yml` by copying `.github/workflows/simple.yml`, and give its push trigger exactly one branch pattern — the negation that excludes the old release branches, `old-` with anything after it, under `release/`. Leave the job alone.

  Then ask the checker about three payloads and write four files in the lab directory, not in the clone:

  - `pattern.txt`: the one pattern, read back out of the file you wrote;
  - `main.txt`: `run` or `skip` for `main-push.json`;
  - `old.txt`: the same for `old-push.json`;
  - `release.txt`: the same for `docs-push.json`.
hints:
  - 'A list of only negations includes every name that matches none of them, so you do not need a positive pattern at all.'
  - 'Set the whole trigger in one go with yq, writing the push key and its branches list as the new value of the on key.'
  - 'Keep the pattern in single quotes, which stops the shell treating the leading character as history.'
  - 'The checker exits zero when a workflow would run and one when it would not, so an if around it is all you need to choose a word.'
checks:
  - name: The filter holds the negation and nothing else
    run: 'cd /home/learner/lab/github-actions/ordering && cat pattern.txt'
    expect: "!release/old-*"
  - name: A name that matches no negation is included
    run: 'cd /home/learner/lab/github-actions/ordering && cat main.txt'
    expect: "run"
  - name: The one it does match is excluded
    run: 'cd /home/learner/lab/github-actions/ordering && cat old.txt'
    expect: "skip"
  - name: And so is everything else included
    run: 'cd /home/learner/lab/github-actions/ordering && cat release.txt'
    expect: "run"
setup: |
  TRIG_DIR=/home/learner/lab/github-actions/ordering
  @include shared/trig-start.sh
solution: |
  D=/home/learner/lab/github-actions/ordering
  cd $D/work
  cp .github/workflows/simple.yml extra/order.yml
  yq -i '.on = {"push": {"branches": ["!release/old-*"]}}' extra/order.yml
  yq '.on.push.branches[0]' extra/order.yml > $D/pattern.txt
  if python3 ../tools/triggers.py extra/order.yml push ../events/main-push.json > /dev/null 2>&1; then echo run; else echo skip; fi > $D/main.txt
  if python3 ../tools/triggers.py extra/order.yml push ../events/old-push.json > /dev/null 2>&1; then echo run; else echo skip; fi > $D/old.txt
  if python3 ../tools/triggers.py extra/order.yml push ../events/docs-push.json > /dev/null 2>&1; then echo run; else echo skip; fi > $D/release.txt
```
```task
id: trig-one-list-not-two
title: Turn two filter keys into one ordered list
goal: |
  `~/lab/github-actions/bothkeys` holds the same lab. Its `extra/both.yml` declares `branches` and `branches-ignore` for the same push event, which the service rejects outright.

  Record what `actionlint` makes of it, then fix the file the way the linter tells you to: one `branches` list that keeps `main` and adds the work branches as a negation, `wip/` with anything under it. Record the result, and ask the checker what the fixed workflow does with `main-push.json`.

  Write four files in the lab directory:

  - `before.txt`: actionlint's exit status for the file as it came;
  - `after.txt`: its exit status after your fix;
  - `keys.txt`: how many filter keys are left under the push event;
  - `main.txt`: `run` or `skip` from the checker, for the fixed file and that payload.
hints:
  - 'A path step with a hyphen in it is arithmetic to yq, so wrap that key name in brackets and quotes to delete it.'
  - 'Append to a list with the plus-equals form rather than replacing the whole thing, so the positive pattern survives.'
  - 'echo of the status variable on the line straight after the linter keeps its exit status; do not put the linter in a pipeline first.'
  - 'The keys of a map, piped to length, answer the counting question in one expression.'
checks:
  - name: Two keys for one event is an error
    run: 'cd /home/learner/lab/github-actions/bothkeys && cat before.txt'
    expect: "1"
  - name: One ordered list is not
    run: 'cd /home/learner/lab/github-actions/bothkeys && cat after.txt'
    expect: "0"
  - name: Because only one key is left
    run: 'cd /home/learner/lab/github-actions/bothkeys && cat keys.txt'
    expect: "1"
  - name: And it still includes the branch you wanted
    run: 'cd /home/learner/lab/github-actions/bothkeys && cat main.txt'
    expect: "run"
setup: |
  TRIG_DIR=/home/learner/lab/github-actions/bothkeys
  @include shared/trig-start.sh
solution: |
  D=/home/learner/lab/github-actions/bothkeys
  cd $D/work
  actionlint extra/both.yml > $D/before.log 2>&1
  echo $? > $D/before.txt
  yq -i 'del(.on.push["branches-ignore"])' extra/both.yml
  yq -i '.on.push.branches += ["!wip/**"]' extra/both.yml
  actionlint extra/both.yml > $D/after.log 2>&1
  echo $? > $D/after.txt
  yq '.on.push | keys | length' extra/both.yml > $D/keys.txt
  if python3 ../tools/triggers.py extra/both.yml push ../events/main-push.json > /dev/null 2>&1; then echo run; else echo skip; fi > $D/main.txt
```
```task
id: trig-ignore-is-not-skip
title: Find the push an ignore list does not skip
goal: |
  `~/lab/github-actions/ignoring` holds the same lab. Its `.github/workflows/quiet.yml` is triggered by every push except, it seems, the documentation: `paths-ignore` lists `docs/**` and `**.md`.

  Write two push payloads of your own in `../events`, both on `main`, each listing its changed files under a top-level `changed` array:

  - `mixed.json`, changing `docs/guide.md` and `src/app.js`;
  - `alldocs.json`, changing `docs/guide.md` and `README.md`.

  Ask the checker about both, and write four files in the lab directory:

  - `mixed.txt`: `run` or `skip` for the first payload;
  - `alldocs.txt`: the same for the second;
  - `mixedwhy.txt`: the phrase the checker puts after the arrow on its paths line, for the first;
  - `alldocswhy.txt`: the same phrase for the second.
hints:
  - 'The checker reads changed files from a head commit or from a plain changed array, so the array is the shorter payload to write.'
  - 'README.md is at the top of the clone, and one of the two ignore patterns covers a markdown file anywhere.'
  - 'An ignore list has to cover every changed file before the push is skipped; one file it does not cover is enough to start the run.'
  - 'Everything after the arrow on the paths line is the reason; a sed substitution that deletes up to and including the arrow leaves just that.'
checks:
  - name: A mixed push is not skipped
    run: 'cd /home/learner/lab/github-actions/ignoring && cat mixed.txt'
    expect: "run"
  - name: A push the list covers entirely is
    run: 'cd /home/learner/lab/github-actions/ignoring && cat alldocs.txt'
    expect: "skip"
  - name: The reason names what survived
    run: 'cd /home/learner/lab/github-actions/ignoring && cat mixedwhy.txt'
    expect: "something is left"
  - name: And the reason it was skipped names what did not
    run: 'cd /home/learner/lab/github-actions/ignoring && cat alldocswhy.txt'
    expect: "everything is ignored"
setup: |
  TRIG_DIR=/home/learner/lab/github-actions/ignoring
  @include shared/trig-start.sh
solution: |
  D=/home/learner/lab/github-actions/ignoring
  cd $D/work
  cat > ../events/mixed.json <<'JEOF'
  {
    "ref": "refs/heads/main",
    "changed": ["docs/guide.md", "src/app.js"]
  }
  JEOF
  cat > ../events/alldocs.json <<'JEOF'
  {
    "ref": "refs/heads/main",
    "changed": ["docs/guide.md", "README.md"]
  }
  JEOF
  for p in mixed alldocs; do
    if python3 ../tools/triggers.py .github/workflows/quiet.yml push ../events/$p.json > $D/$p.log 2>&1; then echo run; else echo skip; fi > $D/$p.txt
    sed -n 's/.*-> //p' $D/$p.log > $D/${p}why.txt
  done
```
```task
id: trig-add-three-cases
title: Add the cases the table is missing
goal: |
  `~/lab/github-actions/casetable` holds the same lab. `tools/cases.txt` has twenty-three lines of workflow, event, payload and expected word, and `tools/contract.sh` checks every one of them.

  Three combinations the table says nothing about are worth pinning down, because each one is a rule rather than an example. Work out the right word for each, add all three to the table in this order, and run the suite:

  - `simple.yml` with `push` and `tag-push.json`, which asks what an unfiltered trigger does with a tag;
  - `mainline.yml` with `push` and `docs-push.json`, which asks whether `release/**` covers the branch named `release`;
  - `quiet.yml` with `push` and `tag-push.json`, which asks what a path filter does on a tag push.

  Write three files in the lab directory:

  - `lines.txt`: how many lines the table has now;
  - `total.txt`: the number the suite reports as both its tally and its total;
  - `status.txt`: the suite's exit status.
hints:
  - 'Ask the checker about each combination before you write its word down; guessing one wrong makes the suite fail and tells you nothing about which.'
  - 'A trigger with no filters at all has nothing to disagree with the ref about.'
  - 'Two stars match a slash and everything after it, which is not the same as matching nothing at all.'
  - 'One of these three is the rule that a tag push is never filtered by paths, which makes the filter on that workflow dead weight.'
checks:
  - name: Three cases were added
    run: 'cd /home/learner/lab/github-actions/casetable && cat lines.txt'
    expect: "26"
  - name: The suite agrees with every one of them
    run: 'cd /home/learner/lab/github-actions/casetable && cat total.txt'
    expect: "26"
  - name: So it passes
    run: 'cd /home/learner/lab/github-actions/casetable && cat status.txt'
    expect: "0"
  - name: And the table still names the workflows it checks
    run: 'cd /home/learner/lab/github-actions/casetable && grep -c "^quiet.yml push tag-push.json run$" tools/cases.txt'
    expect: "1"
setup: |
  TRIG_DIR=/home/learner/lab/github-actions/casetable
  @include shared/trig-start.sh
solution: |
  D=/home/learner/lab/github-actions/casetable
  cd $D/work
  cat >> ../tools/cases.txt <<'CEOF'
  simple.yml push tag-push.json run
  mainline.yml push docs-push.json skip
  quiet.yml push tag-push.json run
  CEOF
  wc -l < ../tools/cases.txt > $D/lines.txt
  sh ../tools/contract.sh > $D/suite.txt 2>&1
  echo $? > $D/status.txt
  sed -n 's/^\([0-9]*\) of .*/\1/p' $D/suite.txt > $D/total.txt
```

```quiz
id: trig-ignore-covers-everything
question: "A workflow is triggered by `push`, with a `paths-ignore` list whose only entry is `docs/**`. Somebody pushes one commit that edits `docs/guide.md` and `src/app.js` together. Does the workflow run?"
options:
  - id: a
    text: "Yes: an ignore list only skips a push whose every changed file it covers, and the source file is not covered"
    correct: true
  - id: b
    text: "No: one changed file matching the ignore list is enough to skip the push, which is what the key is for"
  - id: c
    text: "Yes, but only because a mixed commit cannot be filtered; the service skips filtering and runs everything"
  - id: d
    text: "It depends on the order of the files in the commit, since the first file decided is the one that decides the push"
explanation: |
  The name promises one thing and the rule says another, which is why this is the filter people get wrong most often. `paths-ignore` is evaluated over the whole set of files the push changed, and the push is skipped only when **every** one of them is covered by the list; a single file left over is enough to start the run. So an ignore list does not mean "skip pushes that touch the documentation", it means "skip pushes that touch nothing but the documentation" — and a commit that edits a guide and a source file together is a push that touches something else. That is almost always the behaviour you wanted, since the point of the filter is to avoid burning a build on a typo fix, not to make your tests disappear whenever a document happens to be in the commit. The failure to watch for is the opposite one: a workflow you believe is skipped quietly running on half your pushes, or `paths` and `paths-ignore` written as if they were mirror images. They are not symmetrical — `paths` passes when **any** file matches, `paths-ignore` fails only when **all** files match — so converting one into the other is a rewrite, not a rename. When it matters, write the two payloads out, one mixed and one not, and ask a checker rather than reasoning from the key's name.
```
```quiz
id: trig-default-types
question: "A `pull_request` workflow is changed to declare `types: [opened]` so that it stops running so often. What does the change cost, and what were the types before it?"
options:
  - id: a
    text: "The checks stop running when the author pushes again, because the default is opened, synchronize and reopened"
    correct: true
  - id: b
    text: "Nothing: the default is opened alone, so declaring it changes only how explicit the file is"
  - id: c
    text: "The checks stop running on a reopened pull request, which the default covered along with every other type"
  - id: d
    text: "The checks run once per pull request rather than once per commit, which is what the author of the change was asking for"
explanation: |
  Declare no `types:` and you get `[opened, synchronize, reopened]` — and `synchronize` is the one that matters, because it is the event for "the author pushed more commits to the branch". Remove it and the checks run on the first commit of a pull request and never again: the author pushes a fix, the pull request keeps the green tick it earned from the code it no longer contains, and the review is being done against evidence that has expired. That is worse than having no checks at all, since a stale pass is trusted and a missing pass is noticed. The right reason to write `types:` is to **add** something the default leaves out — `closed`, so a merged pull request can clean up its preview environment; `ready_for_review`, so a draft does not burn minutes until somebody asks for eyes; `labeled`, for a workflow a human opts into. If the real complaint is cost rather than noise, the tools for it are `paths` filters, a `concurrency` group with `cancel-in-progress` so an old run is cancelled when a new commit arrives, and jobs that exit early on a cheap condition. All three keep `synchronize` and reduce the work; removing `synchronize` only reduces the truth.
```
```quiz
id: trig-tag-is-not-a-branch
question: "A release workflow is triggered by `push`, with a `tags` list holding `v*.*.*` and a `paths` list holding `src/**`. The release commit is pushed to `main`, and nothing starts. What is going on?"
options:
  - id: a
    text: "The tag has not been pushed yet: a branch push cannot match a tag filter, and the path filter is dead weight either way"
    correct: true
  - id: b
    text: "The path filter rejected it, since the release commit changed only the version file and nothing under the source directory"
  - id: c
    text: "A tag filter matches the tags that point at the pushed commit, so the tag has to exist before the commit is pushed"
  - id: d
    text: "Both filters have to match and the branch is not a tag, so the workflow can only ever run on a tag that also changes the source"
explanation: |
  A push event carries exactly one ref, and that ref is either a branch or a tag — there is no event that is both. So `branches` and `tags` filter two disjoint namespaces: a workflow declaring only `tags:` never runs when you push a commit, and one declaring only `branches:` never runs when you push a tag. On release day that means two events, not one. `git push` sends the commit; `git push origin v1.2.0`, or `git push --follow-tags`, sends the tag, and only the second starts this workflow. Nothing is broken when the first push does nothing — the trigger has simply not happened yet. The second half of the answer is the part that bites later: **path filters are not evaluated for a tag push at all**, so the `paths:` key in this workflow has no effect and never will. It reads like a tightening and is pure decoration, which is exactly the kind of line that survives a review because everybody assumes it is doing something. Remove it, and if you really need the release to depend on what changed, compute that inside a job — where you can read the diff with the full expression language and `if:` conditions, and where somebody can see your reasoning.
```
```quiz
id: trig-quantifiers-not-wildcards
question: "A tag filter is written `v1.+` in the hope of catching `v1.22` and friends. What does that pattern actually match?"
options:
  - id: a
    text: "Names with one or more dots after `v1`, since `+` is a quantifier on the character before it rather than a wildcard"
    correct: true
  - id: b
    text: "Nothing at all, because `+` is not a character these filters recognise and the pattern is rejected as malformed"
  - id: c
    text: "Exactly `v1.22` and any other name with `v1.` followed by one or more characters, which is what was intended"
  - id: d
    text: "Any name starting with `v1` and containing at least one more component, with the dot treated as a separator"
explanation: |
  Filter patterns look like shell globs, behave like neither globs nor regular expressions, and have two characters that catch everybody: `?` and `+` are **quantifiers on the preceding character**, exactly as in a regular expression. So `v1.+` asks for `v1` followed by one or more dots, and `v1.22` — one dot, then digits — does not match it; `v1.?` makes the dot optional and therefore matches the bare name `v1`. If you meant "anything after the dot", the character that does that is `*`, which matches any run of characters up to a slash, or `**`, which matches across slashes too. That difference is the other half of the same lesson: `release/*` matches `release/2.1` and not `release/2.1/hotfix`, while `release/**` matches both, which is why nearly every filter worth writing uses the double form. The honest advice is to stop being clever here. This is a small language of GitHub's own with no test runner, no error for a pattern that matches nothing, and no notification when a workflow silently stops triggering — a misspelled filter produces no run, and no run produces no log. Keep patterns to literal text plus `*` and `**`, check them against real names before you trust them, and put anything that needs real matching into an `if:` expression inside the job, where the language is documented and the result is visible.
```
