---
id: inside-a-module
title: "Inside a module"
summary: "Every directive you have written so far was declared by a module in C. Read the development guide's anatomy of one: the source layout and return codes, ngx_module_t and NGX_MODULE_V1, the context and the command table, configuration created and merged, a content handler, the eleven phases, the header and body filter chains and the config file that tells configure about a module. Then write a small hello module and its config file, build it as a dynamic module if you have the internet, learn the guide's pitfalls and how a change reaches nginx itself, and compare how Apache httpd, HAProxy, Caddy, Traefik, Envoy, OpenResty and Angie take extensions."
minutes: 45
objectives:
  - "Find your way in nginx's source with the development guide: the layout, the includes, the return codes, `ngx_str_t` and pools"
  - "Read a module's `ngx_module_t`, its context and its `ngx_command_t` table, and say what each field and flag does"
  - "Explain how a content handler, a phase handler and a header or body filter get a request, and name the eleven phases"
  - "Write a module's `config` file and say what each `ngx_module_` variable means"
  - "Write a small hello module and build it as a dynamic module against the packaged nginx"
  - "Name the development guide's pitfalls, and how a change is contributed to nginx"
  - "Compare nginx's modules with how Apache httpd, HAProxy, Caddy, Traefik, Envoy, OpenResty and Angie are extended"
sources:
  - title: "nginx: Development guide"
    url: https://nginx.org/en/docs/dev/development_guide.html
  - title: "nginx: Contributing changes"
    url: https://nginx.org/en/docs/contributing_changes.html
  - title: "nginx source: src/core/ngx_module.h"
    url: https://github.com/nginx/nginx/blob/master/src/core/ngx_module.h
  - title: "Apache httpd: Dynamic Shared Object (DSO) Support"
    url: https://httpd.apache.org/docs/2.4/dso.html
  - title: "Apache httpd: mod_so"
    url: https://httpd.apache.org/docs/2.4/mod/mod_so.html
  - title: "HAProxy: INSTALL"
    url: https://github.com/haproxy/haproxy/blob/master/INSTALL
  - title: "HAProxy 3.2 configuration manual"
    url: https://docs.haproxy.org/3.2/configuration.html
  - title: "Caddy: Build from source"
    url: https://caddyserver.com/docs/build
  - title: "Caddy: Extending Caddy"
    url: https://caddyserver.com/docs/extending-caddy
  - title: "Traefik: Extend Traefik"
    url: https://doc.traefik.io/traefik/extend/extend-traefik/
  - title: "Envoy: Dynamic modules"
    url: https://www.envoyproxy.io/docs/envoy/latest/intro/arch_overview/advanced/dynamic_modules
  - title: "Envoy: Extending Envoy for custom use cases"
    url: https://www.envoyproxy.io/docs/envoy/latest/extending/extending
  - title: "OpenResty: changes for 1.31.8.1"
    url: https://openresty.org/en/changelog-1031008.html
  - title: "Angie: open-source packages"
    url: https://en.angie.software/angie/docs/installation/oss_packages/
resources:
  - title: "nginx-tests"
    url: https://github.com/nginx/nginx-tests
    kind: reference
    note: "nginx's test suite, in Perl; the contributing page asks for a run of it before a change is sent."
  - title: "Traefik Plugin Catalog"
    url: https://plugins.traefik.io/
    kind: reference
    note: "The plugins Traefik can load at start-up, with each one's installation snippet."
---

## The development guide

nginx.org's [Development guide](https://nginx.org/en/docs/dev/development_guide.html) is the manual for writing modules: a long page, written by the nginx developers, that walks from strings and memory pools to HTTP phases and filters. This lesson reads the parts a module needs, then writes one.

**The source layout** is short. `auto` holds configure's scripts; under `src` are `core` (basic types and functions: strings, arrays, the log, pools), `event` (the event loop, with `epoll`, `kqueue`, `select` and the rest in `event/modules`), `http` (the HTTP core, with `http/modules` for the other HTTP modules and `http/v2` for HTTP/2), `mail`, `stream`, and `os` with the `unix` and `win32` code.

**Every source file** starts with two includes, and HTTP code adds a third:

```c
#include <ngx_config.h>
#include <ngx_core.h>
#include <ngx_http.h>
```

**Functions return codes**, not exceptions:

| Code | Means |
| --- | --- |
| `NGX_OK` | it succeeded |
| `NGX_ERROR` | it failed |
| `NGX_AGAIN` | it is not finished; it will be called again |
| `NGX_DECLINED` | it chose not to act, for example because the configuration turns it off; never an error |
| `NGX_BUSY` | a resource is not available |
| `NGX_DONE` | it finished, or the work continues elsewhere |
| `NGX_ABORT` | it was aborted |

**Strings** are `ngx_str_t`, a length and a pointer, and are not ended by a zero byte, so the C library's `strlen()` and friends do not work on them; nginx has its own (`ngx_strncmp`, `ngx_cpymem`, `ngx_sprintf`). `ngx_string("text")` makes one from a literal at compile time. **Memory** comes from pools that live as long as what they belong to, the configuration (`cf->pool`), a connection or a request (`r->pool`), and are freed all at once with it: a module rarely frees anything itself.

## The module, as nginx sees it

A module is one global variable of type `ngx_module_t`. The one for a module called `foo`:

```c
ngx_module_t  ngx_http_foo_module = {
    NGX_MODULE_V1,
    &ngx_http_foo_module_ctx,              /* module context */
    ngx_http_foo_commands,                 /* module directives */
    NGX_HTTP_MODULE,                       /* module type */
    NULL,                                  /* init master */
    NULL,                                  /* init module */
    NULL,                                  /* init process */
    NULL,                                  /* init thread */
    NULL,                                  /* exit thread */
    NULL,                                  /* exit process */
    NULL,                                  /* exit master */
    NGX_MODULE_V1_PADDING
};
```

