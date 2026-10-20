---
id: credential-protocol
title: "The credential helper protocol"
summary: "When Git needs a username and a password it does not go looking in a keychain itself. It writes a few name=value lines to a helper program, reads the answer back, and carries on. That exchange is a documented text protocol with three operations, and once you can see it you can test a credential setup without guessing. This lesson drives the exchange by hand with git credential fill, approve and reject against a helper that writes down everything it is handed, and settles which part of a URL Git matches and which part it passes on."
minutes: 70
objectives:
  - "Run the credential exchange by hand with git credential fill"
  - "Name the fields a helper receives and the ones it is expected to answer with"
  - "Supply an answer without a helper, using GIT_ASKPASS, and block the terminal with GIT_TERMINAL_PROMPT"
  - "Expand a url= line into protocol, host, username and path"
  - "Record the store and erase operations with git credential approve and git credential reject"
  - "Pass the path to the helper with credential.useHttpPath, and say why it is off by default"
  - "Scope a credential setting to one URL and read the match back with git config get --url"
  - "Order several helpers and predict which ones are consulted"
sources:
  - title: "gitcredentials(7)"
    url: https://git-scm.com/docs/gitcredentials
  - title: "git-credential(1)"
    url: https://git-scm.com/docs/git-credential
  - title: "git-config(1), credential.*"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-credentialhelper
resources:
  - title: "git-credential(1), the credential protocol"
    url: https://git-scm.com/docs/git-credential#IOFMT
    kind: reference
    note: "The exact grammar of the name=value lines, including which characters are forbidden in a value."
  - title: "api-credentials, Git's own documentation for helper authors"
    url: https://git-scm.com/docs/api-credentials
    kind: reference
    note: "Written for someone writing a helper rather than configuring one, which makes the contract clearer."
  - title: "git-config(1), core.askPass"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-coreaskPass
    kind: reference
    note: "The configured form of GIT_ASKPASS, and the order Git tries the two in."
---

## A password is a conversation, not a lookup

`git push` over HTTPS needs a username and a password, and Git has no idea where yours are kept. On one machine they are in the system keychain, on another in a file, on a third in a company credential manager that talks to a single sign-on service. Git settles this by refusing to know: it writes the request out as a handful of `name=value` lines, hands them to a program named in the configuration, and reads the answer back on standard output. The program is called a **credential helper**, and the lines are the **credential protocol**.

Three things follow from that design, and they are the whole lesson. The protocol is plain text, so you can speak it yourself. Git asks for one request at a time, so a helper never sees your whole password store. And because `git credential` is a command like any other, the exchange that happens inside `git push` can be run on its own, with nothing listening on the network.

Nothing in this lesson opens a connection. The host `yard.example` does not exist, the password is invented, and `origin` is there only so the URL in the examples looks like a real one.

```console runnable
$ pwd
/home/learner/lab/configuration-and-credentials/credentials/book

$ ls -1 ../helpers
askpass
second
trace

$ cat ../helpers/trace
#!/bin/sh
# A credential helper is any program that reads name=value lines on its standard input and, for
# the get operation, writes back the ones it knows. Git passes the operation as the first
# argument: get, store or erase. This one answers get, and keeps a copy of everything it was
# handed in helper.log, so the exchange can be read after the fact.
set -eu
log=/home/learner/lab/configuration-and-credentials/credentials/helper.log
{ printf '[trace %s]\n' "$1"; cat; } >> "$log"
if [ "$1" = get ]; then
  printf 'username=day\n'
  printf 'password=labpass\n'
fi

$ cat ../helpers/askpass
#!/bin/sh
# Git runs an askpass program once per thing it needs, with the prompt as the only argument, and
# reads the answer from its standard output. A real one opens a window or asks the terminal; this
# one answers from the fixture, so a lesson can run without anybody typing a password.
case "$1" in
  Username*) echo day ;;
  Password*) echo labpass ;;
  *)         echo labpass ;;
esac

$ git remote -v
origin	https://yard.example/team/yard.git (fetch)
origin	https://yard.example/team/yard.git (push)

$ git config get credential.helper
```

