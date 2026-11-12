---
id: records
title: "Records"
summary: "Read the records a zone holds, A, AAAA, CNAME, MX, NS, SOA, TXT, SRV and PTR, with their five fields and what each type's data means, through `dig`, `host` and `nslookup`, with the flags, TTLs and statuses each tool shows or hides."
minutes: 45
objectives:
  - Read a record's five fields, and say what an RRset is
  - Look up A, AAAA, CNAME, MX, NS, SOA, TXT and SRV records, and say what each one's data means
  - Look up an address's name with `dig -x`, and build the reverse name for IPv4 and IPv6
  - Read the same answers with `host` and `nslookup`, and say what each tool leaves out
  - Tell a name that does not exist from a name with no record of the type asked
sources:
  - title: "RFC 1035: Domain Names, Implementation and Specification (3.3 Standard RRs)"
    url: https://www.rfc-editor.org/rfc/rfc1035
  - title: "RFC 3596: DNS Extensions to Support IP Version 6"
    url: https://www.rfc-editor.org/rfc/rfc3596
  - title: "RFC 2782: A DNS RR for specifying the location of services (DNS SRV)"
    url: https://www.rfc-editor.org/rfc/rfc2782
  - title: "RFC 7208: Sender Policy Framework (SPF)"
    url: https://www.rfc-editor.org/rfc/rfc7208
  - title: "RFC 8482: Providing Minimal-Sized Responses to DNS Queries That Have QTYPE=ANY"
    url: https://www.rfc-editor.org/rfc/rfc8482
  - title: "BIND 9 Administrator Reference Manual: host"
    url: https://bind9.readthedocs.io/en/stable/manpages.html#host-dns-lookup-utility
  - title: "BIND 9 Administrator Reference Manual: nslookup"
    url: https://bind9.readthedocs.io/en/stable/manpages.html#nslookup-query-internet-name-servers-interactively
resources:
  - title: "IANA: Domain Name System (DNS) Parameters"
    url: https://www.iana.org/assignments/dns-parameters/dns-parameters.xhtml
    kind: reference
    note: "Every record type's number and the RFC that defines it, from A, 1, onwards."
  - title: "RFC 7505: A \"Null MX\" No Service Resource Record"
    url: https://www.rfc-editor.org/rfc/rfc7505
    kind: reference
    note: "How a domain says that it takes no mail at all, with `MX 0 .`."
  - title: "Cloudflare: DNS record types"
    url: https://www.cloudflare.com/learning/dns/dns-records/
    kind: guide
    note: "A page for each common type, with what it is for and an example."
---

## The lab's zone

