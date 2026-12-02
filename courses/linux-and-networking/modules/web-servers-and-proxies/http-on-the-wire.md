---
id: http-on-the-wire
title: "HTTP on the wire"
summary: "Read HTTP as the bytes it is: a request line, header fields and a body, and an answer with a status line, against a back end that echoes every request it gets and an nginx serving files; the methods and what makes them safe or idempotent; the status codes nginx answers with, and the redirects `curl -L` follows; conditional requests that end in `304`, ranges that end in `206`, chunks and gzip; and the four forms a request target takes, one of them for proxies."
minutes: 45
objectives:
  - Write a request by hand with `printf` and `nc`, and read its request line, its header fields, the empty line and the answer's status line
  - Send each method with `curl`, say which are safe and which idempotent, and read the status codes nginx answers with, from `200` to `505`
  - Follow redirects with `curl -L`, and get a `304` with `--etag-compare` or `-z`, and a `206` with `-r`
  - Read a chunked, gzipped body with `curl --raw`, and a request in absolute form, as a proxy gets it
sources:
  - title: "RFC 9110: HTTP Semantics"
    url: https://www.rfc-editor.org/rfc/rfc9110
  - title: "RFC 9112: HTTP/1.1"
    url: https://www.rfc-editor.org/rfc/rfc9112
  - title: "curl(1)"
    url: https://curl.se/docs/manpage.html
resources:
  - title: "Everything curl"
    url: https://everything.curl.dev/
    kind: book
    note: "curl's own book: every option of the HTTP chapters with what goes on the wire, redirects, conditions, ranges and proxies among them."
  - title: "MDN: An overview of HTTP"
    url: https://developer.mozilla.org/en-US/docs/Web/HTTP/Guides/Overview
    kind: guide
    note: "Requests, answers and their parts, as a browser sees them, with a page for every header and status code."
  - title: "MDN: HTTP response status codes"
    url: https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Status
    kind: reference
    note: "Every status code, what a server means by it, and what a browser does with it."
---

## The lab for this module

*Testing services by hand* sent a request to a web server with `nc` and read what `curl -v` printed. This module serves the web: Apache and nginx answer requests, HAProxy and nginx pass them on to other servers, and Squid keeps copies of the answers. All of it runs in the lab machine, on two networks one script makes:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/web-lab

$ ip -br addr show lan0; ip -br addr show srv0; ip netns list
lan0             UP             192.168.10.1/24 fe80::9808:d4ff:fe3c:9c2a/64 
srv0             UP             10.0.80.1/24 fe80::a475:c8ff:feb3:3625/64 
web3 (id: 5)
web2 (id: 4)
web1 (id: 3)
pc2 (id: 2)
pc1 (id: 1)
```

**`web-lab`** says nothing when it works. It made two bridges in the lab machine, and five network namespaces on them, each a machine of its own with one NIC, `eth0`:

- **`lan0`**, `192.168.10.1/24`, is a LAN of clients: **`pc1`** at `192.168.10.11` and **`pc2`** at `192.168.10.12`. Their default route is the lab machine, so they are the browsers of an office whose web server, proxy and gateway it is.
- **`srv0`**, `10.0.80.1/24`, is a network of servers: **`web1`**, **`web2`** and **`web3`**, at `10.0.80.11`, `.12` and `.13`. They have no route but this network, so they answer the lab machine alone. `pc1` reaches them only through a proxy that runs on it, as *Reverse proxies and load balancing* sets up.

Each server runs a back end, as a unit:

```console runnable
$ systemctl list-units "backend@*"
  UNIT                 LOAD   ACTIVE SUB     DESCRIPTION
  backend@web1.service loaded active running web-lab's back end web1, in the namespace web1
  backend@web2.service loaded active running web-lab's back end web2, in the namespace web2
  backend@web3.service loaded active running web-lab's back end web3, in the namespace web3

Legend: LOAD   → Reflects whether the unit definition was properly loaded.
        ACTIVE → The high-level unit activation state, i.e. generalization of SUB.
        SUB    → The low-level unit activation state, values depend on unit type.

3 loaded units listed. Pass --all to see loaded but inactive units, too.
To show all installed unit files use 'systemctl list-unit-files'.
```

**`backend@web1`** is one unit file, `/etc/systemd/system/backend@.service`, with the name after the `@` as its instance: the file runs `/usr/local/lib/lab/backend web1` in the namespace `web1`, as the user `www-data`. The back end is a small web server on port 80 that answers every request with the request it got, so what a client sent, and what a proxy in front of it passed on, is in the answer. `sudo systemctl stop backend@web2` takes one down; `start` brings it back. Running `web-lab` again makes the namespaces and their back ends anew.

## A request and its answer

A request by hand, as *Testing services by hand* wrote one: `printf` makes the bytes, and `nc` sends them to `web1`'s port 80 and prints what comes back:

```console runnable
$ printf "GET /hello HTTP/1.1\r\nHost: 10.0.80.11\r\nConnection: close\r\n\r\n" | nc 10.0.80.11 80
HTTP/1.1 200 OK
Server: web1
Date: Sat, 31 Oct 2026 19:48:14 GMT
Content-Type: text/plain; charset=utf-8
Content-Length: 79

