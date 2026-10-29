---
id: socket-and-path-activation
title: Socket and path activation
summary: "Start a service when a client first connects, or when a file appears: the sockets systemd listens on, a socket unit and the service it hands the socket to, one service a connection with Accept=yes, systemd-socket-activate for trying a program, and path units that watch a folder or a file."
minutes: 45
objectives:
  - List the sockets systemd listens on with `systemctl list-sockets`, and say which service each one starts
  - Say what socket activation gives a machine, services that start in parallel and on demand, and restarts that lose no connection
  - Write a socket unit for a service, enable the socket and not the service, and read `LISTEN_FDS` in the service
  - Run one service a connection with `Accept=yes`, a template service and `StandardInput=socket`
  - Try a program with a socket from `systemd-socket-activate` before writing units for it
  - Start a service when a folder fills or a file changes, with `DirectoryNotEmpty=`, `PathExists=` and `PathChanged=`
sources:
  - title: "systemd.socket(5)"
    url: https://man7.org/linux/man-pages/man5/systemd.socket.5.html
  - title: "systemd.path(5)"
    url: https://man7.org/linux/man-pages/man5/systemd.path.5.html
  - title: "sd_listen_fds(3)"
    url: https://man7.org/linux/man-pages/man3/sd_listen_fds.3.html
  - title: "systemd-socket-activate(1)"
    url: https://man7.org/linux/man-pages/man1/systemd-socket-activate.1.html
  - title: "systemd.exec(5)"
    url: https://man7.org/linux/man-pages/man5/systemd.exec.5.html
  - title: "daemon(7)"
    url: https://man7.org/linux/man-pages/man7/daemon.7.html
resources:
  - title: "systemd for Developers I: socket activation"
    url: https://0pointer.de/blog/projects/socket-activation.html
    kind: article
    note: "Why systemd opens the sockets itself, from the man who wrote it, and how a daemon takes them over, with the code."
  - title: "systemd for Administrators, Part XI: inetd services"
    url: https://0pointer.de/blog/projects/inetd.html
    kind: article
    note: "An inetd service turned into a socket and a template service with Accept=yes, one step at a time."
---

## The sockets a machine has

A **socket unit**, a file that ends in `.socket`, is a socket that systemd opens and listens on itself. The service that answers it starts when the first client connects, and systemd hands it the socket. **`systemctl list-sockets`** lists the sockets systemd holds:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ mkdir -p ~/lab/systemd/socket-and-path-activation; cd ~/lab/systemd/socket-and-path-activation

$ systemctl list-sockets
LISTEN                                       UNIT                                 ACTIVATES
route 1361                                   systemd-networkd.socket              systemd-networkd.service
/run/dbus/system_bus_socket                  dbus.socket                          dbus.service
/run/host/unix-export/ssh                    sshd-unix-export.socket              -
/run/ssh-unix-local/socket                   sshd-unix-local.socket               -
/run/systemd/io.systemd.AskPassword          systemd-ask-password.socket          -
/run/systemd/io.systemd.Credentials          systemd-creds.socket                 -
/run/systemd/io.systemd.FactoryReset         systemd-factory-reset.socket         -
/run/systemd/io.systemd.Hostname             systemd-hostnamed.socket             systemd-hostnamed.service
/run/systemd/io.systemd.Import               systemd-importd.socket               systemd-importd.service
/run/systemd/io.systemd.Login                systemd-logind-varlink.socket        systemd-logind.service
/run/systemd/io.systemd.MuteConsole          systemd-mute-console.socket          -
/run/systemd/io.systemd.sysext               systemd-sysext.socket                -
/run/systemd/journal/dev-log                 systemd-journald-dev-log.socket      systemd-journald.service
/run/systemd/journal/socket                  systemd-journald.socket              systemd-journald.service
/run/systemd/journal/stdout                  systemd-journald.socket              systemd-journald.service
/run/systemd/machine/io.systemd.Machine      systemd-machined.socket              systemd-machined.service
/run/systemd/machine/io.systemd.MachineImage systemd-machined.socket              systemd-machined.service
/run/systemd/netif/io.systemd.Network        systemd-networkd-varlink.socket      systemd-networkd.service
/run/systemd/resolve.hook/io.systemd.Network systemd-networkd-resolve-hook.socket systemd-networkd.service