This lesson reads `lab.test`, the zone the lab machine serves. In the lab machine:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/dns-lab zones
```

**`zones`** makes the lab's internet as `world` does, and also makes the machine's named the server of two zones of its own: **`lab.test`**, which `test.` delegates to it, and **`200.10.in-addr.arpa`**, the names of the addresses in `10.200.0.0/16`. *Authoritative zones* writes them; here they are already written, and you read them as any client would. The machine's resolver is the zone's server too, so its answers for `lab.test` carry `aa`.

## Five fields

```console runnable
$ dig +noall +answer lab1.lab.test
lab1.lab.test.		3600	IN	A	10.200.1.2
```

One line, one **resource record**, five fields:

- **`lab1.lab.test.`**, the **owner**: the name the record belongs to. The dot at the end is the root, so the name is complete, a **fully qualified** name.
- **`3600`**, the **TTL**, in seconds.
- **`IN`**, the **class**: internet. The others, `CH` (Chaos) and `HS` (Hesiod), are history, though `CH` lives on for a server's version, as *DNSSEC and hardening* shows.
- **`A`**, the **type**, which says how to read the rest.
- **`10.200.1.2`**, the **data**, for an `A` record an IPv4 address.

All the records of one owner, class and type are an **RRset**, which is the unit DNS works in: a question asks for an RRset, a reply sends all of it, and every record in it has the same TTL. A name can have several RRsets, one for each type. dig asks for several in one command, each question with its own name and type:

```console runnable
$ dig +noall +answer lab1.lab.test A lab1.lab.test AAAA lab.test NS lab.test TXT
lab1.lab.test.		3600	IN	A	10.200.1.2
lab1.lab.test.		3600	IN	AAAA	2001:db8:200:1::2
lab.test.		3600	IN	NS	ns1.lab.test.
lab.test.		3600	IN	TXT	"v=spf1 mx -all"
```

**`AAAA`**, *quad A*, is the IPv6 address, four times the size of an `A`. Upper or lower case and the final dot change nothing in a question:

```console runnable
$ dig +noall +answer WWW.Lab.TEST
www.lab.test.		3600	IN	CNAME	lab1.lab.test.
lab1.lab.test.		3600	IN	A	10.200.1.2
```

## Aliases: CNAME

```console runnable
$ dig +noall +answer www.lab.test
www.lab.test.		3600	IN	CNAME	lab1.lab.test.
lab1.lab.test.		3600	IN	A	10.200.1.2
```

**`CNAME`**, *canonical name*: `www.lab.test` is another name for `lab1.lab.test`, the real one. The resolver follows it and adds the target's records to the same answer. A question of any type about an alias gets the alias, followed:

```console runnable
$ dig +noall +answer www.lab.test MX
www.lab.test.		3600	IN	CNAME	lab1.lab.test.
```

`www.lab.test` has a CNAME, so it has nothing else: a name with a CNAME may hold no other record, as every question about it must be answered with the target's. The MX question was asked again of `lab1.lab.test`, which has none, so only the CNAME came back. That rule is why a zone's own name, `lab.test`, can never be a CNAME: it must hold the zone's SOA and NS records. The "CNAME at the apex" some DNS providers sell is their server looking the target up and answering with its addresses, under names such as ALIAS, ANAME or CNAME flattening.

## Mail: MX

```console runnable
$ dig +noall +answer lab.test MX
lab.test.		3600	IN	MX	10 mail.lab.test.
```

**`MX`**, *mail exchanger*: mail for addresses `@lab.test` goes to `mail.lab.test`. The **`10`** is the **preference**: with several MX records, a sender tries the lowest number first, and those with the same number in any order. The target must be a name with an address of its own, never an address or a CNAME. A domain that takes no mail at all says so with `MX 0 .`, the *null MX*.

## The zone's own: NS and SOA

```console runnable
$ dig +noall +answer lab.test NS
lab.test.		3600	IN	NS	ns1.lab.test.
```

**`NS`**: the zone's servers, here one. The parent, `test.`, has a copy of this RRset, the delegation the walk in *How DNS works* followed; the two copies should match, and the zone's own is the one that counts.

**`+multiline`** prints a record across lines, with what each field means, which is how to read an **`SOA`**, *start of authority*, the record that every zone has exactly one of:

```console runnable
$ dig +multiline +noall +answer lab.test SOA
lab.test.		3600 IN	SOA ns1.lab.test. hostmaster.lab.test. (
				2026103101 ; serial
				3600       ; refresh (1 hour)
				600        ; retry (10 minutes)
				1209600    ; expire (2 weeks)
				300        ; minimum (5 minutes)
				)
