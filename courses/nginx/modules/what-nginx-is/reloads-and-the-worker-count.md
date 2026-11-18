---
id: reloads-and-the-worker-count
title: Reloads and the worker count
summary: "Change how many workers nginx runs and apply it without a restart: worker_processes and auto, what a reload does step by step and how to read it in the error log, why a broken configuration never reaches the workers, and how many workers a server should have. The master stays the same process throughout; only the workers change."
minutes: 35
objectives:
  - Set `worker_processes` to a number or `auto`, and say what `auto` counts
  - Apply a change with `nginx -t` and `nginx -s reload`, and wait for the new workers before checking it
  - Read a reload in the error log, line by line, from the master's `SIGHUP` to the old workers' exit
  - Show that a configuration the master cannot load leaves the old workers serving
  - Work out how many connections nginx can hold from `worker_processes` and `worker_connections`
sources:
  - title: "nginx: Controlling nginx"
    url: https://nginx.org/en/docs/control.html
  - title: "nginx: Beginner's Guide (starting, stopping and reloading)"
    url: https://nginx.org/en/docs/beginners_guide.html
  - title: "nginx: worker_processes"
    url: https://nginx.org/en/docs/ngx_core_module.html#worker_processes
  - title: "nginx: worker_connections"
    url: https://nginx.org/en/docs/ngx_core_module.html#worker_connections
  - title: "The Architecture of Open Source Applications: nginx workers model"
    url: https://aosabook.org/en/v2/nginx.html
resources:
  - title: "nginx: Command-line parameters"
    url: https://nginx.org/en/docs/switches.html
    kind: reference
    note: "Every switch of the nginx binary; [[installing-and-running]] goes through them."
---

## worker_processes

