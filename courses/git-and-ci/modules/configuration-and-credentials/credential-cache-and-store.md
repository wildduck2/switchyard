---
id: credential-cache-and-store
title: "Memory and disk credential helpers"
summary: "Git ships two helpers of its own. One keeps a credential in a short-lived daemon's memory, the other writes it to a file in plain text. Neither is a keychain and neither pretends to be, and the difference between them is the whole question of how long a password lives and who can read it. This lesson configures both against invented credentials, reads the file the one writes, watches the other expire and be shut down, and chains them the way a real machine does."
minutes: 70
objectives:
  - "Configure git credential-store with --file, and read the lines it writes"
  - "Explain what protects a stored credential, and what does not"
  - "Remove one saved credential with git credential reject"
  - "Find the file the store helper uses when no --file is given"
  - "Start a cache daemon, and recognise the refusal when its socket directory is readable by others"
  - "Set --timeout and watch a cached credential expire"
  - "Shut the daemon down early with git credential-cache exit"
  - "Chain a cache in front of a store, and predict which one answers"
sources:
  - title: "git-credential-store(1)"
    url: https://git-scm.com/docs/git-credential-store
  - title: "git-credential-cache(1)"
    url: https://git-scm.com/docs/git-credential-cache
  - title: "gitcredentials(7), avoiding repetition"
    url: https://git-scm.com/docs/gitcredentials#_avoiding_repetition
resources:
  - title: "git-credential-cache--daemon(1)"
    url: https://git-scm.com/docs/git-credential-cache--daemon
    kind: reference
    note: "The program behind the cache helper, which you never run yourself but will see in a process list."
  - title: "gitcredentials(7), custom helpers"
    url: https://git-scm.com/docs/gitcredentials#_custom_helpers
    kind: reference
    note: "How a bare word like store becomes the command git-credential-store, and what else the value may be."
  - title: "git-config(1), credential.helper"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-credentialhelper
    kind: reference
    note: "The multi-valued key, including what setting it to the empty string does."
---

## Two helpers in the box

Git comes with two credential helpers, and they are honest about what they are. `store` writes credentials to a file in plain text. `cache` keeps them in the memory of a small daemon that forgets them after a while. Neither encrypts anything, neither asks the operating system for help, and both exist because the alternative — typing a token on every push — is worse.

Everything else you are likely to use is somebody else's helper: the macOS keychain helper, the Windows credential manager, `libsecret` on a Linux desktop, a cloud provider's own. Those are the subject of the next lesson. These two are worth knowing first because they are always available, they are the fallback when a desktop helper is not running, and — being a file and a daemon — you can look straight at what they are doing.

As before, nothing here goes near a network. The host is invented, the passwords are invented, and `git credential approve` is how a credential gets saved without a server being involved.

```console runnable
$ pwd
/home/learner/lab/configuration-and-credentials/saved/book

$ ls -1 ..
askpass
book
cache

$ ls -ld ../cache
drwxr-xr-x 2 learner learner 4096 Oct 20 09:55 ../cache

$ git config get credential.helper
```

Three things in the lab folder. `book` is the repository. `askpass` stands in for a password prompt. `cache` is an empty directory for a socket, and it was created with ordinary permissions — `drwxr-xr-x` — which will matter shortly.

## Writing credentials to a file

The store helper is configured by name. `store` is a bare word, so Git runs `git-credential-store`; anything after the word is passed to it as arguments.

```console runnable
$ git config set --local credential.helper "store --file ~/lab/configuration-and-credentials/saved/creds"

$ git config get credential.helper
store --file ~/lab/configuration-and-credentials/saved/creds

$ printf "protocol=https\nhost=yard.example\nusername=day\npassword=labpass\n\n" | git credential approve

$ ls -l ../creds
-rw------- 1 learner learner 33 Oct 20 09:55 ../creds

$ cat ../creds
https://day:labpass@yard.example

$ printf "protocol=https\nhost=yard.example\n\n" | GIT_TERMINAL_PROMPT=0 git credential fill
protocol=https
host=yard.example
username=day
password=labpass
```

`git credential approve` sends the `store` operation, and the helper writes a line. Two things in that output deserve a moment.

The file's mode is `-rw-------`. The helper creates it with owner-only permissions, and that is the entire protection: no encryption, no key, no prompt. Anyone who can read the file — you, root, a backup, a misconfigured sync tool, a process running as you — has the password.

