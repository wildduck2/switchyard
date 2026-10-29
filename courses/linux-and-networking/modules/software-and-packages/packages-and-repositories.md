---
id: packages-and-repositories
title: Packages and repositories
summary: "Where software on Ubuntu comes from. Take a .deb apart with ar and tar, read its control file, read the sources apt fetches from in both formats, follow the chain from a signed InRelease through the Packages index to the .deb, and watch apt refuse a repository whose key or index does not match."
minutes: 45
objectives:
  - Say what a `.deb` holds, take one apart with `ar` and `tar`, and read a package's name, version and architecture from its file name and its `control` file
  - Read the sources in `/etc/apt/sources.list.d`, in the deb822 format and the one-line format, and say what each field names
  - Follow the chain from a signed `InRelease` through a `Packages` index to a `.deb`, and say which hash or signature protects each link
  - Say what `Signed-By` does, find a repository's key in `/usr/share/keyrings`, and read what apt does when the key or an index does not match
sources:
  - title: "deb(5)"
    url: https://manpages.debian.org/unstable/dpkg-dev/deb.5.en.html
  - title: "deb-control(5)"
    url: https://manpages.debian.org/unstable/dpkg-dev/deb-control.5.en.html
  - title: "sources.list(5)"
    url: https://manpages.debian.org/unstable/apt/sources.list.5.en.html
  - title: "apt-secure(8)"
    url: https://manpages.debian.org/unstable/apt/apt-secure.8.en.html
  - title: "apt-ftparchive(1)"
    url: https://manpages.debian.org/unstable/apt-utils/apt-ftparchive.1.en.html
  - title: "Debian wiki: the repository format"
    url: https://wiki.debian.org/DebianRepository/Format
  - title: "LPIC-1 objective 102.4: Use Debian package management"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "Ubuntu Server documentation: package management"
    url: https://documentation.ubuntu.com/server/how-to/software/package-management/
    kind: docs
    note: "Ubuntu's own guide to apt, its sources and its pockets, for the release this machine runs."
  - title: "Ubuntu snapshot service"
    url: https://snapshot.ubuntu.com/
    kind: docs
    note: "The archive as it was at any moment since 2023, which is where the node's own sources point."
---

## Where software comes from

On Ubuntu almost every program arrives in a **package**: an archive with the program's files and a description of it, built by Ubuntu's developers and kept with tens of thousands of others in a **repository**, a web server laid out the way apt expects. Nobody downloads programs from their makers' sites one at a time, and nothing installs anything by copying files by hand. Two programs share the work: **dpkg** installs, removes and keeps track of the packages on this machine, one `.deb` file at a time, and **apt** finds the packages in the repositories, works out what else each one needs, downloads them and hands them to dpkg.

apt reads where to fetch from in **sources** files. The node has one:

```console runnable
$ cat /etc/apt/sources.list.d/ubuntu.sources
Types: deb
URIs: https://snapshot.ubuntu.com/ubuntu/20261012T220000Z
Suites: resolute resolute-updates resolute-backports resolute-security
Components: main universe restricted multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
```

The node fetches from Ubuntu's **snapshot** service, the archive as it was at 22:00 UTC on 12 October 2026, so every node gets the same versions however long after that it is built. The fields come in the next sections. The node is a container, though, and the lessons in this module change the system, so they run in the lab machine, a stock Ubuntu:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ mkdir -p ~/lab/software-and-packages/packages-and-repositories; cd ~/lab/software-and-packages/packages-and-repositories
```

Every command below runs in `lab1`, until the last `exit`. The lab machine has no network, so it cannot reach Ubuntu's servers. linux-system built it a copy of a small part of Ubuntu's archive, taken from the same snapshot and laid out exactly as Ubuntu's is, in `/srv/ubuntu`:

```console runnable
$ ls /srv/ubuntu
dists  pool
```

Every Debian or Ubuntu repository has these two folders. **`pool`** holds the packages, and **`dists`** the indexes that say which of them make up each release.

## A package is an archive

```console runnable
$ ls /srv/ubuntu/pool/universe/s/sl
sl_5.02-1build1_arm64.deb
```

`sl` is a joke, a steam locomotive that drives across the terminal when you type `sl` for `ls`, and a small package to take apart. The pool sorts packages by component, `universe`, then by the first letter of their source package, `s`, then by its name. The file's name has three parts, joined by `_`:

- **`sl`**, the package's name.
- **`5.02-1build1`**, its version. `5.02` is the **upstream version**, the version of `sl` its author released. `-1` is the **Debian revision**, the first Debian package of that release, and `build1` says Ubuntu rebuilt it once, unchanged, against its own libraries. A change Ubuntu makes itself adds `ubuntu1`, as you will see in nginx's.
- **`arm64`**, the architecture it was built for, the processor's: `arm64` here, `amd64` on most PCs. A package with nothing to compile, scripts or documentation, says `all`.

The commands below write `sl_*.deb`, which the shell expands to the file's name, on any architecture:

```console runnable
$ cp /srv/ubuntu/pool/universe/s/sl/sl_*.deb .
$ ar t sl_*.deb
debian-binary
control.tar.zst
data.tar.zst
```

A `.deb` is an **`ar` archive**, the format `ar` makes for libraries of object files, with three members in this order, as deb(5) says it must have:

- **`debian-binary`**, the version of the format.
- **`control.tar.zst`**, the package's description and its scripts, a tar archive compressed with Zstandard.
- **`data.tar.zst`**, the files it installs, laid out from `/`.

**`ar t`** lists the members, and **`ar x`** extracts them:

```console runnable
$ ar x sl_*.deb
$ ls -l
total 36
-rw-r--r-- 1 learner learner   862 Oct 29 12:47 control.tar.zst
-rw-r--r-- 1 learner learner 11715 Oct 29 12:47 data.tar.zst
-rw-r--r-- 1 learner learner     4 Oct 29 12:47 debian-binary
-rw-r--r-- 1 learner learner 12770 Oct 29 12:47 sl_5.02-1build1_arm64.deb
$ cat debian-binary
2.0
```

Format 2.0 has been the only one since 1995. `data.tar.zst` is what dpkg unpacks onto the system:

```console runnable
$ tar -tf data.tar.zst
./
./usr/
./usr/games/
./usr/games/sl
./usr/share/
./usr/share/doc/
./usr/share/doc/sl/
./usr/share/doc/sl/README
./usr/share/doc/sl/README.Debian
./usr/share/doc/sl/README.jp
./usr/share/doc/sl/changelog.Debian.gz
./usr/share/doc/sl/copyright
./usr/share/man/
./usr/share/man/de/
./usr/share/man/de/man6/
./usr/share/man/de/man6/LS.6.gz
./usr/share/man/de/man6/sl.6.gz
./usr/share/man/de.UTF-8/
./usr/share/man/de.UTF-8/man6/
./usr/share/man/de.UTF-8/man6/LS.6.gz
./usr/share/man/de.UTF-8/man6/sl.6.gz
./usr/share/man/ja/
./usr/share/man/ja/man6/
./usr/share/man/ja/man6/LS.6.gz
./usr/share/man/ja/man6/sl.6.gz
./usr/share/man/ja.UTF-8/
./usr/share/man/ja.UTF-8/man6/
./usr/share/man/ja.UTF-8/man6/LS.6.gz
./usr/share/man/ja.UTF-8/man6/sl.6.gz
./usr/share/man/man6/
./usr/share/man/man6/LS.6.gz
./usr/share/man/man6/sl.6.gz
```

GNU tar read the Zstandard compression from the name, `.zst`, with no option for it. The program, `/usr/games/sl`, its documentation and its manual pages in three languages: every Debian package puts its `copyright` and `changelog.Debian.gz` in `/usr/share/doc/NAME`. Nothing goes in `/usr/local`, which is left to the machine's administrator.

`control.tar.zst` holds what dpkg needs to know about the package:

```console runnable
$ tar -tf control.tar.zst
./
./control
./md5sums
$ tar -xOf control.tar.zst ./control
Package: sl
Version: 5.02-1build1
Architecture: arm64
Maintainer: Ubuntu Developers <ubuntu-devel-discuss@lists.ubuntu.com>
Original-Maintainer: Markus Frosch <lazyfrosch@debian.org>
Installed-Size: 99
Depends: libc6 (>= 2.34), libncurses6 (>= 6), libtinfo6 (>= 6)
Section: games
Priority: optional
Homepage: https://github.com/mtoyoda/sl
Description: Correct you if you type `sl' by mistake
 Sl is a program that can display animations aimed to correct you
 if you type 'sl' by mistake.
 SL stands for Steam Locomotive.
```