`git config get credential.helper` prints nothing and exits 1: no helper is configured, which is the state every machine starts in. The two programs in `helpers/` stand in for things a real machine would have. `askpass` answers prompts the way a graphical password box would. `trace` is a credential helper, and it is deliberately dull — it appends everything it was given to `helper.log` and then answers with a fixed username and password, so the exchange can be read afterwards instead of guessed at.

Look at the first line of `trace` again, because the contract is all there. It is `#!/bin/sh`. A credential helper is not a plugin, a shared library or a registered extension: it is a program. Git runs it with the operation as its only argument, writes the request to its standard input, and reads the reply from its standard output.

## Asking without a helper

With no helper configured, Git falls back to asking a human. `git credential fill` is the command that performs the exchange: it reads a request on standard input, terminated by a blank line, and writes the completed request back out.

```console runnable
$ printf "protocol=https\nhost=yard.example\n\n" | GIT_TERMINAL_PROMPT=0 git credential fill
fatal: could not read Username for 'https://yard.example': terminal prompts disabled

$ printf "protocol=https\nhost=yard.example\n\n" | GIT_ASKPASS=~/lab/configuration-and-credentials/credentials/helpers/askpass git credential fill
protocol=https
host=yard.example
username=day
password=labpass
```

The first run is the failure worth knowing by heart. `GIT_TERMINAL_PROMPT=0` tells Git it may not ask the terminal for anything, and the error names exactly what it wanted and could not get: `could not read Username for 'https://yard.example'`. Any automated job that stalls instead of failing is a job missing this variable; any job that fails with this message is one credential short, not one network route short.

The second run supplies `GIT_ASKPASS`. Git runs that program once per thing it needs, passing the prompt as the only argument — `Username for 'https://yard.example': ` first, then the password prompt — and takes the first line of its output as the answer. That is why the stand-in is a three-line `case`. The configured form is `core.askPass`; the variable wins over it, and both lose to a real helper.

The output is the request Git started from with the answers added:

`protocol=https` and `host=yard.example` are the two fields that came in.

`username=day` and `password=labpass` are what the exchange produced.

That four-line block is the complete answer. A caller inside Git takes the last two lines and puts them in an `Authorization` header; here they go to your screen, which is why this command is safe to use for testing and never safe to use in a script whose output is logged.

```quiz
id: cred-what-is-a-helper
question: "What is a credential helper, as far as Git is concerned?"
options:
  - text: "A program Git runs, writing the request to its standard input and reading the answer from its standard output"
    correct: true
  - "A shared library Git loads at startup"
  - "A section of the configuration file holding usernames and passwords"
  - "A daemon Git connects to over a socket"
explain: "Anything that can read lines and write lines can be a helper, which is why they exist in shell, C, Python and Go."
```

## What a url= line unfolds into

A request may be given field by field, or as a single `url=` line that Git takes apart for you.

```console runnable
$ printf "url=https://yard.example/team/yard.git\n\n" | GIT_ASKPASS=~/lab/configuration-and-credentials/credentials/helpers/askpass git credential fill
protocol=https
host=yard.example
username=day
password=labpass

$ printf "url=https://night@yard.example/team/yard.git\n\n" | GIT_ASKPASS=~/lab/configuration-and-credentials/credentials/helpers/askpass git credential fill
protocol=https
host=yard.example
username=night
password=labpass
```

Both forms produce the same request, and that is the point: `url=https://yard.example/team/yard.git` becomes `protocol=https` and `host=yard.example`, and the path `team/yard.git` is dropped. Git treats a password as belonging to a host, not to a repository on it, so by default two repositories on the same server share one credential. The next section changes that.

