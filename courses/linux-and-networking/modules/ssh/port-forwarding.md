---
id: port-forwarding
title: "Port forwarding"
summary: "Other traffic through an SSH connection: `-L` to reach a port only the server can reach, `inner`'s SSH port among them, `-R` to give the server a port of the client's, `-D` for a SOCKS proxy that `curl --socks5-hostname` and `nc -X 5` use, `-f` and `-N` for a connection that only forwards, the loopback addresses forwards listen on and `GatewayPorts`, `ExitOnForwardFailure`, the server's `AllowTcpForwarding`, `PermitOpen` and `PermitListen`, and X11: `ssh -X`, the display `localhost:10.0`, the cookie `xauth` gives it, and why a trusted X11 client sees your screen."
minutes: 50
sandbox: { addons: [linux-x11] }
objectives:
  - Reach a port that only the server can reach with `ssh -L`, and say which machine connects to the destination
  - Give the server a port of the client's side with `ssh -R`, and say why it listens only on the server's loopback
  - Start a SOCKS proxy with `ssh -D`, and send `curl` and other `ssh` connections through it
  - Run a connection that only forwards with `-f -N`, make it fail when a forward fails, and stop it
  - Say what `ssh -X` sets up on the server, and why X11 forwarding to an untrusted server is a risk
  - Name the server settings that limit forwarding
sources:
  - title: "ssh(1)"
    url: https://manpages.ubuntu.com/manpages/resolute/man1/ssh.1.html
  - title: "ssh_config(5)"
    url: https://manpages.ubuntu.com/manpages/resolute/man5/ssh_config.5.html
  - title: "sshd_config(5)"
    url: https://manpages.ubuntu.com/manpages/resolute/man5/sshd_config.5.html
  - title: "RFC 4254: The Secure Shell (SSH) Connection Protocol"
    url: https://www.rfc-editor.org/rfc/rfc4254
  - title: "LPI 110.3: Securing data with encryption"
    url: https://wiki.lpi.org/wiki/LPIC-1_Objectives_V5.0#110.3_Securing_data_with_encryption
resources:
  - title: "RFC 1928: SOCKS Protocol Version 5"
    url: https://www.rfc-editor.org/rfc/rfc1928
    kind: spec
    note: "The proxy protocol `ssh -D` speaks, and the difference between sending a name and sending an address."
  - title: "xauth(1)"
    url: https://manpages.ubuntu.com/manpages/resolute/man1/xauth.1.html
    kind: reference
    note: "The cookies that let a program use an X display, which `sshd` makes for a forwarded one."
  - title: "curl: SOCKS proxy"
    url: https://everything.curl.dev/usingcurl/proxies/socks.html
    kind: guide
    note: "`--socks5` and `--socks5-hostname`, and the `socks5h://` form of a proxy URL."
---

## A port only the server reaches

An SSH connection carries more than a terminal: it can carry other connections inside it, encrypted with the rest, which is **port forwarding**. Start both machines, `lab2` with `inner`, and log in with a key:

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
```

On `lab2`, start a small web server that listens on `127.0.0.1` only, as an admin page or a database often does. `setsid -f` starts it in the background, in a session of its own:

```console runnable node=2
$ mkdir ~/site; echo 'hello from lab2' > ~/site/index.html

$ setsid -f python3 -m http.server -b 127.0.0.1 -d ~/site 8080 >/dev/null 2>&1

$ curl -s http://127.0.0.1:8080/
hello from lab2
```

`lab2` reaches it; `lab1` cannot, since nothing listens on `lab2`'s network address:

```console runnable node=1
$ curl -sS -m 3 http://lab2:8080/
curl: (7) Failed to connect to lab2 port 8080 after 0 ms: Could not connect to server
```

## -L: local forwarding

**`-L PORT:HOST:HOSTPORT`** makes `ssh` listen on `PORT` on your machine, and send each connection to it through the SSH connection, to the server, which connects to `HOST:HOSTPORT` **from its own side**. `-N` runs no command, and `-f` sends `ssh` into the background once it has logged in, which together leave a connection that only forwards:

```console runnable node=1
$ ssh -f -N -L 9000:127.0.0.1:8080 lab2

$ curl -s http://localhost:9000/
hello from lab2