- **`NGX_MODULE_V1`** fills the private first fields: the module's indexes (set when nginx starts), its name, two spare fields, the **version** number and the **signature** of [the second lesson](loading-modules). This macro is how every module carries the two marks `load_module` checks.
- **The context** is a structure whose type depends on the module type; for HTTP, it is `ngx_http_module_t`, below.
- **The directives** are the `ngx_command_t` table, below.
- **The type** is one of `NGX_CORE_MODULE`, `NGX_EVENT_MODULE`, `NGX_HTTP_MODULE`, `NGX_MAIL_MODULE` and `NGX_STREAM_MODULE`. nginx asks each module only about what its type covers: an HTTP module's directives are looked up inside `http`.
- **The seven hooks** are called at points of nginx's life: `init_module` in the master each time a configuration is loaded, `init_process` in each worker as it starts, `exit_process` in each worker as it stops, and `exit_master` in the master before it exits. nginx never calls `init_master`, `init_thread` or `exit_thread`; modules leave them `NULL`.
- **`NGX_MODULE_V1_PADDING`** sets eight spare fields at the end to 0, room for the structure to grow without breaking modules.

**The HTTP context** has eight entries, in this order:

```c
static ngx_http_module_t  ngx_http_foo_module_ctx = {
    NULL,                                  /* preconfiguration */
    ngx_http_foo_init,                     /* postconfiguration */

    NULL,                                  /* create main configuration */
    NULL,                                  /* init main configuration */

    NULL,                                  /* create server configuration */
    NULL,                                  /* merge server configuration */

    ngx_http_foo_create_loc_conf,          /* create location configuration */
    ngx_http_foo_merge_loc_conf            /* merge location configuration */
};
```

- **preconfiguration and postconfiguration** run before and after the `http` block is parsed. Postconfiguration is where a module installs its phase handlers and filters.
- **create** functions allocate the module's configuration structure for each `http`, `server` or `location` block, with every field "unset".
- **merge** functions fill what a block left unset from the block around it. This is the inheritance of [[the-configuration-language]]: a directive in `server` reaches every `location` that does not set its own, because the location's merge copied it.

**The directives** are an array of `ngx_command_t`, ended by `ngx_null_command`:

```c
static ngx_command_t  ngx_http_foo_commands[] = {

    { ngx_string("foo_enabled"),
      NGX_HTTP_MAIN_CONF|NGX_HTTP_SRV_CONF|NGX_HTTP_LOC_CONF|NGX_CONF_FLAG,
      ngx_conf_set_flag_slot,
      NGX_HTTP_LOC_CONF_OFFSET,
      offsetof(ngx_http_foo_loc_conf_t, enabled),
      NULL },

      ngx_null_command
};
```

| Field | Here | What it is |
| --- | --- | --- |
| `name` | `foo_enabled` | the directive's name in the configuration |
| `type` | the flags | where the directive may appear and how many arguments it takes |
| `set` | `ngx_conf_set_flag_slot` | the function that parses it |
| `conf` | `NGX_HTTP_LOC_CONF_OFFSET` | which of the module's configurations (main, server or location) the value goes into |
| `offset` | `offsetof(...)` | where in that structure the value goes |
| `post` | `NULL` | extra data for the `set` function, such as the allowed words for an enum |

The **flags** say where: `NGX_HTTP_MAIN_CONF` (the `http` block), `NGX_HTTP_SRV_CONF`, `NGX_HTTP_LOC_CONF`, `NGX_HTTP_UPS_CONF` (`upstream`), `NGX_HTTP_SIF_CONF` and `NGX_HTTP_LIF_CONF` (`if` in a server or location) and `NGX_HTTP_LMT_CONF` (`limit_except`). And how many arguments: `NGX_CONF_NOARGS`, `NGX_CONF_TAKE1` to `NGX_CONF_TAKE7`, combinations such as `NGX_CONF_TAKE12` (one or two), `NGX_CONF_1MORE`, `NGX_CONF_2MORE`, `NGX_CONF_FLAG` (`on` or `off`) and `NGX_CONF_BLOCK` (it opens a block). Every error you have seen from `nginx -t` about a directive "not allowed here" or an "invalid number of arguments" is nginx comparing your line with these flags, before any of the module's code runs.

The **slot functions** parse the common kinds of value straight into the structure: `ngx_conf_set_flag_slot` (on and off as 1 and 0), `ngx_conf_set_str_slot`, `ngx_conf_set_str_array_slot`, `ngx_conf_set_keyval_slot`, `ngx_conf_set_num_slot`, `ngx_conf_set_size_slot` (`16k` as bytes), `ngx_conf_set_off_slot`, `ngx_conf_set_msec_slot` and `ngx_conf_set_sec_slot` (`30s` as milliseconds or seconds), `ngx_conf_set_bufs_slot` (`8 4k`), `ngx_conf_set_enum_slot`, `ngx_conf_set_bitmask_slot`, and the path and access-mask ones. That is why the same size, time and flag syntax works in every directive of every module: they share the parser.

## How a request reaches a module

A module gets requests in three ways.

**A content handler** answers a location. A directive's `set` function stores a function in the location's core configuration, `clcf->handler`, and every request that ends up in that location is answered by it in the content phase. `proxy_pass`, `fastcgi_pass`, `stub_status`, `js_content` and the hello module below work this way.

**A phase handler** takes part in every request, at one of eleven phases, registered from postconfiguration:

```c
static ngx_int_t
ngx_http_foo_init(ngx_conf_t *cf)
{
    ngx_http_handler_pt        *h;
    ngx_http_core_main_conf_t  *cmcf;

    cmcf = ngx_http_conf_get_module_main_conf(cf, ngx_http_core_module);

    h = ngx_array_push(&cmcf->phases[NGX_HTTP_PREACCESS_PHASE].handlers);
    if (h == NULL) {
        return NGX_ERROR;
    }

    *h = ngx_http_foo_handler;

    return NGX_OK;
}
```

`ngx_array_push` adds a slot to the phase's list of handlers and returns it, or `NULL` when memory runs out; the handler is stored in it. The phases, in order:

| Phase | What runs there |
| --- | --- |
| `NGX_HTTP_POST_READ_PHASE` | first of all; realip replaces the client address here |
| `NGX_HTTP_SERVER_REWRITE_PHASE` | rewrite directives in `server`, outside any location |
| `NGX_HTTP_FIND_CONFIG_PHASE` | nginx picks the location; no module may add a handler |
| `NGX_HTTP_REWRITE_PHASE` | rewrite directives in the chosen location: `rewrite`, `set`, `return` |
| `NGX_HTTP_POST_REWRITE_PHASE` | back to finding a location if the URI changed; no handlers |
| `NGX_HTTP_PREACCESS_PHASE` | `limit_req`, `limit_conn` |
| `NGX_HTTP_ACCESS_PHASE` | `allow` and `deny`, `auth_basic`, `auth_request`, `js_access` |
| `NGX_HTTP_POST_ACCESS_PHASE` | applies `satisfy any`; no handlers |
| `NGX_HTTP_PRECONTENT_PHASE` | `try_files`, `mirror` |
| `NGX_HTTP_CONTENT_PHASE` | the content handler, or `index`, `autoindex` and `static` |
| `NGX_HTTP_LOG_PHASE` | `access_log`, after the response |

