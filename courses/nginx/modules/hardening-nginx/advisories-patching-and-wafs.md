---
id: advisories-patching-and-wafs
title: "Advisories, patches and WAFs"
summary: "A hardened configuration still runs on code that has bugs. Read nginx.org's security advisories and what 2024 to 2026 brought (HTTP/3, the rewrite and map regex bugs, OCSP and the resolver, modules most servers never load), decide whether a server is affected from the version that is really running, the package and its branch, and the features its configuration uses, and patch held packages without leaving the old binary in memory. Then see what a WAF adds and what it costs: block a known attack with a virtual patch in plain nginx and find its limits, read ModSecurity v3 with the OWASP Core Rule Set 4 as configuration and log lines (anomaly scoring, paranoia levels, DetectionOnly, false positives), meet Coraza, and compare how other servers and CDNs harden."
minutes: 45
objectives:
  - "Read an entry on nginx.org's security advisories page and group the 2024-2026 advisories by the feature they need"
  - "Decide whether a server is affected from the running binary, the package version and its branch, and the configuration"
  - "Patch nginx and its module packages from held packages, and confirm the new code is the code running"
  - "Block a known attack with a map on `$request_uri`, `access_log if=` and `return 403`, and say what such a virtual patch misses"
  - "Explain what ModSecurity v3 with the OWASP Core Rule Set 4 adds: anomaly scoring, paranoia levels, DetectionOnly and exclusions for false positives, and where Coraza fits"
  - "Compare hardening and WAFs in Apache httpd, HAProxy, Caddy, Traefik, Envoy, Cloudflare and Azure Application Gateway"
sources:
  - title: "nginx: security advisories"
    url: https://nginx.org/en/security_advisories.html
  - title: "nginx: CHANGES"
    url: https://nginx.org/en/CHANGES
  - title: "nginx: SECURITY.md (reporting a vulnerability)"
    url: https://github.com/nginx/nginx/blob/master/SECURITY.md
  - title: "gixy: nginx CVEs check"
    url: https://gixy.getpagespeed.com/checks/nginx-cves/
  - title: "dpkg(1): --compare-versions"
    url: https://manpages.ubuntu.com/manpages/resolute/en/man1/dpkg.1.html
  - title: "nginx: access_log (if=)"
    url: https://nginx.org/en/docs/http/ngx_http_log_module.html#access_log
  - title: "ModSecurity (OWASP)"
    url: https://github.com/owasp-modsecurity/ModSecurity
  - title: "ModSecurity-nginx connector"
    url: https://github.com/owasp-modsecurity/ModSecurity-nginx
  - title: "ModSecurity: modsecurity.conf-recommended"
    url: https://raw.githubusercontent.com/owasp-modsecurity/ModSecurity/v3/master/modsecurity.conf-recommended
  - title: "OWASP CRS: anomaly scoring"
    url: https://coreruleset.org/docs/2-how-crs-works/2-1-anomaly_scoring/
  - title: "OWASP CRS: paranoia levels"
    url: https://coreruleset.org/docs/2-how-crs-works/2-2-paranoia_levels/
  - title: "OWASP CRS: false positives and tuning"
    url: https://coreruleset.org/docs/2-how-crs-works/2-3-false-positives-and-tuning/
  - title: "OWASP CRS: crs-setup.conf.example"
    url: https://raw.githubusercontent.com/coreruleset/coreruleset/main/crs-setup.conf.example
  - title: "F5 NGINX ModSecurity WAF transitioning to end of life"
    url: https://www.f5.com/company/blog/nginx/f5-nginx-modsecurity-waf-transitioning-to-eol
  - title: "Coraza"
    url: https://coraza.io/docs/tutorials/introduction/
  - title: "coraza-nginx"
    url: https://github.com/corazawaf/coraza-nginx
  - title: "Apache httpd: Security Tips"
    url: https://httpd.apache.org/docs/2.4/misc/security_tips.html
  - title: "Apache httpd: .htaccess files"
    url: https://httpd.apache.org/docs/2.4/howto/htaccess.html
  - title: "HAProxy 3.2 configuration manual"
    url: https://docs.haproxy.org/3.2/configuration.html
  - title: "Caddy: features"
    url: https://caddyserver.com/features
  - title: "Traefik: Headers middleware"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/headers/
  - title: "Envoy: configuring Envoy as an edge proxy"
    url: https://www.envoyproxy.io/docs/envoy/latest/configuration/best_practices/edge
  - title: "Envoy: threat model"
    url: https://www.envoyproxy.io/docs/envoy/latest/intro/arch_overview/security/threat_model
  - title: "Cloudflare: WAF managed rules"
    url: https://developers.cloudflare.com/waf/managed-rules/
  - title: "Azure Web Application Firewall on Application Gateway"
    url: https://learn.microsoft.com/en-us/azure/web-application-firewall/ag/ag-overview
---

## The advisories page

