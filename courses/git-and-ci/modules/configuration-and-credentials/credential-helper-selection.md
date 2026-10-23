---
id: credential-helper-selection
title: "Selecting and testing helpers"
summary: "Every machine answers the password question differently, and the setting that decides is one string. This lesson reads that string the way Git does — as a bare word, a path or a shell command — writes a helper from scratch and watches it answer, save and delete, then settles the order Git tries its sources in and how to find out which one actually ran. The platform helpers everybody ends up using are named and placed, and so is the one transport that never asks at all."
minutes: 75
objectives:
  - "Read a credential.helper value the three ways Git can: a bare word, an absolute path or a shell command"
  - "Find the built-in helpers under git --exec-path"
  - "Write a helper that answers get, saves on store and deletes on erase"
  - "Tell a helper that declines from one that fails, and predict what Git does with each"
  - "See which helper ran, and with which operation, using GIT_TRACE"
  - "Order the sources Git tries: helpers, then GIT_ASKPASS and core.askPass, then the terminal"
  - "Give one host its own helper with credential.<url>.helper"
  - "Name the platform and cloud helpers, and say why SSH does not use any of them"
sources:
  - title: "gitcredentials(7), custom helpers"
    url: https://git-scm.com/docs/gitcredentials#_custom_helpers
  - title: "git-config(1), core.askPass"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-coreaskPass
  - title: "api-credentials, writing a helper"
    url: https://git-scm.com/docs/api-credentials
resources:
  - title: "Git Credential Manager"
    url: https://github.com/git-ecosystem/git-credential-manager
    kind: reference
    note: "The cross-platform helper that ships with Git for Windows and handles browser-based sign-in."
  - title: "git-credential-netrc"
    url: https://git-scm.com/docs/git-credential-netrc
    kind: reference
    note: "The helper that reads the old ~/.netrc format, including a GPG-encrypted one."
  - title: "git(1), GIT_TRACE"
    url: https://git-scm.com/docs/git#Documentation/git.txt-codeGITTRACEcode
    kind: reference
    note: "The variable used here, and the rest of the trace family it belongs to."
---

## One string, three meanings

`credential.helper` holds a string, and Git reads it in one of three ways.

A value with no slash in it — `store`, `cache`, `osxkeychain`, `manager` — is a **bare word**, and Git runs `git credential-<word>`. That is the same mechanism that makes any `git-foo` on your `PATH` available as `git foo`, so a helper is just a program with the right name in the right place.

A value starting with `/` is a **path**, and Git runs it directly. The name does not matter, but the path does: only an absolute one is recognised. A relative path, or one written with a `~`, is not a path as far as this rule is concerned, and gets turned into a program name instead.

A value starting with `!` is a **shell command**, and Git hands the rest to `sh -c`. Convenient for a one-liner, and the usual way a helper that needs arguments Git would otherwise split is written.

In all three cases the program gets the operation as its first argument and the request on standard input, exactly as in the first lesson of this group. What changes is only how Git finds it.

```console runnable
$ pwd
/home/learner/lab/configuration-and-credentials/selection/book

$ ls -1 ..
askpass
book
tools
vault

$ ls -1 ../tools
git-credential-offline
git-credential-vault

$ cat ../tools/git-credential-vault
#!/bin/sh
# A credential helper backed by a directory of files, one per host. Every helper has this shape:
# read the request from standard input, work out which entry it is about, and then answer it,
# save it or delete it depending on the operation in the first argument. A helper for a real
# keychain differs only in what it does with the entry; a helper that knows nothing about the
# request exits 0 without printing, which is how it declines.
set -eu
dir=/home/learner/lab/configuration-and-credentials/selection/vault
op=${1:-}
host=
user=
pass=
while IFS= read -r line; do
  case "$line" in
    host=*)     host=${line#host=} ;;
    username=*) user=${line#username=} ;;
    password=*) pass=${line#password=} ;;
  esac
done
[ -n "$host" ] || exit 0
entry="$dir/$host"
case "$op" in
  get)
    [ -f "$entry" ] || exit 0
    cat "$entry"
    ;;
  store)
    [ -n "$user" ] && [ -n "$pass" ] || exit 0
    umask 077
    printf 'username=%s\npassword=%s\n' "$user" "$pass" > "$entry"
    ;;
  erase)
    rm -f "$entry"
    ;;
esac

$ ls -1 ../vault
```

