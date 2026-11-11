---
id: selinux
title: SELinux
summary: "SELinux labels every file, process and port, and its policy says which labels may touch which. Boot Rocky Linux, read contexts with `ls -Z` and `ps -Z`, switch between enforcing and permissive, and fix the three denials a web server meets most: a file with the wrong label, a feature behind a boolean, and a port the policy doesn't know."
minutes: 60
sandbox: { addons: [linux-vm-rh] }
objectives:
  - Say how SELinux's type enforcement differs from AppArmor's paths, and read a context's user, role, type and level
  - Read the mode with `getenforce` and `sestatus`, and switch it with `setenforce` and `/etc/selinux/config`
  - Read the labels of files, processes and ports with `ls -Z`, `ps -Z` and `semanage port -l`
  - Find a denial in the audit log and explain it with `audit2why`
  - Fix a label with `restorecon` and `semanage fcontext`, a boolean with `setsebool -P`, and a port with `semanage port`, and say why `chcon` and `audit2allow` are the last resort
sources:
  - title: "Red Hat Enterprise Linux 10: Using SELinux"
    url: https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/10/html/using_selinux/index
  - title: "selinux(8)"
    url: https://man7.org/linux/man-pages/man8/selinux.8.html
  - title: "semanage-fcontext(8)"
    url: https://man7.org/linux/man-pages/man8/semanage-fcontext.8.html
  - title: "restorecon(8)"
    url: https://man7.org/linux/man-pages/man8/restorecon.8.html
  - title: "audit2allow(1)"
    url: https://man7.org/linux/man-pages/man1/audit2allow.1.html
resources:
  - title: "The SELinux Notebook"
    url: https://github.com/SELinuxProject/selinux-notebook
    kind: reference
    note: "How SELinux works, all of it, from the project itself."
  - title: "Dan Walsh: SELinux coloring book"
    url: https://github.com/mairin/selinux-coloring-book
    kind: guide
    note: "Type enforcement, MCS and MLS, explained with cats and dogs."
---

## Labels, not paths

The last lesson's AppArmor attaches a profile to a program's path and lists the paths it may touch. **SELinux**, which Red Hat Enterprise Linux and its rebuilds such as Rocky Linux and AlmaLinux turn on, works the other way round: every process, file, directory, socket and port carries a **label**, called its **context**, and a **policy** says which labels of process may do what to which labels of object. The file's name doesn't matter; its label does. A web server runs as the type `httpd_t`, its content is `httpd_sys_content_t`, and a rule allows `httpd_t` to read `httpd_sys_content_t`. A file without that label isn't served, wherever it is, and nothing else is allowed unless a rule says so. This is **type enforcement**, and it's most of what SELinux does.

Files keep their labels in an extended attribute, `security.selinux`, so a label travels with the file, and a file moved from somewhere else keeps the label it had there. That's the cause of most SELinux trouble, and the first fix this lesson makes.

Ubuntu doesn't enable SELinux, so this lesson boots a second image in the virtual machine, Rocky Linux 10. `vm stop` throws the Ubuntu machine away, and `--image` names the other:

```console runnable
$ vm stop

$ vm boot --image rocky

$ vm

$ cat /etc/rocky-release
Rocky Linux release 10.2 (Red Quartz)
```

## The mode

```console runnable
$ getenforce
Enforcing

$ sestatus
SELinux status:                 enabled
SELinuxfs mount:                /sys/fs/selinux
SELinux root directory:         /etc/selinux
Loaded policy name:             targeted
Current mode:                   enforcing
Mode from config file:          enforcing
Policy MLS status:              enabled
Policy deny_unknown status:     allowed
Memory protection checking:     actual (secure)
Max kernel policy version:      33
```

SELinux has three **modes**:

- **enforcing**: what the policy doesn't allow is refused, and logged.
- **permissive**: nothing is refused, and what would have been is logged, like AppArmor's complain mode but for the whole machine.
- **disabled**: SELinux isn't running, and files created meanwhile get no label.