The second run shows the one part of the path Git does keep. A username written into the URL — `https://night@yard.example/...` — comes out as `username=night`, and the prompt for a username never happens, because the request already carried one. This is also what happens when a remote URL contains a username, which is the usual way of telling Git which account to use on a host where you have two.

One rule about the format is worth stating before you write a helper of your own. A value may not contain a newline or a null byte, and Git rejects a request line that does. The protocol has no quoting, no escaping and no continuation: one `name=value` per line, a blank line to finish. Any field Git does not recognise is passed through to the helper untouched, which is how extensions get added without changing old helpers.

## Watching the helper receive it

Configure `trace` as the helper and the fallback never happens.

```console runnable
$ git config set --local credential.helper ~/lab/configuration-and-credentials/credentials/helpers/trace

$ git config get credential.helper
/home/learner/lab/configuration-and-credentials/credentials/helpers/trace

$ printf "protocol=https\nhost=yard.example\n\n" | git credential fill
protocol=https
host=yard.example
username=day
password=labpass

$ cat ../helper.log
[trace get]
protocol=https
host=yard.example
```

`credential.helper` holds a command. Because this one begins with `/` Git runs it as a path; a value that is a bare word like `store` is run as `git credential-store`, which is how the built-in helpers are named, and a value beginning with `!` is handed to the shell. The tilde was expanded by your shell when you typed it, so the stored value is the absolute path.

`git credential fill` now prints the same four lines as before, but `helper.log` shows what actually happened:

```
[trace get]
protocol=https
host=yard.example
```

The operation is `get`. The helper was handed the two fields of the request and nothing else — not the command that wanted the credential, not the repository, not the remote's name. It answered with two more lines on its standard output, Git merged them into the request, and the exchange was over.

A helper that has no entry for this request answers nothing and exits 0. A helper that fails outright is skipped. Neither stops Git: it moves to the next helper, and if none answers, it falls back to asking as it did above.

```quiz
id: cred-fill-fields
question: "You run `git credential fill` with `url=https://yard.example/team/yard.git` and no helper configured. Which fields reach the askpass program's prompts?"
options:
  - text: "protocol and host; the path is dropped before anybody is asked"
    correct: true
  - "The whole URL including the path"
  - "Only the host"
  - "protocol, host and path, always"
explain: "The path is kept out of the request unless credential.useHttpPath says otherwise."
```

## store and erase

`fill` is one of three operations. The other two tell the helper what became of the answer.

```console runnable
$ rm -f ../helper.log

$ printf "protocol=https\nhost=yard.example\nusername=day\npassword=labpass\n\n" | git credential approve

$ printf "protocol=https\nhost=yard.example\nusername=day\npassword=labpass\n\n" | git credential reject

$ cat ../helper.log
[trace store]
protocol=https
host=yard.example
username=day
password=labpass
[trace erase]
protocol=https
host=yard.example
username=day
password=labpass
```

`git credential approve` sends `store`: the credential worked, remember it. `git credential reject` sends `erase`: it did not work, forget it. Both read the same `name=value` block on standard input, both print nothing, and both include the username and the password, because a helper being told to save or delete something needs to know which something.

Inside Git this is automatic. A `git push` that gets a `200` calls approve; one that gets a `401` calls reject, which is why a changed password usually fixes itself on the second attempt — the first attempt erases the stale entry. Running the two by hand is how you test that a helper you have just configured can actually write, rather than discovering it cannot the next time your token rotates.

Note what `store` means for a helper author. The operation is advisory: a helper may ignore it, which is exactly what a read-only helper backed by a company directory does. Git does not check that the credential was saved, and nothing goes wrong when it was not — the next request simply asks again.

## Giving the helper the path

Dropping the path is the right default for a server where one account owns everything. It is the wrong default for a host that gives you a different token per repository.

```console runnable
$ rm -f ../helper.log

$ git config set --local credential.useHttpPath true

