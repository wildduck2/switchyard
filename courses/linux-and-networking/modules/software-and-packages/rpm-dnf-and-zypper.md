---
id: rpm-dnf-and-zypper
title: rpm, dnf and zypper
summary: "Work with the other family of packages. Read an rpm package with rpm, check its signature, take it apart with rpm2cpio, install, verify and remove it, then use dnf on Rocky Linux and zypper on openSUSE Leap, with their repository files, and match each command to the apt or dpkg one you know."
minutes: 55
objectives:
  - Query an rpm package file and the rpm database with `rpm -q` and its `-i`, `-l`, `-f`, `-a` and `-p` options, and read a package's name, version, release and architecture
  - Check a package's signature with `rpm -K`, import a signing key with `rpm --import`, and list and remove keys
  - Take a package apart with `rpm2cpio` and `cpio`, and install, upgrade, verify, restore and erase one with `rpm`
  - Install and remove packages with `dnf` (whose older name is `yum`), read its history, and read the repositories in `/etc/yum.repos.d` and the settings in `/etc/dnf/dnf.conf`
  - Install and remove packages with `zypper`, list and change its repositories, and map each job to its apt, dnf and zypper commands
sources:
  - title: "rpm(8)"
    url: https://manpages.debian.org/unstable/rpm/rpm.8.en.html
  - title: "rpmkeys(8)"
    url: https://manpages.debian.org/unstable/rpm/rpmkeys.8.en.html
  - title: "rpm2cpio(8)"
    url: https://manpages.debian.org/unstable/rpm2cpio/rpm2cpio.8.en.html
  - title: "cpio(1)"
    url: https://manpages.debian.org/unstable/cpio/cpio.1.en.html
  - title: "dnf(8)"
    url: https://manpages.debian.org/unstable/dnf/dnf.8.en.html
  - title: "DNF Configuration Reference"
    url: https://dnf.readthedocs.io/en/latest/conf_ref.html
  - title: "zypper(8)"
    url: https://manpages.opensuse.org/Tumbleweed/zypper/zypper.8.en.html
  - title: "LPIC-1 objective 102.5: Use RPM and YUM package management"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "Rocky Linux documentation: software management"
    url: https://docs.rockylinux.org/books/admin_guide/13-softwares/
    kind: docs
    note: "rpm and dnf on Rocky Linux, from queries to repositories and modules, with the same commands as Red Hat Enterprise Linux."
  - title: "RPM documentation"
    url: https://rpm.org/docs/
    kind: docs
    note: "The rpm project's own manuals: the package format, queries, signatures and keys, and how packages are built from spec files."
---

## Two families

Debian, Ubuntu and their relatives install `.deb` packages with dpkg and apt. Red Hat Enterprise Linux, its rebuilds such as Rocky Linux and AlmaLinux, Fedora, and SUSE's openSUSE and SLES install **`.rpm`** packages. **rpm** is that family's dpkg: it installs a package file and keeps a database of what is installed. **dnf** is its apt on Red Hat's side, fetching packages and what they need from repositories, and **zypper** is SUSE's.

The rpm program runs on Ubuntu too, so the first half of this lesson is in the lab machine, with a package Rocky Linux built, `tree`, in `/srv/downloads`:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ mkdir -p ~/lab/software-and-packages/rpm-dnf-and-zypper; cd ~/lab/software-and-packages/rpm-dnf-and-zypper

$ ls /srv/downloads
RPM-GPG-KEY-Rocky-10  hello-2.12.3.tar.gz  hello-2.12.3.tar.gz.sig  hello-signer.asc  tree-2.1.0-8.el10.aarch64.rpm
```

## An rpm package

A package's file name is **NAME-VERSION-RELEASE.ARCH.rpm**: `tree`, version `2.1.0` of the program, release `8.el10`, the eighth build of that version for Enterprise Linux 10, and `aarch64`, the 64-bit ARM machines this was captured on. On an Intel or AMD machine the file and every output below say `x86_64`, and the libraries it needs have other names. The file is not an archive `ar` reads, as a `.deb` is:

```console runnable
$ file /srv/downloads/tree-*.rpm
/srv/downloads/tree-2.1.0-8.el10.aarch64.rpm: RPM v3.0 bin AArch64
```

rpm keeps its database of installed packages in **`/var/lib/rpm`**. On Ubuntu nothing is in it: dpkg's packages are in `/var/lib/dpkg`, and rpm cannot read them. The first time root runs rpm, it creates the database; before that, rpm run by a user cannot open it, so ask as root first:

```console runnable
$ sudo rpm -qa

$ ls /var/lib/rpm
rpmdb.sqlite  rpmdb.sqlite-shm  rpmdb.sqlite-wal
```

**`-q`** queries and **`-a`** means all installed packages: none. The database is an SQLite file. A query of a package file, not an installed package, takes **`-p`**; **`-i`** prints its information:

```console runnable
$ rpm -qip /srv/downloads/tree-*.rpm
warning: /srv/downloads/tree-2.1.0-8.el10.aarch64.rpm: Header OpenPGP V4 RSA/SHA256 signature, key ID 5b106c736fedfc85: NOKEY
Name        : tree
Version     : 2.1.0
Release     : 8.el10
Architecture: aarch64
Install Date: (not installed)
Group       : Unspecified
Size        : 102134
License     : GPL-2.0-or-later AND LGPL-2.1-or-later
Signature   :
              RSA/SHA256, Thu May 22 13:25:39 2025, Key ID 5b106c736fedfc85