**`targeted`** is the policy Red Hat ships: it confines services, which are what's reached from the network, and leaves the users who log in **unconfined**. The other, `mls`, is for multi-level security, the secret and top-secret kind.

`setenforce 0` switches to permissive and `setenforce 1` back, until the next boot. The mode at boot is in **`/etc/selinux/config`**:

```console runnable
$ grep -E '^SELINUX(TYPE)?=' /etc/selinux/config
SELINUX=enforcing
SELINUXTYPE=targeted
```

Two kernel parameters override it: **`enforcing=0`** boots permissive, and **`selinux=0`** boots without SELinux. On Red Hat 9 and later, `SELINUX=disabled` in the file leaves SELinux in the kernel with no policy loaded, and `selinux=0` is the documented way to disable it. Don't, if there's any other way: files created without SELinux have no label, and turning it back on means relabelling the whole disk at the next boot, which is what **`touch /.autorelabel`** asks for. Permissive is for finding out whether SELinux is the cause of a problem; one domain can be made permissive and the rest left enforcing, with `semanage permissive -a httpd_t`.

## Contexts

`-Z` is the option that shows contexts, on most commands:

```console runnable
$ id -Z
unconfined_u:unconfined_r:unconfined_t:s0-s0:c0.c1023

$ ls -Z /etc/passwd /etc/shadow
system_u:object_r:passwd_file_t:s0 /etc/passwd       system_u:object_r:shadow_t:s0 /etc/shadow

$ ps -eZ | grep -E 'sshd|chronyd' | head -n 3
system_u:system_r:chronyd_t:s0      827 ?        00:00:00 chronyd
system_u:system_r:sshd_t:s0-s0:c0.c1023 867 ?    00:00:00 sshd
system_u:system_r:sshd_session_t:s0-s0:c0.c1023 1539 ? 00:00:00 sshd-session
```

A context has four fields, `user:role:type:level`:

- **user**: an SELinux user, not a Linux one; `semanage login -l` shows which Linux users map to which. `system_u` is for system processes and files, `unconfined_u` for people.
- **role**: which types the user may run as. Files have `object_r`.
- **type**: what the targeted policy's rules are written about. A process's type is also called its **domain**; `sshd_t`, `sshd_session_t` and `chronyd_t` are confined, and your shell's `unconfined_t` isn't.
- **level**: `s0` with categories such as `c0.c1023`. Most rules ignore it; virtual machines and containers get a category each, so that one can't touch another's files even though both are the same type.

A process's domain comes from the file it runs: the policy says that `init_t` running a file labelled `sshd_exec_t` becomes `sshd_t`. This is a **domain transition**, and it's why a daemon started by `systemd` is confined and the same program started from your shell isn't. To see the rules, `sesearch` from setools reads the loaded policy:

```console runnable
$ sesearch -A -s httpd_t -t httpd_sys_content_t -c file
allow domain file_type:file map; [ domain_can_mmap_files ]:True
allow httpd_t httpd_content_type:file { getattr ioctl lock map open read };
allow httpd_t httpdcontent:file { append create getattr ioctl link lock open read rename setattr unlink watch watch_reads write }; [ ( httpd_builtin_scripting && httpd_unified && httpd_enable_cgi ) ]:True
allow httpd_t httpdcontent:file { execute getattr ioctl map open read }; [ ( httpd_builtin_scripting && httpd_unified && httpd_enable_cgi ) ]:True

$ seinfo | grep -E 'Types:|Allow:|Booleans:'
  Types:              4669    Attributes:          245
  Booleans:            314    Cond. Expr.:         339
  Allow:             57536    Neverallow:            0
```

None of the four names `httpd_sys_content_t` itself. Rules are mostly written for **attributes**, named groups of types: `httpd_content_type` is every kind of web content, `domain` every process type and `file_type` every file type, and `seinfo -a httpd_content_type -x` lists an attribute's members. A rule followed by brackets is **conditional**: it applies only while the expression in them is true, and the names in it are booleans, which come later in this lesson. `domain_can_mmap_files` and `httpd_unified` are off, so the second line is the one that lets the web server read its pages.

