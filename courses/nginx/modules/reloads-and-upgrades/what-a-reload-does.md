---
id: what-a-reload-does
title: "What a reload does, and when it fails"
summary: "A reload is a request to the master, not a command that waits: nginx -s reload returns before anything changes, and a reload the master refuses says so only in the error log. Follow a reload through the steps the master takes, see which failures nginx -t catches and which only the reload finds (a port another program holds, a certificate that went missing), learn why every check after a reload polls with a bound, and write a reload script that waits for the new workers and reports a refusal."
minutes: 40
objectives:
  - "List the steps a reload takes in the master, and what each one can fail on"
  - "Show that `nginx -s reload` returns before the new workers serve, and poll for the change with a bound"
  - "Tell the failures `nginx -t` catches from those only a reload finds, such as a port another program holds"
  - "Read a refused reload in the error log: the bind retries, `still could not bind()`, a certificate that cannot be loaded"
  - "Write a reload script that tests, reloads, waits for the new workers, and fails when the master refused"
sources:
  - title: "nginx: Controlling nginx"
    url: https://nginx.org/en/docs/control.html
  - title: "nginx: Command-line parameters"
    url: https://nginx.org/en/docs/switches.html
  - title: "nginx source: src/core/ngx_cycle.c (ngx_init_cycle, the steps of a reload)"
    url: https://github.com/nginx/nginx/blob/master/src/core/ngx_cycle.c
  - title: "nginx source: src/core/ngx_connection.c (bind and its five tries)"
    url: https://github.com/nginx/nginx/blob/master/src/core/ngx_connection.c
  - title: "nginx source: src/os/unix/ngx_process_cycle.c (the master's loop)"
    url: https://github.com/nginx/nginx/blob/master/src/os/unix/ngx_process_cycle.c
  - title: "pkg-oss: the init script (debian/nginx.init.in)"
    url: https://github.com/nginx/pkg-oss/blob/master/debian/debian/nginx.init.in
resources:
  - title: "nginx source: src/event/ngx_event_openssl.c (cannot load certificate)"
    url: https://github.com/nginx/nginx/blob/master/src/event/ngx_event_openssl.c
    kind: reference
    note: "Where the certificate errors a refused reload logs come from."
---

## Where this module starts

[[what-nginx-is]] followed one reload through the error log: the `SIGHUP`, new workers, the old ones leaving, and a broken file that the master refused while the old workers went on. [[installing-and-running]] showed the signals, `nginx -s`, the pid file and a graceful `quit` letting a download finish. This module is about doing all that on a server in service:

| Lesson | Question |
| --- | --- |
| This one | When is a reload done, and how do you know it failed? |
| What survives a reload | Which state the new workers inherit and which starts over |
| Old workers and shutdown | How long old workers live, and how QUIC changes the story |
| Binary upgrade | Replacing the nginx program itself with no lost connection |
| Rolling back an upgrade | Going back when the new program misbehaves |
| Zero-downtime deploys | A deploy loop, the control API, draining, and how other servers do it |

Every lesson here reloads the system nginx many times; only one step, turning on `quic_bpf`, needs a restart.

## The steps of a reload

