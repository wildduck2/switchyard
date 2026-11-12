---
id: iscsi
title: "iSCSI and SANs"
summary: "Block storage over the network: exporting disks as an iSCSI target with `targetcli`, discovering and logging in to them with `iscsiadm`, what `iscsid` and `iscsid.conf` do, reading LUN numbers, WWNs and WWIDs with `lsblk` and `scsi_id`, logging in at boot, protecting a shared ext4 with MMP, and where Fibre Channel, FCoE and AoE fit."
minutes: 40
objectives:
  - Say what a SAN is, and what a target, an initiator, an IQN, a portal and a LUN are
  - Export disks as LUNs of an iSCSI target with `targetcli`
  - Discover and log in to a target with `iscsiadm`, and find its disks
  - Read LUN numbers, WWNs and WWIDs with `lsblk` and `scsi_id`
  - Log in at boot with `iscsid.conf` and node records, and mount with `_netdev`
  - Say what MMP, `e2mmpstatus`, Fibre Channel, FCoE and AoE are
sources:
  - title: "iscsiadm(8)"
    url: https://manpages.ubuntu.com/manpages/noble/man8/iscsiadm.8.html
  - title: "targetcli(8)"
    url: https://manpages.ubuntu.com/manpages/noble/man8/targetcli.8.html
  - title: "scsi_id(8)"
    url: https://manpages.ubuntu.com/manpages/noble/man8/scsi_id.8.html
  - title: "RFC 7143: iSCSI protocol"
    url: https://www.rfc-editor.org/rfc/rfc7143
  - title: "e2mmpstatus(8)"
    url: https://man7.org/linux/man-pages/man8/e2mmpstatus.8.html
resources:
  - title: "Open-iSCSI README"
    url: https://github.com/open-iscsi/open-iscsi/blob/master/README
    kind: reference
    note: "The initiator's own documentation, including every node setting."
  - title: "Red Hat: Configuring an iSCSI target"
    url: https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/9/html/managing_storage_devices/configuring-an-iscsi-target_managing-storage-devices
    kind: guide
    note: "`targetcli` step by step, including CHAP."
---

## The setup

This lesson uses the virtual machine with two blank 1 GiB disks, `/dev/vdb` and `/dev/vdc`. The machine plays both parts: it exports its disks, and it logs in to them over the network, through 127.0.0.1:

```console runnable
$ vm stop

$ vm boot --disk a:1G --disk b:1G
```

## Block storage over a network

NFS and Samba share **files**: the server owns the filesystem, and clients ask it for files by name. A **SAN**, a storage area network, shares **block devices**: the client gets what looks like a local disk, puts its own filesystem on it, and reads and writes blocks by number. That's what databases and virtual machine hosts want, and it's how a cluster of servers gets disks that can move between them.

**iSCSI** carries SCSI, the command set disks have spoken for decades, over TCP. Its words:

| Term | Meaning |
| --- | --- |
| **Target** | The server that exports storage |
| **Initiator** | The client that uses it |
| **IQN** | An iSCSI qualified name, the ID of a target or an initiator: `iqn.YEAR-MONTH.reversed.domain:anything` |
| **Portal** | An address and port a target listens on; 3260 by default |
| **LUN** | A logical unit number: one disk within a target, numbered from 0 |
| **ACL** | Which initiator IQNs may log in, and which LUNs each sees |

The other ways to build a SAN:

| Transport | What it is |
| --- | --- |
| **Fibre Channel**, FC | A separate network of its own switches and host bus adapters, HBAs; the long-standing enterprise SAN. Ports have WWNs, and switches are "zoned" to say who sees what |
| **FCoE** | Fibre Channel frames carried in Ethernet frames, so one network carries both; needs lossless Ethernet switches |
| **AoE**, ATA over Ethernet | ATA commands in raw Ethernet frames: no IP, so it doesn't route beyond one network. Simple and little used; disks appear as `/dev/etherd/e0.0` |
| **NVMe over Fabrics** | NVMe commands over RDMA, Fibre Channel or TCP: the modern replacement for iSCSI, with `nvme connect` as the initiator |

## A target

