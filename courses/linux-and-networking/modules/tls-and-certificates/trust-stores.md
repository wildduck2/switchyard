---
id: trust-stores
title: "Trust stores"
summary: "Where Ubuntu keeps the CAs it trusts, `/etc/ssl/certs` and its bundle, built by `update-ca-certificates` from Mozilla's list and `/usr/local/share/ca-certificates`; which programs read it and how each fails when a certificate's CA is not in it; giving one program its own CA file; adding a private root for the whole system, distrusting a public one and taking both back; hashed CA directories made by `openssl rehash` and `c_rehash`; and the stores of other systems and programs: `/etc/pki` on Red Hat's family, browsers, Java and Node.js."
minutes: 40
objectives:
  - Find the system's CA bundle and CA directory, and the files they are built from
  - Add a private root CA to the system store with `update-ca-certificates`, and remove it
  - Distrust one of the public CAs in `/etc/ca-certificates.conf`
  - Give one program its own CA file with `--cacert`, `-CAfile`, `SSL_CERT_FILE` or `CURL_CA_BUNDLE`
  - Make a CA directory for `-CApath` with `openssl rehash` or `c_rehash`
sources:
  - title: "update-ca-certificates(8)"
    url: https://manpages.ubuntu.com/manpages/noble/man8/update-ca-certificates.8.html
  - title: "Ubuntu Server: Install a root CA certificate in the trust store"
    url: https://documentation.ubuntu.com/server/how-to/security/install-a-root-ca-certificate-in-the-trust-store/
  - title: "openssl-rehash(1ssl)"
    url: https://docs.openssl.org/3.5/man1/openssl-rehash/
  - title: "openssl-verification-options(1ssl): Trusted Certificate Options"
    url: https://docs.openssl.org/3.5/man1/openssl-verification-options/
resources:
  - title: "Mozilla's CA Certificate Program"
    url: https://wiki.mozilla.org/CA
    kind: guide
    note: "How a CA gets into the list most Linux systems trust, the audits it must pass, and how one is removed."
  - title: "Chrome Root Program Policy"
    url: https://www.chromium.org/Home/chromium-security/root-ca-policy/
    kind: docs
    note: "The list Chrome trusts in place of the system's, and the rules for the CAs on it."
  - title: "update-ca-trust(8)"
    url: https://www.mankier.com/8/update-ca-trust
    kind: reference
    note: "The Red Hat family's tool: anchors in `/etc/pki/ca-trust/source/anchors`, the bundles it writes under `/etc/pki/ca-trust/extracted`."
  - title: "Node.js: NODE_EXTRA_CA_CERTS"
    url: https://nodejs.org/api/cli.html#node_extra_ca_certsfile
    kind: docs
    note: "Node.js carries its own copy of Mozilla's list; this adds a private CA to it."
  - title: "curl: SSL CA certificates"
    url: https://curl.se/docs/sslcerts.html
    kind: article
    note: "Where curl looks for CAs, the options and variables that change it, and what error 60 means; the page every curl certificate error points to."
---

## The system's store

Checking a server's certificate ends at a root, which the client has to trust already. Ubuntu keeps those roots in **`/etc/ssl/certs`**, and OpenSSL, and the programs built on it, look there:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/web-lab

$ sudo /usr/local/lib/lab/tls-lab

$ openssl version -d; ls -l /usr/lib/ssl/cert.pem /usr/lib/ssl/certs
OPENSSLDIR: "/usr/lib/ssl"
lrwxrwxrwx 1 root root 34 Sep 30 18:46 /usr/lib/ssl/cert.pem -> /etc/ssl/certs/ca-certificates.crt
lrwxrwxrwx 1 root root 14 Apr  7  2026 /usr/lib/ssl/certs -> /etc/ssl/certs

$ ls /etc/ssl; ls -l /etc/ssl/certs | grep ISRG_Root_X1
certs  lab  openssl.cnf  private
lrwxrwxrwx 1 root root     16 Oct 29 09:43 4042bcee.0 -> ISRG_Root_X1.pem
lrwxrwxrwx 1 root root     51 Oct 29 09:43 ISRG_Root_X1.pem -> /usr/share/ca-certificates/mozilla/ISRG_Root_X1.crt