$ ss -Htlnp 'sport = :9000'
LISTEN           0                128                          127.0.0.1:9000                       0.0.0.0:*            users:(("ssh",pid=243,fd=5))
LISTEN           0                128                              [::1]:9000                          [::]:*            users:(("ssh",pid=243,fd=4))
```

`127.0.0.1` in the forward is `lab2`'s, since `lab2` makes that connection: the page came from the server that listens only there. The listener on `lab1` is `ssh`'s, on `lab1`'s own loopback addresses, so only `lab1` can use it; `-L 0.0.0.0:9000:…`, or `-g`, would open it to `lab1`'s network, which you rarely want.

`HOST` can be any machine the server reaches, not only itself. `inner` is on a network only `lab2` reaches:

```console runnable node=1
$ ssh -o ConnectTimeout=3 inner true
ssh: Could not resolve hostname inner: Temporary failure in name resolution

$ ssh -f -N -L 2222:inner:22 lab2

$ ssh -p 2222 -o StrictHostKeyChecking=accept-new localhost hostname
Warning: Permanently added '[localhost]:2222' (ED25519) to the list of known hosts.
inner

$ ssh-keygen -F '[localhost]:2222' | head -1
# Host [localhost]:2222 found: line 4
```

`lab1` cannot even resolve `inner`; `lab2` resolves it, and connects. The second `ssh` went to `lab1`'s port 2222, so to `inner`'s `sshd` inside the first connection, and logged in with the same key, since `inner` shares `lab2`'s accounts; its host key is stored as `[localhost]:2222`, the name and port it was reached by. *Jump hosts and multiplexing* does this in one command with `ProxyJump`.

A forward whose port is taken does not stop `ssh`:

```console runnable node=1
$ ssh -f -N -L 9000:127.0.0.1:8080 lab2; echo $?
bind [127.0.0.1]:9000: Address already in use
channel_setup_fwd_listener_tcpip: cannot listen to port: 9000
Could not request local forwarding.
0

$ ssh -o ExitOnForwardFailure=yes -f -N -L 9000:127.0.0.1:8080 lab2; echo $?
bind [127.0.0.1]:9000: Address already in use
channel_setup_fwd_listener_tcpip: cannot listen to port: 9000
Could not request local forwarding.
255
```

The first warns and stays connected, exit status 0, forwarding nothing; with **`ExitOnForwardFailure yes`** a script finds out, from status 255.

## -R: remote forwarding

**`-R PORT:HOST:HOSTPORT`** is the other way round: the **server** listens on `PORT`, and each connection to it comes back through the SSH connection to the client, which connects to `HOST:HOSTPORT` from **its** side. Give `lab1` a web server of its own, on its loopback:

```console runnable node=1
$ mkdir ~/site; echo 'hello from lab1' > ~/site/index.html

$ setsid -f python3 -m http.server -b 127.0.0.1 -d ~/site 8081 >/dev/null 2>&1

$ ssh -f -N -R 9001:127.0.0.1:8081 lab2
```

```console runnable node=2
$ ss -Htln 'sport = :9001'
LISTEN                 0                      128                                    127.0.0.1:9001                                   0.0.0.0:*
LISTEN                 0                      128                                        [::1]:9001                                      [::]:*

$ curl -s http://localhost:9001/
hello from lab1
```

`lab2` reached `lab1`'s page, which listens only on `lab1`'s loopback, through a connection `lab1` opened. That is how a machine behind NAT, which nothing can connect to, offers a port somewhere else; it is also how someone who got a shell inside a network makes a way back in, which is why servers limit it, below. The listener is on the server's loopback, and asking for every address does not change that:

```console runnable node=1
$ ssh -f -N -R 0.0.0.0:9003:127.0.0.1:8081 lab2
```

```console runnable node=2
$ ss -Htln 'sport = :9003'
LISTEN                 0                      128                                    127.0.0.1:9003                                   0.0.0.0:*
LISTEN                 0                      128                                        [::1]:9003                                      [::]:*
```

The server's **`GatewayPorts`**, `no` by default, decides: `yes` makes every remote forward listen on all addresses, and `clientspecified` lets the client choose, as it tried to here.

```figure port-forwarding
```

## -D: a SOCKS proxy

**`-D PORT`** listens on `PORT` as a **SOCKS proxy**: a program tells the proxy where it wants to connect, and the server connects there, so one forward reaches anything the server reaches. `curl` speaks SOCKS; `--socks5-hostname` sends the name, which the server resolves, and `--socks5` resolves it first on your machine:

```console runnable node=1
$ ssh -f -N -D 1080 lab2