Nearly five thousand types, and tens of thousands of rules. Nobody writes this; the policy comes with the distribution, and an administrator's job is to put the right labels on things and switch on the parts it has switched off.

## A web server

This image has Apache's `httpd`. Start it and give it a page:

```console runnable
$ sudo systemctl enable --now httpd
Created symlink '/etc/systemd/system/multi-user.target.wants/httpd.service' → '/usr/lib/systemd/system/httpd.service'.

$ echo 'hello' | sudo tee /var/www/html/index.html
hello

$ curl -s localhost
hello

$ ps -eZ | grep -m1 httpd
system_u:system_r:httpd_t:s0       1954 ?        00:00:01 httpd

$ ls -Z /var/www/html/index.html
unconfined_u:object_r:httpd_sys_content_t:s0 /var/www/html/index.html
```

The page was created in `/var/www/html`, so it took that directory's type. Now make a page in your home and move it in:

```console runnable
$ echo 'about us' > about.html

$ sudo mv about.html /var/www/html/

$ ls -lZ /var/www/html/about.html
-rw-r--r--. 1 learner learner unconfined_u:object_r:user_home_t:s0 9 Nov 11 03:31 /var/www/html/about.html

$ curl -s -o /dev/null -w '%{http_code}\n' localhost/about.html
403
```

Everyone may read it, and the server says *Forbidden*. The `.` after the permissions means the file has an SELinux context, and the context says `user_home_t`: `mv` kept the label from home, and `httpd_t` may not read your home. `cp` would have made a new file, which takes the directory's type.

## The denial in the log

SELinux's refusals are `AVC` records in the audit log, as AppArmor's were, named after the **access vector cache** that decides them:

```console runnable
$ sudo ausearch -m AVC -ts recent -i | grep 'avc:' | tail -n 1
type=AVC msg=audit(11/11/2026 03:31:15.805:223) : avc:  denied  { read } for  pid=1956 comm=httpd name=about.html dev="vda4" ino=8803211 scontext=system_u:system_r:httpd_t:s0 tcontext=unconfined_u:object_r:user_home_t:s0 tclass=file permissive=0
```

- **`denied { read }`**: the permission refused.
- **`scontext`**: the source, the process; **`tcontext`**: the target, here the file; **`tclass`**: what kind of target.
- **`permissive=0`**: it was refused. In permissive mode the same record has `permissive=1`, and the access went ahead.

`-ts recent` is the last ten minutes. **`audit2why`** reads a denial and says why the policy refused it:

```console runnable
$ sudo ausearch -m AVC -ts recent | audit2why | head -n 9
type=AVC msg=audit(1794367875.805:223): avc:  denied  { read } for  pid=1956 comm="httpd" name="about.html" dev="vda4" ino=8803211 scontext=system_u:system_r:httpd_t:s0 tcontext=unconfined_u:object_r:user_home_t:s0 tclass=file permissive=0

	Was caused by:
	The boolean httpd_read_user_content was set incorrectly.
	Description:
	Allow httpd to read user content

	Allow access by executing:
	# setsebool -P httpd_read_user_content 1
```

It names a **boolean**, a switch in the policy, that would allow the read: `httpd_read_user_content`. That would serve the page, and let the web server read every file in every home, to fix one file with the wrong label. A denial with no boolean says *Missing type enforcement (TE) allow rule* instead, and suggests `audit2allow`, which is the wrong fix more often still; why comes at the end of the lesson. Red Hat also has **`sealert`**, from the `setroubleshoot` packages, which reads the same denials and suggests a fix for each, more usefully.

Before fixing anything, permissive mode answers whether SELinux is the cause at all:

```console runnable
$ sudo setenforce 0

$ curl -s localhost/about.html
about us

$ sudo setenforce 1
```

## Fixing a label

The policy has a list of which paths should have which label, the **file contexts**. **`restorecon`** puts a file's label back to what the list says:

```console runnable
$ matchpathcon /var/www/html/about.html
/var/www/html/about.html	system_u:object_r:httpd_sys_content_t:s0

$ sudo restorecon -v /var/www/html/about.html
Relabeled /var/www/html/about.html from unconfined_u:object_r:user_home_t:s0 to unconfined_u:object_r:httpd_sys_content_t:s0

$ curl -s localhost/about.html
about us
```

`-R` does a directory and everything in it, and `-n` shows what it would change without changing it. `restorecon` changes the type only, unless `-F` makes it reset the whole context.

The list doesn't know about directories you make up. Serve a second site from `/srv/site`:

```console runnable
$ sudo mkdir /srv/site

$ echo 'the site' | sudo tee /srv/site/index.html
the site

$ printf '%s\n' 'Alias /site /srv/site' '<Directory /srv/site>' '    Require all granted' '</Directory>' | sudo tee /etc/httpd/conf.d/site.conf
Alias /site /srv/site
<Directory /srv/site>
    Require all granted
</Directory>

$ sudo systemctl reload httpd

$ ls -Zd /srv/site
unconfined_u:object_r:var_t:s0 /srv/site

$ curl -s -o /dev/null -w '%{http_code}\n' localhost/site/
403
```

`/srv` is `var_t`, which `httpd_t` may not read. **`chcon`** changes a label by hand:

```console runnable
$ sudo chcon -R -t httpd_sys_content_t /srv/site

$ curl -s localhost/site/
the site

$ sudo restorecon -Rv /srv/site
Relabeled /srv/site from unconfined_u:object_r:httpd_sys_content_t:s0 to unconfined_u:object_r:var_t:s0
Relabeled /srv/site/index.html from unconfined_u:object_r:httpd_sys_content_t:s0 to unconfined_u:object_r:var_t:s0
```

It worked, until `restorecon` ran, and it will run: a relabel of the disk, a package's scripts, or the next administrator fixing something else. `chcon` changes the file and not the list, so it's for a test. The lasting fix is to add the path to the list with **`semanage fcontext`**, then let `restorecon` apply it:

```console runnable
$ sudo semanage fcontext -a -t httpd_sys_content_t '/srv/site(/.*)?'

$ sudo semanage fcontext -l -C
SELinux fcontext                                   type               Context

/srv/site(/.*)?                                    all files          system_u:object_r:httpd_sys_content_t:s0

$ sudo restorecon -Rv /srv/site
Relabeled /srv/site from unconfined_u:object_r:var_t:s0 to unconfined_u:object_r:httpd_sys_content_t:s0
Relabeled /srv/site/index.html from unconfined_u:object_r:var_t:s0 to unconfined_u:object_r:httpd_sys_content_t:s0

$ curl -s localhost/site/
the site
```

The path is a regular expression, and `(/.*)?` is the directory and everything under it. `-l -C` lists only local changes. `semanage` writes to the policy store in `/etc/selinux/targeted`, so the change lasts, and `-d` deletes it. **`runcon`** is `chcon`'s partner for processes: it runs a command with another context, if the policy allows the change, which for a confined domain it usually doesn't, so it's for testing policy rather than for running things.

## Booleans

Some rules are switched off by default and switched on by name, with **booleans**:

```console runnable
$ getsebool -a | wc -l
314

$ getsebool -a | grep -E '^httpd_(enable_homedirs|can_network_connect|can_sendmail) '
httpd_can_network_connect --> off
httpd_can_sendmail --> off
httpd_enable_homedirs --> off

$ sudo semanage boolean -l | grep '^httpd_enable_homedirs '
httpd_enable_homedirs          (off  ,  off)  Allow httpd to enable homedirs
```

`httpd_can_network_connect` lets the web server open connections, which a proxy or an application talking to a database needs, and which an intruder with a web shell would like. `httpd_enable_homedirs` lets it serve users' `~/public_html`, Apache's **UserDir**, which Rocky's configuration has switched off:

```console runnable
$ sudo sed -i 's/^\( *\)UserDir disabled/\1#UserDir disabled/; s/^\( *\)#UserDir public_html/\1UserDir public_html/' /etc/httpd/conf.d/userdir.conf

$ sudo systemctl reload httpd

$ mkdir ~/public_html; echo 'my page' > ~/public_html/index.html; chmod 711 ~

$ ls -Zd ~/public_html
unconfined_u:object_r:httpd_user_content_t:s0 /home/learner/public_html

$ curl -s -o /dev/null -w '%{http_code}\n' localhost/~learner/
403

$ sudo ausearch -m AVC -ts recent | audit2why | grep -A 10 'One of the following' | tail -n 11
	One of the following booleans was set incorrectly.
	Description:
	Allow httpd to enable homedirs

	Allow access by executing:
	# setsebool -P httpd_enable_homedirs 1
	Description:
	Allow httpd to unified

	Allow access by executing:
	# setsebool -P httpd_unified 1
```

The label is already right: the policy names `public_html`, and gives a directory of that name in a home `httpd_user_content_t` when it's made. What's missing is the rule. `-ts recent` still has the denial for `about.html` from before, so `grep` picks out this one's advice; the web server's `getattr` was refused twice, and `tail` keeps the advice for the second. Either boolean would serve the page. `httpd_enable_homedirs` lets the web server read what's in `public_html`; `httpd_unified` lets it read, write and run all of its content types alike, the pages and the scripts and the data they write, which the policy keeps apart for good reason. The narrow one:

```console runnable
$ sudo setsebool -P httpd_enable_homedirs on

$ curl -s localhost/~learner/
my page

$ sesearch -A -s httpd_t -t httpd_user_content_t -b httpd_enable_homedirs -c file
allow httpd_t httpd_user_content_type:file map; [ httpd_enable_homedirs ]:True
allow httpd_t httpd_user_content_type:file { getattr ioctl lock open read }; [ httpd_enable_homedirs ]:True
```

**`setsebool`** without `-P` changes the boolean until the next boot; with it, in the policy store for good. `sesearch -b` shows the rules a boolean switches on, here the ones for the files in `public_html`; without `-t` the list goes on to homes on NFS and Samba, which other booleans have to allow as well.

## Ports

Ports have labels too, and a confined daemon may only listen on the ones its policy names:

```console runnable
$ sudo semanage port -l | grep -E '^(http|ssh)_port_t '
http_port_t                    tcp      80, 81, 443, 488, 8008, 8009, 8443, 9000
http_port_t                    udp      80, 443
ssh_port_t                     tcp      22

$ sudo semanage port -l | grep -c -w 8090
0

$ echo 'Listen 8090' | sudo tee /etc/httpd/conf.d/port-8090.conf
Listen 8090

$ sudo systemctl restart httpd
Job for httpd.service failed because the control process exited with error code.
See "systemctl status httpd.service" and "journalctl -xeu httpd.service" for details.

$ sudo journalctl -u httpd -o cat --no-pager | grep -m1 8090
(13)Permission denied: AH00072: make_sock: could not bind to address [::]:8090

$ sudo ausearch -m AVC -ts recent -i | grep 'avc:' | tail -n 1
type=AVC msg=audit(11/11/2026 03:32:41.094:387) : avc:  denied  { name_bind } for  pid=2695 comm=httpd src=8090 scontext=system_u:system_r:httpd_t:s0 tcontext=system_u:object_r:unreserved_port_t:s0 tclass=tcp_socket permissive=0
```

Root started the server, and *Permission denied* for a port above 1024 is SELinux: 8090 has no type of its own, so it's an `unreserved_port_t`, and `httpd_t` may bind only `http_port_t`, whose TCP ports are in the first line; the `udp` line is for HTTP/3, which runs over UDP. Label it:

```console runnable
$ sudo semanage port -a -t http_port_t -p tcp 8090

$ sudo systemctl restart httpd

$ curl -s localhost:8090/
hello
```