$ printf "url=https://yard.example/team/yard.git\n\n" | git credential fill
protocol=https
host=yard.example
path=team/yard.git
username=day
password=labpass

$ cat ../helper.log
[trace get]
protocol=https
host=yard.example
path=team/yard.git

$ git config unset credential.useHttpPath
```

With `credential.useHttpPath` set to true, `path=team/yard.git` appears in two places: in the request the helper is handed, and in the output of `fill`. The helper now sees a different request for every repository on the host, so a store that keys on the whole request keeps one entry per repository instead of one per host.

That is the cost, and it is why the default is off. Turn it on globally and a host with forty repositories asks you forty times. The leading slash is not part of the field — the value is `team/yard.git`, not `/team/yard.git`.

## Matching one URL and not another

Almost every `credential.*` setting can be written with a URL in the middle, and then it applies only to requests that match.

```console runnable
$ rm -f ../helper.log

$ git config set --local "credential.https://yard.example/team.useHttpPath" true

$ printf "url=https://yard.example/other/x.git\n\n" | git credential fill
protocol=https
host=yard.example
username=day
password=labpass

$ printf "url=https://yard.example/team/yard.git\n\n" | git credential fill
protocol=https
host=yard.example
path=team/yard.git
username=day
password=labpass

$ cat ../helper.log
[trace get]
protocol=https
host=yard.example
[trace get]
protocol=https
host=yard.example
path=team/yard.git

$ git config set --local "credential.https://yard.example.username" day

$ git config get --url https://yard.example/team/yard.git credential.username
day

$ git config get --url https://other.example/x credential.username

$ git config get --url https://yard.example/other/x credential.useHttpPath
```

`credential.https://yard.example/team.useHttpPath` turned the path on for one prefix. The first request, for `other/x.git`, came back without a path; the second, for `team/yard.git`, came back with one. The log shows both arriving at the helper exactly as they came out.

There is a knot in that sentence worth untying. Git decides whether the setting applies by matching the key against the **whole** URL, path included — otherwise `.../team` could never match anything. It then decides what to put in the request, and only there does `useHttpPath` apply. Matching always sees the path; the helper sees it only when told to.

The matching rules are short:

The protocol must be equal.

The host must be equal, except that a leading `*.` matches one level of subdomain.

The port, if the key has one, must be equal.

The path, if the key has one, must match the start of the request's path at a `/` boundary, so `team` matches `team/yard.git` but not `teamwork/x.git`.

The username, if the key has one, must be equal.

When several keys match, the most specific one wins, and a key with a path beats a key without. `git config get --url <url> <key>` is the way to ask Git which value a given URL resolves to without running a credential exchange at all: it answers `day` for `credential.username` on a `yard.example` URL, and exits 1 with no output for a host that matches nothing. It is the fastest way to check a `credential.*` block you have just written.

One setting that is often written this way is `credential.<url>.username`, as here. It does not authenticate anything; it puts a `username=` line into the request before any helper is consulted, which both saves a prompt and narrows what the helper is being asked for.

```quiz
id: cred-urlmatch
question: "The configuration holds `credential.https://yard.example/team.useHttpPath = true`. A request arrives for `https://yard.example/other/x.git`. What happens?"
options:
  - text: "The key does not match, so the request reaches the helper without a path"
    correct: true
  - "The key matches on the host, so the path is included"
  - "Git refuses the request because the path is not allowed"
  - "The path is included but with the team prefix stripped"
explain: "Matching compares the whole URL, path and all; only a request under team/ picks that setting up."
```

## More than one helper

`credential.helper` is a multi-valued key. Appending a second value adds a helper rather than replacing the first.

```console runnable
$ rm -f ../helper.log

$ git config unset --all credential.helper

$ git config set --local credential.helper ~/lab/configuration-and-credentials/credentials/helpers/second

$ git config set --local --append credential.helper ~/lab/configuration-and-credentials/credentials/helpers/trace

