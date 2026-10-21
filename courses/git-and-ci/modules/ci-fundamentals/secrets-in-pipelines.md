---
id: secrets-in-pipelines
title: "Secrets in pipelines"
summary: "A pipeline needs values it is not allowed to print, and a runner's answer is masking: every secret it was given is replaced with three asterisks everywhere it appears in the log. This lesson watches that work — through the environment, inside an echoed command, through a shell trace, for a value computed mid-job — and then watches it not work, because masking is text substitution over a log and a pipeline has more exits than its log. The quietest failure is not a leak at all: a secret nobody provided is the empty string, and the job carries on."
minutes: 110
objectives:
  - "Supply secrets to a local run from a file and from the command line, and say why the file belongs outside the repository or inside `.gitignore`"
  - "Read a secret in a step through `env:` rather than by interpolating it into the script, and explain what the difference costs"
  - "Account for what masking covers: step output, echoed commands, shell traces, and values registered mid-job with a workflow command"
  - "Account for what it does not: lengths, substrings of unrelated output, files, artifacts, and anything downstream of the log"
  - "Detect a secret that was never provided, and turn that silent empty value into a failing step"
  - "Distinguish a secret from a variable, and know that no linter can tell you which one a string is"
sources:
  - title: "Using secrets in GitHub Actions"
    url: https://docs.github.com/en/actions/security-guides/using-secrets-in-github-actions
  - title: "Workflow commands: masking a value in a log"
    url: https://docs.github.com/en/actions/using-workflows/workflow-commands-for-github-actions
  - title: "act user guide"
    url: https://nektosact.com/
resources:
  - title: "Security hardening for GitHub Actions"
    url: https://docs.github.com/en/actions/security-guides/security-hardening-for-github-actions
    kind: docs
    note: "The hardening rules this lesson demonstrates one at a time, including structured secrets and log exposure."
  - title: "Variables, and how they differ from secrets"
    url: https://docs.github.com/en/actions/learn-github-actions/variables
    kind: docs
    note: "The other half of the pair: configuration that is not masked and is not meant to be."
  - title: "act: usage and flags"
    url: https://nektosact.com/usage/index.html
    kind: tool
    note: "`--secret`, `--secret-file`, `--var-file` and the flag act labels NOT RECOMMENDED."
---

## Where a secret comes from

```console runnable
$ ls -A ..
artifacts
secrets.env
vars.env
work

$ cat ../secrets.env
LAB_TOKEN=labtoken
LAB_PASS=labpass

$ sed -n "/byenv:/,/value /p" .github/workflows/keys.yml
  byenv:
    runs-on: ubuntu-latest
    steps:
      - env:
          TOKEN: ${{ secrets.LAB_TOKEN }}
        run: 'echo "length ${#TOKEN}"; echo "value $TOKEN"'

$ act push --job byenv --secret-file ../secrets.env 2>/dev/null | grep -E "\| |Job "
[keys/byenv]   | length 8
[keys/byenv]   | value ***
[keys/byenv] 🏁  Job succeeded
```

A run cannot invent a secret, and a workflow does not contain one. Something outside has to supply it: on GitHub that is the repository's or the organisation's secret store, and locally it is a file of `name=value` lines handed over with `--secret-file`.

Two details about that file before anything else. It lives **outside the clone** here — in the lab directory, next to it — because a file of credentials inside a working tree is one `git add -A` away from being in history forever, and history is the one place you cannot quietly delete something from — the storage side of that problem is [[configuration-and-credentials]]'s subject. The values in it are `labtoken` and `labpass`, which are not credentials at all; a lab that teaches you to handle secrets with a real one has taught you the wrong habit.

The job reads the secret the way a job should: an `env:` block binds `secrets.LAB_TOKEN` to a name, and the script uses that name. The output is `length 8` and `value ***`. Eight characters arrived, and the runner refuses to tell the log which eight.

## The file act looks for anyway