Linux's in-kernel target is **LIO**, and **`targetcli`** configures it. It's a shell of its own whose paths are a tree of objects; each command can also be given on the command line. First a **backstore**, the storage behind a LUN: a block device here, or a file:

```console runnable
$ vm run 'targetcli /backstores/block create name=disk1 dev=/dev/vdb'
Created block storage object disk1 using /dev/vdb.
```

Then the target, named by its IQN. It gets a target portal group, `tpg1`, listening on every address:

```console runnable
$ vm run 'targetcli /iscsi create iqn.2026-11.lab.example:storage'
Created target iqn.2026-11.lab.example:storage.
Created TPG 1.
Global pref auto_add_default_portal=true
Created default portal listening on all IPs (::0), port 3260.
```

The backstore becomes a LUN of the target, and an ACL lets one initiator in. A LUN that exists when an ACL is made is mapped into it:

```console runnable
$ vm run 'targetcli /iscsi/iqn.2026-11.lab.example:storage/tpg1/luns create /backstores/block/disk1; targetcli /iscsi/iqn.2026-11.lab.example:storage/tpg1/acls create iqn.2026-11.lab.example:client'
Created LUN 0.
Created Node ACL for iqn.2026-11.lab.example:client
Created mapped LUN 0.
```

None of this survives a reboot until it's saved. **`saveconfig`** writes the whole tree as JSON, which `rtslib-fb-targetctl.service` loads at boot (`target.service` on Red Hat systems):

```console runnable
$ vm run 'targetcli saveconfig; ss -Hltn "sport = :3260"'
Configuration saved to /etc/rtslib-fb-target/saveconfig.json
LISTEN 0      256    *:3260 *:*
```

`*:3260` is every address, IPv4 and IPv6: the portal is on `::0`, IPv6's any address, and an IPv6 socket takes IPv4 connections as well. `targetcli ls` prints the whole tree. In its interactive shell, `cd` moves around it and Tab completes the commands each object accepts.

## An initiator

The initiator side is **open-iscsi**: a daemon, **`iscsid`**, which logs in to targets and keeps sessions up, and **`iscsiadm`**, which tells it what to do. Each initiator has its IQN in `/etc/iscsi/initiatorname.iscsi`. Ubuntu's package leaves `GenerateName=yes` there, and a random name is written in its place the first time the iSCSI services start. The target's ACL has to name it, so set it to the name the ACL allows, and restart `iscsid` to read it:

```console runnable
$ vm run 'cat /etc/iscsi/initiatorname.iscsi | grep -v "^#"'
GenerateName=yes

$ vm run 'echo "InitiatorName=iqn.2026-11.lab.example:client" > /etc/iscsi/initiatorname.iscsi; systemctl restart iscsid'
```

**`iscsiadm -m discovery`** asks a portal which targets it has. `-t sendtargets` is the usual way:

```console runnable
$ vm run 'iscsiadm -m discovery -t sendtargets -p 127.0.0.1'
127.0.0.1:3260,1 iqn.2026-11.lab.example:storage
```

The answer is a portal, its group, `,1`, and a target. Discovery also saves a **node record** for each target found, in `/etc/iscsi/nodes/`, which `-m node` works with. Log in to it:

```console runnable
$ vm run 'iscsiadm -m node -T iqn.2026-11.lab.example:storage -p 127.0.0.1 --login'
Login to [iface: default, target: iqn.2026-11.lab.example:storage, portal: 127.0.0.1,3260] successful.

$ vm run 'iscsiadm -m session'
tcp: [1] 127.0.0.1:3260,1 iqn.2026-11.lab.example:storage (non-flash)
```

The kernel now has a new SCSI disk. `lsblk -S` lists SCSI devices with their transport:

```console runnable
$ vm run 'lsblk -S -o NAME,HCTL,TYPE,VENDOR,MODEL,SIZE,TRAN'
NAME HCTL       TYPE VENDOR   MODEL         SIZE TRAN
sda  7:0:0:0    disk LIO-ORG  disk1           1G iscsi
sr0  3:0:0:0    rom  QEMU     QEMU DVD-ROM 1024M sata
```

