---
id: syslog-and-rotation
title: "Syslog, reopening and rotation"
summary: "Logs have to leave the server or be cut into pieces before they fill its disk. Send the access and error logs to syslog with server, facility, severity, tag and nohostname, and read each message's priority and header on a small UDP listener; see what syslog logging refuses and what UDP loses. Then rotate files the way the package's logrotate file does, and see why each of its lines is there: what a reopen does with the file and its owner, where buffered lines land, and why the newest old log is compressed a day late."
minutes: 45
objectives:
  - "Send `access_log` and `error_log` to syslog, and set `server`, `facility`, `severity`, `tag` and `nohostname`"
  - "Read a syslog message nginx sends: the priority and how it is computed, the time stamp, the host name and the tag"
  - "Say what syslog logging refuses (`buffer`, bad tags and facilities) and what it loses when nothing listens"
  - "Say what a reopen does: flush, open by name, create with mode 644, give the file to the worker user"
  - "Rotate a log as logrotate does: rename, `create`, signal with the pid file, compress later"
  - "Explain `create`, `delaycompress`, `sharedscripts` and why `copytruncate` is not needed for nginx"
sources:
  - title: "nginx: Logging to syslog"
    url: https://nginx.org/en/docs/syslog.html
  - title: "nginx: Controlling nginx (rotating log files)"
    url: https://nginx.org/en/docs/control.html#logs
  - title: "nginx source: src/core/ngx_syslog.c"
    url: https://github.com/nginx/nginx/blob/master/src/core/ngx_syslog.c
  - title: "RFC 3164: The BSD syslog Protocol"
    url: https://datatracker.ietf.org/doc/html/rfc3164
  - title: "logrotate(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/en/man8/logrotate.8.html
  - title: "pkg-oss: the log rotation (debian/nginx.logrotate)"
    url: https://github.com/nginx/pkg-oss/blob/master/debian/debian/nginx.logrotate
---

## Logging to syslog