web1 got GET /hello HTTP/1.1 from 10.0.80.1
Host: 10.0.80.11
Connection: close
```

HTTP/1.1 is text, in lines that end in a carriage return and a line feed, `\r\n`, which RFC 9112 calls CRLF. `cat -A` shows the ends of the lines: `^M` for each carriage return, and `$` for each line feed:

```console runnable
$ printf "GET /hello HTTP/1.1\r\nHost: 10.0.80.11\r\nConnection: close\r\n\r\n" | cat -A
GET /hello HTTP/1.1^M$
Host: 10.0.80.11^M$
Connection: close^M$
^M$
```

The request, line by line:

- **`GET /hello HTTP/1.1`** is the **request line**: the **method**, `GET`, what the client wants done; the **request target**, `/hello`, what it wants it done to; and the **version** of HTTP it speaks. One space between each.
- **`Host: 10.0.80.11`** is a **header field**: a name, a colon, and a value. `Host` names the server the client meant, as it wrote it in the URL. HTTP/1.1 requires it in every request, as the 400 below shows.
- **`Connection: close`** asks the server to close the connection after this answer. Without it, HTTP/1.1 keeps the connection open for the next request, and `nc` would wait for one; *HTTP/1.1, HTTP/2 and HTTP/3* is about that.
- **The empty line**, `^M$` alone, ends the header. A `GET` has no body, so the request ends there.

The answer has the same shape:

```console runnable
$ printf "GET /hello HTTP/1.1\r\nHost: 10.0.80.11\r\nConnection: close\r\n\r\n" | nc 10.0.80.11 80 | cat -A | head -n 7
HTTP/1.1 200 OK^M$
Server: web1^M$
Date: Sat, 31 Oct 2026 19:48:14 GMT^M$
Content-Type: text/plain; charset=utf-8^M$
Content-Length: 79^M$
^M$
web1 got GET /hello HTTP/1.1 from 10.0.80.1$
```

- **`HTTP/1.1 200 OK`** is the **status line**: the server's version, the **status code**, `200`, and a **reason phrase**, `OK`. Clients go by the number; the phrase is for people, and servers word it as they like.
- **`Server: web1`** names the software that answered. The back end sends its own name, so each answer says which back end it came from.
- **`Date`** is when the answer was made, always in GMT.
- **`Content-Type: text/plain; charset=utf-8`** says what the body is: a media type, `text/plain`, and a parameter, its character set.
- **`Content-Length: 79`** is the body's size in bytes. The client reads that many bytes after the empty line, and knows the answer is over. The body's lines end in `\n` alone: it is the back end's text, not HTTP's.
- **The body**: the back end's report. It got `GET /hello HTTP/1.1` from `10.0.80.1`, the lab machine's address on `srv0`, and the header fields after it are the request's, as it got them: 44 bytes of the first line, 17 of `Host`, 18 of `Connection`, 79 in all.

## The URL

curl takes a URL and makes the request from it. The back end shows what of it arrived:

```console runnable
$ curl -s "http://10.0.80.11/shop/red%20shoes?size=42&colour=red#reviews"
web1 got GET /shop/red%20shoes?size=42&colour=red HTTP/1.1 from 10.0.80.1
Host: 10.0.80.11
User-Agent: curl/8.18.0
Accept: */*
```

A URL's parts, in RFC 3986's names:

| Part | Here | Where it goes |
| --- | --- | --- |
| scheme | `http` | how to talk to the server: HTTP on TCP, port 80 by default |
| host | `10.0.80.11` | the address curl connects to, and the `Host` field |
| port | none, so 80 | the port curl connects to; written as `:8080` after the host |
| path | `/shop/red%20shoes` | the request target |
| query | `?size=42&colour=red` | the request target, after the path |
| fragment | `#reviews` | nowhere: the client keeps it |

**The fragment is not sent.** `#reviews` names a part of the page, for the browser to scroll to once it has the page; the server never sees it. **`%20`** is a space, **percent-encoded**: a URL holds no spaces, so a byte that is not allowed in it is written as `%` and its two hex digits. curl sends it as it is, and the server decodes it to find the file. The query is the server's to read; `name=value` pairs joined by `&` are the form browsers use, not a rule.

The default port, and the path `/` when there is none:

```console runnable
$ curl -s http://10.0.80.11:80/ | head -n 2; curl -s http://10.0.80.11 | head -n 1
web1 got GET / HTTP/1.1 from 10.0.80.1
Host: 10.0.80.11
web1 got GET / HTTP/1.1 from 10.0.80.1
```

`:80` is the default for `http`, so curl leaves it out of `Host`; with another port, `Host` is `10.0.80.11:8080`. A URL with no path asks for `/`.

## Methods

curl sends `GET` unless it is told otherwise:

```console runnable
$ curl -s -X DELETE http://10.0.80.11/carts/9 | head -n 1; curl -s -d "item=7&count=2" http://10.0.80.11/carts
web1 got DELETE /carts/9 HTTP/1.1 from 10.0.80.1
web1 got POST /carts HTTP/1.1 from 10.0.80.1
Host: 10.0.80.11
User-Agent: curl/8.18.0
Accept: */*
Content-Length: 14
Content-Type: application/x-www-form-urlencoded
and a body of 14 bytes
```

- **`-X DELETE`** sets the method, and changes nothing else about the request.
- **`-d "item=7&count=2"`** sends a body, and makes the method `POST`. The body is 14 bytes, so curl adds `Content-Length: 14`, and `Content-Type: application/x-www-form-urlencoded`, the type of what an HTML form sends. A request with a body says how long it is, as an answer does: the server reads that many bytes after the empty line.

Two more ways to send a body:

```console runnable
$ curl -s --json "{\"item\": 7}" http://10.0.80.11/carts; curl -s -T /etc/hostname http://10.0.80.11/notes/host.txt
web1 got POST /carts HTTP/1.1 from 10.0.80.1
Host: 10.0.80.11
User-Agent: curl/8.18.0
Content-Type: application/json
Accept: application/json
Content-Length: 11
and a body of 11 bytes
web1 got PUT /notes/host.txt HTTP/1.1 from 10.0.80.1
Host: 10.0.80.11
User-Agent: curl/8.18.0
Accept: */*
Content-Length: 5
and a body of 5 bytes
```

- **`--json`** is `-d` with `Content-Type: application/json` and `Accept: application/json`: the body is JSON, and the client wants JSON back.
- **`-T FILE`** uploads a file, with **`PUT`**: put this body at this path. `/etc/hostname` is `lab1` and its newline, 5 bytes.

`HEAD`, and `OPTIONS`:

```console runnable
$ curl -s -I http://10.0.80.11/hello; curl -s -X OPTIONS -i http://10.0.80.11/ | head -n 1
HTTP/1.1 200 OK
Server: web1
Date: Sat, 31 Oct 2026 19:48:14 GMT
Content-Type: text/plain; charset=utf-8
Content-Length: 98

HTTP/1.1 200 OK
```

**`-I`** sends **`HEAD`**: the answer `GET` would get, without its body. `Content-Length: 98` is the size the body would have: the 79 bytes of the `nc` request's report, with `HEAD` in the echoed request line for `GET`, less `Connection: close`, plus curl's `User-Agent` and `Accept`. A client uses `HEAD` to learn a file's size or date without fetching it. **`OPTIONS`** asks what the server allows at a path; the back end answers every method with its report, and **`-i`** prints the status line and the header before the body.

The back end writes one line to the journal for each request:

```console runnable
$ sudo journalctl -u backend@web1 -o cat | tail -n 9
10.0.80.1 - - [31/Oct/2026 19:48:14] "GET /shop/red%20shoes?size=42&colour=red HTTP/1.1" 200 -
10.0.80.1 - - [31/Oct/2026 19:48:14] "GET / HTTP/1.1" 200 -
10.0.80.1 - - [31/Oct/2026 19:48:14] "GET / HTTP/1.1" 200 -
10.0.80.1 - - [31/Oct/2026 19:48:14] "DELETE /carts/9 HTTP/1.1" 200 -
10.0.80.1 - - [31/Oct/2026 19:48:14] "POST /carts HTTP/1.1" 200 -
10.0.80.1 - - [31/Oct/2026 19:48:14] "POST /carts HTTP/1.1" 200 -
10.0.80.1 - - [31/Oct/2026 19:48:14] "PUT /notes/host.txt HTTP/1.1" 200 -
10.0.80.1 - - [31/Oct/2026 19:48:14] "HEAD /hello HTTP/1.1" 200 -
10.0.80.1 - - [31/Oct/2026 19:48:14] "OPTIONS / HTTP/1.1" 200 -
```

The client's address, two dashes where a web server's log has the user's identity and name, the time, the request line in quotes, and the status code. Apache's and nginx's logs, below and in *Apache*, have the same fields first.

RFC 9110 sorts the methods by what a client may assume about them:

| Method | Body | Safe | Idempotent | What it asks |
| --- | --- | --- | --- | --- |
| `GET` | no | yes | yes | send the resource |
| `HEAD` | no | yes | yes | send what `GET` would, without the body |
| `OPTIONS` | no | yes | yes | which methods and features are allowed |
| `POST` | yes | no | no | process this body: a form, an order, a new item |
| `PUT` | yes | no | yes | store this body at this path, in place of what is there |
| `PATCH` | yes | no | no | change part of the resource |
| `DELETE` | no | no | yes | remove the resource |
| `CONNECT` | no | no | no | open a tunnel to a host and port, through a proxy |

- **Safe** methods only read: a client, a crawler or a cache may send them at will, and a server must not change anything because of them.
- **Idempotent** methods leave the server in the same state whether they arrive once or ten times: a second `PUT` of the same file, or a second `DELETE` of `/carts/9`, changes nothing more. When a connection breaks before the answer, a client or a proxy may send an idempotent request again, and must not send a `POST` again on its own: a second order may be a second charge.

## A real server: nginx

The back end answers everything with `200`. A web server that serves files has more to say. nginx is in the lab machine, stopped, with Ubuntu's default site, which serves `/var/www/html`:

```console runnable
$ sudo systemctl start nginx; ls /var/www/html
index.html
index.nginx-debian.html

$ curl -s -i http://localhost/ | head -n 12
HTTP/1.1 200 OK
Server: nginx/1.28.3 (Ubuntu)
Date: Sat, 31 Oct 2026 19:48:14 GMT
Content-Type: text/html
Content-Length: 10672
Last-Modified: Sat, 31 Oct 2026 19:46:53 GMT
Connection: keep-alive
ETag: "6ae645ad-29b0"
Accept-Ranges: bytes

<!DOCTYPE html PUBLIC "-//W3C//DTD XHTML 1.0 Transitional//EN" "http://www.w3.org/TR/xhtml1/DTD/xhtml1-transitional.dtd">
<html xmlns="http://www.w3.org/1999/xhtml">
```

`index.html` is Apache's page: Apache and nginx share the directory, and Apache's package wrote it last. The fields a file server adds:

- **`Content-Type: text/html`**: nginx takes the type from the file's extension, in `/etc/nginx/mime.types`.
- **`Last-Modified`** is the file's modification time.
- **`ETag: "6ae645ad-29b0"`** is an **entity tag**: a name for this version of the file, which changes when the file does. nginx makes it from the modification time and the size, in hex: `0x6ae645ad` is 1793476013 seconds since 1970, which is `Sat, 31 Oct 2026 19:46:53 GMT`, and `0x29b0` is 10672, the `Content-Length`.
- **`Connection: keep-alive`**: nginx keeps the connection open for another request.
- **`Accept-Ranges: bytes`**: nginx sends parts of a file, for a client that asks for one.

curl's **`-w`** prints what it knows about the transfer after it, with `-o /dev/null` to throw the body away:

```console runnable
$ curl -s -o /dev/null -w "%{http_code} %{content_type} %{size_download}\n" http://localhost/
200 text/html 10672
```

### Status codes

What nginx answers to requests it will not or cannot serve:

```console runnable
$ curl -s -i -X POST http://localhost/ | head -n 1; curl -s -i -X DELETE http://localhost/index.html | head -n 1; curl -s -i http://localhost/nothing.html | head -n 1
HTTP/1.1 405 Not Allowed
HTTP/1.1 405 Not Allowed
HTTP/1.1 404 Not Found

$ sudo mkdir /var/www/html/docs; curl -s -i http://localhost/docs/ | head -n 1; curl -s -i http://localhost/docs | head -n 8
HTTP/1.1 403 Forbidden
HTTP/1.1 301 Moved Permanently
Server: nginx/1.28.3 (Ubuntu)
Date: Sat, 31 Oct 2026 19:48:14 GMT
Content-Type: text/html
Content-Length: 178
Location: http://localhost/docs/
Connection: keep-alive

```

- **`405`**: a file server reads files; it does not take a `POST` or a `DELETE` for them. nginx's phrase is `Not Allowed`, where RFC 9110's is `Method Not Allowed`: the phrase is the server's to word.
- **`404 Not Found`**: no such file.
- **`403 Forbidden`**: `/docs/` is a directory with no `index.html` in it, and nginx does not list directories unless it is told to, with `autoindex`, which *nginx sites and locations* turns on.
- **`301 Moved Permanently`**: `/docs` with no slash is a directory, so nginx sends the client to `/docs/`, in **`Location`**. A relative link in a page under `/docs/` works only from the URL with the slash.

Requests that are wrong in themselves, with `nc -N`, which closes its side once its input ends, and nginx closes the connection after an answer to a request it could not read:

```console runnable
$ printf "GET / HTTP/1.1\r\n\r\n" | nc -N localhost 80 | head -n 1; printf "GET / HTTP/1.0\r\n\r\n" | nc -N localhost 80 | head -n 1; printf "GET / HTTP/1.1\r\nHost: localhost\r\n\r\n" | nc -N localhost 80 | head -n 1
HTTP/1.1 400 Bad Request
HTTP/1.1 200 OK
HTTP/1.1 200 OK

$ printf "BREW / HTTP/1.1\r\nHost: localhost\r\n\r\n" | nc -N localhost 80 | head -n 1; printf "GET / HTTP/9.9\r\nHost: localhost\r\n\r\n" | nc -N localhost 80 | head -n 1
HTTP/1.1 405 Not Allowed
HTTP/1.1 505 HTTP Version Not Supported
```

- **An HTTP/1.1 request without `Host` is a `400 Bad Request`**, as RFC 9112 requires. HTTP/1.0 had no `Host`, so the same request as 1.0 is served, from the default site.
- **`BREW`** is no method nginx knows; it treats it as one it does not allow for a file.
- **`505`**: there is no HTTP/9.9.

nginx logs each request in **`/var/log/nginx/access.log`**:

```console runnable
$ sudo tail -n 8 /var/log/nginx/access.log
::1 - - [31/Oct/2026:19:48:14 +0000] "GET /nothing.html HTTP/1.1" 404 162 "-" "curl/8.18.0"
::1 - - [31/Oct/2026:19:48:14 +0000] "GET /docs/ HTTP/1.1" 403 162 "-" "curl/8.18.0"
::1 - - [31/Oct/2026:19:48:14 +0000] "GET /docs HTTP/1.1" 301 178 "-" "curl/8.18.0"
::1 - - [31/Oct/2026:19:48:14 +0000] "GET / HTTP/1.1" 400 166 "-" "-"
::1 - - [31/Oct/2026:19:48:14 +0000] "GET / HTTP/1.0" 200 10672 "-" "-"
::1 - - [31/Oct/2026:19:48:14 +0000] "GET / HTTP/1.1" 200 10672 "-" "-"
::1 - - [31/Oct/2026:19:48:14 +0000] "BREW / HTTP/1.1" 405 166 "-" "-"
::1 - - [31/Oct/2026:19:48:14 +0000] "GET / HTTP/9.9" 505 196 "-" "-"
```

This is the **combined** log format, which Apache's logs use too: the client's address, `::1`, as `localhost` is `::1` first; `-` for the identity, which nobody sends; `-` for the user, who would be in it after a password; the time; the request line; the status; the bytes of the body sent, `162` for nginx's page for 404; the **`Referer`**, the page that linked here; and the **`User-Agent`**, the program that asked. `nc` sends neither, so both are `-`.

Status codes come in five classes, by their first digit. The ones this module meets:

| Code | Phrase | Meaning |
| --- | --- | --- |
| `100` | Continue | send the body: the header is acceptable |
| `200` | OK | here it is |
| `206` | Partial Content | here is the range you asked for |
| `301`, `308` | Moved Permanently, Permanent Redirect | it is at `Location` now; update your links |
| `302`, `307` | Found, Temporary Redirect | it is at `Location` for now |
| `303` | See Other | the answer is at `Location`, by `GET` |
| `304` | Not Modified | your copy is still good |
| `400` | Bad Request | the request is malformed |
| `401` | Unauthorized | log in: send a password, as *Apache access and modules* sets up |
| `403` | Forbidden | the server will not serve this, to anybody or to you |
| `404` | Not Found | no such resource |
| `405` | Method Not Allowed | not with that method |
| `407` | Proxy Authentication Required | log in to the proxy, as *Caching proxies with Squid* sets up |
| `416` | Range Not Satisfiable | the range is outside the file |
| `500` | Internal Server Error | the server failed |
| `501` | Not Implemented | the server does not know the method |
| `502` | Bad Gateway | a proxy got no good answer from the server behind it |
| `503` | Service Unavailable | overloaded, or no server behind the proxy is up |
| `504` | Gateway Timeout | the server behind the proxy did not answer in time |
| `505` | HTTP Version Not Supported | not that version |

**`1xx`** is informational, **`2xx`** success, **`3xx`** redirection, **`4xx`** the client's mistake, and **`5xx`** the server's. A client that gets a code it does not know treats it as the class's `x00`.

## Redirects

curl prints the `301`'s body, nginx's page, and stops. **`-L`** follows `Location`:

```console runnable
$ echo "<h1>Docs</h1>" | sudo tee /var/www/html/docs/index.html >/dev/null; curl -s http://localhost/docs; curl -s -L http://localhost/docs
<html>
<head><title>301 Moved Permanently</title></head>
<body>
<center><h1>301 Moved Permanently</h1></center>
<hr><center>nginx/1.28.3 (Ubuntu)</center>
</body>
</html>
<h1>Docs</h1>

$ curl -s -I -L http://localhost/docs | grep -E "^(HTTP|Location|Content-Length)"
HTTP/1.1 301 Moved Permanently
Content-Length: 178
Location: http://localhost/docs/
HTTP/1.1 200 OK
Content-Length: 14
```

With `-I -L`, curl prints the header of each answer on the way: the `301` with its `Location`, then the `200` from `/docs/`, whose body is the 14 bytes of `<h1>Docs</h1>` and its newline. How many redirects it took, and where curl ended:

```console runnable
$ curl -s -o /dev/null -L -w "%{http_code} after %{num_redirects} redirect(s), at %{url_effective}\n" http://localhost/docs
200 after 1 redirect(s), at http://localhost/docs/

$ curl -s -o /dev/null -w "%{http_code}, would go to %{redirect_url}\n" http://localhost/docs
301, would go to http://localhost/docs/

$ curl -s -L --max-redirs 0 http://localhost/docs; echo "exit $?"
exit 47
```

- **`%{num_redirects}`** counts the redirects curl followed, and **`%{url_effective}`** is the URL of the last request.
- **`%{redirect_url}`**, without `-L`, is where the redirect points: a script can read it without following.
- **`--max-redirs 0`** follows none. curl stops at the first redirect, with exit status **47**, too many redirects, and prints nothing. Its default is 50, and a loop between two URLs ends there.

A redirect after a `POST`:

```console runnable
$ curl -s -o /dev/null -w "%{http_code} %{method} %{url_effective}\n" -L -d x=1 http://localhost/docs; curl -s -o /dev/null -w "%{http_code} %{method}\n" -L --post301 -d x=1 http://localhost/docs; sudo tail -n 4 /var/log/nginx/access.log
200 GET http://localhost/docs/
405 POST
::1 - - [31/Oct/2026:19:58:23 +0000] "POST /docs HTTP/1.1" 301 178 "-" "curl/8.18.0"
::1 - - [31/Oct/2026:19:58:23 +0000] "GET /docs/ HTTP/1.1" 200 14 "-" "curl/8.18.0"
::1 - - [31/Oct/2026:19:58:23 +0000] "POST /docs HTTP/1.1" 301 178 "-" "curl/8.18.0"
::1 - - [31/Oct/2026:19:58:23 +0000] "POST /docs/ HTTP/1.1" 405 166 "-" "curl/8.18.0"
```

After a `301`, `302` or `303`, curl follows a `POST` with a **`GET`**, without the body, as browsers do: the log has `POST /docs`, then `GET /docs/`, which gets the page. **`--post301`** keeps the `POST` after a `301`, and nginx answers it with `405`, as it does any `POST` for a file; `--post302` and `--post303` do the same after those. `307` and `308` are the redirects that keep the method and the body by definition: RFC 9110 added them because clients changed `POST` to `GET` after `301` and `302`, and servers came to count on it.

## Conditional requests

A browser keeps a copy of what it fetched. When it needs the page again, it asks the server to send it only if it changed, with the validators the first answer carried, `ETag` and `Last-Modified`:

```console runnable
$ curl -s -I http://localhost/ | grep -i -E "^(last-modified|etag)"
Last-Modified: Sat, 31 Oct 2026 19:46:53 GMT
ETag: "6ae645ad-29b0"

$ curl -s -o /dev/null --etag-save /tmp/etag.txt http://localhost/; cat /tmp/etag.txt; curl -s -i --etag-compare /tmp/etag.txt http://localhost/ | head -n 6
"6ae645ad-29b0"
HTTP/1.1 304 Not Modified
Server: nginx/1.28.3 (Ubuntu)
Date: Sat, 31 Oct 2026 19:48:14 GMT
Last-Modified: Sat, 31 Oct 2026 19:46:53 GMT
Connection: keep-alive
ETag: "6ae645ad-29b0"

$ curl -s -v --etag-compare /tmp/etag.txt http://localhost/ 2>&1 | grep -E "^> (GET|If-None-Match)|^< HTTP"
> GET / HTTP/1.1
> If-None-Match: "6ae645ad-29b0"
< HTTP/1.1 304 Not Modified
```

- **`--etag-save FILE`** writes the answer's `ETag` to a file.
- **`--etag-compare FILE`** sends it back, as **`If-None-Match: "6ae645ad-29b0"`**: send the page if its tag is none of these.
- The tag is the same, so nginx answers **`304 Not Modified`**, with the header and no body. The client uses its copy. 10,672 bytes did not cross the network.

The other validator is the date, in **`If-Modified-Since`**, which curl sends with **`-z`**:

```console runnable
$ curl -s -i -z "Sat, 01 Jan 2000 00:00:00 GMT" http://localhost/ | head -n 1; curl -s -i -z "Sat, 01 Jan 2050 00:00:00 GMT" http://localhost/ | head -n 1
HTTP/1.1 200 OK
HTTP/1.1 200 OK

$ curl -s -v -z "Sat, 01 Jan 2050 00:00:00 GMT" http://localhost/ 2>&1 | grep -E "^> If-Modified-Since"
> If-Modified-Since: Sat, 01 Jan 2050 00:00:00 GMT
```

The page changed after 2000, so the first is a `200`. The second asks for it only if it changed after 2050, and it did not, but nginx sends it anyway: its **`if_modified_since`** setting is **`exact`** by default, so it answers `304` only to the date it sent as `Last-Modified`, to the second. A copy is valid when its date is the server's own; a later date is a clock that is wrong, or a guess. Given a file in place of a date, `-z` sends the file's modification time:

```console runnable
$ date -u -r /var/www/html/index.html; curl -s -I http://localhost/ | grep Last-Modified
Sat Oct 31 19:46:53 UTC 2026
Last-Modified: Sat, 31 Oct 2026 19:46:53 GMT

$ curl -s -i -z /var/www/html/index.html http://localhost/ | head -n 1; curl -s -v -z /var/www/html/index.html http://localhost/ 2>&1 | grep "^> If-Modified-Since"
HTTP/1.1 304 Not Modified
> If-Modified-Since: Sat, 31 Oct 2026 19:46:53 GMT

$ grep -rn if_modified_since /etc/nginx/; echo "exit $?"
exit 1

$ sudo tail -n 2 /var/log/nginx/access.log
::1 - - [31/Oct/2026:19:51:18 +0000] "GET / HTTP/1.1" 304 0 "-" "curl/8.18.0"
::1 - - [31/Oct/2026:19:51:18 +0000] "GET / HTTP/1.1" 304 0 "-" "curl/8.18.0"
```

`date -r` prints a file's modification time, and `-u` in UTC: it is the `Last-Modified` nginx sends. With it, the answer is `304`. Nothing in `/etc/nginx` sets `if_modified_since`, so `exact` is the default at work. A `304` in the access log has 0 bytes of body. When a request carries both validators, the server goes by `If-None-Match`, as RFC 9110 says: the tag changes with every change, and a date only once a second.

## Ranges

`Accept-Ranges: bytes` says nginx sends part of a file. A file of numbers, four bytes a line, `001` and a newline to `200` and a newline, shows which bytes come back:

```console runnable
$ seq -w 1 200 | sudo tee /var/www/html/numbers.txt >/dev/null; curl -s -i -r 0-11 http://localhost/numbers.txt
HTTP/1.1 206 Partial Content
Server: nginx/1.28.3 (Ubuntu)
Date: Sat, 31 Oct 2026 19:58:24 GMT
Content-Type: text/plain
Content-Length: 12
Last-Modified: Sat, 31 Oct 2026 19:58:24 GMT
Connection: keep-alive
ETag: "6ae64860-320"
Content-Range: bytes 0-11/800

001
002
003
```

**`-r 0-11`** sends **`Range: bytes=0-11`**: bytes 0 to 11, both ends counted, which is 12 bytes. The answer is **`206 Partial Content`**, with **`Content-Range: bytes 0-11/800`**: which bytes these are, out of the file's 800. `0x320` in the `ETag` is 800 too. More ranges:

```console runnable
$ curl -s -i -r 590-599 http://localhost/numbers.txt | grep -E "^(HTTP|Content-Range|Content-Length)"; curl -s -i -r 9000-9100 http://localhost/numbers.txt | head -n 1
HTTP/1.1 206 Partial Content
Content-Length: 10
Content-Range: bytes 590-599/800
HTTP/1.1 416 Requested Range Not Satisfiable

$ curl -s -I http://localhost/numbers.txt | grep -i accept-ranges
Accept-Ranges: bytes
```

A range that starts past the end of the file is a **`416`**. The other forms of a range, and several at once:

```console runnable
$ curl -s -r -12 http://localhost/numbers.txt; curl -s -r 790- http://localhost/numbers.txt
198
199
200
8
199
200

$ curl -s -i -r 0-3,8-11 http://localhost/numbers.txt | head -n 20
HTTP/1.1 206 Partial Content
Server: nginx/1.28.3 (Ubuntu)
Date: Sat, 31 Oct 2026 19:58:24 GMT
Content-Type: multipart/byteranges; boundary=00000000000000000001
Content-Length: 205
Last-Modified: Sat, 31 Oct 2026 19:58:24 GMT
Connection: keep-alive
ETag: "6ae64860-320"


--00000000000000000001
Content-Type: text/plain
Content-Range: bytes 0-3/800

001

--00000000000000000001
Content-Type: text/plain
Content-Range: bytes 8-11/800
```

- **`-r -12`** is the last 12 bytes: `198`, `199` and `200`, each with its newline.
- **`-r 790-`** is from byte 790 to the end: the `8` and newline that end `198`, then `199` and `200`.
- **`-r 0-3,8-11`** asks for two ranges. The answer is one body of type **`multipart/byteranges`**: each part has its own type and `Content-Range`, and the line `--` and the boundary between them.

A download that broke off goes on from where it stopped with a range: `curl -C -` reads the size of the part on disk and asks for the rest. Saving a range to a file:

```console runnable
$ curl -s -r 100-199 -o part.txt http://localhost/numbers.txt; wc -c part.txt; head -c 8 part.txt; echo; tail -c +101 /var/www/html/numbers.txt | head -c 100 | cmp - part.txt && echo same bytes
100 part.txt
026
027

same bytes
```

Bytes 100 to 199 are 100 bytes, from the start of `026`. `tail -c +101` starts at the 101st byte, which is byte 100 counted from 0, and `cmp` finds them the same as what nginx sent.

## How a body ends

A client reads a body until it knows the body is over. `Content-Length` says so in advance; when the server does not know the length before it starts sending, as when it compresses on the fly, it sends the body in **chunks**:

```console runnable
$ curl -s -I http://localhost/ | grep -i -E "^(content-length|transfer-encoding|content-encoding)"; curl -s -I --compressed http://localhost/ | grep -i -E "^(content-length|transfer-encoding|content-encoding|vary)"
Content-Length: 10672
Content-Encoding: gzip

$ curl -s -o /dev/null -w "%{size_download} bytes on the wire\n" --compressed http://localhost/; curl -s -o /dev/null -w "%{size_download} bytes on the wire\n" http://localhost/
3506 bytes on the wire
10672 bytes on the wire
```

**`--compressed`** sends **`Accept-Encoding`**, the encodings curl can undo, and undoes the one the server picks. Ubuntu's `/etc/nginx/nginx.conf` has `gzip on;`, for `text/html` only, as its `gzip_types` line is a comment. So nginx compresses the page, says so in **`Content-Encoding: gzip`**, and drops `Content-Length`: it does not know the size until the compressing is done. The page crosses the network as 3,506 bytes in place of 10,672. **`--raw`** shows the body as it came, chunks and all, without undoing anything:

```console runnable
$ curl -s --raw -H "Accept-Encoding: gzip" http://localhost/ | head -c 12 | od -A d -c
0000000   d   b   2  \r  \n 037 213  \b  \0  \0  \0  \0
0000012

$ curl -s --raw -H "Accept-Encoding: gzip" http://localhost/ | tail -c 7 | od -A d -c
0000000  \r  \n   0  \r  \n  \r  \n
0000007
```

`od -c` prints each byte as a character, or as its octal value when it is not one; `-A d` numbers them in decimal.

- **`db2\r\n`** starts the first chunk: its size, in hex, on a line of its own. `0xdb2` is 3506: the whole compressed page in one chunk.
- **`037 213 \b`** are the first bytes of the chunk: `0x1f 0x8b`, which starts every gzip stream, and 8, its method, deflate.
- **`\r\n 0 \r\n \r\n`** ends it: the CRLF after the chunk's data, then a chunk of size **`0`**, which says the body is over, and the empty line that ends it all.

The answer carries **`Transfer-Encoding: chunked`**, which `HEAD` does not show, as no body follows it. Chunks are how HTTP/1.1 frames the body; gzip is what the body is. A proxy may take the chunks apart and send the same body with a `Content-Length`; it does not undo the gzip, which belongs to the content.

## Header fields a client sends

curl sends three header fields of its own, `Host`, `User-Agent` and `Accept`. Options add the rest:

```console runnable
$ curl -s -A "lab-browser/1.0" -e http://shop.test/cart -b "session=7f3a" -H "Accept-Language: de, en;q=0.5" http://10.0.80.11/page
web1 got GET /page HTTP/1.1 from 10.0.80.1
Host: 10.0.80.11
User-Agent: lab-browser/1.0
Accept: */*
Referer: http://shop.test/cart
Cookie: session=7f3a
Accept-Language: de, en;q=0.5
```

- **`-A`** sets **`User-Agent`**, the program's name and version, which servers log, and some answer differently by.
- **`-e`** sets **`Referer`**, the page the user came from; the field's name is misspelt in the standard, and stays so.
- **`-b`** sends a **`Cookie`**: a value a server set earlier with `Set-Cookie`, which the client sends back with each request to it. A login is often one.
- **`-H`** adds any field. **`Accept-Language: de, en;q=0.5`** asks for German, or English at half the preference: **`q`** is a weight from 0 to 1, and 1 when there is none.
- **`Accept: */*`**, curl's own, takes any type; a browser sends `text/html` first.

`Host` decides which site a server answers for, when one server holds several, as *Apache* and *nginx sites and locations* set up:

```console runnable
$ curl -s -H "Host: shop.test" http://10.0.80.11/ | head -n 2; curl -s --resolve shop.test:80:10.0.80.11 http://shop.test/ | head -n 2
web1 got GET / HTTP/1.1 from 10.0.80.1
Host: shop.test
web1 got GET / HTTP/1.1 from 10.0.80.1
Host: shop.test

$ curl -s -H "User-Agent:" -H "Accept:" http://10.0.80.11/bare
web1 got GET /bare HTTP/1.1 from 10.0.80.1
Host: 10.0.80.11
```

Both reach `10.0.80.11` with `Host: shop.test`. **`-H "Host: shop.test"`** changes the field alone; **`--resolve shop.test:80:10.0.80.11`** gives the name an address for curl, so the URL holds the name, and TLS and cookies see it too, as *Testing services by hand* showed. A field with nothing after its colon, as **`-H "User-Agent:"`**, takes curl's own out of the request.

A large body may be refused once the header is read: too large, or the wrong user. **`Expect: 100-continue`** asks the server to say first:

```console runnable
$ curl -s -i -H "Expect: 100-continue" -d @/etc/services http://10.0.80.13/up | head -n 3
HTTP/1.1 100 Continue

HTTP/1.1 200 OK

$ wc -c /etc/services; curl -s -d @/etc/services http://10.0.80.11/up | tail -n 1; curl -s --data-binary @/etc/services http://10.0.80.11/up | tail -n 1
12990 /etc/services
and a body of 12625 bytes
and a body of 12990 bytes
```

`web3` answers **`100 Continue`**, an informational answer, and curl sends the body, and gets the real answer, `200`, after it. `-d @FILE` reads the body from a file, and takes its newlines out: it is meant for form data. **`--data-binary @FILE`** sends the file as it is, all 12,990 bytes.

## Request targets

Every request so far had a path as its target, which RFC 9112 calls the **origin form**: the client connected to the server it named. There are three more:

```console runnable
$ curl -s -x http://10.0.80.11:80 http://shop.test/cart
web1 got GET http://shop.test/cart HTTP/1.1 from 10.0.80.1
Host: shop.test
User-Agent: curl/8.18.0
Accept: */*
Proxy-Connection: Keep-Alive