The order explains rules from earlier modules. `return` runs in the rewrite phase, before the access phase, so a location with `return` and `deny all` answers everyone ([[access-control-and-auth]]). headers-more's `more_set_input_headers` runs at the end of the rewrite phase, so access modules see the headers it set.

A phase handler returns `NGX_OK` to go on to the next phase, `NGX_DECLINED` to let the next handler of the same phase try, `NGX_AGAIN` or `NGX_DONE` to stop and be resumed later (while waiting for a subrequest, say), or an HTTP status such as `NGX_HTTP_FORBIDDEN` to end the request with it.

**A filter** sees every response on its way out. There are two chains, one for the headers and one for the body, each a list of functions linked through two variables. A module saves the current head of the chain and puts itself in front, in postconfiguration:

```c
static ngx_http_output_header_filter_pt  ngx_http_next_header_filter;

static ngx_int_t
ngx_http_foo_header_filter(ngx_http_request_t *r)
{
    /* look at or change r->headers_out here */

    return ngx_http_next_header_filter(r);
}

static ngx_int_t
ngx_http_foo_init(ngx_conf_t *cf)
{
    ngx_http_next_header_filter = ngx_http_top_header_filter;
    ngx_http_top_header_filter = ngx_http_foo_header_filter;

    return NGX_OK;
}
```

Each filter does its work and calls the next one; the body chain is the same with `ngx_http_top_body_filter` and buffers. Filters run in the reverse of the order they registered, which is why the order of modules in `ngx_modules[]` matters: gzip must compress after SSI has inserted its includes, and the module that writes the header bytes must come last. [[compression-and-response-filters]] used gzip, sub_filter and the image filter, all filters; headers-more's `more_set_headers` is one too.

## The config file

configure finds a third-party module through the `config` file in its folder, a shell fragment it reads with `.`. The development guide lists its variables:

| Variable | What it says |
| --- | --- |
| `ngx_module_type` | `CORE`, `HTTP`, `HTTP_FILTER`, `HTTP_INIT_FILTER`, `HTTP_AUX_FILTER`, `MAIL`, `STREAM` or `MISC`: where configure lists the module. Third-party filters use `HTTP_AUX_FILTER` |
| `ngx_module_name` | the module's name, its `ngx_module_t` variable; the first name also names the `.so` |
| `ngx_module_srcs` | the C files, separated by spaces; `$ngx_addon_dir` is the module's folder |
| `ngx_module_incs` | folders to add to the include path |
| `ngx_module_deps` | files the build depends on, usually the module's headers |
| `ngx_module_libs` | libraries to link; the names `LIBXSLT`, `LIBGD`, `GEOIP`, `PCRE`, `OPENSSL`, `MD5`, `SHA1`, `ZLIB` and `PERL` link the same ones nginx uses |
| `ngx_module_order` | the module's place among the others, for filters |
| `ngx_module_link` | set by configure, not by you: `DYNAMIC` for `--add-dynamic-module`, `ADDON` for `--add-module` |
| `ngx_addon_name` | the name configure prints |

After setting them, the file runs `. auto/module`, nginx's script that adds the module to the build as a static or dynamic module according to `ngx_module_link`. The same `config` therefore builds both ways.

## A hello module

A content handler for a directive `hello TEXT;` in a location, which answers `GET` and `HEAD` with TEXT and a newline, as `text/plain`. Write its two files into `~/lab/hello`:

```sh runnable
mkdir -p ~/lab/hello
cat > ~/lab/hello/config <<'EOF'
ngx_module_type=HTTP
ngx_module_name=ngx_http_hello_module
ngx_module_srcs="$ngx_addon_dir/ngx_http_hello_module.c"

. auto/module

ngx_addon_name=$ngx_module_name
EOF
cat > ~/lab/hello/ngx_http_hello_module.c <<'EOF'
/* ngx_http_hello_module: "hello TEXT;" in a location answers with TEXT */

#include <ngx_config.h>
#include <ngx_core.h>
#include <ngx_http.h>


typedef struct {
    ngx_str_t  text;
} ngx_http_hello_loc_conf_t;


static ngx_int_t ngx_http_hello_handler(ngx_http_request_t *r);
static char *ngx_http_hello(ngx_conf_t *cf, ngx_command_t *cmd, void *conf);
static void *ngx_http_hello_create_loc_conf(ngx_conf_t *cf);


static ngx_command_t  ngx_http_hello_commands[] = {

    { ngx_string("hello"),
      NGX_HTTP_LOC_CONF|NGX_CONF_TAKE1,
      ngx_http_hello,
      NGX_HTTP_LOC_CONF_OFFSET,
      offsetof(ngx_http_hello_loc_conf_t, text),
      NULL },

      ngx_null_command
};


static ngx_http_module_t  ngx_http_hello_module_ctx = {
    NULL,                                  /* preconfiguration */
    NULL,                                  /* postconfiguration */

    NULL,                                  /* create main configuration */
    NULL,                                  /* init main configuration */

    NULL,                                  /* create server configuration */
    NULL,                                  /* merge server configuration */

    ngx_http_hello_create_loc_conf,        /* create location configuration */
    NULL                                   /* merge location configuration */
};


ngx_module_t  ngx_http_hello_module = {
    NGX_MODULE_V1,
    &ngx_http_hello_module_ctx,            /* module context */
    ngx_http_hello_commands,               /* module directives */
    NGX_HTTP_MODULE,                       /* module type */
    NULL,                                  /* init master */
    NULL,                                  /* init module */
    NULL,                                  /* init process */
    NULL,                                  /* init thread */
    NULL,                                  /* exit thread */
    NULL,                                  /* exit process */
    NULL,                                  /* exit master */
    NGX_MODULE_V1_PADDING
};


static void *
ngx_http_hello_create_loc_conf(ngx_conf_t *cf)
{
    ngx_http_hello_loc_conf_t  *conf;

    conf = ngx_pcalloc(cf->pool, sizeof(ngx_http_hello_loc_conf_t));
    if (conf == NULL) {
        return NULL;
    }

    return conf;
}


static char *
ngx_http_hello(ngx_conf_t *cf, ngx_command_t *cmd, void *conf)
{
    char                      *rv;
    ngx_http_core_loc_conf_t  *clcf;

    rv = ngx_conf_set_str_slot(cf, cmd, conf);

    if (rv == NGX_CONF_OK) {
        clcf = ngx_http_conf_get_module_loc_conf(cf, ngx_http_core_module);
        clcf->handler = ngx_http_hello_handler;
    }

    return rv;
}


static ngx_int_t
ngx_http_hello_handler(ngx_http_request_t *r)
{
    ngx_int_t                   rc;
    ngx_buf_t                  *b;
    ngx_chain_t                 out;
    ngx_http_hello_loc_conf_t  *hlcf;

    if ((r->method & (NGX_HTTP_GET|NGX_HTTP_HEAD)) == 0) {
        return NGX_HTTP_NOT_ALLOWED;
    }

    rc = ngx_http_discard_request_body(r);

    if (rc == NGX_ERROR || rc > NGX_OK) {
        return rc;
    }

    hlcf = ngx_http_get_module_loc_conf(r, ngx_http_hello_module);

    r->headers_out.status = NGX_HTTP_OK;
    r->headers_out.content_length_n = hlcf->text.len + 1;
    ngx_str_set(&r->headers_out.content_type, "text/plain");
    r->headers_out.content_type_len = r->headers_out.content_type.len;

    rc = ngx_http_send_header(r);

    if (rc == NGX_ERROR || rc > NGX_OK || r->header_only) {
        return rc;
    }

    b = ngx_create_temp_buf(r->pool, hlcf->text.len + 1);
    if (b == NULL) {
        return NGX_HTTP_INTERNAL_SERVER_ERROR;
    }

    b->last = ngx_cpymem(b->last, hlcf->text.data, hlcf->text.len);
    *b->last++ = LF;
    b->last_buf = (r == r->main) ? 1 : 0;
    b->last_in_chain = 1;

    out.buf = b;
    out.next = NULL;

    return ngx_http_output_filter(r, &out);
}
EOF
```

