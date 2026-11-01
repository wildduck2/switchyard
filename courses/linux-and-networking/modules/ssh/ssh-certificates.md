---
id: ssh-certificates
title: "SSH certificates"
summary: "Trust that scales past `authorized_keys` and `known_hosts`: a user CA made with `ssh-keygen`, a user key signed with `-s`, `-I`, `-n` and `-V`, read with `ssh-keygen -L`, trusted by `sshd` with `TrustedUserCAKeys`, principals that decide which accounts it opens, a certificate that has expired, revocation with a KRL and `RevokedKeys`, then a host CA, a host certificate in `HostCertificate`, and `@cert-authority` in `known_hosts` so that no client is ever asked about a host key."
minutes: 50
objectives:
  - Make a certificate authority key, and sign a user key with an ID, principals and a validity period
  - Read a certificate with `ssh-keygen -L`
  - Make `sshd` trust a user CA with `TrustedUserCAKeys`, and say which accounts a certificate can open
  - Revoke a certificate with a KRL and `RevokedKeys`
  - Sign a host key, serve it with `HostCertificate`, and trust the host CA with `@cert-authority`
sources:
  - title: "ssh-keygen(1): Certificates"
    url: https://manpages.ubuntu.com/manpages/resolute/man1/ssh-keygen.1.html
  - title: "sshd_config(5)"
    url: https://manpages.ubuntu.com/manpages/resolute/man5/sshd_config.5.html
  - title: "sshd(8): SSH_KNOWN_HOSTS file format"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/sshd.8.html
  - title: "SSH Certificate Format (draft-miller-ssh-cert)"
    url: https://datatracker.ietf.org/doc/draft-miller-ssh-cert/
resources:
  - title: "OpenSSH Cookbook: Certificate-based authentication"
    url: https://en.wikibooks.org/wiki/OpenSSH/Cookbook/Certificate-based_Authentication
    kind: guide
    note: "User and host certificates end to end, with `AuthorizedPrincipalsFile` for principals that are not account names."
  - title: "OpenSSH PROTOCOL.krl"
    url: https://cvsweb.openbsd.org/src/usr.bin/ssh/PROTOCOL.krl?annotate=HEAD
    kind: spec
    note: "The key revocation list format that `ssh-keygen -k` writes and `RevokedKeys` reads."
  - title: "Smallstep: SSH certificates"
    url: https://smallstep.com/blog/use-ssh-certificates/
    kind: article
    note: "Why organisations move from keys to short-lived certificates, and what signing them automatically looks like."
---

## Keys do not scale

Keys work for a few machines. For a hundred, every new user's public key goes into `authorized_keys` on every server they need, and comes out of each when they leave, and every server's host key goes into every client's `known_hosts`, or every client types `yes`. A **certificate authority** (CA) replaces both lists with one key that is trusted: a public key signed by the CA's private key becomes a **certificate**, and a server that trusts the CA accepts any certificate it signed, for the accounts it names and for the time it says. *TLS and certificates* in [[tls-and-certificates]] is the same idea for TLS, with simpler certificates here: no chains, no X.509, just a key, a signature and a few fields.

Start both machines, and on `lab1`, which plays the CA here, make your key and a **user CA**, an ordinary key pair kept for signing; a real CA's private key has a strong passphrase, or lives in a hardware token or a secrets service, and never on a machine people log in to:

```console runnable node=1
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/ssh-lab
```

```console runnable node=2
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/ssh-lab
```

```console runnable node=1
$ ssh-keygen -q -t ed25519 -N '' -f ~/.ssh/id_ed25519

$ mkdir ~/ca; ssh-keygen -q -t ed25519 -N '' -C 'lab user CA' -f ~/ca/user_ca

$ ls ~/ca
user_ca  user_ca.pub
```

## A user certificate

**`ssh-keygen -s CA`** signs a public key:

```console runnable node=1
$ ssh-keygen -s ~/ca/user_ca -I learner@lab1 -n learner,kim -V +1d -z 1 ~/.ssh/id_ed25519.pub
Signed user key /home/learner/.ssh/id_ed25519-cert.pub: id "learner@lab1" serial 1 for learner,kim valid from 2026-11-01T07:02:00 to 2026-11-02T07:03:18

$ ls ~/.ssh
id_ed25519  id_ed25519-cert.pub  id_ed25519.pub
```

