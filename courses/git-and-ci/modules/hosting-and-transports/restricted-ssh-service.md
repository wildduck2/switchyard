---
id: restricted-ssh-service
title: A restricted SSH Git service
summary: "One Unix account serves the repositories, everybody who may push shares it, and their keys are what tell them apart. This lesson starts from that account with an ordinary shell, narrows it to git-shell, proves that clone, fetch and push still work while a shell and arbitrary commands do not, adds a small menu of allowed commands, and then restricts the key itself so a terminal and a tunnel are refused as well."
minutes: 55
objectives:
  - "Explain why a Git service is one Unix account shared by many people, told apart by their keys"
  - "Set an account's login shell to git-shell and read what that refuses"
  - "Verify that clone, fetch and push over SSH still work through a restricted account"
  - "Name the three commands git-shell allows and recognise its refusal message"
  - "Add an allowed command of your own with ~/git-shell-commands"
  - "Apply options to a key in authorized_keys and read the restrict keyword"
  - "Distinguish what a restricted shell refuses from what only a key option can refuse"
sources:
  - title: "Pro Git, Setting Up the Server"
    url: https://git-scm.com/book/en/v2/Git-on-the-Server-Setting-Up-the-Server
  - title: "git-shell(1)"
    url: https://git-scm.com/docs/git-shell
  - title: "sshd(8), the authorized_keys file format"
    url: https://man.openbsd.org/sshd#AUTHORIZED_KEYS_FILE_FORMAT
resources:
  - title: "Pro Git, Public Access and GitWeb"
    url: https://git-scm.com/book/en/v2/Git-on-the-Server-Public-Access
    kind: reference
    note: "The read-only side of the same server, which the next lessons build."
  - title: "sshd_config(5), AuthorizedKeysFile"
    url: https://man.openbsd.org/sshd_config#AuthorizedKeysFile
    kind: reference
    note: "Where the server looks for an account's keys, and what %u means in that path."
---

## One account, many people

A Git service on one machine is a Unix account that owns the repositories. Everybody who may push shares that account — a push from any of them arrives as `git` — and what tells them apart is the key they used, one line each in that account's `authorized_keys`. Every hosted service works this way; the account on GitHub's side of `git@github.com` is exactly this.

Which leaves a problem. An account reachable by key is an account somebody can log in to, and these people were given access to repositories, not to the machine. The lab starts with the problem in place: the service is running, the key works, and the account has an ordinary shell.

```console runnable
$ ls
hostkey
hostkey.pub
sshd.log
sshd.pid
sshd_config
work

$ cat sshd_config
# A Git service for one machine. AuthorizedKeysFile names the account's own file with %u, so the
# git account's list of keys is the one that decides who may reach the repositories.
Port 2222
ListenAddress 127.0.0.1
HostKey /home/learner/lab/hosting-and-transports/service/hostkey
AuthorizedKeysFile /home/%u/.ssh/authorized_keys
PidFile /home/learner/lab/hosting-and-transports/service/sshd.pid
PasswordAuthentication no
PermitRootLogin no
AllowUsers learner git
UsePAM yes

$ getent passwd git
git:x:1004:1005::/home/git:/bin/sh

$ ls /srv/git/service
yard.git

$ sudo ls -a /home/git
.
..
.bash_logout
.bashrc
.cache
.profile
.ssh

$ sudo cat /home/git/.ssh/authorized_keys
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILMesI8cBzHP/wga4v3yz7wP55cDewQQ00OmvWdmaNi5 learner@node1

$ cat ~/.ssh/config
Host yard
  HostName 127.0.0.1
  Port 2222
  User git
  IdentityFile ~/.ssh/lab
  IdentitiesOnly yes
```

The configuration is the one from the previous lesson with one line changed: `AuthorizedKeysFile /home/%u/.ssh/authorized_keys`, where `%u` is the account being logged in to. The keys that reach the repositories are therefore the ones in the `git` account's own file — here, one key, the learner's, as a single line of public key and comment.

`getent passwd git` shows the account: no password field to speak of, home `/home/git`, and the shell `/bin/sh`. The repositories are `/srv/git/service`, and `yard.git` in there belongs to the account. On the client side, `~/.ssh/config` names the server `yard` with `User git`, so `yard:/path` is a complete Git URL.

