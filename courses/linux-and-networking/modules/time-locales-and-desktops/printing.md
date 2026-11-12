---
id: printing
title: "Printing"
summary: "CUPS is the print system on Linux. Start it, add a queue pointing at a real IPP printer emulator, print and watch jobs land as PDF files, manage them with lp, lpstat and cancel, and read the older lpr, lpq and lprm names that are still on every machine."
minutes: 35
objectives:
  - Say what CUPS is made of, and find its files in `/etc/cups` and its logs in `/var/log/cups`
  - Add, change and remove a queue with `lpadmin`, and list devices and drivers with `lpinfo`
  - Print and manage jobs with `lp`, `lpstat`, `cancel` and `lpmove`
  - Stop and start a queue with `cupsdisable`, `cupsenable`, `cupsreject` and `cupsaccept`
  - Use the older `lpr`, `lpq`, `lprm` and `lpc`
sources:
  - title: "CUPS: Command-Line Printer Administration"
    url: https://www.cups.org/doc/admin.html
  - title: "CUPS: Command-Line Printing and Options"
    url: https://www.cups.org/doc/options.html
  - title: "lpadmin(8)"
    url: https://www.cups.org/doc/man-lpadmin.html
  - title: "cupsd.conf(5)"
    url: https://www.cups.org/doc/man-cupsd.conf.html
resources:
  - title: "OpenPrinting CUPS"
    url: https://openprinting.github.io/cups/
    kind: docs
    note: "The project that maintains CUPS now, with the state of IPP Everywhere."
---

## The print system

CUPS is the Common UNIX Printing System. It's what prints on nearly every Linux, and on macOS too. It's a server, `cupsd`, that holds queues, and it speaks IPP (the Internet Printing Protocol) on TCP port 631.

A print job goes through four stages:

1. A command such as `lp` hands a file to `cupsd`, which saves it in the spool, `/var/spool/cups`.
2. `cupsd` holds the job in the queue until the printer's free.
3. *Filters* convert the file into something the printer understands, often through PDF.
4. A *backend* sends the result to the device: `ipp`, `usb`, `socket` for a raw TCP port, or `file` for a file.

So a queue is a name plus three things: a device URI (where to send), a driver or filter chain (what to convert to), and its state.

This lesson works through the CUPS configuration files, tools and utilities, and the older commands that remain. It all changes the system, so it happens in the lab machine. Start the service and look around:

```console runnable
$ lab
Ubuntu 26.04 LTS
$ sudo systemctl start cups
$ systemctl is-active cups
active
$ lpstat -r
scheduler is running
$ lpstat -t
scheduler is running
no system default destination
lpstat: No destinations added.
lpstat: No destinations added.
lpstat: No destinations added.
lpstat: No destinations added.
$ ls /etc/cups
cups-files.conf  cupsd.conf  interfaces  ppd  raw.convs  raw.types  snmp.conf  ssl
$ sudo ls /var/spool/cups /var/log/cups
/var/log/cups:

/var/spool/cups:
tmp
```

`lpstat -r` asks whether the scheduler's running. `lpstat -t` asks for everything, and there's nothing yet.

## The files in /etc/cups

| File | Holds |
|---|---|
| `cupsd.conf` | The server: who can connect, on which ports, how much to log |
| `cups-files.conf` | Paths, and security settings such as `FileDevice` and `SystemGroup` |
| `printers.conf` | The queues. `cupsd` rewrites this, so change it through `lpadmin` |
| `ppd/` | One PPD (printer description) file per queue that uses a driver |
| `ssl/` | Certificates for the encrypted connections |
| `snmp.conf` | How the `snmp` backend looks for network printers |

The important settings:

```console runnable
$ grep -E '^(Listen|Browsing|WebInterface|LogLevel|MaxLogSize|DefaultAuthType)' /etc/cups/cupsd.conf
LogLevel warn
MaxLogSize 0
Listen localhost:631
Listen /run/cups/cups.sock
Browsing No
DefaultAuthType Basic
WebInterface Yes
$ grep -E '^(SystemGroup|ErrorLog|AccessLog|PageLog)|FileDevice' /etc/cups/cups-files.conf
SystemGroup root lpadmin
#FileDevice No
AccessLog /var/log/cups/access_log
ErrorLog /var/log/cups/error_log
PageLog /var/log/cups/page_log
$ cupsctl
_debug_logging=0
_remote_admin=0
_remote_any=0
_share_printers=0
_user_cancel_any=0
BrowseLocalProtocols=dnssd
DefaultAuthType=Basic
ErrorPolicy=retry-job
IdleExitTimeout=60
JobPrivateAccess=default
JobPrivateValues=default
MaxLogSize=0
PageLogFormat=
SubscriptionPrivateAccess=default
SubscriptionPrivateValues=default
WebInterface=Yes
```

`Listen localhost:631` means nothing beyond this machine can reach it. `SystemGroup root lpadmin` says who counts as a printer administrator. `cupsctl` prints the settings you're most likely to change, and it also changes them, such as `cupsctl --share-printers`, and `cupsctl --debug-logging`.

`WebInterface Yes` is a real admin interface on `http://localhost:631`. On a machine with a browser, that's often the quickest way to add a printer.

## A printer to print on

Nothing here has a real printer, but `ippeveprinter` is a real IPP Everywhere printer in software. It comes with CUPS, it's what printer makers test against, and it saves each job it receives as a file. That lets you see the far end of the whole chain.

`-d` is the folder for jobs, `-f` the formats it accepts, `-p` its port, and `-r off` turns off Bonjour announcements:

```console runnable
$ sudo mkdir -p /srv/paper
$ sudo systemd-run --quiet --unit=lab-printer ippeveprinter -d /srv/paper -f application/pdf,image/pwg-raster -p 8631 -r off LabPrinter
$ for i in $(seq 20); do ipptool -q ipp://localhost:8631/ipp/print get-printer-attributes.test && break; sleep 0.2; done
$ ipptool -tv ipp://localhost:8631/ipp/print get-printer-attributes.test | sed -n '1,2p;6,8p'
"/usr/share/cups/ipptool/get-printer-attributes.test":
    Get-Printer-Attributes:
        requested-attributes (1setOf keyword) = all,media-col-database
    Get printer attributes using get-printer-attributes                  [PASS]
        RECEIVED: 9071 bytes in response
$ ipptool -tv ipp://localhost:8631/ipp/print get-printer-attributes.test | grep -E '^ +(printer-make-and-model|printer-state |document-format-supported|sides-supported|color-supported)'
        color-supported (boolean) = false
        printer-make-and-model (textWithoutLanguage) = Example Printer
        sides-supported (keyword) = one-sided
        document-format-supported (1setOf mimeMediaType) = application/octet-stream,application/pdf,image/pwg-raster
        printer-state (enum) = idle
```

`ipptool` sends IPP requests from a test file. `get-printer-attributes` is what any client asks a printer first, and these are its real answers.

## Adding a queue

`lpinfo` lists what CUPS can use. `-v` lists device types, and `-m` lists drivers:

```console runnable
$ sudo lpinfo -v
network beh
network ipp
network ipps
network http
network lpd
network socket
network https
$ lpinfo -m | wc -l
40
$ lpinfo -m | head -n 4
drv:///sample.drv/dymo.ppd DYMO Label Printer
drv:///sample.drv/epson9.ppd Epson 9-Pin Series
drv:///sample.drv/epson24.ppd Epson 24-Pin Series
lsb/usr/cupsfilters/Fuji_Xerox-DocuPrint_CM305_df-PDF.ppd Fuji Xerox DocuPrint CM305 df PDF
$ lpinfo -m | grep -i everywhere
drv:///cupsfilters.drv/pwgrast.ppd Generic IPP Everywhere Printer
everywhere IPP Everywhere
```

`lpadmin` adds a queue. `-p` names it, `-v` is the device URI, `-E` enables it and has it accept jobs, and `-m` picks the driver:

```console runnable
$ sudo lpadmin -p front -E -v ipp://localhost:8631/ipp/print -m everywhere
$ lpstat -p
printer front is idle.  enabled since Sat Nov  7 07:19:17 2026
$ lpstat -v
device for front: ipp://localhost:8631/ipp/print
$ lpstat -a
front accepting requests since Sat Nov  7 07:19:17 2026
$ lpstat -l -p front | sed 's/^\t//' | grep -E '^(Description|Location|Connection|Interface):'
Description: front
Location:
Connection: direct
Interface: /etc/cups/ppd/front.ppd
```

`everywhere` is the modern answer: no driver at all, because CUPS asks the printer what it can do and builds a description from its answers. `driverless` is the command that shows which printers can do this, and it finds them over DNS-SD, which this lab doesn't run:

```console runnable
$ driverless 2>&1 | sed -n 1p
ippfind: Unable to use Bonjour: Daemon not running
$ driverless cat ipp://localhost:8631/ipp/print 2>/dev/null | grep -E '^\*(NickName|cupsVersion|ColorDevice)'
*NickName: "Example Printer, driverless, 2.1.1"
*ColorDevice: False
*cupsVersion: 2.4
```

`lpadmin` has more:

| Option | Does |
|---|---|
| `-d NAME` | Make NAME the system's default queue |
| `-x NAME` | Delete the queue |
| `-D TEXT` | Set a description |
| `-L TEXT` | Set a location |
| `-o NAME=VALUE` | Set a default option, such as `-o sides=two-sided-long-edge` |
| `-m MODEL` | Use a driver from `lpinfo -m`. Older drivers get a warning, since CUPS is retiring them |
| `-c CLASS` | Add the queue to a class, a group of printers that share jobs |

Make `front` the default, and check it:

```console runnable
$ sudo lpadmin -p front -D 'Front desk' -L 'Ground floor'
$ sudo lpadmin -d front
$ lpstat -d
system default destination: front
$ lpoptions -l | head -n 3
PageSize/Media Size: A4 Env10 EnvDL Legal *Letter
InputSlot/Media Source: Auto *Main Manual ByPassTray
MediaType/Media Type: Auto Cardstock Envelope Labels Other *Stationery StationeryLetterhead Transparency
$ lpstat -l -p front | sed 's/^\t//' | grep -E '^(Description|Location):'
Description: Front desk
Location: Ground floor
```

`lpoptions -l` lists the options a queue offers, with its current choice marked with `*`.

## Printing a job

`lp` prints. `-d` chooses a queue, and without it the default takes the job. `-n` is the number of copies, `-o` sets an option, `-t` gives a title, and `-P` a page range:

```console runnable
$ printf 'first page\n' > ~/page.txt
$ lp ~/page.txt
request id is front-1 (1 file(s))
$ printf 'from standard input\n' | lp -t 'piped' -n 2
request id is front-2 (0 file(s))
$ lp -o sides=two-sided-long-edge -o media=a4 ~/page.txt
request id is front-3 (1 file(s))
$ lpstat -W all -o | wc -l
3
$ for i in $(seq 120); do [ -z "$(lpstat -o)" ] && break; sleep 0.5; done
$ lpstat -W completed -o | sed 's/ \+/ /g' | cut -d' ' -f1-3
front-3 learner 1024
front-2 learner 1024
front-1 learner 1024
$ ls /srv/paper | sed 's/-[0-9]*\././'
1-page_txt.pdf
2-piped.pdf
3-page_txt.pdf
$ file /srv/paper/1-* | sed 's/.*: //' | cut -c1-40
PDF document, version 1.3, 1 page(s)
```

There's your print job, on the far side of the chain. CUPS read a text file and converted it to PDF using its filters, and sent it over IPP, and the printer saved it. The printer took about ten seconds over each job, because `ippeveprinter` pauses to act like real hardware, which is why that loop waits. `cupsfilter` runs the same conversion by hand. It needs a printer description, so give it the queue's:

```console runnable
$ cupsfilter --list-filters -m application/pdf ~/page.txt
texttopdf
$ sudo cupsfilter -p /etc/cups/ppd/front.ppd -m application/pdf ~/page.txt 2>/dev/null | head -c 8; echo
%PDF-1.3
```

PostScript is the older format the filters were built around, and Ghostscript (`gs`) is the interpreter CUPS uses to convert to and from it. `ps2pdf` and `pdf2ps` are its small front ends:

```console runnable
$ pdf2ps /srv/paper/1-* ~/page.ps
$ head -n 1 ~/page.ps
%!PS-Adobe-3.0
$ ps2pdf ~/page.ps ~/page.pdf
$ file ~/page.pdf | cut -d: -f2 | cut -c1-20
 PDF document, versi
$ gs --version
10.06.0
$ rm ~/page.ps ~/page.pdf
```

## Stopping a queue

There are two separate switches, and they're worth keeping apart:

| Command | Effect |
|---|---|
| `cupsdisable NAME` | Stop *printing*. Jobs pile up in the queue |
| `cupsenable NAME` | Resume printing |
| `cupsreject NAME` | Stop *accepting*. New jobs are refused |
| `cupsaccept NAME` | Accept again |

Disable it, which is what you'd do while changing a toner cartridge. Jobs wait:

```console runnable
$ sudo cupsdisable -r 'changing toner' front
$ lpstat -p front
printer front disabled since Sat Nov  7 07:19:55 2026 -
	changing toner
$ lp -t 'a report' ~/page.txt
request id is front-4 (1 file(s))
$ lp -t 'a letter' ~/page.txt
request id is front-5 (1 file(s))
$ lp -t 'a form' ~/page.txt
request id is front-6 (1 file(s))
$ lpstat -o | sed 's/ \+/ /g' | cut -d' ' -f1-3
front-4 learner 1024
front-5 learner 1024
front-6 learner 1024
$ sudo ls /var/spool/cups | grep 00004
d00004-001
```

Each waiting job has a data file in the spool (`d00004-001`). `cupsd` also writes a control file with the job's details (`c00004`), the next time it saves its state. Now cancel one, by its number. `cancel -a` clears a whole queue:

```console runnable
$ lpstat -o | sed 's/ .*//'
front-4
front-5
front-6
$ cancel $(lpstat -o | sed -n 2p | cut -d' ' -f1)
$ lpstat -o | sed 's/ .*//'
front-4
front-6
$ sudo lpadmin -p back -E -v file:///dev/null -m everywhere 2>&1 | cut -c1-70
lpadmin: IPP Everywhere driver requires an IPP connection.
$ sudo lpadmin -p back -E -v ipp://localhost:8631/ipp/print -m everywhere
$ sudo lpmove $(lpstat -o | sed -n 1p | cut -d' ' -f1) back
$ lpstat -o | sed 's/ \+/ /g' | cut -d' ' -f1
back-4
front-6
```

`lpmove` moves a job, and here it goes to a queue that's still enabled, so it prints straight away.

The refused `lpadmin` line matters. `-m everywhere` builds its description by asking the printer, and `file:///dev/null` has nobody to answer. That device is the only `file:` one CUPS allows by default, which keeps a stray queue from writing over files, and `FileDevice Yes` in `cups-files.conf` would change that.

Now the other switch:

```console runnable
$ sudo cupsreject -r 'being moved' front
$ lp ~/page.txt
lp: Destination "front" is not accepting jobs.
$ lpstat -a front
front not accepting requests since Sat Nov  7 07:19:55 2026 -
	being moved
$ sudo cupsaccept front
$ sudo cupsenable front
$ lpstat -p front
printer front now printing front-6.  enabled since Sat Nov  7 07:20:01 2026
	The printer is in use.
$ for i in $(seq 120); do [ -z "$(lpstat -o)" ] && break; sleep 0.5; done
```

`cupsreject` refused the job at once with the reason you gave, and that's the difference from `cupsdisable`.

## The logs

`/var/log/cups` has three files:

| File | Holds |
|---|---|
| `error_log` | What the server did, at the level `LogLevel` sets. Read it first |
| `access_log` | Every request to the server |
| `page_log` | One line for each page printed, with who and what. It's for accounting |

```console runnable
$ sudo tail -n 3 /var/log/cups/access_log | cut -c1-60
localhost - root [07/Nov/2026:07:20:01 +0000] "POST /admin/
localhost - - [07/Nov/2026:07:20:01 +0000] "POST /admin/ HTT
localhost - root [07/Nov/2026:07:20:01 +0000] "POST /admin/
$ sudo ls /var/log/cups
access_log  error_log
$ sudo cupsctl --debug-logging
$ sudo grep -E '^LogLevel' /etc/cups/cupsd.conf
LogLevel debug
$ sudo cupsctl --no-debug-logging
```