**`-x`** extracts, **`-O`** writes the file to standard output in place of the disk, and `./control` names the one member to extract. The **control file** is a set of `Field: value` lines, the format deb-control(5) gives:

- **`Package`**, **`Version`** and **`Architecture`** are what the file's name said.
- **`Maintainer`** is who answers for the package in Ubuntu, and **`Original-Maintainer`** who does in Debian, where Ubuntu took it from.
- **`Installed-Size`** is in KiB: 99 KiB once unpacked.
- **`Depends`** is what must be installed first, each with the lowest version that will do. `sl` draws with ncurses, so it needs `libncurses6` and `libtinfo6`, and every compiled program needs the C library, `libc6`. Packages also say what they **`Recommends`**, **`Suggests`**, **`Conflicts`** with, **`Breaks`**, **`Replaces`** and **`Provides`**, and *Querying packages* reads them.
- **`Section`** and **`Priority`** sort the archive: `optional` is most packages, and `required` and `important` are the ones a system cannot do without.
- **`Description`** is one short line, then a long one whose lines start with a space.

**`md5sums`** lists an MD5 sum for every file the package installs, which *Updates and security patches* uses to find a file changed since. Larger packages have scripts here too, `preinst`, `postinst`, `prerm` and `postrm`, which dpkg runs before and after it unpacks or removes the files, and a **`conffiles`** list: *dpkg* opens one. `dpkg-deb` reads all of this without `ar` and `tar`, and *dpkg* uses it. Taking one apart by hand shows that a package is no more than two tar archives and a version number.

## Sources

apt finds packages in the repositories its sources name. The lab machine's are the local copy:

```console runnable
$ ls /etc/apt/sources.list.d
ubuntu.sources
$ cat /etc/apt/sources.list.d/ubuntu.sources
Types: deb
URIs: file:/srv/ubuntu
Suites: resolute resolute-updates
Components: main universe
Signed-By: /usr/share/keyrings/switchyard-archive-keyring.gpg

Types: deb
URIs: file:/srv/ubuntu
Suites: resolute-security
Components: main universe
Signed-By: /usr/share/keyrings/switchyard-archive-keyring.gpg
```

This is the **deb822 format**, named for the RFC 822 mail headers it looks like. Each blank-line-separated block is a **stanza**, and each stanza names one or more repositories:

- **`Types`**: `deb` for packages to install, `deb-src` for their source code. `Types: deb deb-src` names both.
- **`URIs`**: where the repository is. A stock Ubuntu says `http://archive.ubuntu.com/ubuntu/` on a PC, `http://ports.ubuntu.com/ubuntu-ports/` on arm64, and the security stanza `http://security.ubuntu.com/ubuntu/`. Here it is `file:/srv/ubuntu`, a folder: apt reads it in place, with no download.
- **`Suites`**: which of the repository's releases, a folder each in `dists`. `resolute` is Ubuntu 26.04's codename, the release as it shipped, frozen on release day. The **pockets** add to it: **`resolute-updates`** takes bug fixes, **`resolute-security`** security fixes, which also go to `-updates`, and `resolute-backports`, which a stock Ubuntu names and this copy leaves out, newer versions of a few programs. A stock Ubuntu gives `-security` a stanza of its own because it fetches it from another server, `security.ubuntu.com`, which carries the fixes first.
- **`Components`**: parts of each suite. **`main`** is the free software Canonical supports, **`universe`** the free software the community keeps, and the two a stock Ubuntu adds, **`restricted`** and **`multiverse`**, drivers that are not free and software with legal limits on its use.
- **`Signed-By`**: the key the repository's index must be signed with, which comes below.

A stanza can also say `Architectures:`, and `Enabled: no` to turn it off without deleting it. Before deb822, every repository was one line in `/etc/apt/sources.list`. The file is still there, with a pointer:

```console runnable
$ cat /etc/apt/sources.list
# Ubuntu sources have moved to the /etc/apt/sources.list.d/ubuntu.sources
# file, which uses the deb822 format. Use deb822-formatted .sources files
# to manage package sources in the /etc/apt/sources.list.d/ directory.
# See the sources.list(5) manual page for details.
```

