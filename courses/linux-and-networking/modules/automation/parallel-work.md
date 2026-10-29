---
id: parallel-work
title: Parallel work
summary: "Run several jobs at once from a script, and know how each one ended. Start jobs in the background with &, keep their PIDs from $!, wait for all of them or for one, collect each one's exit status, keep their output apart, keep no more than a few running with wait -n or xargs -P, read xargs's own exit status, and stop the jobs when the script is stopped."
minutes: 45
objectives:
  - Start jobs in the background with `&`, keep each one's PID from `$!`, and wait for them with `wait`
  - Say why `wait` with no arguments hides a failure, and collect every job's exit status with `wait PID`
  - Keep the output of jobs that run at once apart, with a file for each
  - Keep at most N jobs running, with `wait -n` in a script and with `xargs -P`, and read the statuses `xargs` exits with
  - Stop a script's background jobs when the script is stopped, with a `trap` on `EXIT`
sources:
  - title: "bash(1): wait, jobs and $!"
    url: https://manpages.debian.org/unstable/bash/bash.1.en.html
  - title: "xargs(1)"
    url: https://man7.org/linux/man-pages/man1/xargs.1.html
  - title: "nproc(1)"
    url: https://man7.org/linux/man-pages/man1/nproc.1.html
resources:
  - title: "Greg's wiki: ProcessManagement"
    url: https://mywiki.wooledge.org/ProcessManagement
    kind: docs
    note: "Background jobs, waiting, and the ways scripts lose track of their children, with the fixes."
---

## One after another, or all at once

A nightly script that backs up five databases, or checks twenty servers, spends most of its time waiting: for a disk, for the network, for another machine to answer. Run one job after another, and the waits add up. Run them at once, and the script takes as long as the slowest one.

This lesson works in the node. Make a folder, and a job to run, that works for a number of seconds and exits with the status you give it:

```console runnable
$ mkdir -p ~/lab/automation/parallel-work; cd ~/lab/automation/parallel-work
```

```sh runnable
cat > work.sh <<'EOF'
#!/bin/bash
# work.sh NAME SECONDS STATUS: works for SECONDS, says when it starts and ends, and exits with STATUS
echo "$(date +%T) $1 start"
sleep "$2"
echo "$(date +%T) $1 end, status $3"
exit "$3"
EOF
chmod +x work.sh
```

Three jobs, one after another. **`time`** runs a command and prints how long it took: `real` is the time on the clock.

```console runnable
$ time { ./work.sh a 2 0; ./work.sh b 2 0; ./work.sh c 2 0; }
19:44:37 a start
19:44:39 a end, status 0
19:44:39 b start
19:44:41 b end, status 0
19:44:41 c start
19:44:43 c end, status 0

real	0m6.019s
user	0m0.003s
sys	0m0.013s
```

Six seconds, two for each. `user` and `sys` are the time the processor spent on them, nearly none: they were waiting.

## `&` and `wait`

A command with **`&`** after it runs in the background: the shell starts it and goes on at once, without waiting for it to end. **`wait`** waits for the background jobs the shell started. In a script:

```sh runnable
cat > all.sh <<'EOF'
#!/bin/bash
# all.sh: three jobs at once, then waits for them
./work.sh a 2 0 &
./work.sh b 3 1 &
./work.sh c 1 0 &
wait
echo "all done, status $?"
EOF
chmod +x all.sh
```

```console runnable
$ time ./all.sh
19:44:47 b start
19:44:47 a start
19:44:47 c start
19:44:48 c end, status 0
19:44:49 a end, status 0
19:44:50 b end, status 1
all done, status 0

real	0m3.006s
user	0m0.004s
sys	0m0.011s
```

- **All three started in the same second**, in no fixed order: here `b` printed first, though the script starts `a` first. The script took three seconds, as long as `b`, the slowest.
- **They ended in their own order**, `c` first. Jobs that run at once finish when they finish.
- **`wait` with no arguments returned 0**, though `b` failed with status 1. It waits for every job, and its own status is always 0. A script that runs jobs this way never learns that one failed.

## Every job's status

**`$!`** holds the PID of the last job started with `&`. Keep each one, and **`wait PID`** waits for that job, and returns its exit status:

```sh runnable
cat > statuses.sh <<'EOF'
#!/bin/bash
# statuses.sh: three jobs at once; reports how each one ended, in the order they started,
# and exits with status 1 if any failed
names=(a b c)
secs=(2 3 1)
codes=(0 1 0)
pids=()
for i in 0 1 2; do
  ./work.sh "${names[i]}" "${secs[i]}" "${codes[i]}" > "${names[i]}.out" &
  pids+=("$!")
done
failed=0
for i in 0 1 2; do
  if wait "${pids[i]}"; then
    echo "${names[i]}: ok"
  else
    echo "${names[i]}: failed, status $?"
    failed=1
  fi
done
exit "$failed"
EOF
chmod +x statuses.sh
```

```console runnable
$ ./statuses.sh; echo "status $?"
a: ok
b: failed, status 1
c: ok
status 1

$ cat a.out b.out c.out
19:44:57 a start
19:44:59 a end, status 0
19:44:57 b start
19:45:00 b end, status 1
19:44:57 c start
19:44:58 c end, status 0
```

- **`pids+=("$!")`** adds each PID to an array, from [[scripting-in-depth]], right after its `&`. `$!` changes with every job, so it is saved at once.
- **`wait "${pids[i]}"`** waits for that one job. A job that has already ended still has its status kept for the shell, so waiting for `c` after it ended returns its status at once.
- **`$?` at the top of `else`** is the status of the command `if` tested, `wait`, which is the job's status.
- **Each job writes to a file of its own**, `a.out`, `b.out` and `c.out`. Jobs that print to one terminal at once mix their lines, and you could not tell which job printed what. The files keep them apart, and `cat` shows them in order.

`wait` for a PID that is not a child of this shell fails, with status 127:

```console runnable
$ wait 1; echo "status $?"
bash: wait: pid 1 is not a child of this shell
status 127
```

## A few at a time

Starting every job at once is fine for three. For three hundred, it overloads the machine, or the server they all talk to. Keep a few running, and start the next when one ends. **`wait -n`** waits for the next job to end, whichever it is, and returns its status:

```sh runnable
printf '%s\n' a b c d e f > names.txt
cat > limit.sh <<'EOF'
#!/bin/bash
# limit.sh: a job for each name in names.txt, two at a time
running=0
while read -r name; do
  if [ "$running" -ge 2 ]; then
    wait -n
    running=$((running - 1))
  fi
  ./work.sh "$name" 1 0 < /dev/null &
  running=$((running + 1))
done < names.txt
wait
EOF
chmod +x limit.sh
```

```console runnable
$ time ./limit.sh
19:45:05 a start
19:45:05 b start
19:45:06 b end, status 0
19:45:06 a end, status 0
19:45:06 c start
19:45:06 d start
19:45:07 d end, status 0
19:45:07 c end, status 0
19:45:08 e start
19:45:08 f start
19:45:09 e end, status 0
19:45:09 f end, status 0

real	0m3.018s
user	0m0.008s
sys	0m0.016s
```

- **Two ran at a time**: six jobs of a second each, in three seconds.
- **`running`** counts the jobs started and not yet waited for. When it reaches 2, `wait -n` waits for one to end before the next starts.
- **`< /dev/null`** gives each job an empty input. The loop reads `names.txt` on standard input, and a job started inside it would have the same input, and could read the names meant for the loop.

`wait -n -p VAR` also puts the PID of the job that ended in `VAR`, so that a script can say which one it was.

### `xargs -P`

**`xargs`**, from [[text-processing]], runs a command for the lines it reads. **`-P N`** runs up to `N` of those commands at once:

```console runnable
$ time xargs -P 2 -I{} ./work.sh {} 1 0 < names.txt
19:45:09 b start
19:45:09 a start
19:45:10 b end, status 0
19:45:10 a end, status 0
19:45:10 c start
19:45:10 d start
19:45:11 d end, status 0
19:45:11 c end, status 0
19:45:11 e start
19:45:11 f start
19:45:12 e end, status 0
19:45:12 f end, status 0

real	0m3.025s
user	0m0.011s
sys	0m0.027s
```

The same work as `limit.sh`, in one line. **`-I{}`** runs the command once per line, with the line in place of `{}`. Without `-I`, give `-n 1` for one argument per command: with neither, `xargs` puts every name on one command line, and there is only one command to run. `-P 0` runs as many at once as there are lines.

