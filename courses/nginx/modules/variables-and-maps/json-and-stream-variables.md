---
id: json-and-stream-variables
title: JSON values, and variables in stream
summary: "nginx 1.31.5 added the json module: json_set reads a member or an array element out of a JSON document held in any variable, a header, an argument or, with client_body_early_read, the request body. Read every kind of value it gives, the paths for awkward names, what happens to a document that is missing, invalid or nested too deep, and the trap of the string false. Then the stream module's own map, geo, split_clients and set on a TCP server, and how Apache httpd, HAProxy, Caddy, Traefik and Envoy handle the values this module has been about."
minutes: 40
objectives:
  - Extract members and array elements from JSON in a header, an argument or the request body with `json_set` (1.31.5)
  - Write paths with dots, indexes and bracketed names, and say what is stored for strings, numbers, booleans, null, objects and arrays
  - Say when a JSON variable is not found, and limit nesting with `json_max_depth`
  - Read a JSON request body early with `client_body_early_read` (1.31.5), sized to stay in memory
  - Use `map`, `geo`, `split_clients` and `set` in the stream module, and name its GeoIP and NGINX Plus num_map modules
  - Compare how Apache httpd, HAProxy, Caddy, Traefik and Envoy expose request values, lookup tables, address lists and splits
sources:
  - title: "nginx: Module ngx_http_json_module"
    url: https://nginx.org/en/docs/http/ngx_http_json_module.html
  - title: "nginx: Module ngx_http_core_module (client_body_early_read)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#client_body_early_read
  - title: "nginx: Module ngx_stream_map_module"
    url: https://nginx.org/en/docs/stream/ngx_stream_map_module.html
  - title: "nginx: Module ngx_stream_geo_module"
    url: https://nginx.org/en/docs/stream/ngx_stream_geo_module.html
  - title: "nginx: Module ngx_stream_split_clients_module"
    url: https://nginx.org/en/docs/stream/ngx_stream_split_clients_module.html
  - title: "nginx: Module ngx_stream_set_module"
    url: https://nginx.org/en/docs/stream/ngx_stream_set_module.html
  - title: "nginx: Module ngx_stream_geoip_module"
    url: https://nginx.org/en/docs/stream/ngx_stream_geoip_module.html
  - title: "nginx: Module ngx_stream_num_map_module (NGINX Plus)"
    url: https://nginx.org/en/docs/stream/ngx_stream_num_map_module.html
  - title: "nginx CHANGES (1.31.5: the json module)"
    url: https://nginx.org/en/CHANGES
  - title: "Apache httpd: Using RewriteMap"
    url: https://httpd.apache.org/docs/2.4/rewrite/rewritemap.html
  - title: "Apache httpd: Expressions in Apache HTTP Server"
    url: https://httpd.apache.org/docs/2.4/expr.html
  - title: "Apache httpd: mod_macro"
    url: https://httpd.apache.org/docs/2.4/mod/mod_macro.html
  - title: "Apache httpd: mod_usertrack"
    url: https://httpd.apache.org/docs/2.4/mod/mod_usertrack.html
  - title: "HAProxy 3.2 configuration manual (2.8 Variables)"
    url: https://docs.haproxy.org/3.2/configuration.html
  - title: "HAProxy: Introduction to HAProxy Maps"
    url: https://www.haproxy.com/blog/introduction-to-haproxy-maps
  - title: "Caddy: Conventions (placeholders)"
    url: https://caddyserver.com/docs/conventions
  - title: "Caddy: Caddyfile concepts (placeholder shorthands)"
    url: https://caddyserver.com/docs/caddyfile/concepts
  - title: "Caddy: map directive"
    url: https://caddyserver.com/docs/caddyfile/directives/map
  - title: "Caddy: vars directive"
    url: https://caddyserver.com/docs/caddyfile/directives/vars
  - title: "Caddy: request matchers"
    url: https://caddyserver.com/docs/caddyfile/matchers
  - title: "Caddy: reverse_proxy (load balancing policies)"
    url: https://caddyserver.com/docs/caddyfile/directives/reverse_proxy
  - title: "Traefik: HTTP routing rules and priority"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/routing/rules-and-priority/
  - title: "Traefik: HTTP middleware overview"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/overview/
  - title: "Envoy docs source: the substitution formatter"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/main/docs/root/configuration/advanced/substitution_formatter.rst
  - title: "Envoy docs source: the Lua filter"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/main/docs/root/configuration/http/http_filters/lua_filter.rst
  - title: "Envoy docs source: the header-to-metadata filter"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/main/docs/root/configuration/http/http_filters/header_to_metadata_filter.rst
  - title: "Envoy docs source: the Wasm filter"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/main/docs/root/configuration/http/http_filters/wasm_filter.rst
  - title: "Envoy docs source: the geoip filter"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/main/docs/root/configuration/http/http_filters/geoip_filter.rst
  - title: "Cloudflare: IP geolocation"
    url: https://developers.cloudflare.com/network/ip-geolocation/
  - title: "Amazon CloudFront: Add CloudFront request headers"
    url: https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/adding-cloudfront-headers.html