`-a` adds a port. A port that already has a type, such as 8080, which is `http_cache_port_t`, is changed with `-m` instead. The same is how `sshd` is moved to another port on a Red Hat system: `semanage port -a -t ssh_port_t -p tcp 2222`, then the `Port` line.

## audit2allow, last

`audit2allow` turns denials into the rules that would have allowed them:

```console runnable
$ sudo ausearch -m AVC -ts today | audit2allow | grep -v -e '^$' -e '^#='
#!!!! This avc is allowed in the current policy
allow httpd_t httpd_user_content_t:file getattr;
#!!!! This avc can be allowed using the boolean 'nis_enabled'
allow httpd_t unreserved_port_t:tcp_socket name_bind;
#!!!! This avc can be allowed using the boolean 'httpd_read_user_content'
allow httpd_t user_home_t:file { map open read };
allow httpd_t var_t:file getattr;
```

`-ts today` is everything since midnight, so that's every denial in this lesson. The first is the home page's, which the boolean now allows. Each of the others is wider than the problem it came from: the web server could read every file in every home, look up every file labelled `var_t`, and listen on any of tens of thousands of ports; the booleans it suggests are as wide, since `nis_enabled` lets every confined service bind any unreserved port. Each denial was SELinux working, and each had a narrow fix: a label, a boolean, a port. `audit2allow -M NAME` writes such rules as a policy module, and `semodule -i NAME.pp` loads it, and that is right only for software the policy has never heard of, after reading every line of the `NAME.te` it writes. `semodule -l` lists the modules loaded.

Leave the machine, and stop it: `vm stop` throws away everything this lesson changed, and the next `vm` boots Ubuntu again.

```console runnable
$ exit
logout

$ vm stop
```

```quiz
id: se-te
question: "What does SELinux's targeted policy decide an access by?"
options:
  - text: "The type in the process's context and the type in the object's"
    correct: true
  - text: "The program's path, as AppArmor does"
  - text: "The user's UID"
  - text: "The file's permission bits"
explain: "Type enforcement: rules allow one type of process to do something to one type of object."
```

```quiz
id: se-mv
question: "A file made in a home directory is moved with `mv` into `/var/www/html`, and the web server answers 403. Why?"
options:
  - text: "mv kept its label, user_home_t, which httpd_t may not read"
    correct: true
  - text: "Its permissions are wrong"
  - text: "SELinux denies every moved file"
  - text: "The web server caches the directory"
explain: "cp makes a new file, which takes the directory's type; mv keeps the old label."
```

```quiz
id: se-chcon
question: "Why is `semanage fcontext` plus `restorecon` better than `chcon`?"
options:
  - text: "chcon changes only the file, so the next restorecon or relabel puts the policy's label back"
    correct: true
  - text: "chcon only works in permissive mode"
  - text: "chcon changes the permissions too"
  - text: "restorecon is faster"
explain: "semanage fcontext adds the path to the policy's list, so every relabel gives it the right type."
```

```quiz
id: se-permissive
question: "What's permissive mode for?"
options:
  - text: "Finding out whether SELinux causes a problem: nothing is refused, and every denial is still logged"
    correct: true
  - text: "Running without SELinux's labels"
  - text: "Running servers in production"
  - text: "Relabelling the disk"
explain: "setenforce 0 lasts until the next boot; a single domain can be permissive with semanage permissive."
```

```quiz
id: se-disabled
question: "Why is booting with SELinux disabled worse than permissive?"
options:
  - text: "Files created while it's off get no label, so turning it back on needs a relabel of the whole disk"
    correct: true
  - text: "It can't be turned back on"
  - text: "Permissive mode is faster"
  - text: "Disabled mode refuses everything"
explain: "touch /.autorelabel asks for that relabel at the next boot."
```

