---
id: header-and-body-filters
title: "Header and body filters"
summary: "Filters change a response on its way out, whoever produced it. Remove and add headers and harden every Set-Cookie with js_header_filter, rewrite the body with js_body_filter and r.sendBuffer, see the body arrive in pieces, clear Content-Length when the length changes, stop filtering early with r.done, and learn the limits that make sub_filter or the back end the better place for many rewrites."
minutes: 30
objectives:
  - "Remove, add and rewrite response headers, including every `Set-Cookie`, with `js_header_filter`"
  - "Rewrite a response body with `js_body_filter`, `r.sendBuffer` and the `last` flag"
  - "Clear `Content-Length` when a filter changes the body's length, and say why"
  - "Show that a body filter sees chunks, not the whole body, and what that means for replacements"
  - "Choose `buffer_type`, stop filtering with `r.done`, and know the limits: no waiting, compressed bodies, cost, and `sub_filter`"
sources:
  - title: "nginx: Module ngx_http_js_module (js_header_filter, js_body_filter)"
    url: https://nginx.org/en/docs/http/ngx_http_js_module.html
  - title: "nginx: njs reference (r.sendBuffer, r.done, r.headersOut)"
    url: https://nginx.org/en/docs/njs/reference.html
  - title: "nginx: njs, nginx integration"
    url: https://nginx.org/en/docs/njs/integration.html
  - title: "nginx: Module ngx_http_sub_module"
    url: https://nginx.org/en/docs/http/ngx_http_sub_module.html
resources:
  - title: "njs examples: modify_set_cookie and to_lower_case"
    url: https://github.com/nginx/njs-examples
    kind: reference
    note: "The official examples of a header filter that drops cookies and a body filter that rewrites text."
---

## Filters run on the way out

Every nginx response passes through a chain of **filters** before it reaches the client: the header filters see the status and headers, then the body filters see the body as it is produced. gzip, `sub_filter`, `add_header`, chunked encoding, SSI: all filters ([[compression-and-response-filters]]). njs adds two of its own:

```nginx
js_header_filter module.function;
js_body_filter module.function [buffer_type=string | buffer];
```

Both are allowed in `location`, `if` in a location and `limit_except`. `js_header_filter` arrived in 0.5.1 and `js_body_filter` in 0.5.2. They act on the response, whatever made it: `proxy_pass`, a static file, `js_content`, an error page. And both are synchronous: the docs say each "returns its result immediately" and "supports only synchronous operations", so no `ngx.fetch`, no `r.subrequest`, no timers inside a filter.

## Start from the stock configuration

```sh runnable
grep -q '^load_module modules/ngx_http_js_module.so;$' /etc/nginx/nginx.conf || sudo sed -i '1i load_module modules/ngx_http_js_module.so;' /etc/nginx/nginx.conf
sudo mkdir -p /etc/nginx/njs
sudo tee /etc/nginx/conf.d/00-njs.conf > /dev/null <<'EOF'
js_engine qjs;
js_path /etc/nginx/njs/;
EOF
sudo nginx -t && sudo nginx -s reload
nlab backends 1
```

## A header filter and a body filter

The module has three functions: one header filter and two body filters.

```sh runnable
sudo tee /etc/nginx/njs/filter.js > /dev/null <<'EOF'
function headers(r) {
    delete r.headersOut['X-App'];
    r.headersOut['X-Proxy'] = 'njs';
    const cookies = r.headersOut['Set-Cookie'];
    if (Array.isArray(cookies) && cookies.length > 0) {
        r.headersOut['Set-Cookie'] = cookies.map((c) => `${c}; Secure; HttpOnly`);
    }
    delete r.headersOut['Content-Length'];
}

function rename(r, data, flags) {
    r.sendBuffer(data.replaceAll('"app1"', '"backend-one"'), flags);
}

function mark(r, data, flags) {
    if (data.length > 0) {
        r.sendBuffer(`[${data.length}] ${data}`, flags);
        return;
    }
    r.sendBuffer(data, flags);
}

export default { headers, rename, mark };
EOF
sudo tee /etc/nginx/conf.d/filter.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name www.example.test;

    js_import filter.js;

    location / {
        js_header_filter filter.headers;
        js_body_filter filter.rename;
        proxy_set_header Accept-Encoding "";
        proxy_pass http://127.0.0.1:8081;
    }

    location /marked/ {
        js_body_filter filter.mark;
        proxy_buffering off;
        proxy_pass http://127.0.0.1:8081/;
    }

    location /plain/ {
        proxy_pass http://127.0.0.1:8081/;
    }
}
EOF
sudo nginx -t && sudo nginx -s reload
```

