---
id: least-privilege
title: "Least privilege: users, files and links"
summary: "nginx starts as root and hands every client to workers that run as an unprivileged user. Read both in /proc, act as a worker with sudo -u nginx to see what it can read and change, and give configuration, keys, password files, web roots, logs and caches the owners and modes that keep a compromised worker small. Refuse symlinks with disable_symlinks, see what server_tokens off hides and what it leaves, run nginx with no root at all, and know what unprivileged ports, file capabilities and systemd's sandboxing options add."
minutes: 40
objectives:
  - "Show that the master runs as root and the workers as the `user`, and read their user IDs and capabilities in `/proc`"
  - "Test what a worker can read and write with `sudo -u nginx`, and give each kind of file the owner and mode it needs"
  - "Refuse symlinks in a web root with `disable_symlinks on` and `if_not_owner`, and know what `from=` skips"
  - "Say what `server_tokens off` hides and what still identifies the server"
  - "Run nginx without root, and say what unprivileged ports, file capabilities and systemd's sandboxing options change"
sources:
  - title: "nginx: user"
    url: https://nginx.org/en/docs/ngx_core_module.html#user
  - title: "nginx: disable_symlinks"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#disable_symlinks
  - title: "nginx: server_tokens"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#server_tokens
  - title: "nginx: security advisories"
    url: https://nginx.org/en/security_advisories.html
  - title: "systemd.exec: sandboxing and capabilities"
    url: https://www.freedesktop.org/software/systemd/man/latest/systemd.exec.html
  - title: "systemd-analyze security"
    url: https://www.freedesktop.org/software/systemd/man/latest/systemd-analyze.html
  - title: "Apache httpd: Security Tips (permissions on ServerRoot directories)"
    url: https://httpd.apache.org/docs/2.4/misc/security_tips.html
---

## Two users in one server

Every nginx you have run in this course was two kinds of process. Look at their owners:

```console runnable
$ ps -o user,group,pid,ppid,args -C nginx
USER     GROUP        PID    PPID COMMAND
root     root        1200       1 nginx: master process /usr/sbin/nginx
nginx    nginx       1201    1200 nginx: worker process
nginx    nginx       1202    1200 nginx: worker process
```
<!-- capture: the master as root and each worker as nginx; the number of workers follows the host's CPUs, and the PIDs vary -->

- **`-C nginx`** selects processes by command name; **`-o user,group,pid,ppid,args`** prints their effective user and group, their own and their parent's process ID, and their command line.
- **The master** runs as root. It reads the configuration, opens the listening sockets, reads the certificates and keys, opens the log files and writes the pid file, all things that need root on this machine. It never talks to a client.
- **The workers**, one per CPU the node sees, run as `nginx`. They accept the connections, parse every request, read the files, talk to the back ends: every byte a client sends is handled by a worker.

The line that decides it is the first one of `nginx.conf`:

```console runnable
$ grep -n '^user' /etc/nginx/nginx.conf; nginx -V 2>&1 | tr ' ' '\n' | grep -E '^--(user|group)='
2:user  nginx;
--user=nginx
--group=nginx
```
<!-- capture: the user line and its line number in the stock nginx.conf, and the two configure arguments -->

| Syntax | Default | Context |
| --- | --- | --- |
| `user user [group];` | `user nobody nobody;` | `main` |