```

- **`ns1.lab.test.`**, the **primary**: the server where the zone is edited.
- **`hostmaster.lab.test.`**, the zone's contact, an email address with its `@` written as the first dot: `hostmaster@lab.test`.
- **`serial`**: the zone's version. Every change must raise it, and the date with two digits for the change of the day, `2026103101`, is the usual form. The secondaries in *Secondaries and zone transfers* compare it.
- **`refresh`**, **`retry`**, **`expire`**: how often a secondary checks the primary for a new serial, how soon it tries again after a failure, and after how long without an answer it stops answering for the zone at all. Two weeks here.
- **`minimum`**: the TTL for *no*, as *How DNS works* showed, five minutes. Its name is from the record's first definition, when it meant something else.

## Text: TXT

```console runnable
$ dig +noall +answer lab.test TXT
lab.test.		3600	IN	TXT	"v=spf1 mx -all"
```

**`TXT`** holds text, in quotes, for whatever reads it. Most of it today is for mail and for proving who owns a domain: **SPF** (`v=spf1`) says which servers may send mail as `@lab.test`, here those named by the MX, `mx`, and no other, `-all`. **DKIM** keys sit at names like `selector._domainkey.lab.test`, **DMARC** at `_dmarc.lab.test`, and services from certificate authorities to search engines ask for a TXT with a token they chose, to prove you control the zone.

## Services: SRV

```console runnable
$ dig +noall +answer _imaps._tcp.lab.test SRV
_imaps._tcp.lab.test.	3600	IN	SRV	0 1 993 mail.lab.test.
```

**`SRV`**: where a service runs, for clients that ask. The name is the service and the protocol, each with an underscore, then the domain: *IMAP over TLS, on TCP, for lab.test*. The data is the **priority** (lowest first, `0`), the **weight** (shares the load among those of the same priority, `1`), the **port**, **`993`**, and the **target**, `mail.lab.test`. Mail clients, XMPP, SIP, LDAP and Kerberos find their servers this way.

## Names for addresses: PTR

The other way round: which name has `10.200.2.2`? Addresses get names in a tree of their own, under **`in-addr.arpa`**, with the address's bytes reversed, so that the tree goes from the general to the particular as names do: `10.200.2.2` is **`2.2.200.10.in-addr.arpa`**. **`dig -x`** writes that name for you and asks for its **`PTR`**:

```console runnable
$ dig +noall +question +answer -x 10.200.2.2
;2.2.200.10.in-addr.arpa.	IN	PTR
2.2.200.10.in-addr.arpa. 3600	IN	PTR	lab2.lab.test.
```

**`+question`** shows the question dig built. The zone `200.10.in-addr.arpa` holds the names of `10.200.0.0/16`, and the machine serves it. Nothing ties a PTR to an A: the owner of the address block writes the one, the owner of the name the other, and a mail server that checks a sender's address checks that both agree.

IPv6 reverses each hex digit, a **nibble**, under **`ip6.arpa`**, with every zero written out:

```console runnable
$ dig +noall +question +authority -x 2001:db8:200:1::2
;2.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.1.0.0.0.0.0.2.0.8.b.d.0.1.0.0.2.ip6.arpa. IN PTR
8.B.D.0.1.0.0.2.IP6.ARPA. 86400	IN	SOA	8.B.D.0.1.0.0.2.IP6.ARPA. . 0 28800 7200 604800 86400
```

32 nibbles. No zone holds names for `2001:db8::/32`, the prefix kept for documentation, so the answer is *no*, from a zone named in capitals: one of named's **automatic empty zones**, which it serves for the private and documentation ranges so that their reverse lookups never leave the machine.

## ANY

```console runnable
$ dig +noall +answer lab.test ANY
lab.test.		3600	IN	SOA	ns1.lab.test. hostmaster.lab.test. 2026103101 3600 600 1209600 300
lab.test.		3600	IN	NS	ns1.lab.test.
lab.test.		3600	IN	MX	10 mail.lab.test.
lab.test.		3600	IN	TXT	"v=spf1 mx -all"
```

**`ANY`** asks for every RRset of a name. named, as the zone's server, sends all four. Do not rely on it: as small `ANY` questions with large replies were used to flood forged addresses, RFC 8482 lets a server answer with a single RRset, and resolvers and large providers do. Ask for the types you want.

## host and nslookup

**`host`** is dig's terse sibling, one sentence for each record:

```console runnable
$ host www.lab.test
www.lab.test is an alias for lab1.lab.test.
lab1.lab.test has address 10.200.1.2
lab1.lab.test has IPv6 address 2001:db8:200:1::2

$ host -t SRV _imaps._tcp.lab.test
_imaps._tcp.lab.test has SRV record 0 1 993 mail.lab.test.

$ host 10.200.2.2
2.2.200.10.in-addr.arpa domain name pointer lab2.lab.test.

$ host nothere.lab.test; echo "exit $?"
Host nothere.lab.test not found: 3(NXDOMAIN)
exit 1
```

With no type, `host` asks for the A, AAAA and MX records, and follows CNAMEs. **`-t`** names a type, an address does the reverse lookup, and a name that does not exist says **`NXDOMAIN`** and exits 1. **`nslookup`** is older, and found on every system, Windows included:

```console runnable
$ nslookup www.shop.test
Server:		127.0.0.1
Address:	127.0.0.1#53

Non-authoritative answer:
www.shop.test	canonical name = shop.test.
Name:	shop.test
Address: 10.53.0.80

$ nslookup -type=SOA lab.test
Server:		127.0.0.1
Address:	127.0.0.1#53