Source RPM  : tree-pkg-2.1.0-8.el10.src.rpm
Build Date  : Wed Jan  8 19:09:06 2025
Build Host  : pb-d330c161-485e-4826-9a81-04a2b39b2220-b-aarch64
Packager    : Rocky Linux Build System (Peridot) <releng@rockylinux.org>
Vendor      : Rocky Enterprise Software Foundation
URL         : https://mama.indstate.edu/users/ice/tree/
Summary     : File system tree viewer
Description :
The tree utility recursively displays the contents of directories in a
tree-like format.  Tree is basically a UNIX port of the DOS tree
utility.
```

`Size` is what it takes installed, in bytes. `Source RPM` is the source package it was built from, as `Source` is in a `.deb`'s control file. `Signature` says Rocky signed it with the key whose ID is `5b106c736fedfc85`, and the warning says rpm has no such key: `NOKEY`.

## Signatures and keys

**`rpm -K`** checks a package file, and **`-v`** says what it checked:

```console runnable
$ rpm -K /srv/downloads/tree-*.rpm
/srv/downloads/tree-2.1.0-8.el10.aarch64.rpm: digests SIGNATURES NOT OK

$ rpm -Kv /srv/downloads/tree-*.rpm
/srv/downloads/tree-2.1.0-8.el10.aarch64.rpm:
    Header OpenPGP V4 RSA/SHA256 signature, key ID 5b106c736fedfc85: NOKEY
    Header SHA256 digest: OK
    Payload SHA256 digest: OK
```

The **digests** are checksums of the package's header, its information, and of its payload, the files: both match, so the file is whole. The **signature** cannot be checked without the key, and rpm writes in capitals what failed. Rocky publishes its key, the file `RPM-GPG-KEY-Rocky-10` here, and every Rocky system has it in `/etc/pki/rpm-gpg`. **`rpm --import`** adds it to rpm's keys, as root:

```console runnable
$ head -n 1 /srv/downloads/RPM-GPG-KEY-Rocky-10
-----BEGIN PGP PUBLIC KEY BLOCK-----

$ sudo rpm --import /srv/downloads/RPM-GPG-KEY-Rocky-10

$ rpm -qa 'gpg-pubkey*'
gpg-pubkey-fc226859c0860bf0ddb95b085b106c736fedfc85-682ae1a9

$ rpmkeys --list
fc226859c0860bf0ddb95b085b106c736fedfc85 Release Engineering (Rocky Linux 10) <releng@rockylinux.org> public key

$ rpm -Kv /srv/downloads/tree-*.rpm
/srv/downloads/tree-2.1.0-8.el10.aarch64.rpm:
    Header OpenPGP V4 RSA/SHA256 signature, key fingerprint: fc226859c0860bf0ddb95b085b106c736fedfc85: OK
    Header SHA256 digest: OK
    Payload SHA256 digest: OK
```

rpm keeps each key as a package of its own, **`gpg-pubkey`**, named after the key's fingerprint and the date it was made, so `rpm -qa` lists keys too. **`rpmkeys --list`** lists them by fingerprint, whose last sixteen digits are the key ID the package named. Now the signature is `OK`. Change one byte of a copy, and the digests fail too:

```console runnable
$ cp /srv/downloads/tree-*.rpm changed.rpm

$ printf x >> changed.rpm

$ rpm -K changed.rpm
changed.rpm: DIGESTS SIGNATURES NOT OK
```

**`rpmkeys --delete FINGERPRINT`** removes a key. `rpm -e gpg-pubkey-…`, which older guides give, still works on this rpm, which says it is deprecated and names `rpmkeys --delete`.

## What a package holds

With the key in place the warning is gone. **`-l`** lists a package's files, **`--requires`** what it needs, **`--provides`** what it gives, and **`--changelog`** its history:

```console runnable
$ rpm -qlp /srv/downloads/tree-*.rpm
/usr/bin/tree
/usr/lib/.build-id
/usr/lib/.build-id/39
/usr/lib/.build-id/39/39404eb82ce1b3bc0ece6e5a3eb0e19903e81a
/usr/share/doc/tree
/usr/share/doc/tree/README
/usr/share/licenses/tree
/usr/share/licenses/tree/LICENSE
/usr/share/man/man1/tree.1.gz

$ rpm -qp --requires /srv/downloads/tree-*.rpm
ld-linux-aarch64.so.1()(64bit)
ld-linux-aarch64.so.1(GLIBC_2.17)(64bit)
libc.so.6()(64bit)
libc.so.6(GLIBC_2.17)(64bit)
libc.so.6(GLIBC_2.33)(64bit)
libc.so.6(GLIBC_2.34)(64bit)
libc.so.6(GLIBC_2.38)(64bit)
libc.so.6(GLIBC_ABI_DT_RELR)(64bit)
rpmlib(CompressedFileNames) <= 3.0.4-1
rpmlib(FileDigests) <= 4.6.0-1
rpmlib(PayloadFilesHavePrefix) <= 4.0-1
rpmlib(PayloadIsZstd) <= 5.4.18-1
rtld(GNU_HASH)

$ rpm -qp --provides /srv/downloads/tree-*.rpm
tree = 2.1.0-8.el10
tree(aarch-64) = 2.1.0-8.el10

$ rpm -qp --changelog /srv/downloads/tree-*.rpm | head -n 7
* Mon Nov 04 2024 Vincent Mihalkovic <vmihalko@redhat.com> - 2.1.0-8
- fix programming mistakes detected by static analysis
  Resolves: RHEL-36490

* Tue Oct 29 2024 Troy Dawson <tdawson@redhat.com> - 2.1.0-7
- Bump release for October 2024 mass rebuild:
  Resolves: RHEL-64018
