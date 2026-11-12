---
id: run-the-services
title: "Run the services"
summary: "The office's website made from parts: `ops` exports its files over NFSv4, `www` mounts them and serves them with a small backend behind nginx on HTTPS, with a certificate from a CA the office runs on `ops`, and `gw` and `www` send their logs to `ops`."
minutes: 55
objectives:
  - Export a directory over NFSv4 to one client, read-only, and mount it where a boot mounts it again
  - Run a backend as a service with no account of its own on disk, reachable only from its own machine
  - Run a small CA, and sign a server's request without the server's key leaving the server
  - Put nginx in front of a backend, with HTTPS and a redirect from HTTP
  - Collect two machines' logs on a third, over TCP, one file a machine
sources:
  - title: "exports(5)"
    url: https://man7.org/linux/man-pages/man5/exports.5.html
  - title: "nfs(5)"
    url: https://man7.org/linux/man-pages/man5/nfs.5.html
  - title: "openssl-x509(1)"
    url: https://docs.openssl.org/3.5/man1/openssl-x509/
  - title: "nginx: ngx_http_proxy_module"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html
  - title: "rsyslog: omfwd"
    url: https://www.rsyslog.com/doc/configuration/modules/omfwd.html
resources:
  - title: "nginx: Configuring HTTPS servers"
    url: https://nginx.org/en/docs/http/configuring_https_servers.html
    kind: guide
    note: "nginx's own guide to the `ssl` parameter, certificates and keys, and what a server block on 443 needs."
  - title: "rsyslog: imtcp"
    url: https://www.rsyslog.com/doc/configuration/modules/imtcp.html
    kind: reference
    note: "Every parameter of the TCP input this lesson's log server uses, with the limits on connections and sessions."
---

## Where it starts

The network as *Build the network* left it: addresses, names and a way out, and nothing running on any of it. `office-lab built` makes it, in each node's terminal, which is harmless if a machine is already as it leaves it:

```console runnable node=1
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/office-lab built
```

```console runnable node=2
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/office-lab built
```

```console runnable node=3
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/office-lab built
```

The website is four parts on two machines. On `ops`, its files, on a disk of their own. On `www`, those files mounted over NFS, a small web server that serves them on `127.0.0.1`, and nginx in front of it, which is the only thing the world talks to, on HTTPS. The lesson builds them in that order, from the files outwards, then the certificate nginx needs, which takes both machines, then the logs, which take all three.

## The website's files

`ops` has the website on `/srv/export`, the disk `office-lab` gave it. NFS exports a directory with one line in `/etc/exports`: the directory, then each client with its options in brackets, with no space between the client and the bracket:

```console runnable node=3
$ ls /srv/export/www
index.html  robots.txt  team.html
$ echo '/srv/export 10.200.2.2(ro,fsid=0,no_subtree_check)' | sudo tee /etc/exports
/srv/export 10.200.2.2(ro,fsid=0,no_subtree_check)
$ sudo systemctl enable --now nfs-server
Created symlink '/etc/systemd/system/multi-user.target.wants/nfs-server.service' → '/usr/lib/systemd/system/nfs-server.service'.
$ sudo exportfs -s
/srv/export  10.200.2.2(sync,wdelay,hide,no_subtree_check,fsid=0,sec=sys,ro,secure,root_squash,no_all_squash)
```

One client, `www`, by its address: the traffic table in *Design the network* has NFS from `www` and from no one else. `ro`, because `www` serves the website and never changes it, so a web server that someone breaks into can't change it either. `fsid=0` makes `/srv/export` the top of the tree NFSv4 shows, so `www` asks for `ops:/www`, a path that says nothing about how `ops` lays out its disks. `no_subtree_check` turns off a check NFS makes on every request when only part of a filesystem is exported, which costs time and breaks on renamed files, and buys nothing when the export is the whole disk.

`exportfs -s` prints each export as the server has it, with every option, the defaults included. Two are worth knowing by name. `root_squash`: a request from root on `www` is treated as one from `nobody`, so root there is not root here. `secure`: a request has to come from a port below 1024, which on `www` only root can use, so an ordinary account there can't speak NFS to `ops` by itself.

## Mounting it on `www`

`www` mounts the export where its web server will read it, from a line in `/etc/fstab`, which is how a boot mounts it again:

```console runnable node=2
$ sudo mkdir /srv/www
$ echo 'ops.office.test:/www /srv/www nfs4 ro,soft,timeo=30,retrans=2,_netdev,nofail 0 0' | sudo tee -a /etc/fstab
ops.office.test:/www /srv/www nfs4 ro,soft,timeo=30,retrans=2,_netdev,nofail 0 0
$ sudo systemctl daemon-reload
$ systemd-escape -p --suffix=mount /srv/www
srv-www.mount
$ sudo systemctl start srv-www.mount
$ findmnt -o TARGET,FSTYPE /srv/www
TARGET   FSTYPE
/srv/www nfs4
$ ls /srv/www
index.html  robots.txt  team.html
$ touch /srv/www/hello
touch: cannot touch '/srv/www/hello': Read-only file system
```

systemd turns each line of `/etc/fstab` into a mount unit, named after the path, which `systemd-escape` works out: `/srv/www` is `srv-www.mount`. `daemon-reload` makes the units again from the file, and starting the unit mounts it, the same as a boot does.

The options, after the type, are this mount's policy for an `ops` that stops answering. `soft` makes a request that gets no answer fail, with an error the program can report, once `timeo` and `retrans` have run out: three seconds, in tenths, then twice more, each wait longer than the last. The default, `hard`, waits for ever, and every process that touches the mount waits with it, nginx's backend included; for a read-only website a quick error is better. `_netdev` says the filesystem needs the network, and `nofail` that a boot carries on without it. The `ro` here and the `ro` in the export are two locks on one door: the export refuses writes from `www` whatever the mount says, and the mount refuses them before they leave.

## A backend

nginx is a proxy here: it takes HTTPS from the world and hands each request to a backend, the program that makes the page. The office's backend is the smallest there is, Python's `http.server`, serving `/srv/www`, run by systemd as a service:

```console runnable node=2
$ sudo tee /etc/systemd/system/office-site.service >/dev/null <<'EOF'
> [Unit]
> Description=The office's website, the backend nginx sends requests to
> RequiresMountsFor=/srv/www
>
> [Service]
> ExecStart=/usr/bin/python3 -m http.server 8080 --bind 127.0.0.1 --directory /srv/www
> DynamicUser=yes
> Restart=on-failure
>
> [Install]
> WantedBy=multi-user.target
> EOF
$ sudo systemctl daemon-reload
$ sudo systemctl enable --now office-site
Created symlink '/etc/systemd/system/multi-user.target.wants/office-site.service' → '/etc/systemd/system/office-site.service'.
$ curl -fs --retry 5 --retry-connrefused http://127.0.0.1:8080/
<!doctype html>
<title>The office</title>
<h1>The office</h1>
<p>Open Monday to Friday, nine to five. See <a href="team.html">the team</a>.</p>
$ ss -Hltn 'sport = :8080'
LISTEN                 0                      5                                      127.0.0.1:8080                                   0.0.0.0:*
```

Three lines in the unit do the work. `--bind 127.0.0.1` keeps the backend off the network: `ss` shows it listening on the loopback address alone, so nothing but a program on `www` can reach it, and every request from outside goes through nginx, its TLS and its log. `RequiresMountsFor=/srv/www` makes the service need the mount and start after it, so it never serves an empty directory. `DynamicUser=yes` runs it as a user systemd makes when the service starts and forgets when it stops, with no line in `/etc/passwd`, and with the filesystem read-only to it outside its own temporary directory: a backend that someone breaks into owns nothing and can change nothing.

`curl -fs --retry 5 --retry-connrefused` is a habit worth having right after a start: `enable --now` returns once the program has been started, not once it's listening, and `--retry-connrefused` covers the moment in between.

## A certificate for `www.office.test`

HTTPS needs a certificate for `www.office.test` that the office's machines accept. A public CA would issue one for a public name; `office.test` is nobody's, so the office runs its own CA, on `ops`: one key and one certificate that signs itself, which every machine in the office is told to trust. `www` makes its own key and sends the CA a request; the CA signs it and sends back a certificate. The two keys never move. What crosses the network is the request and the certificates, which are public.

The CA, on `ops`:

```console runnable node=3
$ mkdir ~/ca && cd ~/ca
$ openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -noenc -keyout ca.key -out ca.crt -days 3650 -subj "/O=Office/CN=Office CA"
-----
$ stat -c '%a %n' ca.key ca.crt
600 ca.key
664 ca.crt
$ openssl x509 -in ca.crt -noout -subject -issuer -ext basicConstraints
subject=O=Office, CN=Office CA
issuer=O=Office, CN=Office CA
X509v3 Basic Constraints: critical
    CA:TRUE
```