$ curl -s -X OPTIONS --request-target "*" http://10.0.80.11/ | head -n 1
web1 got OPTIONS * HTTP/1.1 from 10.0.80.1

$ curl -s -v -p -x http://10.0.80.11:80 http://shop.test/cart 2>&1 | grep -E "^> CONNECT|^< HTTP|CONNECT tunnel"
> CONNECT shop.test:80 HTTP/1.1
< HTTP/1.1 501 Unsupported method ('CONNECT')
* CONNECT tunnel failed, response 501
```

- **`-x http://10.0.80.11:80`** sends the request to a **proxy**, here `web1`, which is no proxy but shows what one gets. The target is the whole URL, **`http://shop.test/cart`**: the **absolute form**. A proxy connects to servers on the client's behalf, so it must be told which server. curl adds **`Proxy-Connection: Keep-Alive`**, an old field some proxies want. RFC 9112 requires every server to accept the absolute form, and to take the host from it over `Host`.
- **`OPTIONS *`** is the **asterisk form**: the server's options as a whole, not a path's. **`--request-target`** sets the target curl sends.
- **`-p`** makes curl ask the proxy for a tunnel with **`CONNECT shop.test:80`**: the **authority form**, a host and a port alone. A proxy that agrees connects to that port and passes bytes both ways without reading them, which is how a browser reaches an `https` site through a proxy. The back end knows no `CONNECT`, and answers **`501`**. *Caching proxies with Squid* opens one.