```

The `.build-id` link names the program by an ID the compiler put in it, so debuggers find its debug symbols. Unlike a `.deb`'s `Depends`, which names packages, `Requires` names **capabilities**: the C library at certain versions, and `rpmlib(…)` features rpm itself must have. Each package's `Provides` says what it gives, and its files' libraries count too; rpm matches the two. **`--scripts`** prints the scripts a package runs as it installs and removes, as `preinst` and `postinst` do in a `.deb`; tree has none. **`--qf`** prints any of the header's fields, as `dpkg-query -f` does:

```console runnable
$ rpm -qp --qf '%{NAME} %{VERSION} %{RELEASE} %{ARCH}\n' /srv/downloads/tree-*.rpm
tree 2.1.0 8.el10 aarch64
```

## Take it apart

After its header, a package's payload is a **cpio** archive, compressed. **`rpm2cpio`** writes that archive to its output, and `cpio` reads it: **`-t`** lists it, **`-i`** extracts, **`-d`** makes the folders and **`-m`** keeps each file's time:

```console runnable
$ rpm2cpio /srv/downloads/tree-*.rpm | cpio -t
./usr/bin/tree
./usr/lib/.build-id
./usr/lib/.build-id/39
./usr/lib/.build-id/39/39404eb82ce1b3bc0ece6e5a3eb0e19903e81a
./usr/share/doc/tree
./usr/share/doc/tree/README
./usr/share/licenses/tree
./usr/share/licenses/tree/LICENSE
./usr/share/man/man1/tree.1.gz
203 blocks

$ mkdir tree; cd tree

$ rpm2cpio /srv/downloads/tree-*.rpm | cpio -idm
203 blocks

$ find . -type f | sort
./usr/bin/tree
./usr/share/doc/tree/README
./usr/share/licenses/tree/LICENSE
./usr/share/man/man1/tree.1.gz

$ ./usr/bin/tree --version
tree v2.1.0 © 1996 - 2022 by Steve Baker, Thomas Moore, Francesc Rocher, Florian Sesser, Kyosuke Tokoro

$ cd ..
```

`203 blocks` is cpio's count of the 512-byte blocks it read. The program runs: it needs only the C library, which Ubuntu has. Names after cpio's options are patterns, matched against the names as the archive has them, from `./`; only the files that match come out:

```console runnable
$ mkdir doc; cd doc

$ rpm2cpio /srv/downloads/tree-*.rpm | cpio -idm './usr/share/doc/*'
203 blocks

$ find . -type f
./usr/share/doc/tree/README

$ cd ..
```

## Install it with rpm

**`rpm -i`** installs a package file, **`-v`** says what it does and **`-h`** draws progress bars:

```console runnable
$ sudo rpm -ivh /srv/downloads/tree-*.rpm
error: Failed dependencies:
	ld-linux-aarch64.so.1()(64bit) is needed by tree-2.1.0-8.el10.aarch64
	ld-linux-aarch64.so.1(GLIBC_2.17)(64bit) is needed by tree-2.1.0-8.el10.aarch64
	libc.so.6()(64bit) is needed by tree-2.1.0-8.el10.aarch64
	libc.so.6(GLIBC_2.17)(64bit) is needed by tree-2.1.0-8.el10.aarch64
	libc.so.6(GLIBC_2.33)(64bit) is needed by tree-2.1.0-8.el10.aarch64
	libc.so.6(GLIBC_2.34)(64bit) is needed by tree-2.1.0-8.el10.aarch64
	libc.so.6(GLIBC_2.38)(64bit) is needed by tree-2.1.0-8.el10.aarch64
	libc.so.6(GLIBC_ABI_DT_RELR)(64bit) is needed by tree-2.1.0-8.el10.aarch64
	rtld(GNU_HASH) is needed by tree-2.1.0-8.el10.aarch64
```

rpm checks each capability against its database, which is empty here: it does not know that dpkg installed the C library. **`--nodeps`** skips the check. On Ubuntu that is the only way to install an rpm package, and safe for tree, whose library is there; on a system of the rpm family a missing dependency is real, and dnf or zypper fetch it.

```console runnable
$ sudo rpm -ivh --nodeps /srv/downloads/tree-*.rpm
Verifying...                          ################################# [100%]
Preparing...                          ################################# [100%]
Updating / installing...
   1:tree-2.1.0-8.el10                ################################# [100%]

$ rpm -q tree
tree-2.1.0-8.el10.aarch64

$ rpm -qf /usr/bin/tree
tree-2.1.0-8.el10.aarch64

$ rpm -qf /usr/bin/ls
file /usr/bin/ls is not owned by any package

$ dpkg -S /usr/bin/ls
coreutils-from-gnu: /usr/bin/ls

$ tree /srv/downloads
/srv/downloads
├── RPM-GPG-KEY-Rocky-10
├── hello-2.12.3.tar.gz
├── hello-2.12.3.tar.gz.sig
├── hello-signer.asc
└── tree-2.1.0-8.el10.aarch64.rpm

1 directory, 5 files
```

Each bar is a step: **`Verifying...`** checks the package's digests and signature, with the key imported above, **`Preparing...`** checks the transaction, the set of packages to change, against the database, and **`Updating / installing...`** writes the files, numbering each package, `1:` here. tree from the package runs, and lists the downloads folder. **`-qf FILE`** names the package that owns a file, as `dpkg -S` does, and each tool knows only its own packages. **`-U`** upgrades: it installs the package, or replaces an older version of it. **`-F`** freshens: it upgrades only a package that is installed. **`-e`** erases.

### Verify and repair

**`rpm -V`** checks an installed package's files against its database, as `dpkg --verify` does, and checks its dependencies too, which fail here; `--nodeps` leaves them out:

```console runnable
$ rpm -V tree | head -n 2
Unsatisfied dependencies for tree-2.1.0-8.el10.aarch64:
	ld-linux-aarch64.so.1()(64bit) is needed by (installed) tree-2.1.0-8.el10.aarch64

$ rpm -V --nodeps tree
```

No output means every file matches. Change the program's mode, setting the setuid bit, which makes a program run as its owner, root:

```console runnable
$ sudo chmod 4755 /usr/bin/tree