19 sockets listed.
Pass --all to see loaded but inactive sockets, too.
```

- **`LISTEN`** is what the socket listens on. Most here are Unix sockets, files in `/run`; `route 1361` is a netlink socket, the kernel's channel for network changes, and a network socket would be an address and a port.
- **`UNIT`** is the socket unit, and **`ACTIVATES`** the service it starts. One unit can hold several sockets, as `systemd-journald.socket` does.
- **`-`** is a socket that starts a new service for each connection, so there is no one service to name. Below.

journald has three of them: `dev-log` for programs that call `syslog()`, `socket` for the journal's own messages, and `stdout` for what services write. Every program on the machine writes to them, and they are there before journald runs, and while it restarts.

The ones in `/run/systemd/io.systemd.*` speak varlink, systemd's own protocol for asking its services: `systemd-hostnamed`, which answers `hostnamectl`, runs only when something asks it.

```console runnable
$ systemctl show -p Accept --value systemd-creds.socket dbus.socket
yes

no
```

**`Accept=`** decides it: `no`, one service gets the listening socket and takes every connection, as `dbus.service` does; `yes`, systemd takes each connection itself and starts a new service for it, as for `systemd-creds`.

## Why a socket first

Three things come from systemd holding the socket and not the service:

- **Boot in parallel.** At boot systemd opens every socket at once, then starts the services. A client that connects to `/run/dbus/system_bus_socket` before D-Bus is up waits in the socket's queue and is answered when it is, so the client need not be ordered after D-Bus.
- **On demand.** A service nobody connects to never runs, and uses nothing.
- **Restarts lose nothing.** The socket stays open while its service restarts, and the connections that come in between wait for the new one.

Ubuntu ships OpenSSH this way. The lab machine does not run it, and its files are there:

```console runnable
$ systemctl is-enabled ssh.socket ssh.service
disabled
disabled

$ systemctl cat ssh.socket | grep -v '^#'
[Unit]
Description=OpenBSD Secure Shell server socket
Before=sockets.target ssh.service
ConditionPathExists=!/etc/ssh/sshd_not_to_be_run

[Socket]
ListenStream=0.0.0.0:22
ListenStream=[::]:22
BindIPv6Only=ipv6-only
Accept=no
FreeBind=yes

[Install]
WantedBy=sockets.target
RequiredBy=ssh.service

$ ls /usr/lib/systemd/system-generators/ | grep ssh
sshd-socket-generator
systemd-ssh-generator
```

- **`ListenStream=`** is a stream socket, TCP for an address and a port, here port 22 on every IPv4 and IPv6 address. `ListenDatagram=` is UDP, and a path is a Unix socket.
- **`Accept=no`**: `ssh.service` gets the listening socket, and `sshd` takes the connections.
- **`WantedBy=sockets.target`**: enabling the socket starts it at boot. With `ssh.socket` enabled, `sshd` starts with the first login.
- **`RequiredBy=ssh.service`**: enabling the socket also makes the service need it, so `ssh.service` started by hand takes the socket too.
- With the port in the socket, `Port 2222` in `/etc/ssh/sshd_config` would change nothing by itself. Ubuntu's **`sshd-socket-generator`** reads `sshd_config` at every `daemon-reload` and writes its ports into a drop-in for the socket, so a port change is `sudo systemctl daemon-reload` and `sudo systemctl restart ssh.socket`.
- **`systemd-ssh-generator`** is systemd's own. It made the two `sshd-unix-*` sockets in the list, which let a program on this machine, or the host the machine runs on, reach `sshd` with no network.

## A socket of your own

A small web server for a folder of notes, written for socket activation: it does not open a port, and serves on the socket it is given as file descriptor 3:

```sh runnable
sudo tee /usr/local/bin/serve-fd3 > /dev/null <<'EOF'
#!/usr/bin/python3
# serve the folder it runs in, on the socket systemd passes as file descriptor 3
import http.server, os, socket, sys
print("LISTEN_FDS =", os.environ.get("LISTEN_FDS"), "LISTEN_PID =", os.environ.get("LISTEN_PID"), file=sys.stderr)
srv = http.server.HTTPServer(("", 0), http.server.SimpleHTTPRequestHandler, bind_and_activate=False)
srv.socket = socket.socket(fileno=3)
srv.serve_forever()
EOF
sudo chmod +x /usr/local/bin/serve-fd3
sudo mkdir -p /srv/notes
echo 'Remember the milk.' | sudo tee /srv/notes/todo.txt > /dev/null
sudo tee /etc/systemd/system/notes.socket > /dev/null <<'EOF'
[Unit]
Description=Notes socket