**The config file** is the guide's minimal one: an `HTTP` module named `ngx_http_hello_module` with one source file in its own folder.

**The C file**, from the top:

- **`ngx_http_hello_loc_conf_t`** is the module's configuration for a location: one string.
- **The prototypes** declare the three functions before the tables that point at them.
- **The command table** declares one directive, `hello`, allowed only in a location (`NGX_HTTP_LOC_CONF`) with exactly one argument (`NGX_CONF_TAKE1`), parsed by `ngx_http_hello`, stored in the location configuration at the offset of `text`.
- **The context** has only a create function for the location configuration; with no merge function, a `hello` in one location does not reach the locations inside it.
- **`ngx_http_hello_module`** is the module, as in the guide's example; its name must match `ngx_module_name` in `config`.
- **`ngx_http_hello_create_loc_conf`** allocates the structure from the configuration's pool with `ngx_pcalloc`, which zeroes it: an empty `text` means "not set", which the string slot checks to refuse a second `hello` in the same location with "is duplicate".
- **`ngx_http_hello`** runs when nginx parses a `hello` line: it lets the standard string slot store the argument, then makes `ngx_http_hello_handler` the location's content handler.
- **`ngx_http_hello_handler`** runs for each request:
  - Any method other than `GET` and `HEAD` gets `NGX_HTTP_NOT_ALLOWED`, which nginx turns into a 405 page.
  - `ngx_http_discard_request_body` reads and drops any request body, so the connection can be kept alive. An error or an HTTP status from it ends the request.
  - The headers: status 200, the length (the text and the newline), and the type `text/plain`; `ngx_str_set` fills an `ngx_str_t` from a literal. `ngx_http_send_header` sends them through the header filters. For a `HEAD` request, `r->header_only` is set and the handler stops there.
  - The body: a buffer from the request's pool, the text copied in with `ngx_cpymem` (which returns the end of what it copied) and a newline (`LF`). `last_buf` marks the end of the response, and `last_in_chain` the end of this chain; a subrequest is not the end of the main response, hence the test. `ngx_http_output_filter` sends it through the body filters, and its result is the handler's.

The code has no `!=`: `rc == NGX_ERROR || rc > NGX_OK` is how nginx's own modules test the result of `ngx_http_send_header`, it works for the body discard too, and it keeps the block free of the `!` that an interactive shell would try to expand while the heredoc is typed.

## Build it and use it

This part needs the internet; the optional task at the end does all of it. First the build tools and the verified nginx 1.31.8 source, as in [the third lesson](building-from-source):

```sh runnable
sudo apt-get update -q
sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y -q build-essential libpcre2-dev zlib1g-dev libssl-dev gnupg
mkdir -p ~/lab/src ~/lab/gnupg && chmod 700 ~/lab/gnupg && cd ~/lab/src
curl -fsS -m 120 -O https://nginx.org/download/nginx-1.31.8.tar.gz -O https://nginx.org/download/nginx-1.31.8.tar.gz.asc
curl -fsS -m 60 https://nginx.org/keys/arut.key https://nginx.org/keys/pluknet.key https://nginx.org/keys/sb.key https://nginx.org/keys/thresh.key | gpg --homedir ~/lab/gnupg --import
gpg --homedir ~/lab/gnupg --verify nginx-1.31.8.tar.gz.asc nginx-1.31.8.tar.gz && tar xzf nginx-1.31.8.tar.gz
```

Then configure with compatibility and the module, as for headers-more, and build the module alone:

```console runnable
$ cd ~/lab/src/nginx-1.31.8 && ./configure --with-compat --add-dynamic-module=/home/learner/lab/hello > ../hello-configure.log && make -j"$(nproc)" modules > ../hello-make.log 2>&1; ls objs/*.so; cd
objs/ngx_http_hello_module.so
```
<!-- capture: the module file; a warning in hello's code would have stopped make (see ../hello-make.log) -->

Install and load it as in [the previous lesson](third-party-dynamic-modules), and give it a location:

```sh runnable
sudo install -m 644 ~/lab/src/nginx-1.31.8/objs/ngx_http_hello_module.so /usr/lib/nginx/modules/.ngx_http_hello_module.so.new
sudo mv /usr/lib/nginx/modules/.ngx_http_hello_module.so.new /usr/lib/nginx/modules/ngx_http_hello_module.so
grep -q '^load_module modules/ngx_http_hello_module.so;$' /etc/nginx/nginx.conf || sudo sed -i '1i load_module modules/ngx_http_hello_module.so;' /etc/nginx/nginx.conf
sudo tee /etc/nginx/conf.d/hello.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name example.test;

    location = /hello {
        hello "hello from a module";
    }
}
EOF
sudo nginx -t && sudo nginx -s reload
```

`location = /hello` matches exactly that URI, and `hello "hello from a module";` is your directive: one argument, in a location, as its flags demand. Ask it, once the reload has taken:

```console runnable
$ i=0; until [ "$(curl -sS -m 10 http://example.test/hello 2>/dev/null)" = "hello from a module" ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://example.test/hello
hello from a module

$ curl -sS -m 10 -I http://example.test/hello
HTTP/1.1 200 OK
Server: nginx/1.31.8
Date: Tue, 17 Nov 2026 10:00:00 GMT
Content-Type: text/plain
Content-Length: 20
Connection: keep-alive

$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' -X POST -d x http://example.test/hello
405
```
<!-- capture: the body, the headers with Content-Length 20, and 405 for POST -->

- **The body** is the directive's argument and the newline.
- **`-I`** (`HEAD`) gets the headers the handler set: `text/plain` and 20 bytes, the 19 of the text and the newline. The `Server` and `Date` headers come from nginx's header filter, after the handler.
- **`-X POST -d x`** sends a POST with a one-byte body; the handler refuses the method, and nginx sends its 405 page.

Misuse it and `nginx -t` answers from the flags alone. A `hello` in a server block is "not allowed here"; a `hello` with no argument or with two gets `invalid number of arguments in "hello" directive`; two in one location get `"hello" directive is duplicate`. None of this needed a line of checking code in the module.

## The guide's pitfalls

The development guide ends with the mistakes it sees most:

- **Writing a C module at all**, when it can be avoided. Look for an existing module first, and consider a script: njs ([[njs-scripting]]) or Perl.
- **C strings**: `ngx_str_t` has no ending zero; do not hand it to `strlen()` and friends.
- **Global variables**: state must belong to the configuration cycle and its pool, or a reload, which builds a new cycle, breaks it.
- **Manual memory management**: allocate from the pool of what the memory belongs to (the configuration, the connection, the request), and let nginx free it.
- **Threads**: most nginx functions are not thread-safe. For background work, use a timer set from `init_process`.
- **Blocking libraries**: a call that blocks stops the whole worker and every connection in it. Only asynchronous libraries belong in nginx.
- **HTTP requests to external services** through a library like libcurl: use a subrequest for a call that belongs to a request, or nginx's own HTTP client for one that does not.

C is not the only way in. nginx's own ACME module (`nginx-module-acme` in the lab) is written in Rust, on the ngx-rust bindings, and njs covers most needs without a compiler.

## How a change reaches nginx