## On the wire

What `nc` and curl printed is what crossed the network. `tcpdump -A` shows it, on `srv0`:

```console runnable
$ (sudo tcpdump -i srv0 -nn -A -c 2 "tcp port 80 and tcp[tcpflags] & tcp-push != 0" 2>/dev/null & sleep 1; curl -s -o /dev/null "http://10.0.80.12/login?user=alice"; wait)
19:53:52.723530 IP 10.0.80.1.49370 > 10.0.80.12.80: Flags [P.], seq 4270207774:4270207864, ack 739431031, win 502, options [nop,nop,TS val 3792542437 ecr 3191212040], length 90: HTTP: GET /login?user=alice HTTP/1.1
E...G.@.@.?I
.P.
.P....P..3.,..w...........
.....6..GET /login?user=alice HTTP/1.1
Host: 10.0.80.12
User-Agent: curl/8.18.0
Accept: */*


19:53:52.725606 IP 10.0.80.12.80 > 10.0.80.1.49370: Flags [P.], seq 1:133, ack 90, win 509, options [nop,nop,TS val 3191212042 ecr 3792542437], length 132: HTTP: HTTP/1.1 200 OK
E.....@.@...
.P.
.P..P..,..w..3x...........
.6.
....HTTP/1.1 200 OK
Server: web2
Date: Sat, 31 Oct 2026 19:53:52 GMT
Content-Type: text/plain; charset=utf-8
Content-Length: 108
```