$ grep -c BEGIN /etc/ssl/certs/ca-certificates.crt; ls /usr/share/ca-certificates/mozilla | wc -l
121
121

$ grep -v '^#' /etc/ca-certificates.conf | head -3; ls /usr/local/share/ca-certificates
mozilla/ACCVRAIZ1.crt
mozilla/AC_RAIZ_FNMT-RCM.crt
mozilla/AC_RAIZ_FNMT-RCM_SERVIDORES_SEGUROS.crt
```

- **`OPENSSLDIR`**: where OpenSSL looks by default. Its **`cert.pem`**, one file, and **`certs`**, a directory, lead to `/etc/ssl/certs`.
- **`/etc/ssl/certs/ca-certificates.crt`**: the **bundle**, every trusted root in one PEM file, one after the other: 121 here.
- **`ISRG_Root_X1.pem`**: one root, a link to the file it came from; **`4042bcee.0`**, a link named by the hash of its subject, which is how OpenSSL finds it in a directory, as *A CA directory* shows.
- **`/usr/share/ca-certificates/mozilla`**: the roots the `ca-certificates` package ships, Mozilla's list for servers, one `.crt` each.
- **`/etc/ca-certificates.conf`**: which of them the system trusts, one line each.
- **`/usr/local/share/ca-certificates`**: the place for CAs of your own, empty now.
- **`/etc/ssl/private`**: private keys, mode 710 and group `ssl-cert`; nothing in it is about trust.

Python's `ssl` module shows the same two paths, and the variables that change them:

```console runnable
$ python3 -c 'import ssl; print(ssl.get_default_verify_paths())'
DefaultVerifyPaths(cafile='/usr/lib/ssl/cert.pem', capath='/usr/lib/ssl/certs', openssl_cafile_env='SSL_CERT_FILE', openssl_cafile='/usr/lib/ssl/cert.pem', openssl_capath_env='SSL_CERT_DIR', openssl_capath='/usr/lib/ssl/certs')
```

## A CA the system does not know

`shop.test`'s certificate comes from the lab's CA, which no store trusts yet. A server for it, sending the issuing CA's certificate too:

```console runnable
$ sudo systemd-run --unit tls-demo openssl s_server -accept 443 -cert /etc/ssl/lab/shop.test.crt -key /etc/ssl/lab/shop.test.key -cert_chain /srv/ca/issuing/ca.crt -www
Running as unit: tls-demo.service; invocation ID: 613d8281ea5f4ec8be46751b64322eeb

$ sleep 1; curl -sS -o /dev/null https://shop.test/; echo "curl $?"
curl: (60) SSL certificate OpenSSL verify result: unable to get local issuer certificate (20)
More details here: https://curl.se/docs/sslcerts.html

curl failed to verify the legitimacy of the server and therefore could not
establish a secure connection to it. To learn more about this situation and
how to fix it, please visit the webpage mentioned above.
curl 60

$ curl -sS -o /dev/null -v https://shop.test/ 2>&1 | grep -E 'CAfile|CApath'
*   CAfile: /etc/ssl/certs/ca-certificates.crt
*   CApath: /etc/ssl/certs

$ python3 -c 'import urllib.request; urllib.request.urlopen("https://shop.test/")' 2>&1 | tail -1
urllib.error.URLError: <urlopen error [SSL: CERTIFICATE_VERIFY_FAILED] certificate verify failed: unable to get local issuer certificate (_ssl.c:1081)>

$ wget -O /dev/null https://shop.test/ 2>&1 | grep ERROR; wget -q -O /dev/null https://shop.test/; echo "wget $?"
ERROR: The certificate of 'shop.test' is not trusted.
ERROR: The certificate of 'shop.test' doesn't have a known issuer.
wget 5

