---
id: gpg-keys
title: "GPG keys"
summary: "Make an OpenPGP key with gpg, read what gpg -k and -K print and what is in ~/.gnupg, add subkeys, user IDs and expiry dates, export and import keys, decide which keys are really whose with signatures and ownertrust, revoke a key with its revocation certificate, fetch keys through dirmngr, and see the agent that holds the private keys."
minutes: 50
objectives:
  - Make a key pair with `gpg --quick-gen-key`, and read `gpg -k`, `gpg -K` and the files in `~/.gnupg`
  - Add a subkey and a user ID, and change an expiry date
  - Export, inspect and import public keys, and fetch one from a keyserver
  - Make an imported key valid by checking its fingerprint and signing it, and say how ownertrust lets other people's signatures count
  - Revoke a key with its revocation certificate
sources:
  - title: "gpg(1)"
    url: https://manpages.debian.org/unstable/gpg/gpg.1.en.html
  - title: "gpg-agent(1)"
    url: https://manpages.debian.org/unstable/gpg-agent/gpg-agent.1.en.html
  - title: "gpgconf(1)"
    url: https://manpages.debian.org/unstable/gpgconf/gpgconf.1.en.html
  - title: "dirmngr(8)"
    url: https://manpages.debian.org/unstable/dirmngr/dirmngr.8.en.html
  - title: "dirmngr-client(1)"
    url: https://manpages.debian.org/unstable/dirmngr/dirmngr-client.1.en.html
  - title: "gpgsm(1)"
    url: https://manpages.debian.org/unstable/gpgsm/gpgsm.1.en.html
resources:
  - title: "The GNU Privacy Handbook: Validating other keys on your public keyring"
    url: https://www.gnupg.org/gph/en/manual.html#AEN335
    kind: guide
    note: "Ownertrust and validity, and how signatures from keys you trust make other keys valid."
  - title: "keys.openpgp.org: About"
    url: https://keys.openpgp.org/about
    kind: reference
    note: "A keyserver that publishes a key's user IDs only after their owner confirms each email address."
---

## The programs and ~/.gnupg

GnuPG is several programs. **`gpgconf --list-components`** lists them, with what each is for:

```console runnable
$ mkdir -p ~/lab/cryptography/gpg-keys; cd ~/lab/cryptography/gpg-keys
$ gpgconf --list-components
gpg:OpenPGP:/usr/bin/gpg
gpgsm:S/MIME:/usr/bin/gpgsm
keyboxd:Public Keys:/usr/lib/gnupg/keyboxd
gpg-agent:Private Keys:/usr/bin/gpg-agent
scdaemon:Smartcards:/usr/lib/gnupg/scdaemon
tpm2daemon:TPM:/usr/lib/gnupg/tpm2daemon
dirmngr:Network:/usr/bin/dirmngr
pinentry:Passphrase Entry:/usr/bin/pinentry
```

`gpg` does OpenPGP, and `gpgsm` X.509 certificates. `keyboxd` can hold the public keys, though by default gpg keeps them in a file itself. **`gpg-agent`** holds the private keys: gpg asks it to sign or decrypt, and only the agent ever sees a private key unprotected. `scdaemon` and `tpm2daemon` talk to smartcards and the TPM chip. **`dirmngr`** does everything over the network. **`pinentry`** asks for passphrases, for the agent.

An OpenPGP key is more than a key pair. It has a **primary key**, which signs, and **subkeys** for other jobs, each with its own key pair; **user IDs**, a name and an email address; an expiry date; and **self-signatures**, with which the primary key binds all of these together, so nobody can attach their own user ID or subkey to it. **`gpg --quick-gen-key USER-ID`** makes one with the defaults:

```console runnable
$ gpg --quick-gen-key 'Learner Lab <learner@lab.example>'
gpg: directory '/home/learner/.gnupg' created
gpg: keybox '/home/learner/.gnupg/pubring.kbx' created
About to create a key for:
    "Learner Lab <learner@lab.example>"

Continue? (Y/n) y
We need to generate a lot of random bytes. It is a good idea to perform
some other action (type on the keyboard, move the mouse, utilize the
disks) during the prime generation; this gives the random number
generator a better chance to gain enough entropy.
We need to generate a lot of random bytes. It is a good idea to perform
some other action (type on the keyboard, move the mouse, utilize the
disks) during the prime generation; this gives the random number
generator a better chance to gain enough entropy.
gpg: /home/learner/.gnupg/trustdb.gpg: trustdb created
gpg: directory '/home/learner/.gnupg/openpgp-revocs.d' created
gpg: revocation certificate stored as '/home/learner/.gnupg/openpgp-revocs.d/0B0C00393FFF5D099F41B510A6B8FB959EC01FA9.rev'
public and secret key created and signed.

pub   ed25519 2026-10-29 [SC] [expires: 2029-10-28]
      0B0C00393FFF5D099F41B510A6B8FB959EC01FA9
uid                      Learner Lab <learner@lab.example>
sub   cv25519 2026-10-29 [E]
```

gpg asked `Continue? (Y/n)`, and `y` answered it. Then the agent asked, through `pinentry`, for a passphrase to protect the new private keys. This lesson's is `quiet-lantern-58`:

```text
┌─────────────────────────────────────────────────────────────┐
│ Please enter the passphrase to                              │
│ protect your new key                                        │
│                                                             │
│ Passphrases match.                                          │
│                                                             │
│ Passphrase: ****************_______________________________ │
│                                                             │
│ Repeat: ****************___________________________________ │
│ ┌─────────────────────────────────────────────────────────┐ │
│ │▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮100%▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮│ │
│ └─────────────────────────────────────────────────────────┘ │
│        <OK>                                   <Cancel>      │
└─────────────────────────────────────────────────────────────┘
```

The private keys are stored encrypted with it: whoever copies them still needs the passphrase. gpg printed the key: `pub` is the primary key, Ed25519, made today, expiring in three years; under it the **fingerprint**, 40 hex digits that name this key and no other; the user ID; and `sub`, a subkey on Curve25519, `cv25519`, for encryption.

The letters in brackets are what a key is for:

- **`S`**, sign: files and messages;
- **`C`**, certify: sign keys, the key's own user IDs and subkeys among them; only a primary key certifies;
- **`E`**, encrypt;
- **`A`**, authenticate: log in, as an SSH key does.