The parentheses run it all in a subshell, where `&` starts `tcpdump` without the shell's job messages, and `wait` waits for it to stop after two packets, `-c 2`. The filter takes only TCP segments on port 80 with the **PSH** flag, the ones that carry data, and leaves out the handshake and the bare acknowledgements. **`-A`** prints each packet's bytes as ASCII, with a dot for each byte that is not printable: the dots and letters before `GET` are the IP and TCP headers, read as text. The request is one segment of 90 bytes; the answer's header another, of 132, and its body comes after, in a third. The query, `user=alice`, crossed the network as plain text, as every byte of HTTP does: anyone on the path reads it. *TLS and certificates* is the answer to that.

The lab machine as it was:

```console runnable
$ sudo systemctl stop nginx; sudo rm -r /var/www/html/docs /var/www/html/numbers.txt; rm -f /tmp/etag.txt part.txt
```

```mistakes
- **Ending lines in `\n` alone in a request typed by hand.** HTTP/1.1 lines end in `\r\n`; many servers take `\n`, and some answer `400`. `printf "...\r\n"` or `nc -C` send the carriage returns.
- **Leaving out `Host` in an HTTP/1.1 request.** RFC 9112 makes it a `400 Bad Request`; HTTP/1.0 had no `Host`, so a 1.0 request without it is served by the default site.
- **Expecting the server to see the fragment.** `#reviews` stays in the client. A server that needs the value must get it in the path or the query.
- **Sending a `POST` again after a broken connection.** `POST` is not idempotent: the order may have gone through. `PUT` and `DELETE` may be sent again; a `POST` needs a way for the server to spot the second copy.
- **Reading the reason phrase.** `405 Not Allowed` and `405 Method Not Allowed` are the same answer: clients and scripts go by the number, which `curl -w "%{http_code}"` prints.
- **Expecting `-L` to send the `POST` again after a `301` or `302`.** curl follows them with a `GET` and no body, as browsers do; `307` and `308` keep the method, and `--post301` makes curl keep it.
- **Expecting nginx to answer `304` to any later date in `If-Modified-Since`.** `if_modified_since exact` answers `304` only to the `Last-Modified` it sent; `curl -z FILE` sends a file's time, and `--etag-compare` the tag.
- **Uploading a file with `-d @FILE`.** It takes the newlines out; `--data-binary @FILE` sends the file as it is, and `-T FILE` with `PUT`.
```

```quiz
id: wire-fragment
question: "curl fetches `http://shop.test:8080/red%20shoes?size=42#reviews`. Which part does the server never see?"
options:
  - text: "`#reviews`"
    correct: true
  - "`:8080`"
  - "`%20`"
  - "`?size=42`"
