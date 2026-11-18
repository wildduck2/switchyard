---
id: security-headers
title: "Security headers"
summary: "A handful of response headers tell a browser to use HTTPS only, which scripts and frames to allow, not to guess types, how much of a URL to leak and which device features a page may use. nginx sends them with add_header and always; curl shows them but obeys none, so this lesson says what the browser does with each. Build a shop on HTTPS with HSTS and a plain-HTTP redirect without it, a Content-Security-Policy with frame-ancestors and a Report-Only rollout, X-Frame-Options, X-Content-Type-Options, Referrer-Policy and Permissions-Policy, learn the ones to leave out, and keep them on every response, HTML-only ones on HTML only."
minutes: 40
objectives:
  - "Say for each security header what attack it blunts and what a browser does when it sees it"
  - "Send `Strict-Transport-Security` on HTTPS responses only, redirect plain HTTP without it, and know what `includeSubDomains` and `preload` commit you to"
  - "Write a `Content-Security-Policy` with `default-src` and `frame-ancestors`, roll a policy out with `Content-Security-Policy-Report-Only`, and know that several policies all apply"
  - "Send `X-Frame-Options`, `X-Content-Type-Options`, `Referrer-Policy` and `Permissions-Policy` with correct values, and say which headers not to send any more"
  - "Keep the headers on every response with a snippet and `always`, and limit HTML-only headers to HTML with a `map` on `$sent_http_content_type`"
sources:
  - title: "MDN: Strict-Transport-Security"
    url: https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Strict-Transport-Security
  - title: "HSTS preload list submission (hstspreload.org)"
    url: https://hstspreload.org/
  - title: "MDN: Content-Security-Policy"
    url: https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Content-Security-Policy
  - title: "MDN: CSP frame-ancestors"
    url: https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Content-Security-Policy/frame-ancestors
  - title: "MDN: Content-Security-Policy-Report-Only"
    url: https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Content-Security-Policy-Report-Only
  - title: "W3C: Content Security Policy Level 3 (frame-ancestors and X-Frame-Options)"
    url: https://www.w3.org/TR/CSP3/#frame-ancestors-and-frame-options
  - title: "MDN: X-Frame-Options"
    url: https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/X-Frame-Options
  - title: "MDN: X-Content-Type-Options"
    url: https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/X-Content-Type-Options
  - title: "MDN: Referrer-Policy"
    url: https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Referrer-Policy
  - title: "MDN: Permissions-Policy"
    url: https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Permissions-Policy
  - title: "MDN: X-XSS-Protection"
    url: https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/X-XSS-Protection
  - title: "OWASP: HTTP Security Response Headers Cheat Sheet"
    url: https://cheatsheetseries.owasp.org/cheatsheets/HTTP_Headers_Cheat_Sheet.html
  - title: "nginx: Module ngx_http_headers_module"
    url: https://nginx.org/en/docs/http/ngx_http_headers_module.html
  - title: "nginx: $sent_http_name"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#var_sent_http_
---

## What they are for

Every header in this lesson is an instruction to a **browser**. curl, a back end and nginx itself ignore them; they matter only when a person's browser loads the page, and each one closes a door an attacker would use against that person:

| Header | What the browser does with it | What it blunts |
| --- | --- | --- |
| `Strict-Transport-Security` | Uses HTTPS for this host, and refuses to let the user click past a certificate error, for `max-age` seconds | A network attacker downgrading the user to plain HTTP |
| `Content-Security-Policy` | Loads scripts, styles, images, frames and connections only from the sources the policy names | Injected scripts (cross-site scripting), and framing with `frame-ancestors` |
| `X-Frame-Options` | Refuses to show the page in a frame of another site | Clickjacking, in browsers older than `frame-ancestors` |
| `X-Content-Type-Options: nosniff` | Uses the `Content-Type` it is given and refuses scripts and styles of the wrong type | A file uploaded as text being run as script or HTML |
| `Referrer-Policy` | Decides how much of the page's URL goes in the `Referer` of requests it makes | Tokens and paths leaking to other sites |
| `Permissions-Policy` | Turns off device features (camera, microphone, location...) for the page and its frames | A compromised page or embedded frame using them |