```console runnable
$ cp ../secrets.env .secrets

$ git status --short

$ git check-ignore -v .secrets
.gitignore:2:.secrets	.secrets

$ act push --job byenv 2>/dev/null | grep -E "\| |Job "
[keys/byenv]   | length 8
[keys/byenv]   | value ***
[keys/byenv] 🏁  Job succeeded

$ rm .secrets

$ act push --job byenv 2>/dev/null | grep -E "\| |Job "
[keys/byenv]   | length 0
[keys/byenv]   | value
[keys/byenv] 🏁  Job succeeded
```

`--secret-file` has a default, and the default is `.secrets` in the directory you run from. Copy the file there and the flag becomes unnecessary — the second run takes the same secrets with no options at all.

Which makes the next two commands the important ones. `git status --short` prints **nothing**, even though a file of secrets was just created inside the repository, and `git check-ignore -v` says why: line 2 of `.gitignore` is `.secrets`. That entry is not a convenience, it is the whole safety of the arrangement, and it is worth checking with `check-ignore` rather than trusting, because the rule that ignores a path is not always the rule you think it is — [[everyday-git]] is where that argument lives.

Then delete the file and run again. `length 0`, and an empty value — and the job still succeeds. Nothing anywhere said "you forgot the secrets file". Hold on to that; the last third of this lesson is about it.

## What masking covers

```console runnable
$ act push --job inline --secret-file ../secrets.env 2>/dev/null | grep -E "Run Main|\| |Job "
[keys/inline] ⭐ Run Main echo "value ***"
[keys/inline]   | value ***
[keys/inline] 🏁  Job succeeded

$ act push --job traced --secret-file ../secrets.env 2>/dev/null | grep -E "\| |Job "
[keys/traced]   | + printf '%s\n' ***
[keys/traced]   | + set +x
[keys/traced] 🏁  Job succeeded
```

Masking is not a property of the `env:` block. It is applied to the log, and it applies everywhere.

The `inline` job interpolates the secret straight into its script: `echo "value ${{ secrets.LAB_TOKEN }}"`. Look at what act echoes as the step's name — `echo "value ***"`. The command act is about to run contains the real value, and the line printed about that command does not. Then the output is masked too.

The `traced` job turns on `set -x`, which makes the shell print every command it runs with its arguments expanded — the classic way a secret ends up in a log by accident. `+ printf '%s\n' ***`. The trace goes through the same filter as everything else, because the filter sits between the step's output and the log, not inside the shell.

So interpolating a secret into a script is not immediately a disclosure. It is still the wrong habit, for two reasons that have nothing to do with the log. The value becomes part of the command text, so a value containing a quote, a semicolon or a backtick changes what the shell parses rather than what it receives — the same substitution problem that makes untrusted workflow input dangerous, which [[github-actions]] takes up as a security matter. And a value in the command text is visible to anything that can see the process list or the step script on disk, neither of which the mask reaches. Bind it to `env:` and use `"$VAR"`; the quoting then belongs to you and the value never becomes code.

## And what it is doing

```console runnable
$ act push --job substring --secret-file ../secrets.env 2>/dev/null | grep "| "
[keys/substring]   | the report is at /srv/***/report.txt
[keys/substring]   | the build is ***2
```

Here is the mask being exactly as clever as it is: `labpass` is a secret, so `/srv/labpass/report.txt` prints as `/srv/***/report.txt`, and `labpass2` prints as `***2`.

Neither of those lines was trying to print a secret. Masking is **text substitution over the log stream**: every registered value is searched for as a substring and replaced. That has three consequences worth holding together.

Unrelated output gets mangled, which is why a short or dictionary-word secret makes logs unreadable and arguments unresolvable. Something that merely *contains* a secret is caught, which is occasionally a help. And a value that has been changed on the way out — split, encoded, reversed, sliced into pieces — is no longer the string the runner is searching for, so it is printed. Masking is a seatbelt against accidents, not a control against intent, and the published hardening guidance says so in as many words: do not rely on it, and do not put structured data in a secret, because the runner can only mask the exact strings it was handed.

## When the mask is switched off