The lab folder holds `tools`, with two programs named `git-credential-vault` and `git-credential-offline` — named that way so the bare-word form can find them later — and an empty `vault` directory. Read `git-credential-vault` now: it is twenty lines, and it is a complete helper. Read the request, pick out `host`, `username` and `password`, and then answer, save or delete. A helper for a real keychain differs from it only in what it does with the entry.

## What is already there

The built-in helpers live where every other `git-` program does.

```console runnable
$ git --exec-path
/usr/lib/git-core

$ ls $(git --exec-path) | grep credential
git-credential
git-credential-cache
git-credential-cache--daemon
git-credential-store

$ ls -l $(git --exec-path)/git-credential-store
lrwxrwxrwx 1 root root 3 Mar  2  2026 /usr/lib/git-core/git-credential-store -> git

$ git credential-osxkeychain get
git: 'credential-osxkeychain' is not a git command. See 'git --help'.
```

`git --exec-path` prints the directory Git searches first for subcommands, and `git-credential-store` turns out to be a symlink to the `git` binary itself — the built-in helpers are compiled in, and the names are there so that the bare-word rule can find them. `git-credential` is the plumbing command you have been using as `git credential`; `git-credential-cache--daemon` is the process the cache helper starts.

Asking for a helper that is not installed produces the ordinary not-a-git-command message, which is worth recognising: a machine configured with `osxkeychain` by somebody's dotfiles will say exactly this on a Linux box, once per request, and then fall through to asking.

```quiz
id: select-bare-word
question: "`credential.helper` is set to `manager`. What does Git run?"
options:
  - text: "git credential-manager, found on PATH or under git --exec-path"
    correct: true
  - "A built-in manager compiled into Git"
  - "The file ./manager in the repository"
  - "sh -c manager"
explain: "A value with no slash is a bare word, and the bare-word rule turns it into a program name."
```

## A helper of your own

The straightforward way to point Git at a program you wrote is to give it the path.

```console runnable
$ git config set --local credential.helper ~/lab/configuration-and-credentials/selection/tools/git-credential-vault

$ printf "protocol=https\nhost=yard.example\nusername=day\npassword=labpass\n\n" | git credential approve

$ ls -l ../vault
total 4
-rw------- 1 learner learner 30 Oct 20 10:01 yard.example

$ cat ../vault/yard.example
username=day
password=labpass

$ printf "protocol=https\nhost=yard.example\n\n" | GIT_TERMINAL_PROMPT=0 git credential fill
protocol=https
host=yard.example
username=day
password=labpass

$ printf "protocol=https\nhost=other.example\n\n" | GIT_TERMINAL_PROMPT=0 git credential fill
fatal: could not read Username for 'https://other.example': terminal prompts disabled
```

`git credential approve` sent `store`, and the helper wrote `vault/yard.example` — with mode `-rw-------`, because the helper sets `umask 077` before writing, which is the least a helper holding a password should do. `fill` then gets it back.

The second request is for a host the vault knows nothing about. The helper exits 0 having printed nothing; that is a **decline**, Git treats it as no answer, and because the terminal is forbidden the command fails. A helper that declines is normal and silent — it is what every helper does for every host it has never heard of.

Testing a helper this way, with `git credential fill` and a request typed by hand, is the whole technique this lesson is for. No server, no push, no waiting: you can tell in one command whether a helper answers, declines or breaks.

## The same helper, named three ways