explain: "The fragment names a part of the page for the client to scroll to, and stays in the client. The port goes into `Host`, as `shop.test:8080`, and the path and query are the request target, `/red%20shoes?size=42`, with the space percent-encoded."
```

```quiz
id: wire-host
question: "`printf \"GET / HTTP/1.1\\r\\n\\r\\n\" | nc -N localhost 80` gets `400 Bad Request` from nginx, and the same request as `HTTP/1.0` gets `200`. Why?"
options:
  - text: "HTTP/1.1 requires a `Host` field in every request, and HTTP/1.0 had none"
    correct: true
  - "nginx serves HTTP/1.0 only to `nc`"
  - "The request needs a `User-Agent`"
  - "The line must end in `\\n`, not `\\r\\n`"
explain: "RFC 9112 makes a 1.1 request without `Host` a 400. A 1.0 request without it goes to the default site, which is how the web was served before name-based virtual hosts."
```

```quiz
id: wire-idempotent
question: "A client's connection breaks before the answer comes. Which request may it, or a proxy, send again on its own?"
options:
  - text: "`PUT /notes/host.txt`, with the same body"
    correct: true
  - "`POST /orders`, with the same body"
  - "`PATCH /carts/9`"
  - "None: HTTP has no way to tell"
explain: "`PUT` is idempotent: the file ends the same whether it is put once or twice. `POST` and `PATCH` are not; a second `POST` may place a second order."
```

```quiz
id: wire-304
question: "`curl --etag-compare tag.txt http://localhost/` gets `304 Not Modified`. What did curl send, and what came back?"
options:
  - text: "`If-None-Match` with the saved tag; a header with no body, as the client's copy is still good"
    correct: true
  - "`If-Modified-Since`; the page, as it changed"
  - "`Range`; the part that changed"
  - "`ETag`; the page, compressed"