The header filter, `headers(r)`:

- **`delete r.headersOut['X-App']`** removes a header the back end sent. `proxy_hide_header X-App;` does the same in configuration; a filter is for when the rule needs code.
- **`r.headersOut['X-Proxy'] = 'njs'`** adds one. `add_header` would too, but only for the status codes it allows unless `always` is set ([[headers-and-cors]]); a filter sees every response.
- **`r.headersOut['Set-Cookie']`** is always an array when read, one entry per cookie. The filter appends `; Secure; HttpOnly` to each and assigns the array back, which replaces all of them. `proxy_cookie_flags` does this for proxied cookies ([[reverse-proxy-basics]]); a filter can also decide per cookie, or work for cookies that `js_content` or a FastCGI back end set.
- **`delete r.headersOut['Content-Length']`**: the body filter in the same location changes the body's length, and the module's docs say: "If the filter function changes the length of the response body, the 'Content-Length' response header (if present) should be cleared in `js_header_filter` to enforce chunked transfer encoding." Headers leave before the body, so the header filter is the last place that can do it. A wrong `Content-Length` breaks the connection: the client waits for bytes that never come, or reads part of the body as the next response.

The body filter, `rename(r, data, flags)`, gets a piece of the body in `data` (a string, with the default `buffer_type=string`) and `flags`, whose `flags.last` is true for the final piece. **`r.sendBuffer(data, flags)`** (0.5.2) passes data on to the next filter; passing the same `flags` keeps the `last` mark where it belongs. Here every `"app1"` becomes `"backend-one"`. A filter that calls `r.sendBuffer` for nothing drops that piece; one that calls it twice sends two.

**`proxy_set_header Accept-Encoding "";`** asks the back end for an uncompressed body. A filter that edits text cannot edit gzip, and a back end that compresses would send exactly that to a client that accepts gzip. labapp never compresses, but most real back ends do.

`/plain/` is the same back end with no filters, to compare. Its `proxy_pass` ends in `/`, so `/plain/cookie` reaches labapp as `/cookie`.

```console runnable
$ i=0; until curl -sS -m 10 -D - -o /dev/null http://www.example.test/ 2>/dev/null | grep -qi '^x-proxy' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -i 'http://www.example.test/plain/cookie?theme=dark&lang=en'
HTTP/1.1 200 OK
Server: nginx/1.31.8
Date: Tue, 17 Nov 2026 10:00:00 GMT
Content-Type: application/json
Content-Length: 56
Connection: keep-alive
X-App: app1
Set-Cookie: theme=dark; Path=/
Set-Cookie: lang=en; Path=/

{"app": "app1", "set": {"theme": "dark", "lang": "en"}}
$ curl -sS -m 10 -i 'http://www.example.test/cookie?theme=dark&lang=en'
HTTP/1.1 200 OK
Server: nginx/1.31.8
Date: Tue, 17 Nov 2026 10:00:00 GMT
Content-Type: application/json
Transfer-Encoding: chunked
Connection: keep-alive
X-Proxy: njs
Set-Cookie: theme=dark; Path=/; Secure; HttpOnly
Set-Cookie: lang=en; Path=/; Secure; HttpOnly

{"app": "backend-one", "set": {"theme": "dark", "lang": "en"}}
```

The unfiltered answer has labapp's `Content-Length: 56`, `X-App` and two plain cookies. The filtered one has no `X-App`, the new `X-Proxy`, both cookies hardened, a body that names `backend-one`, and `Transfer-Encoding: chunked` in place of a `Content-Length`, which would now be wrong by seven bytes. <!-- capture: plain has Content-Length 56 and X-App; filtered has chunked, X-Proxy, Secure; HttpOnly on both cookies, and backend-one -->

## The body comes in pieces

A body filter does not see "the body". It sees whatever nginx has at the moment: a static file may come in one piece, a proxied response in as many pieces as the back end's writes and nginx's buffers make. `/marked/` shows it. Its filter prefixes each non-empty piece with its length, and `proxy_buffering off` passes each piece on as soon as it arrives. labapp's `/stream?n=3&every=0.5` writes three lines half a second apart:

```console runnable
$ curl -sS -m 10 'http://www.example.test/marked/stream?n=3&every=0.5'
[14] app1 line 1/3
[14] app1 line 2/3
[14] app1 line 3/3
```

Three calls with data, each with one 14-byte line (`app1 line 1/3` and its newline), and then a final call with empty `data` and `flags.last` set, which `mark` passes on unchanged. With `proxy_buffering on` and a fast back end, the same body could arrive in one piece or two; you cannot rely on either. <!-- capture: three marked lines of 14 bytes; the split may differ if nginx joins reads -->

That is the main limit of body filters. `rename` replaces `"app1"` inside each piece. If a piece ended in the middle of `"ap` and the next began with `p1"`, neither call would see the whole string, and the replacement would silently not happen. A correct filter for patterns that can straddle pieces must keep the end of each piece back and prepend it to the next, or collect the whole body first and send it on the last call:

```js
function whole(r, data, flags) {
    r.variables.body_so_far += data;
    if (flags.last) {
        r.sendBuffer(r.variables.body_so_far.replaceAll('a', 'b'), flags);
    }
}
```

This sketch keeps the text in a `js_var` (declared with `js_var $body_so_far "";`), which belongs to the request, rather than in a module variable, which a reused QuickJS context could carry into another request ([the first lesson](njs-and-quickjs)). Collecting a body costs memory for the whole response and delays the first byte until the last one arrives: fine for a small HTML page, wrong for a large download or a stream.

## Other controls

- **`buffer_type=buffer`** gives `data` as a Buffer of bytes instead of a string. Use it for binary bodies, or when you only pass bytes through and want to avoid converting them to a string and back.
- **`r.done()`** (0.5.2) tells nginx not to call the filter again for this response: "next data chunks will be passed to client without calling js_body_filter". For a change at the start of a body, call `r.sendBuffer` with the changed first piece, then `r.done()`, and the rest flows at full speed:

```js
function banner(r, data, flags) {
    r.sendBuffer(`<!-- via njs -->\n${data}`, flags);
    r.done();
}
```

- Filters work on subrequests and error pages too, so a header filter that adds a header to every response really adds it to every response, including nginx's own 404 and 502 pages.

## When not to use a body filter