The **one-line format** is still read, in `sources.list` and in any `.list` file in `sources.list.d`, and tutorials and other distributions use it. One line holds a type, options in square brackets, the URI, one suite and its components:

```console runnable
$ echo 'deb [signed-by=/usr/share/keyrings/switchyard-archive-keyring.gpg] file:/srv/ubuntu resolute main universe' | sudo tee /etc/apt/sources.list.d/local.list
deb [signed-by=/usr/share/keyrings/switchyard-archive-keyring.gpg] file:/srv/ubuntu resolute main universe
```

That is the first suite of the first stanza again, written the old way. **`sudo tee`** writes the file as root: `sudo echo ... > file` would not, since the shell, running as learner, opens the file before `sudo` starts. Refreshing the indexes now reads both files:

```console runnable
$ sudo apt update
Get:1 file:/srv/ubuntu resolute InRelease [2382 B]
Get:2 file:/srv/ubuntu resolute-updates InRelease [2390 B]
Get:1 file:/srv/ubuntu resolute InRelease [2382 B]
Get:3 file:/srv/ubuntu resolute-security InRelease [2391 B]
Get:2 file:/srv/ubuntu resolute-updates InRelease [2390 B]
Get:3 file:/srv/ubuntu resolute-security InRelease [2391 B]
Get:4 file:/srv/ubuntu resolute/main arm64 Packages [9182 B]
Get:5 file:/srv/ubuntu resolute/universe arm64 Packages [1159 B]
Get:6 file:/srv/ubuntu resolute-updates/main arm64 Packages [3163 B]
Get:7 file:/srv/ubuntu resolute-security/main arm64 Packages [2280 B]
All packages are up to date.
Warning: Target Packages (main/binary-arm64/Packages) is configured multiple times in /etc/apt/sources.list.d/local.list:1 and /etc/apt/sources.list.d/ubuntu.sources:1
Warning: Target Packages (main/binary-all/Packages) is configured multiple times in /etc/apt/sources.list.d/local.list:1 and /etc/apt/sources.list.d/ubuntu.sources:1
Warning: Target Translations (main/i18n/Translation-en) is configured multiple times in /etc/apt/sources.list.d/local.list:1 and /etc/apt/sources.list.d/ubuntu.sources:1
Warning: Target Packages (universe/binary-arm64/Packages) is configured multiple times in /etc/apt/sources.list.d/local.list:1 and /etc/apt/sources.list.d/ubuntu.sources:1
Warning: Target Packages (universe/binary-all/Packages) is configured multiple times in /etc/apt/sources.list.d/local.list:1 and /etc/apt/sources.list.d/ubuntu.sources:1
Warning: Target Translations (universe/i18n/Translation-en) is configured multiple times in /etc/apt/sources.list.d/local.list:1 and /etc/apt/sources.list.d/ubuntu.sources:1
Warning: Target Packages (main/binary-arm64/Packages) is configured multiple times in /etc/apt/sources.list.d/local.list:1 and /etc/apt/sources.list.d/ubuntu.sources:1
Warning: Target Packages (main/binary-all/Packages) is configured multiple times in /etc/apt/sources.list.d/local.list:1 and /etc/apt/sources.list.d/ubuntu.sources:1
Warning: Target Translations (main/i18n/Translation-en) is configured multiple times in /etc/apt/sources.list.d/local.list:1 and /etc/apt/sources.list.d/ubuntu.sources:1
Warning: Target Packages (universe/binary-arm64/Packages) is configured multiple times in /etc/apt/sources.list.d/local.list:1 and /etc/apt/sources.list.d/ubuntu.sources:1
Warning: Target Packages (universe/binary-all/Packages) is configured multiple times in /etc/apt/sources.list.d/local.list:1 and /etc/apt/sources.list.d/ubuntu.sources:1
Warning: Target Translations (universe/i18n/Translation-en) is configured multiple times in /etc/apt/sources.list.d/local.list:1 and /etc/apt/sources.list.d/ubuntu.sources:1
```

apt said every index it read: each **`Get`** line is one file, numbered, with its size, and the `InRelease` lines show twice with the same numbers, the same three files. The **`Warning`** lines say the same suite is named in two files: apt fetches it once, and says where it found the second. `apt` prints `Warning:` and `Error:` in full in a terminal; `apt-get`, and `apt` in a pipe, print `W:` and `E:`. `apt update` only refreshes what apt knows about the repositories, and installs nothing: *apt* comes back to it. The line was for reading, so it goes:

```console runnable
$ sudo rm /etc/apt/sources.list.d/local.list
```

## The chain from the index to a package

`dists/SUITE` holds the index of a suite:

```console runnable
$ ls /srv/ubuntu/dists/resolute-security
InRelease  Release  Release.gpg  main  universe
$ cat /srv/ubuntu/dists/resolute-security/Release
Architectures: arm64
Codename: resolute
Components: main universe
Date: Thu, 29 Oct 2026 12:15:05 +0000
Description: Part of Ubuntu 26.04's archive, from its snapshot
Label: Ubuntu
Origin: Ubuntu
Suite: resolute-security
Version: 26.04
MD5Sum:
 5febaa8bf3255041e7a78576531fca8e             5805 main/binary-arm64/Packages
 b5a16ca3f25d906c285dfc04924a84f8             2280 main/binary-arm64/Packages.gz
 d41d8cd98f00b204e9800998ecf8427e                0 universe/binary-arm64/Packages
 4a4dd3598707603b3f76a2378a4504aa               20 universe/binary-arm64/Packages.gz
SHA1:
 5fea707c0a3757890a04a8a61305256f4041aec8             5805 main/binary-arm64/Packages
 969d7c2f931d48c6f764c4f36af75dbeddeec346             2280 main/binary-arm64/Packages.gz
 da39a3ee5e6b4b0d3255bfef95601890afd80709                0 universe/binary-arm64/Packages
 a0fddd5458378c1bf3c10dd2f5c060d1347741ed               20 universe/binary-arm64/Packages.gz
SHA256:
 b034924ff0e25315c655f9d355422d19bcc537d50f63fb09218a90843ed7d914             5805 main/binary-arm64/Packages
 3ebe4eaa09f652934d21d33ba62c0975515bc48f399290cadaaa0e4343bb596a             2280 main/binary-arm64/Packages.gz
 e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855                0 universe/binary-arm64/Packages
 f61f27bd17de546264aa58f40f3aafaac7021e0ef69c17f6b1b4cd7664a037ec               20 universe/binary-arm64/Packages.gz
SHA512:
 e6fcc35086a6b4b69544d710f914c6928e45a1e2120d0413b65472b2328e15fcb93f9707ea3a43f891754f768c20ace5d9b660b12b7251a2a4b626df819e44f9             5805 main/binary-arm64/Packages
 27e103fcb827e636a79804250b5ccae8b760d994b41cfffb12136c2e46a6e5fa00d9b11099a7af2f6f3941f09a40d81696b1ff0886a3224848b9088db2de5ecc             2280 main/binary-arm64/Packages.gz
 cf83e1357eefb8bdf1542850d66d8007d620e4050b5715dc83f4a921d36ce9ce47d0d13c5d85f2b0ff8318d2877eec2f63b931bd47417a81a538327af927da3e                0 universe/binary-arm64/Packages
 1b46b9b08d5b338be9d732a1724795b2eab63daffde377218727c90857b79fe6a47bceed495117fcde60f7339812ef75ef4c69f82dd79fb69b6cbf8006b521f2               20 universe/binary-arm64/Packages.gz
```

