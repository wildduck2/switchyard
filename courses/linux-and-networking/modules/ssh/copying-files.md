---
id: copying-files
title: "Copying files"
summary: "Files between machines over SSH: `scp` and its `host:path` form, `-r`, `-p` and `-P`, the SFTP protocol it uses now and `-O` for the old one, a copy through a jump host with `-J`, `sftp` typed and from a batch file with `-b`, and `rsync`: the trailing slash, `-a`, a second run that sends almost nothing, `--delete` tried first with `-n`, `--itemize-changes`, and `-e` for the `ssh` it runs."
minutes: 45
objectives:
  - Copy files and folders both ways with `scp`, through a jump host too
  - Say why `scp` speaks SFTP now, and when `scp -O` is needed
  - Move files with `sftp`, typed and from a batch file
  - Keep a folder in step with another with `rsync -a`, and read what it did with `-v` and `-i`
  - Mirror a folder with `rsync --delete`, checked first with `-n`
sources:
  - title: "LPI 110.3: Securing data with encryption"
    url: https://wiki.lpi.org/wiki/LPIC-1_Objectives_V5.0#110.3_Securing_data_with_encryption
  - title: "scp(1)"
    url: https://manpages.ubuntu.com/manpages/resolute/man1/scp.1.html
  - title: "sftp(1)"
    url: https://manpages.ubuntu.com/manpages/resolute/man1/sftp.1.html
  - title: "rsync(1)"
    url: https://manpages.ubuntu.com/manpages/resolute/man1/rsync.1.html
  - title: "OpenSSH 9.0 release notes"
    url: https://www.openssh.com/txt/release-9.0
resources:
  - title: "The rsync algorithm"
    url: https://rsync.samba.org/tech_report/
    kind: article
    note: "How rsync sends only the changed parts of a file, by comparing checksums of its blocks."
  - title: "sftp-server(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/sftp-server.8.html
    kind: reference
    note: "The server side of SFTP, which `sshd`'s `Subsystem sftp` line starts, and its `internal-sftp` form."
  - title: "ArchWiki: SCP and SFTP"
    url: https://wiki.archlinux.org/title/SCP_and_SFTP
    kind: guide
    note: "SFTP-only accounts with `ChrootDirectory` and `ForceCommand internal-sftp`, and other clients."
---

## Files to copy

Start both machines, `lab2` with `inner` behind it, install your key, and make a small project on `lab1`:

```console runnable node=1
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/ssh-lab
```

```console runnable node=2
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/ssh-lab inner
```

```console runnable node=1
$ ssh-keygen -q -t ed25519 -N '' -f ~/.ssh/id_ed25519

$ ssh-copy-id -o StrictHostKeyChecking=accept-new lab2
/usr/bin/ssh-copy-id: INFO: Source of key(s) to be installed: "/home/learner/.ssh/id_ed25519.pub"
/usr/bin/ssh-copy-id: INFO: attempting to log in with the new key(s), to filter out any that are already installed
/usr/bin/ssh-copy-id: INFO: 1 key(s) remain to be installed -- if you are prompted now it is to install the new keys
learner@lab2's password:

Number of key(s) added: 1

Now try logging into the machine, with: "ssh -o 'StrictHostKeyChecking=accept-new' 'lab2'"
and check to make sure that only the key(s) you wanted were added.

$ mkdir -p ~/proj/docs; echo one > ~/proj/a.txt; echo two > ~/proj/docs/b.txt; seq 100000 > ~/proj/big.txt

$ find proj | sort
proj
proj/a.txt
proj/big.txt
proj/docs
proj/docs/b.txt
```

## scp

**`scp SOURCE... DESTINATION`** copies like `cp`, and either side can be on another machine, written **`[user@]host:path`**. The colon is what makes it remote: `lab2:` is your home on `lab2`, `lab2:/tmp/x` an absolute path there, and `lab2` with no colon a local file named `lab2`:

```console runnable node=1
$ scp ~/proj/a.txt lab2:
a.txt                                                                                                                         100%    4    14.4KB/s   00:00

$ scp ~/proj/a.txt lab2:/tmp/a-copy.txt
a.txt                                                                                                                         100%    4    17.1KB/s   00:00

$ scp lab2:/etc/hostname .; cat hostname
hostname                                                                                                                      100%    5    16.0KB/s   00:00
lab2

$ scp -r ~/proj lab2:copy
big.txt                                                                                                                       100%  575KB 323.3MB/s   00:00
a.txt                                                                                                                         100%    4    25.3KB/s   00:00
b.txt                                                                                                                         100%    4    28.0KB/s   00:00

$ ssh lab2 'ls a.txt /tmp/a-copy.txt; find copy | sort'
/tmp/a-copy.txt
a.txt
copy
copy/a.txt
copy/big.txt
copy/docs
copy/docs/b.txt
```

`-r` copies a folder and everything in it; `copy` did not exist on `lab2`, so it became the copy of `proj`. Other options:

- **`-p`** keeps the modification times and modes; without it the copies are new files, with the time of the copy.
- **`-P PORT`** is the port, a capital P, since `-p` was taken; `ssh` writes it `-p`.
- **`-C`** compresses, which helps on slow links only; **`-l KBIT`** limits the bandwidth.
- **`-3`** copies between two remote hosts through your machine, instead of letting the first connect to the second.

`scp` was once a protocol of its own, which ran `scp` on the far side through a shell, so names with spaces or `*` were expanded twice and needed two sets of quotes, and a hostile server could send files you never asked for. Since OpenSSH 9.0, `scp` speaks **SFTP** instead:

```console runnable node=1
$ scp -v ~/proj/a.txt lab2:/tmp/ 2>&1 | grep -E 'Executing|subsystem'
Executing: program /usr/bin/ssh host lab2, user (unspecified), command sftp
debug1: Sending subsystem: sftp

$ scp -O ~/proj/a.txt lab2:/tmp/o.txt; echo $?
a.txt                                                                                                                         100%    4    11.1KB/s   00:00
0
```

`ssh` asked the server for its `sftp` subsystem, the `Subsystem sftp` line in `sshd_config`. **`-O`** uses the old protocol, for a server without SFTP, such as some network devices.

`-J` goes through a jump host, as in *Jump hosts and multiplexing*, and `inner`'s host key is checked by `lab1`:

```console runnable node=1
$ scp -J lab2 -o StrictHostKeyChecking=accept-new ~/proj/a.txt inner:
Warning: Permanently added 'inner' (ED25519) to the list of known hosts.
a.txt                                                                                                                         100%    4    15.3KB/s   00:00

$ ssh -J lab2 inner cat a.txt
one
```

`inner` is a network namespace on `lab2`, as in [[interfaces-and-configuration]]: a network of its own, with `lab2`'s accounts and files, so its `a.txt` is the one copied to `lab2` above. A real server behind a jump host has disks of its own.

## sftp

**`sftp`** opens a session for moving files, with commands like an FTP client's, over SSH. Typed here:

```console runnable node=1
$ sftp lab2
Connected to lab2.
sftp> pwd
Remote working directory: /home/learner
sftp> lpwd
Local working directory: /home/learner
sftp> ls -l
-rw-rw-r--    ? learner  learner         4 Nov  1 06:57 a.txt
drwxrwxr-x    ? learner  learner       100 Nov  1 06:57 copy
drwxr-xr-x    ? learner  learner      4096 Nov  1 06:47 lab
sftp> put proj/a.txt up.txt
Uploading proj/a.txt to /home/learner/up.txt
a.txt                                                                                                                         100%    4    11.0KB/s   00:00
sftp> get /etc/os-release os-release
Fetching /etc/os-release to os-release
os-release                                                                                                                    100%  410   777.7KB/s   00:00
sftp> ls -l up.txt
-rw-rw-r--    ? learner  learner         4 Nov  1 06:57 up.txt
sftp> bye
```

