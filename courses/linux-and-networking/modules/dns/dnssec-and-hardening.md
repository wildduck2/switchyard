---
id: dnssec-and-hardening
title: "DNSSEC and hardening"
summary: "Signatures a resolver can check: the chain of keys from the root down, a zone signed by hand with `dnssec-keygen` and `dnssec-signzone`, its DS in the parent, `delv` following each link, a record changed after signing, a key rolled with `dnssec-settime`, and named signing a zone itself under `dnssec-policy`. Then a certificate's key in a DANE `TLSA` record, and a server that says less about itself and runs as `bind` in a chroot."
minutes: 75
objectives:
  - Read a zone's DNSKEY, RRSIG and NSEC records and its parent's DS, and say whether an answer is secure, insecure or bogus
  - Sign a zone with `dnssec-keygen` and `dnssec-signzone`, and link it to its parent with `dnssec-dsfromkey`
  - Check an answer's chain of trust with `delv`, and say why a record changed after signing fails
  - Roll a zone-signing key with `dnssec-settime`, and let named sign and roll keys itself with `dnssec-policy`
  - Publish a certificate's key in a DANE `TLSA` record, and check a server against it with `openssl s_client`
  - Hide named's version and hostname, and run it as `bind` in a chroot
sources:
  - title: "RFC 4033: DNS Security Introduction and Requirements"
    url: https://www.rfc-editor.org/rfc/rfc4033
  - title: "RFC 4034: Resource Records for the DNS Security Extensions"
    url: https://www.rfc-editor.org/rfc/rfc4034
  - title: "RFC 4035: Protocol Modifications for the DNS Security Extensions"
    url: https://www.rfc-editor.org/rfc/rfc4035
  - title: "RFC 6781: DNSSEC Operational Practices, Version 2"
    url: https://www.rfc-editor.org/rfc/rfc6781
  - title: "RFC 8198: Aggressive Use of DNSSEC-Validated Cache"
    url: https://www.rfc-editor.org/rfc/rfc8198
  - title: "RFC 6698: The DNS-Based Authentication of Named Entities (DANE) Transport Layer Security (TLS) Protocol: TLSA"
    url: https://www.rfc-editor.org/rfc/rfc6698
  - title: "RFC 7671: The DNS-Based Authentication of Named Entities (DANE) Protocol: Updates and Operational Guidance"
    url: https://www.rfc-editor.org/rfc/rfc7671
  - title: "BIND 9 Administrator Reference Manual: DNSSEC"
    url: https://bind9.readthedocs.io/en/stable/chapter5.html#dnssec
  - title: "BIND 9 Administrator Reference Manual: dnssec-keygen"
    url: https://bind9.readthedocs.io/en/stable/manpages.html#dnssec-keygen-dnssec-key-generation-tool
  - title: "BIND 9 Administrator Reference Manual: dnssec-signzone"
    url: https://bind9.readthedocs.io/en/stable/manpages.html#dnssec-signzone-dnssec-zone-signing-tool
  - title: "BIND 9 Administrator Reference Manual: dnssec-settime"
    url: https://bind9.readthedocs.io/en/stable/manpages.html#dnssec-settime-set-the-key-timing-metadata-for-a-dnssec-key
  - title: "BIND 9 Administrator Reference Manual: dnssec-dsfromkey"
    url: https://bind9.readthedocs.io/en/stable/manpages.html#dnssec-dsfromkey-dnssec-ds-rr-generation-tool
  - title: "BIND 9 Administrator Reference Manual: delv"
    url: https://bind9.readthedocs.io/en/stable/manpages.html#delv-dns-lookup-and-validation-utility
  - title: "BIND 9 Administrator Reference Manual: dnssec-policy Block Definition and Usage"
    url: https://bind9.readthedocs.io/en/stable/reference.html#dnssec-policy-block-definition-and-usage
  - title: "BIND 9 Administrator Reference Manual: version"
    url: https://bind9.readthedocs.io/en/stable/reference.html#namedconf-statement-version
  - title: "BIND 9 Administrator Reference Manual: chroot and setuid"
    url: https://bind9.readthedocs.io/en/stable/chapter7.html#chroot-and-setuid
resources:
  - title: "BIND 9 DNSSEC Guide"
    url: https://bind9.readthedocs.io/en/stable/dnssec-guide.html
    kind: guide
    note: "ISC's long guide to running signed zones and a validating resolver: the easy start with a policy, rollovers, getting the DS to the parent, and finding out why a name fails to validate."
  - title: "DNSViz"
    url: https://dnsviz.net/
    kind: tool
    note: "Draws a public name's chain of trust from the root, every key, DS and signature, and marks the links that are broken or about to be."
  - title: "OpenSSL: openssl-s_client"
    url: https://docs.openssl.org/3.5/man1/openssl-s_client/
    kind: reference
    note: "The TLS client this lesson checks a certificate with; `-dane_tlsa_domain` and `-dane_tlsa_rrdata` make it check against TLSA records instead of certificate authorities."
---

## The chain from the root

Every answer so far was taken on trust. A resolver believes whatever comes back from the address it asked, with the right id and port, and whoever answers first wins: someone on the path, a server that was broken into, or an attacker off the path who sends enough guesses. **DNSSEC** lets a zone's owner sign its records, so that a resolver can check an answer is what the owner published, unchanged. It hides nothing: questions and answers still travel in the clear.

A signed zone publishes its public keys as **DNSKEY** records at its own name, and beside each set of records of one name and type an **RRSIG**, a signature over the set made with the matching private key. The keys come from the zone itself, so on their own they prove nothing: whoever forges the answers can forge the keys too. The parent vouches for them with a **DS** record, *delegation signer*, a hash of the child's key that sits beside the delegation's NS records and is signed with the parent's own key. That leads up to the root, whose key a resolver has to be given: its **trust anchor**. The lab's is the one `dns-lab` gave named in *A caching resolver*:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/dns-lab zones

$ sed -n '/trust-anchors/,/^};/p' /etc/bind/named.conf.root-hints
trust-anchors {
	. initial-key 257 3 13 "nTzP1UmYlxFdudb+p/TSnIC3818d9xm8FKuJanA0xi2XwMrSpkh+ppA38EGMNSNY68JQek6E8uITBUliZz1OYg==";
};
```

The root's key, as the root server publishes it:

```console runnable
$ dig +noall +answer +dnssec +multi +norecurse @10.53.0.1 . DNSKEY
.			86400 IN DNSKEY	257 3 13 (
				nTzP1UmYlxFdudb+p/TSnIC3818d9xm8FKuJanA0xi2X
				wMrSpkh+ppA38EGMNSNY68JQek6E8uITBUliZz1OYg==
				) ; KSK; alg = ECDSAP256SHA256 ; key id = 51339
.			86400 IN RRSIG DNSKEY 13 0 86400 (
				20261130143858 20261031143858 51339 .
				7g4h+XJQnjwTQI+kHKqkLYCsyp1hofO4aM3Gzv2TiLS8
				Wqw8+SAF83mWlZqM3IVZe2k6Kjucstct4fD10Fl5UA== )
```

**`+dnssec`** sets the **DO** bit, *DNSSEC OK*: without it a server leaves the signatures out. **`+multi`** prints long records over several lines, with a comment after the key. The DNSKEY's fields:

- **`257`**, its flags: 256 says it is a zone key, and 1 more is the **SEP** bit, *secure entry point*, the mark of a **key-signing key**, the one a parent's DS or a trust anchor points at. dig's comment says **`KSK`**.
- **`3`**, the protocol, always 3.
- **`13`**, the algorithm: ECDSA with the P-256 curve and SHA-256, small and fast.
- the public key, in base64.

The comment's **key id**, or **key tag**, is a 16-bit number computed from the key, the name signatures and DS records give it by. The RRSIG after it signs the DNSKEY set: **`DNSKEY`**, the type it covers; **`13`**, the algorithm; **`0`**, the labels in the owner name, none for the root; **`86400`**, the original TTL; then when the signature stops being good and when it started, **expiration first**, in UTC; then the key tag of the key that made it, the signer's name, `.`, and the signature. The root signed its own keys with the key the trust anchor names, which is where a resolver starts.

The root also holds `test.`'s DS, signed with the root's key, and `test.`'s server holds the key it is a hash of:

```console runnable
$ dig +noall +answer +dnssec +norecurse @10.53.0.1 test. DS
test.			86400	IN	DS	44847 13 2 A54838C49E9D7F0F562D70DC9079AA03E00CA0CA48F3B2276C052C41 078E7B80
test.			86400	IN	RRSIG	DS 13 1 86400 20261130143858 20261031143858 51339 . LZ42UMDZNQB5mM5T0A8sAKwYwbZnjUYGRpifdX6hh/+V0rgl6OWJ0vNE jwKpYaqfeLQUjGZE1J7kgqIJELwriw==