`page_log` isn't there yet. It appears the first time a filter reports a page, and these jobs went to the printer as whole PDF files, so nothing counted pages.

`cupsctl --debug-logging` is how you find out why a job fails: it sets `LogLevel debug`, and `error_log` then has every step of the filter chain. Turn it off afterward, since that log grows quickly. Each change restarts `cupsd`, so the next command can find it gone for a moment.

## The older commands

Before CUPS there was the Berkeley print system, with a daemon named `lpd`. CUPS kept its commands, in the `cups-bsd` package, because a lot of scripts still use them:

| Older | Newer | Does |
|---|---|---|
| `lpr FILE` | `lp FILE` | Print. `-P NAME` picks the queue, `-# N` the copies |
| `lpq` | `lpstat -o` | List jobs. `-P NAME` picks the queue, `-a` all queues |
| `lprm N` | `cancel N` | Remove a job. `lprm -` removes every job in the queue, and only an administrator may |
| `lpc status` | `lpstat -p` | Show printer state |

These aren't the old programs. They're small front ends for the same CUPS queue:

```console runnable
$ until sudo cupsdisable front 2>/dev/null; do sleep 0.5; done
$ lpr -P front ~/page.txt
$ lpr -P front -# 2 ~/page.txt
$ lpq -P front | sed 's/ \+/ /g' | cut -d' ' -f1-4
front is not ready
Rank Owner Job File(s)
1st learner 7 page.txt
2nd learner 8 page.txt
$ lpc status front
front:
	printer is on device 'ipp' speed -1
	queuing is enabled
	printing is disabled
	2 entries
	daemon present
$ lprm -P front $(lpq -P front | awk '$1 == "1st" {print $3}')
$ lprm -P front -
lprm: Forbidden
$ sudo lprm -P front -
$ lpq -P front
front is not ready
no entries
$ sudo cupsenable front
```

## Cleaning up

```console runnable
$ sudo lpadmin -x back
$ sudo lpadmin -x front
$ lpstat -v 2>&1
lpstat: No destinations added.
$ sudo systemctl stop lab-printer cups
$ rm -f ~/page.txt
$ exit
logout
```

## The commands

| Command | What it does |
|---|---|
| `lpstat -t` | Show everything |
| `lpstat -r` / `-d` / `-p` / `-a` / `-v` / `-o` | The scheduler, the default, printers, acceptance, devices, jobs |
| `lpinfo -v` / `-m` | List device types and drivers |
| `lpadmin -p NAME -E -v URI -m MODEL` | Add a queue |
| `lpadmin -d NAME` / `-x NAME` | Set the default, or delete a queue |
| `lpoptions -l` | List a queue's options |
| `lp -d NAME -n N -o OPT FILE` | Print |
| `cancel ID` / `cancel -a` | Remove a job, or all |
| `lpmove ID NAME` | Move a job to another queue |
| `cupsdisable` / `cupsenable` | Stop or start printing |
| `cupsreject` / `cupsaccept` | Refuse or accept new jobs |
| `cupsctl` | Show or change server settings |
| `cupsfilter -m TYPE FILE` | Run the conversion by hand |
| `ippeveprinter` / `ipptool` / `ippfind` | A software printer, an IPP client, a finder |
| `lpr` / `lpq` / `lprm` / `lpc` | The older names, on the same queues |

## Practice

```quiz
id: pr-disable
question: 'A queue is in `cupsdisable`. What happens to a new `lp` job?'
options:
  - text: 'It''s accepted and waits in the queue until printing starts again'
    correct: true
  - text: 'It''s refused with an error'
  - text: 'It''s printed by the next queue along'
  - text: 'It''s deleted when the queue is enabled'
explain: '`cupsdisable` stops printing and keeps accepting. `cupsreject` is the one that refuses new jobs.'
```