- **`pwd`** and **`ls`** are the remote side, and **`lpwd`** and **`lls`** the local side, the same for **`cd`** and **`lcd`**.
- **`put`** sends a file, and **`get`** fetches one, each with an optional new name; `-r` does folders, and `reput` and `reget` finish an interrupted copy.
- **`mkdir`**, **`rm`**, **`rename`**, **`chmod`** and **`df`** work on the remote side; `bye` or `exit` ends it.
- The `?` in `ls -l` is the link count, which SFTP does not carry.

`-b FILE` runs commands from a file, and stops at the first that fails unless it starts with `-`, which suits a script:

```console runnable node=1
$ head -2 os-release
PRETTY_NAME="Ubuntu 26.04.1 LTS"
NAME="Ubuntu"

$ printf 'cd copy\nls\n-rm missing.txt\nget docs/b.txt b-copy.txt\n' > fetch.sftp

$ sftp -b fetch.sftp lab2; cat b-copy.txt
sftp> cd copy
sftp> ls
a.txt    big.txt  docs
sftp> -rm missing.txt
remote delete /home/learner/copy/missing.txt: No such file or directory
sftp> get docs/b.txt b-copy.txt
two
```

On the server, SFTP needs no shell: an account that should only move files gets `ForceCommand internal-sftp` and a `ChrootDirectory` in a `Match Group` block, and sees nothing outside its folder.

## rsync

**`rsync`** copies only what differs: it compares each file's size and modification time, and for a changed file sends only the parts that changed. Over SSH it runs `rsync --server` on the far side, so both machines need it installed. **`-a`**, archive, copies folders whole and keeps modes, times, owners, groups and links; `-v` lists the files it sends:

```console runnable node=1
$ rsync -av ~/proj/ lab2:proj/
sending incremental file list
created directory proj
./
a.txt
big.txt
docs/
docs/b.txt

sent 589,325 bytes  received 111 bytes  1,178,872.00 bytes/sec
total size is 588,903  speedup is 1.00

$ rsync -av ~/proj/ lab2:proj/
sending incremental file list

sent 151 bytes  received 13 bytes  328.00 bytes/sec
total size is 588,903  speedup is 3,590.87
```

The first run sent everything; the second found nothing to do, and sent 151 bytes of file list, against 589,325. That makes `rsync` the tool for backups and for keeping a copy current.

**The trailing slash on the source matters.** `proj/` means the folder's contents, and `proj` the folder itself:

```console runnable node=1
$ rsync -a ~/proj/ lab2:with-slash/

$ rsync -a ~/proj lab2:without-slash/

$ ssh lab2 'ls with-slash without-slash'
with-slash:
a.txt
big.txt
docs

without-slash:
proj
```

Now change one file and remove another. `rsync` leaves files on the destination that the source no longer has, unless it is given **`--delete`**, which makes the destination a mirror, and deletes there. Try it first with **`-n`**, a dry run, which does nothing and says what it would do:

```console runnable node=1
$ echo three >> ~/proj/a.txt; rm ~/proj/docs/b.txt

$ rsync -av --delete -n ~/proj/ lab2:proj/
sending incremental file list
a.txt
deleting docs/b.txt
docs/

sent 145 bytes  received 44 bytes  378.00 bytes/sec
total size is 588,905  speedup is 3,115.90 (DRY RUN)

$ rsync -a --delete --itemize-changes ~/proj/ lab2:proj/
<f.st...... a.txt
*deleting   docs/b.txt
.d..t...... docs/
```

**`--itemize-changes`**, `-i`, gives a code per file: `<f` a file sent, `.d` a folder not sent, and the letters after them what differs, `s` the size and `t` the time; `*deleting` is a file removed. Other options:

- **`-z`** compresses on the way; **`-P`** shows progress and keeps a partly sent file, to finish later.
- **`--exclude PATTERN`** leaves files out, such as `--exclude '*.tmp'`.
- **`-e COMMAND`** is the remote shell, `ssh` with its options, such as a jump host:

```console runnable node=1
$ rsync -a -e 'ssh -J lab2' ~/proj/ inner:proj/

$ ssh -J lab2 inner 'find proj | sort'
proj
proj/a.txt
proj/big.txt
proj/docs
```

`inner`'s `proj` is `lab2`'s, which the runs above had made current, so `rsync` had nothing to send; to a server of its own, it would have sent everything once, then only changes.

```console runnable node=1
$ exit
logout
```

```console runnable node=2
$ exit
logout
```

```mistakes
- **`scp notes.txt lab2` without the colon.** It copies to a local file named `lab2`; `lab2:` is the remote home.
- **`scp -p 2222` for a port.** `-p` keeps times and modes; the port is `-P`.
- **Copying a folder without `-r`.** `scp` refuses it with `not a regular file`; `-r` copies it and its contents.
- **Forgetting the trailing slash.** `rsync -a src dest/` makes `dest/src`; `src/` copies its contents into `dest`.
- **`--delete` without a dry run.** It deletes on the destination whatever the source lacks, and a wrong path deletes everything; run it with `-n` first.
- **`rsync` missing on one side.** It runs `rsync --server` on the far machine, which needs it installed.
- **Quoting names twice for `scp`.** That was the old protocol; with SFTP a name is one name, and `-O` brings the old rules back.
- **An `sftp -b` script that goes on after a failure.** It stops at the first failed command, unless the command starts with `-`.
```

```quiz
id: cf-colon
question: "What does `scp report.pdf backup` do?"
options:
  - text: "Copies `report.pdf` to a local file named `backup`"
    correct: true
  - "Copies it to your home on the host `backup`"
  - "Copies it to `/backup` on the local machine"
  - "Fails, since no host is given"
explain: "Only a colon makes a path remote: `backup:` is your home on `backup`."
```

```quiz
id: cf-port
question: "`sshd` on `files1` listens on port 2222. Which command copies `a.txt` there?"
options:
  - text: "`scp -P 2222 a.txt files1:`"
    correct: true
  - "`scp -p 2222 a.txt files1:`"
  - "`scp a.txt files1:2222`"
  - "`scp a.txt files1:2222:`"
explain: "`scp`'s `-p` keeps times and modes, so its port is `-P`, as `sftp`'s is; only `ssh` writes it `-p`."
```

```quiz
id: cf-protocol
question: "What does a current `scp` use to copy, and what does `-O` change?"
options:
  - text: "The SFTP protocol; `-O` uses the old scp protocol, for servers without SFTP"
    correct: true
  - "The old scp protocol; `-O` uses SFTP"
  - "FTP over SSH; `-O` turns encryption off"
  - "rsync; `-O` copies only changed files"
explain: "Since OpenSSH 9.0, `scp` asks the server for its `sftp` subsystem, which also ends the double expansion of remote names."
```

```quiz
id: cf-slash
question: "`~/site` holds `index.html`. What does `rsync -a ~/site web1:/srv/` make on `web1`?"
options:
  - text: "`/srv/site/index.html`"
    correct: true
  - "`/srv/index.html`"
  - "`/srv/site` as a file"
  - "Nothing until `-r` is added"
explain: "Without a trailing slash the folder itself is copied; `~/site/` would copy its contents into `/srv/`."
```

```quiz
id: cf-dry-run
question: "Before mirroring with `rsync -a --delete src/ host:dest/`, how do you see what it would delete, without deleting it?"
options:
  - text: "Add `-n`, and `-v` or `-i` to list it"
    correct: true
  - "Add `--backup`"
  - "Add `-z`"
  - "Run it twice"
explain: "`-n` is a dry run: the same work, with nothing changed, and `deleting` lines for what would go."
```

