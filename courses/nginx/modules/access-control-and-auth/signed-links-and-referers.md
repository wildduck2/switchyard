---
id: signed-links-and-referers
title: "Signed links and referer checks"
summary: "Some files should open for whoever holds a link, and only for a while. secure_link checks an MD5 signature and an expiry time in the URL, so an application can hand out links that nginx verifies with no call back. Sign links with openssl in both of the module's modes, watch tampered, expired and borrowed links fail with 403 or 410, then meet valid_referers, the old hotlink guard, and see how little it stops."
minutes: 40
objectives:
  - "Protect a location with `secure_link` and `secure_link_md5`, and answer 403 for a bad signature and 410 for an expired link"
  - "Compute a signed link with `openssl md5 -binary` and base64url, with an expiry time and optionally the client's address"
  - "Use the older `secure_link_secret` mode with an internal location, and say why the second mode replaced it"
  - "Know the limits: a plain MD5 of a string with a secret, not an HMAC, and links that anyone holding them can use"
  - "Block hotlinking with `valid_referers` and `$invalid_referer`, size its hash with `referer_hash_bucket_size`, and explain why it is a weak check"
sources:
  - title: "nginx: ngx_http_secure_link_module"
    url: https://nginx.org/en/docs/http/ngx_http_secure_link_module.html
  - title: "nginx: ngx_http_referer_module"
    url: https://nginx.org/en/docs/http/ngx_http_referer_module.html
  - title: "nginx: setting up hashes"
    url: https://nginx.org/en/docs/hash.html
  - title: "nginx: CHANGES"
    url: https://nginx.org/en/CHANGES
  - title: "nginx source: src/http/modules/ngx_http_secure_link_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_secure_link_module.c
  - title: "nginx source: src/http/modules/ngx_http_referer_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_referer_module.c
  - title: "nginx source: src/core/ngx_hash.c (the bucket size check)"
    url: https://github.com/nginx/nginx/blob/master/src/core/ngx_hash.c
  - title: "Gixy: insecure valid_referers configuration"
    url: https://gixy.getpagespeed.com/checks/valid-referers/
resources:
  - title: "RFC 4648, section 5: base64url"
    url: https://www.rfc-editor.org/rfc/rfc4648#section-5
    kind: spec
    note: "The URL-safe base64 alphabet secure_link expects: `-` and `_` instead of `+` and `/`, no padding."
  - title: "RFC 2104: HMAC"
    url: https://www.rfc-editor.org/rfc/rfc2104
    kind: spec
    note: "The keyed hash a signature should be, and secure_link's MD5 is not."
---

## Links that check themselves