[Socket]
ListenStream=127.0.0.1:8085

[Install]
WantedBy=sockets.target
EOF
sudo tee /etc/systemd/system/notes.service > /dev/null <<'EOF'
[Unit]
Description=Notes web server

[Service]
WorkingDirectory=/srv/notes
ExecStart=/usr/local/bin/serve-fd3
EOF
sudo systemctl daemon-reload
```

- `notes.socket` starts `notes.service`, by the name. **`Service=`** in `[Socket]` names another.
- The service has no `[Install]`: the socket is what starts at boot, and the service starts when it is needed.
- `bind_and_activate=False` keeps Python's server from opening a port of its own, and `socket.socket(fileno=3)` takes the one systemd passed.

```console runnable
$ sudo systemctl start notes.socket

$ systemctl is-active notes.socket notes.service
active
inactive

$ sudo ss -Hltnp 'sport = :8085' | tr -s ' '
LISTEN 0 4096 127.0.0.1:8085 0.0.0.0:* users:(("systemd",pid=1,fd=36))
```

`-H` leaves out the header, and `tr -s ' '` squeezes the columns `ss` pads to the terminal's width. The port listens, and the process that holds it is systemd, PID 1. Nothing serves yet. The first client:

```console runnable
$ curl -s http://127.0.0.1:8085/todo.txt
Remember the milk.

$ systemctl is-active notes.service
active

$ sudo journalctl -u notes -o cat
Started notes.service - Notes web server.
LISTEN_FDS = 1 LISTEN_PID = 339
127.0.0.1 - - [29/Oct/2026 15:35:09] "GET /todo.txt HTTP/1.1" 200 -
```

curl connected to systemd's socket, systemd started `notes.service`, and the server answered on the same connection. What the service was given:

- **File descriptors from 3 on**, one per socket in the socket unit: 0, 1 and 2 are standard input, output and error.
- **`LISTEN_FDS`**, how many there are, here 1.
- **`LISTEN_PID`**, the PID they are meant for, so a child the service starts does not take them as well.

A program in C reads them with **`sd_listen_fds(3)`**. Programs written for it include `sshd`, CUPS, Docker's `docker.socket` and most of systemd's own.

```console runnable
$ sudo systemctl stop notes.service
Stopping 'notes.service', but its triggering units are still active:
notes.socket

$ curl -s http://127.0.0.1:8085/todo.txt
Remember the milk.

$ systemctl is-active notes.service
active

$ sudo systemctl stop notes.socket notes.service
```

Stopping the service leaves the socket listening, and the next connection starts the service again, which systemd warns about. To stop it for good, stop the socket and the service together.

## One service a connection: Accept=yes

**`Accept=yes`** makes systemd take each connection itself and start a service for it, with the connection as its socket, as `inetd` did. The service is then a template, `name@.service`, and each connection is an instance:

```sh runnable
sudo tee /etc/systemd/system/clock.socket > /dev/null <<'EOF'
[Unit]
Description=Clock socket