```quiz
id: cf-second-run
question: "An `rsync -a` of a large folder ran an hour ago. Nothing changed since. What does running it again send?"
options:
  - text: "Almost nothing: the file list, since every size and time still match"
    correct: true
  - "Every file again"
  - "Only the largest files"
  - "Nothing at all, not even a file list"
explain: "rsync compares each file's size and modification time, and sends only files that differ, and of those only changed parts."
```

```quiz
id: cf-both-ends
question: "`rsync -a dir/ old1:dir/` fails with `rsync: command not found` from `old1`. Why?"
options:
  - text: "rsync runs `rsync --server` on the far machine through SSH, and `old1` does not have it"
    correct: true
  - "`old1`'s `sshd` has no rsync subsystem"
  - "rsync needs `-e ssh` to use SSH"
  - "The trailing slash is wrong"
explain: "rsync needs installing on both sides; `scp` or `sftp` only need `sshd` and its SFTP server."
```

```quiz
id: cf-sftp-b
question: "An `sftp -b` batch file has `rm old.log` before `get today.log`, and `old.log` does not exist. What happens?"
options:
  - text: "The batch stops at the failed `rm`, and `today.log` is not fetched; `-rm` would let it go on"
    correct: true
  - "The `rm` is skipped and the `get` runs"
  - "sftp asks what to do"
  - "Both run, and sftp exits 0"
explain: "In batch mode a failed command ends the run, unless it starts with `-`."
```

```task
id: cf-notes
title: A copy that keeps its times
goal: |
  On `lab1`, `kim` keeps notes in their folder `notes`, last changed long ago. Over SSH as `kim@lab1`, copy the whole folder into your home as `~/notes-copy`, keeping each file's modification time. Your key is installed for `kim`.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/ssh-lab; su - learner -c "ssh-keygen -q -t ed25519 -N \"\" -f ~/.ssh/id_ed25519; ssh-keyscan lab1 > ~/.ssh/known_hosts 2>/dev/null; rm -rf ~/notes-copy"; install -d -m 700 -o kim -g kim /home/kim/.ssh; cp /home/learner/.ssh/id_ed25519.pub /home/kim/.ssh/authorized_keys; chown kim:kim /home/kim/.ssh/authorized_keys; chmod 600 /home/kim/.ssh/authorized_keys; su - kim -c "rm -rf notes; mkdir -p notes/2025; echo plans > notes/plans.txt; echo review > notes/2025/review.txt; touch -d 2025-03-14T09:26:00 notes/plans.txt notes/2025/review.txt"' >/dev/null 2>&1
hints:
  - '`scp -r` copies a folder; `kim@lab1:notes` is the folder in `kim`''s home.'
  - '`-p` keeps the modification times.'
  - 'If `~/notes-copy` does not exist, `scp -r` makes it as the copy.'
checks:
  - name: the files are copied
    run: |
      lab run 'diff -r /home/kim/notes /home/learner/notes-copy >/dev/null 2>&1 && echo same'
    expect: "same"
  - name: the times are kept
    run: |
      lab run 'stat -c %Y /home/learner/notes-copy/plans.txt /home/learner/notes-copy/2025/review.txt 2>/dev/null | while read t; do date -u -d "@$t" +%F; done | tr "\n" " "'
    expect: "2025-03-14 2025-03-14 "
  - name: the copy is yours
    run: |
      lab run 'stat -c %U /home/learner/notes-copy/plans.txt'
    expect: "learner"
solution: |
  lab
  scp -p -r kim@lab1:notes ~/notes-copy
```