$ dig +noall +answer +norecurse @10.53.0.2 test. DNSKEY | dnssec-dsfromkey -f - test.
test. IN DS 44847 13 2 A54838C49E9D7F0F562D70DC9079AA03E00CA0CA48F3B2276C052C41078E7B80
```

A DS is the child's **key tag**, its **algorithm**, a **digest type**, `2` for SHA-256, and the **digest**, a hash of the child's name and DNSKEY. **`dnssec-dsfromkey`** computes it from a key; `-f -` reads the keys from standard input, as dig printed them. The two match, so the key `test.`'s server publishes is the one the root vouches for. dig splits a long digest with a space; the record is the same.

The chain ends at `shop.test`, which nobody signed. `test.` cannot simply say nothing: an attacker could strip the DS out of a reply and pass off forged answers as unsigned ones. So it proves there is none:

```console runnable
$ dig +dnssec +norecurse @10.53.0.2 shop.test DS | grep -E 'status|NSEC'
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 50499
shop.test.		86400	IN	NSEC	test. NS RRSIG NSEC
shop.test.		86400	IN	RRSIG	NSEC 13 2 86400 20261130143858 20261031143858 44847 test. 1vmeTRJwB3Ah8KCSKTlzDzn830QGgYPluH0c6HO9umAbDqxygZTkfbcg B6+kKgxWvQXR2dgxJp0FAj/9Vq1AwQ==
```

**NSEC**, *next secure*: in the zone's order the name after `shop.test` is `test.`, and `shop.test` has only the types `NS`, `RRSIG` and `NSEC`. No `DS`, and the record is signed. The resolver's verdicts:

```console runnable
$ dig ns.nic.test | grep ';; flags'
;; flags: qr rd ra ad; QUERY: 1, ANSWER: 1, AUTHORITY: 0, ADDITIONAL: 1

$ dig www.shop.test | grep ';; flags'
;; flags: qr rd ra; QUERY: 1, ANSWER: 2, AUTHORITY: 0, ADDITIONAL: 1
```

RFC 4035 gives every answer one of four states:

| State | What the resolver found | What the client gets |
| --- | --- | --- |
| **secure** | an unbroken chain from a trust anchor to the answer's signature | the answer, with **`ad`** |
| **insecure** | a signed proof that the chain stops above the answer, as for `shop.test` | the answer, without `ad` |
| **bogus** | a chain that should reach the answer and does not: a bad, missing or expired signature, or a DS that matches no key | **`SERVFAIL`** |
| **indeterminate** | no trust anchor that covers the name | the answer, without `ad` |

`dig +cd`, *checking disabled*, asks the resolver for the answer without the check, which is how *Dynamic updates and views* saw the bogus `corp.test` answer behind its `SERVFAIL`.

## Keys and a signed zone

A zone usually has two kinds of key. The **key-signing key**, KSK, signs only the zone's DNSKEY set, and is the one the parent's DS is a hash of. The **zone-signing key**, ZSK, signs everything else. The split lets the ZSK change as often as the owner likes without the parent. One key in both roles, a **combined signing key**, CSK, works as well: the world's zones each have one, and named makes one when it signs a zone itself, later in this lesson.

**`dnssec-keygen`** makes a key pair, and prints the name of its files:

```console runnable
$ cd /etc/bind

$ sudo mkdir keys

$ ksk=$(sudo dnssec-keygen -K keys -a ECDSAP256SHA256 -f KSK lab.test)
Generating key pair.

$ zsk=$(sudo dnssec-keygen -K keys -a ECDSAP256SHA256 lab.test)
Generating key pair.

$ echo $ksk $zsk
Klab.test.+013+40059 Klab.test.+013+37180

$ ls -l keys
total 16
-rw-r--r-- 1 root bind 336 Oct 31 15:39 Klab.test.+013+37180.key
-rw------- 1 root bind 187 Oct 31 15:39 Klab.test.+013+37180.private
-rw-r--r-- 1 root bind 335 Oct 31 15:38 Klab.test.+013+40059.key
-rw------- 1 root bind 187 Oct 31 15:38 Klab.test.+013+40059.private
```

**`-K`** is the directory for the files, **`-a`** the algorithm, and **`-f KSK`** sets the SEP bit. `Generating key pair.` goes to standard error, and the name to standard output, which the shell keeps in `ksk` and `zsk` for later. A name is **`K`**, the zone, **`+013`** for the algorithm, and **`+`** the key tag, five digits. The **`.key`** file is the public half, as a DNSKEY record; the **`.private`** file is the private key, readable by `root` alone, and whoever has it can sign anything in `lab.test`. named never needs it for a zone signed this way, by hand: only the signing does.

```console runnable
$ cat keys/$ksk.key
; This is a key-signing key, keyid 40059, for lab.test.
; Created: 20261031153859 (Sat Oct 31 15:38:59 2026)
; Publish: 20261031153859 (Sat Oct 31 15:38:59 2026)
; Activate: 20261031153859 (Sat Oct 31 15:38:59 2026)
lab.test. IN DNSKEY 257 3 13 uxlKy4xgkVhHS953/wAaO5hBib0QYA2c0NX24G9AfNfFgMLZQcBpvaAw ABh/LF6y27xLLhlWvfGNjaV9jv/PyA==
```

The comments are the key's **timing**: when it was made, when it goes into the zone's DNSKEY set (**Publish**), and when it starts signing (**Activate**). Both default to now. Signing reads them, which is how a key is rolled later in this lesson.

A signed zone is a change, so the serial goes up first, as for any edit since *Authoritative zones*. Then **`dnssec-signzone`**:

```console runnable
$ sudo sed -i 's/2026103101 ; serial/2026103102 ; serial/' db.lab.test

$ sudo dnssec-signzone -K keys -S -o lab.test -d keys db.lab.test
Fetching lab.test/ECDSAP256SHA256/37180 (ZSK) from key repository.
Fetching lab.test/ECDSAP256SHA256/40059 (KSK) from key repository.
Verifying the zone using the following algorithms:
- ECDSAP256SHA256
Zone fully signed:
Algorithm: ECDSAP256SHA256: KSKs: 1 active, 0 stand-by, 0 revoked
                            ZSKs: 1 active, 0 stand-by, 0 revoked
db.lab.test.signed
```

**`-S`**, *smart signing*, takes the zone's keys from the `-K` directory, puts the public ones into the zone as DNSKEY records, and uses each as its timing says. **`-o`** is the zone's name, **`-d`** where to write the DS for the parent, and the last argument the zone file. It checks what it signed, and writes **`db.lab.test.signed`** beside the file, which stays as it was: the signed file is output, as a compiled program is, and changes go into `db.lab.test` and are signed again. `dnssec-signzone` also has **`-N increment`**, which writes the file's serial plus one into the signed copy; it does not look at the last signed copy, so it writes the same number every time the same file is signed, and raising the serial in the file is simpler.

```console runnable
$ head -n 20 db.lab.test.signed
; File written on Sat Oct 31 15:39:00 2026
; dnssec-signzone version 9.20.24-1ubuntu0.3-Ubuntu
lab.test.		3600	IN SOA	ns1.lab.test. hostmaster.lab.test. (
					2026103102 ; serial
					3600       ; refresh (1 hour)
					600        ; retry (10 minutes)
					1209600    ; expire (2 weeks)
					300        ; minimum (5 minutes)
					)
			3600	RRSIG	SOA 13 2 3600 (
					20261130143900 20261031143900 37180 lab.test.
					GbxtNbJfeB1VT4zQBF5lT7SfQN47eSef4C8c
					KwwDH+JPrhRe81V7iYj5SR7OeEdXPH80O9c6
					ZYmeerqu0E8L7w== )
			3600	NS	ns1.lab.test.
			3600	RRSIG	NS 13 2 3600 (
					20261130143900 20261031143900 37180 lab.test.
					47fHsHRFwWCdfZn8hNrWxjpPB5gbvkwSMffS
					DW+dc9w9PMPDT5vo+FAfRAJcBX2M3e0xEPdE
					o379Nk8NbJxpEw== )