`sr0` is the virtual machine's own DVD drive, on SATA: `lsblk -S` lists every device that speaks SCSI commands, whatever carries them. The new disk is `sda` because it's the first SCSI disk on a machine whose own disks are virtio, `vd*`. On a server, a SAN disk is `sdc` or `sdq`, after whatever is local.

## LUNs

**HCTL** is host, channel, target, LUN: the SCSI address. The host is the iSCSI session, and the **last number is the LUN**. Add the second disk as LUN 1, and tell the initiator to look for new LUNs in the session it has:

```console runnable
$ vm run 'targetcli /backstores/block create name=disk2 dev=/dev/vdc > /dev/null; targetcli /iscsi/iqn.2026-11.lab.example:storage/tpg1/luns create /backstores/block/disk2'
Created LUN 1.
Created LUN 1->1 mapping in node ACL iqn.2026-11.lab.example:client

$ vm run 'iscsiadm -m session --rescan > /dev/null; lsblk -S -o NAME,HCTL,MODEL,TRAN'
NAME HCTL       MODEL            TRAN
sda  7:0:0:0    disk1            iscsi
sdb  7:0:0:1    disk2            iscsi
sr0  3:0:0:0    QEMU DVD-ROM     sata
```

`1->1` is target LUN 1 shown to this initiator as LUN 1; an ACL can map them differently. The same LUN numbers mean different disks on different targets, so a LUN is named by its target and number together.

## WWNs and WWIDs

`sda` and `sdb` are given in the order disks appear, which over a network is anything but fixed. A disk's lasting name is its **WWN**, world wide name: a 64- or 128-bit ID the device reports itself, in a format called NAA, unique to that disk wherever it's attached. **`scsi_id`** asks a disk for it, from the SCSI page that holds identifiers, page 0x83:

```console runnable
$ vm run '/usr/lib/udev/scsi_id --whitelisted --device=/dev/sda; lsblk -d -o NAME,WWN,SERIAL /dev/sda /dev/sdb'
360014055727d77e529f43b5a4b1a6a0d
NAME WWN                                SERIAL
sda  0x60014055727d77e529f43b5a4b1a6a0d 5727d77e-529f-43b5-a4b1-a6a0d046ad5d
sdb  0x60014056ac3f1b71a0b49278aca8af26 6ac3f1b7-1a0b-4927-8aca-8af263999b25
```

`scsi_id` prints the **WWID**: the identifier Linux uses for the disk, which is the WWN with a digit in front naming its type, `3` for NAA. `6001405` at the start of LIO's WWNs is its company ID, and the rest is the start of the disk's serial number, which LIO makes up as a random UUID. udev uses the WWID to make the stable names:

```console runnable
$ vm run 'ls /dev/disk/by-id/ | grep -E "^(wwn|scsi-3)" ; ls /dev/disk/by-path/ | grep iscsi'
scsi-360014055727d77e529f43b5a4b1a6a0d
scsi-360014056ac3f1b71a0b49278aca8af26
wwn-0x60014055727d77e529f43b5a4b1a6a0d
wwn-0x60014056ac3f1b71a0b49278aca8af26
ip-127.0.0.1:3260-iscsi-iqn.2026-11.lab.example:storage-lun-0
ip-127.0.0.1:3260-iscsi-iqn.2026-11.lab.example:storage-lun-1
```

`by-id` names a disk by what it is; `by-path` by how it's reached, ending in the LUN. A SAN usually gives each server two network paths to the same LUN, so a switch can fail: the same disk then appears twice, as `sda` and `sdc` say, with one WWID. **dm-multipath** finds disks with the same WWID and makes one device, `/dev/mapper/WWID`, that uses whichever path works. Fibre Channel ports have WWNs of their own, WWPNs, which are what an FC switch's zoning lists.

## Logging in at boot

**`/etc/iscsi/iscsid.conf`** holds the defaults for `iscsid` and for new node records:

```console runnable
$ vm run 'grep -E "^(iscsid.startup|node.startup|node.session.timeo.replacement_timeout|node.conn\[0\].timeo.login_timeout)" /etc/iscsi/iscsid.conf'
iscsid.startup = /bin/systemctl start iscsid.socket
node.startup = manual
node.session.timeo.replacement_timeout = 120
node.conn[0].timeo.login_timeout = 15
```