$ rpm -V --nodeps tree
.M.......    /usr/bin/tree
```

Each place is a test, a dot when it passes, and dpkg copied the letters from rpm: **`S`** size, **`M`** mode, **`5`** the digest, **`D`** device, **`L`** link, **`U`** user, **`G`** group, **`T`** time and **`P`** capabilities. **`rpm --restore`** puts back each file's mode, owner, group and time from the database:

```console runnable
$ sudo rpm --restore tree

$ rpm -V --nodeps tree
```

**`--setperms`** puts back only the modes, and **`--setugids`** only the owners and groups; the second clears a setuid bit too, as every change of owner does: Linux drops the bit, so that a program given to a new owner does not start running as that owner unasked. `--restore` cannot put back what is in a file. Change the program, and install the package again over itself with **`--replacepkgs`**:

```console runnable
$ printf x | sudo tee -a /usr/bin/tree > /dev/null

$ rpm -V --nodeps tree
S.5....T.    /usr/bin/tree

$ sudo rpm -Uvh --replacepkgs --nodeps /srv/downloads/tree-*.rpm
Verifying...                          ################################# [100%]
Preparing...                          ################################# [100%]
Updating / installing...
   1:tree-2.1.0-8.el10                ################################# [ 50%]
Cleaning up / removing...
   2:tree-2.1.0-8.el10                ################################# [100%]

$ rpm -V --nodeps tree
```

An upgrade installs the new package first, `1:`, and then takes the old one out of the database, `2:` under `Cleaning up / removing...`; here both are the same version, and only the files of the old one that the new one does not have would go. `rpm -V` finds nothing changed now. Erase tree, and leave the lab:

```console runnable
$ sudo rpm -e tree

$ rpm -q tree
package tree is not installed

$ exit
logout
```

## dnf, on Rocky Linux

The rest of the lesson is on two systems of the rpm family, each a container in the node; *Docker* explains containers. **`--network none`** gives a container no network, so nothing here downloads from the internet, and every output is the same on every machine. The first `docker run` of an image pulls it, and prints its progress first; then **`-d`** leaves the container running in the background and prints its ID:

```console runnable
$ docker run -d --network none --name rocky rockylinux/rockylinux:10.2 sleep infinity
a54197f5626de569fc530fef91b847981a7392c73f63bc8fe2e7e227f67fdab0

$ docker exec rocky head -n 2 /etc/os-release
NAME="Rocky Linux"
VERSION="10.2 (Red Quartz)"

$ docker exec rocky rpm -qa | wc -l
138

$ docker exec rocky rpm -qf /usr/bin/bash
bash-5.2.26-6.el10.aarch64

$ docker exec rocky rpm -qa 'gpg-pubkey*'
gpg-pubkey-6fedfc85-682ae1a9
```

Here rpm's database has every package, 138 in this small image. Rocky's key is installed already, under a shorter name: this is rpm 4.19, which names keys by the last eight digits of the ID. **dnf** is the program that installs from repositories, and replaced the older **`yum`**. Both names are links to the same program, `dnf-3`, so the guides that say `yum install` still work:

```console runnable
$ docker exec rocky ls -l /usr/bin/dnf /usr/bin/yum
lrwxrwxrwx 1 root root 5 May 19 00:00 /usr/bin/dnf -> dnf-3
lrwxrwxrwx 1 root root 5 May 19 00:00 /usr/bin/yum -> dnf-3

$ docker exec rocky dnf --version | head -n 1
4.20.0
```

### Repositories

dnf reads its repositories from the files in **`/etc/yum.repos.d`**, each a list of sections:

```console runnable
$ docker exec rocky ls /etc/yum.repos.d
rocky-addons.repo
rocky-devel.repo
rocky-extras.repo
rocky-security.repo
rocky.repo

$ docker exec rocky sed -n '/^\[baseos\]/,/^gpgkey/p' /etc/yum.repos.d/rocky.repo
[baseos]
name=Rocky Linux $releasever - BaseOS
mirrorlist=https://mirrors.rockylinux.org/mirrorlist?arch=$basearch&repo=BaseOS-$releasever$rltype
#baseurl=http://dl.rockylinux.org/$contentdir/$releasever/BaseOS/$basearch/os/
gpgcheck=1
enabled=1
countme=1
metadata_expire=6h
gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-Rocky-10
```

- **`[baseos]`** is the repository's ID, which commands name, and **`name`** what dnf prints.
- **`mirrorlist`** is a URL that answers with a list of mirrors, of which dnf picks one; **`baseurl`** names the repository's own URL instead. **`$releasever`** is the release, `10`, and **`$basearch`** the architecture.
- **`gpgcheck=1`** makes dnf check every package's signature, with the key in **`gpgkey`**, which dnf imports the first time it needs it.
- **`enabled=1`** makes it a repository dnf uses; **`metadata_expire`** is how long dnf trusts its copy of the repository's lists before it downloads them again.

dnf's own settings are in **`/etc/dnf/dnf.conf`**, under `[main]`:

```console runnable
$ docker exec rocky cat /etc/dnf/dnf.conf
[main]
gpgcheck=1
installonly_limit=3
clean_requirements_on_remove=True
best=True
skip_if_unavailable=False
tsflags=nodocs
```

`installonly_limit=3` keeps three kernels, which are installed beside each other, never upgraded. `clean_requirements_on_remove` removes the packages a removed one pulled in, as `apt autoremove` would. `best` takes the newest version or fails, and `skip_if_unavailable=False` stops when a repository cannot be read. `tsflags=nodocs`, which this container image sets, installs no documentation. **`/etc/yum.conf`**, the file older guides name, is here too, as a link to `dnf/dnf.conf`, so yum's guides edit the same settings. **`dnf repolist`** lists the enabled repositories, and **`--enablerepo=ID`** turns one on for one command:

```console runnable
$ docker exec rocky dnf repolist
repo id                         repo name
appstream                       Rocky Linux 10 - AppStream
baseos                          Rocky Linux 10 - BaseOS
extras                          Rocky Linux 10 - Extras