$ grep -c . db.lab.test db.lab.test.signed
db.lab.test:17
db.lab.test.signed:136
```

The zone as named writes zones, with an **RRSIG after each set**, made by the ZSK; `2` is the labels in `lab.test`. The DNSKEY set has two, one from each key: `dnssec-signzone` signs it with the ZSK as well as the KSK, unless **`-x`** tells it to use the KSK alone. Seventeen lines became 136: a signature for each set, the DNSKEY records, and an **NSEC** for each name. **`named-checkzone -D`** prints a zone one record to a line, each with its full name, to the file `-o` names, `-` for standard output; its own two lines go to standard error. The NSEC records are a chain:

```console runnable
$ named-checkzone -D -o - lab.test db.lab.test.signed | awk '$4 == "NSEC"'
zone lab.test/IN: loaded serial 2026103102 (DNSSEC signed)
OK
lab.test.				      300 IN NSEC	_imaps._tcp.lab.test. NS SOA MX TXT RRSIG NSEC DNSKEY
_imaps._tcp.lab.test.			      300 IN NSEC	lab1.lab.test. SRV RRSIG NSEC
lab1.lab.test.				      300 IN NSEC	lab2.lab.test. A AAAA RRSIG NSEC
lab2.lab.test.				      300 IN NSEC	mail.lab.test. A RRSIG NSEC
mail.lab.test.				      300 IN NSEC	ns1.lab.test. A RRSIG NSEC
ns1.lab.test.				      300 IN NSEC	www.lab.test. A RRSIG NSEC
www.lab.test.				      300 IN NSEC	lab.test. CNAME RRSIG NSEC
```

Each name points at the next in DNSSEC's order, with the types it has, and the last points back to the zone's name. A server signing offline cannot sign each *no* as it is asked, without the private key; the chain is every *no* signed in advance. Its TTL, `300`, is the SOA's last field, how long a *no* may be cached. Its cost is that anyone can follow it and list every name in the zone. **NSEC3**, RFC 5155, chains hashes of the names instead, which `dnssec-signzone -3` makes.

named loads the signed file in place of the other:

```console runnable
$ sudo sed -i 's|/etc/bind/db.lab.test";|/etc/bind/db.lab.test.signed";|' named.conf.local

$ sudo rndc reconfig

$ sudo rndc zonestatus lab.test | grep -E 'files|serial|secure'
files: /etc/bind/db.lab.test.signed
serial: 2026103102
secure: yes

$ dig +dnssec +norecurse @10.200.1.2 nothere.lab.test | awk '/status/ || $4 == "NSEC"'
;; ->>HEADER<<- opcode: QUERY, status: NXDOMAIN, id: 44564
lab.test.		300	IN	NSEC	_imaps._tcp.lab.test. NS SOA MX TXT RRSIG NSEC DNSKEY
mail.lab.test.		300	IN	NSEC	ns1.lab.test. A RRSIG NSEC

$ dig +dnssec +norecurse @10.200.1.2 lab1.lab.test MX | awk '/status/ || $4 == "NSEC"'
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 55429
lab1.lab.test.		300	IN	NSEC	lab2.lab.test. A AAAA RRSIG NSEC
```

**`secure: yes`**: the zone is signed. For `nothere`, two proofs: `nothere` would sort between `mail` and `ns1`, and the NSEC from `mail` to `ns1` says nothing is there; `lab.test`'s NSEC to `_imaps._tcp` says there is no **wildcard**, `*.lab.test`, which would sort just after `lab.test`. For `lab1`'s MX, a **NODATA** proof: `lab1` exists, with only `A` and `AAAA`.

```console runnable
$ dig www.lab.test | grep ';; flags'
;; flags: qr aa rd ra; QUERY: 1, ANSWER: 2, AUTHORITY: 0, ADDITIONAL: 1
```

`aa` and no `ad`: `lab1`'s named is authoritative for `lab.test` and answers from its own copy. A resolver checks what it gets from other servers, not its own zones. And no resolver anywhere can check `lab.test` yet: `test.` has no DS for it.

## The parent's DS

The signing wrote the DS for the parent, and `dnssec-dsfromkey` makes it from the signed zone too:

```console runnable
$ cat keys/dsset-lab.test.
lab.test.		IN DS 40059 13 2 40FE73A4C954D9221A970E3C0D34DF6F19C4B69CFDB9BE451C4028DA C000BE4B

$ dnssec-dsfromkey -f db.lab.test.signed lab.test
lab.test. IN DS 40059 13 2 40FE73A4C954D9221A970E3C0D34DF6F19C4B69CFDB9BE451C4028DAC000BE4B
```

Only the KSK's: `dnssec-dsfromkey` takes the keys with the SEP bit. Getting it into the parent is the owner's job, and not a DNS one: for a real domain it goes to the registrar, through a form or an API, and the registry puts it in the TLD. Some registries read it from the zone itself instead, from **CDS** and **CDNSKEY** records the child publishes, RFC 7344. Now `test.` proves there is no DS for `lab.test`, as for `shop.test`:

```console runnable
$ dig +dnssec +norecurse @10.53.0.2 lab.test DS | awk '/status/ || $4 == "NSEC"'
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 30434
lab.test.		86400	IN	NSEC	ns.nic.test. NS RRSIG NSEC
```

In the lab you are `test.`'s registry. Its zone is in `/etc/world`, signed with its key in `/etc/world/keys`:

```console runnable
$ cd /etc/world

$ ls keys
K.+013+51339.key  K.+013+51339.private  Ktest.+013+44847.key  Ktest.+013+44847.private

$ dnssec-dsfromkey -f /etc/bind/db.lab.test.signed lab.test | sudo tee -a db.test
lab.test. IN DS 40059 13 2 40FE73A4C954D9221A970E3C0D34DF6F19C4B69CFDB9BE451C4028DAC000BE4B

$ sudo dnssec-signzone -K keys -S -z -o test -f db.test.signed db.test
Fetching test/ECDSAP256SHA256/44847 (KSK) from key repository.
Verifying the zone using the following algorithms:
- ECDSAP256SHA256
Zone fully signed:
Algorithm: ECDSAP256SHA256: KSKs: 1 active, 0 stand-by, 0 revoked
                            ZSKs: 0 active, 0 stand-by, 0 revoked
db.test.signed

$ sudo systemctl restart world

$ dig +noall +answer +norecurse @10.53.0.2 lab.test DS
lab.test.		86400	IN	DS	40059 13 2 40FE73A4C954D9221A970E3C0D34DF6F19C4B69CFDB9BE451C4028DA C000BE4B
```

The world's zones have a single key each, flagged KSK. **`-z`** has it sign everything, as a CSK, and **`-f`** names the output file. `test.` now vouches for `lab.test`'s KSK.

**`delv`**, BIND's *domain entity lookup and validation*, checks an answer the way a validating resolver does, with the same code, and says what it found. It asks the machine's resolver for the records and the keys, and checks them itself:

```console runnable
$ cd

$ delv lab2.lab.test
;; validating ./DNSKEY: no valid signature found (DS)
;; no valid RRSIG resolving './DNSKEY/IN': 127.0.0.1#53
;; broken trust chain resolving 'test/DS/IN': 127.0.0.1#53
;; broken trust chain resolving 'test/DNSKEY/IN': 127.0.0.1#53
;; validating ./DNSKEY: no valid signature found (DS)
;; no valid RRSIG resolving './DNSKEY/IN': 127.0.0.1#53
;; broken trust chain resolving 'lab.test/DS/IN': 127.0.0.1#53
;; broken trust chain resolving 'lab.test/DNSKEY/IN': 127.0.0.1#53
;; broken trust chain resolving 'lab2.lab.test/A/IN': 127.0.0.1#53
;; resolution failed: broken trust chain
```

delv trusts the internet's root key, built into BIND, and the lab's root was not signed with it. **`-a`** gives it a file of `trust-anchors` instead, in named.conf's form:

```console runnable
$ sed -n '/trust-anchors/,/^};/p' /etc/bind/named.conf.root-hints > lab.anchor

$ delv -a lab.anchor lab2.lab.test
;; validating lab2.lab.test/A: no valid signature found
; unsigned answer
lab2.lab.test.		3600	IN	A	10.200.2.2
lab2.lab.test.		3600	IN	RRSIG	A 13 3 3600 20261130143900 20261031143900 37180 lab.test. aP0p1r8qWI7HZkmhYhity7nNZJ+oKcDKYlcoCl4lkuERJv2AcVcVEV8k /+2xrkoemD76LpdciJQY8o5J4iF1cQ==
```

**`; unsigned answer`**: insecure, though `test.` holds the DS now. What the resolver says about it:

```console runnable
$ dig +dnssec lab.test DS | awk '/status/ || $4 == "NSEC" || $4 == "DS"'
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 19716
lab.test.		86391	IN	NSEC	ns.nic.test. NS RRSIG NSEC
```

No DS, and `test.`'s old NSEC, counting down from a day. The resolver met it in the first section: on the way to `ns.nic.test` it asked `test.` about `nic.test`, one label at a time, and got the NSEC from `lab.test` to `ns.nic.test`, the proof that `nic.test` holds nothing. The same record says `lab.test` has no DS. named answers from the NSEC records it holds, **`synth-from-dnssec`**, RFC 8198, and does not ask again until their TTL runs out. Any resolver that cached a proof of no DS keeps it that long, so a new DS reaches all of them only after the parent's negative TTL. Here the cache can be emptied: **`rndc flushtree`** drops a name and everything below it.

```console runnable
$ sudo rndc flushtree lab.test