$ openssl s_client -connect shop.test:443 -servername shop.test -brief </dev/null 2>&1 | grep -E '^Verif'
Verification error: unable to get local issuer certificate
```

- **curl** exits **60**, a certificate it cannot verify, and names OpenSSL's error **20**: the chain ends at a CA whose issuer is not in the store. `-v` shows the bundle and the directory it read.
- **Python** raises **`CERTIFICATE_VERIFY_FAILED`** with the same reason; **wget** exits **5**, a TLS verification failure.
- **`s_client`** goes on, as it is for looking, and says so in **`Verification error`**. The others stop before sending a byte of HTTP.
- Each found the issuing CA in what the server sent, and no root in the store above it.

## One program, one CA file

A program can be given a CA file of its own, for one command, in place of the store:

```console runnable
$ curl -sS -o /dev/null -w '%{http_code}\n' --cacert /srv/ca/root/ca.crt https://shop.test/
200

$ CURL_CA_BUNDLE=/srv/ca/root/ca.crt curl -sS -o /dev/null -w '%{http_code}\n' https://shop.test/
200

$ SSL_CERT_FILE=/srv/ca/root/ca.crt python3 -c 'import urllib.request; print(urllib.request.urlopen("https://shop.test/").status)'
200

$ wget -q -O /dev/null --ca-certificate=/srv/ca/root/ca.crt https://shop.test/; echo "wget $?"
wget 0

$ SSL_CERT_FILE=/srv/ca/root/ca.crt openssl s_client -connect shop.test:443 -servername shop.test -brief </dev/null 2>&1 | grep -E '^Verif'
Verification: OK
```

- **`--cacert`**, and **`CURL_CA_BUNDLE`**, for curl; **`--ca-certificate`** for wget; **`-CAfile`** for OpenSSL's own commands.
- **`SSL_CERT_FILE`**, and **`SSL_CERT_DIR`** for a directory: read by OpenSSL itself, so by every program that uses its default paths, Python and `s_client` here.
- Each **replaces** the store: with only the lab's root, a public site would now fail. For one private CA among public ones, the system store is the place.

## Adding a CA for everyone

**`update-ca-certificates`** builds `/etc/ssl/certs` and the bundle from `/etc/ca-certificates.conf` and from every **`.crt`** file under `/usr/local/share/ca-certificates`:

```console runnable
$ sudo cp /srv/ca/root/ca.crt /usr/local/share/ca-certificates/lab-root.crt

$ sudo update-ca-certificates
Updating certificates in /etc/ssl/certs...
rehash: warning: skipping ca-certificates.crt, it does not contain exactly one certificate or CRL
1 added, 0 removed; done.
Running hooks in /etc/ca-certificates/update.d...
done.

$ ls -l /etc/ssl/certs | grep lab-root; grep -c BEGIN /etc/ssl/certs/ca-certificates.crt
lrwxrwxrwx 1 root root     12 Oct 31 23:30 5f1eee53.0 -> lab-root.pem
lrwxrwxrwx 1 root root     45 Oct 31 23:30 lab-root.pem -> /usr/local/share/ca-certificates/lab-root.crt
122

$ curl -sS -o /dev/null -w '%{http_code}\n' https://shop.test/; python3 -c 'import urllib.request; print(urllib.request.urlopen("https://shop.test/").status)'; wget -q -O /dev/null https://shop.test/; echo "wget $?"
200
200
wget 0
```

- **`1 added`**: the lab's root, linked in as **`lab-root.pem`** and by its hash, and appended to the bundle, now **122**.
- **`rehash: warning`**: the hash links are made by `openssl rehash`, which skips the bundle, as it holds more than one certificate. It is harmless.
- **`Running hooks`**: scripts in `/etc/ca-certificates/update.d` that copy the change to other stores, Java's when it is installed.
- All three programs pass now, with no options.

Only the root goes in. The issuing CA is the server's to send, as `tls-demo` does; trusting it as well would keep a client working with a server that forgets it, and hide that fault from you. `openssl verify` shows the difference, as it gets no chain from a server:

```console runnable
$ openssl verify /etc/ssl/lab/shop.test.crt; openssl verify -untrusted /srv/ca/issuing/ca.crt /etc/ssl/lab/shop.test.crt
CN=shop.test
error 20 at 0 depth lookup: unable to get local issuer certificate
error /etc/ssl/lab/shop.test.crt: verification failed
/etc/ssl/lab/shop.test.crt: OK
```

The file name matters: a CA saved as `.pem` there is not read at all.

```console runnable
$ sudo cp /srv/ca/issuing/ca.crt /usr/local/share/ca-certificates/lab-issuing.pem; sudo update-ca-certificates | grep added
0 added, 0 removed; done.