```quiz
id: pr-everywhere
question: 'What does `-m everywhere` mean in `lpadmin`?'
options:
  - text: 'No driver: CUPS asks the printer what it can do, over IPP'
    correct: true
  - text: 'Install every driver that matches'
  - text: 'Share the queue with every machine on the network'
  - text: 'Use the same queue on every machine'
explain: 'IPP Everywhere replaces the driver with the printer''s own description. It''s why the queue needs a reachable printer when you add it.'
```

```quiz
id: pr-logs
question: 'A job fails in the filter chain, and `error_log` doesn''t say why. What do you do?'
options:
  - text: '`cupsctl --debug-logging`, then print it again and read `error_log`'
    correct: true
  - text: 'Read `page_log`, which holds each filter''s output'
  - text: 'Read `access_log`, which holds each filter''s output'
  - text: 'Run `lpq -a`'
explain: 'It sets `LogLevel debug`. `page_log` is accounting and `access_log` is requests. Turn debug logging off afterward.'
```

```quiz
id: pr-bsd
question: 'What''s `lpq` on a system with CUPS?'
options:
  - text: 'A front end to the CUPS queues, like `lpstat -o`, in the `cups-bsd` package'
    correct: true
  - text: 'A separate print system, with queues of its own'
  - text: 'A CUPS command for filtering jobs'
  - text: 'A daemon that replaces `cupsd`'
explain: 'The Berkeley names are kept for scripts. `lpr`, `lpq` and `lprm` all act on the same queues as `lp`, `lpstat` and `cancel`.'
```

```quiz
id: pr-admin-group
question: 'Which line says who may administer printers?'
options:
  - text: '`SystemGroup` in `cups-files.conf`'
    correct: true
  - text: '`Listen` in `cupsd.conf`'
  - text: '`DeviceURI` in `printers.conf`'
  - text: '`FileDevice` in `cups-files.conf`'
explain: 'Members of the groups on the `SystemGroup` line (here `root` and `lpadmin`) can use `lpadmin` and the rest. `Listen` is about where the server is reachable from.'
```

```quiz
id: pr-chain
question: 'You have a queue that prints nothing, with no errors. It''s `idle`, and `lpstat -o` is empty. Where does the job end up?'
options:
  - text: 'Wherever its device URI says, so read `lpstat -v`: `file:///dev/null` would explain it'
    correct: true
  - text: 'In `/etc/cups/ppd`, until a driver is chosen'
  - text: 'In `page_log`, as a waiting job'
  - text: 'It''s still in the spool, since `lpstat -o` doesn''t show every job'
explain: 'The backend named by the URI is the last stage. A queue that sends to `/dev/null` completes every job and prints nothing.'
```

```task
id: pr-add
title: Add two queues
goal: |
  In the lab machine, a software printer is listening at `ipp://localhost:8631/ipp/print`, and it saves its jobs in `/srv/paper`.

  1. Add a queue named `office` for it, using `-m everywhere`, enabled and accepting.
  2. Give `office` the description `Second floor`.
  3. Add a queue named `sink` with the device `file:///dev/null`, enabled and accepting, using a model from `lpinfo -m` of `drv:///sample.drv/generic.ppd`.
  4. Make `office` the default.
  5. Print `/etc/hostname` to the default queue.
setup: |
  lab stop
  lab run 'systemctl stop lab-printer 2>/dev/null; systemctl start cups; for q in $(lpstat -v 2>/dev/null | sed "s/device for //; s/:.*//"); do lpadmin -x $q; done; rm -rf /srv/paper; mkdir -p /srv/paper; systemctl reset-failed lab-printer 2>/dev/null; systemd-run --quiet --unit=lab-printer ippeveprinter -d /srv/paper -f application/pdf,image/pwg-raster -p 8631 -r off LabPrinter; for i in $(seq 50); do ipptool -q ipp://localhost:8631/ipp/print get-printer-attributes.test && break; sleep 0.1; done; true'
hints:
  - '`sudo lpadmin -p office -E -v ipp://localhost:8631/ipp/print -m everywhere -D "Second floor"`.'
  - 'The `generic.ppd` model prints a warning that drivers are going away. It still works.'
  - '`sudo lpadmin -d office`, then `lp /etc/hostname`.'