- **For a plain text replacement**, `sub_filter` from [ngx_http_sub_module](https://nginx.org/en/docs/http/ngx_http_sub_module.html) is C, handles matches across pieces, and is configured, not coded ([[compression-and-response-filters]]): `sub_filter '"app1"' '"backend-one"'; sub_filter_once off; sub_filter_types application/json;`.
- **For compressed responses**, the filter sees compressed bytes unless you ask the back end for identity encoding, or put `gunzip on;` in front ([[compression-and-response-filters]]); nginx's own gzip filter can compress again on the way out.
- **For large or streamed bodies**, every byte is copied through JavaScript. For a response that should go out unchanged, keep the filter out of its location.
- **For changes the back end could make**, make them there. A filter is a patch on someone else's output.

## Common mistakes

```mistakes
- **Changing the body's length without deleting `Content-Length`** in a header filter: clients hang or read garbage.
- **Assuming a body filter sees the whole body**: it sees pieces; matches can straddle them.
- **Calling `ngx.fetch` or `r.subrequest` in a filter**: filters are synchronous.
- **Editing a gzipped body**: send `Accept-Encoding ""` to the back end, or use `gunzip`.
- **Dropping the `flags`** in `r.sendBuffer(data)`: the last piece loses its `last` mark.
- **Assigning `Set-Cookie` a string joined with commas**: browsers need one header per cookie; assign an array.
```

## Practice

```quiz
id: hb-length
question: "A body filter replaces short words with longer ones. What must the configuration also do?"
options:
  - text: "Delete `Content-Length` in a `js_header_filter`, so nginx sends the body chunked"
    correct: true
  - "Set `proxy_buffering off`"
  - "Set `buffer_type=buffer`"
  - "Nothing; nginx recomputes Content-Length after body filters"
explain: "Headers leave before the body, so nginx cannot know the new length."
```

```quiz
id: hb-pieces
question: "A body filter replaces `ERROR` with `error` in each `data` it gets. Which responses can keep an `ERROR`?"
options:
  - text: "Any response where `ERROR` happens to be split between two pieces"
    correct: true
  - "None: nginx always passes the whole body at once"
  - "Only gzipped ones"
  - "Only responses over 1 MB"
explain: "Piece boundaries depend on the back end's writes and nginx's buffers. sub_filter handles matches across pieces."
```

```quiz
id: hb-sync
question: "Can a `js_header_filter` look up a value with `ngx.fetch` before setting a header?"
options:
  - "Yes, with await"
  - text: "No: header and body filters are synchronous"
    correct: true
  - "Only with buffer_type=buffer"
  - "Only in stream"
explain: "Fetch the value earlier, in js_access or js_content, store it in a js_var, and read it in the filter."
```

```quiz
id: hb-cookies
question: "What does `r.headersOut['Set-Cookie']` give a header filter when the back end set two cookies?"
options:
  - text: "An array with two strings"
    correct: true
  - "The two cookies joined with a comma"
  - "Only the last cookie"
  - "Only the first cookie"
explain: "Set-Cookie values are always returned as an array."
```

```quiz
id: hb-done
question: "What does `r.done()` do in a body filter?"
options:
  - "Ends the response at once"
  - text: "Stops calling the filter; the rest of the body passes through unchanged"
    correct: true
  - "Marks the current piece as the last"
  - "Flushes buffered data to the client"
explain: "Useful when only the beginning of a body needs changing."
```

```task
id: hb-shop-task
title: A filtered shop
goal: |
  Make `http://shop.example.test/` proxy to app1 (127.0.0.1:8081) through njs filters from `/etc/nginx/njs/shopfilter.js`, configured in `/etc/nginx/conf.d/shopfilter.conf`: the response must have no `X-App` header, a new header `X-Served-By: shop`, `; SameSite=Lax` added to the end of every `Set-Cookie`, and every `"app1"` in the body replaced with `"shop"`, with a length the client can trust. Reload.
hints:
  - "One `js_header_filter` for the headers and `Content-Length`, one `js_body_filter` for the body."
  - "``cookies.map((c) => `${c}; SameSite=Lax`)`` and assign the array back."
  - "`proxy_set_header Accept-Encoding \"\";` keeps the body uncompressed."
setup: |
  @include shared/njs-base.sh
  nlab backends 2 > /dev/null
  @include shared/reload.sh
checks:
  - name: The body names shop
    run: curl -sS -m 10 http://shop.example.test/ 2>&1 | jq -r .app 2>&1
    expect: "shop"
    within: 30
  - name: X-App is gone
    run: curl -sS -m 10 -o /dev/null -D - http://shop.example.test/ 2>&1 | tr -d '\r' | grep -ci '^x-app:'
    expect: "0"
  - name: X-Served-By says shop
    run: curl -sS -m 10 -o /dev/null -D - http://shop.example.test/ 2>&1 | tr -d '\r' | grep -i '^x-served-by:' | cut -d' ' -f2
    expect: "shop"
  - name: Both cookies end with SameSite=Lax
    run: |
      curl -sS -m 10 -o /dev/null -D - 'http://shop.example.test/cookie?a=1&b=2' 2>&1 | tr -d '\r' | grep -ci '^set-cookie: .*; *samesite=lax$'
    expect: "2"
  - name: The cookie body is complete and rewritten
    run: curl -sS -m 10 'http://shop.example.test/cookie?a=1&b=2' 2>&1 | jq -c . 2>&1
    expect: '{"app":"shop","set":{"a":"1","b":"2"}}'
solution: |
  sudo tee /etc/nginx/njs/shopfilter.js > /dev/null <<'EOF'
  function headers(r) {
      delete r.headersOut['X-App'];
      r.headersOut['X-Served-By'] = 'shop';
      const cookies = r.headersOut['Set-Cookie'];
      if (Array.isArray(cookies) && cookies.length > 0) {
          r.headersOut['Set-Cookie'] = cookies.map((c) => `${c}; SameSite=Lax`);
      }
      delete r.headersOut['Content-Length'];
  }

  function body(r, data, flags) {
      r.sendBuffer(data.replaceAll('"app1"', '"shop"'), flags);
  }

  export default { headers, body };
  EOF
  sudo tee /etc/nginx/conf.d/shopfilter.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;

      js_import shopfilter.js;

      location / {
          js_header_filter shopfilter.headers;
          js_body_filter shopfilter.body;
          proxy_set_header Accept-Encoding "";
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