$ dig +dnssec lab.test DS | awk '/status/ || $4 == "NSEC" || $4 == "DS"'
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 18867
lab.test.		86400	IN	DS	40059 13 2 40FE73A4C954D9221A970E3C0D34DF6F19C4B69CFDB9BE451C4028DA C000BE4B

$ delv -a lab.anchor lab2.lab.test
; fully validated
lab2.lab.test.		3600	IN	A	10.200.2.2
lab2.lab.test.		3600	IN	RRSIG	A 13 3 3600 20261130143900 20261031143900 37180 lab.test. aP0p1r8qWI7HZkmhYhity7nNZJ+oKcDKYlcoCl4lkuERJv2AcVcVEV8k /+2xrkoemD76LpdciJQY8o5J4iF1cQ==

$ delv -a lab.anchor +rtrace lab2.lab.test
;; fetch: lab2.lab.test/A
;; fetch: lab.test/DNSKEY
;; fetch: lab.test/DS
;; fetch: test/DNSKEY
;; fetch: test/DS
;; fetch: ./DNSKEY
; fully validated
lab2.lab.test.		3600	IN	A	10.200.2.2
lab2.lab.test.		3600	IN	RRSIG	A 13 3 3600 20261130143900 20261031143900 37180 lab.test. aP0p1r8qWI7HZkmhYhity7nNZJ+oKcDKYlcoCl4lkuERJv2AcVcVEV8k /+2xrkoemD76LpdciJQY8o5J4iF1cQ==

$ delv -a lab.anchor www.shop.test
; unsigned answer
www.shop.test.		3590	IN	CNAME	shop.test.
shop.test.		3590	IN	A	10.53.0.80
```

**`; fully validated`**: secure. **`+rtrace`** lists what delv fetched, which is the chain read upward: the answer, then the keys that signed it, the DS that vouches for those, and so on to the root's keys, which the anchor vouches for. **`; unsigned answer`** is insecure: `shop.test` proves it has no DS.

## A record changed after signing

A signature covers exactly the records it was made over. Change one in the signed file, as someone who broke into a secondary might, or an attacker on the path might in an answer:

```console runnable
$ cd /etc/bind

$ sudo sed -i 's/10\.200\.2\.2$/10.200.2.66/' db.lab.test.signed

$ sudo rndc reload lab.test
zone reload queued

$ dig +short lab2.lab.test
10.200.2.66

$ delv -a ~/lab.anchor lab2.lab.test
;; validating lab2.lab.test/A: no valid signature found
;; RRSIG failed to verify resolving 'lab2.lab.test/A/IN': 127.0.0.1#53
;; resolution failed: RRSIG failed to verify
```

named loads the file and serves it: it does not check its own zones' signatures. delv does, and the signature over `lab2`'s address no longer matches it: **bogus**. A validating resolver that got this answer would give its clients `SERVFAIL`, as for `corp.test`, and nobody can make a signature that matches without the private key. Signing again from `db.lab.test` puts it right. The serial stays: the zone is back to what it was.

```console runnable
$ sudo dnssec-signzone -K keys -S -o lab.test -d keys db.lab.test | tail -n 1
db.lab.test.signed

$ sudo rndc reload lab.test
zone reload queued

$ delv -a ~/lab.anchor lab2.lab.test | head -n 2
; fully validated
lab2.lab.test.		3600	IN	A	10.200.2.2
```

A signature also expires:

```console runnable
$ dig +noall +answer +dnssec @10.200.1.2 lab.test SOA
lab.test.		3600	IN	SOA	ns1.lab.test. hostmaster.lab.test. 2026103102 3600 600 1209600 300
lab.test.		3600	IN	RRSIG	SOA 13 2 3600 20261130143911 20261031143911 37180 lab.test. Idz43IfUl0W9lIyQX3rlt/+SUDXJAHt3iY9j7VZe7YbvAPw3xlwLtUUx nAo4+of93zqUrOYb9ogveWCzEfWNtA==

$ date -u +%Y%m%d%H%M%S
20261031153913
```

`dnssec-signzone` signs from an hour before now, for clocks that are behind, to thirty days after that; **`-s`** and **`-e`** set other times. Past the expiration every answer from the zone is bogus, and the whole domain is gone for every validating resolver. A zone signed by hand has to be signed again well before then, every week or two, from a timer: forgetting is the commonest way a signed zone breaks. With secondaries, each signing also needs a higher serial, or they keep the old signatures until those expire.

## Rolling a key

A key is replaced now and then: on a schedule, when people who could read it leave, or when it may have leaked. The new ZSK has to be in the DNSKEY set before it signs anything, for at least the set's TTL. A resolver that cached the set before the change, with only the old key, cannot check a signature made with the new one. Publishing the new key first is a **pre-publication** rollover, RFC 6781's for ZSKs.

**`-P now -A none`** makes a key that is published now and active never, until it is told otherwise; **`dnssec-settime`** reads and changes a key's timing:

```console runnable
$ new=$(sudo dnssec-keygen -K keys -a ECDSAP256SHA256 -P now -A none lab.test)
Generating key pair.

$ sudo dnssec-settime -K keys -p P -p A $new
Publish: Sat Oct 31 15:39:13 2026
Activate: UNSET

$ sudo sed -i 's/2026103102 ; serial/2026103103 ; serial/' db.lab.test

$ sudo dnssec-signzone -K keys -S -o lab.test -d keys db.lab.test | grep ZSKs
                            ZSKs: 1 active, 1 stand-by, 0 revoked

$ sudo rndc reload lab.test
zone reload queued

$ dig +multi +norecurse @10.200.1.2 lab.test DNSKEY | grep 'key id'
				) ; ZSK; alg = ECDSAP256SHA256 ; key id = 37180
				) ; ZSK; alg = ECDSAP256SHA256 ; key id = 51522
				) ; KSK; alg = ECDSAP256SHA256 ; key id = 40059
```

The new key is **stand-by**: published, not signing. After the DNSKEY TTL, an hour here, every resolver's copy of the set has it, and the keys swap:

```console runnable
$ sudo dnssec-settime -K keys -A now $new
keys/Klab.test.+013+51522.key
keys/Klab.test.+013+51522.private

$ sudo dnssec-settime -K keys -I now -D now+2d $zsk
keys/Klab.test.+013+37180.key
keys/Klab.test.+013+37180.private

$ sudo sed -i 's/2026103103 ; serial/2026103104 ; serial/' db.lab.test

$ sudo dnssec-signzone -K keys -S -o lab.test -d keys db.lab.test | grep ZSKs
                            ZSKs: 1 active, 1 stand-by, 0 revoked

$ sudo rndc reload lab.test
zone reload queued

$ echo $new
Klab.test.+013+51522

$ dig +noall +answer +dnssec @10.200.1.2 lab2.lab.test | awk '$4 == "RRSIG" {print $11}'
51522
```

**`-A now`** makes the new key sign. **`-I now`**, *inactive*, stops the old one signing, and **`-D now+2d`** takes it out of the DNSKEY set in two days, when every signature it made has left the caches: those live for the zone's TTLs, an hour, and a day more is margin. The old key is still published, so it counts as stand-by again; the next signing after its delete time leaves it out. Each change takes effect at a signing. The KSK did not change, so `test.`'s DS is still right: a ZSK rollover is the zone's own business. A KSK rollover involves the parent, in the same order: the new key published, its DS sent to the parent, the old DS removed only once the new one has been there for the DS's TTL.

## Signing that keeps itself up

Everything so far named can do itself: make the keys, sign, sign each change as it is loaded, sign again before signatures expire, and roll keys on a schedule. **`dnssec-policy`** in a zone's statement turns it on. The zone's file stays unsigned, and named keeps a signed copy beside it, so the zone has to be where named may write, with a directory for the keys it makes. The reverse zone, which nobody has signed:

```console runnable
$ sudo mv db.10.200 /var/lib/bind/

$ sudo install -d -o bind -g bind /var/lib/bind/keys

$ sudo tee named.conf.local >/dev/null <<'EOF'
> zone "lab.test" {
>     type primary;
>     file "/etc/bind/db.lab.test.signed";
> };
> zone "200.10.in-addr.arpa" {
>     type primary;
>     file "/var/lib/bind/db.10.200";
>     dnssec-policy default;
>     key-directory "/var/lib/bind/keys";
> };
> EOF

$ sudo named-checkconf && sudo rndc reconfig