| Setting | Meaning |
| --- | --- |
| `iscsid.startup` | How `iscsiadm` starts the daemon when it isn't running: here through systemd's socket |
| `node.startup` | `automatic` logs in at boot; `manual` waits for `--login` |
| `node.session.timeo.replacement_timeout` | Seconds to hold I/O while a lost connection is retried, before failing it |
| `node.session.auth.authmethod = CHAP` and `.username`, `.password` | Logs in with a CHAP secret, which the target's ACL also has |

The settings are **copied into each node record at discovery**, so changing the file affects targets discovered afterwards. For one that's already known, change its record:

```console runnable
$ vm run 'iscsiadm -m node -T iqn.2026-11.lab.example:storage -p 127.0.0.1 -o update -n node.startup -v automatic; iscsiadm -m node -T iqn.2026-11.lab.example:storage -p 127.0.0.1 | grep "^node.startup"'
node.startup = automatic
```

At boot, `open-iscsi.service` logs in to every record set to `automatic`. A filesystem on an iSCSI disk needs the network before it can mount, which `/etc/fstab` says with **`_netdev`**, and a stable name, which a `UUID=` gives:

```console runnable
$ vm run 'mkfs.ext4 -q /dev/sda; mkdir -p /srv/san; echo "UUID=$(blkid -o value -s UUID /dev/sda) /srv/san ext4 _netdev 0 0" >> /etc/fstab; systemctl daemon-reload; mount /srv/san; findmnt -n -o SOURCE,FSTYPE /srv/san'
/dev/sda ext4
```

Without `_netdev`, systemd tries the mount before the network is up, fails, and the boot stops at a rescue shell.

## Shared disks and MMP

A LUN can be given to two machines at once, and that's how cluster filesystems like GFS2 and OCFS2 work: they coordinate which machine writes what. **ext4 and XFS don't coordinate.** If two machines mount the same ext4, each caches its own idea of what's free and writes over the other's data; the filesystem is ruined within minutes, and neither machine notices until it's too late.

ext4's **MMP**, multi-mount protection, guards against a second mount by mistake: the machine that has it mounted updates a sequence number in an MMP block every few seconds, and a mount on another machine reads it, waits, reads it again, and refuses if it changed. Turn it on with **`tune2fs -O mmp`**, and check it with **`e2mmpstatus`**:

```console runnable
$ vm run 'umount /srv/san; tune2fs -O mmp /dev/sda > /dev/null 2>&1; e2mmpstatus /dev/sda; echo "exit $?"'
e2mmpstatus: it is safe to mount '/dev/sda', MMP is clean
exit 0

$ vm run 'mount /srv/san; e2mmpstatus /dev/sda; echo "exit $?"'
e2mmpstatus: MMP: device currently active while trying to open /dev/sda
e2mmpstatus: MMP update by 'vmsda' at Mon Nov  9 15:51:38 2026
exit 1
```

The second line runs the host name, `vm`, straight into the device name, `sda`: that's how this version prints them. Exit 0 is safe to mount, 1 is in use, 2 an error. `e2mmpstatus -i` prints the MMP block itself, with the host name and device of whoever last updated it. MMP stops a mistake; it doesn't make ext4 shareable.

## Logging out

```console runnable
$ vm run 'umount /srv/san; iscsiadm -m node -T iqn.2026-11.lab.example:storage -p 127.0.0.1 --logout; lsblk -S'
Logging out of session [sid: 1, target: iqn.2026-11.lab.example:storage, portal: 127.0.0.1,3260]
Logout of [sid: 1, target: iqn.2026-11.lab.example:storage, portal: 127.0.0.1,3260] successful.
NAME HCTL       TYPE VENDOR   MODEL         REV SERIAL  TRAN
sr0  3:0:0:0    rom  QEMU     QEMU DVD-ROM 2.5+ QM00005 sata
```

The iSCSI disks are gone, and `sr0` is the DVD drive from before, with `lsblk -S`'s default columns. `iscsiadm -m node -T … -o delete` removes the record too, so it isn't logged in to at the next boot.