```console runnable
$ export PATH=~/lab/configuration-and-credentials/selection/tools:$PATH

$ git config set --local credential.helper vault

$ printf "protocol=https\nhost=yard.example\n\n" | GIT_TERMINAL_PROMPT=0 git credential fill
protocol=https
host=yard.example
username=day
password=labpass

$ git config set --local credential.helper "!printf \"username=ghost\\npassword=labpass2\\n\""

$ git config get credential.helper
!printf "username=ghost\npassword=labpass2\n"

$ printf "protocol=https\nhost=yard.example\n\n" | GIT_TERMINAL_PROMPT=0 git credential fill
protocol=https
host=yard.example
username=ghost
password=labpass2

$ git config set --local credential.helper nosuchthing

$ printf "protocol=https\nhost=yard.example\n\n" | GIT_TERMINAL_PROMPT=0 git credential fill
git: 'credential-nosuchthing' is not a git command. See 'git --help'.
fatal: could not read Username for 'https://yard.example': terminal prompts disabled
```

Putting `tools` on `PATH` makes the bare word `vault` work, because the file is called `git-credential-vault`. Nothing else changed — same program, same answer.

The `!` form runs a shell command. This one invents an answer with `printf`, which is a perfectly good helper for a test and a terrible one for anything else; the serious use is wrapping a real helper that needs quoting Git would mangle, as in `!aws codecommit credential-helper $@`.

The last one is the failure to recognise. A bare word with no matching program gives `git: 'credential-nosuchthing' is not a git command`, printed once per request, and then Git carries on to the next source as if the helper had declined. A typo in `credential.helper` does not stop anything; it just makes every operation print a line and ask you for a password.

## Which helper actually ran

When a setup misbehaves, the question is which program Git ran.

```console runnable
$ git config set --local credential.helper vault

$ printf "protocol=https\nhost=yard.example\n\n" | GIT_TRACE=1 git credential fill 2>&1 | sed -n "s/.*run_command: //p"
'git credential-vault get'
git-credential-vault get

$ printf "protocol=https\nhost=yard.example\nusername=day\npassword=labpass\n\n" | GIT_TRACE=1 git credential reject 2>&1 | sed -n "s/.*run_command: //p"
'git credential-vault erase'
git-credential-vault erase

$ ls -1 ../vault
```

`GIT_TRACE=1` sends a line to standard error for every command Git spawns, and `run_command:` is the one that matters here. The pair of lines is Git resolving the bare word: first `git credential-vault get`, the command as written, then `git-credential-vault get`, the program it resolved to. The operation is in plain sight at the end, which is how you confirm that a `store` you expected really happened.

The second run shows `erase` going out, and the vault directory is empty afterwards: `git credential reject` really did reach the helper, and the helper really did delete the entry. That is the check worth running when a stale credential refuses to go away.

```quiz
id: select-trace
question: "You want to know which credential helper Git is running and with which operation. What is the quickest way?"
options:
  - text: "Set GIT_TRACE=1 and read the run_command lines"
    correct: true
  - "Run git credential fill with --verbose"
  - "Read credential.helper and assume it is what runs"
  - "Add set -x to the helper, which only works if you wrote it"
explain: "The trace shows the resolved program and the operation, including for helpers you did not write."
```

## Declining, failing, and the next one in line

A helper can answer, decline or fail, and only one of those three stops the search.

```console runnable
$ git config unset --all credential.helper

$ git config set --local credential.helper offline

$ printf "protocol=https\nhost=yard.example\n\n" | GIT_TERMINAL_PROMPT=0 git credential fill
git-credential-offline: cannot reach the vault
fatal: could not read Username for 'https://yard.example': terminal prompts disabled

$ git config set --local --append credential.helper vault

$ printf "protocol=https\nhost=yard.example\nusername=day\npassword=labpass\n\n" | git credential approve
git-credential-offline: cannot reach the vault

$ printf "protocol=https\nhost=yard.example\n\n" | GIT_TERMINAL_PROMPT=0 git credential fill
git-credential-offline: cannot reach the vault
protocol=https
host=yard.example
username=day
password=labpass
```

`offline` exits 3 with a complaint on standard error. Git prints the complaint and carries on — a failing helper is not fatal, it is skipped, and the only trace it leaves is that line. Set a broken helper globally and you will see that message on every single Git operation that needs a credential, which is how most people discover it.

Add the vault behind it and the pair works: `approve` reaches both, `offline` complains and `vault` saves, and the next `fill` is answered by the vault with `offline` complaining ahead of it. The complaint is noise, not a failure.