$ sudo journalctl -u named -b -o cat | grep -E 'keymgr|is now (published|active)'
keymgr: DNSKEY 200.10.in-addr.arpa/ECDSAP256SHA256/43979 (CSK) created for policy default
DNSKEY 200.10.in-addr.arpa/ECDSAP256SHA256/43979 (CSK) is now published
DNSKEY 200.10.in-addr.arpa/ECDSAP256SHA256/43979 (CSK) is now active

$ ls -l /var/lib/bind /var/lib/bind/keys
/var/lib/bind:
total 16
-rw-r--r-- 1 root bind  185 Oct 31 15:38 db.10.200
-rw-r--r-- 1 bind bind  512 Oct 31 15:39 db.10.200.jbk
-rw-r--r-- 1 bind bind  303 Oct 31 15:39 db.10.200.signed
-rw-r--r-- 1 bind bind 3180 Oct 31 15:39 db.10.200.signed.jnl
drwxr-xr-x 2 bind bind  100 Oct 31 15:39 keys

/var/lib/bind/keys:
total 12
-rw-r--r-- 1 bind bind 419 Oct 31 15:39 K200.10.in-addr.arpa.+013+43979.key
-rw------- 1 bind bind 215 Oct 31 15:39 K200.10.in-addr.arpa.+013+43979.private
-rw-r--r-- 1 bind bind 650 Oct 31 15:39 K200.10.in-addr.arpa.+013+43979.state
```

The policy called **`default`** made one key, a CSK, and signed with it at once. The key's files are named's own, `bind`'s, with a **`.state`** file beside them: where the key is in its life, for named to carry on from after a restart. `db.10.200` is untouched. **`db.10.200.signed`** is the signed copy, in named's binary *raw* format, and the `.jnl` and `.jbk` files are journals of what changed in each.

```console runnable
$ sudo rndc dnssec -status 200.10.in-addr.arpa
dnssec-policy: default
current time:  Sat Oct 31 15:39:24 2026

key: 43979 (ECDSAP256SHA256), CSK
  published:      yes - since Sat Oct 31 15:39:21 2026
  key signing:    yes - since Sat Oct 31 15:39:21 2026
  zone signing:   yes - since Sat Oct 31 15:39:21 2026

  No rollover scheduled
  - goal:           omnipresent
  - dnskey:         rumoured
  - ds:             hidden
  - zone rrsig:     rumoured
  - key rrsig:      rumoured

$ sudo rndc zonestatus 200.10.in-addr.arpa | grep -E 'secure|inline|resign time'
secure: yes
inline signing: yes
next resign time: Mon, 09 Nov 2026 11:36:48 GMT

$ dig +noall +answer +dnssec @10.200.1.2 -x 10.200.2.2
2.2.200.10.in-addr.arpa. 3600	IN	PTR	lab2.lab.test.
2.2.200.10.in-addr.arpa. 3600	IN	RRSIG	PTR 13 6 3600 20261114113648 20261031143921 43979 200.10.in-addr.arpa. RuRxcYFOkf9Nnn/MVzJuMjG77XUNpsqV7nySApnjwkMTObm5OioaK8O3 UyIi+3n/QuxHwiRMSU0YIGbRxJxNxg==
```

**`rndc dnssec -status`** is the key manager's view. Each part of a key moves from **`hidden`** through **`rumoured`**, out but perhaps not in every cache, to **`omnipresent`**, once the TTLs have passed; named waits for each before the next step of a rollover, which is the waiting the last section did by hand. **`ds: hidden`**: the parent has no DS, and named will not count on one until it is told, with `rndc dnssec -checkds published`, or finds it itself at the parent's servers. **`inline signing`** is the unsigned file in, the signed copy out. The signature is good for two weeks, less a random part of up to half a day, so that a large zone's signatures do not all come due at once, and named signs again well before. The policy's values:

```console runnable
$ named -C | sed -n '/^dnssec-policy "default"/,/^};/p'
dnssec-policy "default" {
	keys {
		csk key-directory lifetime unlimited algorithm 13;
	};

	cdnskey yes;
	cds-digest-types { 2; };
	dnskey-ttl 3600;
	inline-signing yes;
	manual-mode no;
	offline-ksk no;
	publish-safety 3600;
	retire-safety 3600;
	purge-keys P90D;
	signatures-jitter PT12H;
	signatures-refresh P5D;
	signatures-validity P14D;
	signatures-validity-dnskey P14D;
	max-zone-ttl 86400;
	zone-propagation-delay 300;
	parent-ds-ttl 86400;
	parent-propagation-delay 3600;
};
```

| Setting | Here | What it decides |
| --- | --- | --- |
| `keys` | one CSK, algorithm 13, **`lifetime unlimited`** | which keys; a lifetime such as `P1Y` would roll the key every year |
| `cdnskey`, `cds-digest-types` | `yes`, SHA-256 | publish CDNSKEY and CDS records for a parent that reads them |
| `signatures-validity` | `P14D` | how long each signature is good for, in ISO 8601 durations |
| `signatures-refresh` | `P5D` | sign again when a signature has five days left |
| `signatures-jitter` | `PT12H` | the random part taken off each signature's life |
| `max-zone-ttl` | `86400` | the longest TTL the zone may hold, which the timing of rollovers counts on |
| `purge-keys` | `P90D` | delete a key's files ninety days after it left the zone |

A policy of your own is a `dnssec-policy "name" { ... };` block at the top of named.conf with what differs; for most zones, `default` is the advice.

## A certificate's key in DNS

A TLS client trusts a certificate because one of a hundred or so **certificate authorities** signed it, and any of them can sign one for any name. **DANE**, RFC 6698, lets a domain's owner say in DNS which certificate a service uses, in a **TLSA** record at the service's port, protocol and host: `_443._tcp.lab1.lab.test` for HTTPS on `lab1`. Only DNSSEC makes it worth anything, so clients use TLSA records only from a signed zone, with `ad`. Its main use is mail between servers, RFC 7672, which Postfix and Exim check; browsers do not.

A certificate for `lab1`, self-signed, so no authority vouches for it:

```console runnable
$ cd

$ openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 90 -subj /CN=lab1.lab.test -addext subjectAltName=DNS:lab1.lab.test -keyout lab1.key -out lab1.crt
-----

$ openssl x509 -in lab1.crt -noout -pubkey | openssl pkey -pubin -outform DER | sha256sum
084b4f14291ade8a30ce3e91374f3deb6282d6b37978731873acc3bcaaed7d6d  -
```

**`openssl req -x509`** makes a certificate in one step: an ECDSA key on the P-256 curve, **`-nodes`** not encrypted, ninety days, for the name `lab1.lab.test`. The second line is what the TLSA record will hold: the certificate's **public key**, in the binary DER form TLS sends, hashed with SHA-256. A TLSA record's three numbers say what it matches:

| Field | Value here | Meaning |
| --- | --- | --- |
| usage | **`3`**, DANE-EE | this certificate itself, whoever signed it; `2`, DANE-TA, is an authority of the owner's own, and `0` and `1` add the record to the usual checks against the public authorities |
| selector | **`1`**, SPKI | the public key; `0` is the whole certificate |
| matching type | **`1`**, SHA-256 | the data is a SHA-256 hash; `0` is the data itself, `2` SHA-512 |

**`3 1 1`** is what RFC 7671 recommends for a server's own certificate: a certificate renewed with the same key still matches. One renewed with a new key needs its record published first, beside the old one, for the record's TTL, as for a new DNSKEY.

```console runnable
$ cd /etc/bind

$ h=$(openssl x509 -in ~/lab1.crt -noout -pubkey | openssl pkey -pubin -outform DER | sha256sum | cut -d' ' -f1)

$ echo "_443._tcp.lab1 IN TLSA 3 1 1 $h" | sudo tee -a db.lab.test
_443._tcp.lab1 IN TLSA 3 1 1 084b4f14291ade8a30ce3e91374f3deb6282d6b37978731873acc3bcaaed7d6d

$ sudo sed -i 's/2026103104 ; serial/2026103105 ; serial/' db.lab.test

$ sudo dnssec-signzone -K keys -S -o lab.test -d keys db.lab.test | tail -n 1
db.lab.test.signed

$ sudo rndc reload lab.test
zone reload queued

$ dig +short _443._tcp.lab1.lab.test TLSA
3 1 1 084B4F14291ADE8A30CE3E91374F3DEB6282D6B37978731873ACC3BC AAED7D6D