**`nproc`** prints how many processors the machine has, the usual `N` for work that keeps a processor busy, such as compressing files. Make six logs, and compress them, as many at once as there are processors:

```console runnable
$ nproc
4

$ mkdir -p logs; for n in 1 2 3 4 5 6; do seq 300000 > logs/app$n.log; done

$ find logs -name '*.log' -print0 | xargs -0 -P "$(nproc)" -n 1 gzip

$ ls logs
app1.log.gz  app2.log.gz  app3.log.gz  app4.log.gz  app5.log.gz  app6.log.gz
```

`find -print0` and `xargs -0`, from [[text-processing]], pass the names with a NUL byte between them, so that a name with a space in it stays whole. `gzip` replaces each file with a compressed `.gz`.

For work that waits on a network, `N` can be higher than `nproc`: the jobs spend their time waiting, not computing.

`xargs`'s own exit status says whether any command failed, though not which:

```console runnable
$ printf '%s\n' 0 1 0 | xargs -P 3 -I{} ./work.sh job 1 {} > /dev/null; echo "status $?"
status 123
```

| `xargs` exits with | When |
|---|---|
| 0 | every command exited with 0 |
| 123 | a command exited with a status from 1 to 125 |
| 124 | a command exited with 255; `xargs` starts no more |
| 125 | a command was killed by a signal |
| 126 | the command cannot be run |
| 127 | the command is not found |

To know which job failed, have each one write its name and status to a file of its own, as `statuses.sh` did, or to a log with `logger`, as the next lesson shows.

## When the script is stopped

Press **Ctrl+C** on a script that is waiting for its jobs, and the script stops. Its jobs may not:

```sh runnable
cat > long.sh <<'EOF'
#!/bin/bash
# long.sh: three jobs of a minute each, at once
for _ in 1 2 3; do
  sleep 61 &
done
wait
EOF
chmod +x long.sh
```

The loop's variable is **`_`**, the name for one the body never reads: ShellCheck, from [[scripting-in-depth]], warns about a variable that is set and never used, and leaves `_` alone.

Run it, and press **Ctrl+C** after a second:

```console runnable
$ ./long.sh
^C

$ pgrep -c -f 'sleep 61'
3
```

The script is gone, and its three `sleep`s still run. In a script, Bash starts a background job with Ctrl+C's signal, `INT`, ignored, so that the job runs on whatever happens to the script. A job left like this keeps working, writing, or holding a lock, with no script to wait for it. Stop them:

```console runnable
$ pkill -f 'sleep 61'
```

A **`trap`** on `EXIT`, from [[scripting-in-depth]], stops them when the script ends, however it ends. **`jobs -p`** prints the PIDs of the shell's jobs that are still running:

```sh runnable
cat > long.sh <<'EOF'
#!/bin/bash
# long.sh: three jobs of a minute each, at once; stops them if the script is stopped
trap 'kill $(jobs -p) 2>/dev/null' EXIT
for _ in 1 2 3; do
  sleep 61 &
done
wait
EOF
```

```console runnable
$ ./long.sh
^C

$ pgrep -c -f 'sleep 61'
0
```

When every job has ended, `jobs -p` prints nothing, and `kill` with no PIDs fails; `2>/dev/null` hides its complaint.

## Leave the folder

```console runnable
$ cd
```

## The commands in this lesson

| Command | What it does |
|---|---|
| `COMMAND &` | run `COMMAND` in the background, and go on at once |
| `$!` | the PID of the last background job |
| `wait` | wait for every background job; its status is 0 |
| `wait PID` | wait for one job, with that job's exit status |
| `wait -n` | wait for the next job to end, with its status |
| `wait -n -p VAR` | the same, with the job's PID in `VAR` |
| `jobs -p` | the PIDs of the jobs still running |
| `time COMMAND` | run `COMMAND`, and print how long it took |
| `xargs -P N -I{} COMMAND {}` | run `COMMAND` for each line, `N` at a time |
| `xargs -P N -n 1 COMMAND` | the same, one argument per command |
| `nproc` | the number of processors |
| `trap 'kill $(jobs -p) 2>/dev/null' EXIT` | stop the script's jobs when it ends |