The primary key signs and certifies, and a separate subkey encrypts, because Ed25519 cannot encrypt: Curve25519 does it as X25519 key exchange, in *Public-key cryptography*.

```console runnable
$ ls -A ~/.gnupg; ls ~/.gnupg/private-keys-v1.d ~/.gnupg/openpgp-revocs.d
S.gpg-agent  S.gpg-agent.browser  S.gpg-agent.extra  S.gpg-agent.ssh  openpgp-revocs.d  private-keys-v1.d  pubring.kbx  pubring.kbx~  trustdb.gpg
/home/learner/.gnupg/openpgp-revocs.d:
0B0C00393FFF5D099F41B510A6B8FB959EC01FA9.rev

/home/learner/.gnupg/private-keys-v1.d:
5F8F785F1C27274D23BE103D1D396E951EE80CC4.key  CCDF9C48C4D0A560C05813B51D647C9DAAA02509.key
```

- **`pubring.kbx`**, the **keybox**: the public keys gpg knows, yours and other people's. `pubring.kbx~` is its last backup.
- **`trustdb.gpg`**: how far you trust each key's owner, below.
- **`private-keys-v1.d/`**: the agent's private keys, one file each, named by its **keygrip**, a hash of the key itself.
- **`openpgp-revocs.d/`**: a **revocation certificate** for each key you made, named by its fingerprint, for the day the key must be withdrawn.
- **`S.gpg-agent`** and the others are the agent's sockets, which gpg connects to; their folder is the one `gpgconf --list-dirs socketdir` prints. Configuration goes in `gpg.conf`, `gpg-agent.conf` and `dirmngr.conf`, here when you write one.

## Listing keys

**`gpg -k`**, `--list-keys`, lists the public keys; **`gpg -K`**, `--list-secret-keys`, the ones whose private keys you hold. **`--with-keygrip`** adds each key's keygrip:

```console runnable
$ gpg -k
gpg: checking the trustdb
gpg: marginals needed: 3  completes needed: 1  trust model: pgp
gpg: depth: 0  valid:   1  signed:   0  trust: 0-, 0q, 0n, 0m, 0f, 1u
gpg: next trustdb check due at 2029-10-28
/home/learner/.gnupg/pubring.kbx
--------------------------------
pub   ed25519 2026-10-29 [SC] [expires: 2029-10-28]
      0B0C00393FFF5D099F41B510A6B8FB959EC01FA9
uid           [ultimate] Learner Lab <learner@lab.example>
sub   cv25519 2026-10-29 [E]
$ gpg -K --with-keygrip
/home/learner/.gnupg/pubring.kbx
--------------------------------
sec   ed25519 2026-10-29 [SC] [expires: 2029-10-28]
      0B0C00393FFF5D099F41B510A6B8FB959EC01FA9
      Keygrip = CCDF9C48C4D0A560C05813B51D647C9DAAA02509
uid           [ultimate] Learner Lab <learner@lab.example>
ssb   cv25519 2026-10-29 [E]
      Keygrip = 5F8F785F1C27274D23BE103D1D396E951EE80CC4
```

The first gpg after a change checks the **trust database**, and says so in the lines that start with `gpg:`; *Is it really Ben's key?* reads them. `-K` writes `sec` and `ssb` where `-k` writes `pub` and `sub`: a public key whose private key is here. `[ultimate]` is the user ID's **validity**: how sure gpg is that the key belongs to the person it names. For your own key, it is certain.

The keygrips are the names of the files in `private-keys-v1.d`. **`gpg-connect-agent`** asks the agent about them in its own protocol; `keyinfo --list` lists the keys it holds:

```console runnable
$ gpg-connect-agent 'keyinfo --list' /bye
S KEYINFO CCDF9C48C4D0A560C05813B51D647C9DAAA02509 D - - - P - - -
S KEYINFO 5F8F785F1C27274D23BE103D1D396E951EE80CC4 D - - - P - - -
OK
```

`D` is a key on disk, and `P` one protected by a passphrase; `C` there would be a key stored in the clear. The third `-` between them would be `1` for a key whose passphrase is cached.

For a script, **`--with-colons`** prints the same as fields between colons:

```console runnable
$ gpg -k --with-colons learner@lab.example
tru::1:1793305922:1887913913:3:1:5
pub:u:255:22:A6B8FB959EC01FA9:1793305913:1887913913::u:::scESC:::::ed25519:::0:
fpr:::::::::0B0C00393FFF5D099F41B510A6B8FB959EC01FA9:
uid:u::::1793305913::8F117CED7592778530BE7C70D86CE33B5D9579F6::Learner Lab <learner@lab.example>::::::::::0:
sub:u:255:18:E72B222B7E65D5CD:1793305913::::::e:::::cv25519::
fpr:::::::::A7A31A87F9E8283399971906E72B222B7E65D5CD:
```

On the `pub` line, field 2 is the validity, `u` for ultimate; field 4 the algorithm, 22 for EdDSA; fields 6 and 7 the creation and expiry times, in seconds since 1970; field 12 the uses, capitals for the whole key with its subkeys. Field 10 of the `fpr` line is the fingerprint. `awk -F: '/^fpr/ {print $10; exit}'` takes the first one, and the commands below keep it in a variable, `F`, since gpg's `--quick` commands take a fingerprint:

```console runnable
$ F=$(gpg -k --with-colons learner@lab.example | awk -F: '/^fpr/ {print $10; exit}'); echo $F
0B0C00393FFF5D099F41B510A6B8FB959EC01FA9
```

## Subkeys, user IDs and expiry

**`gpg --quick-add-key FPR ALGO USAGE EXPIRY`** adds a subkey. A signing subkey lets the primary key stay offline, on a USB stick in a drawer, while a laptop signs with the subkey; if the laptop is stolen, the subkey is revoked and the key lives on:

```console runnable
$ gpg --quick-add-key $F ed25519 sign 1y
We need to generate a lot of random bytes. It is a good idea to perform
some other action (type on the keyboard, move the mouse, utilize the
disks) during the prime generation; this gives the random number
generator a better chance to gain enough entropy.
```

To sign the new subkey into the key, the agent needed the primary private key, and asked for the passphrase:

```text
┌───────────────────────────────────────────────────────────────┐
│ Please enter the passphrase to unlock the OpenPGP secret key: │
│ "Learner Lab <learner@lab.example>"                           │
│ 255-bit EDDSA key, ID A6B8FB959EC01FA9,                       │
│ created 2026-10-29.                                           │
│                                                               │
│                                                               │
│ Passphrase: _________________________________________________ │
│                                                               │
│         <OK>                                   <Cancel>       │
└───────────────────────────────────────────────────────────────┘
```

**`--quick-add-uid`** adds a user ID, another address of the same person, and **`--quick-set-expire FPR EXPIRY`** moves the expiry date: `2y` is two years from now, and `0` never. With a third argument, `'*'`, it sets the subkeys' instead:

```console runnable
$ gpg --quick-add-uid $F 'Learner Lab <learner@work.example>'
$ gpg --quick-set-expire $F 2y; gpg --quick-set-expire $F 2y '*'
$ gpg -k $F
gpg: checking the trustdb
gpg: marginals needed: 3  completes needed: 1  trust model: pgp
gpg: depth: 0  valid:   1  signed:   0  trust: 0-, 0q, 0n, 0m, 0f, 1u
gpg: next trustdb check due at 2028-10-28
pub   ed25519 2026-10-29 [SC] [expires: 2028-10-28]
      0B0C00393FFF5D099F41B510A6B8FB959EC01FA9
uid           [ultimate] Learner Lab <learner@work.example>
uid           [ultimate] Learner Lab <learner@lab.example>
sub   cv25519 2026-10-29 [E] [expires: 2028-10-28]
sub   ed25519 2026-10-29 [S] [expires: 2028-10-28]
```

`--quick-add-uid` asked for the passphrase again, in the same box: the passphrase given to make a key, or to add a subkey, is not cached. The one given to sign the new user ID was, for 10 minutes after each use, as in *Symmetric encryption*, and `--quick-set-expire` did not ask. Both dates are two years from today now, the encryption subkey's too, which had none.

Both user IDs are `[ultimate]`. gpg lists the new one first and names the key by it, as `--check-sigs` shows below; **`--quick-set-primary-uid FPR USER-ID`** picks the **primary user ID**, the one a key is named by.

An expiry date is a safety catch, not a lock: the owner extends it whenever they like, and if they lose the key, it stops being used on its own.

## Export and import

**`gpg --export`** writes public keys, and **`-a`** writes them as text. Name a key by its fingerprint, or by any part of a user ID:

```console runnable
$ gpg --export -a learner@lab.example > learner.asc; head -n 1 learner.asc; wc -c learner.asc
-----BEGIN PGP PUBLIC KEY BLOCK-----
1319 learner.asc
$ gpg --show-keys learner.asc
pub   ed25519 2026-10-29 [SC] [expires: 2028-10-28]
      0B0C00393FFF5D099F41B510A6B8FB959EC01FA9
uid                      Learner Lab <learner@work.example>
uid                      Learner Lab <learner@lab.example>
sub   cv25519 2026-10-29 [E] [expires: 2028-10-28]
sub   ed25519 2026-10-29 [S] [expires: 2028-10-28]
```

**`--show-keys`** reads a file of keys and lists them without importing them: look before you import. **`--dearmor`** turns the text form into the binary one, which is what apt's keyrings in `/etc/apt/keyrings` want, from *Packages and repositories*:

```console runnable
$ gpg --export learner@lab.example > learner.gpg; gpg --dearmor < learner.asc | cmp - learner.gpg && echo same
same
```

**`--export-secret-keys`** writes the private keys too, still encrypted with the passphrase: that is the backup, for an offline disk, never for anyone else. Even with the passphrase cached, the agent asks for it again before it lets a private key out, in a box that says `Please enter the passphrase to export the OpenPGP secret key`:

```console runnable
$ gpg --export-secret-keys -a $F > learner-secret.asc; chmod 600 learner-secret.asc; head -n 1 learner-secret.asc
-----BEGIN PGP PRIVATE KEY BLOCK-----
```

Now a key from someone else. Ben's machine is played by a folder of its own: **`--homedir DIR`** makes gpg use `DIR` instead of `~/.gnupg`, and gpg wants it mode 700. `--batch --pinentry-mode loopback --passphrase ''` makes Ben's key with no passphrase and no questions, as a script would:

```console runnable
$ mkdir -m 700 ben; gpg --homedir ben --batch --pinentry-mode loopback --passphrase '' --quick-gen-key 'Ben Okafor <ben@example.org>' 2>/dev/null
$ gpg --homedir ben --export -a ben@example.org > ben.asc
```

Ben sends you `ben.asc`. **`--import`** adds the keys in a file to your keybox:

```console runnable
$ gpg --import ben.asc
gpg: key D0FA7317E846A826: public key "Ben Okafor <ben@example.org>" imported
gpg: Total number processed: 1
gpg:               imported: 1
$ gpg -k ben@example.org
pub   ed25519 2026-10-29 [SC] [expires: 2029-10-28]
      9B3398F1EA584C653DFB15C8D0FA7317E846A826
uid           [ unknown] Ben Okafor <ben@example.org>
sub   cv25519 2026-10-29 [E]
```

`[ unknown]`: gpg has the key, and no idea whether it is Ben's. Anyone can make a key with Ben's name and address on it.

## Is it really Ben's key?

The only proof is the fingerprint, compared with Ben, over the phone, in person, or on a page Ben controls. **`--fingerprint`** prints it in groups of four, easier to read aloud:

```console runnable
$ gpg --fingerprint ben@example.org
pub   ed25519 2026-10-29 [SC] [expires: 2029-10-28]
      9B33 98F1 EA58 4C65 3DFB  15C8 D0FA 7317 E846 A826
uid           [ unknown] Ben Okafor <ben@example.org>
sub   cv25519 2026-10-29 [E]
```

When it matches, say so to gpg by **signing** Ben's key with yours, a **certification**: your key vouches that this key is Ben's. **`--quick-lsign-key FPR`** makes a **local** signature, which stays in your keybox and is never exported; **`--quick-sign-key`** makes one that travels with the key when you export it, for Ben and everyone else to see. `B` keeps Ben's fingerprint:

```console runnable
$ B=$(gpg -k --with-colons ben@example.org | awk -F: '/^fpr/ {print $10; exit}')
$ gpg --quick-lsign-key $B

pub  ed25519/D0FA7317E846A826
     created: 2026-10-29  expires: 2029-10-28  usage: SC
     trust: unknown       validity: unknown
 Primary key fingerprint: 9B33 98F1 EA58 4C65 3DFB  15C8 D0FA 7317 E846 A826

     Ben Okafor <ben@example.org>

This key is due to expire on 2029-10-28.

The signature will be marked as non-exportable.
$ gpg -k ben@example.org
gpg: checking the trustdb
gpg: marginals needed: 3  completes needed: 1  trust model: pgp
gpg: depth: 0  valid:   1  signed:   1  trust: 0-, 0q, 0n, 0m, 0f, 1u
gpg: depth: 1  valid:   1  signed:   0  trust: 1-, 0q, 0n, 0m, 0f, 0u
gpg: next trustdb check due at 2028-10-28
pub   ed25519 2026-10-29 [SC] [expires: 2029-10-28]
      9B3398F1EA584C653DFB15C8D0FA7317E846A826
uid           [  full  ] Ben Okafor <ben@example.org>
sub   cv25519 2026-10-29 [E]
```

`[  full  ]`: a key you trust ultimately, your own, signed Ben's, so Ben's key is valid. The trust database's lines said how: `depth: 0` is your own keys, `1u`, one trusted ultimately, `signed: 1`, which signed one key; `depth: 1` is the keys they signed. **`--check-sigs`** lists the signatures on a key and checks each:

```console runnable
$ gpg --check-sigs ben@example.org
pub   ed25519 2026-10-29 [SC] [expires: 2029-10-28]
      9B3398F1EA584C653DFB15C8D0FA7317E846A826
uid           [  full  ] Ben Okafor <ben@example.org>
sig!3        D0FA7317E846A826 2026-10-29  [self-signature]
sig!  L      A6B8FB959EC01FA9 2026-10-29  Learner Lab <learner@work.example>
sub   cv25519 2026-10-29 [E]
sig!         D0FA7317E846A826 2026-10-29  [self-signature]

gpg: 3 good signatures
```

`sig!` is a signature that checked. `3` is the self-signature's level; `L` marks yours as local. gpg will now encrypt to Ben without a warning, and say `Good signature` on Ben's files without `This key is not certified with a trusted signature!`.

## Ownertrust

Checking the fingerprint of everyone you deal with does not scale. The **web of trust** lets others do it for you: if you trust Ben to check keys carefully, a key Ben signed is good enough for you. That is **ownertrust**, how far you trust the owner of a key to certify others, and it is a separate thing from validity, whether the key is really theirs.

Chen sends Ben a key, Ben checks it and signs it, and passes it on:

```console runnable
$ mkdir -m 700 chen; gpg --homedir chen --batch --pinentry-mode loopback --passphrase '' --quick-gen-key 'Chen Wei <chen@example.org>' 2>/dev/null; gpg --homedir chen --export -a chen@example.org > chen.asc
$ gpg --homedir ben --import chen.asc 2>/dev/null; C=$(gpg --homedir ben -k --with-colons chen@example.org 2>/dev/null | awk -F: '/^fpr/ {print $10; exit}')
$ gpg --homedir ben --batch --yes --quick-sign-key $C 2>/dev/null; gpg --homedir ben --export -a chen@example.org > chen-signed.asc

pub  ed25519/612D0B291D2C91A6
     created: 2026-10-29  expires: 2029-10-28  usage: SC
     trust: unknown       validity: unknown
 Primary key fingerprint: 40BF 828C 93EB B4BE 53A9  D271 612D 0B29 1D2C 91A6

     Chen Wei <chen@example.org>

This key is due to expire on 2029-10-28.
$ gpg --import chen-signed.asc; gpg -k chen@example.org
gpg: key 612D0B291D2C91A6: public key "Chen Wei <chen@example.org>" imported
gpg: Total number processed: 1
gpg:               imported: 1
gpg: marginals needed: 3  completes needed: 1  trust model: pgp
gpg: depth: 0  valid:   1  signed:   1  trust: 0-, 0q, 0n, 0m, 0f, 1u
gpg: depth: 1  valid:   1  signed:   1  trust: 1-, 0q, 0n, 0m, 0f, 0u
gpg: next trustdb check due at 2028-10-28
pub   ed25519 2026-10-29 [SC] [expires: 2029-10-28]
      40BF828C93EBB4BE53A9D271612D0B291D2C91A6
uid           [  undef ] Chen Wei <chen@example.org>
sub   cv25519 2026-10-29 [E]
```

`[  undef ]`: Ben's signature is there, and Ben's key is valid, but you have not said whether Ben's signatures count. **`gpg --edit-key KEY`** opens gpg's own prompt, `gpg>`, with a command for every change to a key; **`trust`**, given on the command line, runs at once:

```console runnable
$ gpg --edit-key ben@example.org trust
gpg (GnuPG) 2.4.8; Copyright (C) 2025 g10 Code GmbH
This is free software: you are free to change and redistribute it.
There is NO WARRANTY, to the extent permitted by law.


pub  ed25519/D0FA7317E846A826
     created: 2026-10-29  expires: 2029-10-28  usage: SC
     trust: unknown       validity: full
sub  cv25519/43A18DA2A39B7849
     created: 2026-10-29  expires: never       usage: E
[  full  ] (1). Ben Okafor <ben@example.org>

pub  ed25519/D0FA7317E846A826
     created: 2026-10-29  expires: 2029-10-28  usage: SC
     trust: unknown       validity: full
sub  cv25519/43A18DA2A39B7849
     created: 2026-10-29  expires: never       usage: E
[  full  ] (1). Ben Okafor <ben@example.org>

Please decide how far you trust this user to correctly verify other users' keys
(by looking at passports, checking fingerprints from different sources, etc.)

  1 = I don't know or won't say
  2 = I do NOT trust
  3 = I trust marginally
  4 = I trust fully
  5 = I trust ultimately
  m = back to the main menu

Your decision? 4

pub  ed25519/D0FA7317E846A826
     created: 2026-10-29  expires: 2029-10-28  usage: SC
     trust: full          validity: full
sub  cv25519/43A18DA2A39B7849
     created: 2026-10-29  expires: never       usage: E
[  full  ] (1). Ben Okafor <ben@example.org>
Please note that the shown key validity is not necessarily correct
unless you restart the program.

gpg> quit
```

