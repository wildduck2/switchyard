---
id: packages-and-branches
title: Packages and branches
summary: "Where nginx comes from: nginx.org's own Linux packages, a distribution's, a source build, a container image. Choose between the mainline, stable and legacy branches by what each lacks and who fixes it, then read what the lab's install left on the node (the signing key checked by SHA-256, the deb822 source, the pin that prefers nginx.org and the hold that keeps 1.31.8) with apt-cache policy and dpkg, and set Ubuntu's own 1.28.3 package beside it."
minutes: 35
objectives:
  - Name the ways to install nginx and say why the course uses nginx.org's packages
  - Choose between mainline, stable and legacy, and say what the 1.28 and 1.30 branches lack against 1.31
  - "Read the lab's install from the files it left: the signing key, the repository, the pin and the version hold"
  - Read `apt-cache policy nginx` and the priorities in it, and say what 100, 500, 900 and 1000 mean to apt
  - Say how Ubuntu's own `nginx` package differs from nginx.org's
  - Say what nginx for Windows is, and why the course leaves it out
sources:
  - title: "nginx: Installing nginx"
    url: https://nginx.org/en/docs/install.html
  - title: "nginx: Linux packages"
    url: https://nginx.org/en/linux_packages.html
  - title: "nginx: download (mainline, stable and legacy versions)"
    url: https://nginx.org/en/download.html
  - title: "nginx.org news, 2026"
    url: https://nginx.org/2026.html
  - title: "NGINX docs: Installing NGINX Open Source"
    url: https://docs.nginx.com/nginx/admin-guide/installing-nginx/installing-nginx-open-source/
  - title: "nginx: security advisories"
    url: https://nginx.org/en/security_advisories.html
  - title: "apt_preferences(5)"
    url: https://manpages.debian.org/unstable/apt/apt_preferences.5.en.html
  - title: "Ubuntu packages: nginx in resolute"
    url: https://packages.ubuntu.com/resolute/nginx
  - title: "Ubuntu Server docs: How to configure nginx"
    url: https://ubuntu.com/server/docs/how-to/web-services/configure-nginx/
  - title: "Ubuntu Server docs: How to use nginx modules"
    url: https://ubuntu.com/server/docs/how-to/web-services/use-nginx-modules/
  - title: "nginx: nginx for Windows"
    url: https://nginx.org/en/docs/windows.html
resources:
  - title: "nginx packaging sources (pkg-oss)"
    url: https://github.com/nginx/pkg-oss
    kind: tool
    note: "The Makefiles and Debian files nginx.org builds its packages from: every configure flag and every file the package installs."
  - title: "nginx CHANGES"
    url: https://nginx.org/en/CHANGES
    kind: reference
    note: "What each mainline release added; the version notes in this course come from here."
---

## Four ways to get nginx