The line itself is a URL: `https://day:labpass@yard.example`. The username and the password are the URL's credential part, so a password containing a `/`, a `@` or a `#` is percent-encoded here and decoded on the way back out. That format is also why the file is easy to write by hand, and why doing so is a bad idea: a typo produces a line Git skips without comment.

Filling then finds it. The `GIT_TERMINAL_PROMPT=0` is there to prove the point — if the answer had not come from the file, the command would have failed instead of printing a password.

One small thing about the path. The value was quoted, so the shell left the `~` alone and the configuration file holds a literal `~/lab/...`. The helper expands it itself, which is why a `credential.helper` written this way works for every user who inherits the setting.

```quiz
id: saved-store-protection
question: "What protects a credential written by `git credential-store`?"
options:
  - text: "Nothing but the file's permissions; the password is in plain text"
    correct: true
  - "A passphrase you set the first time"
  - "The user's login keyring"
  - "An encryption key derived from the repository"
explain: "The file mode is 0600 and that is the whole of it, which is why the helper's own documentation says so in the first paragraph."
```

## One file, several credentials

The file holds a line per credential, and `reject` takes one away.

```console runnable
$ printf "protocol=https\nhost=other.example\nusername=night\npassword=labpass2\n\n" | git credential approve

$ cat ../creds
https://night:labpass2@other.example
https://day:labpass@yard.example

$ printf "protocol=https\nhost=yard.example\nusername=day\npassword=labpass\n\n" | git credential reject

$ cat ../creds
https://night:labpass2@other.example

$ printf "protocol=https\nhost=yard.example\n\n" | GIT_TERMINAL_PROMPT=0 git credential fill
fatal: could not read Username for 'https://yard.example': terminal prompts disabled
```

The second `approve` prepends a line: the file is searched from the top, so the most recently stored credential for a host wins. `reject` sends `erase`, and the helper rewrites the file without the matching line. What is left is the other host's entry, untouched.

The last command shows the consequence: `yard.example` has no entry any more, so the request cannot be completed without asking, and asking is forbidden. That failure is the one you want after rotating a token — the old line must go, or the helper keeps handing back a password the server no longer accepts.

A line matches a request when the protocol, the host and — if the request carries them — the port, the username and the path all agree. A stored line that carries a path still matches a request without one, so an entry written while `credential.useHttpPath` was on keeps answering after you turn it off.

## Where it writes when you do not say

Without `--file`, the helper has two files of its own.

```console runnable
$ git config set --local credential.helper store

$ printf "protocol=https\nhost=yard.example\nusername=day\npassword=labpass\n\n" | git credential approve

$ ls -l ~/.git-credentials
-rw------- 1 learner learner 33 Oct 20 09:55 /home/learner/.git-credentials

$ cat ~/.git-credentials
https://day:labpass@yard.example

$ rm -f ~/.git-credentials
```

`~/.git-credentials` is the first, and the one it writes to. The second is `$XDG_CONFIG_HOME/git/credentials`, usually `~/.config/git/credentials`; the helper reads both and writes to whichever already exists, preferring the home-directory one. Same format, same `-rw-------`, same plain text.

Naming a file with `--file` is worth the extra words. It puts the credentials somewhere you chose, it lets one repository use a file of its own, and it makes the thing obvious to anybody auditing the machine later. The line was removed again here, because the rest of the lesson is about the other helper.

## Starting the cache daemon

The cache helper keeps credentials in memory instead. The memory belongs to a daemon it starts on demand, and the two talk over a Unix socket.

```console runnable
$ git config set --local credential.helper "cache --timeout 300 --socket ~/lab/configuration-and-credentials/saved/cache/socket"

$ printf "protocol=https\nhost=yard.example\nusername=day\npassword=labpass\n\n" | git credential approve
fatal: The permissions on your socket directory are too loose; other
users may be able to read your cached credentials. Consider running:

	chmod 0700 /home/learner/lab/configuration-and-credentials/saved/cache
fatal: cache daemon did not start: 

$ ls -ld ../cache
drwxr-xr-x 2 learner learner 4096 Oct 20 09:55 ../cache

$ chmod 0700 ../cache

$ printf "protocol=https\nhost=yard.example\nusername=day\npassword=labpass\n\n" | git credential approve

$ ls -l ../cache
total 0
srwxr-xr-x 1 learner learner 0 Oct 20 09:55 socket
```