`4`, fully, and `quit` left the prompt. `trust: full` is Ben's ownertrust now; the key's `validity` is still the full that your signature gave it. Now Chen:

```console runnable
$ gpg -k chen@example.org
gpg: checking the trustdb
gpg: marginals needed: 3  completes needed: 1  trust model: pgp
gpg: depth: 0  valid:   1  signed:   1  trust: 0-, 0q, 0n, 0m, 0f, 1u
gpg: depth: 1  valid:   1  signed:   1  trust: 0-, 0q, 0n, 0m, 1f, 0u
gpg: depth: 2  valid:   1  signed:   0  trust: 1-, 0q, 0n, 0m, 0f, 0u
gpg: next trustdb check due at 2028-10-28
pub   ed25519 2026-10-29 [SC] [expires: 2029-10-28]
      40BF828C93EBB4BE53A9D271612D0B291D2C91A6
uid           [  full  ] Chen Wei <chen@example.org>
sub   cv25519 2026-10-29 [E]
```

`[  full  ]`, without your checking Chen's fingerprint. `depth: 1` now counts `1f`, Ben's key, trusted fully, and `depth: 2` is the key Ben signed. The rule is the trust database's first line: `completes needed: 1`, one signature from a key you trust fully, or `marginals needed: 3`, three from keys you trust marginally. Ownertrust is private: it is in `trustdb.gpg`, never in an exported key. **`--export-ownertrust`** saves it, and **`--import-ownertrust`** reads it back, as `FINGERPRINT:VALUE:` lines, where 5 is full and 6 ultimate:

```console runnable
$ gpg --export-ownertrust
# List of assigned trustvalues, created Thu Oct 29 20:32:28 2026 UTC
# (Use "gpg --import-ownertrust" to restore them)
0B0C00393FFF5D099F41B510A6B8FB959EC01FA9:6:
9B3398F1EA584C653DFB15C8D0FA7317E846A826:5:
```

A script sets Ben's with `echo "$B:5:" | gpg --import-ownertrust`.

## Revoking a key

A key whose private key was stolen, or lost with its passphrase, must be **revoked**: a revocation, signed by the key itself, tells everyone who imports it to stop using the key. A stolen key could sign anything until then, and a lost one cannot sign its own revocation. That is why gpg wrote a revocation certificate when it made the key, in advance. An old key, made the script's way:

```console runnable
$ gpg --batch --pinentry-mode loopback --passphrase '' --quick-gen-key 'Old Builder <old@lab.example>' ed25519 sign 1y 2>&1 | tail -n 1
gpg: revocation certificate stored as '/home/learner/.gnupg/openpgp-revocs.d/B3052B5334BBDBFE4E8CA91EF8D41AC4AFBDFA17.rev'
$ O=$(gpg -k --with-colons old@lab.example | awk -F: '/^fpr/ {print $10; exit}'); grep -B 4 'BEGIN' ~/.gnupg/openpgp-revocs.d/$O.rev
gpg: checking the trustdb
gpg: marginals needed: 3  completes needed: 1  trust model: pgp
gpg: depth: 0  valid:   2  signed:   1  trust: 0-, 0q, 0n, 0m, 0f, 2u
gpg: depth: 1  valid:   1  signed:   1  trust: 0-, 0q, 0n, 0m, 1f, 0u
gpg: depth: 2  valid:   1  signed:   0  trust: 1-, 0q, 0n, 0m, 0f, 0u
gpg: next trustdb check due at 2027-10-29
To avoid an accidental use of this file, a colon has been inserted
before the 5 dashes below.  Remove this colon with a text editor
before importing and publishing this revocation certificate.

:-----BEGIN PGP PUBLIC KEY BLOCK-----
```

So it cannot revoke a key by accident, the certificate's first line starts with a colon, and gpg finds nothing to import until it is gone. `sed 's/^:-----/-----/'` removes it, into a copy:

```console runnable
$ sed 's/^:-----/-----/' ~/.gnupg/openpgp-revocs.d/$O.rev > old.rev; gpg --import old.rev
gpg: key F8D41AC4AFBDFA17: "Old Builder <old@lab.example>" revocation certificate imported
gpg: Total number processed: 1
gpg:    new key revocations: 1
gpg: marginals needed: 3  completes needed: 1  trust model: pgp
gpg: depth: 0  valid:   2  signed:   1  trust: 0-, 0q, 0n, 0m, 0f, 2u
gpg: depth: 1  valid:   1  signed:   1  trust: 0-, 0q, 0n, 0m, 1f, 0u
gpg: depth: 2  valid:   1  signed:   0  trust: 1-, 0q, 0n, 0m, 0f, 0u
gpg: next trustdb check due at 2027-10-29
$ gpg -k old@lab.example
pub   ed25519 2026-10-29 [SC] [revoked: 2026-10-29]
      B3052B5334BBDBFE4E8CA91EF8D41AC4AFBDFA17
uid           [ revoked] Old Builder <old@lab.example>
```

`[revoked: …]`, and the user ID is `[ revoked]`. The revocation reaches others only with the key: export it, `gpg --export -a old@lab.example`, and publish it where the key was published. A revocation cannot be taken back. While you still have the private key, **`gpg --generate-revocation KEY`** makes a new certificate with a reason, such as *key has been compromised* or *key is superseded*, after asking for it.

## Keyservers and dirmngr

A **keyserver** publishes keys. gpg itself does not touch the network: it asks **`dirmngr`**, which it starts when needed. **`--recv-keys FINGERPRINT`** fetches a key; here the key that signs Ubuntu's ISO checksums, from *Hashes and checksums*, from Ubuntu's keyserver:

```console runnable
$ gpg --keyserver hkps://keyserver.ubuntu.com --recv-keys 843938DF228D22F7B3742BC0D94AA3F0EFE21092
gpg: key D94AA3F0EFE21092: public key "Ubuntu CD Image Automatic Signing Key (2012) <cdimage@ubuntu.com>" imported
gpg: Total number processed: 1
gpg:               imported: 1
$ gpg -k 843938DF228D22F7B3742BC0D94AA3F0EFE21092
pub   rsa4096 2012-05-11 [SC]
      843938DF228D22F7B3742BC0D94AA3F0EFE21092
uid           [ unknown] Ubuntu CD Image Automatic Signing Key (2012) <cdimage@ubuntu.com>
```