$ docker exec rocky dnf repolist --enablerepo=crb
repo id                         repo name
appstream                       Rocky Linux 10 - AppStream
baseos                          Rocky Linux 10 - BaseOS
crb                             Rocky Linux 10 - CRB
extras                          Rocky Linux 10 - Extras
```

`--all` lists the disabled ones too. To change one for good, edit its `enabled=` line; `dnf config-manager --set-enabled ID` does it, from the `dnf-plugins-core` package, which this image does not have.

### Install and remove

**`dnf install`** installs from the repositories, with what the package needs:

```console runnable
$ docker exec rocky dnf install -y tree
Rocky Linux 10 - BaseOS                         0.0  B/s |   0  B     00:00
Errors during downloading metadata for repository 'baseos':
  - Curl error (6): Could not resolve hostname for https://mirrors.rockylinux.org/mirrorlist?arch=aarch64&repo=BaseOS-10 [Could not resolve host: mirrors.rockylinux.org]
Error: Failed to download metadata for repo 'baseos': Cannot prepare internal mirrorlist: Curl error (6): Could not resolve hostname for https://mirrors.rockylinux.org/mirrorlist?arch=aarch64&repo=BaseOS-10 [Could not resolve host: mirrors.rockylinux.org]
```

dnf first downloads each enabled repository's lists, its metadata, and with no network it stops there. Online it would fetch them, 60 MB for BaseOS when this was written, then resolve, download and install. A package file installs with the same command, but dnf still reads every enabled repository first, so turn them off with **`--disablerepo='*'`**:

```console runnable
$ docker cp /srv/downloads/tree-*.rpm rocky:/tmp/tree.rpm
Successfully copied 56.3kB (transferred 57.9kB) to rocky:/tmp/tree.rpm

$ docker exec rocky rpm -K /tmp/tree.rpm
/tmp/tree.rpm: digests signatures OK

$ docker exec rocky dnf install -y --disablerepo='*' /tmp/tree.rpm
Dependencies resolved.
================================================================================
 Package      Architecture    Version                Repository            Size
================================================================================
Installing:
 tree         aarch64         2.1.0-8.el10           @commandline          55 k

Transaction Summary
================================================================================
Install  1 Package

Total size: 55 k
Installed size: 100 k
Downloading Packages:
Running transaction check
Transaction check succeeded.
Running transaction test
Transaction test succeeded.
Running transaction
  Preparing        :                                                        1/1
  Installing       : tree-2.1.0-8.el10.aarch64                              1/1
  Running scriptlet: tree-2.1.0-8.el10.aarch64                              1/1

Installed:
  tree-2.1.0-8.el10.aarch64

Complete!
```

**`docker cp`** copies a file from the node into the container, and says how much it copied. dnf prints its plan, what it installs and from which repository, `@commandline` for a file, then runs the **transaction**: a check that the plan fits, a test, then the change. `-y` answers its question yes. The package's dependencies were all installed, and rpm's database knows it:

```console runnable
$ docker exec rocky dnf list --installed tree
Installed Packages
tree.aarch64                     2.1.0-8.el10                      @@commandline

$ docker exec rocky rpm -V tree

$ docker exec rocky dnf history
ID     | Command line             | Date and time    | Action(s)      | Altered
-------------------------------------------------------------------------------
     2 | install -y --disablerepo | 2026-10-29 13:37 | Install        |    1  <
     1 | --config /builddir/resul | 2026-05-26 00:10 | Install        |  137 >E
```

`dnf list --installed` puts an `@` before the repository a package came from. **`dnf history`** lists every transaction, with the command that made it, and how many packages it changed. Transaction 1 built this image; a `>` after it says rpm's database was changed outside dnf after it, here by the key's import: it installed 137 packages, and `rpm -qa` counted 138 with the key. A `<` after transaction 2 says the same from its side, and `E` that it printed errors or warnings. `dnf history info ID` shows one. `dnf history undo ID` reverses one, and reads the repositories to do it, so it fails here. Remove the package:

```console runnable
$ docker exec rocky dnf remove -y tree
Dependencies resolved.
================================================================================
 Package      Architecture    Version               Repository             Size
================================================================================
Removing:
 tree         aarch64         2.1.0-8.el10          @@commandline         100 k

Transaction Summary
================================================================================
Remove  1 Package

Freed space: 100 k
Running transaction check
Transaction check succeeded.
Running transaction test
Transaction test succeeded.
Running transaction
  Preparing        :                                                        1/1
  Erasing          : tree-2.1.0-8.el10.aarch64                              1/1

Removed:
  tree-2.1.0-8.el10.aarch64

Complete!

$ docker exec rocky rpm -q tree
package tree is not installed
```

On a machine with a network, **`dnf upgrade`** installs every update, **`dnf check-update`** lists them, **`dnf search WORD`** and **`dnf info PACKAGE`** search and show the repositories' packages, and **`dnf provides FILE`** names the package that has a file, installed or not.

## zypper, on openSUSE Leap

openSUSE and SLES use rpm too, with **zypper** in dnf's place. Start Leap the same way:

```console runnable
$ docker run -d --network none --name leap opensuse/leap:16.0 sleep infinity
1b7e951533f7d3bdbc893d7c15a3d70502c4fb1d3dcf77af2e29e795ef79d9f1

$ docker exec leap head -n 2 /etc/os-release
NAME="openSUSE Leap"
VERSION="16.0"

$ docker exec leap zypper lr
Refreshing service 'openSUSE'.
Repository priorities are without effect. All enabled repositories share the same priority.