[Socket]
ListenStream=127.0.0.1:7777
Accept=yes
EOF
sudo tee /etc/systemd/system/clock@.service > /dev/null <<'EOF'
[Unit]
Description=Tell the time to one client

[Service]
ExecStart=/bin/date +%%T
StandardOutput=socket
EOF
sudo systemctl daemon-reload
```

- **`StandardOutput=socket`**: what `date` writes goes to the client. **`StandardInput=socket`** reads from it, and then the output goes to the client too, unless set otherwise.
- **`%%`** is a `%`: in a unit file `%` starts a specifier, as `%i` is the instance name.

```console runnable
$ sudo systemctl start clock.socket

$ nc -N 127.0.0.1 7777 < /dev/null
15:35:16

$ nc -N 127.0.0.1 7777 < /dev/null
15:35:16

$ sudo journalctl -u 'clock@*' -o cat
Started clock@0-4133-127.0.0.1:7777-127.0.0.1:39884.service - Tell the time to one client (127.0.0.1:39884).
clock@0-4133-127.0.0.1:7777-127.0.0.1:39884.service: Deactivated successfully.
Started clock@1-4134-127.0.0.1:7777-127.0.0.1:39898.service - Tell the time to one client (127.0.0.1:39898).
clock@1-4134-127.0.0.1:7777-127.0.0.1:39898.service: Deactivated successfully.

$ systemctl status clock.socket | grep -e Listen: -e Accepted:
     Listen: 127.0.0.1:7777 (Stream)
   Accepted: 2; Connected: 0;

$ sudo systemctl stop clock.socket
```

- **`nc -N`** connects, sends its input, here nothing, and closes its side when that ends, so `date` answers and the connection ends.
- **The instance name** is the connection's number, a number the kernel gives the socket, and the two ends, the socket's address and the client's.
- **`Accepted: 2; Connected: 0;`**: two connections so far, and none open now.

A process a connection costs a start each time: it fits a connection now and then, and a busy server is `Accept=no`.

## Trying a program: systemd-socket-activate

**`systemd-socket-activate`** listens on a socket and runs a program on it as systemd would, with no unit and no root. **`--inetd`** makes the connection the program's input and output, and **`-a`** runs it once a connection, as `Accept=yes`:

```console runnable
$ (timeout 3 systemd-socket-activate -l 127.0.0.1:9000 --inetd -a /bin/date +%T 2> activate.log &)

$ sleep 1; nc -N 127.0.0.1 9000 < /dev/null
15:35:17

$ sleep 1; cat activate.log
Listening on 127.0.0.1:9000 as 3.
Communication attempt on fd 3.
Connection from 127.0.0.1:53984 to 127.0.0.1:9000
Spawned '/bin/date +%T' as PID 580.
Executing: /bin/date +%T
Child 580 died with code 0
```

The parentheses run it in the background of a subshell, so the shell prints no job lines, and `timeout 3` ends it. Without `-a` and `--inetd` it passes the listening socket as fd 3 with `LISTEN_FDS`, as `notes.socket` did, which tries a server like `serve-fd3` before it has a unit.

## Path units

A **path unit**, `.path`, watches a file or a folder, and starts a unit when it changes. The unit is the service of the same name, or the one **`Unit=`** names. A folder that gets files dropped into it, and a service that moves them on:

```sh runnable
sudo mkdir -p /srv/processed
sudo tee /etc/systemd/system/incoming.path > /dev/null <<'EOF'
[Unit]
Description=Watch /srv/incoming

[Path]
DirectoryNotEmpty=/srv/incoming
MakeDirectory=yes

[Install]
WantedBy=paths.target
EOF
sudo tee /etc/systemd/system/incoming.service > /dev/null <<'EOF'
[Unit]
Description=Move new files on