[Controlling nginx](https://nginx.org/en/docs/control.html) gives the outline: "The master process first checks the syntax validity, then tries to apply new configuration, that is, to open log files and new listen sockets. If this fails, it rolls back changes and continues to work with old configuration. If this succeeds, it starts new worker processes, and sends messages to old worker processes requesting them to shut down gracefully."

The source, `ngx_init_cycle()` in `src/core/ngx_cycle.c`, does it in this order:

| Step | Done by | Can fail on |
| --- | --- | --- |
| 1. `nginx -s reload` reads the files, finds `pid`, reads the PID and sends `SIGHUP` | the short-lived `nginx -s` process | a syntax error (nothing is sent), a missing or stale pid file |
| 2. Parse every file again, loading certificates and keys as it goes | master | syntax, unknown directives, bad values, a certificate or key it cannot read |
| 3. Create the paths the configuration names (temp and cache folders) | master | permissions |
| 4. Open every log file, then switch to the new error log | master | a folder that does not exist, permissions |
| 5. Shared memory zones: keep each one whose name, kind and size are unchanged, create the others | master | a zone whose contents do not fit the new configuration (the next lesson) |
| 6. Listening sockets: keep the ones that did not change, `bind()` the new ones | master | an address this machine does not have, a port another program holds |
| 7. Start the new workers, wait 100 ms, tell the old workers to shut down gracefully | master | almost nothing |
| 8. Old workers close their listening sockets, finish their requests and exit | old workers | nothing, but it can take a long time (the third lesson) |

A failure anywhere in steps 2 to 6 makes the master throw the half-built configuration away and keep the running one. It writes the reason to the error log, usually at `emerg`, and nothing else: there is no line that says "reload failed". A reload that worked is the line `start worker processes` after `reconfiguring`.

## A reload returns before it happens

A server that answers with a version marker shows when the new configuration takes over:

```sh runnable
sudo tee /etc/nginx/conf.d/marker.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name example.test;
    return 200 "v1\n";
}
EOF
sudo nginx -t && sudo nginx -s reload
```

```console runnable
$ i=0; until [ "$(curl -sS -m 2 http://example.test/)" = v1 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://example.test/
v1
```

Now change it to `v2`, reload, and ask twenty times straight away:

```console runnable
$ sudo sed -i 's/v1/v2/' /etc/nginx/conf.d/marker.conf; sudo nginx -s reload; for i in $(seq 20); do curl -sS -m 10 http://example.test/; done | uniq -c
      3 v1
     17 v2
```
<!-- capture: the split between v1 and v2 varies from run to run; some runs show only v2 -->

- **`nginx -s reload`** sent `SIGHUP` and exited at once. The master then parsed the files, started new workers, waited 100 ms and only then told the old workers to stop.
- During that time **the old workers still accept connections**, and they answer with the configuration they were started with: the first requests got `v1`.
- **`uniq -c`** counts each run of identical lines. How many `v1` answers you get depends on how fast the machine parses the files; run it again and the split changes, and sometimes every answer is already `v2`.

A check that runs the moment the reload returns is a race. Sometimes it passes, sometimes it fails, and it passes on a fast laptop and fails on a loaded server. So:

**A check after a reload polls for the change, with a bound, and prints what it saw when it gives up.** Never a fixed `sleep`: too short fails on a busy machine, too long wastes every run.

```console runnable
$ sudo sed -i 's/v2/v3/' /etc/nginx/conf.d/marker.conf; sudo nginx -s reload; i=0; until [ "$(curl -sS -m 2 http://example.test/)" = v3 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; echo "waits: $i, answer: $(curl -sS -m 10 http://example.test/)"
waits: 1, answer: v3
```
<!-- capture: the number of waits varies, usually 0 to 2 -->

- **`until COND || [ $i -ge 40 ]`** stops as soon as the answer is `v3`, or after 40 waits of a quarter second, ten seconds in all. On a quick machine it stops at once.
- The last `curl` prints what the server answers, so a check that gave up shows what it saw, not just "failed".

One `v3` answer proves a new worker serves. It does not prove the old ones stopped: for those 100 ms, a request could still reach an old worker. When a check needs "only the new configuration answers", it waits until every old worker is gone or has the title `worker process is shutting down`, which it takes the moment it closes its listening sockets. The script at the end of this lesson does both.

## What nginx -t cannot see

[Command-line parameters](https://nginx.org/en/docs/switches.html) on `-t`: "nginx checks the configuration for correct syntax, and then tries to open files referred in the configuration." It does more than that: it creates the paths, loads the certificates, sets up the shared memory and opens the listening sockets, like a start. But it runs as a separate process, with no running configuration to compare against, and that hides some failures.

### A port another program holds

`nlab backends 1` starts app1 on 127.0.0.1:8081. Ask nginx for the same address:

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081
```

```sh runnable
sudo tee /etc/nginx/conf.d/held.conf > /dev/null <<'EOF'
server {
    listen 127.0.0.1:8081;
    return 200 "held\n";
}
EOF
```

```console runnable
$ sudo nginx -t; echo "exit $?"
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
exit 0
```

The test passed. When `-t` binds a socket and gets "Address already in use", it says nothing and moves on: a test usually runs while nginx itself holds port 80, so in-use is what it expects, and it cannot tell nginx's own socket from someone else's. Reload, and wait for the master to finish:

```console runnable
$ n=$(wc -c < /var/log/nginx/error.log); sudo nginx -s reload; echo "exit $?"; i=0; until tail -c +$((n + 1)) /var/log/nginx/error.log | grep -qE 'still could not bind|start worker process' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; tail -c +$((n + 1)) /var/log/nginx/error.log
exit 0
2026/11/17 10:05:00 [notice] 1200#1200: signal 1 (SIGHUP) received from 1420, reconfiguring
2026/11/17 10:05:00 [notice] 1200#1200: reconfiguring
2026/11/17 10:05:00 [notice] 1200#1200: using the "epoll" event method
2026/11/17 10:05:00 [emerg] 1200#1200: bind() to 127.0.0.1:8081 failed (98: Address already in use)
2026/11/17 10:05:00 [notice] 1200#1200: try again to bind() after 500ms
2026/11/17 10:05:00 [emerg] 1200#1200: bind() to 127.0.0.1:8081 failed (98: Address already in use)
2026/11/17 10:05:00 [notice] 1200#1200: try again to bind() after 500ms
2026/11/17 10:05:01 [emerg] 1200#1200: bind() to 127.0.0.1:8081 failed (98: Address already in use)
2026/11/17 10:05:01 [notice] 1200#1200: try again to bind() after 500ms
2026/11/17 10:05:01 [emerg] 1200#1200: bind() to 127.0.0.1:8081 failed (98: Address already in use)
2026/11/17 10:05:01 [notice] 1200#1200: try again to bind() after 500ms
2026/11/17 10:05:02 [emerg] 1200#1200: bind() to 127.0.0.1:8081 failed (98: Address already in use)
2026/11/17 10:05:02 [notice] 1200#1200: try again to bind() after 500ms
2026/11/17 10:05:02 [emerg] 1200#1200: still could not bind()
```
<!-- capture: the five bind tries half a second apart, then still could not bind(); no start worker process line -->

- **`n=$(wc -c < ...)`** notes how long the log is before the reload, and **`tail -c +$((n + 1))`** prints only what came after: this reload's lines and nothing older. The learner can read the log because they are in group `adm`.
- **`exit 0`**: `nginx -s reload` succeeded, because its job, sending the signal, worked.
- **`bind() to 127.0.0.1:8081 failed (98: Address already in use)`**, five times, each followed by **`try again to bind() after 500ms`**: the master tries five times, in case the port is about to be freed, then gives up with **`still could not bind()`**. For those 2.5 seconds the master does nothing else; the old workers go on serving.
- No `start worker process` line follows: the master kept the old configuration.

```console runnable
$ curl -sS -m 10 -o /dev/null -D - http://127.0.0.1:8081/ | grep -i '^x-app'; curl -sS -m 10 http://example.test/
X-App: app1
v3
```

app1 still owns its port, and nginx still answers with the configuration it had. The files on disk now disagree with what runs. Remove the file; the running configuration never had it, so nothing needs reloading:

```console runnable
$ sudo rm /etc/nginx/conf.d/held.conf; sudo nginx -t -q && echo "files test clean"
files test clean
```

`-q` makes `nginx -t` quiet unless something is wrong.

### An address this machine does not have

The other bind failure is caught. 192.0.2.10 is a documentation address that no interface on the node has:

```console runnable
$ printf 'server {\n    listen 192.0.2.10:80;\n}\n' | sudo tee /etc/nginx/conf.d/elsewhere.conf > /dev/null; sudo nginx -t; sudo rm /etc/nginx/conf.d/elsewhere.conf
nginx: [emerg] bind() to 192.0.2.10:80 failed (99: Cannot assign requested address)
nginx: configuration file /etc/nginx/nginx.conf test failed
```

Error 99 is not "in use", so the test reports it and fails, and a reload would have been refused with the same line in the log.

### A certificate that went missing

Certificates are loaded while the master parses the files, so a missing one stops the reload at step 2:

```console runnable
$ nlab cert www.example.test
/home/learner/lab/certs/www.example.test.crt and www.example.test.key for www.example.test, signed by the lab CA /etc/nlab/ca/ca.crt
```

```sh runnable
sudo tee /etc/nginx/conf.d/tls.conf > /dev/null <<'EOF'
server {
    listen 443 ssl;
    server_name www.example.test;
    ssl_certificate     /home/learner/lab/certs/www.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/www.example.test.key;
    return 200 "tls\n";
}
EOF
sudo nginx -t && sudo nginx -s reload
```

```console runnable
$ i=0; until [ "$(curl -sS -m 2 https://www.example.test/)" = tls ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 https://www.example.test/
tls
```

Now move the certificate away, as a broken renewal or a careless clean-up might, and send `SIGHUP` without a test, the way `kill`, nginx.org's systemd unit (`ExecReload` is a plain `kill -s HUP`) or the init script's `reload` do:

```console runnable
$ mv ~/lab/certs/www.example.test.crt ~/lab/certs/www.example.test.crt.bak; n=$(wc -c < /var/log/nginx/error.log); sudo kill -HUP "$(cat /run/nginx.pid)"; i=0; until tail -c +$((n + 1)) /var/log/nginx/error.log | grep -q 'emerg' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; tail -c +$((n + 1)) /var/log/nginx/error.log | grep emerg
2026/11/17 10:08:00 [emerg] 1200#1200: cannot load certificate "/home/learner/lab/certs/www.example.test.crt": BIO_new_file() failed (SSL: error:80000002:system library::No such file or directory:calling fopen(/home/learner/lab/certs/www.example.test.crt, r) error:10000080:BIO routines::no such file)
```
<!-- capture: the exact OpenSSL error text after BIO_new_file() failed -->

- **`cannot load certificate "PATH"`** names the file; **`BIO_new_file() failed`** is the OpenSSL call that could not open it, and the part in brackets is OpenSSL's own error queue: `No such file or directory`.
- The master logged it under its own PID and kept the old configuration, with the certificate it had loaded before, in memory:

```console runnable
$ curl -sS -m 10 https://www.example.test/; sudo nginx -t 2>&1 | tail -n 1
tls
nginx: configuration file /etc/nginx/nginx.conf test failed
```

HTTPS still works, from the copy in memory. `nginx -t` fails now, so a deploy that tests first would have stopped. The gap is a certificate that changes **between** the test and the signal: an ACME client renewing at that moment, or a script that tests, then copies files, then reloads. Test right before the signal, with nothing in between ([[certificates-and-acme]] has the renewal hooks).

```console runnable
$ mv ~/lab/certs/www.example.test.crt.bak ~/lab/certs/www.example.test.crt; sudo nginx -t -q && echo "files test clean"
files test clean
```

### What each one catches

| Problem | `nginx -t` | A reload |
| --- | --- | --- |
| Syntax, an unknown directive, a bad value | fails | refused |
| A certificate or key it cannot read | fails | refused |
| An address the machine does not have (`99`) | fails | refused |
| A port another program holds (`98`) | passes | refused after five tries, about 2.5 s |
| A zone, cache path or cache levels changed under the same zone name | passes | refused (next lesson) |
| `quic_bpf` turned on or off | passes | logged as a warning and ignored (the third lesson) |
| A file that changes between the test and the signal | passes | depends on the file at that moment |

So `nginx -t && nginx -s reload` is necessary and not enough: after the signal, something has to look at what the master did.

## Knowing that a reload took

| What you look at | What it tells you |
| --- | --- |
| The exit status of `nginx -s reload` | Only that the signal was sent |
| The error log after the signal | `start worker process` means the master took the new configuration; `emerg` lines and no `start worker process` mean it refused |
| The behaviour, polled | That a new worker serves the change |
| The old workers' titles | That they stopped accepting: `worker process is shutting down`, or gone |
| The control API, since 1.31.5 | A reload that answers with its result; the last lesson uses it |

nginx.org's init script has a `check-reload` action that does a version of the second row: it copies the error log for a few seconds around a `SIGHUP` and prints any `[emerg]` or `[alert]` line. Read it with `sed -n '/^do_checkreload()/,/^}/p' /etc/init.d/nginx`: it waits a fixed three seconds and exits 0 whatever it found, so a script cannot rely on it.

A script of your own does it properly. It is plain `sh`, with no `#!` line: typed into an interactive bash, a `!` would set off history expansion, so it is run as `sh ~/lab/reload.sh`.

```sh runnable
mkdir -p ~/lab
tee ~/lab/reload.sh > /dev/null <<'EOF'
# reload.sh: test, reload, and wait until only new workers accept
log=/var/log/nginx/error.log
m=$(cat /run/nginx.pid) || exit 1
old=$(ps --ppid "$m" -o pid=)
sudo nginx -t -q || exit 1
n=$(wc -c < "$log")
sudo nginx -s reload || exit 1
i=0
until tail -c +$((n + 1)) "$log" | grep -q 'start worker process'; do
    i=$((i + 1))
    if [ $i -ge 40 ]; then
        tail -c +$((n + 1)) "$log" | grep -E '\[(emerg|alert|crit)\]'
        echo "not reloaded"
        exit 1
    fi
    sleep 0.25
done
accepting() {
    for p in $old; do
        case "$(ps -o args= -p "$p")" in
            *"worker process") return 0 ;;
        esac
    done
    return 1
}
i=0
while accepting && [ $i -lt 40 ]; do
    i=$((i + 1))
    sleep 0.25
done
echo "reloaded"
EOF
```

- **`old=$(ps --ppid "$m" -o pid=)`**: the PIDs of the master's children before the reload, the workers that will become old.
- **`sudo nginx -t -q || exit 1`**: no signal for files that do not test clean.
- **`n=$(wc -c < "$log")`** marks the log, so the loop reads only this reload's lines.
- **The first loop** waits up to ten seconds for `start worker process`. If it never comes, the master refused: the script prints the `emerg`, `alert` and `crit` lines it logged and exits 1.
- **`accepting`** succeeds while any old worker still has the title `nginx: worker process`, that is, before it closed its listening sockets. **The second loop** waits, up to ten seconds, until none does. A worker still finishing a download has the title `worker process is shutting down` and does not hold the script up.
- **`echo "reloaded"`**: from here on, every new connection reaches a new worker.

Try it on a change, and on the held port again:

```console runnable
$ sudo sed -i 's/v3/v4/' /etc/nginx/conf.d/marker.conf; sh ~/lab/reload.sh && curl -sS -m 10 http://example.test/
reloaded
v4

$ printf 'server {\n    listen 127.0.0.1:8081;\n}\n' | sudo tee /etc/nginx/conf.d/held.conf > /dev/null; sh ~/lab/reload.sh; echo "exit $?"; sudo rm /etc/nginx/conf.d/held.conf
2026/11/17 10:12:00 [emerg] 1200#1200: bind() to 127.0.0.1:8081 failed (98: Address already in use)
2026/11/17 10:12:00 [emerg] 1200#1200: bind() to 127.0.0.1:8081 failed (98: Address already in use)
2026/11/17 10:12:01 [emerg] 1200#1200: bind() to 127.0.0.1:8081 failed (98: Address already in use)
2026/11/17 10:12:01 [emerg] 1200#1200: bind() to 127.0.0.1:8081 failed (98: Address already in use)
2026/11/17 10:12:02 [emerg] 1200#1200: bind() to 127.0.0.1:8081 failed (98: Address already in use)
2026/11/17 10:12:02 [emerg] 1200#1200: still could not bind()
not reloaded
exit 1
```
<!-- capture: reloaded and v4 at once; then the six emerg lines, "not reloaded" after about ten seconds, and exit 1 -->

The first `curl` needs no loop of its own: the script returned only once the old workers had stopped accepting. A refused reload costs the full ten seconds before the script reports it; the control API in the last lesson answers at once.

```mistakes
- **Checking right after `nginx -s reload`.** The old workers still answer for a moment; poll for the change with a bound.
- **Treating the exit status of `nginx -s reload` as the result.** It says the signal was sent. The master's answer is in the error log.
- **Believing `nginx -t` covers everything.** A port another program holds and a changed zone pass the test and fail the reload.
- **Sending `SIGHUP` without a test.** `kill -HUP`, nginx.org's systemd unit and the init script's `reload` do not test; the master survives a bad file, but nothing tells you.
- **Leaving files that disagree with what runs.** After a refused reload, fix or remove the file, or the next restart starts with a configuration nobody has seen running.
- **A fixed `sleep` after a reload.** Too short on a busy machine, too long everywhere else.
```

## Practice

```quiz
id: wr-returns
question: "`sudo nginx -s reload` exits with status 0. What do you know?"
options:
  - "The new configuration is serving"
  - "The configuration passed the master's checks"
  - text: "The files parsed and the signal reached the master; nothing yet about what the master did with it"
    correct: true
  - "The old workers have exited"
explain: "nginx -s parses the files to find the pid file, sends SIGHUP and exits. The master's result is in the error log."
```

```quiz
id: wr-port-test
question: "A new server listens on 127.0.0.1:8081, where another program already listens. What happens?"
options:
  - "`nginx -t` fails with Address already in use"
  - text: "`nginx -t` passes; the reload fails after five bind tries and the old configuration keeps running"
    correct: true
  - "The reload succeeds and nginx shares the port"
  - "The master exits"
explain: "In test mode nginx ignores 'Address already in use', since nginx itself normally holds its ports while it is tested."
```

```quiz
id: wr-success-line
question: "Which error log line shows that the master accepted a reload?"
options:
  - "`signal 1 (SIGHUP) received from 1420, reconfiguring`"
  - "`reconfiguring`"
  - text: "`start worker process 1311`, after the reconfiguring line"
    correct: true
  - "`gracefully shutting down`"
explain: "The first two are logged before the master tries anything. New workers start only when the new configuration was built."
```

```quiz
id: wr-only-new
question: "A check needs every request to see the new configuration. What does it wait for?"
options:
  - "One answer from the new configuration"
  - "A fixed second after the reload"
  - text: "Every worker from before the reload gone or titled `worker process is shutting down`"
    correct: true
  - "The pid file to change"
explain: "An old worker closes its listening sockets when it starts shutting down; until then it can take a new connection."
```

```task
id: wr-port
title: A reload the master refused
goal: |
  `/etc/nginx/conf.d/side.conf` asks for `127.0.0.1:8081`, which app1 holds, and the master has refused the last reload. Find the reason in the error log, move the server to `127.0.0.1:8093`, and reload, so that `http://127.0.0.1:8093/` answers `side`. app1 keeps its port, and the master keeps its PID: no restart.
setup: |
  mkdir -p /home/learner/lab
  ss -Hltn '( sport = :8081 )' | grep -q . || nlab backends 1 > /dev/null
  sudo tee /etc/nginx/conf.d/side.conf > /dev/null <<'EOF'
  server {
      listen 127.0.0.1:8081;
      return 200 "side\n";
  }
  EOF
  cat /run/nginx.pid > /home/learner/lab/.master
  n=$(wc -c < /var/log/nginx/error.log)
  sudo kill -HUP "$(cat /run/nginx.pid)"
  i=0; until tail -c +$((n + 1)) /var/log/nginx/error.log | grep -q 'still could not bind' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
hints:
  - "`grep -E 'bind|still could not' /var/log/nginx/error.log | tail -n 3` shows the reason."
  - "`sudo sed -i 's/127.0.0.1:8081/127.0.0.1:8093/' /etc/nginx/conf.d/side.conf`, then test and reload."
checks:
  - name: 127.0.0.1:8093 answers side
    run: curl -sS -m 5 http://127.0.0.1:8093/ 2>&1
    expect: side
    within: 30
  - name: No server asks for 127.0.0.1:8081
    run: sudo nginx -T 2>/dev/null | grep -c '127.0.0.1:8081'
    expect: "0"
  - name: app1 still answers on 8081
    run: curl -sS -m 5 -o /dev/null -D - http://127.0.0.1:8081/ 2>&1 | tr -d '\r' | grep -i '^x-app:' || echo "no X-App header from 8081"
    expect: "X-App: app1"
  - name: The master is the one that was running before
    run: |
      [ "$(cat /run/nginx.pid)" = "$(cat /home/learner/lab/.master)" ] && echo same || echo "the master is now $(cat /run/nginx.pid), it was $(cat /home/learner/lab/.master): reload instead of restarting"
    expect: same
solution: |
  grep -E 'bind|still could not' /var/log/nginx/error.log | tail -n 3
  sudo sed -i 's/127.0.0.1:8081/127.0.0.1:8093/' /etc/nginx/conf.d/side.conf
  sudo nginx -t && sudo nginx -s reload
```

```task
id: wr-script
title: A reload script that cannot be fooled
goal: |
  Have `~/lab/reload.sh`, run as `sh ~/lab/reload.sh`, that tests, reloads and waits as in the lesson. The checks run it three times: on files that are fine it must exit 0; when the master refuses the reload (a port app1 holds) it must exit non-zero; and on a file that does not parse it must exit non-zero **without** sending a signal. Each check removes the file it added.
setup: |
  mkdir -p /home/learner/lab
  ss -Hltn '( sport = :8081 )' | grep -q . || nlab backends 1 > /dev/null
  sudo rm -f /etc/nginx/conf.d/zz-check.conf
hints:
  - "The script in the lesson passes; the Run button on its block writes it."
  - "It must look in the error log after the signal: the exit status of `nginx -s reload` is 0 even when the master refuses."
checks:
  - name: It succeeds on files that are fine
    run: |
      [ -f /home/learner/lab/reload.sh ] || { echo "no ~/lab/reload.sh"; exit 0; }
      sudo rm -f /etc/nginx/conf.d/zz-check.conf
      timeout 25 sh /home/learner/lab/reload.sh > /dev/null 2>&1
      echo "exit $?"
    expect: exit 0
  - name: It fails when the master refuses the reload
    run: |
      printf 'server {\n    listen 127.0.0.1:8081;\n}\n' | sudo tee /etc/nginx/conf.d/zz-check.conf > /dev/null
      timeout 25 sh /home/learner/lab/reload.sh > /dev/null 2>&1
      r=$?
      sudo rm -f /etc/nginx/conf.d/zz-check.conf
      case $r in 0) echo "exit 0: it reported success for a refused reload" ;; 124) echo "it did not finish within 25 seconds" ;; *) echo failed ;; esac
    expect: failed
  - name: It refuses a broken file before sending a signal
    run: |
      echo 'lab_broken on;' | sudo tee /etc/nginx/conf.d/zz-check.conf > /dev/null
      n=$(wc -c < /var/log/nginx/error.log)
      timeout 25 sh /home/learner/lab/reload.sh > /dev/null 2>&1
      r=$?
      sudo rm -f /etc/nginx/conf.d/zz-check.conf
      if [ $r -eq 0 ]; then echo "exit 0 on a broken file"
      elif tail -c +$((n + 1)) /var/log/nginx/error.log | grep -q 'SIGHUP'; then echo "it sent SIGHUP without testing first"
      else echo "failed, no signal"; fi
    expect: failed, no signal
solution: |
  mkdir -p ~/lab
  tee ~/lab/reload.sh > /dev/null <<'EOF'
  log=/var/log/nginx/error.log
  m=$(cat /run/nginx.pid) || exit 1
  old=$(ps --ppid "$m" -o pid=)
  sudo nginx -t -q || exit 1
  n=$(wc -c < "$log")
  sudo nginx -s reload || exit 1
  i=0
  until tail -c +$((n + 1)) "$log" | grep -q 'start worker process'; do
      i=$((i + 1))
      if [ $i -ge 40 ]; then
          tail -c +$((n + 1)) "$log" | grep -E '\[(emerg|alert|crit)\]'
          echo "not reloaded"
          exit 1
      fi
      sleep 0.25
  done
  accepting() {
      for p in $old; do
          case "$(ps -o args= -p "$p")" in
              *"worker process") return 0 ;;
          esac
      done
      return 1
  }
  i=0
  while accepting && [ $i -lt 40 ]; do
      i=$((i + 1))
      sleep 0.25
  done
  echo "reloaded"
  EOF
```