lab.test
	origin = ns1.lab.test
	mail addr = hostmaster.lab.test
	serial = 2026103101
	refresh = 3600
	retry = 600
	expire = 1209600
	minimum = 300

$ nslookup nothere.lab.test; echo "exit $?"
Server:		127.0.0.1
Address:	127.0.0.1#53

** server can't find nothere.lab.test: NXDOMAIN

exit 1
```

It starts with the server it asked, then the answer. **`Non-authoritative answer`** is nslookup's word for an answer without `aa`, here `shop.test`'s, from the resolver; `lab.test`'s had `aa`, so nslookup said nothing. **`** server can't find`** with the status is its *no*.

What each tool shows:

| | `dig` | `host` | `nslookup` |
| --- | --- | --- | --- |
| Status | `status:` | on failure | on failure |
| Flags | all | with `-v` | `aa` as *Non-authoritative* |
| TTLs | yes | with `-v` | with `-debug` |
| Records | as the zone has them | in sentences | in its own words |
| Exit status | 0 when it got a reply, even `NXDOMAIN` | 1 on failure | 1 on failure |

dig is the one to debug with, as it hides nothing; host and nslookup for a quick look.

## No such name, and no such record

```console runnable
$ dig +noall +comments +authority lab.test CAA | grep -E "status|SOA"
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 49694
lab.test.		300	IN	SOA	ns1.lab.test. hostmaster.lab.test. 2026103101 3600 600 1209600 300

$ dig +noall +comments +authority nothere.lab.test | grep -E "status|SOA"
;; ->>HEADER<<- opcode: QUERY, status: NXDOMAIN, id: 43701
lab.test.		300	IN	SOA	ns1.lab.test. hostmaster.lab.test. 2026103101 3600 600 1209600 300
```

Two kinds of *no*, which *Name resolution failures* met as statuses. `lab.test` exists but has no **`CAA`** record, the type that names the certificate authorities allowed to issue for a domain: **`NOERROR`** with an empty answer, called **NODATA**. `nothere.lab.test` does not exist at all: **`NXDOMAIN`**. Both carry the zone's SOA, for how long to keep the *no*. A program that asks for an AAAA and gets NODATA asks for the A next; one that gets NXDOMAIN stops.

```mistakes
- **A CNAME beside other records.** `named-checkzone` refuses the zone. A CNAME's name holds nothing else, so never put one at a zone's own name.
- **An MX or NS that points to a CNAME, or to an address.** Both must name a host with A or AAAA records of its own.
- **A changed zone, and the same serial.** Secondaries keep the old copy. Raise the serial with every change.
- **Writing an email address into an SOA with its `@`.** The contact is a name: `hostmaster.lab.test.`, and a dot inside the mailbox part is escaped as `\.`.
- **Building a reverse name in the forward order.** `10.200.2.2` is `2.2.200.10.in-addr.arpa`. `dig -x` does it for you.
- **Relying on `ANY`.** A server may answer it with a single record. Ask for each type.
- **Reading dig's exit status as found or not found.** It is 0 for an `NXDOMAIN` too. Read `status:`.
```

```quiz
id: rec-rrset
question: "A name has three A records, with TTLs 300, 300 and 3600 in the zone file. What does the zone's server do with them?"
options:
  - text: "Treats them as one RRset, which must have one TTL; named warns and gives all three the first one's"
    correct: true
  - "Sends each one with its own TTL"
  - "Sends only the one with the highest TTL"
  - "Refuses to load the zone"
explain: "Records of the same owner, class and type are one RRset, sent and cached as a whole, with one TTL. named loads the zone, warns that the TTLs differ, and uses the first."
```

```quiz
id: rec-cname
question: "Why can `lab.test` itself not be a CNAME to `lab1.lab.test`?"
options:
  - text: "A name with a CNAME may hold no other records, and a zone's own name must hold its SOA and NS records"
    correct: true
  - "A CNAME must point to another zone"
  - "CNAME records cannot have a TTL of 3600"
  - "Only `www` names may be CNAMEs"
explain: "Every question about a CNAME's name is answered with its target's records, so nothing else can live there. The apex needs SOA and NS, so providers fake it with ALIAS or flattening."
```