The **`Release`** file says what the suite is and lists every index in it with its size and hashes. `Origin`, `Label`, `Suite` and `Codename` are what *Holds, pins and alternatives* pins by, and what unattended-upgrades matches in *Updates and security patches*, and they say `Ubuntu` here as they do in Ubuntu's own. `Date` is when the index was made: Ubuntu's `resolute` says 23 April 2026, release day, and never changes again. Debian's security archive adds `Valid-Until`, a date after which apt refuses the index, so that no one can keep feeding a machine an old one that lacks a fix. Under the fields, the hashes:

```console runnable
$ grep -A4 '^SHA256:' /srv/ubuntu/dists/resolute-security/Release
SHA256:
 b034924ff0e25315c655f9d355422d19bcc537d50f63fb09218a90843ed7d914             5805 main/binary-arm64/Packages
 3ebe4eaa09f652934d21d33ba62c0975515bc48f399290cadaaa0e4343bb596a             2280 main/binary-arm64/Packages.gz
 e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855                0 universe/binary-arm64/Packages
 f61f27bd17de546264aa58f40f3aafaac7021e0ef69c17f6b1b4cd7664a037ec               20 universe/binary-arm64/Packages.gz
```

MD5 and SHA-1 are broken, and apt uses only SHA-256 or stronger for its checks. The security pocket of this copy has no `universe` packages, so that index is empty, and `e3b0c442...` is the SHA-256 of nothing at all. **`main/binary-arm64/Packages`** is the index of the security pocket's `main` packages for arm64, plain and compressed. Every package in it is a stanza. **`dpkg --print-architecture`** prints the machine's architecture, so the command reads the index for yours:

```console runnable
$ grep -A16 '^Package: nginx$' /srv/ubuntu/dists/resolute-security/main/binary-$(dpkg --print-architecture)/Packages
Package: nginx
Architecture: arm64
Version: 1.28.3-2ubuntu1.11
Priority: optional
Section: httpd
Maintainer: Ubuntu Developers <ubuntu-devel-discuss@lists.ubuntu.com>
Original-Maintainer: Debian Nginx Maintainers <pkg-nginx-maintainers@alioth-lists.debian.net>
Installed-Size: 1597
Provides: httpd, httpd-cgi, nginx-abi-1.28.3-1
Depends: libc6 (>= 2.34), libcrypt1 (>= 1:4.1.0), libpcre2-8-0 (>= 10.22), libssl3t64 (>= 3.0.0), zlib1g (>= 1:1.1.4), nginx-common (= 1.28.3-2ubuntu1.11)
Breaks: nginx-core (<< 1.22.1-6~), nginx-extras (<< 1.22.1-6~), nginx-light (<< 1.22.1-6~)
Replaces: nginx-core (<< 1.22.1-6~), nginx-extras (<< 1.22.1-6~), nginx-light (<< 1.22.1-6~)
Filename: pool/main/n/nginx/nginx_1.28.3-2ubuntu1.11_arm64.deb
Size: 610028
MD5sum: ea59fc6821f1f1dcbfc535ae13e1735f
SHA1: d3012d1203280c3e6370b9c658e44ea5278756cd
SHA256: baba801f798510713dbabdf0c500351ffd8d83eca286f8fc4ca5ba9d0d614812
```

The control file again, with what apt needs to fetch the package: **`Filename`** is its path from the repository's top, in `pool`, **`Size`** its size, and **`SHA256`** its hash. This suite has nginx at **`1.28.3-2ubuntu1.11`**: the eleventh Ubuntu change to Debian's `1.28.3-2`, security fixes.

The **`InRelease`** file is the `Release` file again, signed:

```console runnable
$ head -n 5 /srv/ubuntu/dists/resolute-security/InRelease
-----BEGIN PGP SIGNED MESSAGE-----
Hash: SHA512

Architectures: arm64
Codename: resolute
$ tail -n 7 /srv/ubuntu/dists/resolute-security/InRelease
-----BEGIN PGP SIGNATURE-----

iHUEARYKAB0WIQS8/jwmbaO4JqEgYOEENv1NEtenyAUCauM4yQAKCRAENv1NEten
yJGxAP4x4LQTsYedgt7W2i5A/uE0A/dA+GCqX+48fZ3RmtVOqAD/UXNLNb27aObG
hMxbw/6e325oqkuNEwh9Zm1EvLZxSAY=
=Tzl4
-----END PGP SIGNATURE-----
```

An OpenPGP **clearsigned** message: the text as it was, then a signature over it. `Release.gpg` is the same signature in a file of its own, for old versions of apt, which read `Release` and `Release.gpg` as a pair.

That makes a chain, and the signature at its top is the only part apt has to trust. apt checks `InRelease`'s signature with the key `Signed-By` names. The `Release` inside then gives the SHA-256 of each `Packages` index, which apt checks when it fetches one, and each stanza in `Packages` gives the SHA-256 of a `.deb`, which apt checks when it downloads it. The mirror a package comes from need not be trusted at all: change one byte of a package, of an index or of the `Release` file, and the hash or the signature above it no longer matches.