[Installing nginx](https://nginx.org/en/docs/install.html) gives three: on Linux, nginx.org's own packages; on FreeBSD, its packages or its ports; anywhere, a build from source, for what the packages and ports leave out, the most flexible way and the hardest for a beginner. Most servers meet a fourth first, their distribution's own package, and many now meet nginx as a container image.

| Way | Who builds it | Version you get | Covered in |
| --- | --- | --- | --- |
| nginx.org's packages | nginx's own team, from [pkg-oss](https://github.com/nginx/pkg-oss) | The current mainline or stable, the day it ships | This lesson; the lab runs it |
| The distribution's package | The distribution's maintainers | What the release froze, with the distribution's fixes added | This lesson, at the end |
| A source build | You, with `./configure` | Any, with any modules | [[modules-and-building-from-source]] |
| The official image `nginx` | nginx's team, on Debian or Alpine | Mainline (`latest`) or stable | [[nginx-in-containers]] |

The F5 guide to [installing NGINX Open Source](https://docs.nginx.com/nginx/admin-guide/installing-nginx/installing-nginx-open-source/) puts the trade-off plainly: a distribution's package "is maintained by the distribution's repository maintainers", "so F5/NGINX cannot verify its contents, build process, or update frequency", and "the package may be outdated"; nginx.org's "will stay up to date with the latest releases". The Linux course's web-servers module used Ubuntu's package, which is the right first step on a Ubuntu server; this course uses nginx.org's, because the nginx documentation describes the current mainline and the course covers all of it.

## Mainline, stable and legacy

[[what-nginx-is]] read the branches off the version number: an odd middle number is **mainline** (1.31.8), an even one **stable** (1.30.6), and the older stable lines are **legacy** (1.28.3, 1.26.3 and back), as the [download page](https://nginx.org/en/download.html) lists them. Which to run is the question here. The F5 guide answers it for both:

- Mainline "is the latest development version", "updated approximately every 1 or 2 months, includes the latest features, bug fixes and security fixes", and "is recommended for production unless your organization has strict requirements for stability".
- Stable "is updated typically once a year or as needed" for "critical bug fixes or security fixes that are always backported from the Mainline version", and "is recommended for environments with strict requirements for stability".

Once a year the mainline's features become the next stable. The [2026 news](https://nginx.org/2026.html) shows the last cut: on 2026-04-14 "nginx-1.30.0 stable version has been released, incorporating new features and bug fixes from the 1.29.x mainline branch", and the mainline went on as 1.31.0 a month later. Here is what each version on offer has, from the [CHANGES](https://nginx.org/en/CHANGES) file:

| Feature, and the mainline release that added it | 1.28.3, legacy (Ubuntu 26.04's) | 1.30.6, stable | 1.31.8, mainline (the lab) |
| --- | --- | --- | --- |
| `early_hints`, 103 responses from back ends (1.29.0) | no | yes | yes |
| `proxy_http_version 2`, HTTP/2 to back ends (1.29.4) | no | yes | yes |
| `sticky`, `route` and `drain` in open-source upstreams (1.29.6) | no | yes | yes |
| HTTP/1.1 with keepalive to back ends by default (1.29.7) | no: HTTP/1.0, a new connection per request | yes | yes |
| `max_headers` (1.29.8) | no | yes | yes |
| `least_time` in open source, the tunnel module (1.31.0) | no | no | yes |
| Predicate locations, the json module, the control API (1.31.5) | no | no | yes |
| Security fixes from nginx.org | none after 1.28.3, 2026-03-24 | yes | yes |

The last row is the one that matters most. nginx.org fixes security problems in the current mainline and the current stable only: the rewrite-module heap overflow CVE-2026-42945, which the [advisories](https://nginx.org/en/security_advisories.html) list for versions 0.6.27 to 1.30.0, was fixed in 1.31.0 and 1.30.1 on 2026-05-13, and in no 1.28 release. A legacy branch from nginx.org is not a cautious choice; it is an unpatched one. A distribution's legacy version is different, because the distribution's own security team backports the fixes into it, which is what Ubuntu does for its 1.28.3.

## What the lab's install did

nginx.org's [Linux packages](https://nginx.org/en/linux_packages.html) page gives the steps for Ubuntu. Do not run these on the node, which has nginx already; they are here so that you can recognise each piece:

```sh
sudo apt install curl gnupg2 ca-certificates lsb-release ubuntu-keyring
curl https://nginx.org/keys/nginx_signing.key | gpg --dearmor \
    | sudo tee /usr/share/keyrings/nginx-archive-keyring.gpg >/dev/null
echo "deb [signed-by=/usr/share/keyrings/nginx-archive-keyring.gpg] \
https://nginx.org/packages/mainline/ubuntu `lsb_release -cs` nginx" \
    | sudo tee /etc/apt/sources.list.d/nginx.list
echo -e "Package: *\nPin: origin nginx.org\nPin: release o=nginx\nPin-Priority: 900\n" \
    | sudo tee /etc/apt/preferences.d/99nginx
sudo apt update
sudo apt install nginx
```

- **The prerequisites**: curl to fetch the key, gnupg2 to unwrap it, the CA certificates to trust nginx.org's HTTPS, `lsb_release` to name the release, and Ubuntu's own keyring.
- **The key**: `gpg --dearmor` turns the ASCII key into a binary keyring, written where `signed-by` will point.
- **The repository line**, in the one-line format, in `/etc/apt/sources.list.d/nginx.list`. `lsb_release -cs` prints the release's code name, `resolute` on 26.04.
- **The pin**, in `/etc/apt/preferences.d/99nginx`, which makes apt prefer nginx.org's packages to Ubuntu's.
- **The install**, of `nginx` itself.

The lab's install did the same four things in the newer forms apt now prefers, and two more: it installed the module packages beside `nginx`, and it held them all at the versions the course was captured on.

| Step | nginx.org's page | The lab's install |
| --- | --- | --- |
| The key | `/usr/share/keyrings/nginx-archive-keyring.gpg`, unwrapped with `gpg --dearmor`, checked by its fingerprint | `/etc/apt/keyrings/nginx.asc`, the file as nginx.org serves it, checked by its SHA-256 |
| The repository | `/etc/apt/sources.list.d/nginx.list`, one line | `/etc/apt/sources.list.d/nginx.sources`, the deb822 format |
| The pin | `99nginx`, priority 900 | `99nginx`, priority 900 |
| The version | whatever is newest | `1.31.8-1~resolute`, held with `apt-mark hold` |

### The signing key

```console runnable
$ ls -l /etc/apt/keyrings/nginx.asc; head -1 /etc/apt/keyrings/nginx.asc
-rw-r--r-- 1 root root 5006 Nov 16 09:00 /etc/apt/keyrings/nginx.asc
-----BEGIN PGP PUBLIC KEY BLOCK-----

$ sha256sum /etc/apt/keyrings/nginx.asc
55385da31d198fa6a5012d40ae98ecb272a6c4e8fffffba94719ffd3e87de37a  /etc/apt/keyrings/nginx.asc

$ command -v gpg || echo "no gpg on this node"
no gpg on this node
```
<!-- capture: the key file's size, its first line, and whether gpg is installed on the node (the add-on installs no gnupg) -->

- **`/etc/apt/keyrings/`** is the directory Debian and Ubuntu now recommend for repository keys that only `Signed-By` lines refer to. The file is **ASCII-armoured**, text between `-----BEGIN PGP PUBLIC KEY BLOCK-----` and its matching `END` line, which apt reads as it is, so no `gpg --dearmor` was needed and the node has no gpg at all.
- **`sha256sum`** prints the file's SHA-256 checksum. The lab's install downloaded `https://nginx.org/keys/nginx_signing.key` and refused it unless its checksum was this one, pinned in the install script: a stronger check than reading a fingerprint by eye, and the reason the node never needed gpg.

nginx.org's page checks the key another way, on a machine with gpg:

```sh
gpg --dry-run --quiet --no-keyring --import --import-options import-show /usr/share/keyrings/nginx-archive-keyring.gpg
```

It reads the file as if to import it, imports nothing (`--dry-run`, `--no-keyring`), and prints each key with its fingerprint, which must include `573BFD6B3D8FBC641079A6ABABF5BD827BD9BF62`, "nginx signing key <signing-key@nginx.com>", listed as `pub rsa2048 2011-08-19 [SC] [expires: 2027-05-24]`: a 2048-bit RSA key from 2011 that can sign (`S`) and certify (`C`). "Note that the output can contain other keys used to sign the packages." The file holds three: that one, `8540A6F18833A80E9C1653A42FD21310B49F6B46`, which signs the repository for `resolute`, and `9E9BE90EACBCDE69FE9B204CBCDCD8A38D88A2B3`.

An expiry date months away is normal: nginx.org extends it and publishes the key again, and a server whose copy has expired fails `apt update` with a signature error until it fetches the key again.

### The repository

```console runnable
$ cat /etc/apt/sources.list.d/nginx.sources
Types: deb
URIs: https://nginx.org/packages/mainline/ubuntu
Suites: resolute
Components: nginx
Signed-By: /etc/apt/keyrings/nginx.asc
```

This is the **deb822** format, one field per line, which apt has read from `.sources` files for years and Ubuntu has used for its own sources since 24.04. It says what nginx.org's one-line `deb [signed-by=...] https://nginx.org/packages/mainline/ubuntu resolute nginx` says:

| deb822 field | One-line form | Meaning |
| --- | --- | --- |
| `Types: deb` | `deb` | A repository of binary packages (`deb-src` would be source packages) |
| `URIs: https://nginx.org/packages/mainline/ubuntu` | the URL | The repository: `mainline/` in the path is the mainline branch; `https://nginx.org/packages/ubuntu` is stable |
| `Suites: resolute` | `resolute` | The suite, Ubuntu 26.04's code name |
| `Components: nginx` | `nginx` | The component: nginx.org's repository has just the one |
| `Signed-By: /etc/apt/keyrings/nginx.asc` | `[signed-by=...]` | Trust this repository's index only if a key in that file signed it, and trust that file for nothing else |

`Signed-By` matters. A key added the old way, to `/etc/apt/trusted.gpg.d/`, is trusted for every repository the machine uses, so whoever holds it could sign a fake `libc6`; a key named in `Signed-By` vouches for this repository alone. Switching this machine to stable would mean changing the `URIs:` line, then an `apt update`.

### The pin

```console runnable
$ cat /etc/apt/preferences.d/99nginx
Package: *
Pin: origin nginx.org
Pin-Priority: 900
```

A preferences record gives the versions it matches a **priority**, and apt installs the candidate with the highest priority, the newest among equals:

- **`Package: *`**: every package name. Only nginx.org's repository carries packages called `nginx`, `nginx-module-njs` and so on, so in practice this means nginx's.
- **`Pin: origin nginx.org`** matches versions downloaded from the host `nginx.org`. nginx.org's page adds a second line, `Pin: release o=nginx`, which matches by the `Origin: nginx` field of the repository's Release file instead: another way of naming the same repository, which the lab's file does without.
- **`Pin-Priority: 900`**.

[apt_preferences(5)](https://manpages.debian.org/unstable/apt/apt_preferences.5.en.html) says what the numbers mean. Without a pin, apt gives "priority 100 to all installed package versions and priority 500 to all uninstalled package versions". Then:

| Priority | Effect |
| --- | --- |
| P >= 1000 | Installed "even if this constitutes a downgrade of the package" |
| 990 <= P < 1000 | Installed "even if it does not come from the target release" |
| 500 <= P < 990 | Installed "unless there is a version available belonging to the target release" |
| 100 <= P < 500 | Installed "unless there is a version available belonging to some other distribution" |
| 0 < P < 100 | Installed "only if there is no installed version of the package" |
| P < 0 | Never installed |

So 900 beats Ubuntu's 500: apt takes nginx.org's `nginx` even on a day Ubuntu's version number is the higher one, and never mixes nginx.org's `nginx` with Ubuntu's `nginx-common`. Below 1000, it never downgrades to reach it.

### The version hold

The pin chooses the repository; it does not stop the version moving. nginx.org will publish 1.31.9, and the next `apt upgrade` would take it, changing the outputs this course shows. The lab's install ran `apt-mark hold` on `nginx` and its six module packages:

```console runnable
$ apt-mark showhold
nginx
nginx-module-acme
nginx-module-geoip
nginx-module-image-filter
nginx-module-njs
nginx-module-otel
nginx-module-xslt

$ dpkg -l nginx | tail -1
hi  nginx          1.31.8-1~resolute amd64        high performance web server

$ dpkg-query -W nginx 'nginx-module-*'
nginx	1.31.8-1~resolute
nginx-module-acme	1.31.8+0.4.2-1~resolute
nginx-module-geoip	1.31.8-1~resolute
nginx-module-image-filter	1.31.8-1~resolute
nginx-module-njs	1.31.8+1.0.2-1~resolute
nginx-module-otel	1.31.8+0.1.2-1~resolute
nginx-module-xslt	1.31.8-1~resolute

$ dpkg-query -W -f='${Depends}\n' nginx-module-njs
nginx (= 1.31.8-1~resolute), libc6 (>= 2.38), libssl3t64 (>= 3.0.0), libxml2-16 (>= 2.14.0), zlib1g (>= 1:1.1.4)
```
<!-- capture: the architecture in dpkg -l, and njs's Depends line -->

- **`apt-mark showhold`** lists the packages held: apt leaves them where they are on `upgrade`, and changes one only when told to by name with `--allow-change-held-packages`.
- **`dpkg -l`** shows the same in its first two letters: `h`, the wanted state is hold, and `i`, it is installed. Then the name, the version, the architecture and the package's one-line description.
- **The version `1.31.8-1~resolute`**: nginx 1.31.8, nginx.org's first package of it (`-1`), built for `resolute`. The `~` sorts before anything, so a later `1.31.8-1` with no suffix would count as newer.
- **`dpkg-query -W`** prints each installed package matching the names, a tab, and its version.
- **A module package's version** carries two numbers: `1.31.8+1.0.2` is njs 1.0.2 built for nginx 1.31.8.
- **`Depends: nginx (= 1.31.8-1~resolute)`**: a dynamic module is built against one exact nginx, and nginx refuses to load one built for another version. That is why every module package must move with `nginx` itself, and why they are held together.

The other way to stop the version, which the lab does not use, is a pin on the version: a record with `Package: nginx`, `Pin: version 1.31.8-1~resolute` and a priority of 1001, which apt would follow even to downgrade back to it.

## apt-cache policy

`apt-cache policy` shows the versions apt knows of a package, with each one's priority and where it comes from:

```console runnable
$ apt-cache policy nginx
nginx:
  Installed: 1.31.8-1~resolute
  Candidate: 1.31.8-1~resolute
  Version table:
 *** 1.31.8-1~resolute 100
        100 /var/lib/dpkg/status
```
<!-- capture: that the node has no package lists of its own (the sandbox's packages helper keeps them in its cache), so only dpkg's status line is shown -->

- **`Installed`** is the version installed, and **`Candidate`** the one `apt install nginx` would choose now.
- **`***`** marks the installed version in the table. **`100 /var/lib/dpkg/status`** is the installed copy, at the installed priority.

That is all apt knows here: the sandbox keeps the package lists it installs from in its own cache, outside the node, so the node's apt has no list of what nginx.org offers. (On a second visit to this lesson, the list fetched below is still on the node, and this table already shows nginx.org's versions.) Fetch that one repository's list, and nothing else:

```console runnable
$ sudo apt-get update -q -o Dir::Etc::SourceList=/etc/apt/sources.list.d/nginx.sources -o Dir::Etc::SourceParts=- -o APT::Get::List-Cleanup=0
Get:1 https://nginx.org/packages/mainline/ubuntu resolute InRelease [3,970 B]
Get:2 https://nginx.org/packages/mainline/ubuntu resolute/nginx amd64 Packages [41.2 kB]
Fetched 45.2 kB in 1s (52.0 kB/s)
Reading package lists...

$ apt-cache policy nginx | head -9
nginx:
  Installed: 1.31.8-1~resolute
  Candidate: 1.31.8-1~resolute
  Version table:
 *** 1.31.8-1~resolute 900
        900 https://nginx.org/packages/mainline/ubuntu resolute/nginx amd64 Packages
        100 /var/lib/dpkg/status
     1.31.7-1~resolute 900
        900 https://nginx.org/packages/mainline/ubuntu resolute/nginx amd64 Packages
```
<!-- capture: the update's lines and sizes; the policy table; if nginx.org has published a newer mainline since 1.31.8, Candidate names it and the hold is what keeps 1.31.8 installed -->

- **`-o Dir::Etc::SourceList=...`** reads the sources from that one file (apt reads a `.sources` name as deb822), **`-o Dir::Etc::SourceParts=-`** reads no others from `sources.list.d`, and **`-o APT::Get::List-Cleanup=0`** keeps any lists already there. `-q` drops the progress bars.
- **`InRelease`** is the repository's signed index, checked against the keys in the `Signed-By` file; **`Packages`** is its list of packages for this architecture.
- Now the installed version shows **900** too, from `https://nginx.org/packages/mainline/ubuntu resolute/nginx`: the pin applied. Each older mainline package nginx.org still publishes follows at 900.

On a server with Ubuntu's lists as well, the same table ends with Ubuntu's versions at 500, `1.28.3-2ubuntu1.12` from `resolute-security/main` among them. They would lose to 900 even if their version number were higher.

## Ubuntu's own package

Ubuntu 26.04 ships nginx [1.28.3-2ubuntu1.12](https://packages.ubuntu.com/resolute/nginx) on amd64 and arm64: the legacy 1.28 branch, packaged by Debian (`-2`) and changed by Ubuntu (`ubuntu1`), with each update Ubuntu has shipped since raising the number after it. It depends on `nginx-common`, which holds the configuration. Its layout is Debian's, and differs from nginx.org's in ways that break instructions written for the other:

| | nginx.org's package (the lab) | Ubuntu's package |
| --- | --- | --- |
| Version | 1.31.8, current | 1.28.3, legacy, with Ubuntu's backported fixes |
| Packages | `nginx`, with `nginx-debug` inside; `nginx-module-*` | `nginx`, `nginx-common`, `libnginx-mod-*` |
| Sites | `/etc/nginx/conf.d/*.conf`, included in `http` | `/etc/nginx/sites-available/`, turned on by a link in `sites-enabled/`; `conf.d/` too |
| Default site | `conf.d/default.conf`, serving `/usr/share/nginx/html` | `sites-available/default`, serving `/var/www/html` |
| Dynamic modules | Loaded by a `load_module` line you write | Each `libnginx-mod-*` package drops a `load_module` file into `modules-enabled/`, which `nginx.conf` includes |
| Worker user | `nginx` | `www-data` |
| Extra files | none | `snippets/`, `proxy_params`, `fastcgi.conf` |
| njs | 1.0.2 (`nginx-module-njs`) | 0.9.4 (`libnginx-mod-http-js`) |

Ubuntu's docs describe its side: "nginx uses the `sites-available` and `sites-enabled` directories for the configurations of multiple websites"; "The single-site configuration serves files out of `/var/www/html`"; you "enable the site by creating a symlink to it from the `sites-enabled` directory" ([configure nginx](https://ubuntu.com/server/docs/how-to/web-services/configure-nginx/)); and "Dynamic modules are automatically enabled and get reloaded by nginx on installation", each as a file such as `/etc/nginx/modules-enabled/50-mod-http-image-filter.conf` holding one `load_module` line ([nginx modules](https://ubuntu.com/server/docs/how-to/web-services/use-nginx-modules/)).

The trap runs both ways. A tutorial written for Ubuntu's package tells you to link a file into `sites-enabled`; on nginx.org's package that directory is not included anywhere, so the site is ignored and `nginx -t` passes. A tutorial for nginx.org's package names `/usr/share/nginx/html` and the `nginx` user, which Ubuntu's does not use. Before following one, check which package you have:

```console runnable
$ dpkg-query -W -f='${Package} ${Version} ${Maintainer}\n' nginx
nginx 1.31.8-1~resolute NGINX Packaging <nginx-packaging@f5.com>

$ ls /etc/nginx
conf.d  fastcgi_params  mime.types  modules  nginx.conf  scgi_params  uwsgi_params
```
<!-- capture: the Maintainer field of nginx.org's package and the listing of /etc/nginx -->

`${Maintainer}` names who built the package: nginx.org's packaging team here, Ubuntu's developers on a Ubuntu package. No `sites-enabled`, no `modules-enabled`: this is nginx.org's layout.

## nginx for Windows

nginx.org also publishes [nginx for Windows](https://nginx.org/en/docs/windows.html), a zip of each mainline and stable release, started with `start nginx` from its folder and controlled with the same `nginx -s stop`, `quit`, `reload` and `reopen`. The page calls it "a *beta* version": it uses only the `select()` and `poll()` connection methods, so "high performance and scalability should not be expected"; "Although several workers can be started, only one of them actually does any work"; "The UDP (and, inherently, QUIC) functionality is not supported"; and it runs as a console application, not a service. It lacks the XSLT and image filters, GeoIP and embedded Perl. The course leaves it out: run nginx for Windows only to try a configuration on a Windows desktop, and run production nginx on Linux or BSD.

```mistakes
- **Following a Ubuntu tutorial on nginx.org's package.** A file linked into `sites-enabled` is never read, and `nginx -t` still passes; put it in `conf.d/` with a `.conf` name.
- **Choosing a legacy branch from nginx.org for safety.** It gets no security fixes; stable is the conservative branch.
- **Adding nginx.org's key to `trusted.gpg.d`.** It then vouches for every repository; name it with `Signed-By` (`signed-by=` in the one-line form).
- **Upgrading `nginx` without its module packages.** Each module is built for one exact nginx version; move them together, or hold them together.
- **Expecting the pin to keep a version.** A priority below 1000 chooses the repository, not the version; a hold or a version pin keeps the version.
```

## Practice

```quiz
id: pb-branch
question: "A team wants the most conservative nginx.org branch that still gets every security fix. Which one?"
options:
  - text: "Stable (1.30.x)"
    correct: true
    why: "It changes once a year, and gets the critical and security fixes backported from mainline."
  - text: "Legacy (1.28.x)"
    why: "nginx.org fixes nothing in a legacy branch: 1.28 ended with 1.28.3."
  - text: "Mainline (1.31.x)"
    why: "Mainline gets every fix too, but it also changes every month or two, which is not the most conservative choice."
  - text: "Whatever the distribution ships"
    why: "That is the distribution's choice and its maintainers' fixes, not an nginx.org branch."
explain: "F5's guide recommends mainline for production unless strict stability requirements call for stable."
```

```quiz
id: pb-priority
question: "Ubuntu's archive has nginx at priority 500, and nginx.org's repository is pinned at 900. Which nginx does `apt install nginx` take?"
options:
  - text: "nginx.org's, even if Ubuntu's version number were higher"
    correct: true
  - text: "Whichever has the higher version number"
    why: "Version numbers decide only between candidates of the same priority."
  - text: "Ubuntu's, because the distribution comes first"
  - text: "None: apt refuses two sources of one package"
explain: "The highest priority wins; 900 is below 1000, so apt would still not downgrade to reach it."
```

```quiz
id: pb-sites
question: "On the lab's nginx.org package, someone writes a server block to /etc/nginx/sites-available/shop and links it into /etc/nginx/sites-enabled/. What happens after `nginx -t` and a reload?"
options:
  - text: "The test passes and the site is ignored: nothing includes sites-enabled"
    correct: true
  - text: "The site is served"
    why: "Only Ubuntu's nginx.conf includes sites-enabled/*."
  - text: "nginx -t fails: unknown directory"
    why: "nginx never looks in that directory, so it has nothing to complain about."
  - text: "nginx refuses to reload"
explain: "nginx.org's nginx.conf includes /etc/nginx/conf.d/*.conf and nothing else."
```

```quiz
id: pb-depends
question: "Why does nginx-module-njs depend on exactly `nginx (= 1.31.8-1~resolute)`?"
options:
  - text: "A dynamic module is built for one nginx version, and nginx will not load one built for another"
    correct: true
  - text: "njs has the same version number as nginx"
    why: "njs is 1.0.2; the package version 1.31.8+1.0.2 carries both numbers."
  - text: "To stop apt upgrading njs"
  - text: "Because the module is statically linked into nginx"
    why: "It is a separate .so file that a load_module line loads."
explain: "So nginx and its module packages are upgraded, or held, together."
```

```task
id: pb-read-the-install
title: Read the install
goal: |
  From the files and the package database on the node, without the internet, write three files in `~/lab`:

  - `version.txt`: the installed version of the `nginx` package, exactly as dpkg records it;
  - `repo.txt`: the URI of the repository it comes from, `https://...` up to `/ubuntu`;
  - `priority.txt`: the priority the pin gives nginx.org's packages, the number alone.
hints:
  - "`dpkg-query -W -f='${Version}\\n' nginx` prints the version and nothing else."
  - "The repository is in `/etc/apt/sources.list.d/nginx.sources`, on its `URIs:` line; `grep -o` can cut the URI out of it."
  - "The pin is under `/etc/apt/preferences.d/`, on its `Pin-Priority:` line."
checks:
  - name: version.txt has the version dpkg records
    run: |
      v=$(cat /home/learner/lab/version.txt 2>&1)
      if [ "$v" = "$(dpkg-query -W -f='${Version}' nginx)" ]; then echo same; else echo "version.txt says: $v"; fi
    expect: same
  - name: repo.txt has nginx.org's mainline repository
    run: cat /home/learner/lab/repo.txt
    expect: https://nginx.org/packages/mainline/ubuntu
  - name: priority.txt has the pin's priority
    run: cat /home/learner/lab/priority.txt
    expect: "900"
solution: |
  dpkg-query -W -f='${Version}\n' nginx > ~/lab/version.txt
  grep -rho 'https://nginx.org/packages/mainline/ubuntu' /etc/apt/sources.list.d/ | head -1 > ~/lab/repo.txt
  grep -rh -A3 '^Pin: origin nginx.org' /etc/apt/preferences.d/ | sed -n 's/^Pin-Priority: *//p' | head -1 > ~/lab/priority.txt
```