```console runnable
$ ssh -o BatchMode=yes yard "id -un; pwd"
git
/home/git

$ ssh -o BatchMode=yes yard "git --version"
git version 2.53.0
```

That is the problem, in two commands. The key opens a session as `git`, in the account's home directory, and anything the account may run, it runs — `git --version` here, and by the same route anything else on the machine.

## git-shell

Git ships a login shell for exactly this account.

```console runnable
$ sudo usermod -s /usr/bin/git-shell git

$ getent passwd git
git:x:1004:1005::/home/git:/usr/bin/git-shell

$ ssh -o BatchMode=yes yard "id -un; pwd"
fatal: unrecognized command 'id -un; pwd'

$ ssh -o BatchMode=yes yard 2>&1 | tail -2
fatal: Interactive git shell is not enabled.
hint: ~/git-shell-commands should exist and have read and execute access.
```

`usermod -s /usr/bin/git-shell git` sets it, and the refusals start immediately. A command sent along with the connection is answered with `fatal: unrecognized command` and exit status 128 — note that it echoes the whole string, `id -un; pwd` and all: `git-shell` does not run a shell to parse it, it compares it against a list.

A connection with no command at all is answered with `fatal: Interactive git shell is not enabled.` and a hint about `~/git-shell-commands`, which is the lesson's last section. The welcome banner the machine prints before that refusal is PAM's, not the shell's, which is why the output here is trimmed to its last two lines.

## What still works

```console runnable
$ git clone yard:/srv/git/service/yard.git clone
Cloning into 'clone'...

$ git -C clone remote get-url origin
yard:/srv/git/service/yard.git

$ git -C clone log --oneline -1
e709e20 Note the gate hour

$ git -C clone branch -r
  origin/HEAD -> origin/main
  origin/main
  origin/specials

$ git -C clone config set user.name "Day Baker"

$ git -C clone config set user.email day@example.com

$ printf "Compost goes out on Thursday.\n" >> clone/yard.md

$ git -C clone commit -q -a -m "Note the compost day"

$ git -C clone push
To yard:/srv/git/service/yard.git
   e709e20..e77d201  main -> main

$ git -C clone fetch
```

Everything Git needs. The clone works, the remote keeps the alias, the branches and the tag arrive, a commit pushes back, and a fetch finds nothing new because the push already put it there. None of it needed a shell: when Git clones over SSH it asks the far side to run `git-upload-pack` on a path, and when it pushes it asks for `git-receive-pack` — and those two are commands `git-shell` allows.

So the account can serve Git and cannot do anything else. That is the whole idea, and it is the oldest way to run a Git server.

```console runnable
$ ssh -o BatchMode=yes yard "git log"
fatal: unrecognized command 'git log'

$ ssh -o BatchMode=yes yard "cat /etc/hostname"
fatal: unrecognized command 'cat /etc/hostname'
```

The list is short: `git-upload-pack` for fetching, `git-receive-pack` for pushing, `git-upload-archive` for `git archive --remote`, in either spelling (`git-upload-pack` or `git upload-pack`). Anything else, including other Git commands, is unrecognized. `git log` is refused not because it is dangerous but because it is not one of the three, and that is the right default for a list of what an account may do: name what is allowed, refuse the rest.

## A menu of your own

The hint in that earlier refusal is an invitation. If `~/git-shell-commands` exists and the account may read and execute it, `git-shell` will run the programs inside it by name — and with no command at all it opens a small interactive prompt that offers those programs and `help`.

```console runnable
$ sudo -H -u git mkdir /home/git/git-shell-commands

$ sudo -H -u git tee /home/git/git-shell-commands/list > /dev/null <<EOF
#!/bin/sh
cd /srv/git/service && ls -d -- *.git
EOF

$ sudo -H -u git chmod +x /home/git/git-shell-commands/list

$ sudo ls -l /home/git/git-shell-commands
total 4
-rwxrwxr-x 1 git git 48 Oct 20 05:04 list

$ ssh -o BatchMode=yes yard list
yard.git

$ ssh -o BatchMode=yes yard ls
fatal: unrecognized command 'ls'
```