$ delv -a ~/lab.anchor _443._tcp.lab1.lab.test TLSA | head -n 2
; fully validated
_443._tcp.lab1.lab.test. 3600	IN	TLSA	3 1 1 084B4F14291ADE8A30CE3E91374F3DEB6282D6B37978731873ACC3BC AAED7D6D
```

A server with the certificate: **`openssl s_server`**, as a transient unit as in *Dynamic updates and views*, on port 443, which only `root` may open. **`-www`** answers each request with a page about the connection.

```console runnable
$ sudo systemd-run -q --unit=web openssl s_server -quiet -accept 443 -cert $HOME/lab1.crt -key $HOME/lab1.key -www

$ openssl s_client -connect lab1.lab.test:443 </dev/null 2>&1 | grep '^Verif'
Verification error: self-signed certificate
Verify return code: 18 (self-signed certificate)

$ openssl s_client -connect lab1.lab.test:443 -dane_tlsa_domain lab1.lab.test -dane_tlsa_rrdata "$(dig +short _443._tcp.lab1.lab.test TLSA)" </dev/null 2>/dev/null | grep -E '^(Verif|DANE)'
Verification: OK
Verified peername: lab1.lab.test
DANE TLSA 3 1 1 ...7978731873acc3bcaaed7d6d matched the EE certificate at depth 0
Verify return code: 0 (ok)

$ sudo systemctl stop web
```

**`s_client`** checks the certificate against the authorities Ubuntu trusts, and none signed it. With **`-dane_tlsa_domain`**, the name to check, and **`-dane_tlsa_rrdata`**, the record, it checks against the record instead, and the key matches. `s_client` does not look the record up: dig did, from `lab1`'s own copy of the zone. A client that uses DANE gets the record from a validating resolver and trusts it only with `ad`, which needs `options trust-ad` in its resolv.conf, as *The client side* showed.

## What named says about itself

```console runnable
$ dig +short @127.0.0.1 CH TXT version.bind
"9.20.24-1ubuntu0.3-Ubuntu"

$ dig +short @127.0.0.1 CH TXT hostname.bind
"lab1"

$ sudo ip netns exec world dig +short @10.53.0.254 CH TXT version.bind
"9.20.24-1ubuntu0.3-Ubuntu"
```

The `CHAOS` class's names, in the built-in `_bind` view *A caching resolver* found in `named -C`: the version, to anyone who asks, the world included, which tells an attacker which published flaws to try; and the machine's name, which a server behind an address shared by several machines may not want known. **`version none`** and **`hostname none`** in `options` answer neither; `server-id`, the name `id.server` gives, is `none` already.

```console runnable
$ sudo tee named.conf.options >/dev/null <<'EOF'
> options {
>     directory "/var/cache/bind";
>     version none;
>     hostname none;
> };
> EOF

$ sudo named-checkconf && sudo rndc reconfig

$ dig @127.0.0.1 CH TXT version.bind | grep -E 'status|ANSWER:'
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 23284
;; flags: qr aa rd; QUERY: 1, ANSWER: 0, AUTHORITY: 1, ADDITIONAL: 1

$ dig +short @127.0.0.1 CH TXT hostname.bind
```

No answer for either. A version string can also be set, `version "not telling";`. Hiding it is a small thing: how a server answers odd questions gives its version away to the tools that look, and what protects a server is running a version without the flaws.

## Running as bind, in a chroot

```console runnable
$ cd

$ ps -o user,args -p $(systemctl show -P MainPID named)
USER     COMMAND
bind     /usr/sbin/named -f -u bind

$ grep OPTIONS /etc/default/named
OPTIONS="-u bind"

$ sudo grep -E '^Cap(Prm|Eff)' /proc/$(systemctl show -P MainPID named)/status
CapPrm:	0000000001000400
CapEff:	0000000001000400

$ capsh --decode=0000000001000400
0x0000000001000400=cap_net_bind_service,cap_sys_resource
```

Ubuntu's unit starts named with the options in `/etc/default/named`: **`-f`**, stay in the foreground for systemd, and **`-u bind`**. named starts as `root`, and switches to the user `bind` once it has done what needs root, keeping two capabilities: **`cap_net_bind_service`**, to open port 53 on addresses that come up later, and **`cap_sys_resource`**, to raise its own limits. A flaw in named gives an attacker the user `bind`: named's own files, not the machine.

`bind` can still read whatever every user may: `/etc/passwd`, the other services' configuration, home directories that let others in. **`-t DIR`** has named **chroot** into DIR after reading its command line and before its configuration, so that `/` is DIR for it from then on, and every path in named.conf is inside it. Its root now, and the directories it needs:

```console runnable
$ sudo ls /proc/$(systemctl show -P MainPID named)/root/
bin  boot  dev	etc  home  lib	media  mnt  opt  proc  root  run  sbin	srv  sys  tmp  usr  var

$ sudo systemctl stop named

$ sudo mkdir -p /var/lib/named/etc/world /var/lib/named/var/cache /var/lib/named/var/lib

$ sudo mv /etc/bind /var/lib/named/etc/

$ sudo ln -s /var/lib/named/etc/bind /etc/bind

$ sudo cp /etc/world/root.hints /var/lib/named/etc/world/

$ sudo mv /var/cache/bind /var/lib/named/var/cache/

$ sudo mv /var/lib/bind /var/lib/named/var/lib/

$ sudo install -d -o bind -g bind /var/lib/named/run/named
```

The tree under **`/var/lib/named`** holds the paths named.conf names, at the same places below it: the configuration, the root hints file `named.conf.root-hints` points at, the working directory, the dynamic and signed zones' directory, and `/run/named`, for the PID file and the session key. **`/etc/bind`** is a link to the configuration's new place, so it is edited where it always was, and `rndc` finds `rndc.key` where it looks. named needs nothing else inside: its libraries are loaded before the chroot, and it was already talking to the journal's socket.

```console runnable
$ sudo sed -i 's|^OPTIONS=.*|OPTIONS="-u bind -t /var/lib/named"|' /etc/default/named

$ sudo named-checkconf -t /var/lib/named -z | tail -n 2
zone lab.test/IN: loaded serial 2026103105 (DNSSEC signed)
zone 200.10.in-addr.arpa/IN: loaded serial 2026103101

$ sudo systemctl start named

$ ps -o user,args -p $(systemctl show -P MainPID named)
USER     COMMAND
bind     /usr/sbin/named -f -u bind -t /var/lib/named

$ sudo ls -l /proc/$(systemctl show -P MainPID named)/root
lrwxrwxrwx 1 bind bind 0 Oct 31 15:39 /proc/1757/root -> /var/lib/named

$ sudo ls /proc/$(systemctl show -P MainPID named)/root/
etc  run  var

$ sudo find /var/lib/named/run /var/lib/named/var -type f | sort
/var/lib/named/run/named/named.pid
/var/lib/named/run/named/session.key
/var/lib/named/var/cache/bind/managed-keys.bind
/var/lib/named/var/cache/bind/managed-keys.bind.jnl
/var/lib/named/var/lib/bind/db.10.200
/var/lib/named/var/lib/bind/db.10.200.jbk
/var/lib/named/var/lib/bind/db.10.200.signed
/var/lib/named/var/lib/bind/db.10.200.signed.jnl
/var/lib/named/var/lib/bind/keys/K200.10.in-addr.arpa.+013+43979.key
/var/lib/named/var/lib/bind/keys/K200.10.in-addr.arpa.+013+43979.private
/var/lib/named/var/lib/bind/keys/K200.10.in-addr.arpa.+013+43979.state

$ delv -a lab.anchor www.lab.test | head -n 1
; fully validated

$ dig +short www.shop.test
shop.test.
10.53.0.80