explain: "The server compares the tag with the file's own, and they match. The `304` carries `ETag` and `Last-Modified` again, and nothing else: the client uses what it saved."
```

```quiz
id: wire-chunk
question: "`curl --raw` shows a body that starts `db2\\r\\n`, then gzip's bytes, and ends `0\\r\\n\\r\\n`. What is `db2`?"
options:
  - text: "The size of the first chunk, in hex: 3506 bytes"
    correct: true
  - "The start of the gzip stream"
  - "A checksum of the body"
  - "The number of chunks to come"
explain: "With `Transfer-Encoding: chunked`, each chunk starts with its size in hex on a line of its own, and a chunk of size `0` ends the body. gzip's own bytes, `0x1f 0x8b`, start inside the chunk."
```

```quiz
id: wire-416
question: "`/numbers.txt` is 800 bytes. Which `curl -r` gets `416 Range Not Satisfiable` from nginx?"
options:
  - text: "`-r 9000-9100`"
    correct: true
  - "`-r 790-`"
  - "`-r -12`"
  - "`-r 0-3,8-11`"
explain: "A range that starts past the end of the file cannot be served. `790-` is bytes 790 to 799, `-12` the last 12 bytes, and two ranges come back as one `multipart/byteranges` body."
```

```quiz
id: wire-post-redirect
question: "`curl -L -d x=1 http://localhost/docs` gets a `301` to `/docs/`. What does curl send next?"
options:
  - text: "`GET /docs/`, without the body"
    correct: true
  - "`POST /docs/`, with the body"
  - "Nothing: curl does not follow a redirect after a `POST`"
  - "`POST /docs`, again"