```quiz
id: se-boolean
question: "`audit2why` says \"The boolean httpd_enable_homedirs was set incorrectly.\" What's the lasting fix?"
options:
  - text: "setsebool -P httpd_enable_homedirs on"
    correct: true
  - text: "setsebool httpd_enable_homedirs on"
  - text: "audit2allow -M homedirs"
  - text: "chcon -R -t httpd_sys_content_t /home"
explain: "Without -P the boolean is back off at the next boot."
```

```quiz
id: se-bind
question: "httpd, started as root, fails with \"Permission denied\" binding port 8090. What's wrong?"
options:
  - text: "The port isn't labelled http_port_t, which is all httpd_t may bind"
    correct: true
  - text: "Only root may bind ports above 1024"
  - text: "Another program has the port"
  - text: "The firewall blocks it"
explain: "semanage port -a -t http_port_t -p tcp 8090 labels it."
```

```quiz
id: se-audit2allow
question: "When is `audit2allow -M` the right fix?"
options:
  - text: "For software the policy doesn't know, after reading every rule it writes"
    correct: true
  - text: "For any denial, since it allows exactly what was denied"
  - text: "When a file has the wrong label"
  - text: "When a boolean is off"
explain: "Its rules allow a type everywhere: a whole class of files or ports, not the one that was denied."
```

```quiz
id: se-domain
question: "Why is sshd confined as `sshd_t` when systemd starts it, but not when root runs it from a shell?"
options:
  - text: "The domain transition is from init_t running sshd_exec_t; unconfined_t running it stays unconfined_t"
    correct: true
  - text: "SELinux ignores root"
  - text: "systemd sets the context from the unit file"
  - text: "A shell runs programs in permissive mode"
explain: "A process's domain comes from who runs which file; the policy's transitions say which."
```

## The commands

| Command | What it does |
| --- | --- |
| `getenforce`, `sestatus` | The mode, and the policy |
| `setenforce 0`, `1` | Permissive, enforcing, until the next boot |
| `/etc/selinux/config`, `enforcing=0`, `selinux=0` | The mode at boot, and the kernel parameters that override it |
| `ls -Z`, `ps -eZ`, `id -Z` | Contexts of files, processes, yourself |
| `ausearch -m AVC -ts recent -i` | Recent denials |
| `audit2why`, `sealert` | Why a denial happened, and what would fix it |
| `matchpathcon PATH` | The label the policy's file contexts give a path |
| `restorecon -Rv PATH` | Puts labels back to the policy's |
| `semanage fcontext -a -t TYPE 'REGEX'` | Adds a path to the file contexts |
| `chcon -t TYPE`, `runcon` | Changes a file's label, or runs a command, by hand, for testing |
| `getsebool -a`, `setsebool -P NAME on` | Lists booleans, sets one for good |
| `semanage port -l`, `-a -t TYPE -p tcp PORT` | Lists and labels ports |
| `semanage permissive -a TYPE` | Makes one domain permissive |
| `sesearch -A -s TYPE`, `seinfo` | Reads the loaded policy |
| `audit2allow -M NAME`, `semodule -i NAME.pp` | Makes and loads a policy module; the last resort |
| `touch /.autorelabel` | Relabels the whole disk at the next boot |

```mistakes
- **Turning SELinux off to fix a problem.** Switch to permissive, read the denial, and fix that.
- **Moving files into place with `mv`.** They keep their old label; `restorecon` them.
- **Fixing a label with `chcon`.** The next relabel undoes it; use `semanage fcontext` and `restorecon`.
- **`setsebool` without `-P`.** The boolean is off again after a reboot.
- **Loading whatever `audit2allow` writes.** It allows far more than the denial; look for a label, a boolean or a port first.
- **Reading "Permission denied" as permissions.** If `ls -l` says yes, check `ls -Z` and the audit log.
```

## Practice

These run in the Rocky Linux machine. Each setup boots it fresh, so `vm` opens a shell in it. Don't `vm stop` it before the check: that throws your work away, and the next boot is Ubuntu. Make the change in a `vm` shell with `sudo`, or from the node with `vm run`, which runs a command as root in the machine.