This is the practical reason to put a helper you are testing **first** and a known-good one second. If the new one answers, you never see the second; if it declines or breaks, you still get work done.

## Helpers first, then askpass, then the terminal

When no helper answers, Git has two more sources before it gives up.

```console runnable
$ git config unset --all credential.helper

$ git config set --local credential.helper vault

$ printf "protocol=https\nhost=other.example\n\n" | GIT_ASKPASS=~/lab/configuration-and-credentials/selection/askpass git credential fill
protocol=https
host=other.example
username=night
password=labpass2

$ printf "protocol=https\nhost=yard.example\n\n" | GIT_ASKPASS=~/lab/configuration-and-credentials/selection/askpass git credential fill
protocol=https
host=yard.example
username=day
password=labpass

$ git config set --local core.askPass ~/lab/configuration-and-credentials/selection/askpass

$ printf "protocol=https\nhost=other.example\n\n" | GIT_TERMINAL_PROMPT=0 git credential fill
protocol=https
host=other.example
username=night
password=labpass2
```

For `other.example` the vault declines and `GIT_ASKPASS` answers — a different username and password, which is how you can tell the two apart in the output. For `yard.example` the vault answers and the askpass program is never run, which is the ordering: **helpers, then askpass, then the terminal**.

`core.askPass` is the configured form of the same thing, and the last run shows something worth remembering: `GIT_TERMINAL_PROMPT=0` did not stop it. That variable forbids the *terminal*, not an askpass program. A job that must never ask for anything needs both — no askpass configured and no terminal allowed — or it will sit there waiting on a program that cannot answer.

The full order Git uses is: every configured helper, in order; then `GIT_ASKPASS`; then `core.askPass`; then `SSH_ASKPASS`; then the terminal. `SSH_ASKPASS` is in the list because the same prompting code serves both, which is why an SSH setup can accidentally supply Git's HTTPS password prompt.

## One host, one helper

`credential.<url>.helper` scopes a helper to a URL, by the matching rules of the first lesson.

```console runnable
$ git config unset --all credential.helper

$ git config unset core.askPass

$ git config set --local "credential.https://yard.example.helper" vault

$ git config set --local "credential.https://other.example.helper" offline

$ git config list --local --show-names | grep credential
credential.https://yard.example.helper=vault
credential.https://other.example.helper=offline

$ printf "protocol=https\nhost=yard.example\n\n" | GIT_TERMINAL_PROMPT=0 git credential fill
protocol=https
host=yard.example
username=day
password=labpass

$ printf "protocol=https\nhost=other.example\n\n" | GIT_TERMINAL_PROMPT=0 git credential fill
git-credential-offline: cannot reach the vault
fatal: could not read Username for 'https://other.example': terminal prompts disabled
```

Two hosts, two helpers, and no general `credential.helper` at all. `yard.example` reaches the vault and is answered; `other.example` reaches `offline`, which complains, and nothing else is configured for it, so the request fails.

This is how a machine that needs a company helper for one host and a token file for another is set up, and it is also the only way to stop a global helper from being consulted for a particular host: set `credential.<url>.helper` to the empty string first, which resets the list for that URL, and then append the one you want.

```quiz
id: select-scoped-empty
question: "Your global configuration sets a helper, and one host must not use it. What goes in the repository's configuration?"
options:
  - text: "credential.<url>.helper set to the empty string, then the helper you do want"
    correct: true
  - "credential.<url>.helper set to none"
  - "credential.helper unset, which removes the global one"
  - "There is no way; a global helper always applies"
explain: "An empty value resets the list at that point, which is the documented way to drop inherited helpers."
```

## What runs on a real machine

None of the helpers people actually use are in this image, so here is the map.

**macOS** ships `osxkeychain` with Git, storing credentials in the login keychain where Keychain Access can show them.

**Windows** ships **Git Credential Manager** as `manager`, which handles browser sign-in, two-factor prompts and Azure, GitHub and Bitbucket accounts; it runs on macOS and Linux too, and is the usual answer when a host wants OAuth rather than a password.

**Linux desktops** have `libsecret`, which talks to the same secret service GNOME Keyring and KWallet implement, built as `git-credential-libsecret` in Git's `contrib` directory.