A two-line script, owned by the service account, executable, and `ssh yard list` now prints the repositories on offer. Anything not in that directory is still unrecognized: `ls` is refused while `list` works, and the difference is a file.

This is how a one-machine service grows a little self-service — a `list` command, a `create` command that makes a new bare repository, a `help` that explains them. Each one is a program you wrote, which is the point: `git-shell` runs what you put there and nothing else.

## Restricting the key, not just the shell

A shell can only refuse what passes through it, and some things do not. SSH can forward ports, forward an agent, allocate a terminal and forward X11 without any command running at all — the shell never sees them. Those are refused in `authorized_keys`, as **options** at the start of the key's line.

```console runnable
$ ssh -tt -o BatchMode=yes yard list
yard.git
Connection to 127.0.0.1 closed.

$ sudo sed -i "s/^ssh-ed25519/restrict ssh-ed25519/" /home/git/.ssh/authorized_keys

$ sudo cut -c1-48 /home/git/.ssh/authorized_keys
restrict ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILM

$ ssh -tt -o BatchMode=yes yard list
PTY allocation request failed on channel 0

$ ssh -o BatchMode=yes -o ExitOnForwardFailure=yes -N -R 9999:127.0.0.1:2222 yard
Error: remote port forwarding failed for listen port 9999

$ ssh -o BatchMode=yes yard list
yard.git

$ git -C clone fetch
```

Before: `ssh -tt`, which demands a terminal, gets one, and the `list` command runs inside it. Then one `sed` puts `restrict` at the front of the key's line — options come first on the line, before the key type, separated from it by a space — and the same command is answered with `PTY allocation request failed on channel 0`, exit status 255. A request to forward a port back to the machine is refused with `Error: remote port forwarding failed for listen port 9999`.

`restrict` is the modern spelling: it means refuse everything of that kind, and newer OpenSSH versions add new kinds to it as they appear, which is why it is safer than listing `no-port-forwarding,no-agent-forwarding,no-X11-forwarding,no-pty` by hand. Options can be narrowed again afterwards — `restrict,pty` gives the terminal back — and a `command="…"` option replaces whatever the client asked for with a program of yours, which is how a service identifies who is pushing while everybody shares one account.

And after all that, `ssh yard list` still works and `git fetch` still works: the restriction took away the terminal and the tunnel and left the service alone. Who is allowed to push *what* — which branches, which tags, with which history — is not SSH's business at all, and that is [[hooks-and-policy]].

## Where this leaves the service

```console runnable
$ getent passwd git
git:x:1004:1005::/home/git:/usr/bin/git-shell

$ sudo cut -d" " -f1 /home/git/.ssh/authorized_keys
restrict

$ sudo ls -l /home/git/git-shell-commands
total 4
-rwxrwxr-x 1 git git 48 Oct 20 05:04 list

$ git -C clone log --oneline -1 origin/main
e77d201 Note the compost day
```

The service account has a shell that serves Git and refuses everything else, a key with every extra channel turned off, and one command of its own. The repository has the commit that was pushed over that connection.

What it does not have is anybody but this one key, and adding people means adding lines to one file on one machine. That file, and the fact that access is a Unix account on a host somebody has to maintain, is what hosted services replace; translating all of it into accounts, teams and permissions is [[hosted-project-workflows]].

```quiz
id: service-what-git-shell-allows
question: "Which commands does git-shell allow?"
options:
  - text: "git-upload-pack, git-receive-pack and git-upload-archive, in either spelling, and nothing else"
    correct: true
  - "Every git subcommand, but no other program"
  - "Any command listed in /etc/shells"
  - "Only git-receive-pack, since fetching needs no shell"
explain: "Fetching needs upload-pack, pushing needs receive-pack, and git archive --remote needs upload-archive. Everything else, Git commands included, is unrecognized."
```

```quiz
id: service-interactive-refusal
question: "A connection with no command gets `fatal: Interactive git shell is not enabled.` What would change that?"
options:
  - text: "Creating ~/git-shell-commands in the account's home, holding programs it may run"
    correct: true
  - "Setting PermitTTY yes in sshd_config"
  - "Adding the pty option to the key in authorized_keys"
  - "Nothing: git-shell never offers an interactive mode"
explain: "git-shell offers a small prompt of the programs in that directory. The programs are yours to write; it runs no others."
```