```quiz
id: rec-mx
question: "`lab.test` has `MX 10 mail.lab.test.` and `MX 20 backup.lab.test.`. Where does a sender deliver first?"
options:
  - text: "`mail.lab.test`, the lowest preference"
    correct: true
  - "`backup.lab.test`, the highest preference"
  - "Either, at random"
  - "Both, a copy each"
explain: "The lowest number is tried first; the higher ones take the mail when it cannot be reached. Equal numbers share the mail in any order."
```

```quiz
id: rec-ptr
question: "Which name holds the PTR record for `192.0.2.17`?"
options:
  - text: "`17.2.0.192.in-addr.arpa`"
    correct: true
  - "`192.0.2.17.in-addr.arpa`"
  - "`192.0.2.in-addr.arpa`"
  - "`17.2.0.192.ip6.arpa`"
explain: "The bytes are reversed, so that the tree goes from the general to the particular, as names do, and delegations can follow address blocks."
```

```quiz
id: rec-nodata
question: "`dig lab.test AAAA` says `status: NOERROR`, with an empty answer section and the zone's SOA in the authority section. What does that mean?"
options:
  - text: "`lab.test` exists, and has no AAAA record"
    correct: true
  - "`lab.test` does not exist"
  - "The server failed to look it up"
  - "The answer was too large for UDP"
explain: "NODATA: the name exists, with records of other types, and none of this one. `NXDOMAIN` would mean no records of any type."
```

```task
id: rec-mail
title: Where the mail goes
goal: |
  Find the host that receives mail for addresses `@lab.test`, and its IPv4 address, from the zone's records, in the lab machine. Write the host's name, and on a second line its address, to `/home/learner/lab/dns/records/mail.txt`.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dns-lab zones'
  rm -rf /home/learner/lab/dns/records; mkdir -p /home/learner/lab/dns/records
hints:
  - 'Mail for a domain goes where its MX record says.'
  - 'The MX names a host; that host''s A record has its address.'
checks:
  - name: mail.txt has the host and its address
    run: |
      sed 's/[[:space:]]*$//; s/\.$//' /home/learner/lab/dns/records/mail.txt
    expect: |
      mail.lab.test
      10.200.1.2
solution: |
  lab run 'dig +short lab.test MX; dig +short mail.lab.test'
  printf '%s\n' mail.lab.test 10.200.1.2 > /home/learner/lab/dns/records/mail.txt
```

```task
id: rec-reverse
title: Whose address
goal: |
  In the lab machine, find which name has the address `10.200.2.2`, and the name its PTR record is kept under. Write the host's name, and on a second line the PTR record's name, to `/home/learner/lab/dns/records/reverse.txt`.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dns-lab zones'
  rm -rf /home/learner/lab/dns/records; mkdir -p /home/learner/lab/dns/records
hints:
  - '`dig -x ADDRESS` asks for the PTR record of an address.'
  - '`+question` shows the name dig built for it.'
checks:
  - name: reverse.txt has the host and the PTR record's name
    run: |
      sed 's/[[:space:]]*$//; s/\.$//' /home/learner/lab/dns/records/reverse.txt
    expect: |
      lab2.lab.test
      2.2.200.10.in-addr.arpa
solution: |
  lab run 'dig +noall +question +answer -x 10.200.2.2'
  printf '%s\n' lab2.lab.test 2.2.200.10.in-addr.arpa > /home/learner/lab/dns/records/reverse.txt
```

```task
id: rec-soa
title: When a secondary gives up
goal: |
  From `lab.test`'s SOA record, in the lab machine, find the zone's serial, and how many seconds a secondary keeps answering for the zone when it cannot reach the primary. Write the serial, and on a second line the seconds, to `/home/learner/lab/dns/records/soa.txt`.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dns-lab zones'
  rm -rf /home/learner/lab/dns/records; mkdir -p /home/learner/lab/dns/records
hints:
  - '`dig +multiline lab.test SOA` names each field.'
  - 'The field you want is the one after refresh and retry.'
checks:
  - name: soa.txt has the serial and the expire
    run: |
      sed 's/[[:space:]]*$//' /home/learner/lab/dns/records/soa.txt
    expect: |
      2026103101
      1209600
solution: |
  lab run 'dig +multiline +noall +answer lab.test SOA'
  printf '%s\n' 2026103101 1209600 > /home/learner/lab/dns/records/soa.txt
```