A fix or a feature for nginx itself, not a module beside it, goes through [Contributing changes](https://nginx.org/en/docs/contributing_changes.html): the source is on GitHub (`git clone https://github.com/nginx/nginx.git`), changes follow the code style of the development guide (four-space indents, 80 columns, `ngx_` names, no `//` comments), each commit has a summary line, a blank line and a description with lines of at most 72 characters, and the change is tested on as many platforms as you can, with the [nginx-tests](https://github.com/nginx/nginx-tests) suite, and explained with its use case. It is sent as a pull request; documentation changes go to the website's repository, `nginx/nginx.org`. In the page's words, "Submitting changes implies granting project a permission to use it under an appropriate license."

## Practice

```quiz
id: im-v1
question: "What does the macro `NGX_MODULE_V1` put at the start of every `ngx_module_t`?"
options:
  - text: "The private fields, including the nginx version number and the signature that load_module checks"
    correct: true
  - "The module's directives"
  - "The module's type, such as NGX_HTTP_MODULE"
  - "The path of the module's .so file"
explain: "That is why a module built from another version's source fails with version N instead of M."
```

```quiz
id: im-flags
question: "A directive is declared with `NGX_HTTP_LOC_CONF|NGX_CONF_TAKE1`. What does `nginx -t` say about it in a `server` block?"
options:
  - text: "That the directive is not allowed here"
    correct: true
  - "Nothing; the module checks it when a request comes"
  - "invalid number of arguments"
  - "unknown directive"
explain: "The context and argument flags are checked by nginx's configuration parser before the module's set function runs."
```

```quiz
id: im-merge
question: "A directive is set in `server`, and a `location` inside it does not set it. What makes the location use the server's value?"
options:
  - text: "The module's merge function for location configuration, which fills unset fields from the enclosing block"
    correct: true
  - "nginx copies every directive into every location automatically"
  - "The create function"
  - "The postconfiguration handler"
explain: "Without a merge function, as in the hello module, a value does not reach nested blocks."
```

```quiz
id: im-phases
question: "In which phases can a module not register a handler of its own? Choose all that apply."
options:
  - text: "NGX_HTTP_FIND_CONFIG_PHASE"
    correct: true
  - text: "NGX_HTTP_POST_REWRITE_PHASE"
    correct: true
  - text: "NGX_HTTP_POST_ACCESS_PHASE"
    correct: true
  - "NGX_HTTP_PREACCESS_PHASE"
  - "NGX_HTTP_LOG_PHASE"
explain: "Those three are nginx's own steps: picking the location, going back to it after a rewrite, and applying satisfy."
```

```quiz
id: im-declined
question: "A phase handler in the access phase returns `NGX_DECLINED`. What happens?"
options:
  - text: "The next handler in the access phase runs; the request is not refused"
    correct: true
  - "The request gets 403"
  - "The request skips to the content phase"
  - "The worker logs an error"
explain: "NGX_DECLINED means the handler chose not to act. A refusal is an HTTP status such as NGX_HTTP_FORBIDDEN."
```

```quiz
id: im-filters
question: "How does a header filter pass the response on?"
options:
  - text: "It calls the filter that was at the top of the chain when it registered, saved in its ngx_http_next_header_filter"
    correct: true
  - "It returns NGX_DECLINED and nginx calls the next one"
  - "It writes the headers to the socket itself"
  - "It sets r->header_only"
explain: "Each filter saves the previous head and puts itself in front; filters therefore run in the reverse of their registration order."
```

```quiz
id: im-pitfall
question: "A module calls a library that resolves names with a blocking call during a request. What is the problem?"
options:
  - text: "The whole worker waits, and every other connection it serves waits with it"
    correct: true
  - "Only that request waits"
  - "nginx refuses to load modules that link such libraries"
  - "Nothing, because workers run each request in its own thread"
explain: "nginx workers serve many connections in one event loop. Only asynchronous libraries belong in a module."
```

```task
id: im-config-task
title: A config file for a filter module
goal: |
  The setup created the source of a filter module in `/home/learner/lab/stamp`: two C files and a header in `src/`. Write its `config` file, `/home/learner/lab/stamp/config`, so that configure would build it:

  - module type: a third-party HTTP filter
  - module name: `ngx_http_stamp_filter_module`, which is also the add-on name configure prints
  - include path: the module's `src` folder
  - dependencies: `src/ngx_http_stamp.h`
  - sources, in this order: `src/ngx_http_stamp_filter_module.c`, then `src/ngx_http_stamp_util.c`
  - libraries: the same zlib nginx links

  Every path must be relative to the module's folder through `$ngx_addon_dir`, so the module builds wherever it is unpacked. The checks read your file the way configure does, with a stand-in `auto/module` that prints what you declared.
hints:
  - "The lesson's table names the variables: `ngx_module_type`, `ngx_module_name`, `ngx_module_incs`, `ngx_module_deps`, `ngx_module_srcs`, `ngx_module_libs`, then `. auto/module` and `ngx_addon_name`."
  - "Third-party filters use the type `HTTP_AUX_FILTER`; zlib is the macro `ZLIB`."
  - "Two sources go in one value, separated by a space, inside double quotes: `\"$ngx_addon_dir/src/a.c $ngx_addon_dir/src/b.c\"`."
setup: |
  mkdir -p /home/learner/lab/stamp/src
  printf '/* stamp: adds a header to every response */\n' > /home/learner/lab/stamp/src/ngx_http_stamp_filter_module.c
  printf '/* stamp: helpers */\n' > /home/learner/lab/stamp/src/ngx_http_stamp_util.c
  printf '/* stamp: shared declarations */\n' > /home/learner/lab/stamp/src/ngx_http_stamp.h
checks:
  - name: The type and name
    run: |
      @include shared/configstub.sh
      runconfig /home/learner/lab/stamp | grep -e '^type=' -e '^name=' -e '^no config'
    expect: |
      type=HTTP_AUX_FILTER
      name=ngx_http_stamp_filter_module
  - name: The include path and dependencies
    run: |
      @include shared/configstub.sh
      runconfig /home/learner/lab/stamp | grep -e '^incs=' -e '^deps=' -e '^no config'
    expect: |
      incs=/home/learner/lab/stamp/src
      deps=/home/learner/lab/stamp/src/ngx_http_stamp.h
  - name: The sources, in order
    run: |
      @include shared/configstub.sh
      runconfig /home/learner/lab/stamp | grep -e '^srcs=' -e '^no config'
    expect: "srcs=/home/learner/lab/stamp/src/ngx_http_stamp_filter_module.c /home/learner/lab/stamp/src/ngx_http_stamp_util.c"
  - name: The library
    run: |
      @include shared/configstub.sh
      runconfig /home/learner/lab/stamp | grep -e '^libs=' -e '^no config'
    expect: "libs=ZLIB"
  - name: The add-on name, and configure's link mode left alone
    run: |
      @include shared/configstub.sh
      runconfig /home/learner/lab/stamp | grep -e '^addon=' -e '^link=' -e '^no config'
    expect: |
      link=DYNAMIC
      addon=ngx_http_stamp_filter_module
  - name: Paths go through $ngx_addon_dir
    run: grep -c /home/learner /home/learner/lab/stamp/config
    expect: "0"
solution: |
  cat > ~/lab/stamp/config <<'EOF'
  ngx_module_type=HTTP_AUX_FILTER
  ngx_module_name=ngx_http_stamp_filter_module
  ngx_module_incs="$ngx_addon_dir/src"
  ngx_module_deps="$ngx_addon_dir/src/ngx_http_stamp.h"
  ngx_module_srcs="$ngx_addon_dir/src/ngx_http_stamp_filter_module.c $ngx_addon_dir/src/ngx_http_stamp_util.c"
  ngx_module_libs=ZLIB

  . auto/module

  ngx_addon_name=$ngx_module_name
  EOF
  cat ~/lab/stamp/config
```

```task
id: im-hello-task
title: Build and load your hello module
optional: true
goal: |
  Needs the internet; the setup installs the compiler and libraries, which takes a few minutes. Write the lesson's hello module into `/home/learner/lab/hello` (its `config` and `ngx_http_hello_module.c`), build it as a dynamic module against the packaged nginx from nginx's verified 1.31.8 source, install it as `/usr/lib/nginx/modules/ngx_http_hello_module.so`, load it once at the top of `nginx.conf`, and write `/etc/nginx/conf.d/hello.conf`: a server for `example.test` on port 80 whose `location = /hello` answers `hello from a module` with your directive. Test and reload.
hints:
  - "The lesson's two blocks write the files; the third lesson's commands download and verify the nginx source."
  - "`./configure --with-compat --add-dynamic-module=/home/learner/lab/hello` and `make modules`; the file is `objs/ngx_http_hello_module.so`."
  - "Then the same install, `load_module` and reload steps as for headers-more."
setup: |
  sudo apt-get update -q > /dev/null
  sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y -q build-essential libpcre2-dev zlib1g-dev libssl-dev gnupg > /dev/null
checks:
  - name: The module is installed
    run: ls /usr/lib/nginx/modules/ngx_http_hello_module.so
    expect: "/usr/lib/nginx/modules/ngx_http_hello_module.so"
  - name: It is loaded once, from nginx.conf
    run: grep -c -E '^load_module +(modules|/etc/nginx/modules|/usr/lib/nginx/modules)/ngx_http_hello_module\.so;' /etc/nginx/nginx.conf
    expect: "1"
  - name: /hello answers
    run: curl -sS -m 10 http://example.test/hello
    expect: "hello from a module"
    within: 30
  - name: It is text/plain
    run: curl -sS -m 10 -I http://example.test/hello | tr -d '\r' | grep -i '^content-type:'
    expect: "Content-Type: text/plain"
  - name: A POST is refused with 405
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}\n' -X POST -d x http://example.test/hello
    expect: "405"
  - name: The configuration tests clean
    run: sudo nginx -t 2>&1 | tail -n 1
    expect: "nginx: configuration file /etc/nginx/nginx.conf test is successful"