```task
id: cf-mirror
title: A mirror
goal: |
  On `lab1`, your site is in `~/site`, and `kim`'s folder `backup` is an old copy of it, with a file the site no longer has. Over SSH as `kim@lab1`, make `backup` an exact mirror of `~/site`: the same files, and nothing else. Your key is installed for `kim`.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/ssh-lab; su - learner -c "ssh-keygen -q -t ed25519 -N \"\" -f ~/.ssh/id_ed25519; ssh-keyscan lab1 > ~/.ssh/known_hosts 2>/dev/null; rm -rf ~/site; mkdir -p ~/site/css; echo home > ~/site/index.html; echo about > ~/site/about.html; echo body > ~/site/css/main.css"; install -d -m 700 -o kim -g kim /home/kim/.ssh; cp /home/learner/.ssh/id_ed25519.pub /home/kim/.ssh/authorized_keys; chown kim:kim /home/kim/.ssh/authorized_keys; chmod 600 /home/kim/.ssh/authorized_keys; su - kim -c "rm -rf backup; mkdir backup; echo old > backup/index.html; echo gone > backup/old-page.html"' >/dev/null 2>&1
hints:
  - '`rsync -a ~/site/ kim@lab1:backup/` copies the contents; mind the trailing slashes.'
  - '`--delete` removes what the source lacks; try it with `-n` first.'
  - 'A second run with `-n -i` should list nothing.'
checks:
  - name: backup matches the site
    run: |
      lab run 'diff -r /home/learner/site /home/kim/backup >/dev/null 2>&1 && echo same'
    expect: "same"
  - name: the old page is gone
    run: |
      lab run '[ -e /home/kim/backup/old-page.html ] && echo still there || echo gone'
    expect: "gone"
  - name: nothing is left to do
    run: |
      lab run 'su learner -c "cd && rsync -a -n -i --delete -e \"ssh -o BatchMode=yes\" ~/site/ kim@lab1:backup/" 2>&1 | grep -c -v "^\.d"'
    expect: "0"
solution: |
  lab
  rsync -a --delete ~/site/ kim@lab1:backup/
```

```task
id: cf-batch
title: An sftp batch file
goal: |
  On `lab1`, `kim` publishes `report.txt` in their home. Write a batch file `~/fetch.sftp` that, run as `sftp -b ~/fetch.sftp kim@lab1`, fetches `report.txt` into your folder `~/reports`, and run it once. Your key is installed for `kim`.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/ssh-lab; su - learner -c "ssh-keygen -q -t ed25519 -N \"\" -f ~/.ssh/id_ed25519; ssh-keyscan lab1 > ~/.ssh/known_hosts 2>/dev/null; rm -rf ~/reports ~/fetch.sftp; mkdir ~/reports"; install -d -m 700 -o kim -g kim /home/kim/.ssh; cp /home/learner/.ssh/id_ed25519.pub /home/kim/.ssh/authorized_keys; chown kim:kim /home/kim/.ssh/authorized_keys; chmod 600 /home/kim/.ssh/authorized_keys; su - kim -c "echo quarter three > report.txt"' >/dev/null 2>&1
hints:
  - 'One line, `get report.txt /home/learner/reports/`, is a whole batch file.'
  - '`printf` or an editor writes it; `sftp -b FILE kim@lab1` runs it.'
  - 'A path in `get` without a leading `/` is relative to `kim`''s home on the remote side.'
checks:
  - name: the report was fetched
    run: |
      lab run 'cat /home/learner/reports/report.txt 2>/dev/null'
    expect: "quarter three"
  - name: the batch file fetches it again
    run: |
      lab run 'su learner -c "cd && rm -f ~/reports/report.txt; sftp -o BatchMode=yes -b ~/fetch.sftp kim@lab1 >/dev/null 2>&1; cat ~/reports/report.txt" 2>/dev/null'
    expect: "quarter three"
solution: |
  lab
  printf 'get report.txt /home/learner/reports/\n' > ~/fetch.sftp
  sftp -b ~/fetch.sftp kim@lab1
```
