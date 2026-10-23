---
id: securing-workflows
title: "Securing workflows"
summary: "Every rule in this lesson is one the local runner cannot test: it has no token, so `permissions` does nothing; it fetches whatever reference you write, so a tag is as good as a commit to it; and it substitutes an expression into a script whether or not the text came from a stranger. So the work is split. The runner replays an untrusted pull request against a secret file that holds no deployment key, and shows the job taking the other branch. `actionlint` rejects the unsafe interpolation, names the payload fields it distrusts, and explains why the `secrets` context cannot appear in an `if`. And a policy check over the metadata holds the rest — least privilege, commit pins, and the `pull_request_target` pattern that hands a stranger's code the repository's own token."
minutes: 115
objectives:
  - "Read what the automatic token is, and say why this runner cannot test anything about it"
  - "Declare least-privilege `permissions` at the workflow level and tighten or widen it per job"
  - "Explain why `write-all` and an undeclared default are both policy failures, and which of the two the linter catches"
  - "Pin an external action to a commit, and say what a tag does and does not promise"
  - "Replay a fork pull request with a secret file holding no deployment key, and watch the job take the other branch"
  - "Name the payload fields a linter treats as untrusted, and pass one into a script safely"
  - "Say what makes `pull_request_target` plus a checkout of the head dangerous"
  - "Run a policy check over every workflow, pinned by a table so a loosened permission is caught at once"
sources:
  - title: "Security hardening for GitHub Actions"
    url: https://docs.github.com/en/actions/security-guides/security-hardening-for-github-actions
  - title: "Automatic token authentication"
    url: https://docs.github.com/en/actions/security-guides/automatic-token-authentication
  - title: "Workflow syntax: permissions"
    url: https://docs.github.com/en/actions/using-workflows/workflow-syntax-for-github-actions#permissions
resources:
  - title: "Events that trigger workflows"
    url: https://docs.github.com/en/actions/using-workflows/events-that-trigger-workflows
    kind: docs
    note: "Which events give a workflow the base repository's token, and which run in the fork's context."
  - title: "actionlint: untrusted inputs"
    url: https://github.com/rhysd/actionlint/blob/main/docs/checks.md#untrusted-inputs
    kind: docs
    note: "The exact list of payload properties the linter treats as attacker-controlled, and why."
  - title: "Keeping your actions up to date with Dependabot"
    url: https://docs.github.com/en/code-security/dependabot/working-with-dependabot/keeping-your-actions-up-to-date-with-dependabot
    kind: docs
    note: "How to pin by commit without the pins rotting, which is the usual objection to pinning."
---

## What the runner cannot tell you

```console runnable
$ yq ".permissions, .jobs.look.permissions" .github/workflows/perms.yml
contents: read
contents: read
pull-requests: write

$ act push -W .github/workflows/perms.yml 2>/dev/null | grep -E " \| "
[perms/look]   | token length 0
[perms/look]   | actor is nektos/act

$ act push -W .github/workflows/perms.yml --secret-file ../token.env 2>/dev/null | grep -E " \| "
[perms/look]   | token length 8
[perms/look]   | actor is nektos/act
```

`perms.yml` declares `permissions: contents: read` for the workflow and widens one job to `pull-requests: write`, which is the shape a hardened repository uses: a narrow default, loosened per job, never the other way round. Then run it here and watch the entire subject of this lesson disappear.

`token length 0`. There is no token, because there is no GitHub: nothing issued a credential for this run, and `github.token` resolves to the empty string. Supply one in a secret file and the length becomes whatever you wrote — eight characters of a made-up word — which proves only that the value was passed through. `github.actor` is the string `nektos/act` on every run, whoever you are.

So this runner cannot test a single thing about authorization. It does not know what `contents: read` means, it will not stop a step from pushing, and a green run says nothing about whether the token could have done what the step asked. That is not a defect; it is the boundary of what a local run is. Everything below is therefore split in two: the behaviour you can replay, and the policy you have to lint.

## Least privilege, and where the default comes from

```console runnable
$ yq ".permissions, .jobs.a.permissions" extra/badperms.yml
write-all
contents: write
nosuch-scope: read
issues: sideways

$ actionlint extra/badperms.yml 2>&1 | grep -E "^extra"
extra/badperms.yml:9:7: unknown permission scope "nosuch-scope". all available permission scopes are "actions", "artifact-metadata", "attestations", "checks", "contents", "deployments", "discussions", "id-token", "issues", "models", "packages", "pages", "pull-requests", "repository-projects", "security-events", "statuses" [permissions]
extra/badperms.yml:10:15: "sideways" is invalid as permission of scope "issues". available values are "read", "write", "none" [permissions]

$ python3 ../tools/harden.py extra/badperms.yml ../tools/policy.yml; echo "checker exit status $?"
write-all: the workflow asks for every scope at once
scope: job a asks for contents write, which only release.yml may
problems: 2
checker exit status 1
```