```quiz
id: pw-wait-status
question: "A script runs `backup a & backup b & wait; echo $?`, and `backup b` fails with status 2. What does it print?"
options:
  - "2"
  - text: "0"
    correct: true
  - "1"
explanation: "`wait` with no arguments waits for every job, and its own status is 0 whatever the jobs did. Keep each PID from `$!` and `wait` for each one to get its status."
```

```quiz
id: pw-bang
question: "Why does a script save `$!` right after each `&`?"
options:
  - "`$!` is cleared when it is read"
  - text: "`$!` is the PID of the last background job, so the next `&` replaces it"
    correct: true
  - "`wait` needs the PIDs in the order they were started"
explanation: "Each background job sets `$!` to its own PID. Save it at once, in a variable or an array, to `wait` for that job later."
```

```quiz
id: pw-xargs-n
question: "`ls *.log | xargs -P 4 gzip` runs how many gzip commands at once, for twelve files?"
options:
  - "Four"
  - "Twelve"
  - text: "One: with no -n or -L, xargs puts all twelve names on one command line"
    correct: true
explanation: "`-P` runs up to four commands at once, but `xargs` makes as few commands as it can. Add `-n 1`, or a few names per command with `-n 3`."
```

```quiz
id: pw-xargs-123
question: "`xargs -P 4 -n 1 ./check < hosts.txt` exits with status 123. What does that say?"
options:
  - text: "At least one ./check exited with a status from 1 to 125"
    correct: true
  - "123 hosts failed"
  - "./check was not found"
explanation: "123 means one or more commands failed, without saying which. 127 would be a command that was not found."
```

```quiz
id: pw-ctrl-c
question: "You stop a script with Ctrl+C while it waits for jobs it started with `&`. Without a trap, what happens to the jobs?"
options:
  - "They stop with the script"
  - text: "They keep running, because Bash started them with INT ignored"
    correct: true
  - "They stop when they next print something"
explanation: "In a script, background jobs ignore Ctrl+C's signal. A `trap 'kill $(jobs -p) 2>/dev/null' EXIT` stops them when the script ends."
```

```mistakes
- **`wait` alone, and its status trusted.** It is 0 whatever the jobs did. Keep the PIDs and `wait` for each.
- **`$!` read later.** The next `&` has replaced it. Save it right after the job starts.
- **Jobs at once printing to one place.** Their lines mix. Give each job a file of its own.
- **Every job at once.** Three hundred jobs at once overload the machine, or the server they talk to. Keep a few running with `wait -n` or `xargs -P`.
- **`xargs -P` without `-n` or `-I`.** One command gets every argument, and nothing runs in parallel.
- **A job in a `while read` loop reading standard input.** It reads the loop's lines. Give it `< /dev/null`.
- **No trap for the jobs.** Ctrl+C stops the script and leaves its jobs running. Kill them on `EXIT`.
```

## Practice

These tasks work in the node, in `~/lab/automation/parallel-work`. Each one's setup puts a job there for your script to run.