$ curl -s --socks5-hostname localhost:1080 http://localhost:8080/
hello from lab2

$ ssh -o ProxyCommand='nc -X 5 -x localhost:1080 %h %p' -o StrictHostKeyChecking=accept-new inner hostname
Warning: Permanently added 'inner' (ED25519) to the list of known hosts.
inner
```

`localhost` through the proxy was `lab2`'s, since `lab2` resolved it. **`ProxyCommand`** gives `ssh` a command whose input and output stand in for the network, and `nc -X 5 -x` connects through a SOCKS 5 proxy, `%h` and `%p` being the host and port: `ssh` reached `inner` through the proxy, and stored its host key a second time, under the name `inner`, since `known_hosts` matches the name you connect to. A browser set to use `localhost:1080` as its SOCKS proxy, with names resolved by the proxy, browses as if from the server.

The forwards are background `ssh` processes, and stop like any others:

```console runnable node=1
$ pgrep -a -u learner -x ssh
243 ssh -f -N -L 9000:127.0.0.1:8080 lab2
285 ssh -f -N -L 2222:inner:22 lab2
317 ssh -f -N -L 9000:127.0.0.1:8080 lab2
359 ssh -f -N -R 9001:127.0.0.1:8081 lab2
371 ssh -f -N -R 0.0.0.0:9003:127.0.0.1:8081 lab2
382 ssh -f -N -D 1080 lab2

$ pkill -u learner -x ssh; pgrep -c -u learner -x ssh
0
```

The third is the one whose forward failed, still connected, and forwarding nothing, as `ExitOnForwardFailure` would have prevented.

## X11 forwarding

X11 is the classic Unix window system: a program draws by connecting to an **X server**, the one showing your screen, which **`DISPLAY`** names. **`ssh -X`** forwards that connection, so a graphical program started on the server opens its window on your screen. This lesson installed `xauth` and some small X programs on both machines, but the sandbox has no screen, and no X server, so you will see everything `ssh` sets up, and then the program failing to find a screen. Without `DISPLAY`, `ssh -X` does nothing, quietly:

```console runnable node=1
$ echo "${DISPLAY:-none}"
none

$ ssh -X lab2 'echo "DISPLAY=$DISPLAY"'
DISPLAY=