[`user`](https://nginx.org/en/docs/ngx_core_module.html#user) "Defines user and group credentials used by worker processes. If group is omitted, a group whose name equals that of user is used." So `user nginx;` means user `nginx`, group `nginx`. The default in the table is a source build's; nginx.org's packages are configured `--user=nginx --group=nginx`, which `nginx -V` lists (`tr ' ' '\n'` puts each argument on its own line), so even without the line the workers would be `nginx`. [[installing-and-running]] showed the account: no home, no shell, nobody logs in as it.

## What the kernel sees

A worker changes its identity right after the master forks it: group first, then the supplementary groups, then the user. The kernel's view of each process is in `/proc/PID/status`:

```console runnable
$ w=$(ps -o pid= -u nginx | head -n 1); grep -E '^(Uid|Gid|Groups|CapEff)' /proc/$w/status; grep -E '^(Uid|CapEff)' /proc/$(cat /run/nginx.pid)/status
Uid:	101	101	101	101
Gid:	101	101	101	101
Groups:	101 
CapEff:	0000000000000000
Uid:	0	0	0	0
CapEff:	00000000a80425fb
```
<!-- capture: the worker's four uids and gids are nginx's number, its only group is nginx's, its CapEff is all zeros; the master's uid is 0 and its CapEff is whatever the node grants root (a container's set is smaller than a host's) -->

- **`ps -o pid= -u nginx`** lists the processes whose effective user is `nginx`, with no header (`pid=`), and `head -n 1` keeps the first worker.
- **`Uid` and `Gid`** each have four numbers: the real, effective, saved and file-system IDs. All four are `nginx`'s, so the worker has no way back to root: there is no saved root ID to switch to.
- **`Groups`**: the supplementary groups, only `nginx`'s own. The worker is not in `adm`, so it could not read another program's logs.
- **`CapEff`**: the capabilities the process holds right now, as a bit mask. All zeros for the worker. The master, as root, holds what this node gives root; a container gets fewer than a full host.
- **`/run/nginx.pid`** holds the master's PID, so `cat` finds it.

That is the point of the split. In 2026 alone, the [security advisories](https://nginx.org/en/security_advisories.html) list more than twenty bugs in code that workers run on client input, among them CVE-2026-42945, a heap overflow in the rewrite module that could lead to code execution. An attacker who gets code running in a worker gets the `nginx` user and nothing more, so the rest of this lesson is about how little that user can do.

Never write `user root;`. nginx accepts it, and then every worker runs as root.

## Acting as a worker

`sudo -u nginx` runs one command as the `nginx` user. It needs no login shell, so it works for an account with none, and it is the quickest way to ask "could a worker do this?":

```console runnable
$ mkdir -p ~/lab/site; echo hello > ~/lab/site/index.html; sudo -u nginx cat /home/learner/lab/site/index.html; sudo -u nginx sh -c 'echo defaced > /home/learner/lab/site/index.html'
hello
sh: 1: cannot create /home/learner/lab/site/index.html: Permission denied
```
<!-- capture: hello, then dash's Permission denied message -->

- **`cat` works.** The home directory is mode 751, so others may pass through it without listing it, and `index.html` is 644, readable by everyone. That is all a worker needs to serve the file.
- **The write fails.** The file and its folder belong to the learner, and nobody else may write them. `sh -c` runs the redirection as `nginx`, which is what makes it a test of the worker; `sudo -u nginx echo defaced > file` would open the file as the learner.

Now the change that turns up in answers to "nginx says Permission denied":

```console runnable
$ sudo chown -R nginx: ~/lab/site; sudo -u nginx sh -c 'echo defaced > /home/learner/lab/site/index.html'; cat ~/lab/site/index.html
defaced

$ sudo chown -R learner: ~/lab/site; echo hello > ~/lab/site/index.html; ls -l ~/lab/site
total 4
-rw-r--r-- 1 learner learner 6 Nov 16 10:00 index.html
```
<!-- capture: defaced, then the file back as learner's with mode 644 -->

**`chown -R nginx: DIR`** gives the folder and everything in it to `nginx` and, with the colon and no group, to `nginx`'s login group. Every file a worker serves is now a file a worker can rewrite: a bug in a worker becomes a defaced site, a planted script, a changed download. The second command puts things back. nginx never needs to own what it serves; it needs to read it.

## Who owns what

| What | Owner and mode | Why |
| --- | --- | --- |
| `/etc/nginx` and its files | `root:root`, 755 for folders and 644 for files | The master reads them as root; workers never read the configuration. A file with secrets in it can be 600. |
| Private keys (`ssl_certificate_key`) | `root:root`, 600 | The master reads them once, at start and on reload. |
| Password files (`auth_basic_user_file`) | `root:nginx`, 640 | A worker reads the file on every request that asks for a password ([[access-control-and-auth]]). |
| Web roots and `alias` folders | a deploy user or root, 755 and 644 | Workers read them; nothing they serve should be theirs to change. |
| `/var/log/nginx/*.log` | `nginx:adm`, 640 | The master opens them as root; on `nginx -s reopen` it gives each one to the `user`, because workers reopen them too. |
| `/var/cache/nginx/*_temp`, `proxy_cache_path` | `nginx`, 700 | Workers write temporary files and cache entries there. |
| An upload or WebDAV folder | `nginx`, only that folder | The one place a worker must write; serve it with no script handler at all. |

The same rule appears in Apache's [security tips](https://httpd.apache.org/docs/2.4/misc/security_tips.html): "Not only must the files themselves be writeable only by root, but so must the directories, and parents of all directories."

Keys follow the first rows. The lab's `nlab cert` makes keys the learner owns, mode 600, which the root master can read and a worker cannot:

```console runnable
$ nlab cert example.test; ls -l ~/lab/certs; sudo -u nginx cat /home/learner/lab/certs/example.test.key
/home/learner/lab/certs/example.test.crt and example.test.key for example.test, signed by the lab CA /etc/nlab/ca/ca.crt
total 8
-rw-r--r-- 1 learner learner 1159 Nov 16 10:01 example.test.crt
-rw------- 1 learner learner  241 Nov 16 10:01 example.test.key
cat: /home/learner/lab/certs/example.test.key: Permission denied
```
<!-- capture: nlab cert's line, the two modes, and the worker refused the key -->

A worker still holds the key in memory: it inherited it from the master and uses it in every handshake. File modes keep a key from being read off the disk by a compromised worker's shell commands; they do not keep it out of the worker's own memory. That is one more reason the advisories matter, and the last lesson is about them.

## Symlinks: disable_symlinks

A worker follows symbolic links like any program. Anyone who can create a file in a web root, such as a shared-hosting customer or an archive unpacked from an upload, can create a link to any file the worker can read:

```console runnable
$ mkdir -p ~/lab/links/open ~/lab/links/strict ~/lab/links/owner; echo 'my notes' > ~/lab/links/notes.txt; for d in open strict owner; do ln -sfn /etc/passwd ~/lab/links/$d/passwd.txt; ln -sfn ../notes.txt ~/lab/links/$d/notes.txt; done; ls -l ~/lab/links/owner
total 0
lrwxrwxrwx 1 learner learner 12 Nov 16 10:02 notes.txt -> ../notes.txt
lrwxrwxrwx 1 learner learner 11 Nov 16 10:02 passwd.txt -> /etc/passwd
```
<!-- capture: the two links in owner/, both owned by the learner -->

Each of the three folders holds the same two links: one to `/etc/passwd`, owned by root, and one to `notes.txt`, owned by the learner like the links themselves. Three locations treat them three ways:

| Syntax | Default | Context | Since |
| --- | --- | --- | --- |
| `disable_symlinks off;` or `disable_symlinks on \| if_not_owner [from=part];` | `disable_symlinks off;` | `http`, `server`, `location` | 1.1.15 |

[`disable_symlinks`](https://nginx.org/en/docs/http/ngx_http_core_module.html#disable_symlinks) "Determines how symbolic links should be treated when opening files":

- **`off`**: links are followed, the default.
- **`on`**: "If any component of the pathname is a symbolic link, access to a file is denied."
- **`if_not_owner`**: "Access to a file is denied if any component of the pathname is a symbolic link, and the link and object that the link points to have different owners."
- **`from=part`**: the first part of the path is not checked, "only the rest of the pathname" is. The value may hold variables, and `from=$document_root` is the usual one: the links that matter are inside the site, not in the folders above it.

```sh runnable
sudo tee /etc/nginx/conf.d/links.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name static.example.test;
    root /home/learner/lab/links;

    location /strict/ {
        disable_symlinks on;
    }
    location /owner/ {
        disable_symlinks if_not_owner from=$document_root;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test/strict/passwd.txt)" = 403 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for d in open strict owner; do for f in passwd.txt notes.txt; do printf '%-20s %s\n' "/$d/$f" "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test/$d/$f)"; done; done
/open/passwd.txt     200
/open/notes.txt      200
/strict/passwd.txt   403
/strict/notes.txt    403
/owner/passwd.txt    403
/owner/notes.txt     200

$ curl -sS -m 10 http://static.example.test/open/passwd.txt | head -n 1; tail -n 1 /var/log/nginx/error.log
root:x:0:0:root:/root:/bin/bash
2026/11/16 10:02:30 [error] 1201#1201: *12 openat() "/home/learner/lab/links/owner/passwd.txt" failed (40: Too many levels of symbolic links), client: 127.0.0.1, server: static.example.test, request: "GET /owner/passwd.txt HTTP/1.1", host: "static.example.test"
```
<!-- capture: the six codes, the first line of /etc/passwd served from /open/, and the error log line with errno 40 for the refused link -->

- **`/open/`** has no directive, so both links are followed. `/etc/passwd` is world-readable, so a worker serves it: one link and the site publishes the machine's account list.
- **`/strict/`** refuses both: every link is refused, whoever made it.
- **`/owner/`** refuses the link to root's file and follows the one to the learner's: the link and its target have the same owner. That is the mode for shared hosting, where each customer may link to their own files and to nobody else's.
- **The error log** gives the reason as `40: Too many levels of symbolic links`, `ELOOP`: nginx opens each part of the path without following links, and the kernel answers that way when it finds one. The client gets 403.

The check costs some system calls on every file opened, and the page lists its limits: it needs `openat()` and `fstatat()`, which Linux has; "The ngx_http_autoindex_module, ngx_http_random_index_module, and ngx_http_dav_module modules currently ignore this directive"; and with [[serving-static-content]]'s `open_file_cache`, the result is cached with each entry. Without `from=`, `on` also checks `/home`, `/home/learner` and every folder above the root, so a site whose root sits under a symlinked folder, such as `/var/www` pointing elsewhere, breaks entirely; `from=$document_root` avoids that.

## What server_tokens off hides

[[headers-and-cors]] taught [`server_tokens`](https://nginx.org/en/docs/http/ngx_http_core_module.html#server_tokens): `on` (the default) puts the version in the `Server` header and in the signature at the bottom of nginx's own error pages, `off` leaves the name alone, `build` adds a build name, and a free string is NGINX Plus only. Set it for every server at once, from a file in `conf.d`, which nginx reads inside `http`:

```sh runnable
echo 'server_tokens off;' | sudo tee /etc/nginx/conf.d/tokens.conf > /dev/null
```

```console runnable
$ curl -sS -m 10 -o /dev/null -D - http://localhost/ | grep -i '^server'; sudo nginx -t && sudo nginx -s reload
Server: nginx/1.31.8
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -o /dev/null -D - http://localhost/ | grep -q '^Server: nginx.$' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null -D - http://localhost/ | grep -i '^server'; curl -sS -m 10 http://localhost/nothing | grep '<hr>'; curl -sS -m 10 http://localhost/ | grep '<title>'
Server: nginx
<hr><center>nginx</center>
<title>Welcome to nginx!</title>
```
<!-- capture: the version before, then Server: nginx, the 404 page's signature without a version, and the welcome page's title -->

- **`-D -`** writes the response headers to standard output, and `-o /dev/null` drops the body.
- **The poll's pattern `'^Server: nginx.$'`** matches `Server: nginx` and the carriage return that ends every header line, and not `Server: nginx/1.31.8`.
- **`Server: nginx`** and **`<center>nginx</center>`**: the version is gone from the header and from every built-in error page, the 404 here as much as a 502.

What it leaves:

- **The name.** Open-source nginx cannot change or drop `Server: nginx`; NGINX Plus can with the string form, and in open source the third-party headers-more module or another proxy in front can.
- **The stock pages.** The welcome page and `50x.html` say "nginx" in their text. A production server removes `default.conf` and serves its own `error_page` files, which [[serving-static-content]] showed, so not even the error pages are nginx's.
- **Behaviour.** The order of headers, the answers to malformed requests and the exact error page HTML identify the server and often narrow the version. Scanners do not need the banner.
- **What others add.** A back end's `X-Powered-By` passes through unless `proxy_hide_header` drops it; nginx already hides a back end's own `Server` ([[headers-and-cors]]).

So `server_tokens off` is worth its one line, mostly against tools that match banners to advisories, and it patches nothing. The version still matters to you: the last lesson reads it from `nginx -v` to decide what to upgrade.

## nginx without root

The master is root for a handful of reasons: ports below 1024, switching the workers' user, and files only root may read or write. Remove those needs and nginx runs with no root at all. A private nginx, as in [[installing-and-running]], with one extra line to show what becomes of `user`:

```sh runnable
mkdir -p ~/lab/priv/logs ~/lab/priv/temp ~/lab/priv/html
echo 'no root here' > ~/lab/priv/html/index.html
tee ~/lab/priv/nginx.conf > /dev/null <<'EOF'
user nginx;
worker_processes 1;
pid       logs/nginx.pid;
error_log logs/error.log notice;

events {
    worker_connections 64;
}

http {
    access_log logs/access.log;
    client_body_temp_path temp/client_body;
    proxy_temp_path       temp/proxy;
    fastcgi_temp_path     temp/fastcgi;
    uwsgi_temp_path       temp/uwsgi;
    scgi_temp_path        temp/scgi;

    server {
        listen 127.0.0.1:8092;
        root   html;
    }
}
EOF
```

```console runnable
$ nginx -p ~/lab/priv -c nginx.conf -e logs/error.log; i=0; until curl -sS -m 10 http://127.0.0.1:8092/ 2>/dev/null | grep -q 'no root' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://127.0.0.1:8092/; ps -o user,args -p $(cat ~/lab/priv/logs/nginx.pid) --ppid $(cat ~/lab/priv/logs/nginx.pid); grep -o 'the "user" directive.*' ~/lab/priv/logs/error.log | head -n 1
nginx: [warn] the "user" directive makes sense only if the master process runs with super-user privileges, ignored in /home/learner/lab/priv/nginx.conf:1
no root here
USER     COMMAND
learner  nginx: master process nginx -p /home/learner/lab/priv -c nginx.conf -e logs/error.log
learner  nginx: worker process
the "user" directive makes sense only if the master process runs with super-user privileges, ignored in /home/learner/lab/priv/nginx.conf:1
```
<!-- capture: the warning on the terminal, the page, master and worker both as learner, and the same warning in the private error log -->

- **`-p ~/lab/priv`** makes every relative path in the file relative to that folder, **`-e logs/error.log`** keeps nginx from first opening the system's error log, which the learner may not write.
- **`ps -p PID --ppid PID`** lists the master and the processes whose parent it is.
- **Both run as the learner**, and the `user` line is ignored with a warning, printed on the terminal while nginx starts and kept in its error log: a process that is not root cannot become another user.

Stop it before going on. `-c` matters here as everywhere with a private nginx: without it, `-s quit` would read the system's configuration and signal the system's master.

```console runnable
$ nginx -p ~/lab/priv -c nginx.conf -e logs/error.log -s quit; i=0; while curl -sS -m 10 -o /dev/null http://127.0.0.1:8092/ 2>/dev/null && [ $i -lt 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://127.0.0.1:8092/
curl: (7) Failed to connect to 127.0.0.1 port 8092 after 0 ms: Could not connect to server
```
<!-- capture: curl can no longer connect once the private nginx has quit -->

Such an nginx can do exactly what its user can, which is the same least privilege by another road: there is no root process at all. What it gives up starts with low ports. Linux lets only privileged processes bind a port below the number in `net.ipv4.ip_unprivileged_port_start`. Check the node's:

```console runnable
$ sysctl net.ipv4.ip_unprivileged_port_start
net.ipv4.ip_unprivileged_port_start = 0
```
<!-- capture: the value on the node; Docker sets 0 inside a container's network namespace, while a host's default is 1024 -->

- **On a host the default is 1024**, so `listen 80` fails for a normal user with `bind() to 0.0.0.0:80 failed (13: Permission denied)`.
- **Inside a container** the runtime usually sets it to 0, as here, which is why an unprivileged nginx in a container may bind 80. The official `nginx-unprivileged` image listens on 8080 anyway ([[nginx-in-containers]]).
- **Keys and logs** must be readable and writable by that user, so the key belongs to the service account, not to root.
- **One user does everything**: the process that parses requests can also read the configuration and the keys, which the root master kept apart.

Three ways give such an nginx port 80 without root. None is run here: each changes the machine, not the lesson's files.

- **A file capability**, `sudo setcap cap_net_bind_service=+ep /usr/sbin/nginx`, lets anyone who runs that binary bind low ports. It is stored on the file, so it survives restarts and is lost when an upgrade replaces the binary, and every user on the machine gets it with the program.
- **systemd's `AmbientCapabilities=CAP_NET_BIND_SERVICE`** with `User=nginx` gives the capability to that one service only. In systemd's words, "Ambient capability sets are useful if you want to execute a process as a non-privileged user but still want to give it some capabilities".
- **Redirecting the port** in the firewall, 80 to 8080, so nginx never binds 80 at all.

## systemd's sandbox

The lab has no systemd, but a production host usually runs nginx from the package's `nginx.service`, which [[installing-and-running]] read: it starts the master as root with no restrictions at all. systemd can wrap the whole service in a sandbox from a drop-in file, without touching the package's unit. A starting point, for a host with systemd:

```ini
# /etc/systemd/system/nginx.service.d/hardening.conf
[Service]
ProtectSystem=strict
ReadWritePaths=/var/log/nginx /var/cache/nginx /run
ProtectHome=yes
PrivateTmp=yes
PrivateDevices=yes
NoNewPrivileges=yes
CapabilityBoundingSet=CAP_NET_BIND_SERVICE CAP_SETUID CAP_SETGID CAP_CHOWN CAP_DAC_OVERRIDE
```

The [systemd.exec](https://www.freedesktop.org/software/systemd/man/latest/systemd.exec.html) page defines each:

- **`ProtectSystem=strict`**: "the entire file system hierarchy is mounted read-only" for the service, apart from `/dev`, `/proc` and `/sys`.
- **`ReadWritePaths=`** lists the exceptions it needs: the logs, the cache and temporary files, and `/run` for the pid file.
- **`ProtectHome=yes`**: "the directories /home/, /root, and /run/user are made inaccessible and empty". A site served from a home folder, as in this lab, breaks; production roots live under `/srv` or `/var/www`.
- **`PrivateTmp=yes`**: a private `/tmp` and `/var/tmp`, not shared with other services.
- **`PrivateDevices=yes`**: a `/dev` with only pseudo devices such as `/dev/null`.
- **`NoNewPrivileges=yes`**: no process of the service can gain privileges again, through a setuid program or file capabilities.
- **`CapabilityBoundingSet=`** keeps only the capabilities the master uses: binding low ports (`NET_BIND_SERVICE`), switching to `nginx` (`SETUID`, `SETGID`), giving temporary folders and reopened logs to it (`CHOWN`), and opening files that belong to `nginx` with no permission for root, such as the logs after a reopen (`DAC_OVERRIDE`): without that capability, root is just another user to the kernel's permission checks. A root master with these five cannot load kernel modules, change the clock or trace other processes.

After `systemctl daemon-reload` and a restart, `systemd-analyze security nginx.service` "analyzes the security and sandboxing settings" of the unit, lists each option with its effect, and ends with an exposure level from 0.0 to 10.0; its own page warns that the number is a rough guide, not a verdict on the service. Test a drop-in like this one on a copy of the real server first: each line can break something, and the error is a failed start, not a warning.

```mistakes
- **`chown -R nginx` on a web root to fix a 403.** The 403 wanted read access, which 644 files in 755 folders already give. Ownership gives write access too.
- **`user root;`.** Every worker then runs as root, and the separation is gone.
- **Keys readable by the workers' user.** The master reads `ssl_certificate_key` as root; 600 and root's is enough.
- **Leaving links on in a folder others can write.** One link to `/etc/passwd`, or to a key, and nginx serves it; use `disable_symlinks if_not_owner from=$document_root;`.
- **`disable_symlinks on` without `from=`** on a site whose path goes through a symlinked folder. Every request is refused.
- **Counting `server_tokens off` as a patch.** It hides a version string; the bugs of that version are still there.
- **`ProtectHome=yes` with a root under `/home`.** The service cannot see the files and answers 404.
```

## Practice

```quiz
id: lp-who-parses
question: "Which nginx processes read and parse the bytes a client sends?"
options:
  - "The master, which then hands the request to a worker"
  - text: "The workers, which run as the `user`; the master never talks to clients"
    correct: true
  - "The cache manager"
  - "Whichever process runs as root"
explain: "That is why the workers are the ones that drop root: they run the code that client input reaches."
```

```quiz
id: lp-user-group
question: "`nginx.conf` says `user www;` and nothing else. Which group do the workers run as?"
options:
  - "`nobody`, the default group"
  - text: "`www`: if the group is omitted, a group whose name equals the user's is used"
    correct: true
  - "root, the master's group"
  - "The first supplementary group of `www`"
explain: "`user user [group];`: with no group, nginx looks for a group named like the user."
```

```quiz
id: lp-owner
question: "A site's files should be served by nginx and changed only by deployments. Which ownership fits? Choose all that apply."
options:
  - text: "Owned by a deploy user, folders 755 and files 644"
    correct: true
  - text: "Owned by root, folders 755 and files 644"
    correct: true
  - "Owned by `nginx`, so the workers can always read them"
  - "Mode 777, so nothing is ever refused"
explain: "Workers need to read, not write. Anything `nginx` owns, a compromised worker can change."
```

```quiz
id: lp-if-not-owner
question: "With `disable_symlinks if_not_owner;`, the learner makes `site/a -> /etc/passwd` and `site/b -> site/notes.txt`, where `notes.txt` is the learner's. What does nginx serve?"
options:
  - "Both: the learner made both links"
  - "Neither: every link is refused"
  - text: "Only `b`: its link and target have the same owner, while `a` points to root's file"
    correct: true
  - "Only `a`: files under /etc are trusted"
explain: "`if_not_owner` compares the owner of each link with the owner of what it points to."
```

```quiz
id: lp-tokens
question: "After `server_tokens off;`, which of these still tell a visitor the server is nginx? Choose all that apply."
options:
  - text: "The `Server` header"
    correct: true
  - text: "The signature on nginx's built-in error pages"
    correct: true
  - text: "The stock welcome page, if it is still served"
    correct: true
  - "The version number in the `Server` header"
explain: "`off` removes the version and keeps the name. Only your own error pages and the removal of the stock site hide the rest."
```

```quiz
id: lp-unprivileged
question: "An nginx started by an ordinary user has `user nginx;` and `listen 8092;`. What happens?"
options:
  - "It refuses to start: only root may run nginx"
  - text: "It starts, warns that `user` is ignored, and every process runs as the ordinary user"
    correct: true
  - "The workers switch to `nginx` and the master stays the ordinary user"
  - "It starts and the workers run as root"
explain: "A process that is not root cannot switch to another user, so nginx logs the warning and goes on."
```

```task
id: lp-shared-task
title: Lock down a shared folder
goal: |
  The setup made `/home/learner/lab/task-lp/site`, served by `/etc/nginx/conf.d/shared.conf` as `shop.example.test`. Its folder is mode 777 and its two files 666, so nginx's workers could change them, and it holds two links: `passwd.txt` to `/etc/passwd`, and `latest.txt` to `prices.txt` in the same folder. Make it safe without moving anything:

  - nginx's workers can read the folder and both files and can write none of them;
  - `/passwd.txt` is refused with 403, while `/latest.txt` still shows the price list, because the learner owns both that link and its target;
  - this server's `Server` header says `nginx` with no version.

  Reload when done.
hints:
  - "`sudo -u nginx sh -c '[ -w FILE ] && echo writable'` asks the question the first check asks."
  - "755 for the folder, 644 for the two files. Change the files by name: the links have no mode of their own."
  - "`disable_symlinks if_not_owner from=$document_root;` and `server_tokens off;` in the server."
setup: |
  mkdir -p /home/learner/lab/task-lp/site
  printf 'shop\n' > /home/learner/lab/task-lp/site/index.html
  printf 'price list\n' > /home/learner/lab/task-lp/site/prices.txt
  ln -sfn /etc/passwd /home/learner/lab/task-lp/site/passwd.txt
  ln -sfn prices.txt /home/learner/lab/task-lp/site/latest.txt
  chmod 777 /home/learner/lab/task-lp/site
  chmod 666 /home/learner/lab/task-lp/site/index.html /home/learner/lab/task-lp/site/prices.txt
  sudo tee /etc/nginx/conf.d/shared.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;
      root /home/learner/lab/task-lp/site;
  }
  EOF
  sudo nginx -s reload
checks:
  - name: The site answers
    run: curl -sS -m 10 http://shop.example.test/ 2>&1
    expect: "shop"
    within: 30
  - name: nginx's workers can write nothing in the folder
    run: |
      sudo -u nginx sh -c 'w=""; for f in /home/learner/lab/task-lp/site /home/learner/lab/task-lp/site/index.html /home/learner/lab/task-lp/site/prices.txt; do [ -w "$f" ] && w="$w $f"; done; echo "writable:${w:- none}"' 2>&1
    expect: "writable: none"
  - name: The link to /etc/passwd is refused
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' http://shop.example.test/passwd.txt 2>&1
    expect: "403"
    within: 30
  - name: The link to the learner's own file still works
    run: curl -sS -m 10 http://shop.example.test/latest.txt 2>&1
    expect: "price list"
  - name: The Server header has no version
    run: curl -sS -m 10 -o /dev/null -D - http://shop.example.test/ 2>&1 | tr -d '\r' | grep -i '^server:'
    expect: "Server: nginx"
    within: 30
solution: |
  chmod 755 /home/learner/lab/task-lp/site
  chmod 644 /home/learner/lab/task-lp/site/index.html /home/learner/lab/task-lp/site/prices.txt
  sudo tee /etc/nginx/conf.d/shared.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;
      root /home/learner/lab/task-lp/site;
      server_tokens off;
      disable_symlinks if_not_owner from=$document_root;
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