A keyserver checks nothing: `[ unknown]`, until you check the fingerprint somewhere else, here Ubuntu's own pages. Ask for a key by its full fingerprint: the 8- and 16-digit **key IDs**, the end of the fingerprint, such as `D94AA3F0EFE21092`, are short enough to forge, and people have. `hkps://keys.openpgp.org` is another keyserver, which publishes a user ID only after its owner confirms the address by email; without that, gpg skips the key, `contains no user ID`. **`--send-keys`** publishes yours, **`--refresh-keys`** fetches new signatures and revocations for every key you have, and **`--locate-keys EMAIL`** finds a key from the email address, on the domain's own web server. Instead of `--keyserver` every time, a `keyserver` line goes in `~/.gnupg/dirmngr.conf`.

**`dirmngr-client`** talks to `dirmngr` directly; **`--ping`** checks that it runs:

```console runnable
$ dirmngr-client --ping
dirmngr-client: a dirmngr daemon is up and running
```

## The agent and pinentry

The agent cached your passphrase when `--quick-add-uid` asked for it, and `--quick-lsign-key` did not ask:

```console runnable
$ gpg-connect-agent 'keyinfo --list' /bye
S KEYINFO C2BC3299D0D0D6DE7F143F7FE4F37F034B8AACAE D - - - C - - -
S KEYINFO 59278E7DBBA4C037EB015CA70F50FCC5A4F44E37 D - - - P - - -
S KEYINFO CCDF9C48C4D0A560C05813B51D647C9DAAA02509 D - - 1 P - - -
S KEYINFO 5F8F785F1C27274D23BE103D1D396E951EE80CC4 D - - - P - - -
OK
$ gpgconf --reload gpg-agent; gpg-connect-agent 'keyinfo --list' /bye
S KEYINFO C2BC3299D0D0D6DE7F143F7FE4F37F034B8AACAE D - - - C - - -
S KEYINFO 59278E7DBBA4C037EB015CA70F50FCC5A4F44E37 D - - - P - - -
S KEYINFO CCDF9C48C4D0A560C05813B51D647C9DAAA02509 D - - - P - - -
S KEYINFO 5F8F785F1C27274D23BE103D1D396E951EE80CC4 D - - - P - - -
OK
```

The `1` before `P`, on `CCDF…`, your primary key's keygrip, is its cached passphrase, and the reload forgot it. `C2BC…`, stored in the clear, is Old Builder's key, made with an empty passphrase, and `5927…` the signing subkey. Which program asks is a symbolic link chosen by `update-alternatives`, `pinentry-curses` in a terminal, or a setting, **`pinentry-program`**, in `~/.gnupg/gpg-agent.conf`:

```console runnable
$ ls -l /usr/bin/pinentry /etc/alternatives/pinentry
lrwxrwxrwx 1 root root 24 Oct 31  2025 /etc/alternatives/pinentry -> /usr/bin/pinentry-curses
lrwxrwxrwx 1 root root 26 Oct 31  2025 /usr/bin/pinentry -> /etc/alternatives/pinentry
```

gpg tells the agent which terminal it runs in from the variable **`GPG_TTY`**. Where `pinentry` appears in the wrong terminal, or fails with `Inappropriate ioctl for device`, gpg-agent's manual asks for `export GPG_TTY=$(tty)` in `~/.bashrc`.

## gpgsm

**`gpgsm`** is gpg's counterpart for **X.509** certificates, the kind TLS uses, and S/MIME email, in the same keybox. It trusts a certificate because a certificate authority you trust signed it, not through a web of trust; *TLS and certificates* covers them. A certificate made with `openssl req`, imported and listed:

```console runnable
$ openssl req -x509 -newkey ed25519 -nodes -keyout lab-ca.key -out lab-ca.pem -days 30 -subj '/CN=Lab CA' 2>/dev/null
$ gpgsm --import lab-ca.pem; gpgsm -k
gpgsm: total number processed: 1
gpgsm:               imported: 1
/home/learner/.gnupg/pubring.kbx
--------------------------------
           ID: 0x09038119
          S/N: 1703D8D01398F0952C0DF063A052FFD99FBC1332
        (dec): 131392577023086921334608965572909711379834606386
       Issuer: /CN=Lab CA
      Subject: /CN=Lab CA
     validity: 2026-10-29 20:32:30 through 2026-11-28 20:32:30
     key type: ed25519
 chain length: unlimited
     sha1 fpr: F6:C9:32:8B:0A:F6:83:6A:D9:03:40:E4:D4:3C:C2:3C:09:03:81:19
     sha2 fpr: 33:EA:12:63:A4:01:25:E4:72:39:97:32:0F:AB:91:CD:A7:50:83:D4:F0:11:00:63:EB:29:BC:BE:A7:4B:E1:CE
```

## Mistakes

- **Trusting a key because of the name on it.** A user ID is a claim. The fingerprint, checked with its owner, is the proof; then sign the key.
- **Naming keys by short key ID.** `D94AA3F0EFE21092` can be forged; the 40-digit fingerprint cannot.
- **Mixing up validity and ownertrust.** Validity: the key is theirs. Ownertrust: their signatures on others' keys count. Fully trusting someone's ownertrust does not make their own key valid.
- **Losing the revocation certificate with the private key.** Then nothing can revoke the key. Keep a copy of `openpgp-revocs.d` and the secret export offline.
- **Importing the revocation certificate by mistake.** It cannot be taken back; that is what the colon is for.
- **Letting a key expire unnoticed.** Extend it with `--quick-set-expire`, for the subkeys too, and publish the key again: others see the new date only when they refresh.
- **Giving away `--export-secret-keys`.** That file is the private keys. The one to give is `--export`.

## Check yourself

```quiz
id: gk-usage
question: "`gpg -k` shows `pub ed25519 [SC]` and `sub cv25519 [E]`. What does the subkey do?"
options:
  - text: "It encrypts: files encrypted to this key are encrypted to the subkey, and the primary key signs and certifies"
    correct: true
  - "It signs files, while the primary key encrypts"
  - "It certifies other people's keys"
  - "It is a backup of the primary key"
explain: "`S` signs, `C` certifies, `E` encrypts and `A` authenticates. Ed25519 cannot encrypt, so encryption gets a Curve25519 subkey of its own."
```