```console runnable
$ act push --job inline --secret-file ../secrets.env --insecure-secrets 2>/dev/null | grep -E "Run Main|\| |Job "
[keys/inline] ⭐ Run Main echo "value labtoken"
[keys/inline]   | value labtoken
[keys/inline] 🏁  Job succeeded
```

act has a flag for printing secrets in the clear, and act's own help calls it `NOT RECOMMENDED!`. With it, the same job shows the echoed command as `echo "value labtoken"` and the output as `value labtoken`.

It exists because masking hides your mistakes along with your secrets: when a value is wrong — the trailing newline a copy-and-paste added, the key from the other environment — `***` tells you nothing, and the only way to see what the job actually received is to ask for it. That is a legitimate thing to need and a dangerous thing to leave on. Use it in a terminal you can see, with a value that is not real, on a run whose log goes nowhere. The habit worth building is that a log is a published document the moment it leaves your machine.

## A value nobody declared

```console runnable
$ act push --job computed --secret-file ../secrets.env 2>/dev/null | grep -E "\| |Job "
[keys/computed]   | before the mask: northwind
[keys/computed]   | after the mask: ***
[keys/computed] 🏁  Job succeeded
```

Not everything secret arrives as a secret. A job that asks a service for a short-lived token, derives a password, or reads a value out of a file it just fetched is holding something that ought to be masked and that the runner has never heard of.

`::add-mask::` is how you tell it. The step prints `before the mask: northwind`, registers the value, and prints the same variable again as `after the mask: ***`. Both lines are true and the order is the lesson: masking applies from the moment of registration onwards, and anything already printed stays printed. So the mask goes immediately after the value exists and before anything that might show it — including the command that produced it, if that command echoes.

## A secret that was never provided

```console runnable
$ act push --job missing --secret-file ../secrets.env 2>/dev/null | grep -E "\| |Job "
[keys/missing]   | length 0
[keys/missing]   | value []
[keys/missing] 🏁  Job succeeded

$ sed -n "/guard:/,/would use/p" .github/workflows/keys.yml
  guard:
    runs-on: ubuntu-latest
    steps:
      - env:
          TOKEN: ${{ secrets.NOT_SET }}
        run: |
          if [ -z "$TOKEN" ]; then
            echo "NOT_SET is empty: this run was not given it"
            exit 1
          fi
          echo "would use it now"

$ act push --job guard --secret-file ../secrets.env 2>/dev/null | grep -E "\| |Failure|Job "
[keys/guard]   | NOT_SET is empty: this run was not given it
[keys/guard]   ❌  Failure - Main if [ -z "$TOKEN" ]; then
[keys/guard] 🏁  Job failed

$ act push --job guard --secret-file ../secrets.env > /dev/null 2>&1; echo "act exited $?"
act exited 1
```

The `missing` job asks for `secrets.NOT_SET`, which the run was not given. The value is the empty string, the step runs, and the **job succeeds**.

That is the quiet failure mode of every pipeline that uses secrets, and it is much more common than a leak. An expression for a secret that does not exist is not an error; it is empty. So the deploy step runs with an empty token and gets a `401` that reads like the service is down, or the signing step signs with nothing, or the upload goes to the default endpoint instead of yours. The run is green or red for the wrong reason, and the real cause — a name typed `LAB_TOKEN` in one place and `LAB-TOKEN` in another, a secret that exists in one environment and not the other, a forgotten `--secret-file` — is three logs away.

The `guard` job is the entire remedy, and it is four lines: if the value is empty, say which name is empty and exit non-zero. The step fails with `NOT_SET is empty: this run was not given it`, act marks the job failed, and act's own exit status is 1. Put that check in front of anything that uses a secret, and name the secret in the message. A pipeline that cannot run should say so in its first ten seconds, in words that name the missing thing.

## A variable is not a secret

```console runnable
$ cat ../vars.env
LAB_REGION=north

$ act push --job byvar --secret-file ../secrets.env --var-file ../vars.env 2>/dev/null | grep -E "Run Main|\| |Job "
[keys/byvar] ⭐ Run Main echo "region is north"
[keys/byvar]   | region is north
[keys/byvar] 🏁  Job succeeded
```