[Logging to syslog](https://nginx.org/en/docs/syslog.html) is built in since 1.7.1 (NGINX Plus had it from 1.5.3): "The `error_log` and `access_log` directives support logging to syslog." Instead of a path, the first parameter is `syslog:` and a comma-separated list of parameters:

| Parameter | What it sets | Default |
| --- | --- | --- |
| `server=address` | "A domain name or IP address can be specified with an optional port, or a UNIX-domain socket path specified after the `unix:` prefix." A name that resolves to several addresses uses the first. Required. | port 514, UDP |
| `facility=string` | The RFC 3164 facility: `kern`, `user`, `mail`, `daemon`, `auth`, `intern`, `lpr`, `news`, `uucp`, `clock`, `authpriv`, `ftp`, `ntp`, `audit`, `alert`, `cron`, `local0` to `local7`. | `local7` |
| `severity=string` | The severity of access log messages, named like the levels of `error_log`. "This parameter is ignored by `error_log`", which uses each message's level. | `info` |
| `tag=string` | The tag every message carries. | `nginx` |
| `nohostname` (1.9.7) | "Disables adding the hostname field into the syslog message header." | off |

The docs' examples:

```nginx
error_log syslog:server=192.168.1.1 debug;

access_log syslog:server=unix:/var/log/nginx.sock,nohostname;
access_log syslog:server=[2001:db8::1]:12345,facility=local7,tag=nginx,severity=info combined;
```

nginx sends each line as one datagram in the BSD syslog format of RFC 3164: `<PRI>TIMESTAMP HOSTNAME TAG: MESSAGE`. The **priority**, `PRI`, is the facility's number times 8 plus the severity's number, so a receiver can sort messages by both from one field. A syslog daemon (rsyslog, syslog-ng, journald's socket) or a log shipper such as Vector or Fluent Bit receives them, writes them to files or forwards them, and does the rotation itself.

## A listener for the lab

The lab node runs no syslog daemon: nothing listens on `/dev/log` or on UDP port 514.

```console runnable
$ ls /dev/log; ss -Hlun 'sport = :514' | wc -l
ls: cannot access '/dev/log': No such file or directory
0
```
<!-- capture: no /dev/log and nothing on UDP 514 -->

A small Python listener does instead: it binds a UDP port and appends every datagram it receives, as a line, to a file. Port 5514, since ports below 1024 need root:

```sh runnable
mkdir -p ~/lab/syslog; tee ~/lab/syslog/listen.py > /dev/null <<'EOF'
import socket, sys
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.bind(("127.0.0.1", int(sys.argv[1])))
with open(sys.argv[2], "a", encoding="utf-8") as out:
    while True:
        data, peer = s.recvfrom(65535)
        out.write(data.decode("utf-8", "replace") + "\n")
        out.flush()
EOF
```

```console runnable
$ timeout 1800 python3 ~/lab/syslog/listen.py 5514 ~/lab/syslog/received.txt > /dev/null 2>&1 &
[1] 2410

$ i=0; until ss -Hlun 'sport = :5514' | grep -q . || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; ss -Hlun 'sport = :5514'
UNCONN 0      0          127.0.0.1:5514       0.0.0.0:*
```
<!-- capture: the job line and the listening socket -->

`timeout 1800` stops it after half an hour at most, and `&` runs it in the background of this shell. `ss -Hlun` lists listening (`-l`) UDP (`-u`) sockets by number (`-n`) without a header (`-H`); a UDP socket has no connection, so its state is `UNCONN`.

## The access log and the error log to syslog

One server, three syslog destinations: the access log twice, once with the defaults and once with every parameter set, and the error log:

```sh runnable
sudo tee /etc/nginx/conf.d/example.conf > /dev/null <<'EOF'
server {
    listen        80;
    server_name   example.test;
    default_type  text/plain;
    access_log    syslog:server=127.0.0.1:5514  main;
    access_log    syslog:server=127.0.0.1:5514,facility=local5,tag=shop,severity=notice,nohostname  combined;
    error_log     syslog:server=127.0.0.1:5514,tag=nginx_err  warn;

    location / {
        return  200 "hello\n";
    }
    location /files/ {
        root  /usr/share/nginx/html;
    }
}
EOF
```

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until { curl -sS -m 2 -o /dev/null http://example.test/probe; grep -q 'GET /probe' ~/lab/syslog/received.txt; } || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null http://example.test/one; i=0; until grep -q 'shop: .*GET /one' ~/lab/syslog/received.txt || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done; grep 'GET /one' ~/lab/syslog/received.txt
<190>Nov 16 10:50:00 node1 nginx: 127.0.0.1 - - [16/Nov/2026:10:50:00 +0000] "GET /one HTTP/1.1" 200 6 "-" "curl/8.18.0" "-"
<173>Nov 16 10:50:00 shop: 127.0.0.1 - - [16/Nov/2026:10:50:00 +0000] "GET /one HTTP/1.1" 200 6 "-" "curl/8.18.0"
```
<!-- capture: the two messages; the host name node1 and the two priorities -->

- **`<190>`**: the default facility `local7` is number 23 and the default severity `info` is 6, so 23 × 8 + 6 = 190.
- **`Nov 16 10:50:00`**: RFC 3164's time stamp, month, day and time, with no year and no zone. The access line carries nginx's own `$time_local` as well.
- **`node1`**: the machine's host name, which nginx reads at start. **`nginx:`** is the tag and a colon, and then comes the log line in its format, `main` here.
- **`<173>Nov 16 10:50:00 shop:`**: `local5` is 21 and `notice` is 5, so 21 × 8 + 5 = 173; there is no host name, because of `nohostname`, and the tag is `shop`. `nohostname` is for a local daemon that adds the host itself, or for a receiver that rejects a second host field.
- Two `access_log` lines at one level both apply, as with files: one request, two messages, each in its own format.

The error log, with a file that does not exist:

```console runnable
$ curl -sS -m 10 -o /dev/null http://example.test/files/none.html; i=0; until grep -q 'nginx_err: .*none.html' ~/lab/syslog/received.txt || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done; grep 'nginx_err: .*none.html' ~/lab/syslog/received.txt
<187>Nov 16 10:50:02 node1 nginx_err: 2026/11/16 10:50:02 [error] 1401#1401: *33 open() "/usr/share/nginx/html/files/none.html" failed (2: No such file or directory), client: 127.0.0.1, server: example.test, request: "GET /files/none.html HTTP/1.1", host: "example.test"
```
<!-- capture: the error message's priority, 187, and the error log line after the tag -->

**`<187>`** is `local7` (23 × 8 = 184) plus 3, the syslog number of `error`. For `error_log`, the severity is each message's own level, `emerg` 0 to `debug` 7, and `severity=` is ignored. The message is the whole error log line, with nginx's own time stamp after the syslog header's. The keep-alive close of this request is `info`, below the `warn` this log was given, so it was not sent.

## What syslog logging refuses, and what it loses

Four mistakes, each in a small server of its own:

```console runnable
$ for t in 'access_log syslog:server=127.0.0.1:5514 main buffer=32k;' 'access_log syslog:server=127.0.0.1:5514,tag=my-app main;' 'access_log syslog:server=127.0.0.1:5514,facility=local9 main;' 'access_log syslog:facility=local5 main;'; do printf 'server { listen 80; server_name t.test; %s }\n' "$t" | sudo tee /etc/nginx/conf.d/t.conf > /dev/null; sudo nginx -t 2>&1 | head -n 1; done; sudo rm /etc/nginx/conf.d/t.conf
nginx: [emerg] logs to syslog cannot be buffered in /etc/nginx/conf.d/t.conf:1
nginx: [emerg] syslog "tag" only allows alphanumeric characters and underscore in /etc/nginx/conf.d/t.conf:1
nginx: [emerg] unknown syslog facility "local9" in /etc/nginx/conf.d/t.conf:1
nginx: [emerg] no syslog server specified in /etc/nginx/conf.d/t.conf:1
```
<!-- capture: the four messages -->

- **No buffer**: every line is a datagram of its own, sent at once. `if=` still works.
- **A tag of letters, digits and underscores, 32 at most**: `my-app` is refused; `my_app` would do.
- **Only the facilities RFC 3164 names**, and **`server=` is required**: nginx has no default syslog server, not even `/dev/log`.

What nginx cannot refuse is a receiver that is not there. UDP has no acknowledgement: nginx sends and moves on, and does not queue, retry or write the line anywhere else. With the listener stopped for a moment:

```console runnable
$ kill %1; wait; curl -sS -m 10 -o /dev/null http://example.test/lost; timeout 1800 python3 ~/lab/syslog/listen.py 5514 ~/lab/syslog/received.txt > /dev/null 2>&1 & i=0; until { curl -sS -m 2 -o /dev/null http://example.test/back; grep -q 'GET /back' ~/lab/syslog/received.txt; } || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; echo "lost: $(grep -c 'GET /lost' ~/lab/syslog/received.txt)"
[1]+  Terminated              timeout 1800 python3 ~/lab/syslog/listen.py 5514 ~/lab/syslog/received.txt > /dev/null 2>&1
[1] 2466
lost: 0
```
<!-- capture: the job's end, and nothing of /lost; the wait loop may take a request or two before /back arrives -->

`kill %1` stops the shell's first background job, the listener, and `wait` waits for it to end. The request for `/lost` was answered as usual and its log line is gone. A worker can lose the first message after the receiver comes back too, since the kernel reports the earlier failure on the next send, which is why the loop sends `/back` until one arrives. For logs that must not be lost, send to a local daemon over a UNIX socket (`server=unix:/dev/log`), which is still a datagram but never leaves the machine, and let the daemon forward over TCP or TLS; or write files and ship them, which survives a receiver that is down for an hour.

```console runnable
$ sudo rm /etc/nginx/conf.d/example.conf; sudo nginx -s reload; kill %1
```

## Rotating log files

A log file grows until something cuts it. [[installing-and-running]] did it by hand on a private nginx, a rename and a `reopen`, and read the logrotate file nginx.org's package ships. The [control page](https://nginx.org/en/docs/control.html#logs) gives the order: "In order to do this, the master process should receive the `USR1` signal. After successful re-opening, the master process closes all open files and sends the message to worker process to ask them to re-open files. Worker processes also open new files and close old files right away." This section looks at what a reopen does to the system nginx's own files, and why each line of the package's logrotate file is there.

Nothing on this node rotates its logs: there is no cron daemon and no systemd timer to run logrotate, and the program itself is not installed, since nginx.org's package does not depend on it:

```console runnable
$ command -v logrotate || echo "no logrotate"; ls -l /etc/logrotate.d/nginx
no logrotate
-rw-r--r-- 1 root root 351 Oct 21 15:00 /etc/logrotate.d/nginx
```
<!-- capture: whether logrotate is installed (the add-on installs no recommended packages), and the package's file in /etc/logrotate.d -->

### What a reopen makes

A rename and a reopen, with nothing else:

```console runnable
$ curl -sS -m 10 -o /dev/null http://127.0.0.1/before-rotation; sudo mv /var/log/nginx/access.log /var/log/nginx/access.log.1; sudo nginx -s reopen; i=0; until { curl -sS -m 2 -o /dev/null http://127.0.0.1/after-rotation; grep -q after-rotation /var/log/nginx/access.log 2>/dev/null; } || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; ls -l /var/log/nginx/access.log*; grep -c before-rotation /var/log/nginx/access.log.1 /var/log/nginx/access.log
-rw-r--r-- 1 nginx root  92 Nov 16 11:00 /var/log/nginx/access.log
-rw-r----- 1 nginx adm  812 Nov 16 11:00 /var/log/nginx/access.log.1
/var/log/nginx/access.log.1:1
/var/log/nginx/access.log:0
```
<!-- capture: the new access.log owned by nginx, group root, mode 644 (the umask of the master decides the mode); the old one nginx adm 640 -->

- The request before the rename is in **`access.log.1`**, the file the workers held open, now under another name; the requests after the reopen are in a new **`access.log`**.
- The **master** made the new file, as root: for each open log it writes out any buffered lines, then opens the log by its name, creating it if it is missing with mode 644 (less the umask), and gives it to the worker user, `nginx`, so the workers can open it in turn. The group stays root's. Then it closes the old descriptor and tells the workers, which do the same.
- So the new file is **`nginx root 644`**, readable by everyone, where the package made the first one `nginx adm 640`. That is the reason for the `create 640 nginx adm` line in the package's logrotate file: logrotate makes the new, empty file with the right owner and mode before it signals nginx, and nginx opens the existing file and keeps them.

The same as logrotate does it, the old log moved one step further, the new one created, and the master signalled with `kill` and the pid file, as the package's `postrotate` does:

```console runnable
$ cd /var/log/nginx; sudo mv access.log.1 access.log.2; sudo mv access.log access.log.1; sudo install -m 640 -o nginx -g adm /dev/null access.log; sudo kill -USR1 "$(cat /run/nginx.pid)"; i=0; until { curl -sS -m 2 -o /dev/null http://127.0.0.1/third; grep -q third access.log; } || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; ls -l access.log*; cd
-rw-r----- 1 nginx adm   92 Nov 16 11:01 access.log
-rw-r--r-- 1 nginx root 184 Nov 16 11:01 access.log.1
-rw-r----- 1 nginx adm  812 Nov 16 11:00 access.log.2
```
<!-- capture: the new access.log nginx adm 640, as install made it -->

`install -m 640 -o nginx -g adm /dev/null access.log` creates an empty file with that mode and owner in one step. `kill -USR1 "$(cat /run/nginx.pid)"` is what `nginx -s reopen` sends, without reading the configuration first, so it works even while someone is halfway through editing it; logrotate runs at night, and a configuration that does not parse at that moment must not stop the rotation.

### Where buffered lines go

A buffered log holds lines in memory, and the previous lesson showed that a reopen writes them. Where to, after a rename:

```sh runnable
sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
server {
    listen        80;
    server_name   static.example.test;
    default_type  text/plain;
    access_log    /var/log/nginx/static.log  main  buffer=32k;
    return        200 "static\n";
}
EOF
```

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until curl -sS -m 2 http://static.example.test/ 2>/dev/null | grep -qx static || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null http://static.example.test/held; sudo mv /var/log/nginx/static.log /var/log/nginx/static.log.1; grep -c held /var/log/nginx/static.log.1; sudo nginx -s reopen; i=0; until grep -q held /var/log/nginx/static.log.1 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; grep -c held /var/log/nginx/static.log.1 /var/log/nginx/static.log
0
/var/log/nginx/static.log.1:1
/var/log/nginx/static.log:0
```
<!-- capture: 0 before the reopen, then the held line in the renamed file and none in the new one -->

The request for `/held` sat in a worker's buffer while its file was renamed, and when the reopen came, the worker wrote it **into the old file**, under its new name, before it opened the new one. That happens after the signal, when the worker gets to it. If logrotate compressed `static.log.1` the moment its `postrotate` returned, those last lines could arrive in a file that is being compressed, or after it. **`delaycompress`** waits: the newest old log stays uncompressed until the next rotation, a day later, and only the one before it is compressed. Without buffering the window is tiny, but it is there for every log, and `delaycompress` costs nothing.

```console runnable
$ sudo rm /etc/nginx/conf.d/static.conf; sudo nginx -s reload
```

### logrotate in production

The package's `/etc/logrotate.d/nginx`, line by line, now that each one has a reason:

```text
/var/log/nginx/*.log {
        daily
        missingok
        rotate 52
        compress
        delaycompress
        notifempty
        create 640 nginx adm
        sharedscripts
        postrotate
                if [ -f /run/nginx.pid ]; then
                        kill -USR1 `cat /run/nginx.pid`
                fi
        endscript
}
```

- **`/var/log/nginx/*.log`**: every log there, the access and error logs and any you add. A log elsewhere, or one ending in something else, is not rotated: give logs you add a `.log` name in this directory, or a block of their own.
- **`daily`**, **`rotate 52`**: rename once a day, keep 52 old logs, delete the 53rd. **`missingok`** and **`notifempty`**: no error for a missing file, no rotation of an empty one.
- **`compress`** with **`delaycompress`**: gzip the old logs, but the newest only at the next run, for the lines a reopen can still write into it.
- **`create 640 nginx adm`**: make the new file with the mode and owner nginx would not give it.
- **`sharedscripts`** with **`postrotate ... endscript`**: run the script once for all the files, not once per file, so nginx gets one `USR1`. The `if [ -f /run/nginx.pid ]` skips the signal when nginx is not running.
- Not there: **`copytruncate`**, which copies a log and then empties the original in place, for programs that cannot reopen their files. nginx can, and the lines written between the copy and the truncation would be lost.

On a server with systemd, `logrotate.timer` runs `logrotate /etc/logrotate.conf` once a day; elsewhere a daily cron job does. Two commands for trying a change, on a machine that has logrotate:

```sh
sudo logrotate -d /etc/logrotate.d/nginx   # dry run: what it would do, changing nothing
sudo logrotate -f /etc/logrotate.d/nginx   # rotate now, whatever the schedule says
```

Other ways to the same end, each with a cost:

- **A file per day by name**, with a `map` on `$time_iso8601` in the path ([[variables-and-maps]]), `access_log /var/log/nginx/days/access-$day.log main;`. No signal is needed, but every constraint of a variable path from the previous lesson applies, and old files still have to be deleted by something.
- **syslog**, as above: the daemon writes and rotates the files, and nginx's are not involved.
- **Standard output in a container**, where the runtime collects and rotates the stream ([[nginx-in-containers]]).

```mistakes
- **Leaving `create` out of a rotation.** The file nginx makes itself is `nginx root 644`, readable by every user on the machine.
- **Compressing the newest rotated log at once.** Lines a worker flushes at the reopen land in it after the signal; use `delaycompress`.
- **Using `copytruncate` for nginx.** It loses the lines written between the copy and the truncation; nginx reopens on `USR1`.
- **Rotating with `nginx -s reopen` from a nightly script.** It parses the configuration first and refuses while it is broken; `kill -USR1` with the pid file does not.
- **Expecting a syslog line to be retried.** Over UDP, a line sent while the receiver is down is gone.
- **Writing a tag with a dash.** Tags allow letters, digits and underscores, up to 32.
- **Setting `severity=` on an `error_log`.** It is ignored; each message has its own level.
```

## Practice

```quiz
id: sr-pri
question: "An access log is sent with `syslog:server=127.0.0.1,facility=local0,severity=warn`. What priority do its messages carry? (`local0` is 16, `warn` is 4.)"
options:
  - text: "`<132>`"
    correct: true
    why: "16 × 8 + 4."
  - text: "`<20>`"
    why: "That adds the two numbers."
  - text: "`<190>`"
    why: "That is the default, `local7` and `info`."
  - text: "`<64>`"
explain: "PRI is the facility times 8 plus the severity."
```

```quiz
id: sr-severity
question: "`error_log syslog:server=127.0.0.1,severity=info error;` What severity do its messages have?"
options:
  - text: "Each message's own level: an `[error]` line is sent as error, a `[crit]` one as crit"
    correct: true
  - text: "`info` for all of them"
    why: "`severity=` is ignored by `error_log`."
  - text: "`error` for all of them"
  - text: "None: the line is refused"
explain: "`severity=` is for `access_log`, whose lines have no level of their own."
```

```quiz
id: sr-reopen-owner
question: "A log is renamed and nginx gets `USR1`, with nothing else done. What is the new file like?"
options:
  - text: "Created by the master with mode 644, less the umask, and given to the worker user; the group stays root's"
    correct: true
  - text: "There is none until the next restart"
    why: "The master creates any log that is missing when it reopens."
  - text: "A copy of the old file's mode and owner"
    why: "That is what logrotate's `create` is for."
  - text: "Owned by root and unwritable by the workers"
    why: "The master gives it to the worker user so the workers can open it."
explain: "Hence `create 640 nginx adm` in the package's logrotate file."
```

```quiz
id: sr-delaycompress
question: "Why does the package's logrotate file have `delaycompress`?"
options:
  - text: "After the signal, a worker can still write lines into the renamed file, its buffered ones among them, so the newest old log is compressed only at the next rotation"
    correct: true
  - text: "Compression is slow at night"
  - text: "nginx cannot read compressed files"
  - text: "So that `zcat` works"
explain: "A reopen first flushes into the old descriptor, which is the renamed file."
```

```quiz
id: sr-udp
question: "The syslog receiver is down for a minute. What happens to the access log lines nginx sends meanwhile?"
options:
  - text: "They are lost; nginx does not queue or retry them"
    correct: true
  - text: "nginx buffers them until the receiver is back"
    why: "Syslog logs cannot even be buffered."
  - text: "nginx writes them to the error log instead"
  - text: "nginx stops answering requests"
explain: "For logs that must arrive, send to a local daemon and let it forward reliably, or write files."
```

```task
id: sr-syslog
title: The shop's log to syslog
goal: |
  The setup starts a syslog listener on UDP `127.0.0.1:5514` that appends each message it receives to `~/lab/syslog/received.txt`. Write `/etc/nginx/conf.d/shop.conf`: a server on port 80 for `shop.example.test` that answers `shop` and a newline, and sends its access log, in the `main` format, to that listener with the facility `local5` and the tag `shop` (the severity left at its default, the host name kept), and not to any file. Test and reload.
setup: |
  mkdir -p /home/learner/lab/syslog
  cat > /home/learner/lab/syslog/listen.py <<'EOF'
  import socket, sys
  s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
  s.bind(("127.0.0.1", int(sys.argv[1])))
  with open(sys.argv[2], "a", encoding="utf-8") as out:
      while True:
          data, peer = s.recvfrom(65535)
          out.write(data.decode("utf-8", "replace") + "\n")
          out.flush()
  EOF
  fuser -k 5514/udp > /dev/null 2>&1
  i=0; while ss -Hlun 'sport = :5514' | grep -q . && [ $i -lt 40 ]; do i=$((i + 1)); sleep 0.25; done
  setsid -f timeout 3600 python3 /home/learner/lab/syslog/listen.py 5514 /home/learner/lab/syslog/received.txt > /dev/null 2>&1 < /dev/null
  i=0; until ss -Hlun 'sport = :5514' | grep -q . || [ $i -ge 40 ]; do i=$((i + 1)); sleep 0.25; done
  sudo rm -f /etc/nginx/conf.d/example.conf /etc/nginx/conf.d/static.conf /etc/nginx/conf.d/t.conf
  sudo nginx -s reload
hints:
  - "`access_log syslog:server=127.0.0.1:5514,facility=local5,tag=shop main;`"
  - "An `access_log` in the server replaces the shared file log, which is what \"not to any file\" asks."
checks:
  - name: The listener runs
    run: |
      if ss -Hlun 'sport = :5514' | grep -q .; then echo listening; else echo "nothing on udp 5514: press the setup button again"; fi
    expect: listening
  - name: A request arrives as local5.info, tagged shop, in main
    run: |
      p=/sys-$$
      curl -sS -m 5 -o /dev/null "http://shop.example.test$p" 2>&1
      i=0; until grep -q "GET $p " /home/learner/lab/syslog/received.txt || [ $i -ge 20 ]; do i=$((i + 1)); sleep 0.25; done
      grep "GET $p " /home/learner/lab/syslog/received.txt | tail -n 1
    match: '<174>[A-Z][a-z]{2} [ 0-9][0-9] [0-9:]{8} [^ ]+ shop: 127\.0\.0\.1 - - \[[^\]]+\] "GET /sys-[0-9]+ HTTP/1\.1" 200 5 "-" "[^"]*" "-"'
    within: 30
  - name: It is not written to the access log file
    run: |
      p=/nofile-$$
      curl -sS -m 5 -o /dev/null "http://shop.example.test$p" 2>&1
      grep -c "GET $p " /var/log/nginx/access.log
    expect: "0"
solution: |
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  server {
      listen        80;
      server_name   shop.example.test;
      access_log    syslog:server=127.0.0.1:5514,facility=local5,tag=shop  main;
      default_type  text/plain;
      return        200 "shop\n";
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: sr-rotate
title: Rotate the access log as logrotate does
goal: |
  Rotate the system nginx's `/var/log/nginx/access.log` the way the package's logrotate file would: rename it to `access.log.1`, create a new, empty `access.log` with mode 640, owner `nginx` and group `adm`, then make the master reopen its logs with `kill` and the pid file, so that the old requests stay in `access.log.1` and new ones go to the new file. Leave nginx running.
setup: |
  sudo rm -f /etc/nginx/conf.d/example.conf /etc/nginx/conf.d/static.conf /etc/nginx/conf.d/t.conf
  sudo nginx -s reload
  sudo rm -f /var/log/nginx/access.log.1 /var/log/nginx/access.log.2
  curl -s -m 5 -o /dev/null http://127.0.0.1/marker-before-rotation
hints:
  - "`sudo mv`, then `sudo install -m 640 -o nginx -g adm /dev/null /var/log/nginx/access.log`."
  - "`sudo kill -USR1 \"$(cat /run/nginx.pid)\"`"
checks:
  - name: The old requests are in access.log.1
    run: |
      if grep -q 'GET /marker-before-rotation ' /var/log/nginx/access.log.1 2>/dev/null; then echo kept; else ls -l /var/log/nginx 2>&1; fi
    expect: kept
  - name: The new access.log is 640, nginx, adm
    run: stat -c '%a %U %G' /var/log/nginx/access.log 2>&1
    expect: 640 nginx adm
  - name: New requests go to the new file
    run: |
      p=/after-$$
      curl -sS -m 5 -o /dev/null "http://127.0.0.1$p" 2>&1
      echo "new $(grep -c "GET $p " /var/log/nginx/access.log) old $(grep -c "GET $p " /var/log/nginx/access.log.1)"
    expect: new 1 old 0
    within: 15
  - name: The master reopened its logs
    run: |
      if grep -q 'signal 10 (SIGUSR1) received' /var/log/nginx/error.log; then echo reopened; else tail -n 3 /var/log/nginx/error.log; fi
    expect: reopened
solution: |
  sudo mv /var/log/nginx/access.log /var/log/nginx/access.log.1
  sudo install -m 640 -o nginx -g adm /dev/null /var/log/nginx/access.log
  sudo kill -USR1 "$(cat /run/nginx.pid)"
```