$ git config get --all credential.helper
/home/learner/lab/configuration-and-credentials/credentials/helpers/second
/home/learner/lab/configuration-and-credentials/credentials/helpers/trace

$ printf "protocol=https\nhost=yard.example\n\n" | git credential fill
protocol=https
host=yard.example
username=day
password=labpass

$ cat ../helper.log
[second get]
protocol=https
host=yard.example
username=day
[trace get]
protocol=https
host=yard.example
username=day

$ rm -f ../helper.log

$ printf "protocol=https\nhost=yard.example\nusername=day\npassword=labpass\n\n" | git credential approve

$ cat ../helper.log
[second store]
protocol=https
host=yard.example
username=day
password=labpass
[trace store]
protocol=https
host=yard.example
username=day
password=labpass
```

Git consults them in the order they are configured and stops at the first one that supplies what is still missing. Here `second` is asked first, answers nothing, and `trace` is asked after it — both lines appear in the log. Reverse the order and the log holds only the first helper, because the request was already complete.

Two details in that log are worth reading closely. Each request now carries `username=day`, which came from the `credential.https://yard.example.username` setting of the previous section, not from either helper — configuration goes into the request before the first helper sees it. And `approve` reached **both** helpers, not just one: `get` stops at the first answer, while `store` and `erase` are broadcast to every helper in the list. A chain of a fast cache in front of a slow keychain depends on exactly that, which is the arrangement the next lesson builds.

The one way to shorten the list is to set an empty value. `credential.helper` set to the empty string resets the list to nothing at that point, which is how a repository or a URL-scoped section throws away a helper the global configuration added — there is no way to remove a single entry from the middle.

```quiz
id: cred-order
question: "Two helpers are configured, and the first answers with a username and a password. What does the second one receive?"
options:
  - text: "Nothing for a get, but it is still called for store and erase"
    correct: true
  - "Nothing at all, ever"
  - "The same get request, so it can disagree"
  - "A get request only if the first one's answer is rejected by the server"
explain: "get stops at the first complete answer; store and erase go to every helper in the list."
```

## The exchange, end to end

```console runnable
$ git config list --local --show-names | grep credential
credential.https://yard.example/team.usehttppath=true
credential.https://yard.example.username=day
credential.helper=/home/learner/lab/configuration-and-credentials/credentials/helpers/second
credential.helper=/home/learner/lab/configuration-and-credentials/credentials/helpers/trace

$ ls -1 ..
book
helper.log
helpers

$ git status --short
```

`helper.log` is still there, with the whole conversation in it, and `git status` is clean: nothing in this lesson touched a single tracked file. The local configuration holds the four `credential.*` values the lesson set, and `git config list --local --show-names` is the way to read them back — note that the key Git stores is lower-cased in the variable part (`usehttppath`) while the URL in the middle keeps its case, because that middle part is a subsection name and subsection names are case-sensitive.

What to take away. A credential request is a few lines of text, and `git credential fill` lets you send it by hand. `approve` and `reject` are the other half of the contract, and a helper that cannot do them will quietly ask you for a password forever. The path is not in the request unless you ask for it, while URL matching always sees it. And when something does not work, the first question is not "is my password right" but "which helper was asked, and what did it get" — a tracing helper like this one answers that in one run.

Where credentials actually get used over the wire is [[hosting-and-transports]]; what the HTTP transport does with the answer, including the authentication round trip that triggers approve and reject, is [[protocols-and-negotiation]].

```quiz
id: cred-approve-erase
question: "A push fails with an authentication error. Which operation does Git send to the helper?"
options:
  - text: "erase, so the stored credential that did not work is removed"
    correct: true
  - "store, with an empty password"
  - "get, a second time"
  - "None; Git leaves the helper alone on failure"
explain: "That is why the second attempt prompts you afresh instead of replaying the stale entry."
```

## Practice