A download page has a "your invoice" link; a video site serves files to signed-in members; a support tool mails a link to a log bundle. The application decides who may have the file, but the file is big and nginx should serve it, without asking the application again for every request. The [ngx_http_secure_link_module](https://nginx.org/en/docs/http/ngx_http_secure_link_module.html) (0.7.18) makes that possible with a shared secret: the application signs the link, nginx checks the signature.

| Syntax | Default | Context |
| --- | --- | --- |
| `secure_link expression;` | none | `http`, `server`, `location` |
| `secure_link_md5 expression;` | none | `http`, `server`, `location` |
| `secure_link_secret word;` | none | `location` |

The module has two modes. The second, `secure_link` with `secure_link_md5` (0.8.50), also limits the lifetime of a link and is the one to use. The first, `secure_link_secret`, comes at the end of the section. Either way, the result is a variable, `$secure_link`, and the location decides what to do with it, usually with `if` and `return` ([[rewrites-and-redirects]]); the check runs in the rewrite phase, not the access phase.

The module is not built by default; nginx.org's packages have it:

```console runnable
$ nginx -V 2>&1 | tr ' ' '\n' | grep secure_link
--with-http_secure_link_module
```

## A link with a signature and an expiry

```console runnable
$ mkdir -p ~/lab/files/dl ~/lab/files/private ~/lab/files/img; echo 'quarterly report' > ~/lab/files/dl/report.txt; echo 'price list' > ~/lab/files/private/price-list.txt; echo logo > ~/lab/files/img/logo.png
```

```sh runnable
sudo tee /etc/nginx/conf.d/files.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name static.example.test;
    root /home/learner/lab/files;

    location /dl/ {
        secure_link     $arg_md5,$arg_expires;
        secure_link_md5 "$secure_link_expires$uri$remote_addr lab-secret";

        if ($secure_link = "") {
            return 403;
        }
        if ($secure_link = "0") {
            return 410;
        }
    }
}
EOF
```

- **`secure_link $arg_md5,$arg_expires;`**: where to find the signature and the expiry in the request, here the query arguments `md5` and `expires`. The part before the comma is the signature, "encoded in base64url"; the part after is the expiry, "in seconds since Epoch". Without a comma part, the link never expires.
- **`secure_link_md5 "...";`**: the string nginx hashes and compares with the signature. It holds the expiry (`$secure_link_expires`, the value the client sent), the file (`$uri`), the client's address (`$remote_addr`) and a secret, `lab-secret`. Anything in the string is bound into the signature: change any part and the signature no longer matches.
- **`$secure_link`**: empty when the signature is wrong, `0` when it is right but the time has passed, `1` when the link is good.
- **403 and 410**: the docs' example. 410 Gone tells the user the link was real but has expired, which a "request a new link" page can use.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```

Sign a link the way the application would, for `/dl/report.txt`, client 127.0.0.1, expiring at 2147483647 (January 2038, the docs' choice):

```console runnable
$ md5=$(printf '%s' '2147483647/dl/report.txt127.0.0.1 lab-secret' | openssl md5 -binary | openssl base64 | tr +/ -_ | tr -d =); echo $md5
sFxZR2gJmLPM_20KpwmICA

$ i=0; until curl -sS -m 10 "http://static.example.test/dl/report.txt?md5=$md5&expires=2147483647" 2>/dev/null | grep -q quarterly || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 "http://static.example.test/dl/report.txt?md5=$md5&expires=2147483647"
quarterly report
```

- **`printf '%s' '...'`**: the exact string of `secure_link_md5`, filled in: expiry, URI, address, a space, the secret. `printf '%s'` adds no newline, which would change the hash.
- **`openssl md5 -binary`**: the 16 raw bytes of the MD5.
- **`openssl base64 | tr +/ -_ | tr -d =`**: base64, then the URL-safe alphabet: `+` becomes `-`, `/` becomes `_`, and the `=` padding goes. The docs give the same pipeline.

Now everything that should fail:

```console runnable
$ u=http://static.example.test/dl/report.txt; for q in "md5=$md5&expires=2147483646" "md5=AAAAAAAAAAAAAAAAAAAAAA&expires=2147483647" "expires=2147483647" "md5=$md5"; do printf '%s %s\n' "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' "$u?$q")" "$q"; done; curl -sS -m 10 -o /dev/null -w '%{http_code} from 127.0.0.2\n' --interface 127.0.0.2 "$u?md5=$md5&expires=2147483647"
403 md5=sFxZR2gJmLPM_20KpwmICA&expires=2147483646
403 md5=AAAAAAAAAAAAAAAAAAAAAA&expires=2147483647
403 expires=2147483647
403 md5=sFxZR2gJmLPM_20KpwmICA
403 from 127.0.0.2
```

- **One second less on the expiry**: 403. The expiry is part of the signed string, so nobody can extend a link.
- **A made-up signature, or none**: 403.
- **The right signature without its expiry**: 403. It was made with the expiry in the string.
- **The right link from 127.0.0.2**: 403. `$remote_addr` is in the string, so a link only works from the address it was made for. That is strong and fragile at once: a phone that moves from Wi-Fi to mobile data changes address, and behind a load balancer `$remote_addr` is the balancer's unless the realip module ([[reverse-proxy-basics]]) fixes it. Many sites leave the address out and keep the lifetime short instead.

An expired link, with a correct signature for its time, 1700000000 (November 2023):

```console runnable
$ old=$(printf '%s' '1700000000/dl/report.txt127.0.0.1 lab-secret' | openssl md5 -binary | openssl base64 | tr +/ -_ | tr -d =); curl -sS -m 10 -o /dev/null -w '%{http_code}\n' "http://static.example.test/dl/report.txt?md5=$old&expires=1700000000"
410
```

In real use, the application sets the expiry from the current time, for example an hour ahead:

```console runnable
$ expires=$(( $(date +%s) + 3600 )); md5=$(printf '%s' "${expires}/dl/report.txt127.0.0.1 lab-secret" | openssl md5 -binary | openssl base64 | tr +/ -_ | tr -d =); echo "/dl/report.txt?md5=$md5&expires=$expires"; curl -sS -m 10 "http://static.example.test/dl/report.txt?md5=$md5&expires=$expires"
/dl/report.txt?md5=_wZcPmrimDpsR_Kej5bXSg&expires=1794829200
quarterly report
```
<!-- capture: the link changes with the time; the file comes back -->

The application and nginx share only the secret and the format of the string; nginx needs no database and no call back. The clocks must agree, so both machines keep time with NTP.

### What the signature is worth

- **It is MD5 of a string that contains the secret**, not an HMAC ([RFC 2104](https://www.rfc-editor.org/rfc/rfc2104)). Nobody has shown a practical way to forge one without the secret, but MD5 is broken for collisions, and an HMAC is what a new design would use. Keep the secret long and random, keep it at the end of the string, and change it if it leaks: every link made with it stays valid until it expires.
- **The parts are concatenated without separators.** `$uri$remote_addr` gives the same string for `/a1` + `27.0.0.1` as for `/a` + `127.0.0.1`. A character neither part can contain, such as a space, between each part removes the doubt.
- **Anyone who holds the link can use it**, until it expires. It is a bearer link: it says "this file, until then", not "this person".
- **The comparison is constant-time** since 1.31.2 (the source marks it "constant time comparison"), so the time a wrong guess takes says nothing about how close it was.

For an HMAC with SHA-256 instead, njs can compute the signature in a `js_set` variable ([[njs-scripting]]), and the location checks that variable the same way.

### The first mode: secure_link_secret

The older mode puts a hex MD5 in the path: `/prefix/hash/link`, where the hash is the MD5 of the link followed by the secret, and `$secure_link` becomes the link itself when it matches. Add it to the server:

```console runnable
$ sudo sed -i 's|^}$|    location /p/ {\n        secure_link_secret lab-secret;\n        if ($secure_link = "") {\n            return 403;\n        }\n        rewrite ^ /private/$secure_link;\n    }\n\n    location /private/ {\n        internal;\n    }\n}|' /etc/nginx/conf.d/files.conf; tail -n 12 /etc/nginx/conf.d/files.conf
    location /p/ {
        secure_link_secret lab-secret;
        if ($secure_link = "") {
            return 403;
        }
        rewrite ^ /private/$secure_link;
    }

    location /private/ {
        internal;
    }
}
```

- **The `sed`** replaces the file's last line, the closing `}`, with the two new locations and the `}`.
- **`location /p/`**: `secure_link_secret` checks the hash after `/p/`; a good link is rewritten to `/private/` plus the link.
- **`location /private/ { internal; }`**: the files themselves, which no client can ask for directly.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ printf '%s' 'price-list.txtlab-secret' | openssl md5 -hex
MD5(stdin)= e107406ef3d6a10936a3f603b082f285

$ i=0; until curl -sS -m 10 http://static.example.test/p/e107406ef3d6a10936a3f603b082f285/price-list.txt 2>/dev/null | grep -q price || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://static.example.test/p/e107406ef3d6a10936a3f603b082f285/price-list.txt; for u in /p/00000000000000000000000000000000/price-list.txt /private/price-list.txt; do printf '%s %s\n' "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test$u)" $u; done
price list
403 /p/00000000000000000000000000000000/price-list.txt
404 /private/price-list.txt
```
<!-- capture: the MD5(stdin)= prefix of openssl's output; price list, 403, 404 -->

- **`openssl md5 -hex`** prints the hash as hex after `MD5(stdin)= `; `cut -d' ' -f2` would keep only the hash.
- **The good link** serves the file; a wrong hash gets 403; the real path gets 404 from `internal`.

This mode has no expiry, so a link works forever, and the hash covers only the link and the secret. That is why the second mode came: use `secure_link_md5` for anything new.

## valid_referers: the hotlink guard

The `Referer` header (spelled that way since the first HTTP specification) is the page a request came from. Another site that embeds your images makes visitors' browsers send its own address there, and the [ngx_http_referer_module](https://nginx.org/en/docs/http/ngx_http_referer_module.html), built by default, checks it:

| Syntax | Default | Context | Since |
| --- | --- | --- | --- |
| `valid_referers none \| blocked \| server_names \| string ...;` | none | `server`, `location` | |
| `referer_hash_bucket_size size;` | `referer_hash_bucket_size 64;` | `server`, `location` | 1.0.5 |
| `referer_hash_max_size size;` | `referer_hash_max_size 2048;` | `server`, `location` | 1.0.5 |

`valid_referers` lists what is allowed, and the variable `$invalid_referer` is empty for those and `1` for everything else. The values, matched without regard to case:

- **`none`**: no `Referer` header at all.
- **`blocked`**: a header "deleted by a firewall or proxy server", meaning one that does not start with `http://` or `https://`.
- **`server_names`**: the names in the server's `server_name`.
- **A name**, with `*` at the start or the end, and an optional URI prefix: `*.example.com`, `www.example.org/galleries/`. The port in the header is ignored.
- **A regular expression**, starting with `~`, matched against the text after `http://` or `https://`.

Add a location for the images to the server, after the others:

```console runnable
$ sudo sed -i 's|^}$|    location /img/ {\n        valid_referers none blocked server_names *.example.test;\n        if ($invalid_referer) {\n            return 403;\n        }\n    }\n}|' /etc/nginx/conf.d/files.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```

```console runnable
$ u=http://static.example.test/img/logo.png; i=0; until curl -sS -m 10 -o /dev/null -w '%{http_code}' -e https://evil.test/ $u 2>/dev/null | grep -qx 403 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; printf '%s (none)\n' "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' $u)"; for r in https://shop.example.test/cart http://static.example.test:8080/ https://evil.test/page 'https://evil.test/?from=example.test' '******************'; do printf '%s %s\n' "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' -e "$r" $u)" "$r"; done
200 (none)
200 https://shop.example.test/cart
200 http://static.example.test:8080/
403 https://evil.test/page
403 https://evil.test/?from=example.test
200 ******************
```

- **`-e URL`** (`--referer`) sends that `Referer` header.
- **No header**: allowed by `none`.
- **`shop.example.test`**: matches `*.example.test`.
- **`static.example.test:8080`**: matches `server_names`; the port does not count.
- **`evil.test`**: refused, even with `example.test` in its query string: names are matched against the host part.
- **`******************`**: allowed by `blocked`, as a proxy that blanks the header would leave it.

### Why it is weak

The docs say it first: "fabricating a request with an appropriate 'Referer' field value is quite easy, and so the intended purpose of this module is not to block such requests thoroughly but to block the mass flow of requests sent by regular browsers." Anyone with curl does what the `-e` above did. And the browsers' side has holes too:

- **`none` lets every page that asks for no referer through.** A hotlinking page sets `<meta name="referrer" content="no-referrer">` and its visitors' browsers send no header, which `none` allows. Gixy, the configuration checker ([[hardening-nginx]]), flags exactly that: its `valid_referers` check reports the use of `none`, because "any resource can make user's browser to make a request without a Referer request header".
- **Leaving `none` out breaks real users**: the docs warn that "regular browsers may not send the 'Referer' field even for valid requests", and privacy settings and extensions strip it.

So `valid_referers` is a bandwidth guard against casual embedding, never an access control. For files that must stay private, use signed links or a real check.

### The hash and its two sizes

The names are kept in hash tables, like `server_name` and `map` ([[variables-and-maps]]). Each table has a bucket size, and every name must fit in one bucket together with a pointer. A long name does not:

```console runnable
$ sudo sed -i 's/\*\.example\.test;/*.example.test partner-downloads.eu-central.mirrors.example.net;/' /etc/nginx/conf.d/files.conf; sudo nginx -t
nginx: [emerg] could not build referer_hash, you should increase referer_hash_bucket_size: 64
nginx: configuration file /etc/nginx/nginx.conf test failed
```

- **The name** is 48 characters. In the source, an entry takes 8 bytes plus the name and 2 bytes rounded up to 8, plus a pointer of 8: 72 bytes, more than the 64-byte bucket.
- **The message** names the directive to change. It has no file and line: it comes from building the table, after the file has been read.

```console runnable
$ sudo sed -i 's/^\( *\)valid_referers/\1referer_hash_bucket_size 128;\n\1valid_referers/' /etc/nginx/conf.d/files.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -o /dev/null -w '%{http_code}' -e https://partner-downloads.eu-central.mirrors.example.net/ http://static.example.test/img/logo.png 2>/dev/null | grep -qx 200 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' -e https://partner-downloads.eu-central.mirrors.example.net/ http://static.example.test/img/logo.png
200
```

`referer_hash_bucket_size` is rounded up to the CPU's cache line size; `referer_hash_max_size` limits the number of buckets, and a long list of names may need it raised, with a message that names it. The [hash page](https://nginx.org/en/docs/hash.html) explains both for all of nginx's hashes. One more error to know: `valid_referers none blocked;` with no name at all is refused with `the "none" or "blocked" referers are specified in the "valid_referers" directive without any valid referer`.

```mistakes
- **Leaving the expiry out of `secure_link_md5`.** The client could change `expires` freely; put `$secure_link_expires` in the string.
- **A newline in the string you sign.** `echo` adds one; use `printf '%s'`, or the hash never matches.
- **Plain base64 in the link.** `+`, `/` and `=` must become `-`, `_` and nothing.
- **`$remote_addr` in the signature behind a load balancer.** Every client has the balancer's address unless realip is set up.
- **Serving the files of `secure_link_secret` from a location clients can reach.** The target location must be `internal`.
- **Treating `valid_referers` as security.** Anyone can send any Referer, and `none` lets pages that send none through.
```

## Practice

```quiz
id: sl-values
question: "With `secure_link $arg_md5,$arg_expires;`, what does `$secure_link` hold for a link whose signature is right but whose expiry has passed?"
options:
  - "An empty string"
  - text: "`0`"
    correct: true
  - "`1`"
  - "The link's path"
explain: "Empty means a wrong signature, `0` expired, `1` good. The docs answer 403 and 410."
```

```quiz
id: sl-extend
question: "A user edits the `expires` argument of a signed link to a later time. What happens?"
options:
  - "The link works until the new time"
  - text: "403: the expiry is part of the signed string, so the signature no longer matches"
    correct: true
  - "410: nginx notices the change"
  - "The link works, because nginx only checks the expiry against the clock"
explain: "That holds only if `$secure_link_expires` is in `secure_link_md5`, as it should be."
```

```quiz
id: sl-encoding
question: "Which pipeline gives the value of the `md5` argument for `secure_link_md5 \"$secure_link_expires$uri secret\"`?"
options:
  - "`echo '2147483647/f secret' | md5sum`"
  - text: "`printf '%s' '2147483647/f secret' | openssl md5 -binary | openssl base64 | tr +/ -_ | tr -d =`"
    correct: true
  - "`printf '%s' '2147483647/f secret' | openssl md5 -hex`"
  - "`printf '%s' '2147483647/f secret' | openssl base64`"
explain: "Raw MD5 bytes, base64 in the URL-safe alphabet, no padding. The hex form is for `secure_link_secret`."
```

```quiz
id: sl-addr
question: "Why do many sites leave `$remote_addr` out of the signed string? Choose all that apply."
options:
  - text: "Clients change address, for example a phone moving from Wi-Fi to mobile data"
    correct: true
  - text: "Behind a load balancer every client has the balancer's address unless realip is configured"
    correct: true
  - "secure_link_md5 cannot contain more than two variables"
  - "`$remote_addr` makes the signature longer"
explain: "Binding to the address is strong but fragile; a short lifetime is the usual alternative."
```

```quiz
id: rf-weak
question: "What does `valid_referers none blocked server_names;` with `if ($invalid_referer) { return 403; }` stop?"
options:
  - "Any client that is not your own page"
  - text: "Browsers on other sites' pages that send those sites as Referer; not curl, and not pages that send no Referer"
    correct: true
  - "Every request without a session"
  - "Nothing: the variable is set after the content phase"
explain: "The docs: forging the header is easy. It reduces bandwidth theft; it protects nothing."
```

```quiz
id: rf-hash
question: "`nginx -t` says `could not build referer_hash, you should increase referer_hash_bucket_size: 64`. What is the usual cause and fix?"
options:
  - text: "A name in valid_referers is too long for a bucket; set `referer_hash_bucket_size 128;`"
    correct: true
  - "Too many requests; raise `referer_hash_max_size`"
  - "A regex in valid_referers is invalid; remove the `~`"
  - "The server has no server_name; add one"
explain: "Each name must fit in one bucket with a pointer; long names need bigger buckets."
```

```task
id: sl-link-task
title: Expiring download links
goal: |
  The setup put `invoice.txt` in `/home/learner/lab/task-dl/files/` and wrote `/etc/nginx/conf.d/downloads.conf`, which serves `/home/learner/lab/task-dl` for `www.example.test` with no checks. Protect `/files/` with signed links: the signature is in the argument `md5` and the expiry in `expires`, and the signed string is exactly `$secure_link_expires$uri task-secret`. A wrong or missing signature gets 403, a correct but expired link gets 410. Reload when done.
hints:
  - "`secure_link $arg_md5,$arg_expires;` and `secure_link_md5 \"$secure_link_expires$uri task-secret\";` in `location /files/`."
  - "Two `if` blocks on `$secure_link`: `\"\"` returns 403, `\"0\"` returns 410."
  - "To test: `printf '%s' '2147483647/files/invoice.txt task-secret' | openssl md5 -binary | openssl base64 | tr +/ -_ | tr -d =`."
setup: |
  mkdir -p /home/learner/lab/task-dl/files
  printf 'invoice 42\n' > /home/learner/lab/task-dl/files/invoice.txt
  sudo tee /etc/nginx/conf.d/downloads.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name www.example.test;
      root /home/learner/lab/task-dl;
  }
  EOF
  sudo nginx -s reload
checks:
  - name: A link with no signature is refused
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' http://www.example.test/files/invoice.txt 2>&1
    expect: "403"
    within: 30
  - name: A correctly signed link serves the file
    run: curl -sS -m 10 'http://www.example.test/files/invoice.txt?md5=dY8j-Tnu9FR-pPED6gp7EA&expires=2147483647' 2>&1
    expect: "invoice 42"
  - name: The same signature with a changed expiry is refused
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' 'http://www.example.test/files/invoice.txt?md5=dY8j-Tnu9FR-pPED6gp7EA&expires=2147483646' 2>&1
    expect: "403"
  - name: A correctly signed but expired link gets 410
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' 'http://www.example.test/files/invoice.txt?md5=6w0-J1DWrCkk07R8HXyHsA&expires=1700000000' 2>&1
    expect: "410"
solution: |
  sudo tee /etc/nginx/conf.d/downloads.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name www.example.test;
      root /home/learner/lab/task-dl;

      location /files/ {
          secure_link     $arg_md5,$arg_expires;
          secure_link_md5 "$secure_link_expires$uri task-secret";

          if ($secure_link = "") {
              return 403;
          }
          if ($secure_link = "0") {
              return 410;
          }
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: rf-images-task
title: Images for our pages and one partner
goal: |
  The setup put `logo.png` in `/home/learner/lab/task-img/img/` and wrote `/etc/nginx/conf.d/images.conf`, which serves `/home/learner/lab/task-img` for `shop.example.test`. Make `/img/` answer 403 unless the `Referer` is one of the server's own names, any name under `example.test`, or the partner `partner-downloads.eu-central.mirrors.example.net`. Requests with no Referer, or with one a proxy blanked out, are refused too. Reload when done.
hints:
  - "`valid_referers server_names *.example.test partner-downloads.eu-central.mirrors.example.net;` and `if ($invalid_referer) { return 403; }`."
  - "Without `none` and `blocked`, missing and blanked headers are invalid."
  - "If `nginx -t` complains about the hash, it says which directive to raise."
setup: |
  mkdir -p /home/learner/lab/task-img/img
  printf 'logo\n' > /home/learner/lab/task-img/img/logo.png
  sudo tee /etc/nginx/conf.d/images.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;
      root /home/learner/lab/task-img;
  }
  EOF
  sudo nginx -s reload
checks:
  - name: A request with no Referer is refused
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' http://shop.example.test/img/logo.png 2>&1
    expect: "403"
    within: 30
  - name: A page under example.test may embed the image
    run: curl -sS -m 10 -e https://www.example.test/catalog http://shop.example.test/img/logo.png 2>&1
    expect: "logo"
  - name: The partner may embed the image
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' -e https://partner-downloads.eu-central.mirrors.example.net/page http://shop.example.test/img/logo.png 2>&1
    expect: "200"
  - name: Another site may not
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' -e https://evil.test/ http://shop.example.test/img/logo.png 2>&1
    expect: "403"
  - name: A blanked-out Referer is refused
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' -e '**********' http://shop.example.test/img/logo.png 2>&1
    expect: "403"
solution: |
  sudo tee /etc/nginx/conf.d/images.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;
      root /home/learner/lab/task-img;

      location /img/ {
          referer_hash_bucket_size 128;
          valid_referers server_names *.example.test partner-downloads.eu-central.mirrors.example.net;
          if ($invalid_referer) {
              return 403;
          }
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