The other file holds `LAB_REGION=north`, and act takes it with `--var-file`. The job prints `region is north`, and the echoed command shows `echo "region is north"`. No asterisks anywhere, and that is correct.

The two contexts exist to be different. `secrets.*` is for values whose disclosure is the problem; `vars.*` is for configuration whose disclosure is not — a region, a bucket name, a feature flag, a version. Putting configuration in the secret store is a common and expensive habit: it masks your region out of every log you will ever need to read, as the substring section showed, and it tells the next person that this value is dangerous when it is not. Putting a credential in the variable store is the same mistake with the consequences reversed. The question is never "is this important?" — it is "what happens if this appears in a log that is public?"

## The leak the mask cannot see

```console runnable
$ act push --job leak --secret-file ../secrets.env --artifact-server-path ../artifacts 2>/dev/null | grep "^\[keys" | grep -E "\| |Job "
[keys/leak]   | wrote 17 bytes, and the log says nothing
[keys/leak]   | uploaded conf/app.conf
[keys/leak] 🏁  Job succeeded

$ find ../artifacts -type f
../artifacts/1/conf/app.conf

$ cat ../artifacts/1/conf/app.conf
token = labtoken
```

The `leak` job does what thousands of real pipelines do: it writes a configuration file containing the token, which is the normal way to hand a credential to a program. Its log says `wrote 17 bytes, and the log says nothing`, and that is accurate — there is no secret in the log at all. Then a second step uploads the file as an artifact, using the three requests from the last lesson.

And here is the artifact, on disk, outside any job: `token = labtoken`.

Masking covers the log. It does not cover the filesystem, and it does not cover anything the job deliberately sends somewhere else. An artifact is the clearest case because it is designed to outlive the run and to be downloadable by anyone who can see the run — on GitHub that can be the whole internet for a public repository, for as long as the retention period lasts. The same hole exists in a cache entry, a test report, a coverage upload, a core dump, a `docker build` that bakes the file into a layer, and a build log the job writes as a file and then uploads.

So the rule has two halves, and the second is the one people forget. Do not print a secret — the runner helps with that. Do not let a secret into anything the job keeps or sends — the runner cannot help with that at all. Write credentials to a path outside the workspace, or to a file you delete in the same step, and when you upload something, know what is in it.

## What the tools refuse

```console runnable
$ actionlint .github/workflows/keys.yml; echo "actionlint exited $?"
actionlint exited 0

$ grep -n "secrets\." .github/workflows/keys.yml
9:          TOKEN: ${{ secrets.LAB_TOKEN }}
15:      - run: 'echo "value ${{ secrets.LAB_TOKEN }}"'
21:          TOKEN: ${{ secrets.LAB_TOKEN }}
47:          TOKEN: ${{ secrets.NOT_SET }}
54:          TOKEN: ${{ secrets.NOT_SET }}
71:          TOKEN: ${{ secrets.LAB_TOKEN }}
```

`actionlint` reads this workflow, which interpolates a secret into a shell command in one job, writes a secret into an uploaded file in another, and depends on a secret nobody checks in a third. It exits **0** and says nothing.

That is not a defect. A linter sees `${{ secrets.LAB_TOKEN }}` as a well-formed expression naming a context it knows about, used in a place where expressions are allowed. Nothing in the text says whether the resulting string is a credential, where it ends up, or who can read it afterwards. `grep -n "secrets\."` finds all six uses in a second, and that is the real tool: a list of every place a secret enters a workflow, read by someone asking what happens to the value after it arrives.

Tooling does exist for the parts that are mechanical — pinning actions to commits, narrowing a job's token permissions, rejecting untrusted interpolation — and the next module's securing-workflows lesson is where those belong. None of it answers this lesson's question, which is where a value goes after a step receives it.

## What the options say