```quiz
id: is-san
question: "What does a SAN give a server that an NFS share doesn't?"
options:
  - text: "A block device: the server puts its own filesystem on it and reads and writes blocks"
    correct: true
  - text: "Files that several servers can safely write at once"
  - text: "Faster file listings"
  - text: "Encryption"
explain: "NFS shares files on the server's filesystem; a SAN shares disks."
```

```quiz
id: is-lun
question: "`lsblk -S` shows an iSCSI disk with HCTL `3:0:0:2`. What's its LUN?"
options:
  - text: "2: the last number is the LUN"
    correct: true
  - text: "3"
  - text: "0"
  - text: "302"
explain: "Host, channel, target, LUN. The host is the iSCSI session."
```

```quiz
id: is-wwid
question: "Why mount a SAN disk by its WWID, WWN or filesystem UUID, not `/dev/sdb`?"
options:
  - text: "`sdX` names follow the order disks appear, which changes; a WWN belongs to the disk wherever it's attached"
    correct: true
  - text: "`/dev/sdb` can't be mounted over a network"
  - text: "The WWID is faster"
  - text: "`sdX` names are only for local disks"
explain: "`scsi_id` prints the WWID; udev puts it in `/dev/disk/by-id/`."
```

```quiz
id: is-iscsid-conf
question: "You set `node.startup = automatic` in `iscsid.conf`, but a target discovered last week still doesn't log in at boot. Why?"
options:
  - text: "`iscsid.conf` is copied into node records at discovery; update the existing record with `iscsiadm -m node … -o update`"
    correct: true
  - text: "`iscsid` has to be restarted"
  - text: "The setting goes in `initiatorname.iscsi`"
  - text: "The target has to be saved with `saveconfig`"
explain: "Or discover the target again, which rewrites its record."
```

```quiz
id: is-shared
question: "Two servers can both see a LUN with ext4 on it. What happens if both mount it?"
options:
  - text: "Each writes over the other's data and the filesystem is ruined; ext4 isn't a cluster filesystem, and MMP only refuses the second mount"
    correct: true
  - text: "The second mount is read-only"
  - text: "They share it, but slowly"
  - text: "The target refuses the second login"
explain: "Use a cluster filesystem such as GFS2 or OCFS2 for real sharing."
```

```quiz
id: is-netdev
question: "Why does an `/etc/fstab` line for a filesystem on an iSCSI disk need `_netdev`?"
options:
  - text: "So it's mounted after the network is up; without it, the mount fails early and the boot stops"
    correct: true
  - text: "So it's mounted over NFS"
  - text: "So `iscsiadm` logs in"
  - text: "To allow users to mount it"
explain: "systemd orders `_netdev` mounts after `network-online.target`."
```

```quiz
id: is-aoe
question: "Why can't AoE reach a disk on another subnet?"
options:
  - text: "It carries ATA commands in raw Ethernet frames, with no IP, so routers don't forward it"
    correct: true
  - text: "It's limited to one disk"
  - text: "It needs Fibre Channel switches"
  - text: "It's encrypted"
explain: "iSCSI and NVMe over TCP use IP and route; FCoE, like AoE, stays on one Ethernet network."
```

## The commands

| Command | What it does |
| --- | --- |
| `targetcli /backstores/block create name=N dev=DEV` | A backstore for a LUN |
| `targetcli /iscsi create IQN` | A target, with a portal on port 3260 |
| `targetcli /iscsi/IQN/tpg1/luns create /backstores/block/N` | Exports a backstore as the next LUN |
| `targetcli /iscsi/IQN/tpg1/acls create INITIATOR-IQN` | Lets an initiator in |
| `targetcli saveconfig`, `targetcli ls` | Saves, or prints, the configuration |
| `iscsiadm -m discovery -t sendtargets -p ADDR` | Lists a portal's targets and saves node records |
| `iscsiadm -m node -T IQN -p ADDR --login`, `--logout` | Logs in or out |
| `iscsiadm -m node … -o update -n KEY -v VALUE`, `-o delete` | Changes or removes a node record |
| `iscsiadm -m session`, `--rescan` | Sessions; looks for new LUNs |
| `lsblk -S`, `-o HCTL,WWN,TRAN` | SCSI disks, their addresses and IDs |
| `/usr/lib/udev/scsi_id --whitelisted --device=DEV` | A disk's WWID |
| `tune2fs -O mmp DEV`, `e2mmpstatus DEV` | Turns on and checks multi-mount protection |