**`netrc`** reads the old `~/.netrc` format, including a GPG-encrypted `~/.netrc.gpg`, which makes it the simplest encrypted-at-rest option.

**Cloud providers** ship their own: the AWS CLI answers CodeCommit requests through `aws codecommit credential-helper $@`, `gcloud` has one for Cloud Source Repositories, and GitHub's own CLI installs itself as a helper with `gh auth setup-git`. These mint a short-lived token per request rather than storing a password, which is why they are configured as a command with arguments — the `!` form, or a bare word plus arguments.

All of them are the same thing from Git's side: a program that reads the request and writes an answer. Any of them can be tested, before trusting it with a push, by the single command this lesson has been using.

## The one that never asks

```console runnable
$ printf "protocol=ssh\nhost=yard.example\n\n" | GIT_TERMINAL_PROMPT=0 git credential fill
fatal: could not read Username for 'ssh://yard.example': terminal prompts disabled

$ git config set --local "credential.ssh://yard.example.helper" vault

$ printf "protocol=ssh\nhost=yard.example\n\n" | GIT_TERMINAL_PROMPT=0 git credential fill
protocol=ssh
host=yard.example
username=day
password=labpass

$ ssh-add -l
Could not open a connection to your authentication agent.
```

A request with `protocol=ssh` goes through exactly the same machinery — configure a helper for it and the helper answers. But nothing in Git ever sends one. An `ssh://` or `git@host:path` remote hands the whole connection to `ssh`, and `ssh` has its own idea of credentials: a key file, a passphrase, an agent. Git never sees any of it.

`ssh-add -l` says there is no agent running here, which is the normal state of a machine nobody has logged into graphically. When an agent is running it holds decrypted keys for the session, and `SSH_AUTH_SOCK` is how `ssh` finds it — the same shape as the credential cache, for a different kind of secret.

So the rule is simple: if your remote URL starts with `https://`, credential helpers apply. If it starts with `ssh://` or looks like `git@host:path`, they do not, and the thing to debug is `ssh -v` instead.

```quiz
id: select-ssh
question: "A clone over `git@yard.example:team/yard.git` asks for a passphrase. Which credential helper is involved?"
options:
  - text: "None; ssh is asking for a key passphrase, and Git is not in that conversation"
    correct: true
  - "The one in credential.helper, with protocol=ssh"
  - "SSH_ASKPASS, which is a credential helper"
  - "The cache helper, which handles both"
explain: "Credential helpers serve HTTP and HTTPS; an ssh remote is ssh's business, with its own agent and its own keys."
```

## Where that leaves the lab

```console runnable
$ git config list --local --show-names | grep credential
credential.https://yard.example.helper=vault
credential.https://other.example.helper=offline
credential.ssh://yard.example.helper=vault

$ ls -1 ../vault
yard.example

$ git status --short
```

Three scoped helpers in the local configuration, one entry in the vault, and a clean working tree. What to take away. The helper value is a bare word, a path or a `!` command, and the bare word becomes `git credential-<word>`. A helper that exits 0 silently has declined; one that exits non-zero has failed; neither stops Git, which moves on to the next helper and then to askpass and the terminal. `GIT_TRACE=1` names the program that ran and the operation it got. And a helper is testable in one command, which is the habit worth keeping: test it with `git credential fill` before you find out during a push.

The transports that set all this in motion are [[hosting-and-transports]]; the rest of the trace family, and the other ways to make Git say what it is doing, are [[debugging-and-automation]].

## Practice

```task
id: select-run-the-vault
title: Make the vault helper answer
goal: |
  In the lab's `book`, configure the fixture's vault program as the credential helper for this repository, giving its full path — an absolute one, because Git does not expand a `~` in this setting.

  Save `day` / `labpass` for `https://yard.example` through it, then write `../answered.txt` with the complete request filled back from the vault, with the terminal forbidden so nothing else can have supplied it.

  Also write `../entry.txt` with the contents of the vault file the helper created.
hints:
  - 'A `credential.helper` value beginning with a slash is run directly, whatever the program is called.'
  - 'Saving a credential is `git credential approve`, which reads it on standard input.'
  - 'The helper keeps one file per host, in the vault directory beside book.'