$ sudo rm /usr/local/share/ca-certificates/lab-issuing.pem
```

## Distrusting a CA

A public CA the system should stop trusting, after a breach, or one it never needs, is marked in **`/etc/ca-certificates.conf`**: a line starting with **`!`** distrusts the file it names. `sed` writes the `!` as **`\x21`**, its code, so the shell never sees one:

```console runnable
$ grep -n Amazon_Root_CA_1 /etc/ca-certificates.conf
21:mozilla/Amazon_Root_CA_1.crt

$ sudo sed -i 's|^mozilla/Amazon_Root_CA_1.crt$|\x21&|' /etc/ca-certificates.conf; grep -n Amazon_Root_CA_1 /etc/ca-certificates.conf
21:!mozilla/Amazon_Root_CA_1.crt

$ sudo update-ca-certificates | grep added; ls /etc/ssl/certs | grep -c Amazon_Root_CA_1
rehash: warning: skipping ca-certificates.crt, it does not contain exactly one certificate or CRL
0 added, 1 removed; done.
0
```

- **`1 removed`**: its links, and its place in the bundle, are gone. The `rehash` warning goes to stderr, past `grep`. The package's file stays, and an upgrade of `ca-certificates` keeps the `!`.
- Deleting the link in `/etc/ssl/certs` by hand would last only until the next `update-ca-certificates`.
- **`dpkg-reconfigure ca-certificates`** asks the same in a dialog, a list to tick, and also whether new CAs in a package upgrade are trusted at once.

Taking the `!` off trusts it again:

```console runnable
$ sudo sed -i 's|^.mozilla/Amazon_Root_CA_1.crt$|mozilla/Amazon_Root_CA_1.crt|' /etc/ca-certificates.conf; sudo update-ca-certificates | grep added
rehash: warning: skipping ca-certificates.crt, it does not contain exactly one certificate or CRL
1 added, 0 removed; done.
```

## Taking a CA out

A CA of your own goes the same way it came: remove the file, and update.

```console runnable
$ sudo rm /usr/local/share/ca-certificates/lab-root.crt; sudo update-ca-certificates | grep added
0 added, 0 removed; done.

$ curl -sS -o /dev/null https://shop.test/; echo "curl $?"
curl: (60) SSL certificate OpenSSL verify result: unable to get local issuer certificate (20)
More details here: https://curl.se/docs/sslcerts.html

curl failed to verify the legitimacy of the server and therefore could not
establish a secure connection to it. To learn more about this situation and
how to fix it, please visit the webpage mentioned above.
curl 60
```

**`0 removed`**, though it is gone: its link pointed at the deleted file, and broken links are cleared before the count, which is of the conf file's changes. **`update-ca-certificates --fresh`** removes every link in `/etc/ssl/certs` and makes them all again, for a directory that has links nothing explains.

## A CA directory

A directory of CAs, for **`-CApath`**, is not searched file by file: OpenSSL hashes the issuer's name of the certificate it checks and opens `HASH.0`. The links come from **`openssl rehash`**, or **`c_rehash`**, the older script for the same:

```console runnable
$ rm -rf ~/lab/cas; mkdir -p ~/lab/cas; cp /srv/ca/root/ca.crt ~/lab/cas/lab-root.pem; cp /srv/ca/issuing/ca.crt ~/lab/cas/lab-issuing.pem