checks:
  - name: office and sink exist
    run: |
      lab run 'lpstat -v | sort'
    expect: |
      device for office: ipp://localhost:8631/ipp/print
      device for sink: ///dev/null
    timeout: 120
  - name: both are accepting
    run: |
      lab run 'lpstat -a | sed "s/ since.*//" | sort'
    expect: |
      office accepting requests
      sink accepting requests
  - name: the default
    run: |
      lab run 'lpstat -d'
    expect: |
      system default destination: office
  - name: the description
    run: |
      lab run 'lpstat -l -p office | grep -o "Description: .*"'
    expect: |
      Description: Second floor
  - name: a job reached the printer
    run: |
      lab run 'for i in $(seq 100); do ls /srv/paper | grep -q . && break; sleep 0.2; done; ls /srv/paper | wc -l'
    expect: |
      1
    timeout: 60
solution: |
  lab run 'lpadmin -p office -E -v ipp://localhost:8631/ipp/print -m everywhere -D "Second floor"'
  lab run 'lpadmin -p sink -E -v file:///dev/null -m drv:///sample.drv/generic.ppd'
  lab run 'lpadmin -d office'
  lab run 'lp /etc/hostname'
```

```task
id: pr-hold
title: Hold a queue, and clear part of it
goal: |
  In the lab machine, the queue `hold` exists, and prints to `file:///dev/null`.

  1. Stop it printing, with the reason `new toner`, and leave it accepting.
  2. Print `/etc/hostname` to it three times, as three separate jobs.
  3. Cancel the *second* job.
  4. Write the job IDs still waiting in `/home/learner/lab/print/left.txt`, one a line, in order, and leave the queue stopped.
setup: |
  rm -rf /home/learner/lab/print
  mkdir -p /home/learner/lab/print
  chown learner:learner /home/learner/lab/print
  lab stop
  lab run 'systemctl stop lab-printer 2>/dev/null; systemctl start cups; for q in $(lpstat -v 2>/dev/null | sed "s/device for //; s/:.*//"); do lpadmin -x $q; done; cancel -a 2>/dev/null; lpadmin -p hold -E -v file:///dev/null -m drv:///sample.drv/generic.ppd 2>/dev/null; true'
hints:
  - '`sudo cupsdisable -r "new toner" hold`.'
  - 'Each `lp -d hold /etc/hostname` prints its job ID.'
  - '`lpstat -o hold | cut -d" " -f1` lists the IDs, and you can send that to a file.'
checks:
  - name: stopped, with the reason
    run: |
      lab run 'lpstat -p hold | tail -n 1 | sed "s/^[[:space:]]*//"'
    expect: |
      new toner
    timeout: 120
  - name: still accepting
    run: |
      lab run 'lpstat -a hold | cut -d" " -f1-3'
    expect: |
      hold accepting requests
  - name: two jobs wait
    run: |
      lab run 'lpstat -o hold | wc -l'
    expect: |
      2
  - name: the list matches the queue
    run: |
      [ "$(lab run 'lpstat -o hold | cut -d" " -f1')" = "$(cat /home/learner/lab/print/left.txt)" ] && echo same
    expect: |
      same
solution: |
  lab run 'cupsdisable -r "new toner" hold'
  lab run 'lp -d hold /etc/hostname'
  lab run 'lp -d hold /etc/hostname'
  lab run 'lp -d hold /etc/hostname'
  lab run 'cancel $(lpstat -o hold | sed -n 2p | cut -d" " -f1)'
  lab run 'lpstat -o hold | cut -d" " -f1' > ~/lab/print/left.txt
```

```mistakes
- Editing `printers.conf` by hand while `cupsd` runs. It rewrites the file, so use `lpadmin`.
- Confusing `cupsdisable` with `cupsreject`. The first holds jobs in the queue, and the second refuses new ones.
- Opening port 631 to a network without thinking about it. `Listen localhost:631` is a good default.
- Leaving `cupsctl --debug-logging` on. `error_log` grows very quickly.
- Choosing an old driver from `lpinfo -m` when the printer speaks IPP. `-m everywhere` needs no driver, and CUPS is retiring the old ones.
```