```quiz
id: service-restrict-keyword
question: "The account's shell is already git-shell. Why does the restrict option on the key still matter?"
options:
  - text: "Port forwarding, agent forwarding and a terminal are requests the shell never sees, so only a key option can refuse them"
    correct: true
  - "It stops the key from being used to fetch, which git-shell cannot do"
  - "It makes git-shell check the key's fingerprint before running a command"
  - "It is only a convention; git-shell already refuses every channel"
explain: "A shell refuses commands. Everything that happens without a command — tunnels, agents, terminals, X11 — is settled in authorized_keys."
```

```quiz
id: service-one-account
question: "Five people may push, and all five pushes arrive as the Unix account `git`. What distinguishes them?"
options:
  - text: "The key each one used: five lines in that account's authorized_keys, each with its own options"
    correct: true
  - "Their Git user.name and user.email, which SSH checks"
  - "Five Unix accounts, one per person, all in a shared group"
  - "Nothing: a shared account cannot tell them apart at all"
explain: "The key is the identity SSH knows. A command= option on each line is how a service turns that into a name of its own."
```

```task
id: service-restrict-the-account
title: Take the shell away from the service account
goal: |
  The `git` account serves `/srv/git/service-restrict/yard.git`, the lab key is authorized for it, and its login shell is `/bin/sh`: that key is a login on this machine.

  Narrow the account so that Git still works through it and nothing else does. Do not touch the key or the server's configuration.
hints:
  - 'Git ships a login shell for this account; it is at /usr/bin/git-shell.'
  - 'usermod -s changes an account''s shell, and it takes root.'
  - 'Check both halves afterwards: a command should be refused, and a clone should still work.'
setup: |
  SERVICE_DIR=/home/learner/lab/hosting-and-transports/service-restrict
  SERVICE_SHAPE=open
  @include shared/service-start.sh
checks:
  - name: The account's shell refuses a command
    run: getent passwd git | cut -d':' -f7 && ssh -o BatchMode=yes yard 'id -un' 2>&1 | tail -1
    expect: |
      /usr/bin/git-shell
      fatal: unrecognized command 'id -un'
  - name: Git still works, a login does not
    run: cd /home/learner/lab/hosting-and-transports/service-restrict && rm -rf probe && git clone -q yard:/srv/git/service-restrict/yard.git probe && git -C probe log --format=%s -1 && ssh -o BatchMode=yes yard 2>&1 | grep -c 'Interactive git shell is not enabled'
    expect: |
      Note the gate hour
      1
solution: |
  cd ~/lab/hosting-and-transports/service-restrict
  sudo usermod -s /usr/bin/git-shell git
  getent passwd git
  ssh yard 'id -un'
  git clone yard:/srv/git/service-restrict/yard.git mine
```

```task
id: service-let-the-key-in
title: Let a key reach the service
goal: |
  The `git` account is already restricted to `git-shell` and owns `/srv/git/service-let-in/yard.git`, but no key is authorized for it: the lab key at `~/.ssh/lab` is refused.

  Authorize that key for the service account, with the file ownership and permissions `sshd` requires, so that a clone over `yard:` works. Leave the public key's line as it is, and nothing else in the file.
hints:
  - 'The server reads /home/git/.ssh/authorized_keys, the account''s own file.'
  - 'The public half of the key is the file ending in .pub, copied as one whole line.'
  - 'The file belongs to the account that owns it, and sshd refuses one that others may write.'
setup: |
  SERVICE_DIR=/home/learner/lab/hosting-and-transports/service-let-in
  SERVICE_SHAPE=noaccess
  @include shared/service-start.sh
checks:
  - name: A clone over the service account works
    run: cd /home/learner/lab/hosting-and-transports/service-let-in && rm -rf probe && git clone -q yard:/srv/git/service-let-in/yard.git probe && git -C probe log --format=%s -1
    expect: |
      Note the gate hour
  - name: The authorized key is the lab key, in the account's own file
    run: test "$(sudo cut -d' ' -f2 /home/git/.ssh/authorized_keys)" = "$(cut -d' ' -f2 /home/learner/.ssh/lab.pub)" && echo "the lab key is the one authorized" && sudo stat -c '%a %U' /home/git/.ssh /home/git/.ssh/authorized_keys
    expect: |
      the lab key is the one authorized
      700 git
      600 git
solution: |
  cd ~/lab/hosting-and-transports/service-let-in
  sudo cp ~/.ssh/lab.pub /home/git/.ssh/authorized_keys
  sudo chown git:git /home/git/.ssh/authorized_keys
  sudo chmod 600 /home/git/.ssh/authorized_keys
  sudo cat /home/git/.ssh/authorized_keys
  git clone yard:/srv/git/service-let-in/yard.git mine
```