`req -x509` makes a certificate rather than a request, signed by its own new key, a P-256 elliptic-curve key, for ten years. Subject and issuer are the same name, which is what a root looks like, and `CA:TRUE` is the extension that lets it sign other certificates. `openssl` wrote the key readable by its owner alone, and nothing else on `ops` needs it: the CA's key is the one secret here that would let someone make a certificate for any name the office trusts.

The request, on `www`, with the name in the subject and, where clients look for it, in the subject alternative name:

```console runnable node=2
$ mkdir ~/tls ~/share && cd ~/tls
$ openssl req -newkey ec -pkeyopt ec_paramgen_curve:P-256 -noenc -keyout www.key -out ~/share/www.csr -subj "/CN=www.office.test" -addext "subjectAltName=DNS:www.office.test"
-----
$ openssl req -in ~/share/www.csr -noout -verify -subject
Certificate request self-signature verify OK
subject=CN=www.office.test
$ sudo systemd-run -q --unit=share --uid=learner python3 -m http.server 8000 --directory /home/learner/share
```

The request is signed by `www.key`, which proves whoever sent it holds the key; `-verify` checks that. The key stays in `~/tls`, and the request alone goes in `~/share`, which `systemd-run` serves: it makes a service out of a command, here a web server on port 8000 running as `learner`, with no unit file, until it's stopped. A file server for one file, for as long as a copy takes, is how two machines with nothing else in common hand a file over.

`ops` takes the request and signs it:

```console runnable node=3
$ curl -fs --retry 5 --retry-connrefused -o www.csr http://www.office.test:8000/www.csr
$ openssl req -in www.csr -noout -subject
subject=CN=www.office.test
$ openssl x509 -req -in www.csr -CA ca.crt -CAkey ca.key -days 825 -copy_extensions copy -out www.crt
Certificate request self-signature ok
subject=CN=www.office.test
$ openssl x509 -in www.crt -noout -subject -issuer -ext subjectAltName
subject=CN=www.office.test
issuer=O=Office, CN=Office CA
X509v3 Subject Alternative Name:
    DNS:www.office.test
```

`x509 -req` turns a request into a certificate: the subject and the public key from the request, the issuer and the signature from the CA. `-copy_extensions copy` carries the subject alternative name across, and without it the certificate would have none, which every current client refuses: the name in the subject is a label, and the alternative names are what a client checks the address it asked for against. 825 days is the longest lifetime the browsers accept for a certificate from a CA they were told to trust.

`ops` hands back the certificate and its own, and trusts its own CA, as every office machine will:

```console runnable node=3
$ mkdir ~/share && cp ca.crt www.crt ~/share
$ sudo systemd-run -q --unit=share --uid=learner python3 -m http.server 8000 --directory /home/learner/share
$ sudo cp ca.crt /usr/local/share/ca-certificates/office-ca.crt
$ sudo update-ca-certificates
Updating certificates in /etc/ssl/certs...
rehash: warning: skipping ca-certificates.crt, it does not contain exactly one certificate or CRL
1 added, 0 removed; done.
Running hooks in /etc/ca-certificates/update.d...
done.
$ cd
```

`www` stops its own file server, takes both, checks the one against the other, and puts them where nginx and every program on the machine will look:

```console runnable node=2
$ sudo systemctl stop share
$ curl -fs --retry 5 --retry-connrefused -O http://ops.office.test:8000/www.crt -O http://ops.office.test:8000/ca.crt
$ openssl verify -CAfile ca.crt www.crt
www.crt: OK
$ sudo install -d /etc/ssl/office
$ sudo install -m 644 www.crt /etc/ssl/office/www.crt
$ sudo install -m 600 www.key /etc/ssl/office/www.key
$ sudo cp ca.crt /usr/local/share/ca-certificates/office-ca.crt
$ sudo update-ca-certificates
Updating certificates in /etc/ssl/certs...
rehash: warning: skipping ca-certificates.crt, it does not contain exactly one certificate or CRL
1 added, 0 removed; done.
Running hooks in /etc/ca-certificates/update.d...
done.
$ cd
```

`update-ca-certificates` adds every `.crt` in `/usr/local/share/ca-certificates` to the machine's trust store, the one file of certificates curl, Python and the rest read. The `rehash` warning is about that file itself, which holds every certificate and so can't be filed under one; every Ubuntu machine prints it. `gw` trusts it too, and with it the desks, which are namespaces on `gw` and read `gw`'s files:

```console runnable node=1
$ curl -fs --retry 5 --retry-connrefused -o office-ca.crt http://ops.office.test:8000/ca.crt
$ sudo cp office-ca.crt /usr/local/share/ca-certificates/
$ sudo update-ca-certificates
Updating certificates in /etc/ssl/certs...
rehash: warning: skipping ca-certificates.crt, it does not contain exactly one certificate or CRL
1 added, 0 removed; done.
Running hooks in /etc/ca-certificates/update.d...
done.
```