```quiz
id: gk-validity
question: "You imported Dana's key and fully trust Dana's ownertrust, but `gpg -k` still shows Dana's user ID as `[ unknown]`. Why?"
options:
  - text: "Ownertrust says Dana's signatures on others' keys count; Dana's own key becomes valid only when a key you trust signs it, such as yours after you check the fingerprint with Dana"
    correct: true
  - "gpg needs to be restarted"
  - "Dana's key has expired"
  - "Ownertrust only works with keys from a keyserver"
explain: "Validity and ownertrust are separate. Check the fingerprint with Dana and `gpg --quick-lsign-key` the key."
```

```quiz
id: gk-revcert
question: "Your laptop with your private key was stolen, and you do not remember the passphrase of your backup. What revokes the key?"
options:
  - text: "The revocation certificate gpg wrote when it made the key, imported and then published with the key"
    correct: true
  - "Deleting the key from your keybox"
  - "Letting it expire"
  - "`gpg --generate-revocation`, which needs no private key"
explain: "A revocation is signed by the key itself; made in advance, the certificate needs no private key when the day comes. Deleting the key changes only your own keybox."
```

```quiz
id: gk-lsign
question: "What is the difference between `gpg --quick-lsign-key` and `gpg --quick-sign-key`?"
options:
  - text: "The local signature stays in your keybox; the other is exported with the key, for others to see"
    correct: true
  - "lsign signs with a subkey, sign with the primary key"
  - "lsign makes the key valid for one day"
  - "There is none: lsign is the old name"
explain: "Both make the key valid for you. Only an exportable certification adds to the web of trust."
```

```quiz
id: gk-keyserver
question: "A key fetched with `gpg --recv-keys` shows `[ unknown]`. What should you do before relying on it?"
options:
  - text: "Compare its fingerprint with one from the owner, through another channel, and then sign it"
    correct: true
  - "Nothing: the keyserver checked it"
  - "Fetch it a second time from the same keyserver"
  - "Set its ownertrust to ultimate"
explain: "A keyserver hands out whatever was uploaded to it. Ultimate ownertrust is for your own keys only."
```

```command
id: gk-export-cmd
question: "Write Ben's public key, `ben@example.org`, as text, to `ben.asc`."
accept:
  - "gpg --export -a ben@example.org > ben.asc"
  - "gpg -a --export ben@example.org > ben.asc"
  - "gpg --armor --export ben@example.org > ben.asc"
  - "gpg --export --armor ben@example.org > ben.asc"
  - "gpg -a -o ben.asc --export ben@example.org"
  - "gpg --armor --output ben.asc --export ben@example.org"
pattern: '^gpg(?=.* (-a|--armor)( |$))(?=.* --export( |$))( -a| --armor| --export| (-o ?|--output[= ])ben\.asc)+ ben@example\.org( > ?ben\.asc)?$'
explain: "`--export` writes the public key, `-a` as text; `>` or `-o` names the file. `--export-secret-keys` would write the private key."
```

## Practice

```task
id: gk-make
title: A signing key for the build
goal: |
  Make an OpenPGP key for `Lab Builder <builder@lab.example>`: an Ed25519 primary key that only signs, with no encryption subkey, and expires in one year. Give it any passphrase you like, or none. Then write its public key, as text, to `~/lab/cryptography/gpg-keys/builder.asc`.
setup: |
  mkdir -p /home/learner/lab/cryptography/gpg-keys && rm -f /home/learner/lab/cryptography/gpg-keys/builder.asc
  for f in $(gpg -k --with-colons builder@lab.example 2>/dev/null | awk -F: '/^pub/ {p=1} /^fpr/ && p {print $10; p=0}'); do gpg --batch --yes --delete-secret-and-public-key $f 2>/dev/null; done
hints:
  - '`gpg --quick-gen-key USER-ID ALGO USAGE EXPIRY` takes the three after the user ID: `ed25519 sign 1y`.'
  - '`gpg --export -a builder@lab.example > FILE` writes the public key as text.'
checks:
  - name: there is one key for builder@lab.example, an Ed25519 key that only signs, with its private key
    run: |
      n=$(gpg -K --with-colons builder@lab.example 2>/dev/null | grep -c '^sec'); l=$(gpg -k --with-colons builder@lab.example 2>/dev/null | grep '^pub'); if [ "$n" != 1 ]; then echo "$n keys with a private key"; else echo "$l" | awk -F: '{print "algorithm " $4 " uses " $12}'; fi
    expect: algorithm 22 uses scSC
  - name: it expires in a year
    run: |
      gpg -k --with-colons builder@lab.example 2>/dev/null | awk -F: '/^pub/ {d = ($7 - $6) / 86400; if ($7 == "") print "no expiry"; else if (d > 360 && d < 370) print "a year"; else print d " days"; exit}'
    expect: a year
  - name: builder.asc holds that public key
    run: |
      f=/home/learner/lab/cryptography/gpg-keys/builder.asc; if [ ! -f "$f" ]; then echo "no builder.asc"; elif ! head -n 1 "$f" | grep -q 'BEGIN PGP PUBLIC KEY BLOCK'; then echo "builder.asc is not a public key as text"; else a=$(gpg --show-keys --with-colons "$f" 2>/dev/null | awk -F: '/^fpr/ {print $10; exit}'); b=$(gpg -k --with-colons builder@lab.example 2>/dev/null | awk -F: '/^fpr/ {print $10; exit}'); if [ -n "$a" ] && [ "$a" = "$b" ]; then echo "the builder key"; else echo "another key"; fi; fi
    expect: the builder key
solution: |
  gpg --batch --pinentry-mode loopback --passphrase '' --quick-gen-key 'Lab Builder <builder@lab.example>' ed25519 sign 1y && gpg --export -a builder@lab.example > ~/lab/cryptography/gpg-keys/builder.asc
```