resources:
  - title: "RFC 8259: The JSON Data Interchange Format"
    url: https://www.rfc-editor.org/rfc/rfc8259
    kind: spec
    note: "What a valid, complete JSON document is, which is what json_set needs."
---

## The json module

[`ngx_http_json_module`](https://nginx.org/en/docs/http/ngx_http_json_module.html) (1.31.5) "extracts values from a JSON document stored in a variable and makes them available as variables. A document is parsed only once per request, no matter how many variables are extracted from it. Parsing is performed on the first access to any of these variables." It is new in mainline, not in the 1.30 stable branch, and "not built by default, it should be enabled with the `--with-http_json_module` configuration parameter". nginx.org's packages are built with it:

```console runnable
$ nginx -V 2>&1 | tr ' ' '\n' | grep json
--with-http_json_module
```
<!-- capture: the configure argument is present in the lab's build -->

Two directives, both in the `http` context only:

| Directive | Default | What it does |
| --- | --- | --- |
| [`json_set`](https://nginx.org/en/docs/http/ngx_http_json_module.html#json_set) `$variable $source path;` | none | "Sets the variable to the value extracted from the JSON document held in the source variable at the given path" |
| [`json_max_depth`](https://nginx.org/en/docs/http/ngx_http_json_module.html#json_max_depth) `number;` | `json_max_depth 32;` | "Sets the maximum nesting depth of JSON documents. A document nested deeper is considered invalid." From 1 to 256 |

The path: "object members are separated by a dot, and array elements are addressed by a zero-based index in square brackets", as in `user.name` or `items[0].sku`. "A member name that is empty or contains ".", "[", or "]" is written as a JSON string in square brackets", such as `'["a.b"]'`, quoted in the configuration because of its double quotes.

## A JSON header

Any variable can be the source. A gateway in front of nginx might pass the signed-in user as a JSON header:

```console runnable
$ sudo tee /etc/nginx/conf.d/json.conf > /dev/null <<'EOF'
> json_set $user_name    $http_x_user  name;
> json_set $user_id      $http_x_user  id;
> json_set $user_role    $http_x_user  roles[0];
> json_set $user_org     $http_x_user  org;
> json_set $user_city    $http_x_user  org.address.city;
> json_set $user_dotted  $http_x_user  '["a.b"]';
> json_set $user_boss    $http_x_user  manager;
> json_set $user_motto   $http_x_user  motto;
> json_set $user_email   $http_x_user  email;
> json_set $deep         $http_x_deep  a.b;
>
> server {
>     listen 80;
>     server_name api.example.test;
>     default_type text/plain;
>
>     location / {
>         return 200 "name=$user_name id=$user_id role=$user_role\norg=$user_org city=$user_city\ndotted=$user_dotted manager=$user_boss email=[$user_email]\nmotto=$user_motto\n";
>     }
>     location /deep {
>         return 200 "deep=[$deep]\n";
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://api.example.test/ 2>/dev/null | grep -q '^name=' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -H 'X-User: {"name":"Ana","id":42,"roles":["admin","dev"],"org":{"id":7,"address":{"city":"Lyon"}},"a.b":"dotted","manager":null,"motto":"say \"hi\""}' http://api.example.test/
name=Ana id=42 role=admin
org={"id":7,"address":{"city":"Lyon"}} city=Lyon
dotted=dotted manager=null email=[]
motto=say "hi"
```
<!-- capture: each kind of value; the object stored as its text; the escaped quotes decoded; the missing email empty -->

What each kind of value becomes:

- **Strings**: "the value of a JSON string is stored unescaped": `Ana`, and `say "hi"` from `"say \"hi\""`.
- **Numbers, booleans and null**: "stored as they appear in the document": `42`, and the four letters `null`.
- **Objects and arrays**: "its whole text is stored, including the enclosing braces or brackets": `org` is `{"id":7,"address":{"city":"Lyon"}}`, which you could hand to another `json_set` as a source.
- **`roles[0]`** is the first element, **`org.address.city`** walks two objects down, and **`'["a.b"]'`** reaches the member whose name has a dot.
- **`email`** is not in the document: "If the addressed member or element is absent, the variable is not found", which in a string is empty.

The whole document has to be good: "If the source variable is empty or not found, or if its value is not a valid, complete JSON document, then all variables extracted from this source are not found."

```console runnable
$ curl -sS -m 10 -H 'X-User: {"name":"Ana","id":42' http://api.example.test/; curl -sS -m 10 http://api.example.test/
name= id= role=
org= city=
dotted= manager= email=[]
motto=
name= id= role=
org= city=
dotted= manager= email=[]
motto=
```
<!-- capture: a truncated document and a missing header both leave every value empty -->

### json_max_depth

Nesting is limited, 32 levels by default. The limit is one setting for the whole `http` block, and a document that passes it is "considered invalid", every value with it:

```console runnable
$ curl -sS -m 10 -H 'X-Deep: {"a":{"b":{"c":1}}}' http://api.example.test/deep; sudo sed -i '1i json_max_depth 2;' /etc/nginx/conf.d/json.conf; sudo nginx -t && sudo nginx -s reload
deep=[{"c":1}]
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -H 'X-Deep: {"a":{"b":{"c":1}}}' http://api.example.test/deep 2>/dev/null | grep -q 'deep=\[\]' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -H 'X-Deep: {"a":{"b":{"c":1}}}' http://api.example.test/deep; curl -sS -m 10 -H 'X-Deep: {"a":{"b":5}}' http://api.example.test/deep
deep=[]
deep=[5]
```
<!-- capture: with a limit of 2, the three-level document gives nothing and the two-level one still works -->

`a.b` is only two levels down, but the document holds a third, `{"c":1}`, so the whole of it is refused. The user header above, three objects deep at `org.address`, would now fail too. Keep the default unless you know the shape of every document the server reads; the limit is there to bound the work a hostile document can cause.

```console runnable
$ sudo sed -i '1{/^json_max_depth 2;$/d}' /etc/nginx/conf.d/json.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```

## JSON in an argument

The docs' own example reads `$arg_data`. Remember from the first lesson that `$arg_` values are not decoded:

```console runnable
$ sudo tee -a /etc/nginx/conf.d/json.conf > /dev/null <<'EOF'
>
> json_set $q_term   $arg_data  q;
> json_set $q_limit  $arg_data  limit;
>
> server {
>     listen 80;
>     server_name static.example.test;
>     default_type text/plain;
>
>     location /search {
>         return 200 "q=[$q_term] limit=[$q_limit] raw=$arg_data\n";
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://static.example.test/search 2>/dev/null | grep -q '^q=' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -g 'http://static.example.test/search?data={"q":"nginx","limit":3}'; curl -sS -m 10 -G --data-urlencode 'data={"q":"nginx","limit":3}' http://static.example.test/search
q=[nginx] limit=[3] raw={"q":"nginx","limit":3}
q=[] limit=[] raw=%7B%22q%22%3A%22nginx%22%2C%22limit%22%3A3%7D
```
<!-- capture: the raw query parses; the percent-encoded one, as a browser or a form would send it, does not -->

- **`curl -g`** turns off curl's own `{}` and `[]` globbing and sends the JSON in the URL as it is. nginx accepts it, and `json_set` parses it.
- **`-G --data-urlencode`** does what a browser or an HTTP library does: it percent-encodes the value, `%7B%22q%22...`. `$arg_data` holds that encoded text, which is not JSON, so nothing is found. nginx has no directive to decode an argument; a JSON query string only works when clients send it raw, which few do.

A header or the request body is the better carrier.

## JSON in the request body

`$request_body` is normally filled only for the proxy, FastCGI, uwsgi and SCGI modules, and only when the body was read into memory. [`client_body_early_read`](https://nginx.org/en/docs/http/ngx_http_core_module.html#client_body_early_read) (1.31.5), in `http` or `server`, "enables reading of the client request body immediately after the request headers are received, using the request body read settings from the server block. If at least one value of the string parameters is not empty and is not equal to "0", then nginx reads the request body early." Its page uses a map on the content type, and so does this server:

```console runnable
$ sudo tee /etc/nginx/conf.d/body.conf > /dev/null <<'EOF'
> map $http_content_type $is_json {
>     application/json  1;
> }
>
> json_set $order_id     $request_body  id;
> json_set $order_items  $request_body  items;
> json_set $order_sku    $request_body  items[0].sku;
> json_set $order_rush   $request_body  rush;
>
> server {
>     listen 80;
>     server_name shop.example.test;
>     default_type text/plain;
>
>     client_body_early_read   $is_json;
>     client_max_body_size     16k;
>     client_body_buffer_size  16k;
>
>     location /orders {
>         return 200 "id=$order_id first_sku=$order_sku rush=$order_rush\nitems=$order_items\n";
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ body='{"id":"o-17","rush":false,"items":[{"sku":"A1","qty":2},{"sku":"B4","qty":1}]}'; i=0; until curl -sS -m 10 -H 'Content-Type: application/json' -d "$body" http://shop.example.test/orders 2>/dev/null | grep -q '^id=o-17' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -H 'Content-Type: application/json' -d "$body" http://shop.example.test/orders; curl -sS -m 10 -d "$body" http://shop.example.test/orders
id=o-17 first_sku=A1 rush=false
items=[{"sku":"A1","qty":2},{"sku":"B4","qty":1}]
id= first_sku= rush=
items=
```
<!-- capture: the JSON post is read early and parsed; the same body sent as a form is not read, so nothing is found -->

- **`map $http_content_type $is_json`** is `1` for `application/json` and empty otherwise (no `default`), so only JSON bodies are read early. The second curl, without `-H`, sends `application/x-www-form-urlencoded`; its body is not read before the `return`, and `$request_body` is empty.
- **`client_body_buffer_size 16k`**, equal to **`client_max_body_size 16k`**, keeps every accepted body in memory: a body larger than the buffer would go to a temporary file, where `$request_body` cannot see it, and one larger than the maximum is refused with 413 ([[connections-and-limits]]).
- The page warns that early reading "is incompatible with modules that use unbuffered request body processing, such as the ngx_http_grpc_module module", and with ones "which write the request body to a file, such as ngx_http_dav_module module". [[buffering-timeouts-and-errors]] covers request bodies in depth.

### The string false

`rush=false` is five letters, not a false value. A predicate location, an `if` and NGINX Plus's `auth_require` all treat a value that is not empty and not `0` as true, so `location $order_rush` would match a rush of `false`. Turn JSON booleans into nginx's convention with a map:

```nginx
map $order_rush $is_rush {
    true     1;
    default  0;
}
```

NGINX Plus's `ngx_http_auth_jwt_module` validates JSON Web Tokens and exposes their claims as `$jwt_claim_NAME`. `json_set` cannot stand in for it: a token is base64url-encoded and signed, and json_set neither decodes nor verifies. In open-source nginx, njs does that ([[njs-scripting]]).

```console runnable
$ sudo rm /etc/nginx/conf.d/json.conf /etc/nginx/conf.d/body.conf; sudo nginx -s reload
```

## Variables in the stream module

The stream module, nginx's TCP and UDP proxy ([[stream-tcp-and-udp]]), has its own copies of most of this module's directives, working per session instead of per request:

| Module | Since | Directive and context | Differences from HTTP |
| --- | --- | --- | --- |
| [`ngx_stream_map_module`](https://nginx.org/en/docs/stream/ngx_stream_map_module.html) | 1.11.2 | `map string $variable { ... }` in `stream`, with `map_hash_bucket_size` and `map_hash_max_size` | The same parameters, `volatile` since 1.11.7 |
| [`ngx_stream_geo_module`](https://nginx.org/en/docs/stream/ngx_stream_geo_module.html) | 1.11.3 | `geo [$address] $variable { ... }` in `stream` | No `proxy` or `proxy_recursive`; `volatile` since 1.29.3 |
| [`ngx_stream_split_clients_module`](https://nginx.org/en/docs/stream/ngx_stream_split_clients_module.html) | 1.11.3 | `split_clients string $variable { ... }` in `stream` | None |
| [`ngx_stream_set_module`](https://nginx.org/en/docs/stream/ngx_stream_set_module.html) | 1.19.3 | `set $variable value;` in `server` | Only in `server` |
| [`ngx_stream_geoip_module`](https://nginx.org/en/docs/stream/ngx_stream_geoip_module.html) | 1.11.3 | `geoip_country`, `geoip_city`, `geoip_org` in `stream` | No proxy directives; MMDB since 1.31.7 |
| [`ngx_stream_num_map_module`](https://nginx.org/en/docs/stream/ngx_stream_num_map_module.html) | 1.29.3 | `num_map [$number] $variable { ... }` in `stream` | NGINX Plus only |

The variables they read are the stream ones: `$remote_addr`, `$server_addr`, `$server_port`, `$protocol`, and the TLS preread ones such as `$ssl_preread_server_name`. The stock `nginx.conf` has no `stream` block, and `stream` belongs in the main context, so this lesson keeps it in a file of its own, included at the end of `nginx.conf`:

```console runnable
$ grep -q '^include /etc/nginx/stream.conf;$' /etc/nginx/nginx.conf || echo 'include /etc/nginx/stream.conf;' | sudo tee -a /etc/nginx/nginx.conf > /dev/null; tail -n 2 /etc/nginx/nginx.conf
}
include /etc/nginx/stream.conf;

$ sudo tee /etc/nginx/stream.conf > /dev/null <<'EOF'
> stream {
>     map $server_port $service {
>         9301     red;
>         9302     blue;
>         default  unknown;
>     }
>     geo $server_addr $where {
>         default    one;
>         127.0.0.2  two;
>     }
>     split_clients "$remote_addr:$remote_port" $bucket {
>         50%  left;
>         *    right;
>     }
>
>     server {
>         listen 127.0.0.1:9301;
>         listen 127.0.0.1:9302;
>         listen 127.0.0.2:9301;
>         set    $greeting "hello from $service";
>         return "$greeting at $where, bucket $bucket\n";
>     }
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until timeout 5 bash -c 'cat < /dev/tcp/127.0.0.1/9301' 2>/dev/null | grep -q hello || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for t in 127.0.0.1/9301 127.0.0.1/9302 127.0.0.2/9301; do timeout 5 bash -c "cat < /dev/tcp/$t"; done; for i in $(seq 20); do timeout 5 bash -c 'cat < /dev/tcp/127.0.0.1/9301'; done | sort | uniq -c
hello from red at one, bucket left
hello from blue at one, bucket right
hello from red at two, bucket left
     11 hello from red at one, bucket left
      9 hello from red at one, bucket right
```
<!-- capture: the service and place follow the port and address; the bucket follows each connection's source port, so it varies -->

- **The include** adds one line after the `http` block's closing brace, which is the main context; `grep -q ... ||` adds it only once.
- **`cat < /dev/tcp/127.0.0.1/9301`** is bash's own TCP client: the redirection opens a connection, and `cat` prints what comes back until the server closes it. **`return`** in a stream server sends its text and closes. `timeout 5` bounds each one.
- **`map $server_port $service`** names the service by the port the client connected to, and **`geo $server_addr $where`** places it by the local address, a geo of a variable as in HTTP.
- **`split_clients "$remote_addr:$remote_port"`** hashes each connection's own address and source port, which the kernel picks fresh for every connection, so the twenty connections split close to half and half.
- **`set $greeting ...`** builds a value per session from another variable, in the `server` context, the only one stream's `set` allows.

```console runnable
$ sudo sed -i '\#^include /etc/nginx/stream.conf;$#d' /etc/nginx/nginx.conf; sudo rm /etc/nginx/stream.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```

```mistakes
- **Sending JSON percent-encoded in a query string to `json_set`.** `$arg_` is not decoded; use a header or the body.
- **Reading `$request_body` without `client_body_early_read` outside a proxied location.** It is empty until the body is read.
- **A body bigger than `client_body_buffer_size`.** It goes to a temporary file, and `$request_body` is empty.
- **Treating `false` as false.** It is a non-empty string; map `true` to `1` and the rest to `0`.
- **Lowering `json_max_depth` for one header.** The limit is for the whole `http` block, and a deeper document loses every value.
- **Putting `stream` in `conf.d`.** Those files are included inside `http`; `stream` belongs in the main context.
```

## Practice

```quiz
id: js-values
question: "`json_set $v $http_x_doc tags;` and the header is `{\"tags\":[\"a\",\"b\"]}`. What is `$v`?"
options:
  - "`a`"
  - "`a,b`"
  - text: "`[\"a\",\"b\"]`"
    correct: true
  - "Empty: arrays cannot be extracted"
explain: "An object or array is stored as its whole text, brackets included."
```

```quiz
id: js-invalid
question: "The source document is `{\"id\":1,\"name\":` (cut off). What does `json_set $id $src id;` give?"
options:
  - "`1`"
  - text: "Not found, like every variable extracted from that source"
    correct: true
  - "The text `1,\"name\":`"
  - "nginx answers 400"
explain: "The source must be a valid, complete JSON document."
```

```quiz
id: js-early
question: "Why does the body example set `client_body_buffer_size` equal to `client_max_body_size`?"
options:
  - "To make the body read faster"
  - text: "So every accepted body stays in memory, where `$request_body` can see it"
    correct: true
  - "client_body_early_read requires equal values"
  - "To turn off temporary files for proxying"
explain: "A body larger than the buffer is written to a temporary file."
```

```quiz
id: js-stream-set
question: "In which context does the stream module's `set` work?"
options:
  - "`stream`"
  - text: "`server`"
    correct: true
  - "`stream` and `server`"
  - "`upstream`"
explain: "ngx_stream_set_module (1.19.3) allows set in stream servers only."
```

```task
id: js-order
title: Fields from an order
goal: |
  Write `/etc/nginx/conf.d/order.conf` for `admin.example.test` so that a POST to `/orders` with a JSON body such as `{"order":{"id":"A-9","priority":"high"},"lines":[{"sku":"X1"},{"sku":"Y2"}]}` answers `order=A-9 priority=high first=X1`, taking the values from the body with `json_set`. Read bodies early only for `Content-Type: application/json`, keep up to 8k in memory, and reload. A form post of the same body answers `order= priority= first=`.
setup: |
  sudo rm -f /etc/nginx/conf.d/json.conf /etc/nginx/conf.d/body.conf
hints:
  - "`json_set $o_id $request_body order.id;` and `json_set $o_first $request_body lines[0].sku;`, at the top of the file, in `http`."
  - "`client_body_early_read $is_json;` with a map of `$http_content_type`, and `client_body_buffer_size 8k; client_max_body_size 8k;` in the server."
checks:
  - name: A JSON order is parsed
    run: |
      curl -sS -m 10 -H 'Content-Type: application/json' -d '{"order":{"id":"A-9","priority":"high"},"lines":[{"sku":"X1"},{"sku":"Y2"}]}' http://admin.example.test/orders 2>&1 | head -c 200
    expect: order=A-9 priority=high first=X1
    within: 30
  - name: Another order, other values
    run: |
      curl -sS -m 10 -H 'Content-Type: application/json' -d '{"lines":[{"sku":"Q7"}],"order":{"priority":"low","id":"B-1"}}' http://admin.example.test/orders 2>&1 | head -c 200
    expect: order=B-1 priority=low first=Q7
  - name: A form post is not read
    run: |
      curl -sS -m 10 -d '{"order":{"id":"A-9","priority":"high"},"lines":[{"sku":"X1"}]}' http://admin.example.test/orders 2>&1 | head -c 200
    expect: order= priority= first=
solution: |
  sudo tee /etc/nginx/conf.d/order.conf > /dev/null <<'EOF'
  map $http_content_type $is_json {
      application/json  1;
  }

  json_set $o_id        $request_body  order.id;
  json_set $o_priority  $request_body  order.priority;
  json_set $o_first     $request_body  lines[0].sku;

  server {
      listen 80;
      server_name admin.example.test;
      default_type text/plain;

      client_body_early_read   $is_json;
      client_max_body_size     8k;
      client_body_buffer_size  8k;

      location /orders {
          return 200 "order=$o_id priority=$o_priority first=$o_first\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: js-stream
title: Services by port in stream
goal: |
  `/etc/nginx/nginx.conf` includes `/etc/nginx/stream.conf` (the setup makes sure of it). Write that file with a `stream` block whose one server listens on 127.0.0.1:9311 and 127.0.0.1:9312 and answers each connection with `service alpha` on 9311 and `service beta` on 9312, followed by a newline, then closes. Name the service with a `map` of `$server_port`, build the text with `set`, and send it with `return`. Reload.
setup: |
  grep -q '^include /etc/nginx/stream.conf;$' /etc/nginx/nginx.conf || echo 'include /etc/nginx/stream.conf;' | sudo tee -a /etc/nginx/nginx.conf > /dev/null
  [ -f /etc/nginx/stream.conf ] || printf 'stream {\n}\n' | sudo tee /etc/nginx/stream.conf > /dev/null
hints:
  - "`map $server_port $svc { 9311 alpha; 9312 beta; }` inside `stream { }`."
  - "In the server: `set $msg \"service $svc\";` and `return \"$msg\\n\";`. Test with `timeout 5 bash -c 'cat < /dev/tcp/127.0.0.1/9311'`."
checks:
  - name: 9311 answers service alpha
    run: timeout 5 bash -c 'cat < /dev/tcp/127.0.0.1/9311' 2>&1 | head -c 100
    expect: service alpha
    within: 30
  - name: 9312 answers service beta
    run: timeout 5 bash -c 'cat < /dev/tcp/127.0.0.1/9312' 2>&1 | head -c 100
    expect: service beta
  - name: The stream block maps $server_port and uses set
    run: |
      sudo nginx -T 2>/dev/null | grep -c -E '^\s*(map\s+[$]server_port|set\s+[$])' || true
    match: '([2-9]|[1-9][0-9]+)'
solution: |
  sudo tee /etc/nginx/stream.conf > /dev/null <<'EOF'
  stream {
      map $server_port $svc {
          9311  alpha;
          9312  beta;
      }

      server {
          listen 127.0.0.1:9311;
          listen 127.0.0.1:9312;
          set    $msg "service $svc";
          return "$msg\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

## How others do it

Every proxy needs the values of a request and a way to look things up; they differ in whether those are a configuration language of their own, a table you can change while running, or code.

| | Values of a request | Lookup tables | By client address | Percentage split |
| --- | --- | --- | --- | --- |
| **nginx** | Variables: `$http_NAME`, `$arg_NAME`, `$cookie_NAME`, `$uri` | `map` and `include` files, changed by a reload | `geo`; GeoIP module with MMDB | `split_clients` (a stable hash) |
| **Apache httpd** | `%{HTTP_HOST}`, `%{QUERY_STRING}`, `req('X-User')` in `ap_expr` | `RewriteMap` (`txt`, `rnd`, `dbm`, `int`, `prg`, `dbd`), a `txt` file re-read when it changes | `<If "-R '192.0.2.0/24'">`, `-ipmatch`; GeoIP from a third-party module | `rnd:` map, random per lookup |
| **HAProxy** | Sample fetches: `req.hdr()`, `url_param()`, `req.cook()`, `src`; variables `set-var(txn.name)` | Map files with the `map()`, `map_ip`, `map_reg` converters, changed live over the Runtime API | ACLs on `src`, `map_ip` | `rand()` in a condition, or server weights |
| **Caddy** | Placeholders: `{header.*}`, `{query.*}`, `{cookie.*}`, `{client_ip}`; `vars` | The `map` directive, lazily evaluated | `remote_ip` and `client_ip` matchers | `lb_policy weighted_round_robin` |
| **Traefik** | None: rules match `Header`, `Query`, `Host`, `ClientIP` | None | `ClientIP` rules, the `IPAllowList` middleware | Weighted services |
| **Envoy** | Substitution formatter operators: `%REQ(X?Y):Z%`, `%DOWNSTREAM_REMOTE_ADDRESS%`, `%DYNAMIC_METADATA(...)%` | None built in: Lua or Wasm filters, metadata | The geoip filter (MaxMind) | Weighted clusters |

**Apache httpd.** Request values appear as `%{NAME}` in the [expression parser](https://httpd.apache.org/docs/2.4/expr.html), "intended to replace most other expression variants in HTTPD", used by `<If>`, `<ElseIf>`, `<Else>`, `SetEnvIfExpr`, `Header ... expr=`, `Require expr` and `RewriteCond`; `-R '192.0.2.0/24'` is, in the page's words, "Same as `%{REMOTE_ADDR} -ipmatch ...`, but more efficient". Tables are [`RewriteMap`](https://httpd.apache.org/docs/2.4/rewrite/rewritemap.html)s, looked up as `${MapName:LookupKey|DefaultValue}`: `txt` files, `dbm` for large ones, `int` functions such as `tolower`, `prg` external programs, `dbd` SQL queries, and `rnd`, which picks one of several values "at random". A `txt` or `dbm` map is cached "until the mtime (modified time) of the mapfile changes", so editing it needs no restart; nginx needs a reload. The map must be declared at server or virtual-host level, not in `.htaccess`. Two things nginx lacks: [mod_macro](https://httpd.apache.org/docs/2.4/mod/mod_macro.html) expands configuration macros "when the server starts up", the job the nginx FAQ gives to templates, and [mod_usertrack](https://httpd.apache.org/docs/2.4/mod/mod_usertrack.html) is Apache's own visitor cookie, the counterpart of `userid`.

**HAProxy.** Every value is a sample fetch, piped through converters: `req.hdr(host),lower,map(/etc/haproxy/hosts.map,be_static)` looks a host up in a [map file](https://www.haproxy.com/blog/introduction-to-haproxy-maps), with `map_beg`, `map_end`, `map_sub`, `map_reg` and `map_ip` for other kinds of keys. Its variables have scopes, per the [manual's section 2.8](https://docs.haproxy.org/3.2/configuration.html): `proc` for the process, `sess` for the session, `txn` for the transaction, `req` and `res` for each direction, `check` for health checks. Where it is ahead of nginx: `add map`, `set map` and `del map` on the Runtime API change a map in memory with no reload (only in that process, and not written back to the file), and a `json_query` converter reads JSON. nginx's open-source answer to live tables is a reload; NGINX Plus has its key-value store and API.

**Caddy.** [Placeholders](https://caddyserver.com/docs/conventions) "are a similar idea to variables in other software", written `{http.request.uri}` or, in a Caddyfile, [shorthands](https://caddyserver.com/docs/caddyfile/concepts) such as `{host}`, `{query.*}`, `{header.*}` and `{cookie.*}`. The [`map`](https://caddyserver.com/docs/caddyfile/directives/map) directive is nginx's map almost line for line, with `~` regular expressions, `${1}` captures, a `default`, several outputs at once, and the same laziness: "Mapped placeholders are not evaluated until they are used". [`vars`](https://caddyserver.com/docs/caddyfile/directives/vars) sets values, and [matchers](https://caddyserver.com/docs/caddyfile/matchers) test `remote_ip`, `client_ip` ("accepts exact IPs or CIDR ranges") or any CEL expression. There is no geo database, no hash split and no visitor cookie in the standard build; [`reverse_proxy`](https://caddyserver.com/docs/caddyfile/directives/reverse_proxy)'s `weighted_round_robin` splits traffic, by request rather than by client.

**Traefik.** No variables and no maps: a router's [rule](https://doc.traefik.io/traefik/reference/routing-configuration/http/routing/rules-and-priority/) matches `Host`, `Path`, `Header`, `Query` or `ClientIP` ("IPv4, IPv6 and CIDR formats"), and [middlewares](https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/overview/) such as `Headers`, `IPAllowList` and `RedirectRegex` change the request. A table of redirects is one router per entry, or a plugin; a split is a weighted service. The values themselves live in the provider, usually Docker labels or Kubernetes objects.

**Envoy.** Request values are the [substitution formatter](https://raw.githubusercontent.com/envoyproxy/envoy/main/docs/root/configuration/advanced/substitution_formatter.rst)'s command operators, such as `%REQ(X?Y):Z%`, "an HTTP request header where X is the main HTTP header, Y is the alternative one", used first for access logs and in other fields too. Values computed in one filter travel as **dynamic metadata**: the [header-to-metadata filter](https://raw.githubusercontent.com/envoyproxy/envoy/main/docs/root/configuration/http/http_filters/header_to_metadata_filter.rst) turns headers into metadata that "can then be used for load balancing decisions, consumed from logs", and anything more is code, in the [Lua filter](https://raw.githubusercontent.com/envoyproxy/envoy/main/docs/root/configuration/http/http_filters/lua_filter.rst) (`envoy_on_request`, `streamInfo():dynamicMetadata():set`) or the [Wasm filter](https://raw.githubusercontent.com/envoyproxy/envoy/main/docs/root/configuration/http/http_filters/wasm_filter.rst), which its docs call "experimental and ... under active development". The [geoip filter](https://raw.githubusercontent.com/envoyproxy/envoy/main/docs/root/configuration/http/http_filters/geoip_filter.rst) "decorates HTTP requests with the geolocation data" from MaxMind databases, as headers.

**CDNs.** In front of any of them, the edge often does the address work: Cloudflare's [IP geolocation](https://developers.cloudflare.com/network/ip-geolocation/) "adds the CF-IPCountry header to all requests to your origin server", on every plan, and [CloudFront](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/adding-cloudfront-headers.html) can add `CloudFront-Viewer-Country`, `-City`, `-Address` and others through an origin request policy. nginx then needs only a `map` on the header, and a check that the request came through the CDN.

When you would pick each:

- **nginx**, when request values feed many decisions in one place: maps, address lists and splits in a small configuration language, with nothing but a reload to change them.
- **Apache httpd**, when tables must change without a reload, from files or a database (`RewriteMap`), or configuration should be generated by macros inside the server.
- **HAProxy**, when tables, address lists and counters must change at run time, from a script or a control plane, without touching the configuration.
- **Caddy**, when a few placeholders and a map are all a site needs.
- **Traefik**, when routing follows labels on containers and per-request logic is rare.
- **Envoy**, when values must flow between filters and services as metadata, and logic belongs in code.

```quiz
id: js-others-live
question: "Which of these changes a lookup table in memory, with no reload, using a built-in API?"
options:
  - "nginx's `map` with `include`"
  - text: "HAProxy's `set map` on the Runtime API"
    correct: true
  - "Traefik's routing rules"
  - "Caddy's `map` directive"
explain: "nginx needs a reload; NGINX Plus has the key-value API."
```