```console runnable node=3
$ sudo systemctl stop share
```

## nginx in front

nginx's site for the office is two server blocks. One on port 80, which answers every request with a redirect to the same address on HTTPS. One on 443, with the certificate and the key, which passes everything to the backend:

```console runnable node=2
$ sudo tee /etc/nginx/sites-available/office >/dev/null <<'EOF'
> server {
>     listen 80;
>     server_name www.office.test;
>     return 301 https://$host$request_uri;
> }
>
> server {
>     listen 443 ssl;
>     server_name www.office.test;
>     ssl_certificate     /etc/ssl/office/www.crt;
>     ssl_certificate_key /etc/ssl/office/www.key;
>     access_log syslog:server=unix:/dev/log,tag=nginx,nohostname;
>
>     location / {
>         proxy_pass http://127.0.0.1:8080;
>         proxy_set_header Host $host;
>         proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
>     }
> }
> EOF
$ sudo rm /etc/nginx/sites-enabled/default
$ sudo ln -s ../sites-available/office /etc/nginx/sites-enabled/
$ sudo nginx -t
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
$ sudo systemctl enable --now nginx
Synchronizing state of nginx.service with SysV service script with /usr/lib/systemd/systemd-sysv-install.
Executing: /usr/lib/systemd/systemd-sysv-install enable nginx
Created symlink '/etc/systemd/system/multi-user.target.wants/nginx.service' → '/usr/lib/systemd/system/nginx.service'.
```

`$request_uri` is the path and query the client asked for, so a redirect keeps them: an old `http://` link to a page lands on the same page. `proxy_pass` names the backend. The two headers tell it what nginx knows and it can't: the name the client asked for, and the client's address, since every request the backend sees comes from `127.0.0.1`. `access_log` sends nginx's log of requests to the machine's syslog socket, tagged `nginx`, which is where the last section picks it up; `nohostname` leaves the host name out of the line because syslog adds its own. `nginx -t` reads the configuration without changing anything, which is the step before every start and reload.

From `www` itself, by name, through the office's DNS and the office's CA:

```console runnable node=2
$ curl -sS https://www.office.test/team.html
<!doctype html>
<title>The team</title>
<h1>The team</h1>
<p>Four people, two desks and one coffee machine.</p>
$ curl -sSI http://www.office.test/team.html | grep -E '^(HTTP|Location)'
HTTP/1.1 301 Moved Permanently
Location: https://www.office.test/team.html
$ sudo journalctl -u office-site -n 2 -o cat
127.0.0.1 - - [01/Nov/2026 13:33:25] "GET / HTTP/1.1" 200 -
127.0.0.1 - - [01/Nov/2026 13:33:38] "GET /team.html HTTP/1.0" 200 -
```

The page, over HTTPS, with no `-k` and no `--cacert`: the machine trusts the office's CA, and the certificate names `www.office.test`. The plain HTTP request gets a 301 and a `Location`, and never reaches the backend. The backend's log has two requests: the one before nginx, from curl, and the one through nginx, in HTTP/1.0, which is what nginx speaks to a backend unless `proxy_http_version` says otherwise. Both come from `127.0.0.1`.

And from a desk, the way the office will use it:

```console runnable node=1
$ sudo ip netns exec pc1 curl -sS https://www.office.test/team.html
<!doctype html>
<title>The team</title>
<h1>The team</h1>
<p>Four people, two desks and one coffee machine.</p>
```

## The logs, on `ops`

Each machine keeps its own logs, and a machine that someone breaks into can have its logs rewritten by them. Sending a copy of every line to another machine, as it's written, keeps a record the first machine can't change. `ops` takes them, with rsyslog, over TCP, which unlike UDP says when a line didn't arrive:

```console runnable node=3
$ sudo install -d -o syslog -g adm -m 755 /var/log/remote
$ sudo tee /etc/rsyslog.d/10-remote.conf >/dev/null <<'EOF'
> # logs from the office's machines, over TCP, one file a machine
> module(load="imtcp")
> template(name="perhost" type="string" string="/var/log/remote/%HOSTNAME:::secpath-replace%.log")
> ruleset(name="remote") {
>     action(type="omfile" dynaFile="perhost")
> }
> input(type="imtcp" port="514" ruleset="remote")
> EOF
$ sudo rsyslogd -N1
rsyslogd: version 8.2512.0, config validation run (level 1), master config /etc/rsyslog.conf
rsyslogd: End of config validation run. Bye.
$ sudo systemctl enable rsyslog
Created symlink '/etc/systemd/system/syslog.service' → '/usr/lib/systemd/system/rsyslog.service'.
Created symlink '/etc/systemd/system/multi-user.target.wants/rsyslog.service' → '/usr/lib/systemd/system/rsyslog.service'.
$ sudo systemctl restart rsyslog
$ ss -Hltn 'sport = :514'
LISTEN                 0                       25                                       0.0.0.0:514                                   0.0.0.0:*
LISTEN                 0                       25                                          [::]:514                                      [::]:*
```

`imtcp` listens on 514. Its input is bound to a ruleset of its own, `remote`, so what arrives over the network goes through that ruleset alone and never into `/var/log/syslog` with `ops`'s own lines, which carry on as before. The ruleset's one action writes each line to a file named by a template: `/var/log/remote/`, the host name the sender put in the line, `.log`. A host name is whatever the sender says it is, and `secpath-replace` replaces any `/` in it, so no sender can name a file outside the directory. The directory belongs to `syslog`, because rsyslog gives up root once it has opened its port, and from then on it writes as that user. `rsyslogd -N1` reads the configuration and checks it, which is `nginx -t` for rsyslog.

Anyone who can reach port 514 can now write lines into `ops`'s files. *Secure it* adds the firewall that says who can.

`www` sends everything to `ops`:

```console runnable node=2
$ sudo tee /etc/rsyslog.d/90-forward.conf >/dev/null <<'EOF'
> # everything to ops, over TCP, queued while ops is away
> *.* action(type="omfwd" target="ops.office.test" port="514" protocol="tcp"
>            queue.type="LinkedList" queue.filename="forward" queue.saveOnShutdown="on"
>            action.resumeRetryCount="-1")
> EOF
$ sudo systemctl enable rsyslog
Created symlink '/etc/systemd/system/syslog.service' → '/usr/lib/systemd/system/rsyslog.service'.
Created symlink '/etc/systemd/system/multi-user.target.wants/rsyslog.service' → '/usr/lib/systemd/system/rsyslog.service'.
$ sudo systemctl restart rsyslog
$ logger -t office "www sends its logs to ops"
```

`*.*` is every facility at every priority. `omfwd` forwards; the three settings after the target are what happens when `ops` isn't there. The action gets a queue of its own, in memory, that spills to a file named `forward` when it's long and is saved when rsyslog stops, and `resumeRetryCount="-1"` retries for ever rather than throwing lines away. Without a queue of its own, a forward to a machine that's down would hold up every other action, `/var/log/syslog` included.

`gw` the same:

```console runnable node=1
$ sudo tee /etc/rsyslog.d/90-forward.conf >/dev/null <<'EOF'
> # everything to ops, over TCP, queued while ops is away
> *.* action(type="omfwd" target="ops.office.test" port="514" protocol="tcp"
>            queue.type="LinkedList" queue.filename="forward" queue.saveOnShutdown="on"
>            action.resumeRetryCount="-1")
> EOF
$ sudo systemctl enable rsyslog
Created symlink '/etc/systemd/system/syslog.service' → '/usr/lib/systemd/system/rsyslog.service'.
Created symlink '/etc/systemd/system/multi-user.target.wants/rsyslog.service' → '/usr/lib/systemd/system/rsyslog.service'.
$ sudo systemctl restart rsyslog
$ logger -t office "gw sends its logs to ops"
```

On `ops`, a file for each:

```console runnable node=3
$ ls /var/log/remote
lab1.log  lab2.log
$ grep -h 'sends its logs' /var/log/remote/*.log
2026-11-01T13:33:47+00:00 lab1 office: gw sends its logs to ops
2026-11-01T13:33:44+00:00 lab2 office: www sends its logs to ops
```

The files are named `lab1` and `lab2`, the machines' host names, which is what each puts in its lines. A plan that calls them `gw` and `www` would give them those host names with `hostnamectl`; in the lab they keep the names the nodes know them by.

## One request, end to end

From a desk, one more request:

```console runnable node=1
$ sudo ip netns exec pc1 curl -sS -o /dev/null -w '%{http_code}\n' https://www.office.test/team.html
200
```

It went from `pc1` to `gw`, which translated its address and forwarded it to `www`; nginx on `www` took the TLS, logged it and passed it to the backend, which read the file over NFS from `ops`. And the log line came to `ops` too:

```console runnable node=3
$ grep -h 'team.html' /var/log/remote/lab2.log | tail -n 1
2026-11-01T13:33:47+00:00 lab2 nginx: 10.200.1.2 - - [01/Nov/2026:13:33:47 +0000] "GET /team.html HTTP/1.1" 200 112 "-" "curl/8.18.0"
```

The client address in nginx's line is `10.200.1.2`, `gw`'s: `gw` masquerades the LAN, so to `www` every desk is `gw`. That is the price of NAT in a log, and why an office that needs to know which desk asked logs on `gw` as well, where conntrack still knows.

The office now has a website, with its files kept on one machine, served by another, and logged on a third. *Secure it* closes everything the plan doesn't name.

```mistakes
- **An export to everyone.** `/srv/export *(ro)` works, and lets every machine that can reach `ops` read it. Name the client, as the traffic table does.
- **A space between the client and its options.** `/srv/export 10.200.2.2 (ro)` exports to `10.200.2.2` with the defaults, read-write, and to everyone read-only. `exportfs -s` shows what the server made of the line.
- **Mounting `ops:/srv/export/www` with `fsid=0` set.** NFSv4 paths start at the export marked `fsid=0`, so the path is `ops:/www`; the full path is "No such file or directory".
- **A `hard` mount under a web server.** When the file server stops answering, every request waits for ever, and so does every process that touches the mount, `systemctl stop` included.
- **A backend that listens on every address.** `http.server` binds to all of them by default, and then anyone can reach it on 8080 past nginx, its TLS and its log.
- **A certificate with the name in the subject only.** Clients check the subject alternative name; `-copy_extensions copy`, or an extension file, puts it in the certificate.
- **A key copied between machines.** The request travels, and the certificate comes back; a key that has been on two machines has to be trusted on both.
- **Forwarding logs with no queue of its own.** When the log server is down, the forward holds up every other action, and the machine stops writing its own logs too.
- **A log directory rsyslog can't write.** rsyslog drops root after it starts, so a directory owned by root gets no files, and the error is in `journalctl -u rsyslog`.
```

```quiz
id: rs-fsid
question: "`ops` exports `/srv/export` with `fsid=0`. What path does `www` mount to reach `/srv/export/www`?"
options:
  - text: "`ops.office.test:/www`, since `fsid=0` makes `/srv/export` the top of what NFSv4 shows"
    correct: true
  - "`ops.office.test:/srv/export/www`, the path on `ops`"
  - "`ops.office.test:/`, and `www` is a subdirectory of the mount"
  - "`ops.office.test:0/www`"
explain: "NFSv4 shows clients a tree whose root is the export marked `fsid=0`; paths start there."
```

```quiz
id: rs-root-squash
question: "`exportfs -s` lists `root_squash`. What does root on `www` get when it reads `/srv/www`?"
options:
  - text: "The permissions of `nobody`: root on the client is not root on the server"
    correct: true
  - "Root's permissions, as on any filesystem"
  - "Nothing: root can't use the mount at all"
  - "The permissions of `learner`"
explain: "`no_root_squash` would give the client's root the server's root, which is almost never what an export wants."
```

```quiz
id: rs-soft
question: "Why is `soft` the right choice for `/srv/www`, when `hard` is the default?"
options:
  - text: "A read from an `ops` that has stopped answering fails after the retries, instead of hanging the backend for ever, and with a read-only mount there are no half-written files to worry about"
    correct: true
  - "`soft` mounts are faster"
  - "`hard` mounts can't be read-only"
  - "`soft` retries for ever in the background"
explain: "`soft` with a writable mount can lose writes the program thought had succeeded, which is why `hard` is the default."
```

```quiz
id: rs-loopback
question: "The backend listens on `127.0.0.1:8080`. What does that buy?"
options:
  - text: "Only programs on `www` can reach it, so every request from outside goes through nginx, its TLS and its log"
    correct: true
  - "It makes the backend faster than nginx"
  - "It lets the backend run without root"
  - "Nothing, while there's no firewall"
explain: "The loopback address is not on any network: no firewall rule is needed to keep it off one."
```

```quiz
id: rs-dynamic-user
question: "What does `DynamicUser=yes` give `office-site`?"
options:
  - text: "A user made when the service starts and forgotten when it stops, with no line in `/etc/passwd` and the filesystem read-only outside its own temporary directory"
    correct: true
  - "The account of whoever started it"
  - "Root, dropped once the port is open"
  - "A new user with a home directory, created at boot"
explain: "A backend someone breaks into owns no files and can change none."
```