- **`-I`** is the **key ID**, a name for the certificate that the server writes to its log at every login, so it should say who it is for.
- **`-n`** lists the **principals**, the accounts it may open: `learner` and `kim`, not `alex`.
- **`-V`** is the validity, for one day here, from a minute before now, rounded down to the minute, which allows for a server whose clock runs a little behind; `-V -1h:+8h` or `-V 20261101:20261201` give both ends.
- **`-z`** is a serial number, for revoking it later.

The certificate is `id_ed25519-cert.pub`, beside the key, which is where `ssh` looks for it: a key's certificate is offered with it, with no option. **`ssh-keygen -L`** reads it:

```console runnable node=1
$ ssh-keygen -L -f ~/.ssh/id_ed25519-cert.pub
/home/learner/.ssh/id_ed25519-cert.pub:
        Type: ssh-ed25519-cert-v01@openssh.com user certificate
        Public key: ED25519-CERT SHA256:Yxb7rkLIgnJKxANcFxzavKOgE3O6Z0sS5WTYcKn/64k
        Signing CA: ED25519 SHA256:+eCpF532z0mi+bFz1eaGv+YZ8Q5BOX0HIhFMLCfqP5Q (using ssh-ed25519)
        Key ID: "learner@lab1"
        Serial: 1
        Valid: from 2026-11-01T07:02:00 to 2026-11-02T07:03:18
        Principals:
                learner
                kim
        Critical Options: (none)
        Extensions:
                permit-X11-forwarding
                permit-agent-forwarding
                permit-port-forwarding
                permit-pty
                permit-user-rc
```

Beside the fields you set: the CA's fingerprint, under `Signing CA`; **critical options**, none here, which limit it, such as `force-command` or `source-address`, given with `-O`; and **extensions**, which allow things, the five a certificate gets by default, `permit-pty` for a terminal among them. `-O clear` drops them all, and `-O permit-pty` gives one back.

## Trusting the CA

The server needs the CA's **public** key, and **`TrustedUserCAKeys`** naming it. Copy it to `lab2`, with the password, since no key or certificate of yours works there yet:

```console runnable node=1
$ scp -o StrictHostKeyChecking=accept-new ~/ca/user_ca.pub lab2:
Warning: Permanently added 'lab2' (ED25519) to the list of known hosts.
learner@lab2's password:
user_ca.pub                                                                                                                   100%   93   804.3KB/s   00:00
```

```console runnable node=2
$ sudo cp ~/user_ca.pub /etc/ssh/user_ca.pub

$ echo 'TrustedUserCAKeys /etc/ssh/user_ca.pub' | sudo tee /etc/ssh/sshd_config.d/20-ca.conf
TrustedUserCAKeys /etc/ssh/user_ca.pub

$ sudo sshd -t && sudo systemctl reload ssh

$ ls -a ~/.ssh
ls: cannot access '/home/learner/.ssh': No such file or directory
```

`lab2` has no `~/.ssh` for `learner` at all, so no `authorized_keys`, and the certificate logs in, as `learner` and as `kim`, but not as `alex`:

```console runnable node=1
$ ssh lab2 hostname
lab2

$ ssh -v lab2 true 2>&1 | grep -E 'Offering public key|Server accepts key|Authenticated to'
debug1: Offering public key: /home/learner/.ssh/id_ed25519 ED25519 SHA256:Yxb7rkLIgnJKxANcFxzavKOgE3O6Z0sS5WTYcKn/64k
debug1: Offering public key: /home/learner/.ssh/id_ed25519 ED25519-CERT SHA256:Yxb7rkLIgnJKxANcFxzavKOgE3O6Z0sS5WTYcKn/64k
debug1: Server accepts key: /home/learner/.ssh/id_ed25519 ED25519-CERT SHA256:Yxb7rkLIgnJKxANcFxzavKOgE3O6Z0sS5WTYcKn/64k
Authenticated to lab2 ([10.200.2.2]:22) using "publickey".

$ ssh kim@lab2 id -un
kim

$ ssh -o BatchMode=yes alex@lab2 true
alex@lab2: Permission denied (publickey,password).
```