setup: |
  SELECT_DIR=/home/learner/lab/configuration-and-credentials/vaulted
  @include shared/select-start.sh
checks:
  - name: The vault answered the request
    run: "cat /home/learner/lab/configuration-and-credentials/vaulted/answered.txt"
    expect: |
      protocol=https
      host=yard.example
      username=day
      password=labpass
  - name: The entry is on disk, owner-readable only
    run: "cat /home/learner/lab/configuration-and-credentials/vaulted/entry.txt && ls -l /home/learner/lab/configuration-and-credentials/vaulted/vault/yard.example | cut -c1-10"
    expect: |
      username=day
      password=labpass
      -rw-------
  - name: The helper is configured by path
    run: "git -C /home/learner/lab/configuration-and-credentials/vaulted/book config get --local credential.helper"
    expect: |
      /home/learner/lab/configuration-and-credentials/vaulted/tools/git-credential-vault
solution: |
  cd ~/lab/configuration-and-credentials/vaulted/book
  git config set --local credential.helper ~/lab/configuration-and-credentials/vaulted/tools/git-credential-vault
  printf 'protocol=https\nhost=yard.example\nusername=day\npassword=labpass\n\n' | git credential approve
  printf 'protocol=https\nhost=yard.example\n\n' \
    | GIT_TERMINAL_PROMPT=0 git credential fill > ../answered.txt
  cp ../vault/yard.example ../entry.txt
  cat ../answered.txt ../entry.txt
```

```task
id: select-by-its-name
title: Let Git find it by name
goal: |
  In the lab's `book`, make the fixture's vault program reachable by the bare word `vault`, without naming a path in the configuration, and configure it that way for this repository.

  Save `day` / `labpass` for `https://yard.example` through it.

  Then write `../ran.txt` with the lines Git's trace prints for the commands it spawns while filling that request — the part after `run_command: ` and nothing else.
hints:
  - 'A bare word becomes the program `git-credential-<word>`, looked for on `PATH` as well as under `git --exec-path`.'
  - 'Exporting a directory onto `PATH` lasts for the shell you type it in.'
  - '`GIT_TRACE=1` writes to standard error; `sed -n "s/.*run_command: //p"` keeps just the tail of those lines.'
setup: |
  SELECT_DIR=/home/learner/lab/configuration-and-credentials/byname
  @include shared/select-start.sh
checks:
  - name: The trace shows the bare word being resolved
    run: "cat /home/learner/lab/configuration-and-credentials/byname/ran.txt"
    expect: |
      'git credential-vault get'
      git-credential-vault get
  - name: The configuration holds the bare word, not a path
    run: "git -C /home/learner/lab/configuration-and-credentials/byname/book config get --local credential.helper"
    expect: |
      vault
  - name: And the vault really holds the credential
    run: "cat /home/learner/lab/configuration-and-credentials/byname/vault/yard.example"
    expect: |
      username=day
      password=labpass
solution: |
  cd ~/lab/configuration-and-credentials/byname/book
  export PATH=~/lab/configuration-and-credentials/byname/tools:$PATH
  git config set --local credential.helper vault
  printf 'protocol=https\nhost=yard.example\nusername=day\npassword=labpass\n\n' | git credential approve
  printf 'protocol=https\nhost=yard.example\n\n' \
    | GIT_TRACE=1 git credential fill 2>&1 | sed -n 's/.*run_command: //p' > ../ran.txt
  cat ../ran.txt
```

```task
id: select-one-helper-per-host
title: A different helper for each host
goal: |
  In the lab's `book`, set no general credential helper at all. Instead give `https://yard.example` the vault program and `https://other.example` the offline one, both by the bare word, for this repository only.

  Seed the vault with `day` / `labpass` for `https://yard.example`.

  Then write `../good.txt` with everything the filled request for `https://yard.example` produces, and `../bad.txt` with everything the request for `https://other.example` produces — ordinary output and complaints alike, with the terminal forbidden in both cases.