$ sudo rndc status | tail -n 1
server is up and running
```

**`named-checkconf -t`** reads the configuration as named will, inside the tree, and **`-z`** loads the zones too: a path left outside fails here, not at the start. named's root is **`/var/lib/named`**, all it can see is `etc`, `run` and `var`, and it wrote its files inside. The zones answer, the walk from the root works with the hints file inside, and `rndc` still gets in.

On Ubuntu, AppArmor confines named as well, where the kernel has it:

```console runnable
$ grep -n -E 'sys_chroot|/etc/bind/\*\*|local/' /etc/apparmor.d/usr.sbin.named
12:  capability sys_chroot,
19:  /etc/bind/** r,
102:  # Site-specific additions and overrides. See local/README for details.
103:  #include <local/usr.sbin.named>

$ ls -A /sys/kernel/security
```

The profile allows the chroot itself, **`capability sys_chroot`**, and named's usual paths, `/etc/bind/**` among them, but nothing under `/var/lib/named`. Where AppArmor runs, the chroot's paths go into **`/etc/apparmor.d/local/usr.sbin.named`**, which the profile includes, and `apparmor_parser -r` loads the profile again. This machine's kernel has no security modules to show, so the lab's named ran without it.

Red Hat's family ships this chroot ready made, as the package `bind-chroot` and a unit of its own, `named-chroot`, which runs in place of `named`. Its root is `/var/named/chroot`, and before named starts the unit mounts the configuration, **`/etc/named.conf`**, and the zones' directory, `/var/named`, at their places inside it, so they are edited where they always were. SELinux confines named there, as AppArmor does here.

```console runnable
$ exit
logout
```

```mistakes
- **Signing by hand and forgetting.** `dnssec-signzone`'s signatures last thirty days; then every answer is bogus and the domain fails for every validating resolver. Sign again from a timer, or let named do it with `dnssec-policy`.
- **Editing the signed file.** The changed records no longer match their signatures. Edit the unsigned file, raise its serial, and sign again.
- **A DS that matches no key.** After a KSK change without a new DS, or after signing stops while the DS stays, the zone is bogus. Remove the DS first, wait its TTL, then stop signing.
- **Expecting a new DS to work at once.** Resolvers that cached the parent's proof of no DS treat the zone as insecure until its TTL runs out, a day for many TLDs. Add the DS well before anything relies on it.
- **Sending the parent the ZSK's DS.** The DS is the KSK's, the key with the SEP bit, flags `257`; `dnssec-dsfromkey -f` picks it.
- **A new key that signs at once.** Resolvers holding the old DNSKEY set cannot check its signatures. Publish it for the set's TTL first, and keep the old key published until its signatures have expired from caches.
- **Expecting `ad` from the zone's own server.** It answers from its copy with `aa`, unchecked. Check with `delv`, or from a resolver elsewhere.
- **`delv` without `-a` under a root of your own.** It trusts the internet's root key and says `broken trust chain`.
- **A TLSA record in an unsigned zone.** Clients ignore it: without `ad` it proves nothing. And a certificate renewed with a new key fails until its record is published.
- **A chroot missing a file.** named fails to start, or a zone fails to load; `named-checkconf -t DIR -z` finds it first. Where AppArmor runs, the profile has to allow the chroot's paths too.
```

```quiz
id: ds-insecure
question: "Through a validating resolver, `dig ns.nic.test` has `ad` and `dig www.shop.test` does not. `test.` is signed and `shop.test` is not. What did the resolver find for `www.shop.test`?"
options:
  - text: "A signed NSEC record in `test.` proving `shop.test` has no DS, so the answer is insecure, and good"
    correct: true
  - "A bad signature, so the answer is bogus"
  - "No trust anchor for the name"
  - "Nothing: it did not check"
explain: "A parent that does not hold a DS for a child proves it, with a signed NSEC record, so that an attacker cannot strip the DS out of a reply. Answers below a proven insecure delegation are given without `ad`. A bogus one would have been `SERVFAIL`."
```

```quiz
id: ds-which-key
question: "A zone has a KSK, flags `257`, and a ZSK, flags `256`. Which key is the parent's DS record a hash of?"
options:
  - text: "The KSK"
    correct: true
  - "The ZSK"
  - "Both, in two DS records"
  - "Neither: a DS is a hash of the zone's SOA"
explain: "The KSK signs the DNSKEY set and is the zone's secure entry point; the DS points at it. The ZSK, which signs everything else, can then change without the parent."
```

```quiz
id: ds-edit-signed
question: "An administrator fixes an address in `db.lab.test.signed`, the file named loads, and reloads the zone. What do clients of validating resolvers get for that name?"
options:
  - text: "`SERVFAIL`: the record no longer matches its signature, so the answer is bogus"
    correct: true
  - "The new address, with `ad`"
  - "The new address, without `ad`"
  - "The old address, from the signature"
explain: "A signature covers exactly the records it was made over. The fix goes into the unsigned file, with a higher serial, and the zone is signed again."
```

```quiz
id: ds-expired
question: "A zone was signed with `dnssec-signzone`'s defaults five weeks ago and never since. What happens?"
options:
  - text: "Its signatures expired after thirty days: validating resolvers answer `SERVFAIL` for every name in it"
    correct: true
  - "Nothing: signatures do not expire while the key is valid"
  - "named signs it again when the signatures expire"
  - "Resolvers fall back to treating it as unsigned"
explain: "Each RRSIG has an expiration time. A zone signed by hand has to be signed again before it, from a timer; under `dnssec-policy`, named does it."
```

```quiz
id: ds-prepublish
question: "Why does a new zone-signing key go into the DNSKEY set an hour, the set's TTL, before it signs anything?"
options:
  - text: "So that every resolver's cached copy of the set has the key before it sees a signature made with it"
    correct: true
  - "So that the parent can add a DS for it"
  - "Because named loads new keys only once an hour"
  - "So that the old key's signatures expire first"
explain: "A resolver that cached the DNSKEY set without the new key cannot check its signatures, and would find the answers bogus. The parent's DS is a hash of the KSK, which a ZSK rollover does not touch."
```

```quiz
id: ds-tlsa-fields
question: "A TLSA record at `_25._tcp.mail.example.org` reads `3 1 1` and a hash. What does a client compare it with?"
options:
  - text: "The SHA-256 hash of the public key in the certificate the server sends, whoever signed the certificate"
    correct: true
  - "The SHA-256 hash of the certificate authority's certificate"
  - "The hash of the whole certificate, which changes at every renewal"
  - "The server's IPv4 address"
explain: "Usage 3 is the server's own certificate, selector 1 its public key, matching type 1 SHA-256. A renewal with the same key still matches."
```

```quiz
id: ds-chroot
question: "named runs with `-u bind -t /var/lib/named`, and named.conf has `file \"/etc/bind/db.lab.test\";`. Which file does it read?"
options:
  - text: "`/var/lib/named/etc/bind/db.lab.test`"
    correct: true
  - "`/etc/bind/db.lab.test`"
  - "`/var/lib/named/db.lab.test`"
  - "Neither: named refuses absolute paths in a chroot"
explain: "named chroots before it reads its configuration, so every path in it is inside the directory. `named-checkconf -t /var/lib/named -z` reads them the same way."
```

```task
id: ds-sign
title: A signed lab.test
goal: |
  Sign `lab.test` on `lab1` by hand: a key-signing key and a zone-signing key, both `ECDSAP256SHA256`, their files in `/etc/bind/keys`, with `dnssec-signzone`, and have named serve the signed zone. Add `ftp.lab.test`, `A` `10.200.1.21`, to the zone, signed like the rest. Then link it to its parent: put its DS into the world's `test.` zone, `/etc/world/db.test`, sign that again with its key in `/etc/world/keys`, and restart the unit `world`. With the lab's root key as the trust anchor, `delv` must fully validate `www.lab.test` and `ftp.lab.test`.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dns-lab zones'
hints:
  - '`dnssec-keygen -K /etc/bind/keys -a ECDSAP256SHA256 -f KSK lab.test` makes the KSK; without `-f KSK`, the ZSK.'
  - '`dnssec-signzone -K keys -S -o lab.test db.lab.test`, in `/etc/bind`, writes `db.lab.test.signed`; point the zone''s `file` at it and `rndc reconfig`. A record added later means signing again.'
  - '`dnssec-dsfromkey -f /etc/bind/db.lab.test.signed lab.test` prints the DS; the world''s zones are signed with `-z`, as their one key does both jobs. The lab''s root key is in `/etc/bind/named.conf.root-hints`, for `delv -a`, and `rndc flushtree lab.test` drops a proof of no DS the resolver may still hold.'
checks:
  - name: named serves lab.test signed
    run: |
      lab run 'rndc zonestatus lab.test | grep "^secure"'
    expect: "secure: yes"
  - name: lab.test has a KSK and a ZSK, both algorithm 13
    run: |
      lab run 'dig +short @10.200.1.2 lab.test DNSKEY | awk "{print \$1, \$3}" | sort -u'
    expect: |
      256 13
      257 13
  - name: each published key's private half is in /etc/bind/keys
    run: |
      lab run 'n=; for t in $(dig +multi +norecurse @10.200.1.2 lab.test DNSKEY | sed -n "s/.*key id = \([0-9]*\).*/\1/p"); do n=1; [ -e /etc/bind/keys/Klab.test.+013+$(printf %05d $t).private ] || echo "no private key for $t"; done; [ "$n" ] && echo checked || echo "no keys published"'
    expect: "checked"
  - name: delv fully validates www.lab.test
    run: |
      lab run 'sed -n "/trust-anchors/,/^};/p" /etc/bind/named.conf.root-hints > /run/check.anchor; rndc flushtree lab.test; delv -a /run/check.anchor www.lab.test 2>&1 | head -n 1'
    expect: "; fully validated"
  - name: delv fully validates ftp.lab.test at 10.200.1.21
    run: |
      lab run 'sed -n "/trust-anchors/,/^};/p" /etc/bind/named.conf.root-hints > /run/check.anchor; rndc flushtree lab.test; delv -a /run/check.anchor ftp.lab.test 2>&1 | awk "NR == 1 {print} \$4 == \"A\" {print \$5}"'
    expect: |
      ; fully validated
      10.200.1.21