The [OWASP HTTP headers cheat sheet](https://cheatsheetseries.owasp.org/cheatsheets/HTTP_Headers_Cheat_Sheet.html) keeps the recommended values current; this lesson uses them. Every header is written with `always`: an error page is a page too, rendered by the same browser.

## A shop on HTTPS

HSTS only means something over HTTPS, so the shop gets a certificate from the lab's CA ([[tls-in-nginx]] teaches the TLS lines; here they are just enough to serve) and a page:

```console runnable
$ nlab cert shop.example.test
/home/learner/lab/certs/shop.example.test.crt and shop.example.test.key for shop.example.test, signed by the lab CA /etc/nlab/ca/ca.crt

$ mkdir -p ~/lab/shop && printf '<html>\n<title>shop</title>\n<h1>shop</h1>\n' > ~/lab/shop/index.html
```

The headers that suit every page of a site go in a snippet, kept outside `conf.d` so it is read only where it is included ([[the-configuration-language]]):

```console runnable
$ sudo mkdir -p /etc/nginx/snippets; sudo tee /etc/nginx/snippets/security-headers.conf > /dev/null <<'EOF'
> add_header Content-Security-Policy "default-src 'self'; frame-ancestors 'none'" always;
> add_header X-Frame-Options DENY always;
> add_header X-Content-Type-Options nosniff always;
> add_header Referrer-Policy strict-origin-when-cross-origin always;
> add_header Permissions-Policy "camera=(), microphone=(), geolocation=()" always;
> EOF

$ sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name shop.example.test;
>     return 301 https://$host$request_uri;
> }
>
> server {
>     listen 443 ssl;
>     server_name shop.example.test;
>     ssl_certificate     /home/learner/lab/certs/shop.example.test.crt;
>     ssl_certificate_key /home/learner/lab/certs/shop.example.test.key;
>     root /home/learner/lab/shop;
>
>     add_header Strict-Transport-Security "max-age=31536000; includeSubDomains" always;
>     include /etc/nginx/snippets/security-headers.conf;
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 https://shop.example.test/ 2>/dev/null | grep -q '<h1>shop' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -D - -o /dev/null https://shop.example.test/ | tr -d '\r'
HTTP/1.1 200 OK
Server: nginx/1.31.8
Date: Mon, 16 Nov 2026 09:30:00 GMT
Content-Type: text/html
Content-Length: 41
Last-Modified: Mon, 16 Nov 2026 09:29:40 GMT
Connection: keep-alive
ETag: "6919a094-29"
Strict-Transport-Security: max-age=31536000; includeSubDomains
Content-Security-Policy: default-src 'self'; frame-ancestors 'none'
X-Frame-Options: DENY
X-Content-Type-Options: nosniff
Referrer-Policy: strict-origin-when-cross-origin
Permissions-Policy: camera=(), microphone=(), geolocation=()
Accept-Ranges: bytes
```
<!-- capture: the six added headers in config order, between ETag and Accept-Ranges; the dates and ETag vary -->

- **`listen 443 ssl;`** with **`ssl_certificate`** and **`ssl_certificate_key`** serves HTTPS with the certificate `nlab cert` made. curl trusts it without `-k` because the lab CA is in the system's trust store.
- **The port 80 server** has one job: `return 301 https://$host$request_uri;` sends every request to the same host and URI over HTTPS ([[rewrites-and-redirects]]).
- **The server-level `add_header` and the `include`** make one list at one level: the HSTS line, then the snippet's five. The server has no location that sets headers of its own, so the page gets all six.
- **`Last-Modified`**, **`ETag`** and **`Accept-Ranges`** are the static file's own ([[serving-static-content]]); nginx writes `Accept-Ranges` after the added headers.

The rest of the lesson takes the six in turn.

## Strict-Transport-Security

`Strict-Transport-Security: max-age=31536000; includeSubDomains` tells the browser: for the next 31,536,000 seconds (a year), reach this host only over HTTPS. From then on, a typed `http://shop.example.test/` or an old link is changed to HTTPS inside the browser, before any packet leaves, and a certificate error cannot be clicked through ([MDN](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Strict-Transport-Security)).

- **`max-age`** is counted from each response that carries the header, so a site that keeps sending it is never forgotten. `max-age=0` is how to switch HSTS off again, over HTTPS.
- **`includeSubDomains`** extends it to every name under this one: with it on `example.test`, `api.example.test` and `shop.example.test` are HTTPS-only too, including ones you have not made yet. Turn it on only when every subdomain serves HTTPS.
- **`preload`** asks to be built into browsers, through [hstspreload.org](https://hstspreload.org/), whose requirements are a valid certificate, a redirect from HTTP to HTTPS on the same host, HTTPS for all subdomains, and "an HSTS header on the base domain for HTTPS requests" with a `max-age` of at least 31536000, `includeSubDomains` and `preload`. Its warning: "inclusion in the preload list cannot easily be undone", and removal takes months to reach users. Preloading fixes the first visit, which HSTS alone cannot protect; it is a commitment, not a setting.

The one rule nginx must get right: HSTS on HTTPS responses only. Browsers ignore it over HTTP, "to prevent a manipulator in the middle", and MDN adds that the redirect from HTTP "must not include the Strict-Transport-Security header". That is why the line is in the 443 server and not in the snippet, which a port 80 server could include:

```console runnable
$ curl -sS -m 10 -D - -o /dev/null 'http://shop.example.test/cart?item=7' | tr -d '\r' | grep -i -e '^HTTP/' -e '^location' -e '^strict'
HTTP/1.1 301 Moved Permanently
Location: https://shop.example.test/cart?item=7

$ curl -sS -m 10 -D - -o /dev/null https://shop.example.test/nope | tr -d '\r' | grep -i -e '^HTTP/' -e '^strict' -e '^content-security' -e '^x-'
HTTP/1.1 404 Not Found
Strict-Transport-Security: max-age=31536000; includeSubDomains
Content-Security-Policy: default-src 'self'; frame-ancestors 'none'
X-Frame-Options: DENY
X-Content-Type-Options: nosniff
```
<!-- capture: the 301 keeps the path and query and has no HSTS; the 404 has all four -->

The redirect kept the path and query, `$request_uri`, and sent no HSTS; the 404 over HTTPS has it, thanks to `always`.

## Content-Security-Policy

A **Content Security Policy** is a list of directives, separated by `;`, each naming where one kind of content may come from ([MDN](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Content-Security-Policy)). The shop's is two:

- **`default-src 'self'`**: "default-src is a fallback for all other fetch directives", so scripts, styles, images, fonts and connections may come only from the page's own origin. The quotes are part of the keyword. And "if a CSP contains a default-src or a script-src directive, then inline JavaScript is not allowed to execute", nor `onclick=` attributes, inline styles or `eval()`. That is the protection, and the reason a policy breaks pages written with inline code until they move it to files or the application adds a nonce or a hash to each inline script.
- **`frame-ancestors 'none'`**: no page, not even the shop's own, may show this one in a frame. It "does not fall back to the default-src setting", and it "is not supported in the `<meta>` element", so it needs the header. `'self'` allows the same origin, and origins can be listed: `frame-ancestors 'self' https://partner.example`.

Two properties decide where a policy is written:

- **Every policy applies.** A response may carry several, from the header, a second header and a `<meta>` tag, and the browser enforces each: "Adding additional policies can only further restrict the capabilities of the protected resource." If the application sends a policy and nginx adds another, the page gets what both allow, which is usually less than either meant. Give each policy one owner. The application knows its scripts and can make nonces, so it often owns CSP, with nginx sending only `frame-ancestors` or nothing; the back end lesson shows how nginx takes over a header the application also sends.
- **Report-Only first.** [`Content-Security-Policy-Report-Only`](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Content-Security-Policy-Report-Only) "helps to monitor Content Security Policy (CSP) violations and their effects without enforcing the security policies". The browser reports what the policy would have blocked to an endpoint named with `report-to`, defined in a `Reporting-Endpoints` header; without `report-to` it "won't have any effect". Run the candidate policy in report-only mode, read the reports, fix the page, then move it to the real header:

```nginx
add_header Reporting-Endpoints 'csp="https://shop.example.test/csp-reports"' always;
add_header Content-Security-Policy-Report-Only "default-src 'self'; report-to csp" always;
```

The first value is in single quotes because it holds double quotes; nginx accepts either kind.

## X-Frame-Options

`X-Frame-Options: DENY` forbids every frame, `SAMEORIGIN` allows the page's own origin. The old third form, `ALLOW-FROM origin`, is obsolete: modern browsers "will ignore the header completely" when they see it ([MDN](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/X-Frame-Options)). Like `frame-ancestors`, it works as a header only; in a `<meta>` tag it "has no effect".

`frame-ancestors` replaces it. [CSP Level 3](https://www.w3.org/TR/CSP3/#frame-ancestors-and-frame-options): "the frame-ancestors directive overrides the X-Frame-Options header. If a resource is delivered with a policy that includes a directive named frame-ancestors and whose disposition is 'enforce', then the X-Frame-Options header will be ignored". Send both, as the shop does, with the same meaning: new browsers follow the policy, older ones the header. And as OWASP notes, framing protection matters for pages with something to click: "If the HTTP response is a redirect or an API returning JSON data, X-Frame-Options does not provide any security."

## X-Content-Type-Options

`nosniff` is the only value. It "Blocks a request if the request destination is of type style and the MIME type is not text/css, or of type script and the MIME type is not a JavaScript MIME type", and stops the browser guessing a type from the content, "In particular it prevents a browser from treating a response as text/html when it is loaded in a browsing context and the Content-Type header is absent or indicates a non-HTML type" ([MDN](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/X-Content-Type-Options)). The attack it stops: a user uploads a "picture" that is really HTML with a script, and a browser that sniffs runs it.

It is safe on every response, with one condition: types must be right. The stock `mime.types` maps extensions to types and `default_type application/octet-stream` covers the rest ([[serving-static-content]]); with `nosniff`, a stylesheet served with a wrong type is refused instead of guessed.

## Referrer-Policy

When a page loads anything or the user follows a link, the browser may send the page's URL in a `Referer` header ("a misspelling of the word referrer", which `Referrer-Policy` does not share). The policy decides how much ([MDN](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Referrer-Policy)):

| Value | Same origin | Other origin, HTTPS to HTTPS | HTTPS to HTTP |
| --- | --- | --- | --- |
| `no-referrer` | nothing | nothing | nothing |
| `same-origin` | full URL | nothing | nothing |
| `strict-origin` | origin only | origin only | nothing |
| `strict-origin-when-cross-origin` (the default) | full URL | origin only | nothing |
| `no-referrer-when-downgrade` | full URL | full URL | nothing |
| `unsafe-url` | full URL | full URL | full URL |

`origin` and `origin-when-cross-origin` are the same without the "strict" refusal on a downgrade. `strict-origin-when-cross-origin` is what browsers use when no policy is sent; OWASP still says to "Set the header explicitly rather than relying on browser defaults". A site whose URLs carry secrets, such as reset tokens or an admin's paths, sends `same-origin` or `no-referrer`.

## Permissions-Policy

`Permissions-Policy` lists device and browser features with the origins allowed to use them: `feature=(allowlist)`, comma-separated ([MDN](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Permissions-Policy)). In the allowlist, `()` means "The feature is disabled in top-level and nested browsing contexts", `self` allows the page's origin and its same-origin frames, `*` allows everyone, and `"https://a.example.com"` names an origin, in double quotes. `camera=(), microphone=(), geolocation=()` turns the three off for the shop and anything it frames; a page that needs one names it: `geolocation=(self)`. In nginx the whole value is one quoted parameter, so the double quotes around an origin are escaped or the value is single-quoted: `add_header Permissions-Policy 'geolocation=(self "https://maps.example.test")' always;`.

## Two more, and three to leave out

OWASP also recommends the cross-origin isolation headers, `Cross-Origin-Opener-Policy: same-origin` and `Cross-Origin-Resource-Policy: same-site`, against attacks like Spectre that read across the same-origin boundary. Their companion `Cross-Origin-Embedder-Policy: require-corp` "will block cross-origin resources not configured correctly from loading", so it is a decision for the application, not a default for nginx.

Three headers still in old guides do harm or nothing now:

- **`X-XSS-Protection`**: [non-standard and deprecated](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/X-XSS-Protection); the filter it controlled could itself "create XSS vulnerabilities in otherwise safe websites". OWASP: "Do not set this header or explicitly turn it off", that is `X-XSS-Protection: 0`, and use a CSP.
- **`Expect-CT`**: browsers now require Certificate Transparency anyway; OWASP: "Do not use it."
- **`Public-Key-Pins`**: removed from browsers after sites locked themselves out; never send it.

## HTML-only headers, on HTML only

`Content-Security-Policy` and `X-Frame-Options` protect documents. On JSON they protect nothing, per OWASP, and they cost bytes on every API call. A `map` on the type of the response sends them to HTML only. `$sent_http_content_type` is the `Content-Type` nginx is about to send, ready by the time the headers filter runs (the docs' own `expires` example maps it):

```console runnable
$ sudo tee /etc/nginx/conf.d/00-security-maps.conf > /dev/null <<'EOF'
> map $sent_http_content_type $csp {
>     ~^text/html  "default-src 'self'; frame-ancestors 'none'";
>     default      "";
> }
> map $sent_http_content_type $frame_options {
>     ~^text/html  DENY;
>     default      "";
> }
> EOF

$ sudo sed -i -e 's/^add_header Content-Security-Policy .*/add_header Content-Security-Policy $csp always;/' -e 's/^add_header X-Frame-Options .*/add_header X-Frame-Options $frame_options always;/' /etc/nginx/snippets/security-headers.conf; cat /etc/nginx/snippets/security-headers.conf
add_header Content-Security-Policy $csp always;
add_header X-Frame-Options $frame_options always;
add_header X-Content-Type-Options nosniff always;
add_header Referrer-Policy strict-origin-when-cross-origin always;
add_header Permissions-Policy "camera=(), microphone=(), geolocation=()" always;

$ sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
> server {
>     listen 80;
>     server_name shop.example.test;
>     return 301 https://$host$request_uri;
> }
>
> server {
>     listen 443 ssl;
>     server_name shop.example.test;
>     ssl_certificate     /home/learner/lab/certs/shop.example.test.crt;
>     ssl_certificate_key /home/learner/lab/certs/shop.example.test.key;
>     root /home/learner/lab/shop;
>
>     add_header Strict-Transport-Security "max-age=31536000; includeSubDomains" always;
>     include /etc/nginx/snippets/security-headers.conf;
>
>     location /api/ {
>         default_type application/json;
>         return 200 '{"ok": true}\n';
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 https://shop.example.test/api/ 2>/dev/null | grep -q ok || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in / /api/; do echo "== $p"; curl -sS -m 10 -D - -o /dev/null "https://shop.example.test$p" | tr -d '\r' | grep -i -e '^content-type' -e '^content-security' -e '^x-frame' -e '^x-content'; done
== /
Content-Type: text/html
Content-Security-Policy: default-src 'self'; frame-ancestors 'none'
X-Frame-Options: DENY
X-Content-Type-Options: nosniff
== /api/
Content-Type: application/json
X-Content-Type-Options: nosniff
```
<!-- capture: / has CSP and XFO, /api/ has only nosniff of the three; the sed added the /api/ location after root -->

- **`map $sent_http_content_type $csp`**: a type starting with `text/html` (which may carry `; charset=...`) gets the policy; anything else the empty string, and an empty value sends no header.
- **The `sed`** swaps the two fixed lines of the snippet for the variables (`-e` gives it two expressions, `cat` shows the result). The shop's file gains a JSON `/api/` location; `'{"ok": true}\n'` is in single quotes because the text holds double quotes.
- **`/api/`** has no `add_header` of its own, so it inherits the server's list, and the maps leave out the two document headers. `nosniff` stays: it is right on every response.

Header values that depend on the response, its type, its status (`$status`) or a header the back end sent (`$upstream_http_NAME`), all work this way.

```console runnable
$ sudo rm /etc/nginx/conf.d/shop.conf /etc/nginx/conf.d/00-security-maps.conf /etc/nginx/snippets/security-headers.conf; sudo nginx -s reload
```

```mistakes
- **HSTS on the plain HTTP server or in a shared snippet it includes.** Browsers ignore it there, and the redirect must not carry it; put it on HTTPS only.
- **`includeSubDomains` or `preload` before every subdomain has HTTPS.** Those names stop working for a year, or for good.
- **A CSP from nginx on top of the application's.** Both apply, and the page gets what both allow; give the header one owner.
- **`frame-ancestors` in a `<meta>` tag, or `X-Frame-Options: ALLOW-FROM`.** The first is not supported there, the second ignored.
- **`X-XSS-Protection: 1; mode=block` from an old guide.** Send nothing or `0`, and a CSP.
- **Security headers without `always`.** Error pages are HTML too.
```

## Practice

```quiz
id: sh-hsts-http
question: "A plain HTTP response carries `Strict-Transport-Security: max-age=31536000`. What does a browser do?"
options:
  - "Switches to HTTPS for a year"
  - text: "Ignores it: HSTS counts only when it arrives over HTTPS"
    correct: true
  - "Switches to HTTPS for this request only"
  - "Shows a warning"
explain: "A man in the middle could add or strip it on HTTP, so browsers ignore it there."
```

```quiz
id: sh-preload
question: "What must the base domain's HSTS header contain to be accepted by hstspreload.org? Choose all that apply."
options:
  - text: "A `max-age` of at least 31536000"
    correct: true
  - text: "`includeSubDomains`"
    correct: true
  - text: "`preload`"
    correct: true
  - "`always` on the add_header line"
explain: "Plus a valid certificate, an HTTP to HTTPS redirect, and HTTPS on every subdomain."
```

```quiz
id: sh-xfo
question: "A response carries `X-Frame-Options: DENY` and `Content-Security-Policy: frame-ancestors https://partner.example`. What does a current browser do when partner.example frames it?"
options:
  - "Blocks it: X-Frame-Options wins"
  - text: "Allows it: an enforced frame-ancestors makes the browser ignore X-Frame-Options"
    correct: true
  - "Blocks it: two framing rules always block"
  - "Shows it without scripts"
explain: "CSP Level 3: frame-ancestors overrides X-Frame-Options. Older browsers would follow DENY, so send matching values."
```

```quiz
id: sh-two-csp
question: "The application sends `Content-Security-Policy: script-src 'self' https://cdn.example`, and nginx adds `Content-Security-Policy: default-src 'self'`. Can the page load a script from cdn.example?"
options:
  - "Yes: the application's policy allows it"
  - text: "No: every policy applies, and nginx's allows only the page's own origin"
    correct: true
  - "Yes: the last header replaces the first"
  - "Only in Report-Only mode"
explain: "More policies can only restrict further."
```

```quiz
id: sh-nosniff
question: "What does `X-Content-Type-Options: nosniff` make the browser do?"
options:
  - "Encrypt the response"
  - text: "Use the declared Content-Type, and refuse scripts and stylesheets served with the wrong type"
    correct: true
  - "Hide the Referer"
  - "Refuse to frame the page"
explain: "It stops a file that is not declared as HTML or script from being run as one."
```

```quiz
id: sh-xxss
question: "What does OWASP recommend for X-XSS-Protection today?"
options:
  - "`1; mode=block` on every page"
  - text: "Do not set it, or send `0`, and use a Content-Security-Policy"
    correct: true
  - "`1; report=` with a reporting URL"
  - "Send it on JSON responses only"
explain: "The filter it controlled could create XSS holes; browsers have dropped it."
```

```task
id: sh-hsts
title: HTTPS only, said once
goal: |
  The setup makes a lab certificate for `shop.example.test` in `~/lab/certs` and a page in `~/lab/shop`. Write `/etc/nginx/conf.d/shop.conf` with two servers for `shop.example.test`:

  - on port 443 with TLS, the certificate `/home/learner/lab/certs/shop.example.test.crt` and key `/home/learner/lab/certs/shop.example.test.key`, serving `/home/learner/lab/shop`, where every response, 404 included, carries `Strict-Transport-Security: max-age=31536000; includeSubDomains`;
  - on port 80, redirecting every request with a 301 to the same host, path and query on `https`, and sending no `Strict-Transport-Security`.

  Reload.
setup: |
  sudo rm -f /etc/nginx/conf.d/shop.conf /etc/nginx/conf.d/00-security-maps.conf
  nlab cert shop.example.test > /dev/null
  mkdir -p /home/learner/lab/shop && printf '<h1>shop</h1>\n' > /home/learner/lab/shop/index.html
  sudo nginx -s reload
hints:
  - "`listen 443 ssl;` and the two `ssl_certificate` lines; `return 301 https://$host$request_uri;` in the port 80 server."
  - "Without `always`, the 404 goes out without HSTS."
checks:
  - name: the HTTPS page carries HSTS
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_code}\n' https://shop.example.test/ 2>&1; curl -sS -m 10 -D - -o /dev/null https://shop.example.test/ 2>&1 | tr -d '\r' | grep -i '^strict-transport-security:' | tr 'A-Z' 'a-z'
    expect: |
      200
      strict-transport-security: max-age=31536000; includesubdomains
    within: 30
  - name: an HTTPS 404 carries HSTS
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_code}\n' https://shop.example.test/nope 2>&1; curl -sS -m 10 -D - -o /dev/null https://shop.example.test/nope 2>&1 | tr -d '\r' | grep -i '^strict-transport-security:' | tr 'A-Z' 'a-z'
    expect: |
      404
      strict-transport-security: max-age=31536000; includesubdomains
  - name: plain HTTP redirects with 301, path and query kept, and no HSTS
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}\n' 'http://shop.example.test/cart?item=7' 2>&1; curl -sS -m 10 -D - -o /dev/null 'http://shop.example.test/cart?item=7' 2>&1 | tr -d '\r' | grep -ci '^strict-transport-security:'
    expect: |
      301 https://shop.example.test/cart?item=7
      0
solution: |
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;
      return 301 https://$host$request_uri;
  }

  server {
      listen 443 ssl;
      server_name shop.example.test;
      ssl_certificate     /home/learner/lab/certs/shop.example.test.crt;
      ssl_certificate_key /home/learner/lab/certs/shop.example.test.key;
      root /home/learner/lab/shop;

      add_header Strict-Transport-Security "max-age=31536000; includeSubDomains" always;
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: sh-admin
title: A security snippet for the admin site
goal: |
  The setup writes `/etc/nginx/conf.d/admin.conf`, a server for `admin.example.test` that includes `/etc/nginx/snippets/lab-security.conf` at server level (the setup leaves that file empty), answers `/` with 200, `/missing` with 404, and has an `/api/` location with its own `Cache-Control: no-store`. Fill the snippet so that every response carries these five headers, errors included:

  - `Content-Security-Policy: default-src 'self'; frame-ancestors 'none'`
  - `X-Frame-Options: DENY`
  - `X-Content-Type-Options: nosniff`
  - `Referrer-Policy: no-referrer`
  - `Permissions-Policy: geolocation=(), camera=()`

  Then make `/api/` carry them too, beside its `Cache-Control: no-store`. Reload.
setup: |
  sudo rm -f /etc/nginx/conf.d/00-security-maps.conf
  sudo mkdir -p /etc/nginx/snippets
  [ -f /etc/nginx/snippets/lab-security.conf ] || sudo touch /etc/nginx/snippets/lab-security.conf
  sudo tee /etc/nginx/conf.d/admin.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name admin.example.test;
      default_type text/plain;
      include /etc/nginx/snippets/lab-security.conf;

      location / {
          return 200 "admin\n";
      }
      location = /missing {
          return 404;
      }
      location /api/ {
          add_header Cache-Control no-store;
          return 200 "api\n";
      }
  }
  EOF
  sudo nginx -s reload