`ssh` offered the plain key first, which `lab2` does not know, then the same key with its certificate, `ED25519-CERT`, which it accepted after checking three things: the CA's signature, that `kim` is a principal, and that now is inside the validity. Its journal has the key ID and the serial of every certificate that logged in, and the reason one was refused, here without the fingerprints:

```console runnable node=2
$ sudo journalctl -u ssh -o cat --no-pager | grep -E '^Accepted publickey|principal' | sed 's/ SHA256:[^ ]*//g'
Accepted publickey for learner from 10.200.1.2 port 55370 ssh2: ED25519-CERT ID learner@lab1 (serial 1) CA ED25519
Accepted publickey for learner from 10.200.1.2 port 55382 ssh2: ED25519-CERT ID learner@lab1 (serial 1) CA ED25519
Accepted publickey for kim from 10.200.1.2 port 55398 ssh2: ED25519-CERT ID learner@lab1 (serial 1) CA ED25519
error: Refusing certificate ID "learner@lab1" serial=1 signed by ED25519 CA Certificate invalid: name is not a listed principal
```

Principals are account names by default; **`AuthorizedPrincipalsFile`** lets each account list other principals it accepts instead, such as `dba` or `oncall`, so a certificate can name a role rather than every account.

## Expiry and revocation

A certificate stops working when its validity ends, with nothing to remove anywhere. Sign the key again, for a day that has passed:

```console runnable node=1
$ ssh-keygen -s ~/ca/user_ca -I learner@lab1 -n learner -V -2d:-1d -z 2 ~/.ssh/id_ed25519.pub
Signed user key /home/learner/.ssh/id_ed25519-cert.pub: id "learner@lab1" serial 2 for learner valid from 2026-10-30T07:03:21 to 2026-10-31T07:03:21

$ ssh -o BatchMode=yes lab2 true
learner@lab2: Permission denied (publickey,password).
```

That is why organisations sign certificates for hours, at each login, from a service that checks who you are first: nothing has to be taken back when someone leaves. A certificate that must stop before then is **revoked**: a **key revocation list** (KRL), made with `ssh-keygen -k`, lists certificates by serial or by key, and **`RevokedKeys`** points `sshd` at it. Sign a good one again, revoke it, and send the list to `lab2` while the certificate still works:

```console runnable node=1
$ ssh-keygen -s ~/ca/user_ca -I learner@lab1 -n learner -V +1d -z 3 ~/.ssh/id_ed25519.pub
Signed user key /home/learner/.ssh/id_ed25519-cert.pub: id "learner@lab1" serial 3 for learner valid from 2026-11-01T07:02:00 to 2026-11-02T07:03:21

$ ssh-keygen -k -f ~/ca/revoked.krl ~/.ssh/id_ed25519-cert.pub
Revoking from /home/learner/.ssh/id_ed25519-cert.pub

$ ssh-keygen -Q -f ~/ca/revoked.krl ~/.ssh/id_ed25519-cert.pub
/home/learner/.ssh/id_ed25519-cert.pub (learner@lab1): REVOKED

$ scp ~/ca/revoked.krl lab2:
revoked.krl                                                                                                                   100%  121   587.2KB/s   00:00
```

```console runnable node=2
$ sudo cp ~/revoked.krl /etc/ssh/revoked.krl

$ echo 'RevokedKeys /etc/ssh/revoked.krl' | sudo tee -a /etc/ssh/sshd_config.d/20-ca.conf
RevokedKeys /etc/ssh/revoked.krl

$ sudo sshd -t && sudo systemctl reload ssh
```

```console runnable node=1
$ ssh -o BatchMode=yes lab2 true
learner@lab2: Permission denied (publickey,password).
```

```console runnable node=2
$ sudo journalctl -u ssh -o cat --no-pager | grep -i revoked | tail -1 | sed 's/ SHA256:[^ ]*//g'
error: Authentication key ED25519-CERT revoked by file /etc/ssh/revoked.krl
```

If the file `RevokedKeys` names is missing or unreadable, `sshd` refuses every key, so a typo in its path locks out everyone with a key. A certificate given to `ssh-keygen -k` is listed by its CA and serial, not by its key, so the same key signed again with serial 4 is not covered:

```console runnable node=1
$ ssh-keygen -s ~/ca/user_ca -I learner@lab1 -n learner -V +1d -z 4 ~/.ssh/id_ed25519.pub
Signed user key /home/learner/.ssh/id_ed25519-cert.pub: id "learner@lab1" serial 4 for learner valid from 2026-11-01T07:02:00 to 2026-11-02T07:03:22

$ ssh lab2 hostname
lab2
```

## Host certificates

The other list is `known_hosts`. A **host CA**, a second CA key, signs each server's host key with **`-h`**, and clients trust the CA once, with no question for any server it signed. Fetch `lab2`'s host key, sign it for the names clients use, and send the certificate back:

```console runnable node=1
$ ssh-keygen -q -t ed25519 -N '' -C 'lab host CA' -f ~/ca/host_ca

$ scp lab2:/etc/ssh/ssh_host_ed25519_key.pub ~/lab2_host.pub
ssh_host_ed25519_key.pub                                                                                                      100%   92   233.9KB/s   00:00

$ ssh-keygen -s ~/ca/host_ca -I lab2 -h -n lab2,10.200.2.2 -V +52w ~/lab2_host.pub
Signed host key /home/learner/lab2_host-cert.pub: id "lab2" serial 0 for lab2,10.200.2.2 valid from 2026-11-01T07:02:00 to 2027-10-31T07:03:23

$ scp ~/lab2_host-cert.pub lab2:
lab2_host-cert.pub                                                                                                            100%  477     2.4MB/s   00:00
```

On `lab2`, **`HostCertificate`** makes `sshd` present the certificate with the key it signs:

```console runnable node=2
$ sudo cp ~/lab2_host-cert.pub /etc/ssh/ssh_host_ed25519_key-cert.pub

$ echo 'HostCertificate /etc/ssh/ssh_host_ed25519_key-cert.pub' | sudo tee /etc/ssh/sshd_config.d/30-hostcert.conf
HostCertificate /etc/ssh/ssh_host_ed25519_key-cert.pub

$ sudo sshd -t && sudo systemctl reload ssh
```

On `lab1`, replace `lab2`'s keys in `known_hosts` with one **`@cert-authority`** line: the names it covers, which can be patterns such as `*.example.com`, and the host CA's public key:

```console runnable node=1
$ ssh-keygen -R lab2 >/dev/null 2>&1; echo "@cert-authority lab2,10.200.2.2 $(cat ~/ca/host_ca.pub)" >> ~/.ssh/known_hosts

$ ssh -v -o StrictHostKeyChecking=yes lab2 true 2>&1 | grep -E 'Server host certificate|Host .* is known|Found CA key'
debug1: Server host certificate: ssh-ed25519-cert-v01@openssh.com SHA256:AvXrAxIqy2J7Dlai5MjPwcnEXWOg0ZzjwfIN16q8Ti4, serial 0 ID "lab2" CA ssh-ed25519 SHA256:6vQt8F6SB9w4xnnSsnDnZQDR5WLw48opBjt82jRF27w valid from 2026-11-01T07:02:00 to 2027-10-31T07:03:23
debug1: Host 'lab2' is known and matches the ED25519-CERT host certificate.
debug1: Found CA key in /home/learner/.ssh/known_hosts:1

$ ssh -o StrictHostKeyChecking=yes 10.200.2.2 hostname
lab2
```

`known_hosts` has no key of `lab2`'s, and `ssh` checked it with strict checking, by both names in the certificate, because the host CA signed it. A server rebuilt with new host keys needs a new certificate, and no client notices; for `/etc/ssh/ssh_known_hosts`, one `@cert-authority` line covers every server of the organisation. A certificate's host names are checked too: a name the certificate does not list falls back to ordinary `known_hosts` checking, and its question.

```console runnable node=1
$ exit
logout
```

```console runnable node=2
$ exit
logout
```