```figure apt-and-dpkg
How a package gets from a repository onto the machine, in three columns. The repository, on the left: dists/resolute-security/InRelease, the Release file signed with the archive's key; under it main/binary-arm64/Packages, the index, whose SHA-256 the Release file lists; under that pool/main/n/nginx/nginx_1.28.3-2ubuntu1.11_arm64.deb, whose SHA-256 the Packages index lists. apt, in the middle: apt update reads InRelease and the Packages indexes, checks InRelease with the key Signed-By names, from /usr/share/keyrings on the right, and each Packages index against Release, and keeps them in /var/lib/apt/lists. apt install works out from those lists what else a package needs, downloads each .deb to /var/cache/apt/archives, checks it against Packages, and hands it to dpkg. dpkg, on the right: it unpacks data.tar onto /, runs the scripts in control.tar, and records the package, its files and its state in /var/lib/dpkg.
```

## Keys

```console runnable
$ ls /usr/share/keyrings
switchyard-archive-keyring.gpg  ubuntu-archive-removed-keys.gpg  ubuntu-cloudimage-removed-keys.gpg
ubuntu-archive-keyring.gpg      ubuntu-cloudimage-keyring.gpg    ubuntu-master-keyring.gpg
```

**`/usr/share/keyrings`** holds the keys packages install for apt to check with. `ubuntu-archive-keyring.gpg` comes from the `ubuntu-keyring` package and holds the keys Ubuntu signs its archive with; the `removed-keys` files are the ones it signed with before. `switchyard-archive-keyring.gpg` is the one linux-system made when it built `/srv/ubuntu`. `gpg --show-keys` reads a key file without adding it to your own keyring:

```console runnable
$ gpg --show-keys /usr/share/keyrings/ubuntu-archive-keyring.gpg
gpg: Warning: using insecure memory!
gpg: directory '/home/learner/.gnupg' created
gpg: keybox '/home/learner/.gnupg/pubring.kbx' created
gpg: /home/learner/.gnupg/trustdb.gpg: trustdb created
pub   rsa4096 2012-05-11 [SC]
      790BC7277767219C42C86F933B4FE6ACC0B21F32
uid                      Ubuntu Archive Automatic Signing Key (2012) <ftpmaster@ubuntu.com>

pub   rsa4096 2012-05-11 [SC]
      843938DF228D22F7B3742BC0D94AA3F0EFE21092
uid                      Ubuntu CD Image Automatic Signing Key (2012) <cdimage@ubuntu.com>

pub   rsa4096 2018-09-17 [SC]
      F6ECB3762474EDA9D21B7022871920D1991BC93C
uid                      Ubuntu Archive Automatic Signing Key (2018) <ftpmaster@ubuntu.com>

$ gpg --show-keys /usr/share/keyrings/switchyard-archive-keyring.gpg
gpg: Warning: using insecure memory!
pub   ed25519 2026-10-29 [SC]
      BCFE3C266DA3B826A12060E10436FD4D12D7A7C8
uid                      Switchyard local archive <archive@switchyard.invalid>

```

gpg made `~/.gnupg` the first time it ran, which is harmless. **`using insecure memory`** says it could not lock its memory, so a secret it held could be written to swap: the lab machine's processes may not lock memory, and `--show-keys` holds no secret. Each key has a **fingerprint**, the 40 hex digits, and its last 16 are the **key ID** apt prints in its errors. The local archive's key is new every time linux-system is installed, so yours has another fingerprint and date. Its secret half, the one that signs, was deleted once the indexes were signed, so nothing can sign another index with it.

**`Signed-By`** ties a repository to one key file. Without it apt would accept a signature from any key it trusts, and the key you add for one vendor's repository could sign an index that claims to be Ubuntu's. The old way, `apt-key add`, put every key in one keyring that every repository shared, which is why apt dropped it in version 2.9.17, and 26.04 has no `apt-key`. A vendor's instructions now say to put its key in `/etc/apt/keyrings`, and name it in the vendor's stanza.

## When a link breaks

A stanza for the same repository, but naming Ubuntu's key, and nothing else for apt to read:

```console runnable
$ sudo mv /etc/apt/sources.list.d/ubuntu.sources ..
$ printf '%s\n' 'Types: deb' 'URIs: file:/srv/ubuntu' 'Suites: resolute' 'Components: main' 'Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg' | sudo tee /etc/apt/sources.list.d/wrong.sources
Types: deb
URIs: file:/srv/ubuntu
Suites: resolute
Components: main
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
$ sudo apt update
Get:1 file:/srv/ubuntu resolute InRelease [2382 B]
Get:1 file:/srv/ubuntu resolute InRelease [2382 B]
Err:1 file:/srv/ubuntu resolute InRelease
  The following signatures couldn't be verified because the public key is not available: NO_PUBKEY 0436FD4D12D7A7C8
All packages are up to date.
Warning: An error occurred during the signature verification. The repository is not updated and the previous index files will be used. OpenPGP signature verification failed: file:/srv/ubuntu resolute InRelease: The following signatures couldn't be verified because the public key is not available: NO_PUBKEY 0436FD4D12D7A7C8
Warning: Failed to fetch file:/srv/ubuntu/dists/resolute/InRelease  The following signatures couldn't be verified because the public key is not available: NO_PUBKEY 0436FD4D12D7A7C8
Warning: Some index files failed to download. They have been ignored, or old ones used instead.
$ echo "status $?"
status 0
```

**`Err:1`** is the `InRelease` file, and **`NO_PUBKEY 3CD32DC6544FBF50`** the ID of the key that signed it, the local archive's, which is not in the file `Signed-By` named. apt refused the new index and kept **the previous index files**, the ones the last `apt update` fetched, so the machine goes on installing what it knew yesterday, and the command's status was 0. The refusal itself is a `Warning`: a script that runs `apt update` and checks only the status never sees it. **`--error-on=any`** makes every failure an error:

```console runnable
$ sudo apt-get update --error-on=any
Get:1 file:/srv/ubuntu resolute InRelease [2382 B]
Get:1 file:/srv/ubuntu resolute InRelease [2382 B]
Err:1 file:/srv/ubuntu resolute InRelease
  The following signatures couldn't be verified because the public key is not available: NO_PUBKEY 0436FD4D12D7A7C8
Reading package lists... Done
W: An error occurred during the signature verification. The repository is not updated and the previous index files will be used. OpenPGP signature verification failed: file:/srv/ubuntu resolute InRelease: The following signatures couldn't be verified because the public key is not available: NO_PUBKEY 0436FD4D12D7A7C8
E: Failed to fetch file:/srv/ubuntu/dists/resolute/InRelease  The following signatures couldn't be verified because the public key is not available: NO_PUBKEY 0436FD4D12D7A7C8
E: Some index files failed to download. They have been ignored, or old ones used instead.
$ echo "status $?"
status 100
```

