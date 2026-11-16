---
id: charsets-xslt-and-images
title: "Charset conversion, XSLT and image_filter"
summary: "Three filters that rewrite a body wholesale. The charset module converts single-byte charsets to and from UTF-8 with tables you write in charset_map; the XSLT module, loaded with load_module, turns XML into HTML with stylesheets, parameters and an entity file, and since 1.31.3 keeps external entities off; the image filter, loaded the same way, measures, resizes, crops and rotates JPEG, GIF, PNG and WebP with libgd. Make test files with Python, convert, transform and resize them, and see each filter's errors."
minutes: 45
objectives:
  - "Convert a single-byte charset to UTF-8 and back with `charset_map`, `source_charset` and `charset`, and read the errors for a missing or reversed table"
  - "Decide with `override_charset` whether proxied responses that already name a charset are converted"
  - "Load the XSLT module and transform XML with `xslt_stylesheet`, `xslt_param`, `xslt_string_param`, `xml_entities` and `xslt_types`, and keep `xml_external_entities` off for XML you do not trust"
  - "Load the image filter and use `image_filter` with `size`, `test`, `resize`, `crop` and `rotate`, and the buffer, interlace and transparency settings"
  - "Say what `image_filter_jpeg_quality`, `image_filter_webp_quality` and `image_filter_sharpen` do, and why on-the-fly resizing needs a whitelist and a cache"
sources:
  - title: "nginx: Module ngx_http_charset_module"
    url: https://nginx.org/en/docs/http/ngx_http_charset_module.html
  - title: "nginx: Module ngx_http_xslt_module"
    url: https://nginx.org/en/docs/http/ngx_http_xslt_module.html
  - title: "nginx: Module ngx_http_image_filter_module"
    url: https://nginx.org/en/docs/http/ngx_http_image_filter_module.html
  - title: "nginx source: src/http/modules/ngx_http_charset_filter_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_charset_filter_module.c
  - title: "nginx source: src/http/modules/ngx_http_xslt_filter_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_xslt_filter_module.c
  - title: "nginx source: src/http/modules/ngx_http_image_filter_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_image_filter_module.c
  - title: "nginx source: conf/koi-utf"
    url: https://github.com/nginx/nginx/blob/master/conf/koi-utf
resources:
  - title: "W3C: XSL Transformations (XSLT) Version 1.0"
    url: https://www.w3.org/TR/xslt-10/
    kind: spec
    note: "The language libxslt, and so nginx, runs."
  - title: "OWASP: XML External Entity Prevention Cheat Sheet"
    url: https://cheatsheetseries.owasp.org/cheatsheets/XML_External_Entity_Prevention_Cheat_Sheet.html
    kind: guide
    note: "Why external entities in untrusted XML read files they should not."
---

## Converting charsets