```mistakes
- **Putting the CA's private key on a server.** Whoever has it can log in as anyone, anywhere it is trusted; keep it offline, or in a token or a signing service.
- **`TrustedUserCAKeys` pointing at the CA's private key.** The server needs the `.pub` file only.
- **A certificate without the account in its principals.** `sshd` refuses it with `name is not a listed principal`; `-n` must name each account, or `AuthorizedPrincipalsFile` must list the principal.
- **Certificates valid for years.** Nothing takes them back but a KRL; sign for hours or days, and sign again.
- **A `RevokedKeys` path that does not exist.** `sshd` then refuses every key; check the path, and reload only after `sshd -t`.
- **Renaming the certificate away from its key.** `ssh` looks for `KEY-cert.pub` beside `KEY`; elsewhere, name it with `CertificateFile`.
- **A host certificate without `-h`.** It is a user certificate, which a client will not accept as a host's.
- **An `@cert-authority` line that does not cover the name typed.** `ssh` falls back to the host's key in `known_hosts`, and asks; list every name and address, or use a pattern.
```

```quiz
id: sc-why
question: "What do user certificates replace on a hundred servers?"
options:
  - text: "Each user's key in every server's `authorized_keys`: servers trust the CA instead"
    correct: true
  - "The users' private keys"
  - "`sshd_config`"
  - "The servers' host keys"
explain: "Each server needs only `TrustedUserCAKeys`; new users get certificates, and leaving users' certificates expire."
```

```quiz
id: sc-principals
question: "A certificate was signed with `-n deploy,kim`. Which accounts can it log in to on a server that trusts the CA, with no `AuthorizedPrincipalsFile`?"
options:
  - text: "`deploy` and `kim`"
    correct: true
  - "Any account"
  - "Only the account that signed it"
  - "Only `kim`, the last one named"
explain: "Principals are matched against the account name; others get `name is not a listed principal`."
```

```quiz
id: sc-file
question: "Your key is `~/.ssh/id_ed25519`. Where must its certificate be for `ssh` to offer it with no option?"
options:
  - text: "`~/.ssh/id_ed25519-cert.pub`"
    correct: true
  - "`~/.ssh/certificates/id_ed25519`"
  - "`~/.ssh/authorized_keys`"
  - "`/etc/ssh/id_ed25519-cert.pub`"
explain: "`ssh` looks for `KEY-cert.pub` beside each key; `CertificateFile` names one elsewhere."
```

```quiz
id: sc-trust-setting
question: "Which `sshd` setting makes a server accept user certificates signed by a CA?"
options:
  - text: "`TrustedUserCAKeys`, naming the CA's public key"
    correct: true
  - "`HostCertificate`"
  - "`AuthorizedKeysFile`"
  - "`@cert-authority` in `sshd_config`"
explain: "`HostCertificate` is the server's own certificate, and `@cert-authority` goes in a client's `known_hosts`."
```

```quiz
id: sc-read
question: "Which command shows a certificate's key ID, principals, validity and extensions?"
options:
  - text: "`ssh-keygen -L -f id_ed25519-cert.pub`"
    correct: true
  - "`ssh-keygen -l -f id_ed25519-cert.pub`"
  - "`openssl x509 -text -in id_ed25519-cert.pub`"
  - "`ssh -G id_ed25519-cert.pub`"
explain: "`-l` prints only a fingerprint, and SSH certificates are not X.509, so `openssl` cannot read them."
```

```quiz
id: sc-revoke
question: "A laptop with a certificate valid for another month is stolen. How do you stop the certificate before it expires?"
options:
  - text: "Add it to a KRL with `ssh-keygen -k`, and give the list to every server's `RevokedKeys`"
    correct: true
  - "Remove it from every `authorized_keys`"
  - "Delete the CA's public key"
  - "Change the user's password"
explain: "A certificate is in no `authorized_keys`; only revocation or expiry ends it, which is why short validity helps."
```

```quiz
id: sc-known-hosts
question: "What does `@cert-authority *.example.com ssh-ed25519 AAAA…` in `known_hosts` do?"
options:
  - text: "Trusts any host certificate that key signed, for a name matching `*.example.com`"
    correct: true
  - "Lets hosts in `example.com` log in to this machine"
  - "Signs the hosts' keys when they first connect"
  - "Marks the key as revoked"
explain: "The client then accepts those hosts with no question, and no key of theirs in the file."
```

```quiz
id: sc-host-flag
question: "What does `-h` change in `ssh-keygen -s host_ca -I web1 -h -n web1.example.com key.pub`?"
options:
  - text: "It makes a host certificate, which clients accept for the server, instead of a user certificate"
    correct: true
  - "It hashes the host names"
  - "It prints help"
  - "It makes the certificate valid for an hour"
explain: "`-n` then lists host names rather than accounts, which clients compare with the name they connect to."
```