`apt-get` is the command scripts use, and *apt* says why. With `--error-on=any` the failed fetch is an error, **`E:`**, and the status is 100, which a script's `set -e` or `||` sees.

The fix for `NO_PUBKEY` is the right key, from the vendor's own site, in a file the stanza names. Never turn the check off: `[trusted=yes]` or `Trusted: yes` makes apt accept a repository with no signature at all, and whoever can change what you download then chooses what you install.

A changed index fails the next link down. A copy of the archive whose `Packages` index says `sl` is version 5.03:

```console runnable
$ sudo rm /etc/apt/sources.list.d/wrong.sources
$ cp -r /srv/ubuntu mirror
$ sed -i 's/^Version: 5.02-1build1$/Version: 5.03/' mirror/dists/resolute/universe/binary-$(dpkg --print-architecture)/Packages
$ gzip -9nkf mirror/dists/resolute/universe/binary-$(dpkg --print-architecture)/Packages
$ printf '%s\n' 'Types: deb' "URIs: file:$PWD/mirror" 'Suites: resolute' 'Components: main universe' 'Signed-By: /usr/share/keyrings/switchyard-archive-keyring.gpg' | sudo tee /etc/apt/sources.list.d/mirror.sources
Types: deb
URIs: file:/home/learner/lab/software-and-packages/packages-and-repositories/mirror
Suites: resolute
Components: main universe
Signed-By: /usr/share/keyrings/switchyard-archive-keyring.gpg
$ sudo apt update
Get:1 file:/home/learner/lab/software-and-packages/packages-and-repositories/mirror resolute InRelease [2382 B]
Get:1 file:/home/learner/lab/software-and-packages/packages-and-repositories/mirror resolute InRelease [2382 B]
Get:2 file:/home/learner/lab/software-and-packages/packages-and-repositories/mirror resolute/main arm64 Packages [9182 B]
Get:3 file:/home/learner/lab/software-and-packages/packages-and-repositories/mirror resolute/universe arm64 Packages [1159 B]
Err:3 file:/home/learner/lab/software-and-packages/packages-and-repositories/mirror resolute/universe arm64 Packages
  Hash Sum mismatch
  Hashes of expected file:
   - Filesize:1159 [weak]
   - SHA512:5e3acc75cab2017774f479e4b1de86232b0b134d4bf3ae012bab64d369f02634c42d26585f92aeeb42a00441aa484d44c756799f3fe34ec6793cb77d8620cfa8
   - SHA256:17014aeed1e9396c75fe6003783164fe70c00542d3bebf7afeeeef99dc1d3ce7
   - SHA1:69b415f2cf35cd026bef15f331f31c7c6515c735 [weak]
   - MD5Sum:a49ac53bdbe3db9d716d9bbb162558e4 [weak]
  Hashes of received file:
   - SHA512:8f6c9fea8c7f47139c90006ab287b3c209f4962d43c273d9deeaa8e52d9ce8def8cfe6d7e2894f8358cd9de4cce76267f9c48790a3a397167ffdc40b0b43a8c3
   - SHA256:93a2f8944579ae39a104003cdc348c32fcf5830f44454136a25b53b62e940b8d
   - SHA1:09ad370ec0ce557d787e5313252793bd246c54df [weak]
   - MD5Sum:951e70b08f282f2730e00e4a71dbb2c2 [weak]
   - Filesize:1159 [weak]
  Last modification reported: Thu, 29 Oct 2026 12:47:53 +0000
  Release file created at: Thu, 29 Oct 2026 12:15:05 +0000
Ign:2 file:/home/learner/lab/software-and-packages/packages-and-repositories/mirror resolute/main arm64 Packages
Notice: Download is performed unsandboxed as root as file '/home/learner/lab/software-and-packages/packages-and-repositories/mirror/dists/resolute/InRelease' couldn't be accessed by user '_apt'. - pkgAcquire::Run (13: Permission denied)
Error: Failed to fetch file:/home/learner/lab/software-and-packages/packages-and-repositories/mirror/dists/resolute/universe/binary-arm64/Packages.gz  Hash Sum mismatch
   Hashes of expected file:
    - Filesize:1159 [weak]
    - SHA512:5e3acc75cab2017774f479e4b1de86232b0b134d4bf3ae012bab64d369f02634c42d26585f92aeeb42a00441aa484d44c756799f3fe34ec6793cb77d8620cfa8
    - SHA256:17014aeed1e9396c75fe6003783164fe70c00542d3bebf7afeeeef99dc1d3ce7
    - SHA1:69b415f2cf35cd026bef15f331f31c7c6515c735 [weak]
    - MD5Sum:a49ac53bdbe3db9d716d9bbb162558e4 [weak]
   Hashes of received file:
    - SHA512:8f6c9fea8c7f47139c90006ab287b3c209f4962d43c273d9deeaa8e52d9ce8def8cfe6d7e2894f8358cd9de4cce76267f9c48790a3a397167ffdc40b0b43a8c3
    - SHA256:93a2f8944579ae39a104003cdc348c32fcf5830f44454136a25b53b62e940b8d
    - SHA1:09ad370ec0ce557d787e5313252793bd246c54df [weak]
    - MD5Sum:951e70b08f282f2730e00e4a71dbb2c2 [weak]
    - Filesize:1159 [weak]
   Last modification reported: Thu, 29 Oct 2026 12:47:53 +0000
   Release file created at: Thu, 29 Oct 2026 12:15:05 +0000
Error: Some index files failed to download. They have been ignored, or old ones used instead.
$ echo "status $?"
status 100
```

The signature is fine, since `InRelease` was not touched, but the `Packages` index apt received no longer has the SHA-256 that `InRelease` gives for it: **`Hash Sum mismatch`**, with both sets of hashes, and `[weak]` beside the ones apt does not trust alone. That one is an `Error`, and the status is 100. The **`Notice`** is about who read the files: apt fetches as the user **`_apt`**, which has no rights of its own, so that a flaw in a download method cannot do much, and `_apt` cannot read your home folder, so apt read the copy as root. On a real mirror the same error usually means the mirror was caught halfway through an update, and trying again a few minutes later fixes it. Put the machine's own sources back:

```console runnable
$ sudo rm /etc/apt/sources.list.d/mirror.sources
$ sudo mv ../ubuntu.sources /etc/apt/sources.list.d/
$ sudo apt update
Get:1 file:/srv/ubuntu resolute InRelease [2382 B]
Get:2 file:/srv/ubuntu resolute-updates InRelease [2390 B]
Get:1 file:/srv/ubuntu resolute InRelease [2382 B]
Get:3 file:/srv/ubuntu resolute-security InRelease [2391 B]
Get:2 file:/srv/ubuntu resolute-updates InRelease [2390 B]
Get:3 file:/srv/ubuntu resolute-security InRelease [2391 B]
All packages are up to date.
```

## What apt keeps

```console runnable
$ ls /var/lib/apt/lists
_srv_ubuntu_dists_resolute-security_InRelease                   _srv_ubuntu_dists_resolute_InRelease                       lock
_srv_ubuntu_dists_resolute-security_main_binary-arm64_Packages  _srv_ubuntu_dists_resolute_main_binary-arm64_Packages      partial
_srv_ubuntu_dists_resolute-updates_InRelease                    _srv_ubuntu_dists_resolute_universe_binary-arm64_Packages
_srv_ubuntu_dists_resolute-updates_main_binary-arm64_Packages   auxfiles
```

**`/var/lib/apt/lists`** holds the indexes `apt update` fetched, one file each, named after its URI with `/` turned into `_`: an `InRelease` and the `Packages` files for each suite. The `universe` indexes of `resolute-updates` and `resolute-security` have no file: this copy has no `universe` package in either, and apt keeps no file for an index that `Release` lists as empty. The mirror's are gone: `apt update` deletes the lists of a repository no source names any more. Everything apt knows about what it could install comes from these files, which is why every apt session starts with `apt update`: on a machine where no one has run it for a month, apt installs month-old versions, or fails to download a file the mirror has deleted since.

```console runnable
$ exit
logout
```

The lab machine shuts down when the lesson changes, and comes back with none of what you changed, `sources.list.d` included.

```mistakes
- **`sudo echo LINE > /etc/apt/sources.list.d/x.list`.** The shell opens the file as you, before `sudo` runs, and says `Permission denied`. Pipe into `sudo tee FILE`.
- **Trusting the status of `apt update`.** A key that does not match is a warning, and the status is 0: apt goes on with the old indexes. Read the output, or use `apt-get update --error-on=any`.
- **`[trusted=yes]` to get past `NO_PUBKEY`.** It turns off the check that keeps others from choosing what you install. Get the vendor's key and name it in `Signed-By`.
- **`apt-key add`.** It is gone from apt 2.9 on. Put the key in `/etc/apt/keyrings` and name it in the stanza.
- **The same repository in two files.** apt warns `configured multiple times` and uses it once, but a later change to one of the two files does nothing. Keep each repository in one file.
- **A one-line source with two suites.** One line takes one suite: `deb URI resolute resolute-updates main` reads `resolute-updates` as a component. A deb822 stanza takes several.
- **Reading `Hash Sum mismatch` as an attack.** It usually means the mirror was mid-sync. Wait and run `apt update` again; if it lasts, try another mirror.
- **Taking `amd64` from a guide for granted.** Packages are built for one architecture each. `dpkg --print-architecture` says which this machine takes.
```

```quiz
id: pr-name
question: "What does the file name `nginx_1.28.3-2ubuntu1.11_arm64.deb` say?"
options:
  - text: "The package nginx, upstream version 1.28.3, Debian's second revision with eleven Ubuntu changes on top, built for 64-bit ARM processors"
    correct: true
  - "nginx version 1.28.3, built 2 times for Ubuntu 1.11"
  - "nginx for Ubuntu 11, release 1.28.3"
  - "nginx 1.28.3, compressed with arm64"
explanation: "`NAME_VERSION_ARCH.deb`. In `1.28.3-2ubuntu1.11`, `1.28.3` is the upstream version, `-2` the Debian revision, and `ubuntu1.11` the Ubuntu changes, here security fixes made after release."
```

```quiz
id: pr-members
question: "Which part of a `.deb` holds its `Depends` field?"
options:
  - text: "The `control` file in `control.tar.*`"
    correct: true
  - "`debian-binary`"
  - "`data.tar.*`, in `/usr/share/doc`"
  - "The `Release` file of the repository it came from"
explanation: "`debian-binary` is only the format's version, 2.0, and `data.tar` the files that get installed. The repository's `Packages` index repeats the control file, but the `Release` file lists only indexes."
```

```quiz
id: pr-suites
question: "A stock Ubuntu 26.04 names `resolute`, `resolute-updates` and `resolute-security`. Where do security fixes land?"
options:
  - text: "In `resolute-security`, and in `resolute-updates` too; `resolute` stays as it was on release day"
    correct: true
  - "In `resolute`, which is updated in place"
  - "Only in `resolute-security`, which must be named on its own line"
  - "In `resolute-backports`"
explanation: "The release suite is frozen. Fixes go to the pockets, and a security fix is copied into `-updates` as well, so a machine that names only `-updates` still gets it, later. `-backports` carries newer versions of a few programs."
```

```quiz
id: pr-signedby
question: "What does `Signed-By: /etc/apt/keyrings/vendor.gpg` in a stanza do?"
options:
  - text: "apt accepts that repository's `InRelease` only if a key in that file signed it, and that key counts for no other repository"
    correct: true
  - "apt signs the packages it downloads with that key"
  - "apt adds the key to the keyring every repository shares"
  - "apt downloads the key from the repository"
explanation: "Each stanza names the keys that may sign its index. A key named only there cannot vouch for an index that claims to be Ubuntu's, which is what one shared keyring allowed."
```

```quiz
id: pr-nopubkey
question: "`apt update` prints `NO_PUBKEY` for a repository and exits with status 0. What will `apt install` use for that repository?"
options:
  - text: "The indexes the last successful `apt update` fetched, if there were any"
    correct: true
  - "The new indexes, unchecked"
  - "Nothing: apt deletes the repository from the sources"
  - "Ubuntu's main archive in its place"
explanation: "apt refuses the index it could not check and keeps the previous index files, as its warning says. On a new machine there are none, and the repository's packages are simply not found."
```