hints:
  - "Each line in the snippet is an `add_header ... always;`; quote the values with spaces or `;`."
  - "`/api/` has an `add_header` of its own, so it inherits none: include the snippet there too, or use `add_header_inherit merge;`."
checks:
  - name: / carries the five
    run: |
      curl -sS -m 10 -D - -o /dev/null http://admin.example.test/ 2>&1 | tr -d '\r' | grep -i -e '^content-security-policy:' -e '^x-frame-options:' -e '^x-content-type-options:' -e '^referrer-policy:' -e '^permissions-policy:' | tr 'A-Z' 'a-z' | LC_ALL=C sort
    expect: |
      content-security-policy: default-src 'self'; frame-ancestors 'none'
      permissions-policy: geolocation=(), camera=()
      referrer-policy: no-referrer
      x-content-type-options: nosniff
      x-frame-options: deny
    within: 30
  - name: the 404 carries the five
    run: |
      curl -sS -m 10 -D - -o /dev/null http://admin.example.test/missing 2>&1 | tr -d '\r' | grep -i -e '^content-security-policy:' -e '^x-frame-options:' -e '^x-content-type-options:' -e '^referrer-policy:' -e '^permissions-policy:' | tr 'A-Z' 'a-z' | LC_ALL=C sort
    expect: |
      content-security-policy: default-src 'self'; frame-ancestors 'none'
      permissions-policy: geolocation=(), camera=()
      referrer-policy: no-referrer
      x-content-type-options: nosniff
      x-frame-options: deny
  - name: /api/ carries the five and its Cache-Control
    run: |
      curl -sS -m 10 -D - -o /dev/null http://admin.example.test/api/ 2>&1 | tr -d '\r' | grep -i -e '^content-security-policy:' -e '^x-frame-options:' -e '^x-content-type-options:' -e '^referrer-policy:' -e '^permissions-policy:' -e '^cache-control:' | tr 'A-Z' 'a-z' | LC_ALL=C sort
    expect: |
      cache-control: no-store
      content-security-policy: default-src 'self'; frame-ancestors 'none'
      permissions-policy: geolocation=(), camera=()
      referrer-policy: no-referrer
      x-content-type-options: nosniff
      x-frame-options: deny
solution: |
  sudo tee /etc/nginx/snippets/lab-security.conf > /dev/null <<'EOF'
  add_header Content-Security-Policy "default-src 'self'; frame-ancestors 'none'" always;
  add_header X-Frame-Options DENY always;
  add_header X-Content-Type-Options nosniff always;
  add_header Referrer-Policy no-referrer always;
  add_header Permissions-Policy "geolocation=(), camera=()" always;
  EOF
  sudo tee /etc/nginx/conf.d/admin.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name admin.example.test;
      default_type text/plain;
      include /etc/nginx/snippets/lab-security.conf;

      location / {
          return 200 "admin\n";
      }
      location = /missing {
          return 404;
      }
      location /api/ {
          include /etc/nginx/snippets/lab-security.conf;
          add_header Cache-Control no-store;
          return 200 "api\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