```task
id: sc-trust
title: Trust the user CA
goal: |
  On `lab1`, the CA's key pair is `~/ca/user_ca`, and `~/.ssh/id_ed25519-cert.pub` is your key's certificate, for principal `learner`. You have no `authorized_keys`. Make `lab1`'s `sshd` trust the CA in a drop-in, with its public key in `/etc/ssh/user_ca.pub`, so that `ssh lab1` logs in with the certificate.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/ssh-lab; rm -f /etc/ssh/user_ca.pub; su - learner -c "rm -rf ~/ca ~/.ssh/authorized_keys; mkdir ~/ca; ssh-keygen -q -t ed25519 -N \"\" -C \"lab user CA\" -f ~/ca/user_ca; ssh-keygen -q -t ed25519 -N \"\" -f ~/.ssh/id_ed25519; ssh-keygen -q -s ~/ca/user_ca -I learner@lab1 -n learner -V +1d ~/.ssh/id_ed25519.pub; ssh-keyscan lab1 > ~/.ssh/known_hosts 2>/dev/null"' >/dev/null 2>&1
hints:
  - 'Copy `~/ca/user_ca.pub`, the public half, to `/etc/ssh/user_ca.pub` with `sudo`.'
  - '`TrustedUserCAKeys /etc/ssh/user_ca.pub`, in a file in `/etc/ssh/sshd_config.d`.'
  - '`sudo sshd -t`, then `sudo systemctl reload ssh`.'
checks:
  - name: sshd trusts the CA's public key
    run: |
      lab run 'f=$(sshd -T | sed -n "s/^trustedusercakeys //p"); [ "$f" = /etc/ssh/user_ca.pub ] && cmp -s "$f" /home/learner/ca/user_ca.pub && echo trusted'
    expect: "trusted"
  - name: the certificate logs in
    run: |
      lab run 'for i in $(seq 30); do r=$(su learner -c "cd && ssh -o BatchMode=yes lab1 hostname" 2>/dev/null); [ -n "$r" ] && break; sleep 0.1; done; echo "$r"'
    expect: "lab1"
  - name: no authorized_keys
    run: |
      lab run '[ -e /home/learner/.ssh/authorized_keys ] && echo present || echo none'
    expect: "none"
solution: |
  lab
  sudo cp ~/ca/user_ca.pub /etc/ssh/user_ca.pub
  echo 'TrustedUserCAKeys /etc/ssh/user_ca.pub' | sudo tee /etc/ssh/sshd_config.d/20-ca.conf
  sudo sshd -t
  sudo systemctl reload ssh
```

```task
id: sc-sign
title: A certificate for kim
goal: |
  On `lab1`, `sshd` trusts the CA `~/ca/user_ca`, and you hold a key for `kim`, `~/.ssh/kim_ed25519`. Sign it with the CA, with the key ID `kim@lab`, for the principal `kim` alone, valid for four weeks from now, so that `ssh -i ~/.ssh/kim_ed25519 kim@lab1` logs in.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/ssh-lab; su - learner -c "rm -rf ~/ca ~/.ssh/kim_ed25519*; mkdir ~/ca; ssh-keygen -q -t ed25519 -N \"\" -C \"lab user CA\" -f ~/ca/user_ca; ssh-keygen -q -t ed25519 -N \"\" -C kim -f ~/.ssh/kim_ed25519; ssh-keyscan lab1 > ~/.ssh/known_hosts 2>/dev/null"; cp /home/learner/ca/user_ca.pub /etc/ssh/user_ca.pub; echo "TrustedUserCAKeys /etc/ssh/user_ca.pub" > /etc/ssh/sshd_config.d/20-ca.conf; rm -f /home/kim/.ssh/authorized_keys; systemctl reload ssh' >/dev/null 2>&1
hints:
  - '`ssh-keygen -s ~/ca/user_ca` signs; `-I` is the key ID and `-n` the principals.'
  - '`-V +4w` is four weeks from now.'
  - '`ssh-keygen -L -f ~/.ssh/kim_ed25519-cert.pub` shows what you signed.'
checks:
  - name: the key ID is kim@lab
    run: |
      lab run 'ssh-keygen -L -f /home/learner/.ssh/kim_ed25519-cert.pub 2>/dev/null | sed -n "s/^ *Key ID: //p"'
    expect: '"kim@lab"'
  - name: kim is the only principal
    run: |
      lab run 'ssh-keygen -L -f /home/learner/.ssh/kim_ed25519-cert.pub 2>/dev/null | sed -n "/Principals:/,/Critical Options:/p" | sed "1d;\$d" | tr -d " \t" | tr "\n" " "'
    expect: "kim "
  - name: it is valid for about four weeks
    run: |
      lab run 'to=$(ssh-keygen -L -f /home/learner/.ssh/kim_ed25519-cert.pub 2>/dev/null | sed -n "s/.* to //p"); d=$(( ($(date -d "$to" +%s) - $(date +%s)) / 86400 )); [ "$d" -ge 27 ] && [ "$d" -le 28 ] && echo "four weeks" || echo "$d days"'
    expect: "four weeks"
  - name: kim logs in with it
    run: |
      lab run 'su learner -c "cd && ssh -o BatchMode=yes -i ~/.ssh/kim_ed25519 kim@lab1 id -un" 2>/dev/null'
    expect: "kim"
solution: |
  lab
  ssh-keygen -s ~/ca/user_ca -I kim@lab -n kim -V +4w ~/.ssh/kim_ed25519.pub
```