The token's permissions have three layers. The repository or organisation sets a default — on new repositories that default is read-only, on older ones it may still be the permissive one. A `permissions` block in the workflow replaces that default for every job. A `permissions` block in a job replaces it again for that job. Replace, not merge: a job block that names one scope sets every other scope to none, which is exactly what you want and surprises people who expected to add to the default.

`extra/badperms.yml` does three things wrong, and the linter catches two of them. It flags `nosuch-scope`, listing all sixteen scopes that exist — a genuinely useful error, because the scope names are inconsistent enough that `pull-requests` and `security-events` are easy to misspell. It flags `sideways`, naming the three values a scope may have: `read`, `write` and `none`.

What it does not flag is `permissions: write-all`, because that is valid syntax. It is also the thing most worth rejecting in review: it hands the job every scope, which in practice means a step that gets compromised can push to the default branch, publish a package, approve a check and open a release. The checker reports it, along with `contents: write` in a file the policy does not allow it in. Those two lines are policy, not syntax, which is why they need a tool that reads a policy.

## Pinning what you run

```console runnable
$ yq ".jobs.a.steps[].uses" .github/workflows/pinned.yml
docker/setup-buildx-action@c47758b77c9736f4b2ef4073d4d51994fabfe349
docker/login-action@0d4c9c5ea7693da7b068278f7b52bda2a190a446
./.github/actions/noop

$ actionlint extra/tagged.yml; echo "linter exit status $?"
linter exit status 0

$ python3 ../tools/harden.py extra/tagged.yml ../tools/policy.yml
pin: step 1 of job a uses docker/login-action@v3, which is not a commit
problems: 1
```

`uses: docker/login-action@v3` is a reference to a tag, and a tag is a name someone else can move. Pinning to the forty-character commit is what makes the reference mean one thing for ever: `docker/login-action@0d4c9c5ea7693da7b068278f7b52bda2a190a446` is a specific tree, and the comment after it is how you keep the file readable.

The linter has nothing to say about this — exit status 0 on the tagged file — because a tag is perfectly legal. The checker reports it, naming the step and the reference. This is the rule most repositories adopt first after an action they trusted was compromised, and the usual objection is that pins rot; the answer is the dependency bot in this lesson's resources, which rewrites the commit and the comment together.

Note what is exempt: a reference beginning `./` is a path into this repository, which is not somebody else's code, and `docker://` is an image reference with its own digest. Everything else is a pin.

## An untrusted string in a script

```console runnable
$ cat events/issue.json
{
  "action": "opened",
  "issue": {
    "number": 4,
    "title": "please fix $HOME in the readme"
  }
}

$ yq ".jobs.a.steps" extra/interp.yml
- run: echo "title is ${{ github.event.issue.title }}"
- run: echo "safe title is $TITLE"
  env:
    TITLE: ${{ github.event.issue.title }}

$ act issues -W extra/interp.yml --eventpath events/issue.json 2>/dev/null | grep -E " \| "
[interp/a]   | title is please fix /home/learner in the readme
[interp/a]   | safe title is please fix $HOME in the readme

$ actionlint extra/interp.yml 2>&1 | grep -E "^extra"
extra/interp.yml:11:33: "github.event.issue.title" is potentially untrusted. avoid using it directly in inline scripts. instead, pass it through an environment variable. see https://docs.github.com/en/actions/reference/security/secure-use#good-practices-for-mitigating-script-injection-attacks for more details [expression]
```

Here is the mechanism, with nothing dangerous in it. The event payload has an issue title containing the three characters that mean a variable in a shell. One step writes the title straight into its script; the other passes it through `env:` and reads the variable.

The first step prints `title is please fix /home/learner in the readme`. The title said `$HOME` and the output says this machine's home directory — because an expression is substituted into the script **before** the shell sees it, so the title did not arrive as data, it arrived as source code, and the shell then interpreted it. The second step prints the title exactly as written, because by the time the shell runs, the title is the value of a variable and expansion does not happen twice.

That is the whole of script injection. A title, a branch name, a comment body or a pull request description is written by whoever opened it; the moment one of them is interpolated into a `run:` block, that person is contributing to your script. The fix is the second step, every time: put the value in `env:` and reference the variable, quoted.

`actionlint` flags the first step by name, says the property is potentially untrusted, tells you to pass it through an environment variable, and links the hardening guide. Of everything in this lesson, this is the check to put in a hook today.

## Which fields count as untrusted