```task
id: cred-fill-by-hand
title: Run the exchange by hand
goal: |
  In the lab's `book`, complete a credential request for `https://yard.example/team/yard.git` without configuring any helper, using the fixture's askpass program to supply the answers.

  Write the complete filled request to `../filled.txt`.

  Then show what the same request does when Git is forbidden to ask: write everything the attempt says, ordinary output and complaints alike, to `../blocked.txt`.
hints:
  - 'A request is `name=value` lines on standard input, ended by a blank line; one `url=` line is enough.'
  - '`GIT_ASKPASS` names a program Git runs for each prompt.'
  - 'The variable that forbids asking is read when Git starts, and its complaint goes to standard error.'
setup: |
  CRED_DIR=/home/learner/lab/configuration-and-credentials/byhand
  @include shared/credential-start.sh
checks:
  - name: The request came back complete, with no helper in sight
    run: "cat /home/learner/lab/configuration-and-credentials/byhand/filled.txt; git -C /home/learner/lab/configuration-and-credentials/byhand/book config get --all credential.helper; printf 'no helper: exit %s\\n' $?"
    expect: |
      protocol=https
      host=yard.example
      username=day
      password=labpass
      no helper: exit 1
  - name: Forbidding the terminal names what was missing
    run: "cat /home/learner/lab/configuration-and-credentials/byhand/blocked.txt"
    expect: |
      fatal: could not read Username for 'https://yard.example': terminal prompts disabled
solution: |
  cd ~/lab/configuration-and-credentials/byhand/book
  printf 'url=https://yard.example/team/yard.git\n\n' \
    | GIT_ASKPASS=~/lab/configuration-and-credentials/byhand/helpers/askpass \
      git credential fill > ../filled.txt
  printf 'url=https://yard.example/team/yard.git\n\n' \
    | GIT_TERMINAL_PROMPT=0 git credential fill > ../blocked.txt 2>&1
  cat ../filled.txt ../blocked.txt
```

```task
id: cred-see-what-it-gets
title: See what the helper is handed
goal: |
  In the lab's `book`, configure the fixture's `trace` program as the credential helper for this repository only, then fill a request for `https://yard.example/team/yard.git`.

  Leave `../helper.log` holding that one exchange and nothing else.

  Then write `../answered.txt` with the two lines the helper added to the request — the username and the password, in that order, and nothing else.
hints:
  - '`git config set --local credential.helper <path>` takes a command; an absolute path is run directly.'
  - 'The helper appends, so remove `../helper.log` before the run if anything has already been written to it.'
  - 'The lines the helper supplied are the ones in the output of `fill` that were not in the request you sent.'
setup: |
  CRED_DIR=/home/learner/lab/configuration-and-credentials/trace
  @include shared/credential-start.sh
checks:
  - name: The helper was asked, and asked for a get
    run: "cat /home/learner/lab/configuration-and-credentials/trace/helper.log"
    expect: |
      [trace get]
      protocol=https
      host=yard.example
  - name: Its answer was recorded
    run: "cat /home/learner/lab/configuration-and-credentials/trace/answered.txt"
    expect: |
      username=day
      password=labpass
  - name: The helper is configured in this repository only
    run: "git -C /home/learner/lab/configuration-and-credentials/trace/book config list --local --show-names | grep -c '^credential.helper=/home/learner/lab/configuration-and-credentials/trace/helpers/trace$'"
    expect: |
      1
solution: |
  cd ~/lab/configuration-and-credentials/trace/book
  git config set --local credential.helper ~/lab/configuration-and-credentials/trace/helpers/trace
  rm -f ../helper.log
  printf 'url=https://yard.example/team/yard.git\n\n' \
    | git credential fill | grep -E '^(username|password)=' > ../answered.txt
  cat ../helper.log ../answered.txt