[Service]
Type=oneshot
ExecStart=/bin/sh -c 'for f in /srv/incoming/*; do mv "$$f" /srv/processed/ && echo "moved $$f"; done'
EOF
sudo systemctl daemon-reload
```

- **`DirectoryNotEmpty=`** starts the service when the folder has anything in it.
- **`MakeDirectory=yes`** creates the folder, if it is missing, before watching it.
- **`$$`** is a `$` for the shell: systemd reads `$f` in `ExecStart=` as its own variable, and an unset one is empty.
- `WantedBy=paths.target` starts the path unit at boot, once enabled.

```console runnable
$ sudo systemctl start incoming.path

$ systemctl status incoming.path | head -n 5
● incoming.path - Watch /srv/incoming
     Loaded: loaded (/etc/systemd/system/incoming.path; disabled; preset: enabled)
     Active: active (waiting) since Thu 2026-10-29 15:35:25 UTC; 161ms ago
 Invocation: 78bcdeba928d4a7f8bcb3792604bc457
   Triggers: ● incoming.service

$ sudo touch /srv/incoming/a.txt /srv/incoming/b.txt; sleep 2; ls /srv/incoming /srv/processed
/srv/incoming:

/srv/processed:
a.txt  b.txt

$ sudo journalctl -u incoming.service -o cat
Starting incoming.service - Move new files on...
moved /srv/incoming/a.txt
moved /srv/incoming/b.txt
incoming.service: Deactivated successfully.
Finished incoming.service - Move new files on.
```

When the service ends, systemd looks at the folder again, and a folder that is still not empty starts it again at once. A service that leaves its files where they are would run again and again: systemd stops that after 200 starts in two seconds, **`TriggerLimitBurst=`** and **`TriggerLimitIntervalSec=`**, and the path unit fails and stops watching until it is restarted.

What a path unit can watch:

| Setting | Starts the unit when |
|---|---|
| `PathExists=` | the file or folder exists |
| `PathExistsGlob=` | a file matching the pattern exists, as `/srv/incoming/*.csv` |
| `DirectoryNotEmpty=` | the folder has something in it |
| `PathChanged=` | the file is closed after it was open for writing, or is created, deleted or moved |
| `PathModified=` | the same, and at each write as well |

The first three are states, which systemd checks again when the service ends, as above. The last two are events, and an event that comes while the service still runs starts nothing new: with `PathChanged=/srv/incoming`, a file that lands while the service moves others stays where it is until the next change. A folder of work wants `DirectoryNotEmpty=`.

A configuration file that a program must read again when it changes, with `Unit=` to name the service:

```sh runnable
sudo tee /etc/systemd/system/app-conf.path > /dev/null <<'EOF'
[Path]
PathChanged=/etc/app.conf
Unit=reload-app.service
EOF
sudo tee /etc/systemd/system/reload-app.service > /dev/null <<'EOF'
[Service]
Type=oneshot
ExecStart=/bin/echo app.conf changed
EOF
sudo systemctl daemon-reload
```

```console runnable
$ sudo systemctl start app-conf.path

$ echo 'level=2' | sudo tee /etc/app.conf > /dev/null; sleep 1; sudo journalctl -u reload-app -o cat
Starting reload-app.service...
app.conf changed
reload-app.service: Deactivated successfully.
Finished reload-app.service.

$ sudo systemctl stop app-conf.path incoming.path

$ exit
logout
```

The file did not exist when the path unit started, and its creation counted as a change. Path units watch with inotify(7), so they see what happens on this machine: a file changed on an NFS share by another machine starts nothing.

```mistakes
- **Enabling the service in place of the socket.** The service starts at boot and the socket does not listen, so after the service stops, a client finds nothing. `systemctl enable` the `.socket`.
- **A program that opens its own port, started by a socket.** systemd holds the port, and the program fails with `Address already in use`. It must take the socket it is given, as `sd_listen_fds(3)` says, or run without a socket unit.
- **Stopping only the service.** The socket still listens, and the next connection starts the service again. Stop the socket and the service together.
- **`Accept=yes` with a plain `name.service`.** Each connection needs an instance of a template, `name@.service`.
- **`%` and `$` in a unit file.** systemd reads them first: `%%` and `$$` are the characters themselves.
- **A path unit whose service leaves the folder full.** It starts again at once each time, until the trigger limit fails the path unit. The service moves or removes what it found.
```

```quiz
id: ac-why
question: "During boot, a program connects to `/run/dbus/system_bus_socket` before `dbus.service` has started. What happens?"
options:
  - text: "The connection waits in the socket's queue, and D-Bus answers it once it is up"
    correct: true
  - "The connection is refused, and the program must try again"
  - "systemd answers in D-Bus's place until it starts"
  - "The program waits until systemd orders it after D-Bus"
explanation: "systemd opened the socket before starting any service, so it accepts connections from the start. They wait until `dbus.service` runs and takes the socket, and nothing need be ordered after D-Bus."
```

```quiz
id: ac-fd
question: "`notes.socket` starts `notes.service`. How does the service get the socket to serve on?"
options:
  - text: "systemd passes it as file descriptor 3, and sets `LISTEN_FDS=1` and `LISTEN_PID`"
    correct: true
  - "The service opens 127.0.0.1:8085 itself, once systemd frees it"
  - "systemd writes the socket's path into `LISTEN_PATH`"
  - "As its standard input"
explanation: "The sockets start at file descriptor 3, after standard input, output and error, and `LISTEN_FDS` says how many. Standard input is the socket only with `StandardInput=socket`."
```

```quiz
id: ac-stop
question: "`notes.socket` and `notes.service` both run. After `sudo systemctl stop notes.service`, a client connects to the port. What happens?"
options:
  - text: "`notes.service` starts again and answers"
    correct: true
  - "The connection is refused: the service is stopped"
  - "The connection waits until someone starts the service"
  - "systemd refuses the stop while the socket runs"
explanation: "The socket still listens, and a connection to it starts its service. systemd only warns, `its triggering units are still active`. Stopping the socket too ends it."
```

```quiz
id: ac-accept
question: "What does `Accept=yes` in `clock.socket` change?"
options:
  - text: "systemd takes each connection, and starts an instance of `clock@.service` for it"
    correct: true
  - "The socket accepts connections from every address, not only 127.0.0.1"
  - "`clock.service` gets the listening socket and accepts the connections itself"
  - "Connections are accepted before the service has started"
explanation: "With `Accept=no`, the default, one service gets the listening socket. With `yes`, each connection is a new instance of the template, whose input or output can be the connection."
```

```quiz
id: ac-enable
question: "`notes.socket` has `WantedBy=sockets.target`, and `notes.service` no `[Install]`. Which command makes the notes start on demand after every boot?"
options:
  - text: "`sudo systemctl enable notes.socket`"
    correct: true
  - "`sudo systemctl enable notes.service`"
  - "`sudo systemctl enable notes.socket notes.service`"
  - "`sudo systemctl start notes.socket`"
explanation: "The socket is what starts at boot, and it starts the service when a client comes. The service cannot be enabled with no `[Install]`, and enabled, it would run at every boot whether anyone came or not."
```

```quiz
id: ac-path
question: "A service must run each time a file lands in `/srv/incoming`, and it moves the files away. Which `[Path]` setting?"
options:
  - text: "`DirectoryNotEmpty=/srv/incoming`"
    correct: true
  - "`PathExists=/srv/incoming`"
  - "`PathModified=/srv/incoming/`"
  - "`ListenStream=/srv/incoming`"
explanation: "It starts the service while the folder has anything in it, and checks again when the service ends. `PathExists=` on the folder holds all the time, so the service would start again and again until the trigger limit stopped it."
```

```task
id: ac-notes
title: Notes on demand
goal: |
  On the lab machine, `notes.service` serves `/srv/notes` with `/usr/local/bin/serve-fd3`, which serves only on a socket systemd passes it, and cannot run alone. Make the notes answer on 127.0.0.1:8085, from every boot on, with a socket unit `notes.socket`, and the server started only when the first client connects.
setup: |
  lab stop
  lab run "printf '%s\n' '#!/usr/bin/python3' 'import http.server, socket' 'srv = http.server.HTTPServer((\"\", 0), http.server.SimpleHTTPRequestHandler, bind_and_activate=False)' 'srv.socket = socket.socket(fileno=3)' 'srv.serve_forever()' > /usr/local/bin/serve-fd3 && chmod +x /usr/local/bin/serve-fd3 && mkdir -p /srv/notes && echo 'Remember the milk.' > /srv/notes/todo.txt && printf '%s\n' '[Unit]' 'Description=Notes web server' '' '[Service]' 'WorkingDirectory=/srv/notes' 'ExecStart=/usr/local/bin/serve-fd3' > /etc/systemd/system/notes.service && systemctl daemon-reload" > /dev/null 2>&1
hints:
  - 'A socket unit named like the service, `notes.socket`, starts `notes.service` when someone connects.'
  - '`[Socket]` with `ListenStream=127.0.0.1:8085`, and `[Install]` with `WantedBy=sockets.target`.'
  - '`sudo systemctl daemon-reload`, then `sudo systemctl enable --now notes.socket`. The service stays as it is.'
checks:
  - name: notes.socket listens on 127.0.0.1:8085
    run: |
      lab run 'systemctl daemon-reload; systemctl show -p Listen --value notes.socket'
    expect: 127.0.0.1:8085 (Stream)
  - name: the socket starts at boot, and listens now
    run: |
      lab run 'systemctl is-enabled notes.socket; systemctl is-active notes.socket'
    expect: |
      enabled
      active
  - name: nothing serves until a client connects, and the first one starts the server
    run: |
      lab run 'systemctl stop notes.service 2> /dev/null; systemctl is-active notes.service; curl -s --max-time 5 http://127.0.0.1:8085/todo.txt; systemctl is-active notes.service'
    expect: |
      inactive
      Remember the milk.
      active
  - name: only the socket starts the server at boot
    run: |
      lab run 'if [ "$(systemctl is-enabled notes.service 2> /dev/null)" = enabled ]; then echo "notes.service starts at boot on its own"; else echo "only the socket starts it"; fi'
    expect: only the socket starts it
solution: |
  lab run "printf '%s\n' '[Unit]' 'Description=Notes socket' '' '[Socket]' 'ListenStream=127.0.0.1:8085' '' '[Install]' 'WantedBy=sockets.target' > /etc/systemd/system/notes.socket"
  lab run 'systemctl daemon-reload && systemctl enable --now notes.socket'
```

```task
id: ac-upper
title: Capitals, one client at a time
goal: |
  On the lab machine, `/usr/local/bin/upper` reads text and writes it back in capitals. Make 127.0.0.1:7070 run it once for each connection, reading what the client sends and writing the answer back to it, from every boot on. The socket is `upper.socket`.
setup: |
  lab stop
  lab run "printf '%s\n' '#!/bin/sh' 'exec tr a-z A-Z' > /usr/local/bin/upper && chmod +x /usr/local/bin/upper" > /dev/null 2>&1
hints:
  - 'A process per connection is `Accept=yes`, and then the service is a template, `upper@.service`.'
  - '`StandardInput=socket` in the service makes the connection the program''s input, and its output goes back on it too.'
  - '`printf ''hi\n'' | nc -N 127.0.0.1 7070` tries it.'
checks:
  - name: two clients, each answered in capitals
    run: |
      lab run 'systemctl daemon-reload; printf "hello\n" | timeout 5 nc -N 127.0.0.1 7070; printf "two clients\n" | timeout 5 nc -N 127.0.0.1 7070'
    expect: |
      HELLO
      TWO CLIENTS
  - name: upper.socket starts a service for each connection
    run: |
      lab run 'systemctl show -p Accept --value upper.socket'
    expect: "yes"
  - name: the socket starts at boot, and listens now
    run: |
      lab run 'systemctl is-enabled upper.socket; systemctl is-active upper.socket'
    expect: |
      enabled
      active
solution: |
  lab run "printf '%s\n' '[Unit]' 'Description=Capitals socket' '' '[Socket]' 'ListenStream=127.0.0.1:7070' 'Accept=yes' '' '[Install]' 'WantedBy=sockets.target' > /etc/systemd/system/upper.socket"
  lab run "printf '%s\n' '[Unit]' 'Description=Capitals for one client' '' '[Service]' 'ExecStart=/usr/local/bin/upper' 'StandardInput=socket' > /etc/systemd/system/upper@.service"
  lab run 'systemctl daemon-reload && systemctl enable --now upper.socket'
```

```task
id: ac-spool
title: The print spool
goal: |
  On the lab machine, `spool.service` prints every file in `/srv/spool`, a second for each, and moves it to `/srv/printed`. With a path unit `spool.path`, from every boot on, make each file dropped into `/srv/spool` print, one that lands while others print among them, and let the printer rest while the folder is empty.
setup: |
  lab stop
  lab run "mkdir -p /srv/spool /srv/printed && printf '%s\n' '#!/bin/sh' 'echo run >> /run/spool-runs' 'for f in /srv/spool/*; do' '  [ -e \"\$f\" ] || continue' '  echo \"\${f##*/}\" > /run/spool-now' '  sleep 1' '  mv \"\$f\" /srv/printed/ && echo \"printed \${f##*/}\"' 'done' > /usr/local/bin/print-spool && chmod +x /usr/local/bin/print-spool && printf '%s\n' '[Unit]' 'Description=Print the spool' '' '[Service]' 'Type=oneshot' 'ExecStart=/usr/local/bin/print-spool' > /etc/systemd/system/spool.service && systemctl daemon-reload" > /dev/null 2>&1