```console runnable
$ act --help | grep -E "^  -s, --secret |--secret-file|--insecure-secrets|--var |--var-file"
      --insecure-secrets                                  NOT RECOMMENDED! Doesn't hide secrets while printing logs.
  -s, --secret stringArray                                secret to make available to actions with optional value (e.g. -s mysecret=foo or -s mysecret)
      --secret-file string                                file with list of secrets to read from (e.g. --secret-file .secrets) (default ".secrets")
      --var stringArray                                   variable to make available to actions with optional value (e.g. --var myvar=foo or --var myvar)
      --var-file string                                   file with list of vars to read from (e.g. --var-file .vars) (default ".vars")
```

Five options, and between them the local shape of the whole subject.

`-s, --secret` takes `name=value`, or just `name` — in which case act reads the value from its own environment, which is how a secret gets into a run without being written down anywhere.

`--secret-file` is the list, defaulting to `.secrets`, which is the file that has to be ignored.

`--var` and `--var-file` are the same two shapes for the other context, defaulting to `.vars`, and nothing from them is masked.

`--insecure-secrets` is the one act shouts about.

On a hosted runner the supply side looks completely different — a store with access rules, environments with approvals, short-lived tokens minted per run — and none of it changes what this lesson showed, because all of that only governs how a value reaches the step. Once it is in the step, it is a string in a shell, and what happens to it is written in your workflow. The next lesson goes after the other thing a run needs in order to be trustworthy: not the secrets it was given, but the certainty that it is the same run you had before, down to the commit and the event that triggered it.

```task
id: keys-masked-and-not
title: Watch a secret be masked, then ask for it in the clear
goal: |
  `~/lab/ci-fundamentals/masked` holds the lab: `work`, a clone whose workflow has a `byenv` job that reports a secret's length and prints it, and an `inline` job that interpolates the same secret into its command. The secrets live in `secrets.env`, beside the clone.

  Run `byenv` with those secrets, then run `inline` twice — once as it is, and once with the option act labels `NOT RECOMMENDED!`. Write four files in the lab directory, not in the clone:

  - `length.txt`: the length the first job reported, as digits only;
  - `value.txt`: what it printed after the word `value`;
  - `echoed.txt`: the whole command act echoed as the step's name in the plain run of `inline`;
  - `clear.txt`: what that same echoed line said in the other run.
hints:
  - 'One option supplies the file of secrets; another, which act shouts about in its help, stops it hiding them.'
  - 'Keep each run in its own log file.'
  - 'act prints a step''s name on a line containing `Run Main`, and `sed "s/.*Run Main //"` leaves only the command.'
  - '`sed "s/.*value //"` leaves what followed the word.'
checks:
  - name: The length arrived
    run: 'cd /home/learner/lab/ci-fundamentals/masked && cat length.txt'
    expect: "8"
  - name: But not the value
    run: 'cd /home/learner/lab/ci-fundamentals/masked && cat value.txt'
    expect: "***"
  - name: Even the command is masked
    run: 'cd /home/learner/lab/ci-fundamentals/masked && cat echoed.txt'
    expect: 'echo "value ***"'
  - name: Unless you ask for it
    run: 'cd /home/learner/lab/ci-fundamentals/masked && cat clear.txt'
    expect: 'echo "value labtoken"'
setup: |
  KEYS_DIR=/home/learner/lab/ci-fundamentals/masked
  @include shared/keys-start.sh
solution: |
  M=/home/learner/lab/ci-fundamentals/masked
  cd $M/work
  act push --job byenv --secret-file ../secrets.env 2>/dev/null > $M/byenv.log
  act push --job inline --secret-file ../secrets.env 2>/dev/null > $M/inline.log
  act push --job inline --secret-file ../secrets.env --insecure-secrets 2>/dev/null > $M/clear.log
  grep "| length" $M/byenv.log | sed "s/[^0-9]//g" > $M/length.txt
  grep "| value " $M/byenv.log | sed "s/.*value //" > $M/value.txt
  grep "Run Main" $M/inline.log | sed "s/.*Run Main //" > $M/echoed.txt
  grep "Run Main" $M/clear.log | sed "s/.*Run Main //" > $M/clear.txt
```