```console runnable
$ yq ".jobs.a.steps[0].run" extra/refs.yml
echo "base is ${{ github.event.pull_request.base.ref }} head is ${{ github.event.pull_request.head.ref }}"

$ actionlint extra/refs.yml 2>&1 | grep -E "^extra"
extra/refs.yml:9:82: "github.event.pull_request.head.ref" is potentially untrusted. avoid using it directly in inline scripts. instead, pass it through an environment variable. see https://docs.github.com/en/actions/reference/security/secure-use#good-practices-for-mitigating-script-injection-attacks for more details [expression]

$ python3 ../tools/harden.py extra/refs.yml ../tools/policy.yml
untrusted: step 1 of job a puts github.event.pull_request.head.ref straight into a script
problems: 1

$ actionlint .github/workflows/fork.yml; echo "linter exit status $?"
linter exit status 0
```

The distrust is specific, not general. In a file that interpolates both `base.ref` and `head.ref`, only the head ref is reported: the base is a branch in your repository, named by your rules, while the head ref is a branch name in the contributor's fork and can be whatever they can commit under. The checker here uses a list — titles, bodies, the head ref, a comment body and `github.head_ref` — and the full list the linter uses is in this lesson's resources.

The last command is the ordinary case: a workflow that reads `github.event.pull_request.head.repo.fork` and a secret through `env:` passes the linter with nothing to say. Reading the payload is not the problem. Interpolating the parts of it a stranger wrote into a script is.

## Replaying a pull request that is not yours

```console runnable
$ yq ".pull_request.head.repo, .pull_request.base.ref" events/forkpr.json
{
  "fork": true,
  "full_name": "someone/their-fork"
}
"main"

$ yq ".env, .jobs.test.steps[1].run" .github/workflows/fork.yml | head -8
DEPLOY_KEY: ${{ secrets.DEPLOY_KEY }}
if [ -n "$DEPLOY_KEY" ]; then
  echo "would deploy"
else
  echo "no deploy secret, running tests only"
fi


$ act pull_request -W .github/workflows/fork.yml --eventpath events/forkpr.json --secret-file ../nodeploy.env 2>/dev/null | grep -E " \| "
[fork/test]   | fork is true
[fork/test]   | no deploy secret, running tests only

$ act pull_request -W .github/workflows/fork.yml --eventpath events/forkpr.json --secret-file ../withdeploy.env 2>/dev/null | grep -E " \| "
[fork/test]   | fork is true
[fork/test]   | would deploy
```

`events/forkpr.json` is a pull request from a fork: `fork: true`, a head ref in somebody else's repository, a base ref of `main`. The workflow lifts the deployment key into a workflow-level `env` and the step branches on whether the variable is empty.

Replay it with `../nodeploy.env`, a secret file that contains one unrelated entry and no deployment key, and the job prints `no deploy secret, running tests only`. Replay it with `../withdeploy.env` and the same job prints `would deploy`. The two runs differ only in which secret file was named, which is the point: the behaviour under test is what the job does when the secret is absent.

That matters because on GitHub it *is* absent. A `pull_request` from a fork runs with a read-only token and no access to secrets, so every workflow that both tests and deploys has an invisible second mode — the one it takes for contributors — and that mode is almost never exercised before someone outside the team opens a pull request. Replaying it with a secret file that deliberately omits the key is how you find out whether the fork path works, fails loudly, or silently deploys nothing while reporting success.

## Why the secrets context cannot be a condition

```console runnable
$ yq ".jobs.a.steps[0]" extra/secretif.yml
if: ${{ secrets.DEPLOY_KEY != '' }}
run: echo "would deploy"

$ act push -W extra/secretif.yml 2>&1 | grep -E "not valid|Unknown Variable Access" | head -2
Error: workflow is not valid. 'secretif.yml': Line: 7 Column 5: Failed to match job-factory: Line: 10 Column 9: Failed to match run-step: Line: 10 Column 13: Unknown Variable Access secrets
Line: 10 Column 9: Failed to match regular-step: Line: 10 Column 13: Unknown Variable Access secrets

$ actionlint extra/secretif.yml 2>&1 | grep -E "^extra"
extra/secretif.yml:10:17: context "secrets" is not allowed here. available contexts are "env", "github", "inputs", "job", "matrix", "needs", "runner", "steps", "strategy", "vars". see https://docs.github.com/en/actions/learn-github-actions/contexts#context-availability for more details [expression]

$ python3 ../tools/harden.py extra/secretif.yml ../tools/policy.yml
context: step 1 of job a reads the secrets context in an if, where it does not exist
problems: 1
```

The obvious way to write that guard is `if: ${{ secrets.DEPLOY_KEY != '' }}`, and it is not allowed. The runner refuses the whole file with a schema error about an unknown variable access — note that the file does not fail, it fails to parse, so nothing in it runs. The linter says it properly: the `secrets` context is not available here, and lists the ten contexts that are.