```

```task
id: cred-keep-the-path
title: Keep the path, for one prefix only
goal: |
  In the lab's `book`, configure the fixture's `trace` program as the credential helper, and arrange that requests under `https://yard.example/team` carry the repository path to the helper while requests elsewhere on the same host do not.

  Set nothing that would apply to the whole host.

  Then, with `../helper.log` emptied first, fill two requests in this order: `https://yard.example/other/x.git`, then `https://yard.example/team/yard.git`. Leave the log holding both exchanges.
hints:
  - 'The setting is `credential.useHttpPath`, and a URL can be written into the middle of the key.'
  - 'A key with a URL in it needs quoting in the shell, because of the slashes and the colon.'
  - 'Matching compares the whole URL, so the key keeps the path while the request does not.'
setup: |
  CRED_DIR=/home/learner/lab/configuration-and-credentials/httppath
  @include shared/credential-start.sh
checks:
  - name: The log holds both exchanges, and only the second carries a path
    run: "cat /home/learner/lab/configuration-and-credentials/httppath/helper.log"
    expect: |
      [trace get]
      protocol=https
      host=yard.example
      [trace get]
      protocol=https
      host=yard.example
      path=team/yard.git
  - name: The setting resolves for one prefix and not the rest of the host
    run: "git -C /home/learner/lab/configuration-and-credentials/httppath/book config get --url https://yard.example/team/yard.git credential.useHttpPath; git -C /home/learner/lab/configuration-and-credentials/httppath/book config get --url https://yard.example/other/x.git credential.useHttpPath; printf 'elsewhere: exit %s\\n' $?"
    expect: |
      true
      elsewhere: exit 1
solution: |
  cd ~/lab/configuration-and-credentials/httppath/book
  git config set --local credential.helper ~/lab/configuration-and-credentials/httppath/helpers/trace
  git config set --local "credential.https://yard.example/team.useHttpPath" true
  rm -f ../helper.log
  printf 'url=https://yard.example/other/x.git\n\n' | git credential fill
  printf 'url=https://yard.example/team/yard.git\n\n' | git credential fill
  cat ../helper.log
```

```task
id: cred-store-and-erase
title: Tell both helpers what happened
goal: |
  In the lab's `book`, configure both fixture helpers — `second` first, then `trace` — as credential helpers for this repository.

  With `../helper.log` emptied first, tell Git that the credential `day` / `labpass` for `https://yard.example` worked, and then that it did not, in that order.

  Leave the log holding all four exchanges.
hints:
  - '`git config set --local --append` adds a value instead of replacing the one already there.'
  - 'The two commands are `git credential approve` and `git credential reject`; each reads a request on standard input.'
  - 'A request being saved or deleted has to carry the username and the password as well.'
setup: |
  CRED_DIR=/home/learner/lab/configuration-and-credentials/broadcast
  @include shared/credential-start.sh
checks:
  - name: Both operations reached both helpers, in order
    run: "grep '^\\[' /home/learner/lab/configuration-and-credentials/broadcast/helper.log"
    expect: |
      [second store]
      [trace store]
      [second erase]
      [trace erase]
  - name: Each exchange carried the credential
    run: "grep -c '^password=labpass$' /home/learner/lab/configuration-and-credentials/broadcast/helper.log"
    expect: |
      4
  - name: The helpers are configured in that order
    run: "git -C /home/learner/lab/configuration-and-credentials/broadcast/book config get --all credential.helper | sed 's|.*/||'"
    expect: |
      second
      trace
solution: |
  cd ~/lab/configuration-and-credentials/broadcast/book
  git config set --local credential.helper ~/lab/configuration-and-credentials/broadcast/helpers/second
  git config set --local --append credential.helper ~/lab/configuration-and-credentials/broadcast/helpers/trace
  rm -f ../helper.log
  printf 'protocol=https\nhost=yard.example\nusername=day\npassword=labpass\n\n' | git credential approve
  printf 'protocol=https\nhost=yard.example\nusername=day\npassword=labpass\n\n' | git credential reject
  cat ../helper.log
```