nginx.org keeps one page for its vulnerabilities: [security advisories](https://nginx.org/en/security_advisories.html). It opens with where to report one ("All nginx security issues should be reported via one of the methods listed here", which links the project's [SECURITY.md](https://github.com/nginx/nginx/blob/master/SECURITY.md)), and with "Patches are signed using one of the PGP public keys". Each entry then has the same fields:

- **A title** naming the module or feature, such as "Buffer overflow in the ngx_http_mp4_module".
- **Severity**: `major`, `medium` or `low`, nginx's own rating.
- **Advisory**: the full text, on F5's support site (`my.f5.com`) for 2026's entries.
- **CVE**: the identifier the rest of the world uses.
- **Not vulnerable**: the fixed versions, one per branch, such as `1.31.7+, 1.30.6+`.
- **Vulnerable**: the range, such as `0.1.29-1.31.6`.

nginx fixes a vulnerability in a new mainline release and in the next stable release, and publishes a patch for those building from source. [CHANGES](https://nginx.org/en/CHANGES) lists the same CVEs under "Security:" in each release. Subscribing to the nginx-announce mailing list, or watching the page, is the cheapest part of patching.

From 2024 to this release the page lists 35 entries: 7 from 2024, 2 from 2025 and 26 from 2026. Grouped by what a server needs to be exposed:

| Needs | Advisories | Fixed in |
| --- | --- | --- |
| HTTP/3 (`listen ... quic`) | 2024: CVE-2024-24989 and CVE-2024-24990 (both major), CVE-2024-32760, CVE-2024-31079, CVE-2024-35200, CVE-2024-34161. 2026: CVE-2026-40460 (address spoofing), CVE-2026-42530 (major, use after free, 1.31.0 to 1.31.1 only), CVE-2026-90439, CVE-2026-95101 (request body injection) | 1.25.4; 1.27.0 and 1.26.1; then 1.31.0 to 1.31.7 by entry |
| `rewrite` and regular-expression captures | CVE-2026-42945, called "NGINX Rift" (0.6.27-1.30.0), CVE-2026-9256 (overlapping captures, 0.1.17-1.31.0), CVE-2026-15176 (`alias` with `rewrite`) | 1.31.0 and 1.30.1; 1.31.1 and 1.30.2; 1.31.7 and 1.30.6 |
| A `map` with regular expressions | CVE-2026-42533 (major, 0.9.6-1.31.2) | 1.31.3 and 1.30.4 |
| Variables in string expressions | CVE-2026-93479 (1.31.2-1.31.6 and 1.30.0-1.30.5) | 1.31.7 and 1.30.6 |
| OCSP and the resolver | CVE-2026-40701 (use after free in the resolver during OCSP, 1.19.0-1.30.0), CVE-2026-28755 (stream `ssl_ocsp` result bypass) | 1.31.0 and 1.30.1; 1.29.7 and 1.28.3 |
| TLS sessions | CVE-2025-23419 (session reuse across servers), CVE-2026-97629 (ticket key rotation), CVE-2026-1642 (injection on TLS to a back end) | 1.27.4 and 1.26.3; 1.31.7 and 1.30.6; 1.29.5 and 1.28.2 |
| Proxying | CVE-2026-42926 (HTTP/2 request injection, 1.29.4-1.30.0), CVE-2026-42055 (`proxy_v2` and gRPC, with `ignore_invalid_headers off` and large buffers) | 1.31.0 and 1.30.1; 1.31.2 and 1.30.3 |
| A module most servers never use | mp4 (CVE-2024-7347, CVE-2026-27784, CVE-2026-32647), dav (CVE-2026-27654), ssi (CVE-2026-97205, CVE-2026-56434), slice (CVE-2026-60005), charset (CVE-2026-48142, CVE-2026-42934), scgi and uwsgi (CVE-2026-42946), mail (CVE-2025-53859, CVE-2026-27651, CVE-2026-28753) | various; the latest, for SSI with AIO, in 1.31.7 and 1.30.6 |
<!-- capture: the entry count on nginx.org's page on the day of the capture; new entries may have appeared after 1.31.8 -->

What the table shows:

- **Most bugs need a feature.** A server that never enables HTTP/3, mp4, dav, SSI or mail was outside more than half of these. Turning off what you do not use is hardening, and it also shrinks this table for you.
- **A few need almost nothing.** `rewrite` with captures and variables in strings are in nearly every configuration, so the rewrite and expression bugs reached most servers.
- **HTTP/3 has been the busiest area.** Two of 2024's advisories were for code that was still experimental; [[what-nginx-is]] told how the argument over issuing them led Maxim Dounin to start freenginx.
- **The lab's 1.31.8 is newer than every fix above.** <!-- capture: no advisory on the page lists 1.31.8 as vulnerable -->

## Is this server affected?

Three questions decide it: which version is running, which package it came from, and whether the configuration uses the feature.

### The version, and its branch

```console runnable
$ nginx -v; dpkg-query -W -f='${Package} ${Version}\n' nginx
nginx version: nginx/1.31.8
nginx 1.31.8-1~resolute
```

Version numbers are not text. Sorting them as text puts 1.31.10 before 1.31.9; `sort -V` and dpkg compare them by their parts:

```console runnable
$ printf '%s\n' 1.31.9 1.31.10 | sort; printf '%s\n' 1.31.9 1.31.10 | sort -V
1.31.10
1.31.9
1.31.9
1.31.10

$ v=$(dpkg-query -W -f='${Version}' nginx); for fix in 1.31.3 1.31.7 1.31.9; do dpkg --compare-versions "$v" ge "$fix" && echo "$v >= $fix" || echo "$v < $fix"; done
1.31.8-1~resolute >= 1.31.3
1.31.8-1~resolute >= 1.31.7
1.31.8-1~resolute < 1.31.9
```

- **`dpkg --compare-versions A ge B`** exits 0 when A is the same as or newer than B by Debian's rules, so it compares a package version such as `1.31.8-1~resolute` with an upstream one such as `1.31.7`. The other operators are `lt`, `le`, `eq`, `ne` and `gt`.
- **Compare with the fix for your own branch.** CVE-2026-93479 lists "Not vulnerable: 1.31.7+, 1.30.6+". A server on mainline 1.31.2 is newer than 1.30.6 and is vulnerable all the same: its branch's fix is 1.31.7.

```console runnable
$ dpkg --compare-versions 1.31.2 ge 1.30.6 && echo "newer than 1.30.6"; dpkg --compare-versions 1.31.2 ge 1.31.7 || echo "older than its own branch's fix, 1.31.7"
newer than 1.30.6
older than its own branch's fix, 1.31.7
```

### The package

The number means what it says only on nginx.org's packages, which are upstream's code. A distribution keeps its version and backports fixes into it: Ubuntu 26.04's `nginx` is `1.28.3-2ubuntu1.12`, and each security update raises only the number after `ubuntu`. Its upstream part says 1.28.3 whatever has been fixed since, so a check of the upstream number reports it vulnerable to bugs it no longer has, and a scanner that reads only that number is wrong both ways. For a distribution's package, read its changelog (`apt changelog nginx`) and the distribution's tracker, [ubuntu.com/security/cves](https://ubuntu.com/security/cves) for Ubuntu, which names the package version that fixed each CVE.

### The binary that is really running

`nginx -v` reads the file `/usr/sbin/nginx`. The running master is whatever that file held when it started. A package upgrade writes the new file under a temporary name and renames it over the old one, as this does with the same binary:

```console runnable
$ sudo readlink /proc/$(cat /run/nginx.pid)/exe
/usr/sbin/nginx

$ sudo cp -p /usr/sbin/nginx /usr/sbin/nginx.new && sudo mv /usr/sbin/nginx.new /usr/sbin/nginx; sudo readlink /proc/$(cat /run/nginx.pid)/exe
/usr/sbin/nginx (deleted)

$ sudo nginx -s reload; sudo readlink /proc/$(cat /run/nginx.pid)/exe
/usr/sbin/nginx (deleted)
```

- **`/proc/PID/exe`** is a link to the program the process runs; `/run/nginx.pid` names the master. Reading another user's `exe` needs root.
- **`(deleted)`**: the master still runs the old file, which no longer has a name. `nginx -v` already reports the new one.
- **A reload does not change it.** The master re-reads the configuration and forks new workers, and a forked worker runs the master's code. Only a new master runs the new binary: a restart, or the binary upgrade with `USR2` that [[reloads-and-upgrades]] does without dropping a connection.

A restart, here, since the lab can afford the moment without nginx:

```console runnable
$ sudo nginx -s quit; i=0; while pgrep -x nginx > /dev/null && [ $i -lt 40 ]; do i=$((i+1)); sleep 0.25; done; sudo nginx; sudo readlink /proc/$(cat /run/nginx.pid)/exe
/usr/sbin/nginx
```

- **`pgrep -x nginx`** finds processes named exactly `nginx`; the loop waits up to ten seconds for the old master and its workers to finish, so the new master finds ports 80 and 443 free.

The same holds for libraries. nginx.org's nginx is linked to the system's OpenSSL, so an OpenSSL fix arrives in the `libssl3t64` package, needs no new nginx, and takes effect only when nginx restarts. `nginx -V` keeps saying "built with OpenSSL ..." (the headers it was compiled against); the mapped files show what is loaded:

```console runnable
$ sudo grep -o '/[^ ]*libssl[^ ]*' /proc/$(cat /run/nginx.pid)/maps | sort -u
/usr/lib/x86_64-linux-gnu/libssl.so.3
```
<!-- capture: the libssl path (aarch64-linux-gnu on an arm64 host); after an OpenSSL upgrade without a restart the line would end in (deleted) -->

### The configuration

The features in the table above are the rest of the answer. gixy's `nginx_cves` check from the previous lesson already pairs each advisory with the directives that trigger it. A server for `static.example.test` with an old-style rewrite:

```sh runnable
sudo tee /etc/nginx/conf.d/legacy.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name static.example.test;
    root /usr/share/nginx/html;

    location /catalog/ {
        rewrite ^/catalog/(\w+)$ /index.html?item=$1;
        set $section catalog;
    }
}
EOF
```

```console runnable
$ gixy -f json --tests nginx_cves --nginx-version 1.30.0 2>/dev/null | jq -r '.[].reason' | cut -d: -f1 | sort
CVE-2026-42945 ("NGINX Rift")
CVE-2026-9256
CVE-2026-93479

$ gixy -f json --tests nginx_cves --nginx-version 1.30.0 2>/dev/null | jq -r '.[].reason' | grep Rift
CVE-2026-42945 ("NGINX Rift"): Heap overflow in ngx_http_rewrite_module. Your installed version is vulnerable and the trigger pattern is present in this config. Fixed in: 1.30.1, 1.31.0 (Plus: R32 P6, R36 P4). Advisory: https://nvd.nist.gov/vuln/detail/CVE-2026-42945.

$ gixy -f json --tests nginx_cves --nginx-version 1.30.6 2>/dev/null | jq length
0
```
<!-- capture: three CVEs for 1.30.0 with legacy.conf, the Rift reason with its trigger wording, and none for 1.30.6 -->

- **`2>/dev/null`** drops gixy's `INFO` line about the version.
- **CVE-2026-9256 and CVE-2026-93479** come from the version alone: gixy cannot rule their trigger out from a configuration, so it reports them for every server in range.
- **CVE-2026-42945** comes from the version and the configuration: gixy's model of the trigger is a `rewrite` whose replacement has both a numbered capture (`$1`) and a `?`, followed by another `rewrite`, `if` or `set` in the same block. Lines 7 and 8 of `legacy.conf` are exactly that. The same server at 1.30.0 without the `set` line would not be reported for it, though it would still be reported for the other two.
- **1.30.6**, the stable release with the latest fixes, has none.

Use the configuration answer to set the urgency, not to skip the upgrade: a trigger model is gixy's reading of an advisory, and the next configuration change can add the trigger back.

```console runnable
$ sudo rm /etc/nginx/conf.d/legacy.conf
```

## Patching held packages

The lab holds its packages at 1.31.8 so every capture matches, and production servers often hold them too, so an unattended upgrade never restarts nginx at a bad time. A hold makes patching a deliberate act. On a server with nginx.org's packages, when an advisory's fix is published:

```sh
sudo apt-get update
apt-cache policy nginx                          # is the fixed version the Candidate?
held=$(apt-mark showhold | grep '^nginx')       # nginx and every nginx-module-* package
sudo apt-mark unhold $held
sudo apt-get install --only-upgrade $held       # all of them in one transaction
sudo apt-mark hold $held
nginx -v                                        # the new file
sudo nginx -t                                   # the new binary reads the configuration
sudo readlink /proc/$(cat /run/nginx.pid)/exe   # (deleted) until a restart or binary upgrade
```

- **Every module package moves with `nginx`.** Each `nginx-module-*` package depends on one exact `nginx` version, as [[installing-and-running]] showed, so they are upgraded in the same command or apt refuses.
- **Modules you built yourself** must be rebuilt against the new version, or nginx refuses to load them; [[modules-and-building-from-source]] does that with `--with-compat`.
- **`nginx -t` before the restart**, with the new binary, on the real configuration. A release can drop a directive or change a default.
- **Then make the new binary the running one**, with a restart or the binary upgrade of [[reloads-and-upgrades]], and check `/proc/PID/exe` again.
- **On a distribution's package**, the update comes from the security pocket (`resolute-security` on Ubuntu 26.04), and `unattended-upgrades` installs it by itself unless the package is held.
- **In a container**, nothing is patched in place: pull or build the image from the fixed tag and replace the containers ([[nginx-in-containers]]).
- **On a fork**, Angie or freenginx, follow that project's own advisories; they share most of the code, but not all of the fixes on the same day.

When the upgrade must wait (a change freeze, a module not yet rebuilt), the advisory usually names a configuration that avoids the bug: turn off the feature it needs, such as `quic` on the `listen` lines, or change the directive that triggers it. Failing that, put a filter in front of the bug.

## A virtual patch in plain nginx

A **virtual patch** stops requests that exploit a known bug before they reach the code that has it, while the real fix is on its way. nginx can write one with the tools of [[variables-and-maps]] and [[logging]]: a `map` that recognises the attack, a log of what it caught, and a `return`.

Suppose the application's `/report` handler reads a file named by its `template` parameter, and does not check for `..`. app1 stands in for it:

```sh runnable
nlab backends 1
sudo tee /etc/nginx/conf.d/report.conf > /dev/null <<'EOF'
map $request_uri $vp_traversal {
    default                                              0;
    "~*^/report\?(?:.*&)?template=[^&]*(?:\.|%2e){2}"    1;
}

server {
    listen 80;
    server_name www.example.test;

    access_log /var/log/nginx/access.log main;
    access_log /var/log/nginx/vpatch.log main if=$vp_traversal;

    if ($vp_traversal) {
        return 403;
    }

    location / {
        proxy_pass http://127.0.0.1:8081;
    }
}
EOF
sudo nginx -t && sudo nginx -s reload
```

- **`map $request_uri $vp_traversal`**: `$request_uri` is the request line's target exactly as the client sent it, query string included and nothing decoded. `$uri` would be decoded and normalized, and has no query string at all.
- **`~*`**: a regular expression, case-insensitive, so `%2E` matches as well as `%2e`. A regular expression with `{` must be quoted.
- **`^/report\?(?:.*&)?template=`**: the `template` parameter of `/report`, first or after any other parameter, so repeating it (`template=ok&template=../x`) does not get past.
- **`[^&]*(?:\.|%2e){2}`**: two dots in its value, each written plainly or percent-encoded.
- **Two `access_log` lines.** A server with an `access_log` of its own inherits none from `http`, so the main log is named again. The second writes only the requests where `$vp_traversal` is neither `0` nor empty.
- **`if ($vp_traversal) { return 403; }` at server level** runs in the server's rewrite phase, before a location is even chosen, so no location can forget it. `return` in an `if` is one of the two uses of `if` that are always safe.

```console runnable
$ i=0; until curl -sS -m 10 -o /dev/null http://www.example.test/ 2>/dev/null || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for q in 'template=monthly' 'template=../../etc/passwd' 'template=%2E%2E%2Fsecret' 'x=1&template=.%2e/secret' 'template=%252e%252e/secret'; do printf '%-28s %s\n' "$q" "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' "http://www.example.test/report?$q")"; done
template=monthly             200
template=../../etc/passwd    403
template=%2E%2E%2Fsecret     403
x=1&template=.%2e/secret     403
template=%252e%252e/secret   200

$ sudo cut -d'"' -f2 /var/log/nginx/vpatch.log
GET /report?template=../../etc/passwd HTTP/1.1
GET /report?template=%2E%2E%2Fsecret HTTP/1.1
GET /report?x=1&template=.%2e/secret HTTP/1.1
```

- **The ordinary request passes** and the three spellings of `..` get 403. Only they are in `vpatch.log`, which is how you learn whether anyone is trying, and whether the patch blocks a real user.
- **`%252e%252e` passes.** `%25` is an encoded `%`, so the application decodes it once into `%2e%2e`, which is harmless unless it decodes a second time. Whether it does is a fact about the application, not about nginx: a virtual patch must be written against the application's parser.
- **`cut -d'"' -f2`** prints the request line, the second field between double quotes in the `main` format.

What a `map` on `$request_uri` cannot see:

- **Bodies.** The same parameter in a POST form or a JSON body never appears in the URI.
- **Headers and cookies**, unless you write a `map` for each one (`$http_user_agent`, `$cookie_NAME`).
- **Every encoding the application accepts.** Overlong UTF-8, `+` for space, `;` parameters, Unicode escapes in JSON: each parser has its own.
- **Variants.** In December 2021 servers added patterns for `${jndi:` against Log4Shell; within days, attacks spelled it with nested lookups such as `${${lower:j}ndi:`, which the patterns missed.

That gap is what a WAF engine fills: it parses bodies, normalizes each value through a chain of transformations before matching, and comes with rules for whole classes of attack, not one bug.

```console runnable
$ sudo rm /etc/nginx/conf.d/report.conf; sudo nginx -s reload
```

## What a WAF adds

A **web application firewall** is a rule engine in the request path. Open-source nginx has none built in; the choices are third-party modules or a separate product in front.

### ModSecurity v3 and the Core Rule Set

**ModSecurity** began as an Apache module and is the best-known open-source WAF engine. Version 3, **libmodsecurity**, is a library independent of any server, and each server reaches it through a connector: for nginx, [ModSecurity-nginx](https://github.com/owasp-modsecurity/ModSecurity-nginx), "the connection point between nginx and libmodsecurity (ModSecurity v3)". Trustwave, its sponsor for many years, ended its support on 2024-07-01, and the project continues under OWASP (upstream libmodsecurity is at 3.0.17). F5 ended its own packaged "NGINX ModSecurity WAF" for NGINX Plus on 2024-03-31 and points customers to its commercial WAF, now **F5 WAF for NGINX** (formerly NGINX App Protect).

The rules are a separate project: the **OWASP Core Rule Set** (CRS), generic rules for SQL injection, cross-site scripting, remote code execution, protocol violations and more, written in ModSecurity's rule language. CRS 4 is current (4.30.0, with 4.25.2 as the long-term support release); CRS 3.3 is end of life.

None of it is on the node. Ubuntu 26.04 packages `libmodsecurity3t64` 3.0.14, `libnginx-mod-http-modsecurity` 1.0.3 and `modsecurity-crs` 3.3.8, but the nginx module is built for Ubuntu's own nginx 1.28.3, and nginx refuses a dynamic module built for another version:

```text
nginx: [emerg] module "/usr/lib/nginx/modules/ngx_http_modsecurity_module.so" version 1028003 instead of 1031008 in /etc/nginx/nginx.conf:1
```

(The numbers are nginx versions as nginx stores them, 1.28.3 and 1.31.8.) With nginx.org's nginx, the connector is built from source as a dynamic module, with `./configure --with-compat --add-dynamic-module=/path/to/ModSecurity-nginx` against the same nginx version, which is [[modules-and-building-from-source]]'s subject; and Ubuntu's CRS 3.3 is the end-of-life series in any case. So this section is configuration and output to read, not to run.

The nginx side is six directives, all valid in `http`, `server` and `location`:

```nginx
load_module modules/ngx_http_modsecurity_module.so;     # main context, top of nginx.conf

http {
    modsecurity on;                                      # default off
    modsecurity_rules_file /etc/nginx/modsec/main.conf;
    modsecurity_transaction_id $request_id;              # ties ModSecurity's logs to nginx's
    # modsecurity_rules '...'                             rules inline
    # modsecurity_rules_remote KEY URL                    rules downloaded at start
    # modsecurity_use_error_log on|off                    default on
}
```

`main.conf` is ModSecurity's own language, and the order is CRS's:

```text
Include /etc/nginx/modsec/modsecurity.conf
Include /etc/nginx/modsec/crs/crs-setup.conf
Include /etc/nginx/modsec/crs/plugins/*-config.conf
Include /etc/nginx/modsec/crs/plugins/*-before.conf
Include /etc/nginx/modsec/crs/rules/*.conf
Include /etc/nginx/modsec/crs/plugins/*-after.conf
```

- **`modsecurity.conf`** is the engine's configuration, copied from the project's `modsecurity.conf-recommended`. It starts with "Use detection only to start with" and `SecRuleEngine DetectionOnly`, inspects request bodies up to `SecRequestBodyLimit 13107200` bytes, and writes an audit log (`SecAuditEngine RelevantOnly`, `SecAuditLog /var/log/modsec_audit.log`). It names `unicode.mapping`, a file that must be copied beside it.
- **`crs-setup.conf`** sets CRS's options, each as a rule that sets a variable.
- **Plugins** hold what CRS 3 shipped as exclusion packages for applications such as WordPress, and extra rule sets; CRS 4 moved them out of the core.

`nginx -t` then prints two notices, `ModSecurity-nginx v1.0.4 (rules loaded inline/local/remote: 0/N/0)`, with N the number of rules read from files, and `libmodsecurity3 version 3.0.17`.

### Anomaly scoring

CRS does not block on the first rule that matches. Each matching rule adds points to the request's **anomaly score**, by its severity: CRITICAL 5, ERROR 4, WARNING 3, NOTICE 2. At the end of phase 2, after the request body has been read, rule 949110 in `REQUEST-949-BLOCKING-EVALUATION.conf` compares the total with a threshold, and denies with 403 if it is reached:

```text
SecRule TX:BLOCKING_INBOUND_ANOMALY_SCORE "@ge %{tx.inbound_anomaly_score_threshold}" \
    "id:949110,\
    phase:2,\
    deny,\
    t:none,\
    msg:'Inbound Anomaly Score Exceeded (Total Score: %{TX.BLOCKING_INBOUND_ANOMALY_SCORE})',\
    ...
```

The thresholds are rule 900110 in `crs-setup.conf`: `tx.inbound_anomaly_score_threshold=5` and `tx.outbound_anomaly_score_threshold=4` (rule 959100 checks responses the same way). At the defaults, one CRITICAL rule is enough to block, and two WARNINGs are too; one WARNING alone is logged and let through. Raising the threshold is the coarse way to trade protection for fewer false positives.

In nginx's error log, ModSecurity writes each matching rule at `info`, seen only with `error_log ... info`, and the denial at `error`, which `modsecurity_use_error_log off` turns off. For `GET /search?q=1' or '1'='1`, trimmed:

```text
[info] ... ModSecurity: Warning. ... [file ".../REQUEST-942-APPLICATION-ATTACK-SQLI.conf"] [line "47"] [id "942100"] [msg "SQL Injection Attack Detected via libinjection"] [data "Matched Data: ... found within ARGS:q: 1' or '1'='1"] [severity "2"] [ver "OWASP_CRS/4.30.0"] ... [tag "attack-sqli"] [tag "paranoia-level/1"] ... [uri "/search"] [unique_id "..."] ...
[error] ... ModSecurity: Access denied with code 403 (phase 2). Matched "Operator `Ge' with parameter `5' against variable `TX:BLOCKING_INBOUND_ANOMALY_SCORE' (Value: `5' ) [file ".../REQUEST-949-BLOCKING-EVALUATION.conf"] ... [id "949110"] [msg "Inbound Anomaly Score Exceeded (Total Score: 5)"] ... [tag "anomaly-evaluation"] ..., client: 192.0.2.10, server: www.example.test, request: "GET /search?q=1%27%20or%20%271%27=%271 HTTP/1.1", host: "www.example.test"
```

- **`[id "942100"]`** is the rule that matched, the number you need for an exclusion. `[severity "2"]` is CRITICAL on syslog's scale (0 is the most severe), which is 5 points.
- **`[tag "paranoia-level/1"]`**: the paranoia level the rule belongs to.
- **`[unique_id ...]`** is the transaction id, here nginx's `$request_id`, which finds the same request in the audit log and in an access log that logs `$request_id`.
- **949110's line** says why the request was refused: the score reached 5.

### Paranoia levels

Every CRS rule belongs to a **paranoia level** from 1 to 4. The default is 1; each level adds rules that catch more and misfire more. `crs-setup.conf.example` describes them: at PL1 "you should face FPs rarely"; "PL2 comes with some FPs which you need to handle"; PL3 "is aimed at users experienced at the handling of FPs"; and "Running PL4 will likely produce a very high number of FPs which have to be treated before the site can go productive". The setting is rule 900000:

```text
SecAction \
    "id:900000,\
    phase:1,\
    pass,\
    t:none,\
    nolog,\
    tag:'OWASP_CRS',\
    ver:'OWASP_CRS/4.30.0',\
    setvar:tx.blocking_paranoia_level=1"
```

A second variable, `tx.detection_paranoia_level` (rule 900001), runs the rules of a higher level and logs them without adding them to the blocking score: the way to see what PL2 would block before turning it on.

### DetectionOnly and false positives

A **false positive** is a legitimate request the rules call an attack: a comment field that contains SQL in a programming forum, an editor that posts HTML. Every new deployment has them, so every deployment starts in **`SecRuleEngine DetectionOnly`**: the rules run and log, and nothing is blocked. Read the log for a few weeks of real traffic, write **exclusions** for each false positive, then set `SecRuleEngine On`.

Exclusions come in two kinds, and their place in `main.conf` matters:

```text
# before the CRS rules: switch a rule off for one argument, on one path only
SecRule REQUEST_URI "@beginsWith /admin/editor" \
    "id:1020,phase:1,pass,nolog,ctl:ruleRemoveTargetById=941150;ARGS:text_input"

# after the CRS rules: remove a rule, or one argument from a rule, everywhere
SecRuleRemoveById 933151
SecRuleUpdateTargetById 941320 "!ARGS:wp_post"
```

- **Runtime exclusions** (`ctl:` actions) are rules themselves, so they must run before the rules they change; CRS's `REQUEST-900-EXCLUSION-RULES-BEFORE-CRS.conf` is their file.
- **Configure-time exclusions** change rules already loaded, so they come after; `RESPONSE-999-EXCLUSION-RULES-AFTER-CRS.conf` is theirs.
- **Narrow is better.** Removing one argument from one rule on one path keeps the rule for everything else; `SecRuleRemoveById` removes it everywhere.

The cost is real: every request now runs through hundreds of regular expressions, response inspection buffers bodies, and someone has to own the exclusions as the application changes.

### Coraza

[Coraza](https://coraza.io/docs/tutorials/introduction/) is an OWASP WAF engine written in Go, "100% compatible with the OWASP Core Rule Set", with the same rule language. Its connectors for Caddy and for Proxy-WASM (Envoy) are stable; for HAProxy and Traefik, previews. The nginx connector is the "Coraza NGINX Experimental Connector" ([coraza-nginx](https://github.com/corazawaf/coraza-nginx)), which needs libcoraza 1.8.0 or later and has directives in the same pattern:

```nginx
coraza on;
coraza_rules_file /etc/nginx/coraza/main.conf;
coraza_transaction_id $request_id;
```

It is packaged for Ubuntu's nginx in a personal package archive (`ppa:pierrepomes/coraza-nginx`), not for nginx.org's. Experimental means what it says: try it beside ModSecurity on a copy of production traffic before trusting it.

### In front of nginx

The other place for a WAF is before the request reaches nginx: a CDN's managed rules or a cloud load balancer's WAF, both running CRS-style rules with someone else operating the engine. [[cdns-and-cloud-load-balancers]] compares them. nginx behind them still needs everything in this module: requests that bypass the CDN, or come from inside, meet nginx directly.

```mistakes
- **Comparing with another branch's fix.** 1.31.2 is newer than 1.30.6 and still vulnerable to a bug fixed in 1.31.7 and 1.30.6; compare with your own branch's fixed version.
- **Reading a distribution's version as upstream's.** Ubuntu's 1.28.3 carries fixes made after 1.28.3; check its changelog and tracker, not the number.
- **Trusting `nginx -v` after an upgrade.** It reads the file; the master runs what it started with until a restart or a binary upgrade. Check `/proc/PID/exe` for `(deleted)`.
- **Expecting a reload to load new code.** It reloads configuration; new workers are forked from the old master.
- **Upgrading `nginx` without its module packages**, or without rebuilding your own modules. Each is built for one exact version.
- **Matching an attack in `$uri`.** It is decoded and has no query string; match the raw `$request_uri` and write the pattern for every encoding the application accepts.
- **Giving the patched server one `access_log` with `if=`.** That replaces the inherited main log; name the main log again.
- **Starting a WAF with `SecRuleEngine On`.** Start in DetectionOnly, write exclusions, then block.
- **Installing Ubuntu's `libnginx-mod-*` packages beside nginx.org's nginx.** They are built for Ubuntu's 1.28.3, and nginx refuses to load them.
```

## Practice

```quiz
id: ap-branch
question: "An advisory says \"Not vulnerable: 1.31.7+, 1.30.6+\" and \"Vulnerable: 1.31.2-1.31.6, 1.30.0-1.30.5\". Which servers are vulnerable? Choose all that apply."
options:
  - text: "Mainline 1.31.2"
    correct: true
  - "Mainline 1.31.8"
  - text: "Stable 1.30.5"
    correct: true
  - "Stable 1.30.6"
explain: "Each branch has its own fixed version. 1.31.2 is newer than 1.30.6, but its branch's fix is 1.31.7."
```

```quiz
id: ap-deleted
question: "After `apt-get install --only-upgrade nginx`, `nginx -v` shows the fixed version and `/proc/$(cat /run/nginx.pid)/exe` shows `/usr/sbin/nginx (deleted)`. What runs, and what changes it?"
options:
  - "The new code; the link is cosmetic"
  - "The new code in the workers, the old code in the master; a reload finishes the job"
  - text: "The old code everywhere; a restart or a binary upgrade starts a master from the new file"
    correct: true
  - "Nothing: nginx stops when its binary is deleted"
explain: "A reload forks new workers from the running master, which still has the old program. Only a new master runs the new file."
```

```quiz
id: ap-ubuntu
question: "A scanner flags Ubuntu's `nginx 1.28.3-2ubuntu1.12` for a CVE fixed upstream in 1.30.1. How do you decide?"
options:
  - "It is vulnerable: 1.28.3 is older than 1.30.1"
  - "It is safe: Ubuntu fixes everything"
  - text: "Look the CVE up in Ubuntu's tracker or the package changelog: Ubuntu backports fixes without changing the upstream number"
    correct: true
  - "Compare 2ubuntu1.12 with 1.30.1 using dpkg"
explain: "Only nginx.org's packages carry upstream's numbering. A distribution's package records its fixes in its changelog and its CVE tracker."
```

```quiz
id: ap-feature
question: "An advisory affects ngx_http_mp4_module. nginx.org's nginx has the module built in, and no configuration file uses the `mp4` directive. What follows?"
options:
  - text: "The bug cannot be reached through this configuration, so the upgrade is less urgent; it is still needed, as a later change may add `mp4`"
    correct: true
  - "The server is fully exposed, since the module is compiled in"
  - "The server is safe for good and needs no upgrade"
  - "Removing the module needs a rebuild, so nothing can be done"
explain: "A module's handler runs only where its directive turns it on. Use that to set the urgency, not to skip the patch."
```

```quiz
id: ap-vpatch
question: "A virtual patch matches `class.module.classLoader` in `$request_uri` and returns 403. Which attacks still reach the application? Choose all that apply."
options:
  - text: "The same parameter in a POST form body"
    correct: true
  - "The parameter in the query string, written `CLASS.MODULE.CLASSLOADER`, with a `~*` regex"
  - text: "The parameter in a JSON body"
    correct: true
  - "The parameter repeated twice in the query string"
explain: "A map on the request URI never sees a body. Case and repetition are handled by a case-insensitive regex that searches the whole URI."
```

```quiz
id: ap-anomaly
question: "CRS runs at its defaults: paranoia level 1, inbound threshold 5. A request matches one WARNING rule (3 points). What happens with `SecRuleEngine On`?"
options:
  - "403, since a rule matched"
  - text: "It is logged and passed: 3 is below the threshold"
    correct: true
  - "403 at phase 1, before the body is read"
  - "It is blocked only at paranoia level 2"
explain: "Rule 949110 denies when the total reaches 5: one CRITICAL rule, or two WARNINGs."
```

```quiz
id: ap-detection
question: "What does `SecRuleEngine DetectionOnly` do?"
options:
  - "Only the rules marked detection run"
  - text: "Every rule runs and logs, and no request is blocked"
    correct: true
  - "Requests are blocked, but nothing is logged"
  - "Only response bodies are inspected"
explain: "It is how a WAF starts: collect the false positives from real traffic, write exclusions, then switch to On."
```

```quiz
id: ap-module
question: "Why will Ubuntu's `libnginx-mod-http-modsecurity` not load into the lab's nginx?"
options:
  - "ModSecurity v3 has no nginx connector"
  - text: "It is built for Ubuntu's nginx 1.28.3, and nginx refuses a dynamic module built for another version"
    correct: true
  - "nginx.org's nginx is built without dynamic module support"
  - "It needs CRS 4, and Ubuntu ships CRS 3.3"
explain: "nginx checks each module's version at load_module and stops with \"version 1028003 instead of 1031008\". Build the connector against your own nginx with --with-compat."
```

```task
id: vp-classloader-task
title: Block a class-loader attack in front of an application
goal: |
  The setup started app1 and wrote `/etc/nginx/conf.d/legacy-api.conf`: a server for `api.example.test` that proxies everything to app1. The application behind it has an unpatched bug reached through request parameters whose name starts with `class.module.classLoader`, the shape of Spring4Shell (CVE-2022-22965).

  Change `legacy-api.conf` so that nginx answers 403 to any request whose URI contains `class.module.classLoader`, in any letter case and with either dot written as `.` or as `%2E` or `%2e`, and writes those requests, and only those, to `/var/log/nginx/blocked.log`. Every other request still reaches app1 and is still logged in `/var/log/nginx/access.log`. Test and reload.
hints:
  - "A `map $request_uri $NAME` at the top of the file, outside `server`, with `default 0;` and a quoted `~*` regex that sets 1; write each dot as `(?:\\.|%2e)`."
  - "In the server: `access_log /var/log/nginx/access.log main;`, `access_log /var/log/nginx/blocked.log main if=$NAME;`, and `if ($NAME) { return 403; }`."
setup: |
  nlab backends 1 > /dev/null
  sudo rm -f /etc/nginx/conf.d/report.conf /etc/nginx/conf.d/legacy.conf
  sudo tee /etc/nginx/conf.d/legacy-api.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name api.example.test;

      location / {
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -s reload
checks:
  - name: the plain attack gets 403
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' 'http://api.example.test/orders?class.module.classLoader.resources.x=1' 2>&1
    expect: "403"
    within: 30
  - name: other letter cases and encoded dots get 403 too
    run: |
      for q in 'CLASS.MODULE.CLASSLOADER.x=1' 'class%2Emodule%2eclassLoader.x=1' 'a=1&Class%2eModule.ClassLoader.x=1'; do printf '%s ' "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' "http://api.example.test/orders?$q" 2>&1)"; done; echo
    expect: "403 403 403"
    within: 30
  - name: ordinary requests still reach app1
    run: curl -sS -m 10 'http://api.example.test/orders?class=premium&module=2' 2>&1 | jq -r '.app' 2>&1
    expect: "app1"
    within: 30
  - name: blocked.log holds the blocked request and not the ordinary one
    run: |
      g="good$$"; b="bad$$"
      curl -sS -m 10 -o /dev/null "http://api.example.test/orders?ref=$g"
      i=0; until sudo grep -q "$g" /var/log/nginx/access.log 2>/dev/null || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
      curl -sS -m 10 -o /dev/null "http://api.example.test/orders?class.module.classLoader.x=$b"
      i=0; until sudo grep -q "$b" /var/log/nginx/blocked.log 2>/dev/null || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
      if sudo grep -q "$b" /var/log/nginx/blocked.log 2>/dev/null; then sudo grep -q "$g" /var/log/nginx/blocked.log && echo "an ordinary request is in blocked.log too" || echo "only the blocked request"; else echo "the blocked request is not in /var/log/nginx/blocked.log"; fi
    expect: "only the blocked request"
    within: 30
  - name: access.log still gets ordinary requests
    run: |
      g="plain$$"
      curl -sS -m 10 -o /dev/null "http://api.example.test/orders?ref=$g"
      i=0; until sudo grep -q "$g" /var/log/nginx/access.log 2>/dev/null || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
      sudo grep -q "$g" /var/log/nginx/access.log && echo "logged" || echo "not in /var/log/nginx/access.log"
    expect: "logged"
    within: 30
solution: |
  sudo tee /etc/nginx/conf.d/legacy-api.conf > /dev/null <<'EOF'
  map $request_uri $block_classloader {
      default                                             0;
      "~*class(?:\.|%2e)module(?:\.|%2e)classloader"      1;
  }

  server {
      listen 80;
      server_name api.example.test;

      access_log /var/log/nginx/access.log main;
      access_log /var/log/nginx/blocked.log main if=$block_classloader;

      if ($block_classloader) {
          return 403;
      }

      location / {
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

## How others do it

Every server faces the same three jobs: run with as little privilege as it can, parse requests strictly enough that nothing behind it parses them differently, and decide where a WAF goes.

| | Privileges | Version in responses | Request parsing | WAF |
| --- | --- | --- | --- | --- |
| **nginx** | Master as root, workers as `user` | `server_tokens on` by default; `off` or `build`; a custom string only in Plus | Refuses `Content-Length` with `Transfer-Encoding`, HTTP/1.0 with `Transfer-Encoding`, bare LF in chunks; drops invalid header names (`ignore_invalid_headers`), underscores off | ModSecurity v3 through a connector you build, Coraza (experimental), or F5 WAF for NGINX (commercial) |
| **Apache httpd** | Started as root, "switches to the user defined by the User directive" | `ServerTokens Full` by default; `ServerSignature Off` | `HttpProtocolOptions Strict` by default | ModSecurity began here as `mod_security`; v2 still runs as an Apache module |
| **HAProxy** | `chroot` into a jail that must be "empty and non-writable to anyone", then `user` and `group` | Adds no version of its own | With both length headers, drops `Content-Length`, goes by the chunks and closes the connection after the response; `http-request deny` answers 403 | Coraza through SPOE (preview); a WAF in HAProxy Technologies' commercial edition |
| **Caddy** | Runs as any user; Go's memory safety rules out a class of bugs | Sends `Server: Caddy`, without a version | Go's HTTP parser | Coraza (stable connector) |
| **Traefik** | Runs as any user, also Go | No version | Go's HTTP parser | Coraza as a plugin (preview) |
| **Envoy** | Hardened core by its threat model | No version by default | `headers_with_underscores_action`; the edge guide asks for `REJECT_REQUEST`, `normalize_path` and `merge_slashes` | Coraza through Proxy-WASM (stable) |
| **Cloudflare** | Not yours to run | Its own `Server` header | Its edge parses first | Managed rulesets: the Free Managed Ruleset on every plan; the Cloudflare Managed Ruleset and the Cloudflare OWASP Core Ruleset on Pro and above |
| **Azure Application Gateway** | Not yours to run | Not yours to set | Its own parser; its WAF names "HTTP request smuggling" and "HTTP response splitting" among the attacks it stops | WAF based on OWASP CRS (3.2, 3.1, 3.0) and Microsoft's Default Rule Set, in detection or prevention mode, with CRS's anomaly scoring (Critical 5, Error 4, Warning 3, Notice 2, block at 5) |
<!-- capture: the Server header each comparison server sends in the nginx-compare add-on (Caddy's and the absence of a version in Traefik and Envoy are from their docs, not captured) -->

What stands out:

- **Apache's own view of hiding the version.** Its `ServerTokens` documentation says: "disabling the Server: header does nothing at all to make your server more secure. The idea of "security through obscurity" is a myth". The same holds for `server_tokens off`: it saves a scanner one request.
- **`.htaccess` has no nginx counterpart, on purpose.** Apache reads a `.htaccess` file in every directory of the path, so anyone who can write one into the web root changes the server's configuration; its [security tips](https://httpd.apache.org/docs/2.4/misc/security_tips.html) recommend `AllowOverride None`, the default since 2.3.9. nginx reads configuration only at start and reload, from files root owns.
- **Memory safety.** Caddy's [features page](https://caddyserver.com/features) says "Go programs like Caddy are impervious to a whole class of security vulnerabilities", the buffer overflows and use-after-frees that fill nginx's advisories table. Caddy also enables HTTPS by default and has no CGI handler: the `http.handlers.cgi` module "does not come with Caddy".
- **Headers are opt-in everywhere.** Traefik's [Headers middleware](https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/headers/) "manages the headers of requests and responses", with `stsSeconds`, `frameDeny`, `contentTypeNosniff` and `contentSecurityPolicy`, none of them set by default, just as nginx sends no security headers until `add_header` says so ([[headers-and-cors]]).
- **Envoy's defaults are for a mesh.** Its edge guide says the defaults are "tailored for the service mesh use case", and asks an edge proxy to set `use_remote_address` "to avoid consuming HTTP headers from external clients", `headers_with_underscores_action` to `REJECT_REQUEST`, and `normalize_path` and `merge_slashes`; its [threat model](https://www.envoyproxy.io/docs/envoy/latest/intro/arch_overview/security/threat_model) states that "Envoy's core components are considered to be hardened against both untrusted downstream and upstream peers", and rates each extension separately.
- **The same rules everywhere.** Azure's WAF, Cloudflare's OWASP ruleset, ModSecurity and Coraza all run CRS or a descendant of it, with the same scores and the same detection-first advice. What differs is who runs the engine and who writes the exclusions.

When you would pick each, for this job:

- **nginx**: when you control the host and want strict request parsing, a small attack surface by turning off unused modules, and a WAF only where an application needs one.
- **Apache httpd**: when ModSecurity v2 rules and `.htaccess`-based hosting are already in place and changing them costs more than they risk.
- **HAProxy**: as a strict front that cleans requests before anything else sees them, with `chroot` and ACLs that deny at the edge.
- **Caddy**: when the team wants memory-safe code and HTTPS without configuration, and Coraza's stable connector for a WAF.
- **Traefik**: when routes come from containers and security headers belong to each route as a middleware.
- **Envoy**: in a mesh or at a large edge, where its threat model and per-extension security posture matter.
- **Cloudflare or another CDN**: when you want a managed WAF and DDoS absorption run by someone else, in front of an nginx that is still hardened.
- **Azure Application Gateway**: on Azure, when a managed CRS-based WAF with detection and prevention modes belongs in the load balancer.

Part 8 runs Apache httpd, HAProxy, Caddy, Traefik and Envoy beside nginx, and [[cdns-and-cloud-load-balancers]] compares the managed edges.