[[serving-static-content]] used the [charset module](https://nginx.org/en/docs/http/ngx_http_charset_module.html) to label text with `charset utf-8`. The same module can also "convert data from one charset to another, with some limitations: conversion is performed one way — from server to client, only single-byte charsets can be converted or single-byte charsets to/from UTF-8." It is for old content kept in ISO-8859-1, Windows-1251 or KOI8-R, served to browsers that expect UTF-8, without rewriting the files.

| Directive | Syntax | Default | Context |
| --- | --- | --- | --- |
| [`source_charset`](https://nginx.org/en/docs/http/ngx_http_charset_module.html#source_charset) | `source_charset charset;` | none | `http`, `server`, `location`, `if in location` |
| [`charset_map`](https://nginx.org/en/docs/http/ngx_http_charset_module.html#charset_map) | `charset_map charset1 charset2 { ... }` | none | `http` |
| [`override_charset`](https://nginx.org/en/docs/http/ngx_http_charset_module.html#override_charset) | `override_charset on \| off;` | `override_charset off;` | `http`, `server`, `location`, `if in location` |

`source_charset` "Defines the source charset of a response"; when `charset` names a different one, the body is converted, with the table a `charset_map` gives for the pair. Inside the block, each line maps a code of the first charset to a code of the second, in hexadecimal; "A reverse conversion table is built using the same data". Codes 00 to 7F are ASCII in all of them and need no line. "Missing characters in the range 80-FF are replaced with “?”", and "When converting from UTF-8, characters missing in a one-byte charset are replaced with “&#XXXX;”".

nginx's source has three full tables in `conf/`, `koi-win`, `koi-utf` and `win-utf`, for KOI8-R, Windows-1251 and UTF-8, each a few hundred lines such as `C0 D18E ; # small yu`. Ubuntu's package installs them in `/etc/nginx`; nginx.org's packages do not ([[installing-and-running]]), so a table is something you write. Two files, one in ISO-8859-1 made with `printf`'s octal escapes, one in UTF-8:

```console runnable
$ mkdir -p ~/lab/text; printf 'caf\351 na\357ve \374ber \277qu\351?\n' > ~/lab/text/latin1.txt; printf 'caf\303\251 \342\230\203\n' > ~/lab/text/utf8.txt; od -An -tx1 ~/lab/text/latin1.txt; od -An -tx1 ~/lab/text/utf8.txt
 63 61 66 e9 20 6e 61 ef 76 65 20 fc 62 65 72 20
 bf 71 75 e9 3f 0a
 63 61 66 c3 a9 20 e2 98 83 0a
```
<!-- capture: the bytes of the two files -->

`od -An -tx1` prints each byte in hexadecimal. In ISO-8859-1, é is one byte, `e9`; ï `ef`, ü `fc` and the inverted question mark ¿ `bf`. In UTF-8 the same é is two bytes, `c3 a9`, and the snowman ☃ three, `e2 98 83`.

```sh runnable
sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
charset_map iso-8859-1 utf-8 {
    E9  C3A9;    # e with acute
    EF  C3AF;    # i with diaeresis
    FC  C3BC;    # u with diaeresis
}

server {
    listen 80;
    server_name static.example.test;
    root /home/learner/lab/text;

    location /to-utf8/ {
        alias /home/learner/lab/text/;
        source_charset iso-8859-1;
        charset        utf-8;
    }

    location /to-latin1/ {
        alias /home/learner/lab/text/;
        source_charset utf-8;
        charset        iso-8859-1;
    }

    location /labelled/ {
        alias /home/learner/lab/text/;
        charset iso-8859-1;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test/to-utf8/latin1.txt)" = 200 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in latin1.txt to-utf8/latin1.txt to-latin1/utf8.txt; do echo "== $p: $(curl -sS -m 10 -o /dev/null -w '%{content_type}' http://static.example.test/$p)"; curl -sS -m 10 http://static.example.test/$p | od -An -tx1; done; curl -sS -m 10 http://static.example.test/to-utf8/latin1.txt
== latin1.txt: text/plain
 63 61 66 e9 20 6e 61 ef 76 65 20 fc 62 65 72 20
 bf 71 75 e9 3f 0a
== to-utf8/latin1.txt: text/plain; charset=utf-8
 63 61 66 c3 a9 20 6e 61 c3 af 76 65 20 c3 bc 62
 65 72 20 3f 71 75 c3 a9 3f 0a
== to-latin1/utf8.txt: text/plain; charset=iso-8859-1
 63 61 66 e9 20 26 23 39 37 33 31 3b 0a
café naïve über ?qué?
```
<!-- capture: the three types and byte dumps, and the converted line as the terminal shows it -->

- **`latin1.txt`**, served plainly, goes out as it is on disk, with no charset in its type: a browser has to guess, and usually guesses wrong.
- **`to-utf8/`**: each mapped byte became its two UTF-8 bytes, `e9` to `c3 a9` and so on, and the label says `charset=utf-8`. **`bf`**, the ¿, has no line in the table and became `3f`, a `?`. The terminal, which speaks UTF-8, prints the line correctly.
- **`to-latin1/`** ran the same table backwards: é went back to `e9`, and the snowman, which ISO-8859-1 does not have, became the decimal character reference **`&#9731;`** (`26 23 39 37 33 31 3b`), which a browser displays as ☃.

A conversion to or from UTF-8 changes the length, so nginx drops `Content-Length` and sends chunked; one between two single-byte charsets keeps it. The module skips a response with a `Content-Encoding`, the compressed-back-end trap of the third lesson again. It had two buffer overread fixes in 2026, both "while handling a specially sent response with decoding from UTF-8 via the "charset_map" directive": CVE-2026-42934 in 1.31.0 and CVE-2026-48142 in 1.31.2.

The configuration is checked when nginx reads it:

```console runnable
$ printf 'charset_map utf-8 iso-8859-2 { }\n' | sudo tee /etc/nginx/conf.d/bad.conf > /dev/null; sudo nginx -t 2>&1 | head -n 1; printf 'server { listen 80; server_name bad.example.test; source_charset windows-1252; charset utf-8; }\n' | sudo tee /etc/nginx/conf.d/bad.conf > /dev/null; sudo nginx -t 2>&1 | head -n 1; sudo rm /etc/nginx/conf.d/bad.conf
nginx: [emerg] "charset_map" with "utf-8" charset should be given in the second column in /etc/nginx/conf.d/bad.conf:1
nginx: [emerg] no "charset_map" between the charsets "windows-1252" and "utf-8"
```
<!-- capture: the two emerg lines -->

UTF-8 can only be the second charset of a map, and every pair of `source_charset` and `charset` that the configuration names needs a map between them. When `charset` takes a variable, `charset $charset;`, every value it can have must appear in a `charset_map`, `charset` or `source_charset` somewhere; for a charset you only label and never convert, the docs' trick is an empty "fictitious conversion table" such as `charset_map iso-8859-5 _ { }`.

### Proxied responses that already name a charset

`/labelled/` above only labels: with `charset` and no `source_charset`, there is nothing to convert from. It makes a good stand-in for an application that sends ISO-8859-1 and says so. A front server proxies it twice:

```sh runnable
sudo tee /etc/nginx/conf.d/front.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name www.example.test;

    location /keep/ {
        proxy_pass       http://127.0.0.1/labelled/;
        proxy_set_header Host static.example.test;
        charset          utf-8;
    }

    location /convert/ {
        proxy_pass       http://127.0.0.1/labelled/;
        proxy_set_header Host static.example.test;
        charset          utf-8;
        override_charset on;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://www.example.test/convert/latin1.txt)" = 200 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in keep convert; do echo "== $p: $(curl -sS -m 10 -o /dev/null -w '%{content_type}' http://www.example.test/$p/latin1.txt)"; curl -sS -m 10 http://www.example.test/$p/latin1.txt | od -An -tx1 | head -n 1; done
== keep: text/plain; charset=iso-8859-1
 63 61 66 e9 20 6e 61 ef 76 65 20 fc 62 65 72 20
== convert: text/plain; charset=utf-8
 63 61 66 c3 a9 20 6e 61 c3 af 76 65 20 c3 bc 62
```
<!-- capture: kept as ISO-8859-1, then converted to UTF-8 -->

`override_charset` "Determines whether a conversion should be performed for answers received from a proxied or a FastCGI/uwsgi/SCGI/gRPC server when the answers already carry a charset in the “Content-Type” response header field". Off, the default, nginx trusts the application's label and leaves the body alone; on, "a charset specified in the received response is used as a source charset", and the body is converted to `charset`. In a subrequest, an SSI include for instance, the conversion to the main request's charset always happens. An application can also choose the charset of its answer with an `X-Accel-Charset` response header, which `proxy_ignore_headers` can switch off.

## XSLT

The [XSLT module](https://nginx.org/en/docs/http/ngx_http_xslt_module.html) (0.7.8) "is a filter that transforms XML responses using one or more XSLT stylesheets", with libxml2 and libxslt. Its package is installed but not loaded, so the first step is a `load_module` line, which must be in the main context, at the top of `nginx.conf`:

```console runnable
$ sudo sed -i '1i load_module modules/ngx_http_xslt_filter_module.so;' /etc/nginx/nginx.conf; head -n 2 /etc/nginx/nginx.conf; sudo nginx -t
load_module modules/ngx_http_xslt_filter_module.so;

nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```
<!-- capture: the new first line and a successful test -->

| Directive | Syntax | Default | Context |
| --- | --- | --- | --- |
| [`xslt_stylesheet`](https://nginx.org/en/docs/http/ngx_http_xslt_module.html#xslt_stylesheet) | `xslt_stylesheet stylesheet [parameter=value ...];` | none | `location` |
| [`xslt_param`](https://nginx.org/en/docs/http/ngx_http_xslt_module.html#xslt_param) | `xslt_param parameter value;` | none | `http`, `server`, `location` |
| [`xslt_string_param`](https://nginx.org/en/docs/http/ngx_http_xslt_module.html#xslt_string_param) | `xslt_string_param parameter value;` | none | `http`, `server`, `location` |
| [`xml_entities`](https://nginx.org/en/docs/http/ngx_http_xslt_module.html#xml_entities) | `xml_entities path;` | none | `http`, `server`, `location` |
| [`xml_external_entities`](https://nginx.org/en/docs/http/ngx_http_xslt_module.html#xml_external_entities) | `xml_external_entities on \| off;` | `xml_external_entities off;` | `http`, `server`, `location` |
| [`xslt_types`](https://nginx.org/en/docs/http/ngx_http_xslt_module.html#xslt_types) | `xslt_types mime-type ...;` | `xslt_types text/xml;` | `http`, `server`, `location` |
| [`xslt_last_modified`](https://nginx.org/en/docs/http/ngx_http_xslt_module.html#xslt_last_modified) | `xslt_last_modified on \| off;` | `xslt_last_modified off;` | `http`, `server`, `location` |

A catalogue in XML that uses the HTML entity `&nbsp;`, which XML does not define, a file declaring it, and a stylesheet that makes a page of it. The DTD holds a `!`, hence `set +H`:

```sh runnable
set +H
mkdir -p ~/lab/xml
tee ~/lab/xml/catalog.xml > /dev/null <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<catalog>
  <item sku="A1" price="2.50">Green tea</item>
  <item sku="B2" price="4.00">Coffee&nbsp;beans</item>
</catalog>
EOF
tee ~/lab/xml/entities.dtd > /dev/null <<'EOF'
<!ENTITY nbsp "&#xa0;">
EOF
tee ~/lab/xml/catalog.xslt > /dev/null <<'EOF'
<?xml version="1.0"?>
<xsl:stylesheet version="1.0" xmlns:xsl="http://www.w3.org/1999/XSL/Transform">
<xsl:output method="html"/>
<xsl:param name="title" select="'Catalog'"/>
<xsl:param name="currency"/>
<xsl:template match="/catalog">
<html><body>
<h1><xsl:value-of select="$title"/></h1>
<ul><xsl:for-each select="item"><li><xsl:value-of select="."/>: <xsl:value-of select="@price"/><xsl:text> </xsl:text><xsl:value-of select="$currency"/></li></xsl:for-each></ul>
<p>Items: <xsl:value-of select="count(item)"/></p>
</body></html>
</xsl:template>
</xsl:stylesheet>
EOF
sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name static.example.test;
    root /home/learner/lab/xml;

    location /raw/ {
        alias /home/learner/lab/xml/;
        xslt_stylesheet /home/learner/lab/xml/catalog.xslt;
    }

    location /catalog/ {
        alias /home/learner/lab/xml/;
        xml_entities      /home/learner/lab/xml/entities.dtd;
        xslt_stylesheet   /home/learner/lab/xml/catalog.xslt;
        xslt_string_param title "Price list";
        xslt_string_param currency EUR;
    }

    location /xpath/ {
        alias /home/learner/lab/xml/;
        xml_entities    /home/learner/lab/xml/entities.dtd;
        xslt_stylesheet /home/learner/lab/xml/catalog.xslt;
        xslt_param      title "concat('Items: ', count(/catalog/item))";
        xslt_param      currency EUR;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test/catalog/catalog.xml)" = 200 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in raw catalog xpath; do echo "== $p: $(curl -sS -m 10 -o /dev/null -w '%{http_code} %{content_type}' http://static.example.test/$p/catalog.xml)"; curl -sS -m 10 http://static.example.test/$p/catalog.xml | grep -o -E '<h1>[^<]*</h1>|<li>[^<]*</li>|Items: [0-9]+'; done; grep -o -E 'libxml2 error: "[^"]*"|not well formed XML document' /var/log/nginx/error.log | tail -n 2
== raw: 500 text/html
== catalog: 200 text/html
<h1>Price list</h1>
<li>Green tea: 2.50 EUR</li>
<li>Coffee&nbsp;beans: 4.00 EUR</li>
Items: 2
== xpath: 200 text/html
<h1>Items: 2</h1>
<li>Green tea: 2.50 </li>
<li>Coffee&nbsp;beans: 4.00 </li>
Items: 2
libxml2 error: "Entity 'nbsp' not defined"
not well formed XML document
```
<!-- capture: the 500 for raw, the two transformed pages, and the two error lines; how libxslt writes the no-break space in HTML output, &nbsp; or the raw character, is libxslt's choice -->

- **`/raw/`**: XML has five entities of its own (`&lt;`, `&gt;`, `&amp;`, `&quot;`, `&apos;`), so `&nbsp;` is an error, the document is not well formed, and the filter answers **500**. The error log has libxml2's message and the module's.
- **`/catalog/`**: **`xml_entities`** names "the DTD file that declares character entities", "compiled at the configuration stage". nginx ignores any DTD the document itself points to and uses this file instead, so it should only declare entities. The page came out as HTML, and nginx changed the type: "If the transformation result is an HTML response, its MIME type is changed to “text/html”." `xsl:output method="html"` made it HTML.
- **`xslt_string_param`** (1.1.18) passed `Price list` and `EUR` as plain strings to the stylesheet's `title` and `currency` parameters.
- **`/xpath/`**: **`xslt_param`** (1.1.18) treats its value "as an XPath expression": the title became the result of `concat()` and `count()`, `Items: 2`, but `EUR` as XPath means "child elements named EUR", of which there are none, so the currency came out empty. Use `xslt_string_param` for text, or quote it inside the expression, `"'EUR'"`.

Both kinds of parameter take variables, `xslt_string_param q $arg_q;` for instance, and are inherited only by levels that set none of either kind. Parameters can also go on the `xslt_stylesheet` line itself, `param=value`, several joined with `:` ("If a parameter includes the “:” character, it should be escaped as “%3A”"), and a location can list several stylesheets, "applied sequentially in the specified order". Stylesheets are compiled when the configuration loads, so an error in one fails `nginx -t`.

**`xslt_types`** adds types to `text/xml`, the type nginx's `mime.types` gives `.xml` files and `autoindex_format xml` gives directory listings, which the task below turns into HTML. **`xslt_last_modified`** (1.5.1) keeps `Last-Modified`, which the filter otherwise removes because the result "may contain dynamically generated elements".

### External entities

An XML document can declare an entity whose text is a file: `<!ENTITY secret SYSTEM "file:///...">`. If the server expands it, anyone who can get XML in front of the filter can read the files the worker can read: the attack known as XXE. In 1.31.3 nginx changed the default: "loading of external entities is now disabled in the ngx_http_xslt_filter_module", and added **`xml_external_entities`**, which "Enables or disables loading of external entities declared in the internal DTD subset of the processed XML. Only loading of file-based external entities is supported."

```sh runnable
set +H
echo 'top secret' > ~/lab/xml/secret.txt
tee ~/lab/xml/xxe.xml > /dev/null <<'EOF'
<?xml version="1.0"?>
<!DOCTYPE catalog [
<!ENTITY secret SYSTEM "file:///home/learner/lab/xml/secret.txt">
]>
<catalog>
  <item sku="X" price="0">&secret;</item>
</catalog>
EOF
sudo sed -i 's|^    location /xpath/ {|    location /trusted/ {\n        alias /home/learner/lab/xml/;\n        xml_external_entities on;\n        xslt_stylesheet /home/learner/lab/xml/catalog.xslt;\n    }\n\n    location /xpath/ {|' /etc/nginx/conf.d/static.conf
grep -n -A4 'location /trusted/' /etc/nginx/conf.d/static.conf
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test/trusted/xxe.xml)" = 200 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in catalog trusted; do echo "== $p"; curl -sS -m 10 http://static.example.test/$p/xxe.xml | tr -d '\n' | grep -o -E '<li>[^<]*</li>'; done; grep -o 'xslt filter external entity ignored.*' /var/log/nginx/error.log | tail -n 1 | cut -d, -f1
== catalog
<li>: 0 EUR</li>
== trusted
<li>top secret: 0 </li>
xslt filter external entity ignored: "secret" "" "file:///home/learner/lab/xml/secret.txt"
```
<!-- capture: the entity empty with the default, the file's text with it on (tr removed the file's newline), and the warning line -->

With the default, the entity's system identifier is dropped, the entity is empty, and a **warn** line names what was ignored. With `on`, the worker read the file into the page. The docs' advice: "To prevent reading arbitrary local files accessible to the worker process, it is recommended to enable external entities only when the processed XML is trusted." Before 1.31.3 the filter loaded them; an upgrade from an older nginx changes the output of XML that relies on them.

## image_filter

The [image filter](https://nginx.org/en/docs/http/ngx_http_image_filter_module.html) (0.7.54) "transforms images in JPEG, GIF, PNG, and WebP formats" with libgd; WebP since 1.11.6, if libgd was built with it. Every transformation decodes the whole picture into memory and encodes a new one, in the worker, on every request. Load it like the XSLT module:

```console runnable
$ sudo sed -i '1i load_module modules/ngx_http_image_filter_module.so;' /etc/nginx/nginx.conf; head -n 3 /etc/nginx/nginx.conf
load_module modules/ngx_http_image_filter_module.so;
load_module modules/ngx_http_xslt_filter_module.so;

```
<!-- capture: the two load_module lines on top -->

| Directive | Syntax | Default | Context |
| --- | --- | --- | --- |
| [`image_filter`](https://nginx.org/en/docs/http/ngx_http_image_filter_module.html#image_filter) | `image_filter off \| test \| size \| rotate 90\|180\|270 \| resize width height \| crop width height;` | `image_filter off;` | `location` |
| [`image_filter_buffer`](https://nginx.org/en/docs/http/ngx_http_image_filter_module.html#image_filter_buffer) | `image_filter_buffer size;` | `image_filter_buffer 1M;` | `http`, `server`, `location` |
| [`image_filter_interlace`](https://nginx.org/en/docs/http/ngx_http_image_filter_module.html#image_filter_interlace) | `image_filter_interlace on \| off;` | `image_filter_interlace off;` | `http`, `server`, `location` |
| [`image_filter_transparency`](https://nginx.org/en/docs/http/ngx_http_image_filter_module.html#image_filter_transparency) | `image_filter_transparency on \| off;` | `image_filter_transparency on;` | `http`, `server`, `location` |
| [`image_filter_jpeg_quality`](https://nginx.org/en/docs/http/ngx_http_image_filter_module.html#image_filter_jpeg_quality) | `image_filter_jpeg_quality quality;` | `image_filter_jpeg_quality 75;` | `http`, `server`, `location` |
| [`image_filter_webp_quality`](https://nginx.org/en/docs/http/ngx_http_image_filter_module.html#image_filter_webp_quality) | `image_filter_webp_quality quality;` | `image_filter_webp_quality 80;` | `http`, `server`, `location` |
| [`image_filter_sharpen`](https://nginx.org/en/docs/http/ngx_http_image_filter_module.html#image_filter_sharpen) | `image_filter_sharpen percent;` | `image_filter_sharpen 0;` | `http`, `server`, `location` |

### Test pictures from Python

The node has no image tools, but PNG is simple enough for Python's standard library to write: a signature, an `IHDR` chunk with the size and colour type, the pixels compressed with zlib in `IDAT`, and `IEND`. A script that writes a 400 by 300 truecolour photo and a 200 by 200 palette badge whose white is transparent, and another that reads a PNG's header and lists its chunks:

```sh runnable
mkdir -p ~/lab/img
tee ~/lab/mkpng.py > /dev/null <<'EOF'
import struct, sys, zlib

def chunk(kind, data):
    return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data))

def png(width, height, color_type, rows, extra=b''):
    header = struct.pack('>IIBBBBB', width, height, 8, color_type, 0, 0, 0)
    raw = b''.join(b'\0' + row for row in rows)
    return (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', header) + extra
            + chunk(b'IDAT', zlib.compress(raw, 9)) + chunk(b'IEND', b''))

folder = sys.argv[1]
w, h = 400, 300
rows = [bytes(v for x in range(w) for v in (x * 255 // w, y * 255 // h, 128)) for y in range(h)]
open(folder + '/photo.png', 'wb').write(png(w, h, 2, rows))
palette = chunk(b'PLTE', bytes((255, 255, 255, 0, 0, 255))) + chunk(b'tRNS', bytes((0,)))
rows = [bytes(1 if (x - 100) ** 2 + (y - 100) ** 2 < 80 ** 2 else 0 for x in range(200)) for y in range(200)]
open(folder + '/badge.png', 'wb').write(png(200, 200, 3, rows, palette))
EOF
tee ~/lab/pnginfo.py > /dev/null <<'EOF'
import struct, sys

data = sys.stdin.buffer.read()
if not data.startswith(b'\x89PNG\r\n\x1a\n'):
    print('not a PNG:', data[:16])
    sys.exit()
w, h, depth, color, _, _, interlace = struct.unpack('>IIBBBBB', data[16:29])
kinds, pos = [], 8
while pos + 8 <= len(data):
    n, kind = struct.unpack('>I4s', data[pos:pos + 8])
    if kind.decode() not in kinds:
        kinds.append(kind.decode())
    pos += 12 + n
names = {0: 'grey', 2: 'truecolour', 3: 'palette', 4: 'grey+alpha', 6: 'truecolour+alpha'}
print('%dx%d' % (w, h), names[color], 'interlaced' if interlace else 'not interlaced', ' '.join(kinds), len(data), 'bytes')
EOF
python3 ~/lab/mkpng.py ~/lab/img
echo 'not a picture' > ~/lab/img/notes.txt
for f in photo badge; do python3 ~/lab/pnginfo.py < ~/lab/img/$f.png; done
```

The last line prints:

```
400x300 truecolour not interlaced IHDR IDAT IEND 123089 bytes
200x200 palette not interlaced IHDR PLTE tRNS IDAT IEND 474 bytes
```
<!-- capture: the two lines the script printed -->

The photo is 123 KB because the script does not use PNG's row filters, which is fine for a test. In the badge, `PLTE` holds two colours, white and blue, and `tRNS` makes colour 0 transparent.

### Measuring and transforming

```sh runnable
sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name static.example.test;
    root /home/learner/lab/img;

    location /size/   { alias /home/learner/lab/img/; image_filter size; }
    location /check/  { alias /home/learner/lab/img/; image_filter test; }
    location /small/  { alias /home/learner/lab/img/; image_filter resize 150 100; }
    location /square/ { alias /home/learner/lab/img/; image_filter crop 100 100; }
    location /turned/ { alias /home/learner/lab/img/; image_filter resize 150 100; image_filter rotate 90; }
    location /wide/   { alias /home/learner/lab/img/; image_filter resize 200 -; }

    location /tight/ {
        alias /home/learner/lab/img/;
        image_filter        resize 150 100;
        image_filter_buffer 100k;
        error_page          415 = /empty.gif;
    }

    location = /empty.gif { empty_gif; }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test/size/photo.png)" = 200 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://static.example.test/size/photo.png; curl -sS -m 10 http://static.example.test/size/notes.txt; for p in check/notes.txt check/photo.png tight/photo.png; do echo "$p $(curl -sS -m 10 -o /dev/null -w '%{http_code} %{content_type} %{size_download}' http://static.example.test/$p)"; done; for p in small square turned wide; do printf '%-7s ' $p; curl -sS -m 10 http://static.example.test/$p/photo.png | python3 ~/lab/pnginfo.py; done
{ "img" : { "width": 400, "height": 300, "type": "png" } }
{}
check/notes.txt 415 text/html 179
check/photo.png 200 image/png 123089
tight/photo.png 200 image/gif 43
small   133x100 truecolour+alpha not interlaced IHDR IDAT IEND 16874 bytes
square  100x100 truecolour+alpha not interlaced IHDR IDAT IEND 13010 bytes
turned  100x133 truecolour+alpha not interlaced IHDR IDAT IEND 16869 bytes
wide    200x150 truecolour+alpha not interlaced IHDR IDAT IEND 31640 bytes
```
<!-- capture: the JSON, the empty JSON, the three status lines, and the four transformed pictures; the byte counts are libgd's -->

- **`size`** "outputs information about images in a JSON format", and `{}` for something that is not a picture.
- **`test`** passes pictures through untouched and answers **415** (Unsupported Media Type) for anything else.
- **`resize 150 100`** "proportionally reduces an image to the specified sizes": 400 by 300 into a 150 by 100 box gives 133 by 100, the source's integer arithmetic. A picture already smaller than the box is sent as it is; the filter never enlarges.
- **`crop 100 100`** reduces to the larger side and "crops extraneous edges by another side": exactly 100 by 100.
- **`rotate 90`** after **`resize`** turned the 133 by 100 picture "counter-clockwise" into 100 by 133; with `resize`, "the rotation happens after reduction", with `crop` before.
- **`resize 200 -`**: `-` means "any", so only the width counts: 200 by 150.
- **`image_filter_buffer 100k`**: the photo is 123 KB, over the buffer, so the filter gave up with 415, and **`error_page 415 = /empty.gif`** answered with nginx's 43-byte transparent pixel instead, the docs' own pattern.

The results are truecolour with an alpha channel: libgd works in truecolour and keeps the alpha, and writes the picture back in its input format, so a PNG stays a PNG and a JPEG a JPEG.

### Interlacing and transparency

```sh runnable
sudo sed -i 's|^    location = /empty.gif { empty_gif; }|    location = /empty.gif { empty_gif; }\n\n    location /interlaced/ { alias /home/learner/lab/img/; image_filter resize 150 100; image_filter_interlace on; }\n    location /opaque/     { alias /home/learner/lab/img/; image_filter resize 100 100; image_filter_transparency off; }\n    location /badge/      { alias /home/learner/lab/img/; image_filter resize 100 100; }|' /etc/nginx/conf.d/static.conf
grep -n -E 'location /(interlaced|opaque|badge)/' /etc/nginx/conf.d/static.conf
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test/opaque/badge.png)" = 200 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in interlaced/photo.png badge/badge.png opaque/badge.png; do printf '%-20s ' $p; curl -sS -m 10 http://static.example.test/$p | python3 ~/lab/pnginfo.py; done
interlaced/photo.png 133x100 truecolour+alpha interlaced IHDR IDAT IEND 19544 bytes
badge/badge.png      100x100 palette not interlaced IHDR PLTE tRNS IDAT IEND 380 bytes
opaque/badge.png     100x100 palette not interlaced IHDR PLTE IDAT IEND 371 bytes
```
<!-- capture: the interlace flag, and tRNS kept by default and gone with transparency off; sizes are libgd's -->

- **`image_filter_interlace on`** (1.3.15) writes interlaced pictures: Adam7 for PNG, "“progressive JPEG” format" for JPEG, so a slow connection shows a coarse version first.
- **`image_filter_transparency`**, on by default, "Defines whether transparency should be preserved when transforming GIF images or PNG images with colors specified by a palette". Kept, the resized badge still has its `tRNS`; off, it is gone and the white is opaque: "The loss of transparency results in images of a better quality", because libgd can blend edges freely. "The alpha channel transparency in PNG is always preserved."

### Quality, sharpening, and the formats this node cannot make

**`image_filter_jpeg_quality`** (1 to 100, default 75; "The maximum recommended value is 95") and **`image_filter_webp_quality`** (1.11.6, default 80) set how a transformed JPEG or WebP is encoded: lower means smaller and worse. **`image_filter_sharpen`** sharpens the result by a percentage, which "can exceed 100"; 0 is off. All three take variables. Python's standard library cannot encode JPEG or WebP, and this node has no image tools, so these three are read here rather than run: with a JPEG, `image_filter_jpeg_quality 60;` would make each thumbnail noticeably smaller than the default 75.

### Resizing on demand, safely

`resize`, `crop` and `rotate` take variables, which invites `image_filter resize $arg_w $arg_h;`. Every distinct size is a fresh decode and encode in a worker, so a client asking for thousands of sizes keeps the CPUs busy for free. Map the request to a few allowed sizes, and keep the results in a cache in front, so each size is computed once:

```nginx
map $arg_w $thumb_width {
    default  150;
    300      300;
    600      600;
}

location /thumbs/ {
    alias        /srv/pictures/;
    image_filter resize $thumb_width -;
}
```

A common layout puts the filter in an internal server on a loopback port and a `proxy_cache` in front of it ([[proxy-caching]]); a CDN in front does the same job.

```mistakes
- **Converting without a table.** nginx.org's packages ship no `koi-utf` or `win-utf`; write the `charset_map` the pair needs, UTF-8 in the second column.
- **Expecting `charset` to convert a proxied answer that names its charset.** That needs `override_charset on`.
- **`xslt_param` for text.** Its value is XPath; plain words select elements and come out empty. Use `xslt_string_param`.
- **HTML entities in XML.** `&nbsp;` makes the document not well formed and the filter answers 500; declare the entities with `xml_entities`.
- **`xml_external_entities on` for XML a client can influence.** That is XXE: the worker reads local files into the page.
- **Sizes straight from the query string.** Each one costs a full decode and encode; whitelist with a `map` and cache the results.
- **A `load_module` line inside `http`.** It belongs at the top of `nginx.conf`, in the main context.
```

## Practice

```quiz
id: cxi-missing
question: "A `charset_map iso-8859-1 utf-8` maps only E9. A file in ISO-8859-1 contains the byte F1 (ñ). What does a client receive for it, with source_charset iso-8859-1 and charset utf-8?"
options:
  - "The byte F1 unchanged"
  - text: "A question mark"
    correct: true
  - "&#241;"
  - "An error and a 500"
explain: "Missing characters in the range 80-FF become ?; &#NNNN; is for characters missing when converting from UTF-8."
```

```quiz
id: cxi-override
question: "An application sends `Content-Type: text/html; charset=iso-8859-1`, and the proxying location has `charset utf-8;`. What does nginx do by default?"
options:
  - "Converts the body to UTF-8"
  - text: "Leaves the body and its iso-8859-1 label alone"
    correct: true
  - "Relabels it utf-8 without converting"
  - "Fails the configuration test"
explain: "override_charset on makes nginx convert answers that already carry a charset."
```

```quiz
id: cxi-xpath
question: "A location has `xslt_param currency EUR;`. The stylesheet prints `$currency`. What appears?"
options:
  - "EUR"
  - text: "Nothing: EUR is read as an XPath expression selecting elements named EUR"
    correct: true
  - "$currency"
  - "An error at nginx -t"
explain: "xslt_string_param currency EUR; passes the string."
```

```quiz
id: cxi-xxe
question: "Since 1.31.3, what happens to `<!ENTITY s SYSTEM \"file:///etc/passwd\">` in XML that the XSLT filter processes, with default settings?"
options:
  - "The file's content is inserted"
  - text: "The entity is left empty and a warning is logged"
    correct: true
  - "The request fails with 500"
  - "nginx refuses to start"
explain: "xml_external_entities on would load it; keep it off for XML you do not trust."
```

```quiz
id: cxi-resize
question: "`image_filter resize 150 100;` and a 120 by 80 picture. What is sent?"
options:
  - "A 150 by 100 picture, enlarged"
  - text: "The picture as it is: it already fits"
    correct: true
  - "A 415 error"
  - "A 100 by 67 picture"
explain: "resize only reduces, proportionally, to fit the box."
```

```task
id: cxi-latin1
title: Old menus in UTF-8
goal: |
  `admin.example.test` serves `/home/learner/lab/menus`, where `menu.html` is written in ISO-8859-1 and reads "Café crème brûlée". Change `/etc/nginx/conf.d/admin.conf` so that it reaches clients converted to UTF-8, labelled `text/html; charset=utf-8`, with a `charset_map` of your own (nginx.org's packages ship none). The setup removes the lesson's `static.conf` and `front.conf`, whose map for the same pair would clash with yours. The three characters outside ASCII are é (E9 in ISO-8859-1, C3 A9 in UTF-8), è (E8, C3 A8) and û (FB, C3 BB). Do not change the file. Test and reload.
setup: |
  sudo rm -f /etc/nginx/conf.d/static.conf /etc/nginx/conf.d/front.conf
  mkdir -p /home/learner/lab/menus
  printf 'Caf\351 cr\350me br\373l\351e\n' > /home/learner/lab/menus/menu.html
  sudo tee /etc/nginx/conf.d/admin.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name admin.example.test;
      root /home/learner/lab/menus;
  }
  EOF
  sudo nginx -t 2>/dev/null && sudo nginx -s reload
hints:
  - "`charset_map iso-8859-1 utf-8 { E9 C3A9; E8 C3A8; FB C3BB; }` goes outside the server: its context is `http`."
  - "`source_charset iso-8859-1;` and `charset utf-8;` in the server."
checks:
  - name: The menu is labelled UTF-8
    run: curl -sS -m 10 -o /dev/null -w '%{content_type}' http://admin.example.test/menu.html 2>&1
    expect: text/html; charset=utf-8
    within: 30
  - name: The text is valid UTF-8 with the right characters
    run: curl -sS -m 10 http://admin.example.test/menu.html 2>&1 | python3 -c 'import sys; print(sys.stdin.buffer.read().decode("utf-8").strip().encode("ascii", "xmlcharrefreplace").decode())' 2>&1
    expect: Caf&#233; cr&#232;me br&#251;l&#233;e
  - name: The file on disk is still ISO-8859-1
    run: od -An -tx1 /home/learner/lab/menus/menu.html | tr -d ' \n'
    expect: 436166e9206372e86d65206272fb6ce9650a
solution: |
  sudo tee /etc/nginx/conf.d/admin.conf > /dev/null <<'EOF'
  charset_map iso-8859-1 utf-8 {
      E9  C3A9;
      E8  C3A8;
      FB  C3BB;
  }

  server {
      listen 80;
      server_name admin.example.test;
      root /home/learner/lab/menus;
      source_charset iso-8859-1;
      charset        utf-8;
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: cxi-thumbs
title: Thumbnails on the fly
goal: |
  `static.example.test` serves `/home/learner/lab/gallery`, which holds `photo.png` (400 by 300) and `readme.txt`. Add a location so that `/thumbs/NAME` is the file `NAME` from the gallery reduced to fit a 100 by 100 box with `image_filter`, and anything that is not a picture is refused with 415. `/photo.png` itself must stay the original. Load the image filter module, test and reload.
setup: |
  mkdir -p /home/learner/lab/gallery
  printf '%s\n' 'import struct, zlib' 'def chunk(k, d): return struct.pack(">I", len(d)) + k + d + struct.pack(">I", zlib.crc32(k + d))' 'rows = b"".join(b"\0" + bytes(v for x in range(400) for v in (x * 255 // 400, y * 255 // 300, 128)) for y in range(300))' 'open("/home/learner/lab/gallery/photo.png", "wb").write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 400, 300, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows, 9)) + chunk(b"IEND", b""))' > /home/learner/lab/.mkphoto.py
  python3 /home/learner/lab/.mkphoto.py
  rm -f /home/learner/lab/.mkphoto.py
  echo 'Pictures of the lab.' > /home/learner/lab/gallery/readme.txt
  sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name static.example.test;
      root /home/learner/lab/gallery;
  }
  EOF
  sudo nginx -t 2>/dev/null && sudo nginx -s reload
hints:
  - "`sudo sed -i '1i load_module modules/ngx_http_image_filter_module.so;' /etc/nginx/nginx.conf`, unless the line is already there."
  - "`location /thumbs/ { alias /home/learner/lab/gallery/; image_filter resize 100 100; }`: a failed resize answers 415."
checks:
  - name: /thumbs/photo.png is a 100 by 75 PNG
    run: |
      curl -sS -m 10 http://static.example.test/thumbs/photo.png 2>&1 | python3 -c 'import sys, struct; d = sys.stdin.buffer.read(); print("%dx%d" % struct.unpack(">II", d[16:24]) if d[:4] == b"\x89PNG" else "not a PNG")' 2>&1
    expect: 100x75
    within: 30
  - name: /thumbs/readme.txt is refused with 415
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test/thumbs/readme.txt 2>&1
    expect: "415"
  - name: /photo.png is still the 400 by 300 original
    run: |
      curl -sS -m 10 http://static.example.test/photo.png 2>&1 | python3 -c 'import sys, struct; d = sys.stdin.buffer.read(); print("%dx%d" % struct.unpack(">II", d[16:24]) if d[:4] == b"\x89PNG" else "not a PNG")' 2>&1
    expect: 400x300
solution: |
  grep -q 'ngx_http_image_filter_module.so' /etc/nginx/nginx.conf || sudo sed -i '1i load_module modules/ngx_http_image_filter_module.so;' /etc/nginx/nginx.conf
  sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name static.example.test;
      root /home/learner/lab/gallery;

      location /thumbs/ {
          alias        /home/learner/lab/gallery/;
          image_filter resize 100 100;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