```task
id: se-site
title: Label a site for good
goal: |
  In the Rocky Linux machine, `httpd` serves `/srv/site` at `http://localhost/site/`, and answers 403 because of the files' SELinux label. Make it serve the page with SELinux enforcing, in a way that lasts: the check relabels `/srv/site` with `restorecon -RF` and reboots first.
setup: |
  vm stop
  vm boot --image rocky
  vm run "mkdir -p /srv/site && echo 'site page' > /srv/site/index.html && printf '%s\n' 'Alias /site /srv/site' '<Directory /srv/site>' '    Require all granted' '</Directory>' > /etc/httpd/conf.d/site.conf && systemctl enable --now httpd"
hints:
  - '`chcon` works until a relabel.'
  - '`semanage fcontext -a -t httpd_sys_content_t` with a regular expression for the directory and everything under it, then `restorecon -Rv`.'
checks:
  - name: after a reboot and a relabel, the page is served, enforcing
    run: |
      vm reboot && vm run 'restorecon -RF /srv/site; curl -s localhost/site/; getenforce'
    expect: |
      site page
      Enforcing
    timeout: 300
solution: |
  vm run "semanage fcontext -a -t httpd_sys_content_t '/srv/site(/.*)?' && restorecon -Rv /srv/site"
```

```task
id: se-homedirs
title: Home pages
goal: |
  In the Rocky Linux machine, `httpd` has UserDir switched on, and `learner` has a page in `~/public_html`, but `http://localhost/~learner/` answers 403. Find the denial, and make the page served with SELinux enforcing, across reboots, without loading a policy module, and with the narrower of the two booleans `audit2why` offers.

  The check reboots it.
setup: |
  vm stop
  vm boot --image rocky
  vm run "sed -i 's/^\( *\)UserDir disabled/\1#UserDir disabled/; s/^\( *\)#UserDir public_html/\1UserDir public_html/' /etc/httpd/conf.d/userdir.conf && su learner -c 'mkdir -p ~/public_html && echo home page > ~/public_html/index.html' && chmod 711 /home/learner && restorecon -R /home/learner/public_html && systemctl enable --now httpd"
hints:
  - '`ausearch -m AVC -ts recent | audit2why` says what was denied and why.'
  - 'A boolean set with `setsebool` lasts only until the reboot, unless you add `-P`.'
checks:
  - name: after a reboot, the page is served by a boolean, enforcing
    run: |
      vm reboot && vm run 'curl -s localhost/~learner/; getsebool httpd_enable_homedirs; getenforce'
    expect: |
      home page
      httpd_enable_homedirs --> on
      Enforcing
    timeout: 300
solution: |
  vm run 'curl -s localhost/~learner/ > /dev/null; ausearch --input-logs -m AVC -ts recent | audit2why | grep -A 2 "Was caused by"'
  vm run 'setsebool -P httpd_enable_homedirs on'
```

```task
id: se-port
title: Another port
goal: |
  In the Rocky Linux machine, `httpd` is configured to listen on port 8090 as well as 80, and won't start. Make it start and answer on both ports, with SELinux enforcing, across reboots, and without loading a policy module.

  The check reboots it.
setup: |
  vm stop
  vm boot --image rocky
  vm run "echo 'port page' > /var/www/html/index.html && echo 'Listen 8090' > /etc/httpd/conf.d/port-8090.conf && systemctl enable httpd && { systemctl start httpd || true; }"
hints:
  - '`journalctl -u httpd` and `ausearch -m AVC -ts recent -i` say what was refused.'
  - '`semanage port -a` gives the port the type `httpd_t` may bind.'
checks:
  - name: after a reboot, httpd is running and answers on 8090 and 80, enforcing
    run: |
      vm reboot && vm run 'systemctl is-active httpd; curl -s localhost:8090/; curl -s localhost/; getenforce'
    expect: |
      active
      port page
      port page
      Enforcing
    timeout: 300
solution: |
  vm run 'semanage port -a -t http_port_t -p tcp 8090 && systemctl restart httpd'
```