```task
id: keys-the-empty-one
title: Catch a secret that was never provided
goal: |
  `~/lab/ci-fundamentals/empty` holds the same lab. Its `missing` job uses a secret the run is not given, and its `guard` job checks for the same secret before using it.

  Run both, with the secrets file supplied, and record what each one did. Write four files in the lab directory:

  - `length.txt`: the length the `missing` job reported for the value it did not get;
  - `verdict.txt`: the one-word verdict act gave that job;
  - `said.txt`: the line the `guard` job printed, with act's prefix removed;
  - `status.txt`: act's own exit status for the `guard` run.
hints:
  - 'An expression for a secret that does not exist is not an error, so expect one of these jobs to pass.'
  - 'act ends a job with a line holding a flag and one of two words.'
  - '`echo $?` on the line straight after a command saves its exit status.'
  - 'A step''s output carries act''s bar prefix and the script that produced it does not, so match the bar; `sed "s/.*| //"` then removes it.'
checks:
  - name: An absent secret is an empty string
    run: 'cd /home/learner/lab/ci-fundamentals/empty && cat length.txt'
    expect: "0"
  - name: And the job is happy with that
    run: 'cd /home/learner/lab/ci-fundamentals/empty && cat verdict.txt'
    expect: "succeeded"
  - name: Unless something checks
    run: 'cd /home/learner/lab/ci-fundamentals/empty && cat said.txt'
    expect: "NOT_SET is empty: this run was not given it"
  - name: In which case the run fails
    run: 'cd /home/learner/lab/ci-fundamentals/empty && cat status.txt'
    expect: "1"
setup: |
  KEYS_DIR=/home/learner/lab/ci-fundamentals/empty
  @include shared/keys-start.sh
solution: |
  E=/home/learner/lab/ci-fundamentals/empty
  cd $E/work
  act push --job missing --secret-file ../secrets.env 2>/dev/null > $E/missing.log
  act push --job guard --secret-file ../secrets.env > $E/guard.log 2>&1
  echo $? > $E/status.txt
  grep "| length" $E/missing.log | sed "s/[^0-9]//g" > $E/length.txt
  grep -o "Job succeeded\|Job failed" $E/missing.log | head -1 | cut -d" " -f2 > $E/verdict.txt
  grep "| NOT_SET is empty" $E/guard.log | sed "s/.*| //" > $E/said.txt
```

```task
id: keys-what-the-mask-misses
title: Find the secret the mask did not cover
goal: |
  `~/lab/ci-fundamentals/escaped` holds the same lab. Its `leak` job writes the token into a configuration file and uploads that file as an artifact, and its `substring` job prints two lines that contain no secret of their own.

  Run the `leak` job with the secrets file and with the lab's `artifacts` directory as the artifact store, then run the `substring` job. Write four files in the lab directory:

  - `logged.txt`: the number of lines in the leak run's log that contain the token in the clear;
  - `onfile.txt`: the contents of the uploaded file, taken from the artifact store;
  - `mangled.txt`: the two lines the `substring` job printed, with act's prefix removed, one per line;
  - `why.txt`: the value that explains those two lines, taken from the secrets file.
hints:
  - 'A plain `grep -c` of the log answers the first one, and the answer is allowed to be zero.'
  - 'The artifact store keeps a file under the run id, then the artifact''s name.'
  - 'Both printed lines carry act''s bar prefix, and `sed "s/.*|  *//"` removes it along with the spaces after it.'
  - 'Two secrets are supplied; only one of them appears inside those two lines.'
checks:
  - name: The log gave nothing away
    run: 'cd /home/learner/lab/ci-fundamentals/escaped && cat logged.txt'
    expect: "0"
  - name: The artifact gave everything away
    run: 'cd /home/learner/lab/ci-fundamentals/escaped && cat onfile.txt'
    expect: "token = labtoken"
  - name: And an innocent line was rewritten
    run: 'cd /home/learner/lab/ci-fundamentals/escaped && paste -sd, mangled.txt'
    expect: "the report is at /srv/***/report.txt,the build is ***2"
  - name: Because masking looks for this string
    run: 'cd /home/learner/lab/ci-fundamentals/escaped && cat why.txt'
    expect: "labpass"
setup: |
  KEYS_DIR=/home/learner/lab/ci-fundamentals/escaped
  @include shared/keys-start.sh
solution: |
  X=/home/learner/lab/ci-fundamentals/escaped
  cd $X/work
  act push --job leak --secret-file ../secrets.env --artifact-server-path $X/artifacts 2>/dev/null > $X/leak.log
  act push --job substring --secret-file ../secrets.env 2>/dev/null > $X/sub.log
  grep -c "labtoken" $X/leak.log > $X/logged.txt || true
  cat $X/artifacts/1/conf/app.conf > $X/onfile.txt
  grep "| the " $X/sub.log | sed "s/.*|  *//" > $X/mangled.txt
  grep "^LAB_PASS=" $X/secrets.env | cut -d= -f2 > $X/why.txt
```