explain: "After a `301`, `302` or `303`, curl follows a `POST` with a `GET`, as browsers do. `--post301` keeps the `POST`; a `307` or `308` keeps it by definition."
```

```quiz
id: wire-absolute
question: "A server gets `GET http://shop.test/cart HTTP/1.1`, with the whole URL as the target. What sent it?"
options:
  - text: "A client that takes the server for a proxy, as `curl -x` does"
    correct: true
  - "A client that asks for a tunnel"
  - "A browser that follows a redirect"
  - "A client speaking HTTP/1.0"
explain: "This is the absolute form, which clients send to a proxy, so the proxy knows which server to connect to. A tunnel is `CONNECT shop.test:80`, the authority form."
```

```task
id: wire-delete
title: A request by hand
goal: |
  In the lab machine, `web-lab` is running. Send `DELETE /carts/9` to `web2`, at `10.0.80.12`, as an HTTP/1.0 request with no header fields at all, and read the answer. The back end logs every request it gets in its unit's journal.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/web-lab'
hints:
  - 'The request line is the method, the target and the version, with a space between each; an HTTP/1.0 request needs no `Host`.'
  - 'An empty line ends the header, and every line ends in `\r\n`: `printf "DELETE /carts/9 HTTP/1.0\r\n\r\n"`.'
  - 'Pipe it into `nc 10.0.80.12 80`. `sudo journalctl -u backend@web2 -o cat` shows what `web2` got.'
checks:
  - name: web2 got DELETE /carts/9 as HTTP/1.0
    run: |
      lab run 'journalctl -u backend@web2 -o cat' | grep -o '"DELETE /carts/9 HTTP/1.0" 200' | head -n 1
    expect: '"DELETE /carts/9 HTTP/1.0" 200'
solution: |
  lab run 'printf "DELETE /carts/9 HTTP/1.0\r\n\r\n" | nc 10.0.80.12 80'
```

```task
id: wire-not-modified
title: Not modified
goal: |
  In the lab machine, nginx serves its default site. Send it a conditional `GET` for `/` that it answers with `304 Not Modified`, as a browser does when its copy of the page is still good. nginx's access log shows what it answered.
setup: |
  lab stop
  lab run 'systemctl start nginx'
hints:
  - 'The first answer for `/` carries `ETag` and `Last-Modified`: `curl -I http://localhost/` shows them.'
  - '`curl -o /dev/null --etag-save tag.txt http://localhost/` saves the tag; `--etag-compare tag.txt` sends it back as `If-None-Match`.'
  - 'Or `-z /var/www/html/index.html`, which sends the file''s time as `If-Modified-Since`: nginx answers `304` only to its own date, to the second.'
checks:
  - name: nginx answered 304 to a GET for /
    run: |
      lab run 'grep -cE "\"(GET|HEAD) / HTTP/1\.[01]\" 304 " /var/log/nginx/access.log' | sed 's/^[1-9][0-9]*$/a 304 for \//'
    expect: a 304 for /
solution: |
  lab run 'curl -s -o /dev/null -z /var/www/html/index.html http://localhost/'
```

```task
id: wire-range
title: Part of a file
goal: |
  In the lab machine, nginx serves `/numbers.txt`, a file of 2,000 bytes. Fetch bytes 1000 to 1499 of it, counting from 0 and both ends included, with a range request, and save them in the lab machine as `/home/learner/part.txt`.
setup: |
  lab stop
  lab run 'seq -w 1 500 > /var/www/html/numbers.txt; rm -f /home/learner/part.txt; systemctl start nginx'
hints:
  - '`curl -r FIRST-LAST` sends `Range: bytes=FIRST-LAST`, and nginx answers `206 Partial Content`.'
  - '`-o /home/learner/part.txt` saves the body.'
  - 'Bytes 1000 to 1499 are 500 bytes.'
checks:
  - name: part.txt is bytes 1000 to 1499 of numbers.txt
    run: |
      lab run 'tail -c +1001 /var/www/html/numbers.txt | head -c 500 | cmp - /home/learner/part.txt >/dev/null 2>&1 && echo the same bytes || echo different'
    expect: the same bytes
  - name: nginx sent them as a 206 of 500 bytes
    run: |
      lab run 'grep -c "\"GET /numbers.txt HTTP/1.1\" 206 500 " /var/log/nginx/access.log' | sed 's/^[1-9][0-9]*$/a 206/'
    expect: a 206
solution: |
  lab run 'curl -s -r 1000-1499 -o /home/learner/part.txt http://localhost/numbers.txt'
```