The first attempt fails, and the message is the lesson:

```
fatal: The permissions on your socket directory are too loose; other
users may be able to read your cached credentials.
```

A Unix socket is guarded by the permissions of the directory holding it, so a directory anybody can enter is a cache anybody can query. Git checks before it starts, refuses, and tells you the exact command to run. `chmod 0700` on the directory, and the second attempt starts the daemon and leaves a socket behind — `srwxr-xr-x`, the leading `s` marking it as a socket rather than a file.

You will usually never see this, because the default socket lives in `~/.cache/git/credential/` and Git creates that directory itself, with mode 0700. The refusal is what you get when you point `--socket` at a directory that already existed with ordinary permissions, which is exactly what happens when a setup script, a restored backup or a shared home directory made it for you.

```quiz
id: saved-socket-perms
question: "Why does the cache helper refuse to start in a directory with mode 0755?"
options:
  - text: "A Unix socket is protected by its directory, so anyone who can enter it could ask the daemon for credentials"
    correct: true
  - "Git cannot create files in directories it does not own"
  - "The daemon needs to write a lock file that must not be readable"
  - "It is a general rule Git applies to every path it is given"
explain: "Pointing --socket at a directory somebody else can enter is the one way to make a memory-only helper leak, so Git checks first."
```

## Hit, miss and forget

The daemon now answers for what it was told and nothing else.

```console runnable
$ printf "protocol=https\nhost=yard.example\n\n" | GIT_TERMINAL_PROMPT=0 git credential fill
protocol=https
host=yard.example
username=day
password=labpass

$ printf "protocol=https\nhost=other.example\n\n" | GIT_TERMINAL_PROMPT=0 git credential fill
fatal: could not read Username for 'https://other.example': terminal prompts disabled

$ printf "protocol=https\nhost=yard.example\nusername=day\npassword=labpass\n\n" | git credential reject

$ printf "protocol=https\nhost=yard.example\n\n" | GIT_TERMINAL_PROMPT=0 git credential fill
fatal: could not read Username for 'https://yard.example': terminal prompts disabled
```

The first request is a hit: username and password come back with no prompt and no file anywhere. The second is for a host the daemon never heard of, and it is a miss — the helper answers nothing, Git falls through to asking, and asking is forbidden.

Then `reject` sends `erase`, and the entry is gone before its timeout. This is the same shape as the store helper, which is the point of the protocol: the two helpers behave identically from the outside and differ only in where the answer lives.

## Expiry

`--timeout` is how long an entry lives, in seconds. The default is 900 — fifteen minutes.

```console runnable
$ git config set --local credential.helper "cache --timeout 1 --socket ~/lab/configuration-and-credentials/saved/cache/socket"

$ printf "protocol=https\nhost=yard.example\nusername=day\npassword=labpass\n\n" | git credential approve

$ printf "protocol=https\nhost=yard.example\n\n" | GIT_TERMINAL_PROMPT=0 git credential fill
protocol=https
host=yard.example
username=day
password=labpass

$ printf "protocol=https\nhost=yard.example\n\n" | GIT_TERMINAL_PROMPT=0 git credential fill
fatal: could not read Username for 'https://yard.example': terminal prompts disabled
```

With a one-second timeout, the credential answers immediately after being stored and is gone a moment later. The daemon itself lingers a little past the last entry, which is why a socket may still be there when nothing useful is behind it; the entry's age is what is checked, not the daemon's.

A timeout is not a security boundary so much as a convenience dial. Long enough that a session of work does not re-prompt, short enough that an unlocked laptop is not a standing invitation. Fifteen minutes is the default for that reason, and an hour is a defensible choice on a machine only you use.

## Shutting it down

The daemon has one control command.

```console runnable
$ ls -l ../cache
total 0
srwxr-xr-x 1 learner learner 0 Oct 20 09:55 socket

$ git credential-cache --socket ~/lab/configuration-and-credentials/saved/cache/socket exit

$ ls -l ../cache
total 0

$ git credential-cache --socket ~/lab/configuration-and-credentials/saved/cache/socket exit
```