$ ssh -v -X lab2 true 2>&1 | grep 'X11 forwarding'
debug1: X11 forwarding requested but DISPLAY not set
```

Set `DISPLAY` to `:0`, the first display on this machine, as a desktop session would:

```console runnable node=1
$ DISPLAY=:0 ssh -X lab2 'echo "DISPLAY=$DISPLAY"; xauth list; ss -Htln "sport = :6010"'
Warning: No xauth data; using fake authentication data for X11 forwarding.
/usr/bin/xauth:  file /home/learner/.Xauthority does not exist
DISPLAY=localhost:10.0
lab2/unix:10  MIT-MAGIC-COOKIE-1  99bae31a99eee3aa92df51bace3d1fef
LISTEN 0      128    127.0.0.1:6010 0.0.0.0:*
LISTEN 0      128        [::1]:6010    [::]:*
```

- On `lab2`, `sshd` listens on `localhost:6010`, display 10, since **`X11DisplayOffset 10`** keeps forwarded displays clear of real ones, and sets `DISPLAY=localhost:10.0` in the session.
- `sshd` ran **`xauth`** to give that display a **cookie**, `MIT-MAGIC-COOKIE-1`, a random secret a program must show to use the display; `xauth` complained that `~/.Xauthority`, the file cookies are kept in, did not exist yet, and made it.
- `No xauth data` is `lab1`'s side: it has no cookie for `:0`, since there is no X server here to have made one, so `ssh` invented one for the server to use.

Then an X program on `lab2`:

```console runnable node=1
$ DISPLAY=:0 ssh -X lab2 xeyes; echo $?
Warning: No xauth data; using fake authentication data for X11 forwarding.
connect /tmp/.X11-unix/X0: No such file or directory
Error: Can't open display: localhost:10.0
1
```

`xeyes` connected to `localhost:10.0`, `sshd` sent that connection back through SSH, and `ssh` on `lab1` tried the display it was told, `:0`, whose socket `/tmp/.X11-unix/X0` does not exist. On a desktop, that last step reaches your screen, and the eyes appear.

An X program that can use your display can also read what you type in every window, and take pictures of the screen. `-X` was meant to give it limited, **untrusted** access, and `-Y` full, **trusted** access; but Debian and Ubuntu set **`ForwardX11Trusted yes`**, so `-X` is trusted too, since many programs break when untrusted. Untrusted access needs a cookie from a real X server, so here it fails:

```console runnable node=1
$ DISPLAY=:0 ssh -o ForwardX11Trusted=no -X lab2 'echo "DISPLAY=$DISPLAY"'
Warning: untrusted X11 forwarding setup failed: xauth key data not generated
DISPLAY=
```

Forward X11 only to servers whose root you trust, as with the agent; the server's **`X11Forwarding`** decides whether it is allowed at all. On a Wayland desktop, `ssh -X` still works through **XWayland**, and `waypipe` forwards Wayland programs the same way.

## The server's limits

```console runnable node=2
$ sudo sshd -T | grep -E '^(allowtcpforwarding|allowstreamlocalforwarding|gatewayports|permitopen|permitlisten|x11forwarding|disableforwarding) '
x11forwarding yes
gatewayports no
allowtcpforwarding yes
disableforwarding no
allowstreamlocalforwarding yes
permitopen any
permitlisten any
```

- **`AllowTcpForwarding`**: `yes`, or `no`, `local` for `-L` and `-D` only, or `remote` for `-R` only.
- **`PermitOpen`** limits where `-L` and `-D` may connect, as `host:port`, and **`PermitListen`** where `-R` may listen.
- **`DisableForwarding yes`** turns off every kind, X11 and the agent too.
- In `authorized_keys`, `restrict` does the same for one key, and `permitopen="host:port"` and `permitlisten="port"` give it back for one destination.

A user with a shell can run their own programs to forward traffic whatever these say; they matter most for accounts that have no shell, such as a key with `command=`, or a `Match` block for a group of tunnel-only users.

```console runnable node=1
$ exit
logout
```

```console runnable node=2
$ exit
logout
```

```mistakes
- **Reading `-L 9000:localhost:80` as your own `localhost`.** The server connects to the destination, so `localhost` there is the server.
- **Opening a forward to everyone with `-L 0.0.0.0:…` or `-g`.** Anyone on your network can then use the tunnel; leave forwards on the loopback.
- **Expecting `-R 0.0.0.0:…` to listen on every address.** The server's `GatewayPorts` decides, and its default keeps remote forwards on its loopback.
- **A script that keeps running when its forward failed.** Without `ExitOnForwardFailure yes`, `ssh` warns, stays connected and forwards nothing.
- **`--socks5` when the name only resolves on the server's side.** It resolves the name on your machine first; use `--socks5-hostname`, or `socks5h://` in a proxy URL.
- **Leaving `-f -N` connections running.** They forward until killed; `pgrep -a -x ssh` finds them.
- **Forwarding X11 to a server you do not trust.** A trusted X client can read your keystrokes and screen, and `-X` is trusted on Ubuntu.
- **Turning off `AllowTcpForwarding` and calling the server sealed.** A user with a shell can forward with their own programs; the setting matters for accounts without one.
```

```quiz
id: pf-dest
question: "On `laptop`, you run `ssh -L 5432:localhost:5432 db1`. Which machine's port 5432 does `psql -h localhost -p 5432` on `laptop` reach?"
options:
  - text: "`db1`'s, since `db1` connects to `localhost:5432` from its own side"
    correct: true
  - "`laptop`'s"
  - "Neither: `localhost` cannot be forwarded"
  - "Whichever answers first"
explain: "The listener is on `laptop`; the destination is connected to by the server, so `localhost` there is `db1`."
```

```quiz
id: pf-remote-what
question: "What does `ssh -R 8022:localhost:22 relay` set up?"
options:
  - text: "`relay` listens on port 8022, and connections to it come back to port 22 on your machine"
    correct: true
  - "Your machine listens on 8022 and forwards to `relay`'s port 22"
  - "`relay` forwards its port 22 to port 8022 on your machine"
  - "A SOCKS proxy on port 8022"