```task
id: keys-secret-or-variable
title: Tell a secret and a variable apart from the log
goal: |
  `~/lab/ci-fundamentals/sorted` holds the same lab. Beside the clone are `secrets.env` and `vars.env`; the `byenv` job reads a secret, and the `byvar` job reads a variable.

  Run each job with both files supplied, and also run the `computed` job, which registers a value with the runner halfway through. Write four files in the lab directory:

  - `secret.txt`: what the secret's value printed as;
  - `variable.txt`: what the variable's value printed as;
  - `before.txt`: what the computed value printed as before it was registered;
  - `after.txt`: what the same variable printed as afterwards.
hints:
  - 'Two options take the two files; neither defaults to the names used here.'
  - 'The variable job prints a sentence beginning with the word region.'
  - 'The computed job prints two lines that differ only in one word and the value.'
  - '`sed "s/.*: //"` keeps what followed a colon and a space.'
checks:
  - name: A secret is hidden
    run: 'cd /home/learner/lab/ci-fundamentals/sorted && cat secret.txt'
    expect: "***"
  - name: A variable is not
    run: 'cd /home/learner/lab/ci-fundamentals/sorted && cat variable.txt'
    expect: "north"
  - name: A value the runner does not know is printed
    run: 'cd /home/learner/lab/ci-fundamentals/sorted && cat before.txt'
    expect: "northwind"
  - name: And one it has been told about is not
    run: 'cd /home/learner/lab/ci-fundamentals/sorted && cat after.txt'
    expect: "***"
setup: |
  KEYS_DIR=/home/learner/lab/ci-fundamentals/sorted
  @include shared/keys-start.sh
solution: |
  R=/home/learner/lab/ci-fundamentals/sorted
  cd $R/work
  act push --job byenv --secret-file ../secrets.env --var-file ../vars.env 2>/dev/null > $R/one.log
  act push --job byvar --secret-file ../secrets.env --var-file ../vars.env 2>/dev/null > $R/two.log
  act push --job computed --secret-file ../secrets.env --var-file ../vars.env 2>/dev/null > $R/three.log
  grep "| value " $R/one.log | sed "s/.*value //" > $R/secret.txt
  grep "| region is " $R/two.log | sed "s/.*region is //" > $R/variable.txt
  grep "| before the mask: " $R/three.log | sed "s/.*: //" > $R/before.txt
  grep "| after the mask: " $R/three.log | sed "s/.*: //" > $R/after.txt
```

```quiz
id: keys-masking-is-substitution
question: "A pipeline's logs have started printing file paths as `/srv/***/report.txt`, and a version string as `***2`. Nothing in those lines was meant to be secret. What is happening?"
options:
  - id: a
    text: "A secret's value is a substring of that output, and masking replaces every occurrence of a registered value anywhere in the log"
    correct: true
  - id: b
    text: "The runner is masking paths it considers sensitive, which it decides from the directory's permissions"
  - id: c
    text: "A step registered the wrong value with a masking command, which can be undone by registering the correct one"
  - id: d
    text: "The log viewer is redacting on display only, and the raw log still holds the original text"
explanation: |
  Masking is text substitution over the log stream: the runner searches every line for each value it was given and replaces it, with no idea whether that occurrence was a credential or a coincidence. A short secret, or one that is a dictionary word or a common path component, therefore rewrites unrelated output and makes logs unreadable and arguments unresolvable — a good reason to prefer long random values even when a short one would authenticate fine. The same mechanism explains the limit in the other direction: a value transformed on its way out, split in half, encoded or sliced, is no longer the string being searched for and is printed in full. Masking is a seatbelt against accidents, not a control against intent, and the published hardening guidance says exactly that.
```