```mistakes
- **Forgetting `targetcli saveconfig`.** The target is gone after a reboot.
- **An ACL that doesn't match `initiatorname.iscsi`.** The login fails with an authorisation error.
- **Mounting by `/dev/sdX`.** Use `UUID=` or the WWID.
- **No `_netdev`.** The boot stops when the mount fails.
- **Two servers mounting one ext4 or XFS.** It's destroyed. Use a cluster filesystem, and MMP as a guard.
- **Editing `iscsid.conf` for a known target.** Update its node record instead.
```

## Practice

These tasks use the virtual machine with two blank 1 GiB disks, `/dev/vdb` and `/dev/vdc`.

```task
id: is-export
title: Export a disk as an iSCSI target
goal: |
  In the virtual machine:

  - Make an iSCSI target `iqn.2026-11.lab.example:storage` whose LUN 0 is `/dev/vdb`.
  - Let the initiator `iqn.2026-11.lab.example:client` in.
  - Save the configuration so it survives a reboot.
setup: |
  vm stop
  vm boot --disk a:1G --disk b:1G
hints:
  - '`targetcli /backstores/block create name=disk1 dev=/dev/vdb`, then `targetcli /iscsi create` with the IQN.'
  - 'Then `luns create` and `acls create` under `/iscsi/IQN/tpg1`, and `targetcli saveconfig`.'
checks:
  - name: the target exists
    run: |
      vm run 'ls /sys/kernel/config/target/iscsi | grep "^iqn"'
    expect: iqn.2026-11.lab.example:storage
    timeout: 300
  - name: LUN 0 is /dev/vdb
    run: |
      vm run 'cat /sys/kernel/config/target/iscsi/iqn.2026-11.lab.example:storage/tpgt_1/lun/lun_0/*/udev_path'
    expect: /dev/vdb
  - name: the client may log in
    run: |
      vm run 'ls /sys/kernel/config/target/iscsi/iqn.2026-11.lab.example:storage/tpgt_1/acls'
    expect: iqn.2026-11.lab.example:client
  - name: it's saved
    run: |
      vm run 'grep -q "iqn.2026-11.lab.example:storage" /etc/rtslib-fb-target/saveconfig.json && echo saved'
    expect: saved
solution: |
  vm run 'targetcli /backstores/block create name=disk1 dev=/dev/vdb; targetcli /iscsi create iqn.2026-11.lab.example:storage'
  vm run 'targetcli /iscsi/iqn.2026-11.lab.example:storage/tpg1/luns create /backstores/block/disk1; targetcli /iscsi/iqn.2026-11.lab.example:storage/tpg1/acls create iqn.2026-11.lab.example:client; targetcli saveconfig'
```