explain: "A remote forward puts the listener on the server and connects from the client's side, which lets a machine behind NAT be reached through `relay`."
```

```quiz
id: pf-gateway
question: "With `ssh -R 0.0.0.0:9000:localhost:80 relay`, `relay` listens only on 127.0.0.1:9000. Why?"
options:
  - text: "`relay`'s `GatewayPorts` is `no`, which keeps remote forwards on its loopback"
    correct: true
  - "`0.0.0.0` means loopback to `ssh`"
  - "`AllowTcpForwarding local` is set"
  - "Remote forwards cannot listen on other addresses"
explain: "`GatewayPorts yes` or `clientspecified` on the server would let it listen on every address."
```

```quiz
id: pf-socks-what
question: "What does `ssh -D 1080 bastion` give you?"
options:
  - text: "A SOCKS proxy on your port 1080, whose connections `bastion` makes"
    correct: true
  - "A web proxy on `bastion`'s port 1080"
  - "A forward of your port 1080 to `bastion`'s port 1080"
  - "A VPN interface"
explain: "Each program using the proxy says where to connect, and the server connects there; one forward reaches anything `bastion` reaches."
```

```quiz
id: pf-socks-name
question: "`intranet.corp` resolves only inside the server's network. Which `curl` reaches it through `ssh -D 1080`?"
options:
  - text: "`curl --socks5-hostname localhost:1080 http://intranet.corp/`"
    correct: true
  - "`curl --socks5 localhost:1080 http://intranet.corp/`"
  - "`curl -x http://localhost:1080 http://intranet.corp/`"
  - "`curl http://localhost:1080/intranet.corp/`"
explain: "`--socks5-hostname` passes the name to the proxy, which resolves it on the far side; `--socks5` would resolve it locally and fail."
```

```quiz
id: pf-fn
question: "What do `-f` and `-N` do together in `ssh -f -N -L 9000:db:5432 bastion`?"
options:
  - text: "Run no remote command, and go into the background once logged in, leaving a connection that only forwards"
    correct: true
  - "Forward without encryption"
  - "Keep the forward after the machine restarts"
  - "Forward only new connections"
explain: "`-N` is no command, `-f` is the background; the connection forwards until the process is killed."
```

```quiz
id: pf-x11-display
question: "After `ssh -X server`, `DISPLAY` on the server is `localhost:10.0`. What is listening there?"
options:
  - text: "`sshd`, on port 6010, which sends each X connection back to your display"
    correct: true
  - "An X server the login started on the server"
  - "Your X server, reached directly over the network"
  - "`xauth`"
explain: "Display 10 is port 6000 + 10; `X11DisplayOffset 10` keeps forwarded displays clear of real ones, and `X11UseLocalhost yes` keeps them on the loopback."
```

```quiz
id: pf-x11-trust
question: "Why forward X11 only to servers you trust?"
options:
  - text: "A trusted X client on the server can read your keystrokes and screen, and `-X` is trusted on Ubuntu"
    correct: true
  - "X11 forwarding sends your password to the server"
  - "The server can log in to your machine through the display"
  - "X11 traffic is not encrypted inside SSH"
explain: "Root on the server can use the forwarded display's cookie; `ForwardX11Trusted yes` makes `-X` the same as `-Y`."
```

```task
id: pf-local
title: A page behind the server
goal: |
  On `lab1`, a web server listens on `127.0.0.1:8080` only. Pretend it is far away: through an SSH connection as `kim@lab1`, in the background, make it answer on `lab1`'s port 9000, so that `curl http://localhost:9000/` gets the page. The forward listens on the loopback only. Your key is installed for `kim`.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/ssh-lab; mkdir -p /srv/pf; echo "the far page" > /srv/pf/index.html; systemd-run -q --unit=pf-web python3 -m http.server -b 127.0.0.1 -d /srv/pf 8080; su - learner -c "ssh-keygen -q -t ed25519 -N \"\" -f ~/.ssh/id_ed25519"; install -d -m 700 -o kim -g kim /home/kim/.ssh; cp /home/learner/.ssh/id_ed25519.pub /home/kim/.ssh/authorized_keys; chown kim:kim /home/kim/.ssh/authorized_keys; chmod 600 /home/kim/.ssh/authorized_keys' >/dev/null 2>&1
hints:
  - '`-L 9000:127.0.0.1:8080` forwards your port 9000 to the server''s `127.0.0.1:8080`.'
  - '`-f -N` leaves it running in the background with no command.'
  - '`ss -Htlnp "sport = :9000"` shows who listens.'