hints:
  - 'The key is `credential.<url>.helper`, and the URL in the middle needs quoting in the shell.'
  - 'The bare words only work once the tools directory is on `PATH`.'
  - 'Redirect both streams into the file, because one of the two writes a complaint.'
setup: |
  SELECT_DIR=/home/learner/lab/configuration-and-credentials/perhost
  @include shared/select-start.sh
checks:
  - name: The host with a working helper is answered
    run: "cat /home/learner/lab/configuration-and-credentials/perhost/good.txt"
    expect: |
      protocol=https
      host=yard.example
      username=day
      password=labpass
  - name: The host with a broken one complains and fails
    run: "cat /home/learner/lab/configuration-and-credentials/perhost/bad.txt"
    expect: |
      git-credential-offline: cannot reach the vault
      fatal: could not read Username for 'https://other.example': terminal prompts disabled
  - name: Each helper is scoped to its own host, with none set generally
    run: "git -C /home/learner/lab/configuration-and-credentials/perhost/book config list --local --show-names | grep credential"
    expect: |
      credential.https://yard.example.helper=vault
      credential.https://other.example.helper=offline
solution: |
  cd ~/lab/configuration-and-credentials/perhost/book
  export PATH=~/lab/configuration-and-credentials/perhost/tools:$PATH
  git config set --local "credential.https://yard.example.helper" vault
  git config set --local "credential.https://other.example.helper" offline
  printf 'protocol=https\nhost=yard.example\nusername=day\npassword=labpass\n\n' | git credential approve
  printf 'protocol=https\nhost=yard.example\n\n' \
    | GIT_TERMINAL_PROMPT=0 git credential fill > ../good.txt 2>&1
  printf 'protocol=https\nhost=other.example\n\n' \
    | GIT_TERMINAL_PROMPT=0 git credential fill > ../bad.txt 2>&1
  cat ../good.txt ../bad.txt
```

```task
id: select-who-answered
title: Prove which source answered
goal: |
  In the lab's `book`, configure the vault program as the only credential helper, by its bare word, and seed it with `day` / `labpass` for `https://yard.example`.

  Then fill two requests with the fixture's askpass program supplied through the environment, writing each complete result to a file beside the lab folder's `book`: `../fromhelper.txt` for `https://yard.example`, and `../fromaskpass.txt` for `https://other.example`.

  The two files should differ in the username, which is what proves which source answered each one.
hints:
  - 'The askpass program answers with a different name from the one in the vault.'
  - 'A helper that knows nothing about a host exits without printing, and Git moves on.'
  - '`GIT_ASKPASS` is set for the one command, in front of it on the same line.'
setup: |
  SELECT_DIR=/home/learner/lab/configuration-and-credentials/whoanswered
  @include shared/select-start.sh
checks:
  - name: The helper answered for the host it knows
    run: "cat /home/learner/lab/configuration-and-credentials/whoanswered/fromhelper.txt"
    expect: |
      protocol=https
      host=yard.example
      username=day
      password=labpass
  - name: Askpass answered for the host it does not
    run: "cat /home/learner/lab/configuration-and-credentials/whoanswered/fromaskpass.txt"
    expect: |
      protocol=https
      host=other.example
      username=night
      password=labpass2
  - name: The vault holds one host and only one
    run: "ls -1 /home/learner/lab/configuration-and-credentials/whoanswered/vault"
    expect: |
      yard.example
solution: |
  cd ~/lab/configuration-and-credentials/whoanswered/book
  export PATH=~/lab/configuration-and-credentials/whoanswered/tools:$PATH
  git config set --local credential.helper vault
  printf 'protocol=https\nhost=yard.example\nusername=day\npassword=labpass\n\n' | git credential approve
  printf 'protocol=https\nhost=yard.example\n\n' \
    | GIT_ASKPASS=~/lab/configuration-and-credentials/whoanswered/askpass \
      git credential fill > ../fromhelper.txt
  printf 'protocol=https\nhost=other.example\n\n' \
    | GIT_ASKPASS=~/lab/configuration-and-credentials/whoanswered/askpass \
      git credential fill > ../fromaskpass.txt
  cat ../fromhelper.txt ../fromaskpass.txt
```