`git credential-cache exit` tells it to stop; it removes the socket on the way out, and the credentials it held are gone with the process. Running the command again, with nothing listening, prints nothing and succeeds — it is safe in a script and safe to type twice, which matters because the command you want at the end of a shared session should never be one that fails noisily when it has already been run.

Note what is being named. The helper configured in `credential.helper` is `cache`, but the command you type is `git credential-cache` — the helper invoked directly, with the same `--socket` so it finds the right daemon. A cache started under a different socket path is a different cache, and it will not hear this.

```quiz
id: saved-cache-exit
question: "You run `git credential-cache exit` and no daemon is running. What happens?"
options:
  - text: "Nothing is printed and the command succeeds"
    correct: true
  - "It fails with 'no cache daemon running'"
  - "It starts a daemon and then stops it"
  - "It removes the stored credentials file instead"
explain: "That is what makes it safe at the end of a script, where you cannot know whether a daemon was ever started."
```

## Both at once

`credential.helper` holds a list, so the two can be chained — which is the arrangement most machines with a store helper actually want.

```console runnable
$ rm -f ../creds

$ git config unset --all credential.helper

$ git config set --local credential.helper "cache --timeout 300 --socket ~/lab/configuration-and-credentials/saved/cache/socket"

$ git config set --local --append credential.helper "store --file ~/lab/configuration-and-credentials/saved/creds"

$ git config get --all credential.helper
cache --timeout 300 --socket ~/lab/configuration-and-credentials/saved/cache/socket
store --file ~/lab/configuration-and-credentials/saved/creds

$ printf "protocol=https\nhost=yard.example\nusername=day\npassword=labpass\n\n" | git credential approve

$ cat ../creds
https://day:labpass@yard.example

$ git credential-cache --socket ~/lab/configuration-and-credentials/saved/cache/socket exit

$ printf "protocol=https\nhost=yard.example\n\n" | GIT_TERMINAL_PROMPT=0 git credential fill
protocol=https
host=yard.example
username=day
password=labpass
```

The cache is first and the store second. `approve` reaches both, so the credential is now in memory and on disk. Shut the daemon down and the request still succeeds: the cache misses, Git moves on to the store, and the file answers.

That is the pattern worth keeping. The slow or awkward helper — a file on a network share, a keychain that prompts, a cloud helper that makes a request — goes last, and the cache in front of it absorbs the repeated questions a single `git push` can produce. Reverse the order and the cache is never consulted before the thing it was meant to spare you.

## Where that leaves the lab

```console runnable
$ ls -l ..
total 16
-rwxr-xr-x 1 learner learner  301 Oct 20 09:55 askpass
drwxr-xr-x 3 learner learner 4096 Oct 20 09:55 book
drwx------ 2 learner learner 4096 Oct 20 09:55 cache
-rw------- 1 learner learner   33 Oct 20 09:55 creds

$ git config list --local --show-names | grep credential
credential.helper=cache --timeout 300 --socket ~/lab/configuration-and-credentials/saved/cache/socket
credential.helper=store --file ~/lab/configuration-and-credentials/saved/creds

$ git status --short
```

`creds` is still on disk with its one line and its `-rw-------`, the `cache` directory is `drwx------` and empty, and `git status` is clean. The repository's configuration holds the two helpers in the order they were set, which `git config get --all credential.helper` prints in the same order Git consults them.

What to take away. `store` is a plain-text file protected only by its mode; know where it is, and clear it when a token rotates. `cache` is a daemon with a timeout, a socket whose directory must be private, and an `exit` command you can run safely at any time. Both are configured as values of `credential.helper`, both speak the protocol from the previous lesson, and both can be chained with anything else. Which of the better-protected helpers to put behind them is [[environments-and-editors]] territory as much as Git's, and the transports that trigger all this live in [[hosting-and-transports]].

```quiz
id: saved-chain-order
question: "A cache helper and a store helper are configured, in that order, and the daemon has expired. Where does the answer come from?"
options:
  - text: "The store file, because the cache answers nothing and Git moves to the next helper"
    correct: true
  - "Nowhere; the expired cache ends the search"
  - "The cache, which reloads from the store file"
  - "Git asks the terminal, because the first helper failed"
explain: "A helper with no answer is skipped, not fatal, which is what makes a chain work."
```

## Practice