```task
id: is-login
title: Log in and use LUN 1
goal: |
  The machine exports the target `iqn.2026-11.lab.example:storage` on 127.0.0.1, with two LUNs, to the initiator `iqn.2026-11.lab.example:client`. In the virtual machine:

  - Make this machine's initiator name `iqn.2026-11.lab.example:client`.
  - Discover the target and log in.
  - Put ext4 on LUN 1 and mount it at `/srv/san`.
setup: |
  vm stop
  vm boot --disk a:1G --disk b:1G
  vm run 'targetcli /backstores/block create name=disk1 dev=/dev/vdb; targetcli /backstores/block create name=disk2 dev=/dev/vdc; targetcli /iscsi create iqn.2026-11.lab.example:storage; targetcli /iscsi/iqn.2026-11.lab.example:storage/tpg1/luns create /backstores/block/disk1; targetcli /iscsi/iqn.2026-11.lab.example:storage/tpg1/luns create /backstores/block/disk2; targetcli /iscsi/iqn.2026-11.lab.example:storage/tpg1/acls create iqn.2026-11.lab.example:client; mkdir -p /srv/san' > /dev/null
hints:
  - 'Write `InitiatorName=…` to `/etc/iscsi/initiatorname.iscsi`, and restart `iscsid`.'
  - '`iscsiadm -m discovery -t sendtargets -p 127.0.0.1`, then `-m node … --login`.'
  - '`lsblk -S -o NAME,HCTL` shows which disk is LUN 1.'
checks:
  - name: logged in to the target
    run: |
      vm run 'iscsiadm -m session | awk "{print \$3, \$4}"'
    expect: 127.0.0.1:3260,1 iqn.2026-11.lab.example:storage
    timeout: 300
  - name: /srv/san is ext4 on LUN 1 over iSCSI
    run: |
      vm run 'd=$(findmnt -n -o SOURCE /srv/san); findmnt -n -o FSTYPE /srv/san; lsblk -dn -o HCTL,TRAN "$d" | awk "{split(\$1, a, \":\"); print a[4], \$2}"'
    expect: |
      ext4
      1 iscsi
solution: |
  vm run 'echo "InitiatorName=iqn.2026-11.lab.example:client" > /etc/iscsi/initiatorname.iscsi; systemctl restart iscsid'
  vm run 'iscsiadm -m discovery -t sendtargets -p 127.0.0.1; iscsiadm -m node -T iqn.2026-11.lab.example:storage -p 127.0.0.1 --login; udevadm settle'
  vm run 'd=$(lsblk -S -n -o NAME,HCTL | awk "\$2 ~ /:1\$/ {print \$1}"); mkfs.ext4 -q /dev/$d; mount /dev/$d /srv/san'
```

```task
id: is-boot
title: Mount a SAN disk at boot
goal: |
  The machine is logged in to `iqn.2026-11.lab.example:storage` on 127.0.0.1, and its LUN 0 holds ext4, mounted at `/srv/san`. In the virtual machine, make both survive a reboot:

  - Set the target's node record to log in at boot.
  - Add an `/etc/fstab` line that mounts it at `/srv/san` by UUID, after the network is up.
setup: |
  vm stop
  vm boot --disk a:1G --disk b:1G
  vm run 'targetcli /backstores/block create name=disk1 dev=/dev/vdb; targetcli /iscsi create iqn.2026-11.lab.example:storage; targetcli /iscsi/iqn.2026-11.lab.example:storage/tpg1/luns create /backstores/block/disk1; targetcli /iscsi/iqn.2026-11.lab.example:storage/tpg1/acls create iqn.2026-11.lab.example:client; targetcli saveconfig' > /dev/null
  vm run 'echo "InitiatorName=iqn.2026-11.lab.example:client" > /etc/iscsi/initiatorname.iscsi; systemctl restart iscsid; iscsiadm -m discovery -t sendtargets -p 127.0.0.1; iscsiadm -m node -T iqn.2026-11.lab.example:storage -p 127.0.0.1 --login; udevadm settle; mkfs.ext4 -q /dev/sda; mkdir -p /srv/san; mount /dev/sda /srv/san' > /dev/null
hints:
  - '`iscsiadm -m node -T … -p 127.0.0.1 -o update -n node.startup -v automatic`.'
  - '`blkid -o value -s UUID /dev/sda`, and `_netdev` in the options.'
checks:
  - name: the node record logs in at boot
    run: |
      vm run 'iscsiadm -m node -T iqn.2026-11.lab.example:storage -p 127.0.0.1 | grep "^node.startup"'
    expect: node.startup = automatic
    timeout: 300
  - name: fstab mounts it by UUID with _netdev
    run: |
      vm run 'grep -c "^UUID=$(blkid -o value -s UUID /dev/sda) .*_netdev" /etc/fstab'
    expect: "1"
  - name: fstab mounts it at /srv/san
    run: |
      vm run 'umount /srv/san; mount /srv/san && findmnt -n -o SOURCE /srv/san'
    expect: /dev/sda
solution: |
  vm run 'iscsiadm -m node -T iqn.2026-11.lab.example:storage -p 127.0.0.1 -o update -n node.startup -v automatic'
  vm run 'echo "UUID=$(blkid -o value -s UUID /dev/sda) /srv/san ext4 _netdev 0 0" >> /etc/fstab; systemctl daemon-reload'
```