```quiz
id: keys-absent-is-empty
question: "A deploy job uses `${{ secrets.DEPLOY_TOKEN }}`, the secret is not configured for this run, and the job's log shows no error about it. What does the step receive, and what should the workflow do about it?"
options:
  - id: a
    text: "The empty string, and a step should check for it by name and fail loudly before anything tries to use it"
    correct: true
  - id: b
    text: "The literal text of the expression, which the receiving program will reject as a malformed credential"
  - id: c
    text: "Nothing: the runner refuses to start a job that references a secret it was not given"
  - id: d
    text: "The value from the default environment, since an unset secret falls back to the repository's settings"
explanation: |
  An expression naming a secret that does not exist evaluates to the empty string, and that is not an error — the step runs, the variable is empty, and the job is free to succeed. This is far more common than a leak and much harder to read, because the symptom appears somewhere else: an authentication failure that looks like an outage, a signature made over nothing, an upload that went to a default endpoint. The causes are mundane — a name spelled differently in two places, a secret that exists in one environment and not another, a local run with no secrets file. The remedy is four lines at the top of the job: if the value is empty, print which name is empty and exit non-zero. A pipeline that cannot possibly succeed should say so in its first few seconds, naming the missing thing.
```

```quiz
id: keys-into-the-artifact
question: "A job writes a token into a config file, the log shows no secret anywhere, and the job then uploads that file as a build artifact. Is the secret exposed?"
options:
  - id: a
    text: "Yes: masking covers the log and nothing else, so the value is in the clear in anything the job stores or sends"
    correct: true
  - id: b
    text: "No: the runner masks artifact contents on upload using the same value list"
  - id: c
    text: "No, as long as the file is deleted at the end of the job, since the artifact is only an index of paths"
  - id: d
    text: "Only if the repository is public, because private-repository artifacts are encrypted with the run's own key"
explanation: |
  The mask sits between a step's output and the log. A file is not output: it is a filesystem, and the upload is a deliberate HTTP transfer of bytes the runner never inspects. So the artifact holds the credential verbatim, it outlives the run by the retention period, and anyone who can see the run can download it — for a public repository, that is everyone. The same hole exists in a cache entry, a test report, a coverage upload, a core dump, an image layer built from the file, and a log the job writes to disk and then uploads. Two habits close it: write credentials outside the directory that gets uploaded, or delete the file in the same step that created it, and know what is inside anything you upload. The runner helps you not print a secret; it cannot help you not ship one.
```

```quiz
id: keys-which-store
question: "A team puts its deployment region in the repository's secret store, reasoning that less exposure is always safer. What does that cost them?"
options:
  - id: a
    text: "Every log that mentions the region is rewritten with asterisks, so the logs are harder to read and the value's audience is mislabelled as dangerous"
    correct: true
  - id: b
    text: "Nothing in practice: a masked value behaves identically to an unmasked one everywhere except the log"
  - id: c
    text: "The region can no longer be used in an `if` condition, since secrets are not available to expressions"
  - id: d
    text: "The runner refuses to pass masked values to actions, so every step that needs the region has to re-derive it"
explanation: |
  The two stores exist to mark a difference, and the test is not importance but consequence: what happens if this value appears in a log that anyone can read? A region, a bucket name, a feature flag or a version number has no such consequence, and putting it among secrets buys nothing while rewriting it out of every log line that would have helped you debug — the substring behaviour of masking working exactly as designed, against you. It also misleads the next person about what is dangerous, which is how real credentials end up handled casually. The reverse mistake is the same error with the consequences inverted: a credential in the variable store is printed in full, in every log, forever.
```