```task
id: saved-write-two-lines
title: Save two credentials to a file
goal: |
  In the lab's `book`, configure the store helper for this repository alone, writing to `../creds` in the lab folder.

  Save two credentials with it: `day` / `labpass` for `https://yard.example`, and then `night` / `labpass2` for `https://other.example`.

  Then write `../mode.txt` with the first ten characters of the long listing of `../creds` — the file's type and permissions and nothing else.
hints:
  - 'The value of `credential.helper` is a command, so `store --file <path>` is one string.'
  - 'A credential is saved by sending it to `git credential approve` on standard input.'
  - '`cut -c1-10` takes the first ten characters of a line.'
setup: |
  SAVED_DIR=/home/learner/lab/configuration-and-credentials/twolines
  @include shared/saved-start.sh
checks:
  - name: Both credentials are in the file, newest first
    run: "cat /home/learner/lab/configuration-and-credentials/twolines/creds"
    expect: |
      https://night:labpass2@other.example
      https://day:labpass@yard.example
  - name: The helper made it readable by its owner only
    run: "cat /home/learner/lab/configuration-and-credentials/twolines/mode.txt"
    expect: |
      -rw-------
  - name: The helper is set for this repository only
    run: "git -C /home/learner/lab/configuration-and-credentials/twolines/book config get --local credential.helper"
    expect: |
      store --file ~/lab/configuration-and-credentials/twolines/creds
solution: |
  cd ~/lab/configuration-and-credentials/twolines/book
  git config set --local credential.helper "store --file ~/lab/configuration-and-credentials/twolines/creds"
  printf 'protocol=https\nhost=yard.example\nusername=day\npassword=labpass\n\n' | git credential approve
  printf 'protocol=https\nhost=other.example\nusername=night\npassword=labpass2\n\n' | git credential approve
  ls -l ../creds | cut -c1-10 > ../mode.txt
  cat ../creds ../mode.txt
```

```task
id: saved-rotate-one
title: Forget the credential that stopped working
goal: |
  The same two credentials are already saved in `../creds`, and the store helper is already configured for the repository.

  The password for `https://yard.example` no longer works. Remove that credential, and only that one, using Git rather than a text editor.

  Then write `../left.txt` with the result of asking for `https://yard.example` again with the terminal forbidden — ordinary output and complaints alike — so the file records that nothing answers for it any more.
hints:
  - 'The command that removes a credential is `git credential reject`, and it reads the credential on standard input.'
  - 'Erasing needs enough of the credential to find the line: the protocol, the host and the username.'
  - 'The variable that forbids asking is read when Git starts, and its complaint goes to standard error.'
setup: |
  rm -rf /home/learner/lab/configuration-and-credentials/rotate
  SAVED_DIR=/home/learner/lab/configuration-and-credentials/rotate
  @include shared/saved-start.sh
  cd "$SAVED_DIR/book"
  git config set --local credential.helper "store --file ~/lab/configuration-and-credentials/rotate/creds"
  printf 'protocol=https\nhost=yard.example\nusername=day\npassword=labpass\n\n' | git credential approve
  printf 'protocol=https\nhost=other.example\nusername=night\npassword=labpass2\n\n' | git credential approve
checks:
  - name: Only the other host's credential is left
    run: "cat /home/learner/lab/configuration-and-credentials/rotate/creds"
    expect: |
      https://night:labpass2@other.example
  - name: And nothing answers for the one that was removed
    run: "cat /home/learner/lab/configuration-and-credentials/rotate/left.txt"
    expect: |
      fatal: could not read Username for 'https://yard.example': terminal prompts disabled
solution: |
  cd ~/lab/configuration-and-credentials/rotate/book
  printf 'protocol=https\nhost=yard.example\nusername=day\npassword=labpass\n\n' | git credential reject
  printf 'protocol=https\nhost=yard.example\n\n' \
    | GIT_TERMINAL_PROMPT=0 git credential fill > ../left.txt 2>&1
  cat ../creds ../left.txt
```

```task
id: saved-open-and-close
title: Cache a credential, use it, then shut the daemon down
goal: |
  In the lab's `book`, make the lab's `cache` directory fit to hold a socket, and configure the cache helper for this repository alone with a five-minute timeout and its socket at `cache/socket` inside the lab folder.

  Save `day` / `labpass` for `https://yard.example` into it, then write `../used.txt` with the complete request filled from the cache with the terminal forbidden.

  Finish by shutting the daemon down, so the lab folder is left with an empty `cache` directory.