```quiz
id: rs-what-crossed
question: "Making `www`'s certificate, which files crossed the network?"
options:
  - text: "The request, `www`'s certificate and the CA's certificate, all three public; neither key"
    correct: true
  - "`www.key`, so the CA could sign it"
  - "`ca.key`, so `www` could check the signature"
  - "Nothing: `openssl` signs over the network"
explain: "The request proves `www` holds its key without sending it; a certificate is meant to be shown to anyone."
```

```quiz
id: rs-san
question: "A certificate for `CN=www.office.test` with no subject alternative name. What does curl say to `https://www.office.test/`?"
options:
  - text: "It refuses it: current clients check the alternative names, and a certificate with none matches no name"
    correct: true
  - "It accepts it, since the common name matches"
  - "It accepts it with a warning"
  - "It asks the CA for the name"
explain: "`-copy_extensions copy` carries the request's `subjectAltName` into the certificate."
```

```quiz
id: rs-masquerade-log
question: "nginx's line for `pc1`'s request, on `ops`, shows the client as `10.200.1.2`. Why?"
options:
  - text: "`gw` masquerades the LAN, so every desk's request reaches `www` from `gw`'s address"
    correct: true
  - "nginx logs its own address"
  - "rsyslog replaces the address with the sender's"
  - "`pc1` has that address on the LAN"
explain: "To know which desk asked, log on the machine that still knows: `gw`, whose conntrack has both addresses."
```

## Tasks

Each task starts with its machine as *Build the network* left it.

```task
id: rs-export
title: Export the website
node: 3
goal: |
  On `lab3`, make `ops` the website's file server: `/srv/export` exported over NFS to `www`, `10.200.2.2`, and no one else, read-only, as the top of what NFSv4 shows, so that `www` mounts `ops:/www`. The NFS server is enabled, so a boot exports it again.
setup: |
  lab stop
  lab run /usr/local/lib/lab/office-lab built
hints:
  - 'One line in `/etc/exports`: the directory, then the client with its options in brackets, with no space before the bracket.'
  - '`ro`, `fsid=0` and `no_subtree_check`.'
  - '`sudo systemctl enable --now nfs-server`, then `sudo exportfs -s` shows what it exports.'
checks:
  - name: /srv/export, to 10.200.2.2 alone
    timeout: 120
    run: |
      lab run 'exportfs -s | awk "{print \$1, \$2}" | sed "s/(.*//"'
    expect: "/srv/export 10.200.2.2"
  - name: read-only, as the NFSv4 root
    run: |
      lab run 'exportfs -s | grep -o "(.*)" | tr "(,)" "\n\n\n" | grep -xE "ro|fsid=0" | sort'
    expect: |
      fsid=0
      ro
  - name: the NFS server is enabled and running
    run: |
      lab run 'systemctl is-enabled nfs-server; systemctl is-active nfs-server'
    expect: |
      enabled
      active
solution: |
  lab
  echo '/srv/export 10.200.2.2(ro,fsid=0,no_subtree_check)' | sudo tee /etc/exports
  sudo systemctl enable --now nfs-server
```

```task
id: rs-proxy
title: Put nginx in front
node: 2
goal: |
  On `lab2`, the website's backend already answers on `127.0.0.1:8080`, and `www`'s key and certificate from the office's CA are in `/etc/ssl/office`, as `www.key` and `www.crt`. Put nginx in front of it: `https://www.office.test/` passed to the backend, with that certificate, and every `http://www.office.test/` address sent to the same address on HTTPS with a 301. nginx is enabled.
setup: |
  lab stop
  lab run /usr/local/lib/lab/office-lab built
  lab run 'mkdir -p /srv/site && printf "%s\n" "<title>The office</title>" "<h1>The office</h1>" > /srv/site/index.html'
  lab run 'printf "%s\n" "[Service]" "ExecStart=/usr/bin/python3 -m http.server 8080 --bind 127.0.0.1 --directory /srv/site" "DynamicUser=yes" > /etc/systemd/system/office-site.service && systemctl daemon-reload && systemctl start office-site'
  lab run 'install -d /etc/ssl/office && install -m 644 /usr/local/lib/lab/office/www.crt /etc/ssl/office/ && install -m 600 /usr/local/lib/lab/office/www.key /etc/ssl/office/ && cp /usr/local/lib/lab/office/ca.crt /usr/local/share/ca-certificates/office-ca.crt && update-ca-certificates >/dev/null 2>&1'