hints:
  - 'A path unit named like the service starts it. `[Path]` says what to watch.'
  - '`DirectoryNotEmpty=/srv/spool` starts the service while the folder has anything in it.'
  - '`[Install]` with `WantedBy=paths.target`, then `sudo systemctl daemon-reload` and `sudo systemctl enable --now spool.path`.'
checks:
  - name: the path unit starts at boot, and watches now
    run: |
      lab run 'systemctl daemon-reload; systemctl is-enabled spool.path; systemctl is-active spool.path'
    expect: |
      enabled
      active
  - name: a file dropped while another prints is printed too
    run: |
      lab run 'rm -f /srv/spool/*; for i in $(seq 1 50); do [ "$(systemctl is-active spool.service)" = activating ] || break; sleep 0.1; done; rm -f /srv/printed/* /run/spool-now; touch /srv/spool/job1; for i in $(seq 1 25); do [ -s /run/spool-now ] && break; sleep 0.1; done; touch /srv/spool/job2; for i in $(seq 1 40); do [ -e /srv/printed/job2 ] && break; sleep 0.2; done; ls /srv/printed; ls /srv/spool | wc -l'
    expect: |
      job1
      job2
      0
  - name: the printer rests while the spool is empty, and spool.path still watches
    run: |
      lab run 'rm -f /srv/spool/*; for i in $(seq 1 50); do [ "$(systemctl is-active spool.service)" = activating ] || break; sleep 0.1; done; a=$(cat /run/spool-runs 2> /dev/null | wc -l); sleep 2; b=$(cat /run/spool-runs 2> /dev/null | wc -l); [ "$a" = "$b" ] && echo resting || echo "ran $((b - a)) times with nothing to print"; systemctl is-active spool.path'
    expect: |
      resting
      active
  - name: spool.path starts spool.service
    run: |
      lab run 'systemctl show -p Triggers --value spool.path'
    expect: spool.service
solution: |
  lab run "printf '%s\n' '[Unit]' 'Description=Watch the print spool' '' '[Path]' 'DirectoryNotEmpty=/srv/spool' '' '[Install]' 'WantedBy=paths.target' > /etc/systemd/system/spool.path"
  lab run 'systemctl daemon-reload && systemctl enable --now spool.path'
```