# | Alias                       | Name                      | Enabled | GPG Check | Refresh
--+-----------------------------+---------------------------+---------+-----------+--------
1 | openSUSE:repo-non-oss       | repo-non-oss (16.0)       | No      | ----      | ----
2 | openSUSE:repo-non-oss-debug | repo-non-oss-debug (16.0) | No      | ----      | ----
3 | openSUSE:repo-openh264      | repo-openh264 (16.0)      | Yes     | ( p) Yes  | Yes
4 | openSUSE:repo-oss           | repo-oss (16.0)           | Yes     | ( p) Yes  | Yes
5 | openSUSE:repo-oss-debug     | repo-oss-debug (16.0)     | No      | ----      | ----
6 | openSUSE:repo-oss-source    | repo-oss-source (16.0)    | No      | ----      | ----

$ docker exec leap ls /etc/zypp/repos.d
openSUSE:repo-non-oss-debug.repo
openSUSE:repo-non-oss.repo
openSUSE:repo-openh264.repo
openSUSE:repo-oss-debug.repo
openSUSE:repo-oss-source.repo
openSUSE:repo-oss.repo
```

**`zypper lr`** lists the repositories, from the files in **`/etc/zypp/repos.d`**, in the same format as `/etc/yum.repos.d`. Here a **service**, `openSUSE`, made them: a list of repositories zypper keeps up to date, which is what `Refreshing service` means. With no network, zypper would try each enabled repository and print an error for each, so turn them all off with **`zypper mr -da`**, `modifyrepo --disable --all`:

```console runnable
$ docker exec leap zypper mr -da
Nothing to change for repository 'openSUSE:repo-non-oss'.
Nothing to change for repository 'openSUSE:repo-non-oss-debug'.
Repository 'openSUSE:repo-openh264' has been successfully disabled.
Repository 'openSUSE:repo-oss' has been successfully disabled.
Nothing to change for repository 'openSUSE:repo-oss-debug'.
Nothing to change for repository 'openSUSE:repo-oss-source'.
```

zypper installs a package file with `install`, and checks its signature:

```console runnable
$ docker cp /srv/downloads/tree-*.rpm leap:/tmp/tree.rpm
Successfully copied 56.3kB (transferred 57.9kB) to leap:/tmp/tree.rpm

$ docker exec leap zypper -n install /tmp/tree.rpm
'/tmp/tree.rpm' looks like an RPM file. Will try to use it.
Refreshing service 'openSUSE'.
Loading repository data...
Reading installed packages...
Resolving package dependencies...

The following NEW package is going to be installed:
  tree

1 new package to install.

Package download size:    55.0 KiB

Package install size change:
              |      99.7 KiB  required by packages that will be installed
    99.7 KiB  |  -      0 B    released by packages that will be removed

Backend:  classic_rpmtrans
Continue? [y/n/v/...? shows all options] (y): y
Retrieving: tree-2.1.0-8.el10.aarch64 (Plain RPM files cache) (1/1),  55.0 KiB
tree.rpm:
    Header V4 RSA/SHA256 Signature, key ID 5b106c736fedfc85: NOKEY

warning: /var/tmp/zypp.tmp/zypp.T49Ehd/zypper/_tmpRPMcache_/%CLI%/tree.rpm: Header V4 RSA/SHA256 Signature, key ID 6fedfc85: NOKEY
Repository Plain RPM files cache does not define 'gpgkey=' URLs.
Abort, retry, ignore? [a/r/i] (a): a
tree-2.1.0-8.el10.aarch64 (Plain RPM files cache): Signature verification failed [4-Signatures public key is not available]
Problem occurred during or after installation or removal of packages:
Installation has been aborted as directed.
Please see the above error message for a hint.
```

**`-n`**, `--non-interactive`, answers each question with its default, which zypper prints after it: `y` to install, then `a`, abort, when the signature fails. Leap's rpm has no key of Rocky's; import it, and install again:

```console runnable
$ docker cp /srv/downloads/RPM-GPG-KEY-Rocky-10 leap:/tmp/
Successfully copied 1.69kB (transferred 3.58kB) to leap:/tmp/

$ docker exec leap rpm --import /tmp/RPM-GPG-KEY-Rocky-10

$ docker exec leap zypper -n install /tmp/tree.rpm
'/tmp/tree.rpm' looks like an RPM file. Will try to use it.
Refreshing service 'openSUSE'.
Loading repository data...
Reading installed packages...
Resolving package dependencies...

The following NEW package is going to be installed:
  tree

1 new package to install.

Package download size:    55.0 KiB

Package install size change:
              |      99.7 KiB  required by packages that will be installed
    99.7 KiB  |  -      0 B    released by packages that will be removed

Backend:  classic_rpmtrans
Continue? [y/n/v/...? shows all options] (y): y
Retrieving: tree-2.1.0-8.el10.aarch64 (Plain RPM files cache) (1/1),  55.0 KiB

Checking for file conflicts: [..done]
(1/1) Installing: tree-2.1.0-8.el10.aarch64 [..done]
Running post-transaction scripts [...done]

$ docker exec leap zypper se -i tree
Loading repository data...
Reading installed packages...

S  | Name | Summary                 | Type
---+------+-------------------------+--------
i+ | tree | File system tree viewer | package

$ docker exec leap zypper -n remove tree
Reading installed packages...
Resolving package dependencies...

The following package is going to be REMOVED:
  tree

1 package to remove.

Package install size change:
              |         0 B    required by packages that will be installed
   -99.7 KiB  |  -   99.7 KiB  released by packages that will be removed

Backend:  classic_rpmtrans
Continue? [y/n/v/...? shows all options] (y): y
(1/1) Removing: tree-2.1.0-8.el10.aarch64 [..done]
Running post-transaction scripts [...done]