```quiz
id: pr-chain
question: "Someone changes one byte of a `.deb` on a mirror, but nothing else. Where does apt notice?"
options:
  - text: "When it downloads the package: its SHA-256 no longer matches the one in the `Packages` index"
    correct: true
  - "At `apt update`, when it checks the `InRelease` signature"
  - "When dpkg unpacks it and a file's MD5 differs"
  - "Nowhere: packages are not signed one by one"
explanation: "Each link is checked against the one above it: the package against `Packages`, `Packages` against `Release`, and `Release` by its signature. The indexes are untouched, so `apt update` passes, and the download fails its hash check."
```

```task
id: pr-deb822
title: The local archive in a file of your own
goal: |
  In the lab machine, the one-line source below is in `/etc/apt/sources.list.d/local.list`, and it is the machine's only source. Replace it with `/etc/apt/sources.list.d/local.sources`, a deb822 file that gives apt the same repository and adds the security pocket, so that `apt update` reads `resolute` and `resolute-security`, both with `main` and `universe`, checked with the same key, and nothing else. Leave no `local.list` behind.

      deb [signed-by=/usr/share/keyrings/switchyard-archive-keyring.gpg] file:/srv/ubuntu resolute main universe
setup: |
  lab stop
  lab run 'rm -f /etc/apt/sources.list.d/* && echo "deb [signed-by=/usr/share/keyrings/switchyard-archive-keyring.gpg] file:/srv/ubuntu resolute main universe" > /etc/apt/sources.list.d/local.list'
hints:
  - '`lab` opens a shell in the machine, and `sudo tee` writes a file as root. Each line of the one-line form becomes a field: `Types`, `URIs`, `Suites`, `Components` and `Signed-By`.'
  - '`Suites:` takes several suites, separated by spaces, in one stanza.'
  - 'Check with `sudo apt update`: it should read the `InRelease` of both suites and print no `Warning` or `Error` line.'
checks:
  - name: the sources are local.sources alone
    run: |
      lab run 'ls /etc/apt/sources.list.d' | tr '\n' ' ' | sed 's/ $//'; echo
    expect: local.sources
  - name: apt reads resolute and resolute-security, main and universe, from /srv/ubuntu
    run: |
      lab run 'apt-get update -q --error-on=any > /tmp/update.log 2>&1 && echo updated || { echo "apt-get update failed:"; grep -E "^(W|E):" /tmp/update.log; }'
      lab run "apt-get indextargets --no-release-info --format '\$(URI)' 'Created-By: Packages'" | sed 's#/binary-[a-z0-9]*/Packages$##' | sort -u
    expect: |
      updated
      file:/srv/ubuntu/dists/resolute-security/main
      file:/srv/ubuntu/dists/resolute-security/universe
      file:/srv/ubuntu/dists/resolute/main
      file:/srv/ubuntu/dists/resolute/universe
  - name: the stanza names the archive's key
    run: |
      lab run 'grep -ihE "^signed-by:" /etc/apt/sources.list.d/local.sources' | awk '{ print $2 }' | sort -u
    expect: /usr/share/keyrings/switchyard-archive-keyring.gpg
solution: |
  lab run 'rm /etc/apt/sources.list.d/local.list'
  lab run "printf '%s\n' 'Types: deb' 'URIs: file:/srv/ubuntu' 'Suites: resolute resolute-security' 'Components: main universe' 'Signed-By: /usr/share/keyrings/switchyard-archive-keyring.gpg' > /etc/apt/sources.list.d/local.sources"
  lab run 'apt-get update'
```

```task
id: pr-unpack
title: What a package would install
goal: |
  Without installing it, write the list of the files the `cowsay` package in `/srv/ubuntu` would install to `~/lab/software-and-packages/packages-and-repositories/cowsay.files`: one path per line, each starting with `/`, as `/usr/games/cowsay`, files and links only, no folders, in any order. Then write the value of its `Depends` field, the text after `Depends: `, to `cowsay.depends` beside it.
setup: |
  mkdir -p /home/learner/lab/software-and-packages/packages-and-repositories
  cd /home/learner/lab/software-and-packages/packages-and-repositories
  rm -f cowsay.files cowsay.depends
hints:
  - '`find /srv/ubuntu/pool -name "cowsay*"` finds the package. `ar x` takes it apart in a folder of your own.'
  - '`tar -tvf data.tar.zst` shows each member''s type in its first letter: `d` is a folder, `-` a file and `l` a link. `tar -tf` alone gives the names, which start with `./`.'
  - '`tar -xOf control.tar.zst ./control` prints the control file, and `sed -n "s/^Depends: //p"` the field.'
checks:
  - name: cowsay.files lists every file and link, from /
    run: |
      cd /home/learner/lab/software-and-packages/packages-and-repositories
      t=$(mktemp -d)
      dpkg-deb --fsys-tarfile /srv/ubuntu/pool/universe/c/cowsay/cowsay_*_all.deb | tar -tvf - | awk '$1 !~ /^d/ { sub(/^[^.]*\./, ""); sub(/ -> .*/, ""); print }' | LC_ALL=C sort > $t/want
      [ -f cowsay.files ] && LC_ALL=C sort cowsay.files > $t/got
      if [ ! -f cowsay.files ]; then echo "no cowsay.files"; elif cmp -s $t/want $t/got; then echo "cowsay.files lists the $(wc -l < $t/want) files"; else echo "cowsay.files differs from the package's files:"; diff $t/want $t/got | head -n 5; fi
      rm -rf $t
    match: '^cowsay.files lists the [0-9]+ files$'
  - name: cowsay.depends is its Depends field
    run: |
      cd /home/learner/lab/software-and-packages/packages-and-repositories
      want=$(dpkg-deb -f /srv/ubuntu/pool/universe/c/cowsay/cowsay_*_all.deb Depends)
      if [ "$(cat cowsay.depends 2>/dev/null)" = "$want" ]; then echo "cowsay.depends is the field"; else echo "cowsay.depends says: $(cat cowsay.depends 2>/dev/null)"; fi
    expect: cowsay.depends is the field
solution: |
  cd ~/lab/software-and-packages/packages-and-repositories
  mkdir -p cowsay && cd cowsay
  ar x /srv/ubuntu/pool/universe/c/cowsay/cowsay_*_all.deb
  tar -tvf data.tar.zst | awk '$1 !~ /^d/ { print $6 }' | sed 's/^\.//' | sort > ../cowsay.files
  tar -xOf control.tar.zst ./control | sed -n 's/^Depends: //p' > ../cowsay.depends
  cd .. && head -n 3 cowsay.files && cat cowsay.depends
```