```task
id: pw-all-hosts
title: Every host, at once
goal: |
  `~/lab/automation/parallel-work/hosts.txt` lists four hosts, one a line, and `./ping-host.sh HOST` checks one: it takes two seconds, and exits with status 0 when the host answers. Write `~/lab/automation/parallel-work/check-hosts.sh`, a Bash script that checks all four at once, then prints a line for each host in the order of `hosts.txt`: `HOST up` or `HOST down`. It exits with status 1 if any host is down, and with 0 if all are up, and takes less than four seconds.
setup: |
  mkdir -p /home/learner/lab/automation/parallel-work
  cd /home/learner/lab/automation/parallel-work
  rm -f check-hosts.sh
  printf '%s\n' web1 db1 web2 cache1 > hosts.txt
  printf '%s\n' '#!/bin/bash' '# ping-host.sh HOST: checks HOST, slowly; the hosts in down.txt do not answer' 'sleep 2' 'cd "$(dirname "$0")" || exit 2' 'if grep -qxF -- "$1" down.txt 2>/dev/null; then exit 1; fi' 'exit 0' > ping-host.sh
  chmod 755 ping-host.sh
  printf '%s\n' db1 > down.txt
hints:
  - 'Start each check with `&`, and save its PID from `$!` in an array, in the order of `hosts.txt`.'
  - 'Then `wait` for each PID in turn: `wait PID` returns that check''s status.'
checks:
  - name: with db1 down, it prints each host in order and exits with status 1, in under four seconds
    run: |
      cd /home/learner/lab/automation/parallel-work
      printf '%s\n' db1 > down.txt
      s=$(date +%s)
      out=$(bash check-hosts.sh 2>&1)
      st=$?
      e=$(date +%s)
      echo "$out"
      echo "status $st"
      if [ $((e - s)) -lt 4 ]; then echo "in under four seconds"; else echo "took $((e - s)) s"; fi
    expect: |
      web1 up
      db1 down
      web2 up
      cache1 up
      status 1
      in under four seconds
  - name: with every host up, it exits with status 0
    run: |
      cd /home/learner/lab/automation/parallel-work
      : > down.txt
      bash check-hosts.sh > /dev/null 2>&1
      echo "status $?"
      printf '%s\n' db1 > down.txt
    expect: status 0
solution: |
  cd ~/lab/automation/parallel-work
  cat > check-hosts.sh <<'EOF'
  #!/bin/bash
  # check-hosts.sh: checks every host in hosts.txt at once, and reports them in order
  cd "$(dirname "$0")" || exit 2
  mapfile -t hosts < hosts.txt
  pids=()
  for h in "${hosts[@]}"; do
    ./ping-host.sh "$h" &
    pids+=("$!")
  done
  failed=0
  for i in "${!hosts[@]}"; do
    if wait "${pids[i]}"; then
      echo "${hosts[i]} up"
    else
      echo "${hosts[i]} down"
      failed=1
    fi
  done
  exit "$failed"
  EOF
  chmod +x check-hosts.sh
```

```task
id: pw-three-at-once
title: Three at a time
goal: |
  `~/lab/automation/parallel-work/jobs.txt` lists nine names, and `./job.sh NAME` does one name's work in a second, noting in `jobs.log` when it starts and ends. Write `~/lab/automation/parallel-work/run-jobs.sh`, a Bash script that runs `./job.sh` once for each name in `jobs.txt`, three at a time and never more, and returns when all nine have ended.
setup: |
  mkdir -p /home/learner/lab/automation/parallel-work
  cd /home/learner/lab/automation/parallel-work
  rm -f run-jobs.sh jobs.log
  printf '%s\n' j1 j2 j3 j4 j5 j6 j7 j8 j9 > jobs.txt
  printf '%s\n' '#!/bin/bash' '# job.sh NAME: does the work for NAME, and notes its start and end in jobs.log' 'cd "$(dirname "$0")" || exit 2' 'echo "+ $1" >> jobs.log' 'sleep 1' 'echo "- $1" >> jobs.log' > job.sh
  chmod 755 job.sh
hints:
  - '`xargs -P 3` runs up to three commands at once. Give it `-n 1` or `-I{}` so that each name is a command of its own.'
  - 'Or count the jobs running in a loop, and `wait -n` when there are three.'
checks:
  - name: each name ran once, and every job had ended when run-jobs.sh returned
    run: |
      cd /home/learner/lab/automation/parallel-work
      rm -f jobs.log
      bash run-jobs.sh > /dev/null 2>&1
      echo "$(grep -c '^+ ' jobs.log) started, $(grep -c '^- ' jobs.log) ended, $(grep '^+ ' jobs.log | sort -u | wc -l) names"
    expect: 9 started, 9 ended, 9 names
  - name: three ran at a time, and never more
    run: |
      cd /home/learner/lab/automation/parallel-work
      awk '/^\+/ { n++; if (n > m) m = n } /^-/ { n-- } END { print "most at once: " m }' jobs.log
    expect: "most at once: 3"
solution: |
  cd ~/lab/automation/parallel-work
  cat > run-jobs.sh <<'EOF'
  #!/bin/bash
  # run-jobs.sh: runs job.sh for each name in jobs.txt, three at a time
  cd "$(dirname "$0")" || exit 2
  xargs -P 3 -n 1 ./job.sh < jobs.txt
  EOF
  chmod +x run-jobs.sh
```