$ docker exec leap tail -n 4 /var/log/zypp/history
2026-10-29 13:37:49|command|root@1b7e951533f7|'zypper' '-n' 'install' '/tmp/tree.rpm'|
2026-10-29 13:37:49|install|tree|2.1.0-8.el10|aarch64|root@1b7e951533f7|_tmpRPMcache_||
2026-10-29 13:37:50|command|root@1b7e951533f7|'zypper' '-n' 'remove' 'tree'|
2026-10-29 13:37:50|remove |tree|2.1.0-8.el10|aarch64|root@1b7e951533f7|

$ docker rm -f rocky leap
rocky
leap
```

**`zypper se -i`**, `search --installed-only`, searches what is installed; `i+` means installed and asked for. **`/var/log/zypp/history`** records each command and each package it installed or removed, as `/var/log/apt/history.log` does. `zypper refresh` downloads the repositories' lists, `zypper update` installs updates, `zypper info` shows a package, and `zypper mr -e ALIAS` turns a repository on again, by its alias, the first column `zypper lr` prints.

## The same jobs, three tools

| Job | Debian, Ubuntu | Red Hat family | SUSE |
|---|---|---|---|
| Install from the repositories | `apt install P` | `dnf install P` | `zypper install P` (`in`) |
| Install a package file | `apt install ./F.deb`, `dpkg -i F.deb` | `dnf install ./F.rpm`, `rpm -i F.rpm` | `zypper install F.rpm`, `rpm -i F.rpm` |
| Remove | `apt remove P` | `dnf remove P` | `zypper remove P` (`rm`) |
| Download the lists | `apt update` | `dnf makecache`, or when `metadata_expire` passes | `zypper refresh` (`ref`) |
| Install updates | `apt upgrade` | `dnf upgrade` | `zypper update` (`up`) |
| Search | `apt search W` | `dnf search W` | `zypper search W` (`se`) |
| Show a package | `apt show P` | `dnf info P` | `zypper info P` (`if`) |
| List installed packages | `dpkg -l` | `rpm -qa` | `rpm -qa`, `zypper se -i` |
| Which package has this file | `dpkg -S F` | `rpm -qf F` | `rpm -qf F` |
| A package's files | `dpkg -L P` | `rpm -ql P` | `rpm -ql P` |
| Check installed files | `dpkg --verify P` | `rpm -V P` | `rpm -V P` |
| Take a package apart | `dpkg-deb -x F.deb DIR` | `rpm2cpio F.rpm \| cpio -idm` | `rpm2cpio F.rpm \| cpio -idm` |
| Repositories | `/etc/apt/sources.list.d` | `/etc/yum.repos.d` | `/etc/zypp/repos.d`, `zypper lr` |
| What was done | `/var/log/apt/history.log` | `dnf history` | `/var/log/zypp/history` |

```mistakes
- **`--nodeps` on a system of the rpm family.** It installs a package without what it needs, and the program fails later. Install with dnf or zypper, which fetch the dependencies; `--nodeps` is for a database that does not know them, as on Ubuntu.
- **Reading `SIGNATURES NOT OK` as a damaged file.** Lower-case `digests` means the file is whole, and `rpm -Kv` says `NOKEY` when rpm only lacks the key. `DIGESTS` in capitals means the file changed.
- **`rpm -i` to upgrade.** `-i` installs; **`-U`** installs or upgrades, and **`-F`** upgrades only what is installed. Over the same version, `-U` says the package is already installed, unless `--replacepkgs` is given.
- **Expecting dnf to install a package file without its repositories.** dnf reads every enabled repository first, and stops if one cannot be read. `--disablerepo='*'` leaves them out.
- **`rpm --restore` for a changed file.** It puts back modes, owners and times. What is in a file comes back only with the package, `rpm -U --replacepkgs` or `dnf reinstall`.
- **Naming a zypper repository by its name.** `zypper mr -e repo-oss` says `Repository repo-oss not found`: commands take the alias, `openSUSE:repo-oss`, or the number `zypper lr` prints.
```

```quiz
id: rz-name
question: "In `tree-2.1.0-8.el10.aarch64.rpm`, what is `8.el10`?"
options:
  - text: "The release: the eighth build of version 2.1.0, made for Enterprise Linux 10"
    correct: true
  - "The version of tree's source"
  - "The version of rpm that built it"
  - "The architecture it runs on"
explanation: "A package file is NAME-VERSION-RELEASE.ARCH.rpm. The version is the program's own, and the release counts the packager's builds of it, here with the distribution it was built for."
```

```quiz
id: rz-file
question: "Which command lists the files a package file would install, without installing it?"
options:
  - text: "`rpm -qlp FILE.rpm`"
    correct: true
  - "`rpm -ql FILE.rpm`"
  - "`rpm -qf FILE.rpm`"
  - "`rpm -K FILE.rpm`"
explanation: "`-q` queries, `-l` lists files, and `-p` makes the argument a package file. Without `-p`, rpm looks for an installed package by that name."
```

```quiz
id: rz-nokey
question: "`rpm -K` prints `digests SIGNATURES NOT OK`, and `rpm -Kv` says `NOKEY`. What is wrong?"
options:
  - text: "rpm does not have the key that signed the package; the file itself is whole"
    correct: true
  - "The package was changed after it was signed"
  - "The package was never signed"
  - "rpm's database is damaged"
explanation: "The digests passed, in lower case. The signature could not be checked, since rpm has no such key; `rpm --import` adds the vendor's key."
```

```quiz
id: rz-letters
question: "`rpm -V` prints `.M.......    /usr/bin/tree`. What changed, and what puts it back?"
options:
  - text: "The file's mode; `rpm --restore`"
    correct: true
  - "What is in the file; `rpm --restore`"
  - "The file's time; `touch`"
  - "Nothing: `M` means the file matches"