solution: |
  lab run 'cd /etc/bind && mkdir keys && dnssec-keygen -q -K keys -a ECDSAP256SHA256 -f KSK lab.test && dnssec-keygen -q -K keys -a ECDSAP256SHA256 lab.test && echo "ftp IN A 10.200.1.21" >> db.lab.test && sed -i "s/2026103101 ; serial/2026103102 ; serial/" db.lab.test && dnssec-signzone -q -K keys -S -o lab.test db.lab.test && sed -i "s|/etc/bind/db.lab.test\";|/etc/bind/db.lab.test.signed\";|" named.conf.local && rndc reconfig && cd /etc/world && dnssec-dsfromkey -f /etc/bind/db.lab.test.signed lab.test >> db.test && dnssec-signzone -q -K keys -S -z -o test -f db.test.signed db.test && systemctl restart world'
```

```task
id: ds-tlsa
title: The web server's key in DNS
goal: |
  `lab.test` on `lab1` is signed, by hand, with its keys in `/etc/bind/keys`, and `test.` holds its DS. A TLS server, the unit `web`, listens on `lab1` port `443` with the certificate in `/etc/ssl/lab/web.crt`. Publish a DANE record for it at the name a client connecting to `lab1.lab.test` port 443 looks up: the server's own certificate, matched by the SHA-256 hash of its public key. The record must validate with the lab's root key as the trust anchor.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dns-lab zones'
  lab run 'cd /etc/bind && mkdir keys && dnssec-keygen -q -K keys -a ECDSAP256SHA256 -f KSK lab.test && dnssec-keygen -q -K keys -a ECDSAP256SHA256 lab.test && sed -i "s/2026103101 ; serial/2026103102 ; serial/" db.lab.test && dnssec-signzone -q -K keys -S -o lab.test db.lab.test && sed -i "s|/etc/bind/db.lab.test\";|/etc/bind/db.lab.test.signed\";|" named.conf.local && rndc reconfig && cd /etc/world && dnssec-dsfromkey -f /etc/bind/db.lab.test.signed lab.test >> db.test && dnssec-signzone -q -K keys -S -z -o test -f db.test.signed db.test && systemctl restart world'
  lab run 'mkdir -p /etc/ssl/lab && openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 90 -subj /CN=lab1.lab.test -addext subjectAltName=DNS:lab1.lab.test -keyout /etc/ssl/lab/web.key -out /etc/ssl/lab/web.crt 2>/dev/null && systemd-run -q --unit=web openssl s_server -quiet -accept 443 -cert /etc/ssl/lab/web.crt -key /etc/ssl/lab/web.key -www'
hints:
  - 'The name is the port, the protocol and the host: `_443._tcp.lab1.lab.test`. Usage `3`, selector `1`, matching type `1`.'
  - '`openssl x509 -in FILE -noout -pubkey | openssl pkey -pubin -outform DER | sha256sum` is the hash.'
  - 'The record goes into the unsigned `db.lab.test`, with a higher serial, and the zone is signed again with `dnssec-signzone -K keys -S -o lab.test db.lab.test`, then reloaded.'
checks:
  - name: the TLSA record matches the certificate's key
    run: |
      lab run 'h=$(openssl x509 -in /etc/ssl/lab/web.crt -noout -pubkey | openssl pkey -pubin -outform DER | sha256sum | cut -d" " -f1); r=$(dig +short @10.200.1.2 _443._tcp.lab1.lab.test TLSA | tr -d " " | tr A-F a-f); [ "$r" = "311$h" ] && echo "3 1 1, the key" || echo "got: $r"'
    expect: "3 1 1, the key"
  - name: delv fully validates the record
    run: |
      lab run 'sed -n "/trust-anchors/,/^};/p" /etc/bind/named.conf.root-hints > /run/check.anchor; rndc flushtree lab.test; delv -a /run/check.anchor _443._tcp.lab1.lab.test TLSA 2>&1 | head -n 1'
    expect: "; fully validated"
  - name: openssl s_client verifies the server against the record
    run: |
      lab run 'openssl s_client -connect lab1.lab.test:443 -dane_tlsa_domain lab1.lab.test -dane_tlsa_rrdata "$(dig +short @10.200.1.2 _443._tcp.lab1.lab.test TLSA)" </dev/null 2>/dev/null | grep "^Verification"'
    expect: "Verification: OK"
  - name: the rest of lab.test still validates
    run: |
      lab run 'sed -n "/trust-anchors/,/^};/p" /etc/bind/named.conf.root-hints > /run/check.anchor; rndc flushtree lab.test; delv -a /run/check.anchor www.lab.test 2>&1 | head -n 1'
    expect: "; fully validated"
solution: |
  lab run 'cd /etc/bind && h=$(openssl x509 -in /etc/ssl/lab/web.crt -noout -pubkey | openssl pkey -pubin -outform DER | sha256sum | cut -d" " -f1) && echo "_443._tcp.lab1 IN TLSA 3 1 1 $h" >> db.lab.test && sed -i "s/2026103102 ; serial/2026103103 ; serial/" db.lab.test && dnssec-signzone -q -K keys -S -o lab.test db.lab.test && rndc reload lab.test'
```

```task
id: ds-harden
title: A quieter server in a chroot
goal: |
  On `lab1`, have named answer no one with its version or its hostname, and run it as the user `bind` chrooted into `/var/lib/named`, started by its unit as before, so that it stays that way when the unit restarts. Its configuration is still edited in `/etc/bind`: the file at `/etc/bind/named.conf` is the one named reads. Both zones, recursion and `rndc` must still work.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dns-lab zones'
hints:
  - '`version none;` and `hostname none;` go in `options`.'
  - 'named reads `-t DIR` from `OPTIONS` in `/etc/default/named`, and then finds every path in its configuration under DIR: the configuration itself, the zone files, the root hints in `/etc/world`, `/var/cache/bind` and `/run/named`.'
  - 'Moving `/etc/bind` into the tree and linking it back keeps one copy; `named-checkconf -t DIR -z` reads everything as named will.'
checks:
  - name: named runs as bind, chrooted into /var/lib/named, after a restart
    run: |
      lab run 'systemctl restart named && p=$(systemctl show -P MainPID named) && echo "$(ps -o user= -p $p) $(readlink /proc/$p/root)"'
    expect: "bind /var/lib/named"
  - name: named reads the configuration at /etc/bind
    run: |
      lab run '[ /etc/bind/named.conf -ef /var/lib/named/etc/bind/named.conf ] && echo same'
    expect: "same"
  - name: version.bind gets no answer, from lab1 or from the world
    run: |
      lab run 'dig @127.0.0.1 CH TXT version.bind | grep -o "ANSWER: [0-9]*"; ip netns exec world dig @10.53.0.254 CH TXT version.bind | grep -o "ANSWER: [0-9]*"'
    expect: |
      ANSWER: 0
      ANSWER: 0
  - name: hostname.bind gets no answer
    run: |
      lab run 'dig @127.0.0.1 CH TXT hostname.bind | grep -o "ANSWER: [0-9]*"'
    expect: "ANSWER: 0"
  - name: both zones answer
    run: |
      lab run 'dig +short @127.0.0.1 www.lab.test; dig +short @127.0.0.1 -x 10.200.2.2'
    expect: |
      lab1.lab.test.
      10.200.1.2
      lab2.lab.test.
  - name: names elsewhere still resolve
    run: |
      lab run 'dig +short @127.0.0.1 www.shop.test | tail -n 1'
    expect: "10.53.0.80"
  - name: rndc still works
    run: |
      lab run 'rndc status | tail -n 1'
    expect: "server is up and running"
solution: |
  lab run 'printf "%s\n" "options {" "    directory \"/var/cache/bind\";" "    version none;" "    hostname none;" "};" > /etc/bind/named.conf.options && systemctl stop named && mkdir -p /var/lib/named/etc/world /var/lib/named/var/cache /var/lib/named/var/lib && mv /etc/bind /var/lib/named/etc/ && ln -s /var/lib/named/etc/bind /etc/bind && cp /etc/world/root.hints /var/lib/named/etc/world/ && mv /var/cache/bind /var/lib/named/var/cache/ && mv /var/lib/bind /var/lib/named/var/lib/ && install -d -o bind -g bind /var/lib/named/run/named && sed -i "s|^OPTIONS=.*|OPTIONS=\"-u bind -t /var/lib/named\"|" /etc/default/named && named-checkconf -t /var/lib/named -z >/dev/null && systemctl start named'
```