```task
id: service-lock-the-key-down
title: Refuse the channels the shell never sees
goal: |
  The `git` account is restricted to `git-shell` and the lab key is authorized for it with no options. A terminal and a port forwarded back to this machine are still granted, because neither is a command the shell ever sees.

  Add options to that key's line so that both are refused, in the form that also covers whatever OpenSSH adds to that family later. Git must still work through the same key.
hints:
  - 'Options go at the start of the key''s line, before the key type, separated by a space.'
  - 'One keyword means "refuse all of it" and keeps meaning that as new kinds appear.'
  - 'Try ssh -tt, and a remote forward with -R, before and after.'
setup: |
  SERVICE_DIR=/home/learner/lab/hosting-and-transports/service-lock-key
  SERVICE_SHAPE=restricted
  @include shared/service-start.sh
checks:
  - name: A terminal is refused
    run: ssh -tt -o BatchMode=yes yard true 2>&1 | head -1
    expect: |
      PTY allocation request failed on channel 0
  - name: A tunnel is refused, and Git still works
    run: cd /home/learner/lab/hosting-and-transports/service-lock-key && timeout 10 ssh -o BatchMode=yes -o ExitOnForwardFailure=yes -N -R 9999:127.0.0.1:2222 yard 2>&1 | head -1; rm -rf probe && git clone -q yard:/srv/git/service-lock-key/yard.git probe && git -C probe log --format=%s -1
    expect: |
      Error: remote port forwarding failed for listen port 9999
      Note the gate hour
solution: |
  cd ~/lab/hosting-and-transports/service-lock-key
  sudo sed -i 's/^ssh-ed25519/restrict ssh-ed25519/' /home/git/.ssh/authorized_keys
  sudo cut -c1-48 /home/git/.ssh/authorized_keys
  git clone yard:/srv/git/service-lock-key/yard.git mine
```

```task
id: service-enable-the-list-command
title: Offer one command of your own
goal: |
  The `git` account is restricted to `git-shell`, which refuses every command but the three Git needs.

  Give it one more: a command called `list` that prints the names of the bare repositories in `/srv/git/service-list`, one per line, so that `ssh yard list` answers `yard.git`. Everything else must stay refused, and the service account has to be able to run what you leave behind.
hints:
  - 'git-shell looks for programs in ~/git-shell-commands in the account''s home.'
  - 'A program there is an ordinary script: a #!/bin/sh line and the command you want.'
  - 'It has to be executable, and by the service account rather than by you.'
setup: |
  SERVICE_DIR=/home/learner/lab/hosting-and-transports/service-list
  SERVICE_SHAPE=restricted
  @include shared/service-start.sh
checks:
  - name: The list command answers
    run: ssh -o BatchMode=yes yard list
    expect: |
      yard.git
  - name: The service account can run it, and nothing else is allowed
    run: sudo -H -u git test -x /home/git/git-shell-commands/list && echo "the account can run it" && ssh -o BatchMode=yes yard ls 2>&1 | tail -1
    expect: |
      the account can run it
      fatal: unrecognized command 'ls'
solution: |
  sudo -H -u git mkdir -p /home/git/git-shell-commands
  sudo -H -u git tee /home/git/git-shell-commands/list > /dev/null <<EOF
  #!/bin/sh
  cd /srv/git/service-list && ls -d -- *.git
  EOF
  sudo -H -u git chmod +x /home/git/git-shell-commands/list
  ssh yard list
```