checks:
  - name: localhost:9000 gets the page
    run: |
      lab run 'curl -s -m 3 http://localhost:9000/'
    expect: "the far page"
  - name: ssh listens on port 9000
    run: |
      lab run 'ss -Htlnp "sport = :9000" | grep -q "((\"ssh\"," && echo ssh'
    expect: "ssh"
  - name: only on the loopback
    run: |
      lab run 'ss -Htln "sport = :9000" | awk "{print \$4}" | grep -v -c -E "^(127\.0\.0\.1|\[::1\]):9000$"'
    expect: "0"
solution: |
  lab
  ssh -o StrictHostKeyChecking=accept-new -f -N -L 9000:127.0.0.1:8080 kim@lab1
```

```task
id: pf-remote
title: A port on the server's side
goal: |
  On `lab1`, a web server listens on `127.0.0.1:8080`. Through an SSH connection as `kim@lab1`, in the background, make the **server** side listen on port 9001 and send connections back to `127.0.0.1:8080` on the client's side, so that `curl http://localhost:9001/` gets the page through `sshd`. Your key is installed for `kim`.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/ssh-lab; mkdir -p /srv/pf; echo "the near page" > /srv/pf/index.html; systemd-run -q --unit=pf-web python3 -m http.server -b 127.0.0.1 -d /srv/pf 8080; su - learner -c "ssh-keygen -q -t ed25519 -N \"\" -f ~/.ssh/id_ed25519"; install -d -m 700 -o kim -g kim /home/kim/.ssh; cp /home/learner/.ssh/id_ed25519.pub /home/kim/.ssh/authorized_keys; chown kim:kim /home/kim/.ssh/authorized_keys; chmod 600 /home/kim/.ssh/authorized_keys' >/dev/null 2>&1
hints:
  - '`-R 9001:127.0.0.1:8080` puts the listener on the server.'
  - '`-f -N` leaves it running in the background with no command.'
  - 'With `-R`, the process listening on 9001 is `sshd`''s, not `ssh`''s.'
checks:
  - name: localhost:9001 gets the page
    run: |
      lab run 'curl -s -m 3 http://localhost:9001/'
    expect: "the near page"
  - name: the server side listens
    run: |
      lab run 'ss -Htlnp "sport = :9001" | grep -q "sshd" && echo sshd'
    expect: "sshd"
solution: |
  lab
  ssh -o StrictHostKeyChecking=accept-new -f -N -R 9001:127.0.0.1:8080 kim@lab1
```

```task
id: pf-socks
title: A SOCKS proxy
goal: |
  On `lab1`, a web server listens on `127.0.0.1:8080`. Through an SSH connection as `kim@lab1`, in the background, start a SOCKS proxy on `lab1`'s port 1080, so that `curl --socks5-hostname localhost:1080 http://localhost:8080/` gets the page through it. Your key is installed for `kim`.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/ssh-lab; mkdir -p /srv/pf; echo "through the proxy" > /srv/pf/index.html; systemd-run -q --unit=pf-web python3 -m http.server -b 127.0.0.1 -d /srv/pf 8080; su - learner -c "ssh-keygen -q -t ed25519 -N \"\" -f ~/.ssh/id_ed25519"; install -d -m 700 -o kim -g kim /home/kim/.ssh; cp /home/learner/.ssh/id_ed25519.pub /home/kim/.ssh/authorized_keys; chown kim:kim /home/kim/.ssh/authorized_keys; chmod 600 /home/kim/.ssh/authorized_keys' >/dev/null 2>&1
hints:
  - '`-D 1080` makes `ssh` a SOCKS proxy on port 1080.'
  - '`-f -N` leaves it running in the background with no command.'
  - '`curl --socks5-hostname localhost:1080 …` uses it.'
checks:
  - name: the page comes through the proxy
    run: |
      lab run 'curl -s -m 3 --socks5-hostname localhost:1080 http://localhost:8080/'
    expect: "through the proxy"
  - name: ssh listens on port 1080
    run: |
      lab run 'ss -Htlnp "sport = :1080" | grep -q "((\"ssh\"," && echo ssh'
    expect: "ssh"
solution: |
  lab
  ssh -o StrictHostKeyChecking=accept-new -f -N -D 1080 kim@lab1
```