solution: |
  mkdir -p ~/lab/hello
  cat > ~/lab/hello/config <<'EOF'
  ngx_module_type=HTTP
  ngx_module_name=ngx_http_hello_module
  ngx_module_srcs="$ngx_addon_dir/ngx_http_hello_module.c"

  . auto/module

  ngx_addon_name=$ngx_module_name
  EOF
  cat > ~/lab/hello/ngx_http_hello_module.c <<'EOF'
  #include <ngx_config.h>
  #include <ngx_core.h>
  #include <ngx_http.h>

  typedef struct {
      ngx_str_t  text;
  } ngx_http_hello_loc_conf_t;

  static ngx_int_t ngx_http_hello_handler(ngx_http_request_t *r);
  static char *ngx_http_hello(ngx_conf_t *cf, ngx_command_t *cmd, void *conf);
  static void *ngx_http_hello_create_loc_conf(ngx_conf_t *cf);

  static ngx_command_t  ngx_http_hello_commands[] = {
      { ngx_string("hello"),
        NGX_HTTP_LOC_CONF|NGX_CONF_TAKE1,
        ngx_http_hello,
        NGX_HTTP_LOC_CONF_OFFSET,
        offsetof(ngx_http_hello_loc_conf_t, text),
        NULL },
        ngx_null_command
  };

  static ngx_http_module_t  ngx_http_hello_module_ctx = {
      NULL, NULL, NULL, NULL, NULL, NULL,
      ngx_http_hello_create_loc_conf,
      NULL
  };

  ngx_module_t  ngx_http_hello_module = {
      NGX_MODULE_V1,
      &ngx_http_hello_module_ctx,
      ngx_http_hello_commands,
      NGX_HTTP_MODULE,
      NULL, NULL, NULL, NULL, NULL, NULL, NULL,
      NGX_MODULE_V1_PADDING
  };

  static void *
  ngx_http_hello_create_loc_conf(ngx_conf_t *cf)
  {
      return ngx_pcalloc(cf->pool, sizeof(ngx_http_hello_loc_conf_t));
  }

  static char *
  ngx_http_hello(ngx_conf_t *cf, ngx_command_t *cmd, void *conf)
  {
      char                      *rv;
      ngx_http_core_loc_conf_t  *clcf;

      rv = ngx_conf_set_str_slot(cf, cmd, conf);
      if (rv == NGX_CONF_OK) {
          clcf = ngx_http_conf_get_module_loc_conf(cf, ngx_http_core_module);
          clcf->handler = ngx_http_hello_handler;
      }
      return rv;
  }

  static ngx_int_t
  ngx_http_hello_handler(ngx_http_request_t *r)
  {
      ngx_int_t                   rc;
      ngx_buf_t                  *b;
      ngx_chain_t                 out;
      ngx_http_hello_loc_conf_t  *hlcf;

      if ((r->method & (NGX_HTTP_GET|NGX_HTTP_HEAD)) == 0) {
          return NGX_HTTP_NOT_ALLOWED;
      }
      rc = ngx_http_discard_request_body(r);
      if (rc == NGX_ERROR || rc > NGX_OK) {
          return rc;
      }
      hlcf = ngx_http_get_module_loc_conf(r, ngx_http_hello_module);
      r->headers_out.status = NGX_HTTP_OK;
      r->headers_out.content_length_n = hlcf->text.len + 1;
      ngx_str_set(&r->headers_out.content_type, "text/plain");
      r->headers_out.content_type_len = r->headers_out.content_type.len;
      rc = ngx_http_send_header(r);
      if (rc == NGX_ERROR || rc > NGX_OK || r->header_only) {
          return rc;
      }
      b = ngx_create_temp_buf(r->pool, hlcf->text.len + 1);
      if (b == NULL) {
          return NGX_HTTP_INTERNAL_SERVER_ERROR;
      }
      b->last = ngx_cpymem(b->last, hlcf->text.data, hlcf->text.len);
      *b->last++ = LF;
      b->last_buf = (r == r->main) ? 1 : 0;
      b->last_in_chain = 1;
      out.buf = b;
      out.next = NULL;
      return ngx_http_output_filter(r, &out);
  }
  EOF
  mkdir -p ~/lab/src ~/lab/gnupg && chmod 700 ~/lab/gnupg && cd ~/lab/src
  curl -fsS -m 120 -O https://nginx.org/download/nginx-1.31.8.tar.gz -O https://nginx.org/download/nginx-1.31.8.tar.gz.asc
  curl -fsS -m 60 https://nginx.org/keys/arut.key https://nginx.org/keys/pluknet.key https://nginx.org/keys/sb.key https://nginx.org/keys/thresh.key | gpg --homedir ~/lab/gnupg --import
  gpg --homedir ~/lab/gnupg --verify nginx-1.31.8.tar.gz.asc nginx-1.31.8.tar.gz && tar xzf nginx-1.31.8.tar.gz
  cd ~/lab/src/nginx-1.31.8
  ./configure --with-compat --add-dynamic-module=/home/learner/lab/hello > ../hello-configure.log && make -j"$(nproc)" modules > ../hello-make.log 2>&1
  sudo install -m 644 objs/ngx_http_hello_module.so /usr/lib/nginx/modules/.ngx_http_hello_module.so.new
  sudo mv /usr/lib/nginx/modules/.ngx_http_hello_module.so.new /usr/lib/nginx/modules/ngx_http_hello_module.so
  cd
  grep -q '^load_module modules/ngx_http_hello_module.so;$' /etc/nginx/nginx.conf || sudo sed -i '1i load_module modules/ngx_http_hello_module.so;' /etc/nginx/nginx.conf
  sudo tee /etc/nginx/conf.d/hello.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name example.test;

      location = /hello {
          hello "hello from a module";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
  i=0; until [ "$(curl -sS -m 10 http://example.test/hello 2>/dev/null)" = "hello from a module" ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
  curl -sS -m 10 http://example.test/hello
```

## How others do it

Every server needs a way to add what it does not do. nginx's answer is C modules, static or dynamic, plus njs for scripts. Scripting in each server was compared in [[njs-scripting]]; this section is about compiled extensions: how they get in, and what they are tied to.

| | How extensions get in | Loaded at run time | Tied to | A new extension means |
| --- | --- | --- | --- | --- |
| **nginx** | C modules, compiled in or loaded with `load_module` | yes, dynamic modules at start and reload | the exact nginx version and the signature | building the module from the same nginx source |
| **Apache httpd** | C modules as DSOs, `LoadModule`; `apxs` builds them | yes | the httpd 2.4 module API | `apxs -cia mod_foo.c` and a restart |
| **HAProxy** | features compiled in with `USE_` options; Lua scripts | Lua only, at start | its own build | rebuilding HAProxy |
| **Caddy** | Go modules compiled into the binary | no | the binary | a new binary from `xcaddy` |
| **Traefik** | Go plugins run by the Yaegi interpreter, and Wasm plugins | yes, at start | the plugin API | a few lines of static configuration and a restart |
| **Envoy** | C++ extensions compiled in; dynamic modules; Lua and Wasm | dynamic modules and Wasm, yes | dynamic modules: an ABI with a no-breaking-change policy | building Envoy, or a dynamic module |
| **OpenResty** | nginx with Lua and many modules built in | as nginx | the bundle's release | waiting for, or building, the bundle |
| **Angie** | nginx-style modules, packaged per Angie release | yes | the exact Angie version | Angie's module packages, or a build against Angie |

**Apache httpd** has loaded modules from shared objects for a very long time, and most of its own features are such modules. [mod_so](https://httpd.apache.org/docs/2.4/mod/mod_so.html)'s `LoadModule status_module modules/mod_status.so` loads one at start or restart, the same idea as `load_module`. [apxs](https://httpd.apache.org/docs/2.4/dso.html) builds a module outside httpd's source tree: `apxs -cia mod_foo.c` compiles it (`-c`), installs it (`-i`) and adds its `LoadModule` line (`-a`), and "an `apachectl restart`" loads it. The DSO page is frank about the cost: a server "approximately 20% slower at startup time" because of symbol resolution, and up to "approximately 5% slower at execution time" on some platforms because of position-independent code. Modules are built for the 2.4 branch's interface rather than one release, so distributions do not rebuild every module for each 2.4 update. *When you would pick it:* when the module you need exists for Apache and not for nginx, or when per-directory `.htaccess` matters more than speed.

**HAProxy** has no way to load C code at run time. Its optional features are chosen when it is built, with `USE_` options in its [INSTALL](https://github.com/haproxy/haproxy/blob/master/INSTALL) (`USE_OPENSSL`, `USE_PCRE2`, `USE_LUA`, `USE_PROMEX` for the Prometheus exporter in `addons/`), and `haproxy -vv` shows which a binary has. Everything else is Lua (`lua-load`) or an external agent. *When you would pick it:* when what you need is load balancing and its built-in features cover it; there is no module ecosystem to manage, and no module to rebuild.

**Caddy** is built from Go modules, and a third-party one goes in by building a new binary: [`xcaddy build --with github.com/...`](https://caddyserver.com/docs/build), optionally `@version`, produces a `caddy` with the module compiled in; [extending Caddy](https://caddyserver.com/docs/extending-caddy) means writing a Go package that registers its module with `caddy.RegisterModule`. `caddy list-modules` shows what a binary contains. It is nginx's static modules, with a Go toolchain that makes the rebuild one command. *When you would pick it:* when you would rather rebuild a binary in a minute than manage `.so` files and signatures.

**Traefik** loads [plugins](https://doc.traefik.io/traefik/extend/extend-traefik/) without a rebuild: Go source "executed on the fly by Yaegi, a Go interpreter embedded in Traefik", or WebAssembly through http-wasm, declared in the static configuration and fetched from the [Plugin Catalog](https://plugins.traefik.io/) at start-up. The page warns that plugins "can change the behavior of Traefik in unforeseen ways". *When you would pick it:* in a container platform where adding a middleware should be configuration, not a build.

**Envoy** compiles its extensions in, and a custom filter in C++ means [building your own Envoy](https://www.envoyproxy.io/docs/envoy/latest/extending/extending) with Bazel. Its newer [dynamic modules](https://www.envoyproxy.io/docs/envoy/latest/intro/arch_overview/advanced/dynamic_modules) load shared libraries that implement an ABI defined in a plain C header, with SDKs for C++, Go and Rust; a module named `NAME` is found as `lib${NAME}.so` under `ENVOY_DYNAMIC_MODULES_SEARCH_PATH`. They can be HTTP and network filters, listener filters, load balancers, access loggers and more. The ABI has a "strict no-breaking-change policy", so a module built for one Envoy release keeps working with later ones, unlike nginx's exact version match; the docs still call the feature a "work in progress". *When you would pick it:* when you already run Envoy and need native-speed code without carrying a custom Envoy build.

**OpenResty** takes the opposite route: nginx's core with LuaJIT, lua-nginx-module and many modules (headers-more among them) built in, released as one bundle, [1.31.8.1](https://openresty.org/en/changelog-1031008.html) on nginx 1.31.8. You get the modules without building them, and nginx security fixes arrive when OpenResty releases. *When you would pick it:* when Lua and its libraries are the reason you are adding modules at all.

**Angie**, the nginx fork, loads modules the nginx way and packages its own: [`angie-module-image-filter`, `-njs`, `-perl`, `-xslt`, and WebAssembly in `-wasm`, `-wamr` and `-wasmtime`](https://en.angie.software/angie/docs/installation/oss_packages/), built for each Angie release, while features nginx keeps in separate modules or in NGINX Plus (an ACME client, a status API) are built into Angie itself. A module built for nginx is not a module for Angie: it must be built against Angie's source. *When you would pick it:* when the built-in features save you the modules.

A CDN or a cloud load balancer never loads a module of yours; what they offer instead is code in their own edge runtimes, closer to njs than to C.