explanation: "Each place is a test, a dot when it passes; `M` is the mode. `rpm --restore` sets modes, owners, groups and times back from the database, but not what is in a file."
```

```quiz
id: rz-repo
question: "A section of `/etc/yum.repos.d/rocky.repo` says `enabled=0`. What does dnf do with that repository?"
options:
  - text: "It leaves it out, unless a command names it with `--enablerepo=ID`"
    correct: true
  - "It reads it but installs nothing from it"
  - "It reads it without checking signatures"
  - "It deletes it at the next `dnf makecache`"
explanation: "`dnf repolist` lists the enabled ones. `--enablerepo` turns one on for a single command, and `enabled=1` for good."
```

```quiz
id: rz-zypper
question: "On openSUSE, which zypper command does the job of `apt update`?"
options:
  - text: "`zypper refresh`"
    correct: true
  - "`zypper update`"
  - "`zypper lr`"
  - "`zypper mr -da`"
explanation: "`zypper refresh` downloads the repositories' lists. `zypper update` installs updates, as `apt upgrade` does."
```

```task
id: rz-key
title: Trust Rocky's key
goal: |
  In the lab machine, make rpm trust the key Rocky Linux signs its packages with, `/srv/downloads/RPM-GPG-KEY-Rocky-10`, and no other key, so that `rpm -K` passes the tree package in `/srv/downloads`.
setup: |
  lab stop
hints:
  - '`rpm -Kv /srv/downloads/tree-*.rpm` names the key the package was signed with, and says `NOKEY` while rpm lacks it.'
  - '`sudo rpm --import FILE` adds a key. `rpm -qa "gpg-pubkey*"` lists the keys rpm has.'
  - '`rpmkeys --delete FINGERPRINT` removes a key imported by mistake; `rpmkeys --list` prints each fingerprint.'
checks:
  - name: rpm -K passes the tree package
    run: |
      lab run 'rpm -K /srv/downloads/tree-*.rpm' | sed 's/^.*: //'
    expect: digests signatures OK
  - name: Rocky's key is the only one
    run: |
      lab run "rpm -qa 'gpg-pubkey*'"
    expect: gpg-pubkey-fc226859c0860bf0ddb95b085b106c736fedfc85-682ae1a9
solution: |
  lab run 'rpm -Kv /srv/downloads/tree-*.rpm'
  lab run 'rpm --import /srv/downloads/RPM-GPG-KEY-Rocky-10'
  lab run 'rpm -K /srv/downloads/tree-*.rpm'
```

```task
id: rz-manual
title: Only the manual page
goal: |
  Without installing tree, take its manual page out of the package in `/srv/downloads`, into a folder named `manual` in `~/lab/software-and-packages/rpm-dnf-and-zypper`, at the path it has in the package: `manual/usr/share/man/man1/tree.1.gz`. Leave no other file in `manual`.
setup: |
  lab stop
  mkdir -p /home/learner/lab/software-and-packages/rpm-dnf-and-zypper
  rm -rf /home/learner/lab/software-and-packages/rpm-dnf-and-zypper/manual
hints:
  - '`rpm2cpio FILE.rpm | cpio -t` lists the payload, with each name as cpio matches it, from `./`.'
  - 'In the new folder, `rpm2cpio FILE.rpm | cpio -idm PATTERN` extracts only the names that match.'
  - 'The manual page is `./usr/share/man/man1/tree.1.gz` in the archive.'
checks:
  - name: manual holds one file, at the package's path
    run: |
      cd /home/learner/lab/software-and-packages/rpm-dnf-and-zypper
      find manual -type f 2>/dev/null
    expect: manual/usr/share/man/man1/tree.1.gz
  - name: it is the package's manual page
    run: |
      cd /home/learner/lab/software-and-packages/rpm-dnf-and-zypper
      want=$(rpm2cpio /srv/downloads/tree-*.rpm | cpio -i --quiet --to-stdout ./usr/share/man/man1/tree.1.gz | md5sum)
      got=$(md5sum < manual/usr/share/man/man1/tree.1.gz 2>/dev/null)
      if [ "$got" = "$want" ]; then echo "the package's manual page"; else echo "manual/usr/share/man/man1/tree.1.gz is not the package's page"; fi
    expect: the package's manual page
  - name: tree is not installed in the lab machine
    run: |
      lab run 'rpm -q tree'
    expect: package tree is not installed
solution: |
  cd ~/lab/software-and-packages/rpm-dnf-and-zypper
  mkdir -p manual && cd manual
  rpm2cpio /srv/downloads/tree-*.rpm | cpio -idm ./usr/share/man/man1/tree.1.gz
  find . -type f
```

```task
id: rz-restore
title: A changed mode
goal: |
  In the lab machine, tree was installed from its rpm package, and its program's mode was changed since. Find the change with rpm, and put back the mode the package gave it, keeping tree installed.
setup: |
  lab stop
  lab run 'rpm -i --nodeps /srv/downloads/tree-*.rpm && chmod 4755 /usr/bin/tree' > /dev/null 2>&1
hints:
  - '`rpm -V --nodeps tree` prints a line for each file that differs from the package, with a letter for each test that fails.'
  - '`M` is the mode. `ls -l /usr/bin/tree` shows it, with `s` for the setuid bit.'
  - '`sudo rpm --restore tree` puts back modes, owners and times from rpm''s database.'
checks:
  - name: tree's files match its package
    run: |
      v=$(lab run 'rpm -V --nodeps tree')
      if [ -z "$v" ]; then echo "tree matches its package"; else echo "$v"; fi
    expect: tree matches its package
  - name: tree is installed
    run: |
      lab run "rpm -q --qf '%{NAME}-%{VERSION}\n' tree"
    expect: tree-2.1.0
solution: |
  lab run 'rpm -V --nodeps tree'
  lab run 'rpm --restore tree'
  lab run 'rpm -V --nodeps tree'
```