The reason is worth knowing rather than memorising. Conditions are evaluated while the run is being planned, before a job is dispatched to a runner, and secrets are delivered to the runner — so at the moment the condition is evaluated there is nothing to read. The supported shapes are the ones in the previous block: lift the secret into `env` and test the variable inside a script, or, when the decision has to be made before the job starts, decide on something the planner can see, such as the event, the ref, or whether the head repository is a fork.

## The dangerous pair

```console runnable
$ cat extra/target.yml
name: target
on: pull_request_target
permissions:
  contents: read
jobs:
  a:
    runs-on: ubuntu-latest
    permissions:
      contents: read
    steps:
      - uses: docker/setup-buildx-action@c47758b77c9736f4b2ef4073d4d51994fabfe349 # v3.7.1
        with:
          ref: ${{ github.event.pull_request.head.sha }}
      - run: echo "this job has the base repository token and the fork code"

$ actionlint extra/target.yml; echo "linter exit status $?"
linter exit status 0

$ python3 ../tools/harden.py extra/target.yml ../tools/policy.yml; echo "checker exit status $?"
target: pull_request_target checks out the fork head in step 1 of job a
problems: 1
checker exit status 1
```

`pull_request_target` looks like a small variation on `pull_request` and is the opposite of it. It runs in the context of the **base** repository: the workflow file comes from the base branch, the token is the base repository's, and secrets are available — which is exactly why it exists, since it is the only way to label or comment on a pull request from a fork.

Then look at the step. It checks out `github.event.pull_request.head.sha` — the contributor's code — into a job that holds the repository's own token and secrets. Any build step, any test, any lifecycle script in a dependency manifest is now code the contributor wrote, running with your credentials. That is the single most exploited pattern in GitHub Actions, and it has its own name in the write-ups: pwn request.

The linter is silent, because every line of it is valid. The checker reports it, because the policy lists `pull_request_target` and `workflow_run` as dangerous events and looks for a checkout of the head in any job that uses one. The safe shapes are to not check out the head at all, which covers the labelling case, or to split the work — a `pull_request` workflow builds and tests with no secrets, and a `workflow_run` workflow consumes its artefact afterwards, treating everything in that artefact as data.

## A policy, written down

```console runnable
$ cat ../tools/policy.yml
# What a workflow in this repository is allowed to ask for. None of this is
# enforced by the local runner, which has no token and no permission model, so
# the policy is only worth as much as the check that reads it.
forbid-write-all: true
require-permissions: true
contents-write-allowed:
  - release.yml
pin-external-actions: true
untrusted:
  - github.event.issue.title
  - github.event.issue.body
  - github.event.pull_request.title
  - github.event.pull_request.body
  - github.event.pull_request.head.ref
  - github.event.comment.body
  - github.head_ref
dangerous-events:
  - pull_request_target
  - workflow_run

$ python3 ../tools/harden.py .github/workflows/release.yml ../tools/policy.yml
problems: 0

$ python3 ../tools/harden.py .github/workflows/perms.yml ../tools/policy.yml
problems: 0
```

`tools/policy.yml` is a short list of decisions: no `write-all`, every workflow or job declares permissions, `contents: write` only in the release workflow, external actions pinned to commits, these payload fields are untrusted, these events are dangerous. `tools/harden.py` reads it and reports one line per problem.

Both of the good files come back with `problems: 0`, including `release.yml`, which asks for `contents: write` and is allowed to because the policy names it. A policy with an exception list that is actually used is far more durable than a rule everybody disables; the exception is one line, it is in review, and the next file that wants it has to argue for itself.

## Pinning the policy

```console runnable
$ cat ../tools/cases.txt
.github/workflows/perms.yml 0
.github/workflows/fork.yml 0
.github/workflows/pinned.yml 0
.github/workflows/safe.yml 0
extra/badperms.yml 2
extra/tagged.yml 1
extra/interp.yml 1
extra/secretif.yml 1

$ sh ../tools/contract.sh; echo "suite exit status $?"
8 of 8 as the table says
suite exit status 0

$ yq -i '.permissions = "write-all"' .github/workflows/safe.yml

$ sh ../tools/contract.sh; echo "suite exit status $?"
disagrees: .github/workflows/safe.yml wanted 0 got 1
7 of 8 as the table says
suite exit status 1

$ git checkout -- .github/workflows/safe.yml

$ sh ../tools/contract.sh
8 of 8 as the table says
```

The suite is the same shape as the last two lessons: a file, a number, a comparison. Eight of eight, exit status 0.

Then the drift. `yq -i '.permissions = "write-all"'` loosens one workflow — the edit somebody makes at the end of a long afternoon because a step failed with a permissions error and the narrow block was the obvious thing to blame. The suite names the file, says `wanted 0 got 1`, and exits 1. `git checkout` puts it back.