hints:
  - 'Git refuses a socket directory other people can enter; the error it would print names the command that fixes it.'
  - 'The timeout is in seconds, and the helper takes `--timeout` and `--socket`.'
  - 'The daemon is stopped with `git credential-cache --socket <path> exit`.'
setup: |
  SAVED_DIR=/home/learner/lab/configuration-and-credentials/daemon
  @include shared/saved-start.sh
checks:
  - name: The credential came back from the cache, and the daemon is gone
    run: "cat /home/learner/lab/configuration-and-credentials/daemon/used.txt && ls -A /home/learner/lab/configuration-and-credentials/daemon/cache | wc -l"
    expect: |
      protocol=https
      host=yard.example
      username=day
      password=labpass
      0
  - name: The socket directory was made private
    run: "ls -ld /home/learner/lab/configuration-and-credentials/daemon/cache | cut -c1-10"
    expect: |
      drwx------
  - name: The helper is configured with a five-minute timeout
    run: "git -C /home/learner/lab/configuration-and-credentials/daemon/book config get --local credential.helper"
    expect: |
      cache --timeout 300 --socket ~/lab/configuration-and-credentials/daemon/cache/socket
solution: |
  cd ~/lab/configuration-and-credentials/daemon/book
  chmod 0700 ../cache
  git config set --local credential.helper "cache --timeout 300 --socket ~/lab/configuration-and-credentials/daemon/cache/socket"
  printf 'protocol=https\nhost=yard.example\nusername=day\npassword=labpass\n\n' | git credential approve
  printf 'protocol=https\nhost=yard.example\n\n' \
    | GIT_TERMINAL_PROMPT=0 git credential fill > ../used.txt
  git credential-cache --socket ~/lab/configuration-and-credentials/daemon/cache/socket exit
  cat ../used.txt
```

```task
id: saved-cache-over-file
title: Put the cache in front of the file
goal: |
  In the lab's `book`, configure both helpers for this repository, in the order that spares the file the repeated questions: the cache first, with a five-minute timeout and its socket at `cache/socket` in the lab folder, then the store writing to `../creds`.

  Make the `cache` directory fit to hold a socket first.

  Save `day` / `labpass` for `https://yard.example` once, so that both helpers receive it. Then shut the daemon down and write `../survived.txt` with the complete request filled with the terminal forbidden — which can now only have come from the file.
hints:
  - '`git config set --local --append` adds a second value rather than replacing the first.'
  - 'Saving with `git credential approve` reaches every helper in the list, not just the first.'
  - 'Shut the daemon down before the last fill, or you will not know which helper answered.'
setup: |
  SAVED_DIR=/home/learner/lab/configuration-and-credentials/infront
  @include shared/saved-start.sh
checks:
  - name: Both helpers received it, and the daemon was shut down afterwards
    run: "cat /home/learner/lab/configuration-and-credentials/infront/creds && cat /home/learner/lab/configuration-and-credentials/infront/survived.txt && ls -A /home/learner/lab/configuration-and-credentials/infront/cache | wc -l"
    expect: |
      https://day:labpass@yard.example
      protocol=https
      host=yard.example
      username=day
      password=labpass
      0
  - name: The cache is configured ahead of the store
    run: "git -C /home/learner/lab/configuration-and-credentials/infront/book config get --all credential.helper | cut -d' ' -f1"
    expect: |
      cache
      store
solution: |
  cd ~/lab/configuration-and-credentials/infront/book
  chmod 0700 ../cache
  git config set --local credential.helper "cache --timeout 300 --socket ~/lab/configuration-and-credentials/infront/cache/socket"
  git config set --local --append credential.helper "store --file ~/lab/configuration-and-credentials/infront/creds"
  printf 'protocol=https\nhost=yard.example\nusername=day\npassword=labpass\n\n' | git credential approve
  git credential-cache --socket ~/lab/configuration-and-credentials/infront/cache/socket exit
  printf 'protocol=https\nhost=yard.example\n\n' \
    | GIT_TERMINAL_PROMPT=0 git credential fill > ../survived.txt
  cat ../creds ../survived.txt
```