```task
id: gk-trust
title: The right key for Dana
goal: |
  `~/lab/cryptography/gpg-keys/inbox` holds two keys that both say `Dana Moreau <dana@example.org>`: `dana-1.asc` and `dana-2.asc`. Dana read you the fingerprint over the phone, and you wrote it in `fingerprint.txt`. Import only Dana's real key, make it valid with a local signature from your own key, and, since Dana checks keys carefully, trust Dana fully to certify others.
setup: |
  d=/home/learner/lab/cryptography/gpg-keys
  mkdir -p $d && cd $d && rm -rf inbox && mkdir inbox
  gpg -K --with-colons 2>/dev/null | grep -q '^sec' || gpg --batch --pinentry-mode loopback --passphrase '' --quick-gen-key 'Learner Lab <learner@lab.example>' 2>/dev/null
  for f in $(gpg -k --with-colons dana@example.org 2>/dev/null | awk -F: '/^pub/ {p=1} /^fpr/ && p {print $10; p=0}'); do gpg --batch --yes --delete-keys $f 2>/dev/null; done
  t=$(mktemp -d); for n in 1 2; do mkdir -m 700 $t/$n && gpg --homedir $t/$n --batch --pinentry-mode loopback --passphrase '' --quick-gen-key 'Dana Moreau <dana@example.org>' 2>/dev/null && gpg --homedir $t/$n --export -a dana@example.org > inbox/dana-$n.asc; done
  r=$(shuf -n 1 -e 1 2); gpg --homedir $t/$r --fingerprint dana@example.org | sed -n 2p | sed 's/^ *//' > inbox/fingerprint.txt
  for n in 1 2; do gpgconf --homedir $t/$n --kill gpg-agent; done; rm -rf $t
hints:
  - '`gpg --show-keys inbox/dana-1.asc` lists the key in a file without importing it; compare its fingerprint, without the spaces, with `fingerprint.txt`.'
  - 'Import the matching file with `gpg --import`, then `gpg --quick-lsign-key FINGERPRINT`.'
  - '`gpg --edit-key dana@example.org trust` asks how far you trust Dana: 4 is fully. `echo FINGERPRINT:5: | gpg --import-ownertrust` does the same without asking.'
checks:
  - name: the keybox holds one key for dana@example.org, the one in fingerprint.txt
    run: |
      w=$(tr -d ' \n' < /home/learner/lab/cryptography/gpg-keys/inbox/fingerprint.txt); h=$(gpg -k --with-colons dana@example.org 2>/dev/null | awk -F: '/^pub/ {p=1} /^fpr/ && p {print $10; p=0}'); n=$(echo "$h" | grep -c .); if [ "$n" != 1 ]; then echo "$n keys for dana@example.org"; elif [ "$h" = "$w" ]; then echo "the real key"; else echo "the wrong key"; fi
    expect: the real key
  - name: Dana's key is valid
    run: |
      gpg -k --with-colons dana@example.org 2>/dev/null | awk -F: '/^uid/ {print "validity " $2; exit}'
    expect: validity f
  - name: Dana's ownertrust is full
    run: |
      w=$(tr -d ' \n' < /home/learner/lab/cryptography/gpg-keys/inbox/fingerprint.txt); v=$(gpg --export-ownertrust 2>/dev/null | awk -F: -v w="$w" '$1 == w {print $2}'); echo "ownertrust ${v:-none}"
    expect: ownertrust 5
solution: |
  cd ~/lab/cryptography/gpg-keys/inbox && w=$(tr -d ' ' < fingerprint.txt) && for n in 1 2; do f=$(gpg --show-keys --with-colons dana-$n.asc | awk -F: '/^fpr/ {print $10; exit}'); [ "$f" = "$w" ] && gpg --import dana-$n.asc; done; gpg --quick-lsign-key $w && echo "$w:5:" | gpg --import-ownertrust
```

```task
id: gk-revoke
title: Withdraw the old key
goal: |
  The private key of `Old Release <release@lab.example>` was on a laptop that was stolen. Its revocation certificate, as gpg wrote it, is in `~/lab/cryptography/gpg-keys/release.rev`. Revoke the key in your keybox, and write the revoked public key, as text, to `~/lab/cryptography/gpg-keys/release-revoked.asc`, ready to publish.
setup: |
  d=/home/learner/lab/cryptography/gpg-keys
  mkdir -p $d && cd $d && rm -f release.rev release-revoked.asc
  for f in $(gpg -k --with-colons release@lab.example 2>/dev/null | awk -F: '/^pub/ {p=1} /^fpr/ && p {print $10; p=0}'); do gpg --batch --yes --delete-secret-and-public-key $f 2>/dev/null; done
  gpg --batch --pinentry-mode loopback --passphrase '' --quick-gen-key 'Old Release <release@lab.example>' ed25519 sign 2y 2>/dev/null
  f=$(gpg -k --with-colons release@lab.example | awk -F: '/^fpr/ {print $10; exit}'); cp /home/learner/.gnupg/openpgp-revocs.d/$f.rev release.rev
hints:
  - '`gpg --import release.rev` finds nothing: look at the line with `BEGIN` in it.'
  - '`sed ''s/^:-----/-----/'' release.rev | gpg --import` imports it without the colon.'
  - '`gpg --export -a release@lab.example > release-revoked.asc` writes the key with its revocation.'
checks:
  - name: the key is revoked in the keybox
    run: |
      gpg -k --with-colons release@lab.example 2>/dev/null | awk -F: '/^pub/ {print ($2 == "r" ? "revoked" : "not revoked"); exit}'
    expect: revoked
  - name: release-revoked.asc holds the revoked key
    run: |
      f=/home/learner/lab/cryptography/gpg-keys/release-revoked.asc; if [ ! -f "$f" ]; then echo "no release-revoked.asc"; elif ! head -n 1 "$f" | grep -q 'BEGIN PGP PUBLIC KEY BLOCK'; then echo "not a public key as text"; else a=$(gpg --show-keys --with-colons "$f" 2>/dev/null | awk -F: '/^pub/ {print $2}'); b=$(gpg --show-keys --with-colons "$f" 2>/dev/null | awk -F: '/^fpr/ {print $10; exit}'); c=$(gpg -k --with-colons release@lab.example 2>/dev/null | awk -F: '/^fpr/ {print $10; exit}'); if [ "$b" != "$c" ]; then echo "another key"; elif [ "$a" = r ]; then echo "the revoked key"; else echo "the key, not revoked"; fi; fi
    expect: the revoked key
solution: |
  cd ~/lab/cryptography/gpg-keys && sed 's/^:-----/-----/' release.rev | gpg --import && gpg --export -a release@lab.example > release-revoked.asc
```