```task
id: sc-host
title: Trust the host CA
goal: |
  On `lab1`, `sshd` presents a host certificate signed by the host CA `~/ca/host_ca`. `~/.ssh/known_hosts` holds `lab1`'s plain host keys. Replace them with one line that trusts the host CA for the name `lab1`, so that `ssh -o StrictHostKeyChecking=yes lab1` accepts the server by its certificate.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/ssh-lab; su - learner -c "rm -rf ~/ca; mkdir ~/ca; ssh-keygen -q -t ed25519 -N \"\" -C \"lab host CA\" -f ~/ca/host_ca; ssh-keygen -q -t ed25519 -N \"\" -f ~/.ssh/id_ed25519; cp ~/.ssh/id_ed25519.pub ~/.ssh/authorized_keys; chmod 600 ~/.ssh/authorized_keys"; cp /etc/ssh/ssh_host_ed25519_key.pub /tmp/lab1_host.pub; ssh-keygen -q -s /home/learner/ca/host_ca -I lab1 -h -n lab1,127.0.0.1 -V +52w /tmp/lab1_host.pub; cp /tmp/lab1_host-cert.pub /etc/ssh/ssh_host_ed25519_key-cert.pub; echo "HostCertificate /etc/ssh/ssh_host_ed25519_key-cert.pub" > /etc/ssh/sshd_config.d/30-hostcert.conf; systemctl reload ssh; su - learner -c "ssh-keyscan lab1 > ~/.ssh/known_hosts 2>/dev/null"' >/dev/null 2>&1
hints:
  - '`ssh-keygen -R lab1` removes the plain keys.'
  - 'The line is `@cert-authority lab1` and then the contents of `~/ca/host_ca.pub`.'
  - '`ssh -v lab1 true` says `matches the ED25519-CERT host certificate` when it works.'
checks:
  - name: known_hosts trusts the host CA for lab1
    run: |
      lab run 'grep "^@cert-authority" /home/learner/.ssh/known_hosts | grep -F -c "$(cut -d" " -f2 /home/learner/ca/host_ca.pub)"'
    expect: "1"
  - name: no plain keys are left
    run: |
      lab run 'grep -v -E "^(@cert-authority|#|$)" /home/learner/.ssh/known_hosts | grep -c .'
    expect: "0"
  - name: ssh accepts lab1 by its certificate
    run: |
      lab run 'su learner -c "cd && ssh -v -o BatchMode=yes -o StrictHostKeyChecking=yes -o UpdateHostKeys=no lab1 true" 2>&1 | grep -o "matches the ED25519-CERT host certificate"'
    expect: "matches the ED25519-CERT host certificate"
solution: |
  lab
  ssh-keygen -R lab1
  echo "@cert-authority lab1 $(cat ~/ca/host_ca.pub)" >> ~/.ssh/known_hosts
```