[`worker_processes`](https://nginx.org/en/docs/ngx_core_module.html#worker_processes) sits at the top of `nginx.conf`, in the `main` context:

| Syntax | Default | Context |
| --- | --- | --- |
| `worker_processes number \| auto;` | `worker_processes 1;` | `main` |

"When one is in doubt, setting it to the number of available CPU cores would be a good start (the value "auto" will try to autodetect it)." The stock file says `auto`, so nginx starts one worker per CPU it finds:

```console runnable
$ getconf _NPROCESSORS_ONLN; nproc; grep -n '^worker_processes' /etc/nginx/nginx.conf; ps --ppid "$(cat /run/nginx.pid)" -o pid,args
2
2
3:worker_processes  auto;
    PID COMMAND
   1201 nginx: worker process
   1202 nginx: worker process
```
<!-- capture: getconf, nproc and the number of workers agree; the line number of worker_processes in the stock file -->

- **`getconf _NPROCESSORS_ONLN`** prints the number of CPUs online, which is what `auto` counts: nginx asks the C library for `_SC_NPROCESSORS_ONLN` when it starts.
- **`nproc`** prints the number of CPUs this shell may run on, which is smaller when the process is pinned to some CPUs (a cpuset). Here both are two, and there are two workers.

A configuration file without `worker_processes` would get one worker, the default, however many CPUs the machine has.

## Change it and reload

Four workers. `sed -i` edits the file in place; the pattern matches the line whatever spaces follow the name:

```console runnable
$ sudo sed -i 's/^worker_processes .*/worker_processes 4;/' /etc/nginx/nginx.conf; grep -n '^worker_processes' /etc/nginx/nginx.conf
3:worker_processes 4;

$ ps -o pid,etimes,args --ppid "$(cat /run/nginx.pid)"
    PID ELAPSED COMMAND
   1201     610 nginx: worker process
   1202     610 nginx: worker process
```

The file says four, and nothing changed: nginx read its configuration when it started and does not watch the file. "Changes made in the configuration file will not be applied until the command to reload configuration is sent to nginx or it is restarted" ([Beginner's Guide](https://nginx.org/en/docs/beginners_guide.html)). Test, then reload:

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ m=$(cat /run/nginx.pid); i=0; until [ "$(ps --ppid "$m" -o args= | grep -cx 'nginx: worker process')" -eq 4 ] && [ "$(ps --ppid "$m" -o args= | grep -c 'shutting down')" -eq 0 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; ps -o pid,ppid,etimes,args --forest -C nginx
    PID    PPID ELAPSED COMMAND
   1200       1     615 nginx: master process /usr/sbin/nginx -c /etc/nginx/nginx.conf
   1311    1200       1  \_ nginx: worker process
   1312    1200       1  \_ nginx: worker process
   1313    1200       1  \_ nginx: worker process
   1314    1200       1  \_ nginx: worker process
```
<!-- capture: the master keeps its PID and its ELAPSED; four new workers with a small ELAPSED; no "shutting down" left -->

- **`nginx -t`** reads and checks the whole configuration and exits; **`&&`** runs the reload only if the test passed.
- **`nginx -s reload`** reads the configuration too, to find the `pid` file, then sends the master **`SIGHUP`** and returns at once. It does not wait for the new workers, so the next command waits for them: until there are four workers and none is still `shutting down`, ten seconds at most.
- **The master is the same process**: PID 1200, running for ten minutes. **The workers are all new**: the two old ones are gone and four new ones run. A reload replaces every worker, even if the change had nothing to do with them.

## What a reload does

[Controlling nginx](https://nginx.org/en/docs/control.html) gives the steps: "The master process first checks the syntax validity, then tries to apply new configuration, that is, to open log files and new listen sockets. If this fails, it rolls back changes and continues to work with old configuration. If this succeeds, it starts new worker processes, and sends messages to old worker processes requesting them to shut down gracefully. Old worker processes close listen sockets and continue to service old clients. After all clients are serviced, old worker processes are shut down."

The error log has each step, at `notice`:

```console runnable
$ sed -n '/SIGHUP/,$p' /var/log/nginx/error.log
2026/11/16 10:40:00 [notice] 1200#1200: signal 1 (SIGHUP) received from 1310, reconfiguring
2026/11/16 10:40:00 [notice] 1200#1200: reconfiguring
2026/11/16 10:40:00 [notice] 1200#1200: using the "epoll" event method
2026/11/16 10:40:00 [notice] 1200#1200: start worker processes
2026/11/16 10:40:00 [notice] 1200#1200: start worker process 1311
2026/11/16 10:40:00 [notice] 1200#1200: start worker process 1312
2026/11/16 10:40:00 [notice] 1200#1200: start worker process 1313
2026/11/16 10:40:00 [notice] 1200#1200: start worker process 1314
2026/11/16 10:40:00 [notice] 1201#1201: gracefully shutting down
2026/11/16 10:40:00 [notice] 1202#1202: gracefully shutting down
2026/11/16 10:40:00 [notice] 1201#1201: exiting
2026/11/16 10:40:00 [notice] 1202#1202: exiting
2026/11/16 10:40:00 [notice] 1201#1201: exit
2026/11/16 10:40:00 [notice] 1202#1202: exit
2026/11/16 10:40:00 [notice] 1200#1200: signal 17 (SIGCHLD) received from 1202
2026/11/16 10:40:00 [notice] 1200#1200: worker process 1201 exited with code 0
2026/11/16 10:40:00 [notice] 1200#1200: worker process 1202 exited with code 0
2026/11/16 10:40:00 [notice] 1200#1200: signal 29 (SIGIO) received
```
<!-- capture: the lines of one reload from 2 to 4 workers; their order may interleave differently -->

`sed -n '/SIGHUP/,$p'` prints the log from the first line that mentions `SIGHUP` to the end: this reload and nothing before it.

| Line | Process | Step |
| --- | --- | --- |
| `signal 1 (SIGHUP) received from 1310, reconfiguring` | master | The signal, from 1310, the short-lived `nginx -s reload` process |
| `reconfiguring` | master | It reads and parses the files again, and opens new log files and listen sockets |
| `using the "epoll" event method` | master | The new configuration's way of waiting on sockets, the next lesson's subject |
| `start worker processes`, `start worker process 1311` ... | master | It forks the new workers, one line each |
| `gracefully shutting down` | each old worker | It closed its listening socket and accepts nothing new; its title becomes `worker process is shutting down` |
| `exiting`, `exit` | each old worker | No request left to finish: it ends |
| `SIGCHLD`, `worker process 1201 exited with code 0` | master | It collects each old worker; code 0 is a normal end |
| `SIGIO` | master | The old workers' ends of their channels closed |

Here the old workers had nothing to finish and left in the same second. A worker busy sending a large file goes on until it has sent it, and [[reloads-and-upgrades]] watches one do so and caps the wait with `worker_shutdown_timeout`. No connection is refused at any point: the listening socket stays open in the master, and the new workers take it over.

## A configuration the master cannot load

`nginx -s reload` checks the files before it signals, so a broken file stops it there:

```console runnable
$ echo 'lab_bogus on;' | sudo tee /etc/nginx/conf.d/broken.conf
lab_bogus on;

$ sudo nginx -s reload; echo "exit $?"
nginx: [emerg] unknown directive "lab_bogus" in /etc/nginx/conf.d/broken.conf:1
exit 1
```

**`[emerg]`**, the highest level, is a configuration nginx cannot run with; the message names the file and the line. No signal was sent. A `SIGHUP` that comes some other way, from `kill`, a script or a service manager, reaches the master anyway, and this is where the rollback the docs describe shows:

```console runnable
$ mkdir -p ~/lab; m=$(cat /run/nginx.pid); ps --ppid "$m" -o pid= | sort > ~/lab/before.txt; sudo kill -HUP "$m"; i=0; until grep -q "$m#$m: unknown directive \"lab_bogus\"" /var/log/nginx/error.log || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done; tail -n 3 /var/log/nginx/error.log; ps --ppid "$m" -o pid= | sort | diff ~/lab/before.txt - && echo "same workers"
2026/11/16 10:42:00 [notice] 1200#1200: signal 1 (SIGHUP) received from 1330, reconfiguring
2026/11/16 10:42:00 [notice] 1200#1200: reconfiguring
2026/11/16 10:42:00 [emerg] 1200#1200: unknown directive "lab_bogus" in /etc/nginx/conf.d/broken.conf:1
same workers

$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://localhost/; sudo rm /etc/nginx/conf.d/broken.conf; sudo nginx -t
200
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```
<!-- capture: the master logs the emerg under its own PID, starts no worker, and the worker list is unchanged -->

- **`kill -HUP "$m"`** sends the same signal `nginx -s reload` would have, without the check.
- The master logged the error under **its own PID**, `1200#1200`, started no worker and kept the old ones, which `diff` found unchanged (`diff` prints nothing and succeeds when two lists are the same). nginx went on answering with the configuration it had.
- Removing the file puts the files back in agreement with what runs; no reload is needed, since the running configuration never had the bad line.

A broken file never takes nginx down on a reload. It does on a **restart**: a stopped nginx that cannot parse its files does not start. Test before every reload or restart, and in scripts use `nginx -t && nginx -s reload`, never the reload alone.

## How many workers

| Setting | When | Why |
| --- | --- | --- |
| `auto`, one per CPU | The default answer | Each worker is one thread: one per core keeps every core busy with no two workers fighting for one |
| More than the CPUs | Rarely, when workers may block on disk | AOSA: for loads heavy on disk, such as much proxying or varied content, "one and a half to two times the number of cores"; today `aio threads` moves the blocking reads off the worker instead, as the next lesson shows |
| Fewer than the CPUs | A small server sharing its machine, a container limited to fewer CPUs than it sees | Each worker you start may take a whole core under load |
| `1` | Debugging, or watching one worker's loop | Every connection in one process |

For load that is CPU-bound, TCP/IP handling, TLS, compression, the AOSA chapter says "the number of nginx workers should match the number of CPU cores". In a container, `auto` counts the CPUs online, not a CPU quota or a cpuset set on the container: a container given half a CPU on a 64-core host would start 64 workers, so set the number.

### How many connections

Each worker can hold at most [`worker_connections`](https://nginx.org/en/docs/ngx_core_module.html#worker_connections) at once:

| Syntax | Default | Context |
| --- | --- | --- |
| `worker_connections number;` | `worker_connections 512;` | `events` |

"This number includes all connections (e.g. connections with proxied servers, among others), not only connections with clients." The stock file sets 1024, so this node with four workers can hold 4 x 1024 = 4096 connections. As a reverse proxy, each request in flight uses two, the client's and the one to the back end, so about 2048 clients. The connections also cannot exceed the open-file limit of the worker process; [[performance-tuning]] raises both and measures what they buy.

```mistakes
- **Editing nginx.conf and expecting a change.** Nothing happens until a reload or a restart.
- **Checking a reload's effect the moment `nginx -s reload` returns.** The new workers start a moment later; wait for them.
- **Restarting to apply a change.** A reload applies it without dropping connections; a restart refuses them while nginx is down, and fails outright if the files are broken.
- **Trusting `auto` in a container with a CPU quota.** It counts the CPUs online, not the quota or the cpuset.
- **Counting worker_connections as clients behind a proxy.** Each proxied request takes two.
```

## Practice

```quiz
id: rw-master
question: After a successful reload, which processes are new?
options:
  - All of them, the master included
  - text: The workers; the master keeps its PID
    correct: true
  - Only the workers whose configuration changed
  - None; the workers read the new configuration in place
explain: The master forks a new set of workers with the new configuration and tells the old ones to finish.
```

```quiz
id: rw-rollback
question: "The master gets SIGHUP and the new configuration has an unknown directive. What happens?"
options:
  - nginx stops
  - The workers stop accepting connections until the file is fixed
  - text: The master logs an emerg, keeps the old configuration and the old workers
    correct: true
  - The master loads the parts it understood
explain: '"If this fails, it rolls back changes and continues to work with old configuration."'
```

```quiz
id: rw-capacity
question: nginx runs 4 workers with worker_connections 1024, as a reverse proxy. About how many clients can it serve at once?
options:
  - "1024"
  - text: About 2048
    correct: true
    why: 4096 connections in all, and each proxied request uses one to the client and one to the back end.
  - "4096"
  - "8192"
explain: worker_connections counts every connection, back ends included.
```

```task
id: rw-three
title: Three workers, same master
goal: |
  Make nginx run exactly three workers, without restarting it: the master must keep its PID. When you check, no old worker is left shutting down.
setup: |
  mkdir -p /home/learner/lab
  cat /run/nginx.pid > /home/learner/lab/.master
hints:
  - "`sudo sed -i 's/^worker_processes .*/worker_processes 3;/' /etc/nginx/nginx.conf`"
  - "`sudo nginx -t && sudo nginx -s reload`, then give the new workers a moment."
checks:
  - name: nginx.conf asks for three workers
    run: sudo nginx -T 2>/dev/null | grep -E '^\s*worker_processes'
    match: '\s*worker_processes\s+3;'
  - name: Three workers run, none shutting down
    run: |
      m=$(cat /run/nginx.pid)
      echo "$(ps --ppid "$m" -o args= | grep -cx 'nginx: worker process') workers, $(ps --ppid "$m" -o args= | grep -c 'shutting down') shutting down"
    expect: 3 workers, 0 shutting down
    within: 30
  - name: The master is the one that was running before
    run: |
      [ "$(cat /run/nginx.pid)" = "$(cat /home/learner/lab/.master)" ] && echo same || echo "the master is now $(cat /run/nginx.pid), it was $(cat /home/learner/lab/.master): reload instead of restarting"
    expect: same
solution: |
  sudo sed -i 's/^worker_processes .*/worker_processes 3;/' /etc/nginx/nginx.conf
  sudo nginx -t && sudo nginx -s reload
```

```task
id: rw-refused
title: A reload the master refuses
goal: |
  Put a directive nginx does not know, `lab_broken on;`, in `/etc/nginx/conf.d/broken.conf`, and send the master `SIGHUP` with `kill`. When the master has refused it, remove the file. Leave the workers that were running alone: do not reload again.
setup: |
  mkdir -p /home/learner/lab
  m=$(cat /run/nginx.pid); i=0
  until [ "$(ps --ppid "$m" -o args= | grep -c 'shutting down')" -eq 0 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
  ps --ppid "$m" -o pid= | tr -d ' ' | sort > /home/learner/lab/.workers
  sudo rm -f /etc/nginx/conf.d/broken.conf
hints:
  - "`echo 'lab_broken on;' | sudo tee /etc/nginx/conf.d/broken.conf`"
  - "`sudo kill -HUP \"$(cat /run/nginx.pid)\"`, then look at the end of `/var/log/nginx/error.log`."
checks:
  - name: The master refused the configuration
    run: |
      m=$(cat /run/nginx.pid)
      grep -q "\[emerg\] $m#$m: unknown directive \"lab_broken\"" /var/log/nginx/error.log && echo refused || echo "the master logged no emerg about lab_broken"
    expect: refused
    within: 20
  - name: The same workers still run
    run: |
      ps --ppid "$(cat /run/nginx.pid)" -o pid= | tr -d ' ' | sort | diff /home/learner/lab/.workers - > /dev/null && echo same || echo "the workers changed: was a reload done after the refusal?"
    expect: same
  - name: broken.conf is gone and the files test clean
    run: |
      [ -e /etc/nginx/conf.d/broken.conf ] && echo "broken.conf is still there" || sudo nginx -t 2>&1 | tail -n 1
    expect: "nginx: configuration file /etc/nginx/nginx.conf test is successful"
solution: |
  echo 'lab_broken on;' | sudo tee /etc/nginx/conf.d/broken.conf
  sudo kill -HUP "$(cat /run/nginx.pid)"
  i=0; until grep -q 'unknown directive "lab_broken"' /var/log/nginx/error.log || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done
  sudo rm /etc/nginx/conf.d/broken.conf
```