Run that in the pre-push hook from [[ci-fundamentals]] and this is the rare security control that costs nothing: no network, no runner, a second of parsing, and it fails before the loosened permission has ever been pushed. [[delivery]] is where the stakes arrive — the workflow that publishes is the one whose token can do the most damage — and the lesson after this one takes up what the runner *can* answer for: containers and services, where the thing you are testing is on the machine rather than in the metadata.

```task
id: harden-scope-the-jobs
title: Give two jobs exactly what each one needs
goal: |
  `~/lab/github-actions/scoping` holds the lab: a clone `work` with workflows under `.github/workflows` and `extra`, event payloads under `events`, and `../tools` holding the policy and the checker.

  Write `extra/mine.yml`, triggered by `push`, with a workflow-level `permissions` block granting read access to the repository contents and two jobs on `ubuntu-latest`. The first job declares no permissions of its own and has one step that says so. The second job needs to write a label, so it declares read access to contents and write access to pull requests, and has one step that says so.

  Check it against the policy, and run the workflow linter over it too. Then widen the workflow-level block to the value that grants every scope at once, and check it again.

  Write four files in the lab directory:

  - `clean.txt`: the checker's problem count for your file as first written;
  - `lint.txt`: the linter's exit status on it;
  - `wide.txt`: the checker's problem count after you widened the block;
  - `kind.txt`: the name of the rule that caught it, which is the first word of the problem line without its colon.
hints:
  - 'A job with no permissions block of its own is covered by the workflow-level one, which is the shape the policy asks for.'
  - 'The checker takes the workflow and then the policy file, in that order.'
  - 'Redirect the checker to a file so you can read both its problem line and its count without running it twice.'
  - 'The widening value is a single word, and a yq assignment can replace the whole block with it.'
checks:
  - name: A narrow default and one widened job is policy-clean
    run: 'cd /home/learner/lab/github-actions/scoping && cat clean.txt'
    expect: "0"
  - name: And the linter has nothing to say either way
    run: 'cd /home/learner/lab/github-actions/scoping && cat lint.txt'
    expect: "0"
  - name: Granting every scope at once is one problem
    run: 'cd /home/learner/lab/github-actions/scoping && cat wide.txt'
    expect: "1"
  - name: Reported by the rule that forbids it
    run: 'cd /home/learner/lab/github-actions/scoping && cat kind.txt'
    expect: "write-all"
setup: |
  HARDEN_DIR=/home/learner/lab/github-actions/scoping
  @include shared/harden-start.sh
solution: |
  D=/home/learner/lab/github-actions/scoping
  cd $D/work
  cat > extra/mine.yml <<'YEOF'
  name: mine
  on: push
  permissions:
    contents: read
  jobs:
    read:
      runs-on: ubuntu-latest
      steps:
        - run: echo "this job inherits the workflow permissions"
    label:
      runs-on: ubuntu-latest
      permissions:
        contents: read
        pull-requests: write
      steps:
        - run: echo "this job needs to write a label"
  YEOF
  python3 ../tools/harden.py extra/mine.yml ../tools/policy.yml | sed -n 's/^problems: //p' > $D/clean.txt
  actionlint extra/mine.yml > $D/lint.log 2>&1
  echo $? > $D/lint.txt
  yq -i '.permissions = "write-all"' extra/mine.yml
  python3 ../tools/harden.py extra/mine.yml ../tools/policy.yml > $D/wide.log 2>&1
  sed -n 's/^problems: //p' $D/wide.log > $D/wide.txt
  sed -n 's/^\([a-z-]*\):.*/\1/p' $D/wide.log | head -1 > $D/kind.txt
```
```task
id: harden-replay-the-fork
title: Prove the fork path takes the other branch
goal: |
  `~/lab/github-actions/replaying` holds the same lab, including two pull request payloads under `events`: one from a fork and one from a branch of the repository itself, and two secret files one directory above the clone, one with a deployment key and one without.

  Write `extra/guard.yml`, triggered by `pull_request`, with read access to contents, the deployment key lifted into a workflow-level `env`, and one job whose step prints `deploying` only when the key is not empty and the head repository is not a fork, and prints `tests only` otherwise. Read the fork flag through the environment rather than straight into the script.

  Replay it three times: the fork payload with the deployment key available, the repository payload with the key available, and the repository payload without it. Then check the file against the policy.

  Write four files in the lab directory:

  - `forkrun.txt`: what the job printed for the fork payload;
  - `localrun.txt`: what it printed for the repository payload with the key;
  - `nosecret.txt`: what it printed for the repository payload without it;
  - `problems.txt`: the checker's problem count for your file.
hints:
  - 'The runner needs the event name, the workflow, the payload and the secret file, each with its own flag.'
  - 'A shell test of two conditions is the readable way to write the guard, and the fork flag arrives as the word true or the word false.'
  - 'Put the fork flag in an env entry on the job, which keeps it out of the script text and keeps the policy check quiet.'
  - 'Extract the verdict by taking what follows the bar on the runner output lines.'
checks:
  - name: A fork gets the test path even when the key exists
    run: 'cd /home/learner/lab/github-actions/replaying && cat forkrun.txt'
    expect: "tests only"
  - name: A branch of the repository with the key deploys
    run: 'cd /home/learner/lab/github-actions/replaying && cat localrun.txt'
    expect: "deploying"
  - name: And without the key it does not
    run: 'cd /home/learner/lab/github-actions/replaying && cat nosecret.txt'
    expect: "tests only"
  - name: The workflow is policy-clean
    run: 'cd /home/learner/lab/github-actions/replaying && cat problems.txt'
    expect: "0"
setup: |
  HARDEN_DIR=/home/learner/lab/github-actions/replaying
  @include shared/harden-start.sh
solution: |
  D=/home/learner/lab/github-actions/replaying
  cd $D/work
  cat > extra/guard.yml <<'YEOF'
  name: guard
  on: pull_request
  permissions:
    contents: read
  env:
    DEPLOY_KEY: ${{ secrets.DEPLOY_KEY }}
  jobs:
    check:
      runs-on: ubuntu-latest
      env:
        ISFORK: ${{ github.event.pull_request.head.repo.fork }}
      steps:
        - run: |
            if [ -n "$DEPLOY_KEY" ] && [ "$ISFORK" != "true" ]; then
              echo "deploying"
            else
              echo "tests only"
            fi
  YEOF
  say() { grep -E '^\[[^]]+\] +\| ' "$1" | sed -n "s/.*| //p"; }
  act pull_request -W extra/guard.yml --eventpath events/forkpr.json --secret-file ../withdeploy.env > $D/a.log 2>&1
  say $D/a.log > $D/forkrun.txt
  act pull_request -W extra/guard.yml --eventpath events/localpr.json --secret-file ../withdeploy.env > $D/b.log 2>&1
  say $D/b.log > $D/localrun.txt
  act pull_request -W extra/guard.yml --eventpath events/localpr.json --secret-file ../nodeploy.env > $D/c.log 2>&1
  say $D/c.log > $D/nosecret.txt
  python3 ../tools/harden.py extra/guard.yml ../tools/policy.yml | sed -n 's/^problems: //p' > $D/problems.txt
```
```task
id: harden-quote-the-untrusted
title: Take a stranger's text out of your script
goal: |
  `~/lab/github-actions/quoting` holds the same lab. `extra/interp.yml` has two steps that print an issue title: the first writes it straight into its script, the second passes it through `env`. `events/issue.json` is an issue whose title contains the name of a shell variable.

  Replay the workflow for the `issues` event with that payload and record what the first step printed. Record the checker's problem count for the file. Then rewrite that first step so it prints the variable instead, taking the title from an `env` entry of its own, and record the problem count again and what it now prints.

  Write four files in the lab directory:

  - `expanded.txt`: what the first step printed before your fix, with the words `title is` removed;
  - `before.txt`: the checker's problem count before the fix;
  - `after.txt`: the count afterwards;
  - `literal.txt`: what the step prints after the fix, again without the words `title is`.
hints:
  - 'The event name for this workflow is not push, and the payload needs its own flag.'
  - 'Both lines of output contain the words title is, so take the first one.'
  - 'A single yq expression can set the run script and add the env entry, joined by a pipe inside the quotes.'
  - 'The script after the fix references a variable and must be quoted, so the shell receives the title as one word.'
checks:
  - name: The title was interpreted as script, not read as data
    run: 'cd /home/learner/lab/github-actions/quoting && cat expanded.txt'
    expect: "please fix /home/learner in the readme"
  - name: Which the checker calls one problem
    run: 'cd /home/learner/lab/github-actions/quoting && cat before.txt'
    expect: "1"
  - name: Passing it through the environment settles it
    run: 'cd /home/learner/lab/github-actions/quoting && cat after.txt'
    expect: "0"
  - name: And now the title arrives exactly as written
    run: 'cd /home/learner/lab/github-actions/quoting && cat literal.txt'
    expect: "please fix $HOME in the readme"
setup: |
  HARDEN_DIR=/home/learner/lab/github-actions/quoting
  @include shared/harden-start.sh
solution: |
  D=/home/learner/lab/github-actions/quoting
  cd $D/work
  act issues -W extra/interp.yml --eventpath events/issue.json > $D/before.log 2>&1
  grep -E '^\[[^]]+\] +\| ' $D/before.log | sed -n 's/.*title is //p' | head -1 > $D/expanded.txt
  python3 ../tools/harden.py extra/interp.yml ../tools/policy.yml | sed -n 's/^problems: //p' > $D/before.txt
  yq -i '.jobs.a.steps[0].run = "echo \"title is $TITLE\"" | .jobs.a.steps[0].env.TITLE = "${{ github.event.issue.title }}"' extra/interp.yml
  python3 ../tools/harden.py extra/interp.yml ../tools/policy.yml | sed -n 's/^problems: //p' > $D/after.txt
  act issues -W extra/interp.yml --eventpath events/issue.json > $D/after.log 2>&1
  grep -E '^\[[^]]+\] +\| ' $D/after.log | sed -n 's/.*title is //p' | head -1 > $D/literal.txt
```
```task
id: harden-pin-the-policy
title: Pin the last two workflows and then unpin an action
goal: |
  `~/lab/github-actions/policing` holds the same lab. `tools/cases.txt` names a workflow and the number of policy problems it should have, and `tools/contract.sh` checks every line.

  Two of the repository's workflows are not in the table: the one that publishes on a tag, and the one in `extra` that runs on the dangerous event and checks out the head of a pull request. Work out each one's problem count, add both to the end of the table — the publishing one first — and run the suite.

  Then replace the second step's pinned reference in `.github/workflows/pinned.yml` with the same action at its major tag, run the suite again to see what it says, and put the file back.

  Write four files in the lab directory:

  - `total.txt`: the total the suite reported with your two lines in and nothing else changed;
  - `status.txt`: the suite's exit status at that point;
  - `drift.txt`: the wanted and the got numbers from the disagreement, as two numbers on one line;
  - `restored.txt`: the suite's last line after you put the file back.
hints:
  - 'Run the checker on both files first; one of them is allowed what it asks for and the other is not.'
  - 'The paths in the table are relative to the clone, and the publishing workflow is under the workflows directory.'
  - 'A yq assignment can set the uses value of one step by its index, counting from zero.'
  - 'A sed substitution can pull both numbers out of the disagreement line at once.'
checks:
  - name: Ten workflows are pinned
    run: 'cd /home/learner/lab/github-actions/policing && cat total.txt'
    expect: "10"
  - name: And all ten agree
    run: 'cd /home/learner/lab/github-actions/policing && cat status.txt'
    expect: "0"
  - name: Replacing a commit with a tag is caught with both numbers
    run: 'cd /home/learner/lab/github-actions/policing && cat drift.txt'
    expect: "0 1"
  - name: Putting the pin back makes the suite green again
    run: 'cd /home/learner/lab/github-actions/policing && cat restored.txt'
    expect: "10 of 10 as the table says"
setup: |
  HARDEN_DIR=/home/learner/lab/github-actions/policing
  @include shared/harden-start.sh
solution: |
  D=/home/learner/lab/github-actions/policing
  cd $D/work
  cat >> ../tools/cases.txt <<'CEOF'
  .github/workflows/release.yml 0
  extra/target.yml 1
  CEOF
  sh ../tools/contract.sh > $D/first.txt 2>&1
  echo $? > $D/status.txt
  sed -n 's/^\([0-9]*\) of .*/\1/p' $D/first.txt > $D/total.txt
  yq -i '.jobs.a.steps[1].uses = "docker/login-action@v3"' .github/workflows/pinned.yml
  sh ../tools/contract.sh > $D/drifted.txt 2>&1
  sed -n 's/.*wanted \([0-9]*\) got \([0-9]*\)/\1 \2/p' $D/drifted.txt > $D/drift.txt
  git checkout -- .github/workflows/pinned.yml
  sh ../tools/contract.sh > $D/again.txt 2>&1
  tail -1 $D/again.txt > $D/restored.txt
```
```quiz
id: harden-permissions-replace
question: "A workflow declares `permissions: contents: read`. One job needs to post a comment, so it adds `permissions: pull-requests: write`. What can that job's token do?"
options:
  - id: a
    text: "Write pull requests and nothing else: a job-level block replaces the workflow-level one rather than adding to it"
    correct: true
  - id: b
    text: "Read contents and write pull requests, because the job block is merged over the workflow block"
  - id: c
    text: "Write pull requests and read contents, since read access to contents is always granted implicitly"
  - id: d
    text: "Whatever the repository default allows, because a job-level block only narrows the default, never the workflow block"
explanation: |
  `permissions` is replace, not merge, at every level: the repository or organisation sets a default, a workflow-level block replaces that default for all jobs, and a job-level block replaces it again for that job. A block that names one scope sets every scope it does not name to `none` — so the job in the question can comment and cannot clone, which breaks a checkout and produces a confusing authentication error rather than a permissions error. The fix is to list both scopes in the job. Two more things are worth holding on to. `permissions: {}` is legal and useful: it is a token that can do nothing, which is the right default for a job that only runs tests on code it already has. And none of this can be tested on the runner used in this lesson — it has no token at all, `github.token` resolves to the empty string, and a step that would have been refused by the real service runs happily. Permissions are a policy you lint and review, not behaviour you reproduce locally, which is why this course checks them with a tool that reads the file.
```
```quiz
id: harden-untrusted-in-script
question: "A step has a `run:` script that echoes a sentence interpolating `${{ github.event.issue.title }}` directly. Someone opens an issue whose title contains shell syntax. What has the workflow author actually built?"
options:
  - id: a
    text: "A step whose script is assembled from the title before any shell runs, so the title is source code rather than data"
    correct: true
  - id: b
    text: "A safe step: the expression is replaced with a quoted string, so the shell receives the title as one argument"
  - id: c
    text: "A step that fails on unusual titles, since the runner refuses to interpolate characters a shell would treat specially"
  - id: d
    text: "A step that is only a problem when the repository allows issues from outside collaborators"
explanation: |
  Expression substitution happens first, as text. The runner reads the step, replaces every `${{ … }}` with the value, writes the finished script to a file, and only then starts a shell on it — so whatever was in the title is, by that point, indistinguishable from something the author typed. In the lesson's demonstration the title contained the name of a variable and the step printed this machine's home directory, which proves interpretation with nothing dangerous in it; the same mechanism is what lets a hostile title run commands. The fix is one line: put the value in `env:` and have the script read the variable, quoted. Once the title is a variable's value, the shell expands the variable and stops — values are not re-expanded. Answer **d** is the most dangerous wrong answer: titles, bodies, branch names in a fork, review comments and author names are all written by whoever sent them, and most repositories accept issues and pull requests from strangers by design. `actionlint` reports this case by name and links the hardening guide, which makes it the one check in this lesson worth putting in a hook today.
```
```quiz
id: harden-fork-secrets
question: "One workflow runs on `pull_request` and both tests and deploys, guarded by whether the deployment key is empty. A contributor opens a pull request from their fork. What happens on GitHub?"
options:
  - id: a
    text: "The tests run and the deploy is skipped, because a fork's pull request gets a read-only token and no secrets"
    correct: true
  - id: b
    text: "The whole workflow is skipped until a maintainer approves it, and then it runs with full access"
  - id: c
    text: "Everything runs normally: secrets belong to the repository, and the workflow file came from the repository"
  - id: d
    text: "The deploy runs but fails at the authentication step, since the secret is passed as an empty string only when it is not configured"
explanation: |
  A `pull_request` event from a fork runs in the fork's context: the token is read-only and secrets are not passed, so a guard on an empty key takes the other branch. That second mode exists in every combined test-and-deploy workflow and is almost never exercised before an outside contributor arrives, which is why replaying the fork payload against a secret file that deliberately omits the key is worth doing — the question you are answering is whether the fork path works, fails loudly, or silently reports success having deployed nothing. Answer **b** describes a real feature and the wrong one: first-time contributors may need approval before workflows run at all, but approval does not grant a fork's pull request the repository's secrets. Answer **d** confuses two things that look alike: a secret that is not configured and a secret that is not passed both arrive as the empty string, and neither reaches the deploy step if the guard is written properly. The shape to remember is that the guard belongs in a script reading an environment variable, because the `secrets` context cannot be used in an `if` — conditions are evaluated while the run is planned, before any secret has been delivered to a runner.
```
```quiz
id: harden-pull-request-target
question: "A workflow runs on `pull_request_target` and its first step checks out `github.event.pull_request.head.sha`. Why is that combination the one reviewers refuse?"
options:
  - id: a
    text: "The job holds the base repository's token and secrets, and the checkout puts the contributor's code in it"
    correct: true
  - id: b
    text: "`pull_request_target` cannot check out anything, so the step fails and the workflow is simply broken"
  - id: c
    text: "The head commit may have moved by the time the job runs, so the build is not reproducible"
  - id: d
    text: "It is only a problem if the workflow also has `permissions: write-all`, which is the real defect"
explanation: |
  `pull_request_target` exists so that a workflow can act on a fork's pull request — label it, comment on it, assign a reviewer — and to do that it runs in the **base** repository's context: the workflow file comes from the base branch, the token is the repository's own, and secrets are available. By default it checks out the base, which is safe. Adding a checkout of the head sha combines the two halves that must never meet: a stranger's code, running with your credentials. From there, anything that executes code from the tree — a build, a test, a dependency manifest's lifecycle script — is an avenue, which is why this pattern has a name of its own in the write-ups and a long list of real incidents behind it. Answer **d** gets the direction wrong: narrowing the permissions reduces the damage but the token still exists, and the secrets still do. The two safe shapes are to not check out the head, which covers the labelling case, or to split the work in two — a `pull_request` workflow builds and tests with no secrets and uploads what it produced, and a separate `workflow_run` workflow consumes that artefact afterwards, treating everything in it as data. No linter in this lesson objects to the dangerous pair, because every line of it is valid; a policy check that knows which events are dangerous is what catches it.
```