hints:
  - 'Two `server` blocks in a file in `/etc/nginx/sites-available`, linked from `sites-enabled`: one with `listen 80;` and `return 301 https://$host$request_uri;`, one with `listen 443 ssl;`, `ssl_certificate` and `ssl_certificate_key`.'
  - '`location / { proxy_pass http://127.0.0.1:8080; }` in the HTTPS one.'
  - '`sudo nginx -t`, then `sudo systemctl enable nginx` and a restart.'
checks:
  - name: HTTPS reaches the backend, with the office's certificate
    timeout: 120
    run: |
      lab run 'curl -sS --max-time 5 --resolve www.office.test:443:127.0.0.1 https://www.office.test/ | grep -c "<h1>The office</h1>"'
    expect: "1"
  - name: HTTP is sent to HTTPS, path and all
    run: |
      lab run 'curl -sS --max-time 5 -o /dev/null -w "%{http_code} %{redirect_url}\n" --resolve www.office.test:80:127.0.0.1 http://www.office.test/team.html'
    expect: "301 https://www.office.test/team.html"
  - name: nginx is enabled
    run: |
      lab run 'systemctl is-enabled nginx'
    expect: "enabled"
solution: |
  lab
  printf '%s\n' 'server {' '    listen 80;' '    server_name www.office.test;' '    return 301 https://$host$request_uri;' '}' 'server {' '    listen 443 ssl;' '    server_name www.office.test;' '    ssl_certificate /etc/ssl/office/www.crt;' '    ssl_certificate_key /etc/ssl/office/www.key;' '    location / {' '        proxy_pass http://127.0.0.1:8080;' '    }' '}' | sudo tee /etc/nginx/sites-available/office
  sudo ln -sf ../sites-available/office /etc/nginx/sites-enabled/office
  sudo nginx -t
  sudo systemctl enable nginx
  sudo systemctl restart nginx
```

```task
id: rs-logs
title: Take the office's logs
node: 3
goal: |
  On `lab3`, make `ops` the office's log server: rsyslog takes logs over TCP on port 514 and writes each machine's to a file of its own, `/var/log/remote/`, the host name in the line, `.log`. `ops`'s own logs stay out of that directory, in `/var/log/syslog` as before. rsyslog is enabled.
setup: |
  lab stop
  lab run /usr/local/lib/lab/office-lab built
hints:
  - 'A file in `/etc/rsyslog.d` with `module(load="imtcp")` and `input(type="imtcp" port="514" ruleset="remote")`: the input''s own ruleset keeps what arrives apart from the machine''s own lines.'
  - 'The ruleset is one `action(type="omfile" dynaFile="perhost")`, and the template `perhost` is the file name, with `%HOSTNAME%` in it.'
  - 'rsyslog writes as `syslog`, so the directory is theirs: `sudo install -d -o syslog -g adm /var/log/remote`. `sudo rsyslogd -N1` checks the files; then a restart.'
checks:
  - name: rsyslog listens on TCP 514
    timeout: 120
    run: |
      lab run 'ss -Hltn "sport = :514" | grep -c LISTEN'
    match: '[12]'
  - name: a line sent over TCP lands in the sender's file
    timeout: 60
    run: |
      lab run 'logger -T -n 127.0.0.1 -P 514 -t check "rs-logs remote line"; for i in $(seq 50); do grep -qs "rs-logs remote line" /var/log/remote/lab3.log && break; sleep 0.2; done; cat /var/log/remote/lab3.log 2>/dev/null | grep -c "rs-logs remote line"'
    match: '[1-9][0-9]*'
  - name: ops's own lines stay in /var/log/syslog
    timeout: 60
    run: |
      lab run 'logger -t check "rs-logs local line"; for i in $(seq 50); do grep -qs "rs-logs local line" /var/log/syslog && break; sleep 0.2; done; cat /var/log/remote/*.log 2>/dev/null | grep -c "rs-logs local line"; grep -qs "rs-logs local line" /var/log/syslog && echo "in /var/log/syslog"'
    expect: |
      0
      in /var/log/syslog
  - name: rsyslog is enabled
    run: |
      lab run 'systemctl is-enabled rsyslog'
    expect: "enabled"
solution: |
  lab
  sudo install -d -o syslog -g adm -m 755 /var/log/remote
  printf '%s\n' 'module(load="imtcp")' 'template(name="perhost" type="string" string="/var/log/remote/%HOSTNAME:::secpath-replace%.log")' 'ruleset(name="remote") {' '    action(type="omfile" dynaFile="perhost")' '}' 'input(type="imtcp" port="514" ruleset="remote")' | sudo tee /etc/rsyslog.d/10-remote.conf
  sudo rsyslogd -N1
  sudo systemctl enable rsyslog
  sudo systemctl restart rsyslog
```