$ openssl rehash -v ~/lab/cas; ls -l ~/lab/cas
Doing /home/learner/lab/cas
link lab-root.pem -> 5f1eee53.0
link lab-issuing.pem -> 967cd03e.0
total 8
lrwxrwxrwx 1 learner learner  12 Oct 31 23:30 5f1eee53.0 -> lab-root.pem
lrwxrwxrwx 1 learner learner  15 Oct 31 23:30 967cd03e.0 -> lab-issuing.pem
-rw-r--r-- 1 learner learner 648 Oct 31 23:30 lab-issuing.pem
-rw-r--r-- 1 learner learner 644 Oct 31 23:30 lab-root.pem

$ openssl x509 -in ~/lab/cas/lab-root.pem -noout -hash -subject
5f1eee53
subject=O=Lab, CN=Lab Root CA

$ openssl s_client -connect shop.test:443 -servername shop.test -CApath ~/lab/cas -brief </dev/null 2>&1 | grep -E '^Verif'
Verification: OK

$ curl -sS -o /dev/null -w '%{http_code}\n' --capath ~/lab/cas https://shop.test/
200

$ rm ~/lab/cas/*.0; c_rehash -v ~/lab/cas
Doing /home/learner/lab/cas
link lab-issuing.pem -> 967cd03e.0
link lab-issuing.pem -> 6b8cbac3.0
link lab-root.pem -> 5f1eee53.0
link lab-root.pem -> d94bedf6.0
```

- **`5f1eee53`**: the hash of the subject, `O=Lab, CN=Lab Root CA`. It stays the same each boot, as the subject does, though the key is new.
- **`c_rehash`** makes a second link for each, by the **old** hash, `openssl x509 -subject_hash_old`, which OpenSSL used before 1.0, for programs that still look by it.
- **`.0`**: the first certificate with that hash; a second with the same subject, a CA's new certificate beside its old, gets **`.1`**. CRLs get `.r0`.
- A file copied in without a link is never found: after each change, rehash.
- `/etc/ssl/certs` is such a directory, and so works as `CApath` too.

## Other systems, other stores

The Red Hat family, Fedora, RHEL, Rocky and Alma, keeps the same thing under **`/etc/pki`**, which Ubuntu does not have:

```console runnable
$ ls -d /etc/pki
ls: cannot access '/etc/pki': No such file or directory
```

There, a private root goes into **`/etc/pki/ca-trust/source/anchors/`**, and **`update-ca-trust`** writes the bundles, `/etc/pki/tls/certs/ca-bundle.crt` among them; `/etc/pki/tls` is where its OpenSSL keeps `openssl.cnf`, and `/etc/pki/tls/private` its keys.

Some programs do not read the system's store at all:

- **Firefox** keeps its own list in each profile, given a private CA in its certificate settings or by an enterprise policy.
- **Chrome** checks public sites against its own Chrome Root Store; on Linux, CAs a user adds go into the NSS database in `~/.pki/nssdb`.
- **Java** reads its `cacerts` keystore, changed with `keytool`; on Ubuntu, `ca-certificates-java` fills `/etc/ssl/certs/java/cacerts` from the system store, by the hook above.
- **Node.js** carries its own copy of Mozilla's list; **`NODE_EXTRA_CA_CERTS=FILE`** adds to it.
- **Python's `requests`** uses the `certifi` package's copy; **`REQUESTS_CA_BUNDLE`** points it at another.
- A **container** has its image's `/etc/ssl/certs`, not the host's.

## Cleaning up

```console runnable
$ sudo systemctl stop tls-demo; rm -rf ~/lab/cas
```

```mistakes
- **Saving a CA as `.pem` in `/usr/local/share/ca-certificates`.** `update-ca-certificates` reads only `.crt` files there, says `0 added`, and nothing changes. Name it `.crt`.
- **Trusting the issuing CA, or the server's own certificate, instead of the root.** It hides a server that does not send its chain, and breaks at the next renewal. Trust the root; the server sends the rest.
- **Deleting a link in `/etc/ssl/certs` to distrust a CA.** The next `update-ca-certificates` puts it back. Put `!` before its line in `/etc/ca-certificates.conf`.
- **Pointing `--cacert` or `SSL_CERT_FILE` at a private CA and expecting public sites to work.** Each replaces the whole store for that command.
- **Turning verification off, with `curl -k`, `wget --no-check-certificate` or `verify=False`.** Any server, or anyone between, passes then. Give the program the CA instead.
- **Copying CAs into a `-CApath` directory without rehashing.** OpenSSL opens `HASH.0` and nothing else; a file without its link is never found.
- **Expecting Firefox, Java or Node.js to follow the system store.** Each has its own, or its own copy, and needs the CA added there.
- **Trusting a CA file someone sent without checking it.** Compare its fingerprint, `openssl x509 -noout -fingerprint -sha256`, with one from its owner, by another way than the file came.
```

```quiz
id: trust-bundle
question: "Which file does Ubuntu's curl read the trusted roots from, unless told otherwise?"
options:
  - text: "`/etc/ssl/certs/ca-certificates.crt`"
    correct: true
  - "`/etc/ssl/private/ca.key`"
  - "`/usr/local/share/ca-certificates/ca.crt`"
  - "`/etc/ca-certificates.conf`"
explain: "`curl -v` shows `CAfile: /etc/ssl/certs/ca-certificates.crt` and `CApath: /etc/ssl/certs`. The conf file only lists which packaged roots go into it."
```

```quiz
id: trust-crt
question: "A root CA is copied to `/usr/local/share/ca-certificates/office.pem`, and `update-ca-certificates` says `0 added, 0 removed`. Why?"
options:
  - text: "Only files ending in `.crt` are read there"
    correct: true
  - "The file must be in DER"
  - "`update-ca-certificates` needs `--fresh` for new files"
  - "Private CAs must be listed in `/etc/ca-certificates.conf` first"
explain: "Renaming it `office.crt` and running `update-ca-certificates` again adds it, `1 added`."
```

```quiz
id: trust-distrust
question: "How is one of Mozilla's roots distrusted so that it stays distrusted through package upgrades?"
options:
  - text: "By putting `!` before its line in `/etc/ca-certificates.conf`, and running `update-ca-certificates`"
    correct: true
  - "By deleting its link in `/etc/ssl/certs`"
  - "By deleting its file in `/usr/share/ca-certificates/mozilla`"
  - "By removing it from the bundle with `sed`"
explain: "The bundle and the links are rebuilt from the conf file each time. The `!` line is kept by upgrades, as `dpkg-reconfigure ca-certificates` would write it."
```

```quiz
id: trust-cacert-replaces
question: "`curl --cacert office-root.crt https://example.org/`, a public site, fails with error 60. Why?"
options:
  - text: "`--cacert` replaces the store for that command, so the public roots are not trusted"
    correct: true
  - "`--cacert` needs a directory"
  - "Public sites cannot be fetched with a private CA installed"
  - "The office root is expired"
explain: "`--cacert`, `CURL_CA_BUNDLE` and `SSL_CERT_FILE` each name the only CAs to trust. A private CA that should sit beside the public ones goes in the system store."
```

```quiz
id: trust-hash
question: "Why does a `-CApath` directory need files named like `5f1eee53.0`?"
options:
  - text: "OpenSSL hashes the issuer's name and opens that file, rather than reading every certificate in the directory"
    correct: true
  - "The names are the certificates' serial numbers"
  - "They are the certificates' fingerprints, which OpenSSL checks"
  - "The `.0` marks a root, and `.1` an intermediate"
explain: "The hash is of the subject name. `.1`, `.2` and on are further certificates with the same subject's hash; `openssl rehash` makes the links."
```

```quiz
id: trust-root-only
question: "A server's certificate is issued by an intermediate CA under a private root. What goes in the clients' store?"
options:
  - text: "The root alone; the server sends the intermediate"
    correct: true
  - "The intermediate alone"
  - "The server's certificate"
  - "The root, the intermediate and the server's certificate"
explain: "Trusting the intermediate as well keeps clients working against a server that forgets to send it, and so hides that fault until a client without it connects."
```

```quiz
id: trust-ssl-cert-file
question: "Which programs follow `SSL_CERT_FILE`?"
options:
  - text: "Those that use OpenSSL's default paths, such as Python's `ssl` and `openssl s_client`"
    correct: true
  - "Only curl"
  - "Every program on the system, browsers included"
  - "None: it is only read by `update-ca-certificates`"
explain: "OpenSSL reads `SSL_CERT_FILE` and `SSL_CERT_DIR` when a program asks for the default locations. curl has its own `CURL_CA_BUNDLE` as well."
```

```quiz
id: trust-other-stores
question: "A private root is added with `update-ca-certificates`. Which of these still refuses the private servers?"
options:
  - text: "Firefox, which keeps its own list in its profile"
    correct: true
  - "curl"
  - "wget"
  - "Python's `urllib`"
explain: "Firefox, Node.js and Python's `requests` carry their own lists. Java on Ubuntu follows through the `ca-certificates-java` hook."
```

```task
id: trust-fix-pem
title: Curl still does not trust it
goal: |
  In the lab machine, a colleague copied the lab's root CA into `/usr/local/share/ca-certificates` and ran `update-ca-certificates`, but `curl https://shop.test/` still fails with error 60, and so does Python. A server for `shop.test` is running. Make the system's store trust the lab's root, so that curl and Python fetch `https://shop.test/` with no options.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/web-lab; /usr/local/lib/lab/tls-lab; cp /srv/ca/root/ca.crt /usr/local/share/ca-certificates/lab-root.pem; update-ca-certificates >/dev/null 2>&1; systemd-run --unit tls-demo openssl s_server -accept 443 -cert /etc/ssl/lab/shop.test.crt -key /etc/ssl/lab/shop.test.key -cert_chain /srv/ca/issuing/ca.crt -www >/dev/null 2>&1; for i in $(seq 20); do ss -Hltn "sport = :443" | grep -q . && break; sleep 0.5; done'
hints:
  - '`ls /usr/local/share/ca-certificates` shows what the colleague left; `sudo update-ca-certificates` says how many it added.'
  - '`update-ca-certificates` reads only files ending in `.crt` there.'
  - '`sudo mv /usr/local/share/ca-certificates/lab-root.pem /usr/local/share/ca-certificates/lab-root.crt` and `sudo update-ca-certificates`.'
checks:
  - name: the system's bundle holds the lab's root
    run: |
      lab run 'openssl verify -CAfile /etc/ssl/certs/ca-certificates.crt /srv/ca/root/ca.crt 2>&1'
    expect: "/srv/ca/root/ca.crt: OK"
  - name: curl fetches https://shop.test/ with no options
    run: |
      lab run 'curl -sS -o /dev/null -w "%{http_code}" https://shop.test/ 2>&1'
    expect: "200"
  - name: so does Python
    run: |
      lab run "python3 -c 'import urllib.request; print(urllib.request.urlopen(\"https://shop.test/\").status)' 2>&1 | tail -1"
    expect: "200"
solution: |
  lab run 'mv /usr/local/share/ca-certificates/lab-root.pem /usr/local/share/ca-certificates/lab-root.crt; update-ca-certificates'
```

```task
id: trust-distrust-certainly
title: Distrust a public CA
goal: |
  In the lab machine, the system must stop trusting the public root `Certainly Root R1`, one of Mozilla's, in a way that lasts through upgrades of the `ca-certificates` package. Leave the package's file in `/usr/share/ca-certificates/mozilla` where it is, and the other roots trusted.
setup: |
  lab stop
  lab run 'update-ca-certificates --fresh >/dev/null 2>&1'
hints:
  - '`grep -n Certainly_Root_R1 /etc/ca-certificates.conf` finds its line.'
  - 'A line starting with `!` distrusts that file. `sed` can write the `!` as `\x21`: `sudo sed -i ''s|^mozilla/Certainly_Root_R1.crt$|\x21&|'' /etc/ca-certificates.conf`.'
  - 'Then `sudo update-ca-certificates`, which should say `1 removed`.'
checks:
  - name: /etc/ca-certificates.conf distrusts it
    run: |
      lab run 'grep -c -x "$(printf "\041")mozilla/Certainly_Root_R1.crt" /etc/ca-certificates.conf'
    expect: "1"
  - name: it is gone from the bundle and from /etc/ssl/certs
    run: |
      lab run 'b=$(sed -n 2p /usr/share/ca-certificates/mozilla/Certainly_Root_R1.crt); grep -c -F -x "$b" /etc/ssl/certs/ca-certificates.crt; ls /etc/ssl/certs | grep -c Certainly_Root_R1'
    expect: |
      0
      0
  - name: the package's file stays, and ISRG Root X1 is still trusted
    run: |
      lab run 'ls /usr/share/ca-certificates/mozilla/Certainly_Root_R1.crt; openssl verify -CAfile /etc/ssl/certs/ca-certificates.crt /usr/share/ca-certificates/mozilla/ISRG_Root_X1.crt 2>&1'
    expect: |
      /usr/share/ca-certificates/mozilla/Certainly_Root_R1.crt
      /usr/share/ca-certificates/mozilla/ISRG_Root_X1.crt: OK
solution: |
  lab run 'sed -i "/^mozilla\/Certainly_Root_R1.crt/s/^/\x21/" /etc/ca-certificates.conf; update-ca-certificates'
```

```task
id: trust-capath
title: A CA directory
goal: |
  In the lab machine, make `~/lab/trusted` a CA directory that OpenSSL can use with `-CApath`, holding the lab's root CA, `/srv/ca/root/ca.crt`, and its issuing CA, `/srv/ca/issuing/ca.crt`, so that `openssl verify -CApath ~/lab/trusted /etc/ssl/lab/shop.test.crt` says OK. Do not add either to the system's store.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/web-lab; /usr/local/lib/lab/tls-lab; rm -rf /home/learner/lab/trusted'
hints:
  - '`mkdir -p ~/lab/trusted` and `cp` both CA certificates into it, with names of your own, such as `lab-root.pem`.'
  - 'OpenSSL looks a CA up by the hash of its subject, in a file `HASH.0`: `openssl rehash ~/lab/trusted`, or `c_rehash ~/lab/trusted`, makes those links.'
  - '`ls -l ~/lab/trusted` should show two links ending in `.0`.'
checks:
  - name: shop.test's certificate verifies against ~/lab/trusted alone
    run: |
      lab run 'openssl verify -CApath /home/learner/lab/trusted /etc/ssl/lab/shop.test.crt 2>&1'
    expect: "/etc/ssl/lab/shop.test.crt: OK"
  - name: each CA is there under its hash
    run: |
      lab run 'for f in /srv/ca/root/ca.crt /srv/ca/issuing/ca.crt; do h=$(openssl x509 -in $f -noout -hash); a=$(openssl x509 -in $f -noout -fingerprint); b=$(openssl x509 -in /home/learner/lab/trusted/$h.0 -noout -fingerprint 2>/dev/null); if [ "$a" = "$b" ]; then echo found; fi; done'
    expect: |
      found
      found
  - name: the system's store still does not trust the lab
    run: |
      lab run 'openssl verify -untrusted /srv/ca/issuing/ca.crt /etc/ssl/lab/shop.test.crt 2>&1 | tail -1'
    expect: "error /etc/ssl/lab/shop.test.crt: verification failed"
solution: |
  lab run 'mkdir -p /home/learner/lab/trusted; cp /srv/ca/root/ca.crt /home/learner/lab/trusted/lab-root.pem; cp /srv/ca/issuing/ca.crt /home/learner/lab/trusted/lab-issuing.pem; openssl rehash /home/learner/lab/trusted; chown -R learner:learner /home/learner/lab/trusted'
```
