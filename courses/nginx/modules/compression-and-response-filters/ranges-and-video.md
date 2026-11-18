---
id: ranges-and-video
title: "Range requests, MP4 and FLV"
summary: "A client can ask for part of a response with a Range header: nginx answers 206 with one part or a multipart body, 416 when the range is outside the file, and the whole file when If-Range says it changed. Limit ranges with max_ranges, force them for proxied answers with proxy_force_ranges and its three siblings, make an MP4 with Python and seek inside it with the mp4 module's start, end and key frames, serve FLV from a byte offset, see what NGINX Plus's HLS and F4F modules add, and compare compression and body filtering across Apache httpd, HAProxy, Caddy, Traefik, Envoy and the CDNs."
minutes: 45
objectives:
  - "Read a 206 answer and its `Content-Range`, a multipart range answer, a 416, and what `If-Range` does"
  - "Limit or switch off ranges with `max_ranges`, and say which responses never get ranges"
  - "Let nginx cut ranges out of proxied answers with `proxy_force_ranges`, `fastcgi_force_ranges`, `uwsgi_force_ranges` and `scgi_force_ranges`"
  - "Seek inside an MP4 with `mp4`, `start` and `end`, start at a key frame with `mp4_start_key_frame`, and size `mp4_buffer_size` and `mp4_max_buffer_size`"
  - "Serve FLV from an offset with `flv`, and name the NGINX Plus-only `mp4_limit_rate`, `mp4_limit_rate_after`, HLS and F4F directives with their open-source alternatives"
  - "Compare compression and body filtering in Apache httpd, HAProxy, Caddy, Traefik, Envoy and the CDNs"
sources:
  - title: "nginx: max_ranges"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#max_ranges
  - title: "nginx: proxy_force_ranges"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_force_ranges
  - title: "nginx: fastcgi_force_ranges"
    url: https://nginx.org/en/docs/http/ngx_http_fastcgi_module.html#fastcgi_force_ranges
  - title: "nginx: uwsgi_force_ranges"
    url: https://nginx.org/en/docs/http/ngx_http_uwsgi_module.html#uwsgi_force_ranges
  - title: "nginx: scgi_force_ranges"
    url: https://nginx.org/en/docs/http/ngx_http_scgi_module.html#scgi_force_ranges
  - title: "nginx: Module ngx_http_mp4_module"
    url: https://nginx.org/en/docs/http/ngx_http_mp4_module.html
  - title: "nginx: Module ngx_http_flv_module"
    url: https://nginx.org/en/docs/http/ngx_http_flv_module.html
  - title: "nginx: Module ngx_http_hls_module (NGINX Plus)"
    url: https://nginx.org/en/docs/http/ngx_http_hls_module.html
  - title: "nginx: Module ngx_http_f4f_module (NGINX Plus)"
    url: https://nginx.org/en/docs/http/ngx_http_f4f_module.html
  - title: "nginx source: src/http/modules/ngx_http_range_filter_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_range_filter_module.c
  - title: "nginx source: src/http/modules/ngx_http_mp4_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_mp4_module.c
  - title: "RFC 9110: HTTP Semantics, Range Requests"
    url: https://www.rfc-editor.org/rfc/rfc9110.html#name-range-requests
  - title: "Apache HTTP Server: mod_deflate"
    url: https://httpd.apache.org/docs/2.4/mod/mod_deflate.html
  - title: "Apache HTTP Server: mod_brotli"
    url: https://httpd.apache.org/docs/2.4/mod/mod_brotli.html
  - title: "Apache HTTP Server: mod_substitute"
    url: https://httpd.apache.org/docs/2.4/mod/mod_substitute.html
  - title: "Apache HTTP Server: mod_include"
    url: https://httpd.apache.org/docs/2.4/mod/mod_include.html
  - title: "HAProxy 3.2 Configuration Manual (compression, the compression filter)"
    url: https://docs.haproxy.org/3.2/configuration.html
  - title: "Caddy: encode"
    url: https://caddyserver.com/docs/caddyfile/directives/encode
  - title: "Caddy: templates"
    url: https://caddyserver.com/docs/caddyfile/directives/templates
  - title: "Traefik: Compress middleware"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/compress/
  - title: "Envoy: HTTP compressor filter (docs source)"
    url: https://github.com/envoyproxy/envoy/blob/main/docs/root/configuration/http/http_filters/compressor_filter.rst
  - title: "Cloudflare: Content compression"
    url: https://developers.cloudflare.com/speed/optimization/content/compression/
  - title: "Amazon CloudFront: Serve compressed files"
    url: https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/ServingCompressedFiles.html
---

## Asking for part of a response

A client that already has the first 40 MB of a download, a video player jumping to the middle, a PDF viewer fetching one page: each sends a **`Range`** header, `Range: bytes=START-END`, and the server answers **`206 Partial Content`** with only those bytes ([RFC 9110](https://www.rfc-editor.org/rfc/rfc9110.html#name-range-requests)). The static module allows ranges on every file, and nginx's range filter does the cutting, so nothing needs turning on. A file of known size to cut, the numbers 1 to 1,000, one per line:

```console runnable
$ mkdir -p ~/lab/media; seq 1 1000 > ~/lab/media/numbers.txt; wc -c < ~/lab/media/numbers.txt
3893
```

```sh runnable
sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name static.example.test;
    root /home/learner/lab/media;

    location /one/  { alias /home/learner/lab/media/; max_ranges 1; }
    location /none/ { alias /home/learner/lab/media/; max_ranges 0; }
    location /gz/   { alias /home/learner/lab/media/; gzip on; gzip_types text/plain; }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test/one/numbers.txt)" = 200 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -r 0-9 -D - http://static.example.test/numbers.txt
HTTP/1.1 206 Partial Content
Server: nginx/1.31.8
Date: Mon, 16 Nov 2026 12:40:00 GMT
Content-Type: text/plain
Content-Length: 10
Last-Modified: Mon, 16 Nov 2026 12:39:00 GMT
Connection: keep-alive
ETag: "6afaf9f4-f35"
Content-Range: bytes 0-9/3893

1
2
3
4
5
```
<!-- capture: the 206 headers and the first ten bytes; the dates and the ETag's first half vary -->

- **`-r 0-9`** makes curl send `Range: bytes=0-9`: the first ten bytes, both ends included.
- **`206 Partial Content`**, a **`Content-Length: 10`** of the part, and **`Content-Range: bytes 0-9/3893`**: which bytes these are, and the size of the whole.
- **`ETag`** and **`Last-Modified`** are the whole file's, so the client can check the parts it collects belong together.

The other forms of a range:

```console runnable
$ for r in 0-9 -5 3880- 5000-6000 0-1,-5; do printf '%-9s %s\n' "$r" "$(curl -sS -m 10 -r "$r" -o /dev/null -w '%{http_code} %{size_download} [%header{content-range}] %header{content-type}' http://static.example.test/numbers.txt)"; done
0-9       206 10 [bytes 0-9/3893] text/plain
-5        206 5 [bytes 3888-3892/3893] text/plain
3880-     206 13 [bytes 3880-3892/3893] text/plain
5000-6000 416 197 [bytes */3893] text/html
0-1,-5    206 211 [] multipart/byteranges; boundary=00000000000000000004
```
<!-- capture: the five lines; the boundary is a counter and varies -->

- **`-5`** is a suffix range, "the last five bytes", here `1000` and its newline; **`3880-`** runs to the end.
- **`5000-6000`** starts past the end of a 3,893-byte file: **416**, "Range Not Satisfiable" in RFC 9110 and still "Requested Range Not Satisfiable" on nginx's status line, with `Content-Range: bytes */3893` telling the client the real size.
- **`0-1,-5`**, two ranges in one request, gets one **`multipart/byteranges`** body: each part with its own headers, between lines made of the boundary.

```console runnable
$ curl -sS -m 10 -r 0-1,-5 http://static.example.test/numbers.txt | tr -d '\r'

--00000000000000000005
Content-Type: text/plain
Content-Range: bytes 0-1/3893

1

--00000000000000000005
Content-Type: text/plain
Content-Range: bytes 3888-3892/3893

1000

--00000000000000000005--
```
<!-- capture: the multipart body; tr removed the carriage returns of its CRLF lines -->

The boundary is a 20-digit counter nginx increments for every multipart answer, which is why it changed between the two requests.

### If-Range

A client resuming a download must not glue new bytes onto an old copy. **`If-Range`** carries the `ETag` (or `Last-Modified`) of the copy it has: if the file is still that one, it gets the range; if not, the whole new file with a 200.

```console runnable
$ u=http://static.example.test/numbers.txt; tag=$(curl -sS -m 10 -o /dev/null -w '%header{etag}' $u); curl -sS -m 10 -r 0-9 -H "If-Range: $tag" -o /dev/null -w "same tag:  %{http_code} %{size_download}\n" $u; curl -sS -m 10 -r 0-9 -H 'If-Range: "an-older-tag"' -o /dev/null -w "other tag: %{http_code} %{size_download}\n" $u
same tag:  206 10
other tag: 200 3893
```
<!-- capture: 206 with the current tag, the whole file with another -->

nginx compares the `ETag` byte for byte, and a date in `If-Range` must equal `Last-Modified` exactly.

## max_ranges, and responses without ranges

| Directive | Syntax | Default | Context |
| --- | --- | --- | --- |
| [`max_ranges`](https://nginx.org/en/docs/http/ngx_http_core_module.html#max_ranges) | `max_ranges number;` | none | `http`, `server`, `location` |

`max_ranges` (1.1.2) "Limits the maximum allowed number of ranges in byte-range requests. Requests that exceed the limit are processed as if there were no byte ranges specified. By default, the number of ranges is not limited. The zero value disables the byte-range support completely."

```console runnable
$ for p in one/numbers.txt none/numbers.txt; do for r in 0-9 0-1,-5; do printf '%-17s %-7s %s\n' $p $r "$(curl -sS -m 10 -r $r -o /dev/null -w '%{http_code} %{size_download} accept-ranges=%header{accept-ranges}' http://static.example.test/$p)"; done; done; printf '%-17s %-7s %s\n' numbers.txt 0-3000,1000-3892 "$(curl -sS -m 10 -r 0-3000,1000-3892 -o /dev/null -w '%{http_code} %{size_download}' http://static.example.test/numbers.txt)"; printf '%-17s %-7s %s\n' gz/numbers.txt 0-9 "$(curl -sS -m 10 -r 0-9 -H 'Accept-Encoding: gzip' -o /dev/null -w '%{http_code} [%header{content-encoding}]' http://static.example.test/gz/numbers.txt)"
one/numbers.txt   0-9     206 10 accept-ranges=
one/numbers.txt   0-1,-5  200 3893 accept-ranges=bytes
none/numbers.txt  0-9     200 3893 accept-ranges=
none/numbers.txt  0-1,-5  200 3893 accept-ranges=
numbers.txt       0-3000,1000-3892 200 3893
gz/numbers.txt    0-9     200 [gzip]
```
<!-- capture: the six lines -->

- **`max_ranges 1`**: one range is served; two are "processed as if there were no byte ranges specified", the whole file with `Accept-Ranges: bytes`.
- **`max_ranges 0`**: no ranges at all, and no `Accept-Ranges` header, so clients know not to ask.
- **Two overlapping ranges** that add up to more than the file, with no limit set, still got the whole file: the source refuses a multipart answer larger than the file itself. Without a `max_ranges`, it also refuses many small ranges when their bytes plus 256 for each part's headers come to more than the file plus 4 KB. Those rules defuse the old trick of asking for the same bytes thousands of times in one request; `max_ranges 1` on large downloads is a common belt on top.
- **gzip**: a compressed answer never has ranges, as the first lesson showed; nor does any answer a filter changed, nor one without a `Content-Length`, nor any status but 200.

### Proxied answers

For an answer from a back end, nginx leaves ranges to the back end: it passes the client's `Range` header on, and the back end's `Accept-Ranges` back. labapp ignores `Range`:

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081
```

```sh runnable
sudo sed -i 's|^    location /gz/ |    location /app/       { proxy_pass http://127.0.0.1:8081/; }\n    location /app-force/ { proxy_pass http://127.0.0.1:8081/; proxy_force_ranges on; }\n\n    location /gz/ |' /etc/nginx/conf.d/static.conf
grep -n 'location /app' /etc/nginx/conf.d/static.conf
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test/app-force/bytes/100)" = 200 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in app app-force; do for r in 0-9 0-1,-5; do printf '%-10s %-7s %s\n' $p $r "$(curl -sS -m 10 -r $r -o /dev/null -w '%{http_code} %{size_download} [%header{content-range}]' http://static.example.test/$p/bytes/100)"; done; done
app        0-9     200 100 []
app        0-1,-5  200 100 []
app-force  0-9     206 10 [bytes 0-9/100]
app-force  0-1,-5  200 100 []
```
<!-- capture: the four lines -->

| Directive | Syntax | Default | Context |
| --- | --- | --- | --- |
| [`proxy_force_ranges`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_force_ranges) | `proxy_force_ranges on \| off;` | `proxy_force_ranges off;` | `http`, `server`, `location` |
| [`fastcgi_force_ranges`](https://nginx.org/en/docs/http/ngx_http_fastcgi_module.html#fastcgi_force_ranges) | `fastcgi_force_ranges on \| off;` | `fastcgi_force_ranges off;` | `http`, `server`, `location` |
| [`uwsgi_force_ranges`](https://nginx.org/en/docs/http/ngx_http_uwsgi_module.html#uwsgi_force_ranges) | `uwsgi_force_ranges on \| off;` | `uwsgi_force_ranges off;` | `http`, `server`, `location` |
| [`scgi_force_ranges`](https://nginx.org/en/docs/http/ngx_http_scgi_module.html#scgi_force_ranges) | `scgi_force_ranges on \| off;` | `scgi_force_ranges off;` | `http`, `server`, `location` |

All four appeared in 1.7.7 and do the same for their protocol: they enable "byte-range support for both cached and uncached responses from the proxied server regardless of the “Accept-Ranges” field in these responses". labapp sent its 100 bytes in full each time; with **`proxy_force_ranges on`** nginx cut the range out itself and answered 206. For an answer that is not cached, nginx serves **one** range only, so the two-range request got the whole body. A response nginx serves from its cache gets ranges, multipart ones too, without these directives ([[proxy-caching]]), and the slice module turns one large file into cacheable pieces requested by range ([[caching-in-depth]]). FastCGI, uwsgi and SCGI back ends are in [[fastcgi-uwsgi-and-scgi]].

## MP4: seeking on the server

Ranges let a player fetch any bytes, but a player that wants "from 3 minutes 20" needs to know which bytes those are, and an MP4 keeps that index in its **`moov`** box. The [mp4 module](https://nginx.org/en/docs/http/ngx_http_mp4_module.html) "provides pseudo-streaming server-side support for MP4 files": a request with `?start=238.88` (seconds) gets a new, valid MP4 that begins at that time, made by nginx from the original's index and media, and `end` (1.5.13) sets where it stops.

| Directive | Syntax | Default | Context |
| --- | --- | --- | --- |
| [`mp4`](https://nginx.org/en/docs/http/ngx_http_mp4_module.html#mp4) | `mp4;` | none | `location` |
| [`mp4_buffer_size`](https://nginx.org/en/docs/http/ngx_http_mp4_module.html#mp4_buffer_size) | `mp4_buffer_size size;` | `mp4_buffer_size 512K;` | `http`, `server`, `location` |
| [`mp4_max_buffer_size`](https://nginx.org/en/docs/http/ngx_http_mp4_module.html#mp4_max_buffer_size) | `mp4_max_buffer_size size;` | `mp4_max_buffer_size 10M;` | `http`, `server`, `location` |
| [`mp4_start_key_frame`](https://nginx.org/en/docs/http/ngx_http_mp4_module.html#mp4_start_key_frame) | `mp4_start_key_frame on \| off;` | `mp4_start_key_frame off;` | `http`, `server`, `location` |
| [`mp4_limit_rate`](https://nginx.org/en/docs/http/ngx_http_mp4_module.html#mp4_limit_rate) | `mp4_limit_rate on \| off \| factor;` | `mp4_limit_rate off;` | `http`, `server`, `location` (NGINX Plus) |
| [`mp4_limit_rate_after`](https://nginx.org/en/docs/http/ngx_http_mp4_module.html#mp4_limit_rate_after) | `mp4_limit_rate_after time;` | `mp4_limit_rate_after 60s;` | `http`, `server`, `location` (NGINX Plus) |

### An MP4 made by Python

There is no encoder on this node, but nginx never decodes video: it reads and rewrites the tables in `moov` and copies bytes from `mdat`. A file with real tables and filler for pictures is enough. The script below writes two such files: `ftyp`, then `moov` with one video track of ten one-second samples, key frames at samples 1 and 6 (`stss`), and `mdat` holding the samples, each 10,000 copies of its own digit, `0` to `9`, so a byte in `mdat` tells you which second it belongs to. `clip.mp4` has `moov` before `mdat`; `late.mp4` has it at the end, as many encoders write it. No player can show them, and nginx does not care. A second script prints a file's top-level boxes and what the index says:

```sh runnable
mkdir -p ~/lab/video
tee ~/lab/mkmp4.py > /dev/null <<'EOF'
import struct, sys

SAMPLES, SAMPLE_MS, SAMPLE_SIZE, KEYS = 10, 1000, 10000, (1, 6)

def box(name, payload):
    return struct.pack('>I4s', 8 + len(payload), name) + payload

def full(name, flags, payload):
    return box(name, struct.pack('>I', flags) + payload)

MATRIX = struct.pack('>9I', 0x10000, 0, 0, 0, 0x10000, 0, 0, 0, 0x40000000)

def moov(offsets):
    duration = SAMPLES * SAMPLE_MS
    mvhd = full(b'mvhd', 0, struct.pack('>IIIIIH10x', 0, 0, 1000, duration, 0x10000, 0x100)
                + MATRIX + bytes(24) + struct.pack('>I', 2))
    tkhd = full(b'tkhd', 3, struct.pack('>IIIII8xHHHH', 0, 0, 1, 0, duration, 0, 0, 0, 0)
                + MATRIX + struct.pack('>II', 320 << 16, 240 << 16))
    mdhd = full(b'mdhd', 0, struct.pack('>IIIIHH', 0, 0, 1000, duration, 0x55c4, 0))
    hdlr = full(b'hdlr', 0, struct.pack('>I4s12x', 0, b'vide') + b'VideoHandler\0')
    vmhd = full(b'vmhd', 1, bytes(8))
    dinf = box(b'dinf', full(b'dref', 0, struct.pack('>I', 1) + full(b'url ', 1, b'')))
    avc1 = box(b'avc1', bytes(6) + struct.pack('>H', 1) + bytes(16)
               + struct.pack('>HHIIIH', 320, 240, 0x480000, 0x480000, 0, 1)
               + bytes(32) + struct.pack('>Hh', 0x18, -1))
    stsd = full(b'stsd', 0, struct.pack('>I', 1) + avc1)
    stts = full(b'stts', 0, struct.pack('>III', 1, SAMPLES, SAMPLE_MS))
    stss = full(b'stss', 0, struct.pack('>I', len(KEYS)) + b''.join(struct.pack('>I', k) for k in KEYS))
    stsc = full(b'stsc', 0, struct.pack('>IIII', 1, 1, 1, 1))
    stsz = full(b'stsz', 0, struct.pack('>II', 0, SAMPLES) + struct.pack('>I', SAMPLE_SIZE) * SAMPLES)
    stco = full(b'stco', 0, struct.pack('>I', SAMPLES) + b''.join(struct.pack('>I', o) for o in offsets))
    stbl = box(b'stbl', stsd + stts + stss + stsc + stsz + stco)
    mdia = box(b'mdia', mdhd + hdlr + box(b'minf', vmhd + dinf + stbl))
    return box(b'moov', mvhd + box(b'trak', tkhd + mdia))

def build(moov_last):
    ftyp = box(b'ftyp', b'isom' + struct.pack('>I', 512) + b'isomiso2avc1mp41')
    data = b''.join(str(i).encode() * SAMPLE_SIZE for i in range(SAMPLES))
    first = len(ftyp) + 8 if moov_last else len(ftyp) + len(moov([0] * SAMPLES)) + 8
    index = moov([first + i * SAMPLE_SIZE for i in range(SAMPLES)])
    mdat = box(b'mdat', data)
    return ftyp + mdat + index if moov_last else ftyp + index + mdat

for name, last in (('clip.mp4', False), ('late.mp4', True)):
    open(sys.argv[1] + '/' + name, 'wb').write(build(last))
EOF
tee ~/lab/mp4info.py > /dev/null <<'EOF'
import struct, sys

data = sys.stdin.buffer.read()

def boxes(start, end):
    while start + 8 <= end:
        size, name = struct.unpack('>I4s', data[start:start + 8])
        if size < 8:
            break
        yield name.decode('latin-1'), start + 8, start + size
        start += size

top = list(boxes(0, len(data)))
info = {'edts': 'none'}
for name, s, e in top:
    if name == 'moov':
        stack = [(s, e)]
        while stack:
            for n, s2, e2 in boxes(*stack.pop()):
                if n in ('trak', 'mdia', 'minf', 'stbl', 'edts'):
                    stack.append((s2, e2))
                if n == 'mvhd':
                    scale, dur = struct.unpack('>II', data[s2 + 12:s2 + 20])
                    info['duration'] = '%.3f s' % (dur / scale)
                if n == 'stsz':
                    info['samples'] = struct.unpack('>I', data[s2 + 8:s2 + 12])[0]
                if n == 'stss':
                    count = struct.unpack('>I', data[s2 + 4:s2 + 8])[0]
                    info['keys'] = ' '.join(str(k) for k in struct.unpack('>%dI' % count, data[s2 + 8:s2 + 8 + 4 * count]))
                if n == 'elst':
                    info['edts'] = 'starts %d ms into the media' % struct.unpack('>Q', data[s2 + 16:s2 + 24])[0]
    if name == 'mdat':
        info['first'] = chr(data[s]) if e > s else '-'
print('boxes:', ' '.join('%s(%d)' % (n, e - s + 8) for n, s, e in top))
print('duration:', info.get('duration', '-'), ' samples:', info.get('samples', '-'), ' key frames:', info.get('keys', '-'))
print('edit list:', info['edts'], ' first sample in mdat:', info.get('first', '-'))
EOF
python3 ~/lab/mkmp4.py ~/lab/video
for f in clip late; do python3 ~/lab/mp4info.py < ~/lab/video/$f.mp4; done
```

It prints:

```
boxes: ftyp(32) moov(667) mdat(100008)
duration: 10.000 s  samples: 10  key frames: 1 6
edit list: none  first sample in mdat: 0
boxes: ftyp(32) mdat(100008) moov(667)
duration: 10.000 s  samples: 10  key frames: 1 6
edit list: none  first sample in mdat: 0
```
<!-- capture: the two descriptions -->

Each box is a 4-byte size, a 4-byte name and its content, and boxes nest: `moov` holds `mvhd` (the movie's timescale and duration), then a `trak` with the tables of `stbl`: `stts` (how long each sample lasts), `stss` (which are key frames), `stsc` and `stco` (where the samples sit in the file), and `stsz` (their sizes). Both files are 100,707 bytes.

```sh runnable
sudo tee /etc/nginx/conf.d/video.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name www.example.test;
    root /home/learner/lab/video;

    location /video/ {
        alias /home/learner/lab/video/;
        mp4;
    }

    location /video-key/ {
        alias /home/learner/lab/video/;
        mp4;
        mp4_start_key_frame on;
    }

    location /video-small/ {
        alias /home/learner/lab/video/;
        mp4;
        mp4_buffer_size     512;
        mp4_max_buffer_size 600;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' 'http://www.example.test/video/clip.mp4?start=3')" = 200 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for q in 'clip.mp4' 'clip.mp4?start=0' 'clip.mp4?start=3' 'clip.mp4?start=3&end=6' 'late.mp4?start=0'; do echo "== $q: $(curl -sS -m 10 -o /dev/null -w '%{http_code} %{content_type} %{size_download}' "http://www.example.test/video/$q")"; curl -sS -m 10 "http://www.example.test/video/$q" | python3 ~/lab/mp4info.py; done
== clip.mp4: 200 video/mp4 100707
boxes: ftyp(32) moov(667) mdat(100008)
duration: 10.000 s  samples: 10  key frames: 1 6
edit list: none  first sample in mdat: 0
== clip.mp4?start=0: 200 video/mp4 100707
boxes: ftyp(32) moov(667) mdat(100008)
duration: 10.000 s  samples: 10  key frames: 1 6
edit list: none  first sample in mdat: 0
== clip.mp4?start=3: 200 video/mp4 70679
boxes: ftyp(32) moov(639) mdat(70008)
duration: 7.000 s  samples: 7  key frames: 3
edit list: none  first sample in mdat: 3
== clip.mp4?start=3&end=6: 200 video/mp4 30647
boxes: ftyp(32) moov(607) mdat(30008)
duration: 3.000 s  samples: 3  key frames: 3
edit list: none  first sample in mdat: 3
== late.mp4?start=0: 200 video/mp4 100707
boxes: ftyp(32) moov(667) mdat(100008)
duration: 10.000 s  samples: 10  key frames: 1 6
edit list: none  first sample in mdat: 0
```
<!-- capture: the five answers -->

- **No arguments**: "there is no overhead, and the file is sent simply as a static resource".
- **`start=0` on `clip.mp4`**, whose `moov` comes first: the source sends the original file untouched, "if moov atom resides before mdat atom and client requests integral file". Players send this request first, to read the index.
- **`start=3`**: a new file, 70,679 bytes. `mvhd` says 7 seconds; the tables list 7 samples; the old key frame 6 is now sample 3; and `mdat` begins with the bytes of second 3. The tables shrank by 4 bytes for every sample and chunk left out.
- **`start=3&end=6`**: seconds 3 to 6, three samples.
- **`late.mp4?start=0`**: the `moov` at the end was moved to the front, so a player can start without downloading the whole file first. "This involves some CPU, memory, and disk I/O overhead, so it is a good idea to prepare an original file for pseudo-streaming in advance". Encoders call that "fast start".

The mp4 module also allows ranges on what it sends, and players that seek with ranges alone do not need it at all: "Some players also support byte-range requests, and thus do not require this module."

### Key frames

`start=3` began at sample 4, which is not a key frame: in real video, frames between key frames only store differences, so "the beginning of such video will be broken". **`mp4_start_key_frame on`** (1.21.4) "Forces output video to always start with a key video frame. If the start argument does not point to a key frame, initial frames are hidden using an mp4 edit list."

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{size_download}\n' 'http://www.example.test/video-key/clip.mp4?start=3'; curl -sS -m 10 'http://www.example.test/video-key/clip.mp4?start=3' | python3 ~/lab/mp4info.py
100751
boxes: ftyp(32) moov(711) mdat(100008)
duration: 7.000 s  samples: 10  key frames: 1 6
edit list: starts 3000 ms into the media
first sample in mdat: 0
```
<!-- capture: the size, the edit list, and all ten samples kept -->

The previous key frame before second 3 is sample 1, at second 0, so nginx kept all ten samples and added an `edts` box whose `elst` says "play from 3,000 ms into the media": a player decodes from the key frame and shows from second 3. The answer is bigger by the 44 bytes of the new boxes, and the docs list edit-list support as good in "Chrome, Safari, QuickTime and ffmpeg, partially supported by Firefox".

### Errors and the buffers

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' 'http://www.example.test/video/clip.mp4?start=11'; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' 'http://www.example.test/video-small/clip.mp4?start=1'; grep -o -E '"[^"]*" mp4 [^,]*' /var/log/nginx/error.log | tail -n 2
500
500
"/home/learner/lab/video/clip.mp4" mp4 start time exceeds file duration
"/home/learner/lab/video/clip.mp4" mp4 moov atom is too large:659, you may want to increase mp4_max_buffer_size
```
<!-- capture: the two 500s and the two error messages -->

- **`start=11`** on a 10-second file is an error, and a 500.
- **`mp4_buffer_size`** is "the initial size of the buffer used for processing MP4 files", 512 KB by default; a `moov` that does not fit gets a bigger buffer, up to **`mp4_max_buffer_size`**, or else "nginx will return the 500 (Internal Server Error) server error". This `moov` holds 659 bytes of content, over the 600 allowed here. Real files have a `moov` of a few hundred kilobytes to a few megabytes, roughly in proportion to their length, and 10 MB covers most.

The mp4 module parses files nginx serves, and has had its share of advisories: CVE-2022-41741 and CVE-2022-41742 (fixed in 1.23.2), CVE-2024-7347 (1.27.1), and CVE-2026-27784 and CVE-2026-32647, "processing of a specially crafted mp4 file", fixed in 1.29.7. Serve only MP4 files you trust, and keep nginx current.

### Rate limits for video (NGINX Plus)

**`mp4_limit_rate`** and **`mp4_limit_rate_after`** are "available as part of our commercial subscription": after `mp4_limit_rate_after` of playback time (60s by default), the transfer is limited to the file's average bitrate times a factor (`on` is 1.1), so a viewer who stops watching has not downloaded the whole film. Open-source nginx has the general tools: `limit_rate_after` in bytes and `limit_rate` in bytes per second, or `set $limit_rate` from a `map` ([[rate-and-connection-limits]]).

## FLV

| Directive | Syntax | Default | Context |
| --- | --- | --- | --- |
| [`flv`](https://nginx.org/en/docs/http/ngx_http_flv_module.html#flv) | `flv;` | none | `location` |

The [flv module](https://nginx.org/en/docs/http/ngx_http_flv_module.html) "provides pseudo-streaming server-side support for Flash Video (FLV) files" in the simplest way: `?start=` is a **byte offset**, which a Flash player read from the file's own metadata, and nginx sends the file from there, "with the prepended FLV header", the 13 bytes `FLV`, version 1, flags 5 (audio and video), header length 9, and a zero tag size. A fake FLV, the header and 100,000 digits:

```sh runnable
python3 -c 'import sys; sys.stdout.buffer.write(b"FLV\x01\x05\x00\x00\x00\x09\x00\x00\x00\x00" + b"".join(str(i % 10).encode() * 1000 for i in range(100)))' > ~/lab/media/clip.flv
sudo sed -i 's|^    location /gz/ |    location ~ \\.flv$ { flv; }\n\n    location /gz/ |' /etc/nginx/conf.d/static.conf
grep -n 'flv' /etc/nginx/conf.d/static.conf
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{size_download}' 'http://static.example.test/clip.flv?start=5013')" = 95013 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for q in '' '?start=5013' '?start=999999'; do printf '%-14s %s\n' "clip.flv$q" "$(curl -sS -m 10 -o /dev/null -w '%{http_code} %{content_type} %{size_download}' "http://static.example.test/clip.flv$q")"; done; curl -sS -m 10 'http://static.example.test/clip.flv?start=5013' | head -c 16 | od -An -c
clip.flv       200 video/x-flv 100013
clip.flv?start=5013 200 video/x-flv 95013
clip.flv?start=999999 200 video/x-flv 100013
   F   L   V 001 005  \0  \0  \0  \t  \0  \0  \0  \0   5   5   5
```
<!-- capture: the three sizes and the first sixteen bytes -->

From offset 5,013 the answer is the 13-byte header plus the file's last 95,000 bytes, starting with the `5` block; an offset at or past the end is ignored, and the whole file is sent. Flash Player reached its end of life in 2020, and FLV with it; the module remains for archives.

## HLS and HDS (NGINX Plus)

Two more streaming modules are "available as part of our commercial subscription":

- **[ngx_http_hls_module](https://nginx.org/en/docs/http/ngx_http_hls_module.html)** "provides HTTP Live Streaming (HLS) server-side support for MP4 and MOV media files" with H.264 video and AAC or MP3 audio: for `test.mp4` it answers `test.mp4.m3u8`, a playlist (with `start`, `end`, `offset` and `len` arguments), and `test.mp4.ts?start=...&end=...`, the segments, cut on the fly. Its directives: `hls` turns it on in a location; `hls_fragment` (default 5s) is the segment length for playlists requested without `len`; `hls_buffers` (default `8 2m`) bounds the buffers for frames; `hls_mp4_buffer_size` (512k) and `hls_mp4_max_buffer_size` (10m) mirror the mp4 module's; `hls_forward_args` (1.5.12) copies the playlist's query arguments to the segment URIs, so a token checked with `secure_link` reaches every segment.
- **[ngx_http_f4f_module](https://nginx.org/en/docs/http/ngx_http_f4f_module.html)** serves Adobe HTTP Dynamic Streaming (HDS), "extracting the needed fragment from the videoSeg1.f4f file using the videoSeg1.f4x index file", files prepared with Adobe's `f4fpackager`: `f4f` turns it on, and `f4f_buffer_size` (512k) is the buffer for reading the `.f4x` index. HDS was Flash's adaptive streaming, and went with it.

The open-source way to HLS is to package ahead of time: a packager such as ffmpeg's HLS muxer writes the `.m3u8` playlist and the `.ts` or fMP4 segments once, and nginx serves them as static files, for which `mime.types` already has `application/vnd.apple.mpegurl` (`m3u8`) and `video/mp2t` (`ts`). Live streams and on-the-fly packaging are the job of third-party modules or a media server, or of a CDN's video service.

```mistakes
- **Testing ranges on a gzipped response.** Compressed answers never get ranges; test without `Accept-Encoding`.
- **Expecting nginx to cut ranges from a back end's answer.** It passes `Range` on and leaves it to the back end, unless `proxy_force_ranges on`.
- **Serving MP4 with `moov` at the end, and `mp4`, for every request.** nginx rebuilds the file each time; move `moov` to the front once, when encoding.
- **`start=` without `mp4_start_key_frame`.** Playback starts on a frame that is not a key frame and the first seconds are broken.
- **Looking for HLS in open-source nginx.** `hls` is NGINX Plus; package HLS ahead of time and serve the segments as files.
```

## Practice

```quiz
id: rv-416
question: "A 3,893-byte file is requested with `Range: bytes=5000-6000`. What does nginx answer?"
options:
  - "200 with the whole file"
  - text: "416, with Content-Range: bytes */3893"
    correct: true
  - "206 with no bytes"
  - "400 Bad Request"
explain: "The range starts past the end, so it cannot be satisfied."
```

```quiz
id: rv-max
question: "A location has `max_ranges 1;`. A client asks for two ranges. What does it get?"
options:
  - "416"
  - "206 with the first range only"
  - text: "200 with the whole file, as if it had asked for no ranges"
    correct: true
  - "206 multipart with both"
explain: "max_ranges 0 would switch ranges off, Accept-Ranges included."
```

```quiz
id: rv-force
question: "nginx proxies a back end that ignores Range. A client sends `Range: bytes=0-9`. What does it get, with and without `proxy_force_ranges on`?"
options:
  - text: "Without: the back end's full 200. With: a 206 of ten bytes cut by nginx"
    correct: true
  - "Both: a 206, nginx always cuts ranges"
  - "Both: the full 200"
  - "Without: 416. With: 206"
explain: "fastcgi_, uwsgi_ and scgi_force_ranges do the same for the other protocols."
```

```quiz
id: rv-keyframe
question: "What does `mp4_start_key_frame on` change in the answer to `?start=3` when second 3 is not a key frame?"
options:
  - "It moves start to the next key frame"
  - text: "It includes the frames from the previous key frame and hides them with an edit list"
    correct: true
  - "It refuses the request"
  - "It re-encodes the first frame"
explain: "Players decode from the key frame and show from the requested time."
```

```quiz
id: rv-plus
question: "Which of these are NGINX Plus only? Choose all that apply."
options:
  - text: "hls"
    correct: true
  - text: "mp4_limit_rate"
    correct: true
  - text: "f4f"
    correct: true
  - text: "mp4_start_key_frame"
    why: "It is open source, since 1.21.4."
  - text: "flv"
    why: "Open source, built with --with-http_flv_module, as nginx.org's packages are."
explain: "Package HLS ahead of time, and use limit_rate and limit_rate_after, in open-source nginx."
```

```task
id: rv-ranges
title: One range per download
goal: |
  `static.example.test` serves `/home/learner/lab/dl`. Its large files are under `/downloads/`, served from the same folder. Change `/etc/nginx/conf.d/static.conf` so that requests under `/downloads/` may ask for at most one range, while the rest of the server keeps unlimited ranges. Test and reload.
setup: |
  mkdir -p /home/learner/lab/dl
  seq 1 1000 > /home/learner/lab/dl/file.txt
  sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name static.example.test;
      root /home/learner/lab/dl;

      location /downloads/ {
          alias /home/learner/lab/dl/;
      }
  }
  EOF
  sudo nginx -t 2>/dev/null && sudo nginx -s reload
hints:
  - "`max_ranges 1;` in the `/downloads/` location."
checks:
  - name: Two ranges under /downloads/ get the whole file
    run: curl -sS -m 10 -r 0-1,-5 -o /dev/null -w '%{http_code} %{size_download}' http://static.example.test/downloads/file.txt 2>&1
    expect: 200 3893
    within: 30
  - name: One range under /downloads/ gets 206
    run: curl -sS -m 10 -r 0-9 -o /dev/null -w '%{http_code} %{size_download} %header{content-range}' http://static.example.test/downloads/file.txt 2>&1
    expect: 206 10 bytes 0-9/3893
  - name: The rest of the server still answers two ranges with a multipart body
    run: curl -sS -m 10 -r 0-1,-5 -o /dev/null -w '%{http_code} %header{content-type}' http://static.example.test/file.txt 2>&1 | cut -d';' -f1
    expect: 206 multipart/byteranges
solution: |
  sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name static.example.test;
      root /home/learner/lab/dl;

      location /downloads/ {
          alias /home/learner/lab/dl/;
          max_ranges 1;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: rv-seek
title: Seek from a key frame
goal: |
  The setup makes `/home/learner/lab/movies/clip.mp4`, ten seconds long with key frames at seconds 0 and 5, and serves `/home/learner/lab/movies` on `static.example.test`. Add a location so that `/movies/NAME.mp4?start=SECONDS` is cut by the mp4 module and always starts on a key frame. `/movies/clip.mp4` without arguments must be the file as it is. Test and reload.
setup: |
  mkdir -p /home/learner/lab/movies
  cat > /home/learner/lab/.mkclip.py <<'EOF'
  import struct
  def box(n, p): return struct.pack('>I4s', 8 + len(p), n) + p
  def full(n, f, p): return box(n, struct.pack('>I', f) + p)
  M = struct.pack('>9I', 0x10000, 0, 0, 0, 0x10000, 0, 0, 0, 0x40000000)
  def moov(off):
      mvhd = full(b'mvhd', 0, struct.pack('>IIIIIH10x', 0, 0, 1000, 10000, 0x10000, 0x100) + M + bytes(24) + struct.pack('>I', 2))
      tkhd = full(b'tkhd', 3, struct.pack('>IIIII8xHHHH', 0, 0, 1, 0, 10000, 0, 0, 0, 0) + M + struct.pack('>II', 320 << 16, 240 << 16))
      mdhd = full(b'mdhd', 0, struct.pack('>IIIIHH', 0, 0, 1000, 10000, 0x55c4, 0))
      hdlr = full(b'hdlr', 0, struct.pack('>I4s12x', 0, b'vide') + b'VideoHandler\0')
      dinf = box(b'dinf', full(b'dref', 0, struct.pack('>I', 1) + full(b'url ', 1, b'')))
      avc1 = box(b'avc1', bytes(6) + struct.pack('>H', 1) + bytes(16) + struct.pack('>HHIIIH', 320, 240, 0x480000, 0x480000, 0, 1) + bytes(32) + struct.pack('>Hh', 0x18, -1))
      stbl = box(b'stbl', full(b'stsd', 0, struct.pack('>I', 1) + avc1) + full(b'stts', 0, struct.pack('>III', 1, 10, 1000))
                 + full(b'stss', 0, struct.pack('>III', 2, 1, 6)) + full(b'stsc', 0, struct.pack('>IIII', 1, 1, 1, 1))
                 + full(b'stsz', 0, struct.pack('>II', 0, 10) + struct.pack('>I', 10000) * 10)
                 + full(b'stco', 0, struct.pack('>I', 10) + b''.join(struct.pack('>I', o) for o in off)))
      mdia = box(b'mdia', mdhd + hdlr + box(b'minf', full(b'vmhd', 1, bytes(8)) + dinf + stbl))
      return box(b'moov', mvhd + box(b'trak', tkhd + mdia))
  ftyp = box(b'ftyp', b'isom' + struct.pack('>I', 512) + b'isomiso2avc1mp41')
  first = len(ftyp) + len(moov([0] * 10)) + 8
  data = b''.join(str(i).encode() * 10000 for i in range(10))
  open('/home/learner/lab/movies/clip.mp4', 'wb').write(ftyp + moov([first + i * 10000 for i in range(10)]) + box(b'mdat', data))
  EOF
  python3 /home/learner/lab/.mkclip.py
  rm -f /home/learner/lab/.mkclip.py
  sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name static.example.test;
      root /home/learner/lab/movies;
  }
  EOF
  sudo nginx -t 2>/dev/null && sudo nginx -s reload
hints:
  - "`location /movies/ { alias /home/learner/lab/movies/; mp4; mp4_start_key_frame on; }`"
checks:
  - name: "?start=3 is a rebuilt MP4: ftyp, moov, mdat, 7 seconds, with an edit list"
    run: |
      curl -sS -m 10 'http://static.example.test/movies/clip.mp4?start=3' 2>&1 | python3 -c 'import sys, struct; d = sys.stdin.buffer.read(); ms = struct.unpack(">I", d[32:36])[0]; print(d[4:8].decode("latin-1"), d[36:40].decode("latin-1"), d[32 + ms + 4:32 + ms + 8].decode("latin-1"), struct.unpack(">I", d[64:68])[0], "edts" if b"edts" in d[32:32 + ms] else "no-edts")' 2>&1
    expect: ftyp moov mdat 7000 edts
    within: 30
  - name: Without arguments the file is sent as it is
    run: |
      got=$(curl -sS -m 10 -o /dev/null -w '%{http_code} %{size_download}' http://static.example.test/movies/clip.mp4 2>&1)
      want="200 $(stat -c %s /home/learner/lab/movies/clip.mp4 2>&1)"
      if [ "$got" = "$want" ]; then echo whole; else echo "got '$got', the file is '$want'"; fi
    expect: whole
solution: |
  sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name static.example.test;
      root /home/learner/lab/movies;

      location /movies/ {
          alias /home/learner/lab/movies/;
          mp4;
          mp4_start_key_frame on;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

## How others do it

Compression, decompression, body rewriting and includes, across the servers this course compares:

| | Compression on the fly | Precompressed files | Body rewriting | Includes and templates |
| --- | --- | --- | --- | --- |
| **nginx** | gzip; Brotli and zstd from third-party modules | `gzip_static`; `brotli_static`, `zstd_static` | `sub_filter` (strings), `addition`, njs | SSI |
| **Apache httpd** | `mod_deflate` (gzip), `mod_brotli` (2.4.26) | through `mod_rewrite` rules | `mod_substitute` (regular expressions), `INFLATE` first | `mod_include`, with `exec` |
| **HAProxy** | the compression filter: gzip, deflate, raw-deflate; requests too | no file serving | none | none |
| **Caddy** | `encode`: zstd and gzip | `file_server precompressed`: br, zstd, gzip | none built in | `templates` (Go templates) |
| **Traefik** | the Compress middleware: gzip, Brotli, zstd | no file serving | none built in | none |
| **Envoy** | the compressor filter: gzip, Brotli, zstd; a decompressor filter | no file serving | Lua or Wasm filters | none |

**Apache httpd** compresses with the `DEFLATE` output filter of [mod_deflate](https://httpd.apache.org/docs/2.4/mod/mod_deflate.html), `AddOutputFilterByType DEFLATE text/html text/plain text/xml text/css text/javascript application/javascript`, and with `BROTLI_COMPRESS` from [mod_brotli](https://httpd.apache.org/docs/2.4/mod/mod_brotli.html) (2.4.26), whose `BrotliCompressionQuality` defaults to 5, "a reasonable balance for dynamic content". Both carry the same BREACH warning nginx's docs do. Where nginx weakens the `ETag`, Apache's default, `AddSuffix`, appends the coding ("abc-gzip") so each representation has its own tag. mod_deflate also has an `INFLATE` output filter that decompresses a back end's gzip "so other filters can do further processing with it", the very thing nginx's gunzip will not do for a gzip client, and can decompress request bodies. [mod_substitute](https://httpd.apache.org/docs/2.4/mod/mod_substitute.html) is a `sub_filter` with regular expressions, `Substitute "s/foo/bar/ni"`. [mod_include](https://httpd.apache.org/docs/2.4/mod/mod_include.html) is the original SSI, enabled with `Options +Includes` and the `INCLUDES` filter, with `file` meaning a path on disk relative to the page, and elements nginx lacks: `exec`, `fsize`, `flastmod`, `printenv`. Precompressed files take the `mod_rewrite` recipe in the mod_deflate docs. [[apache-httpd-compared]] runs it.

**HAProxy** ([configuration manual](https://docs.haproxy.org/3.2/configuration.html), `compression` and section 9.2) compresses with `compression algo gzip` and `compression type text/html text/plain`, in a filter since 1.7: gzip, `deflate` and `raw-deflate`, through zlib or libslz, and with `compression direction both` it compresses requests too. It skips responses that are already encoded, marked `no-transform`, or whose status is not 200 to 203; `compression offload` strips `Accept-Encoding` so the back ends do not compress. It serves no files and rewrites no bodies. [[haproxy-compared]] runs it.

**Caddy**'s [encode](https://caddyserver.com/docs/caddyfile/directives/encode) directive enables zstd and gzip with one word, zstd preferred, for a long list of text types, skips bodies under 512 bytes, always sets `Vary`, and appends the coding to strong ETags, "abc-gzip". `file_server precompressed` looks for `.br`, `.zst` and `.gz` files. [templates](https://caddyserver.com/docs/caddyfile/directives/templates) executes the body as a Go template, with "HTTP subrequests, HTML file includes, Markdown rendering", and the same warning as SSI: "Do not enable templates on user-generated content". [[caddy-compared]] runs it.

**Traefik**'s [Compress middleware](https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/compress/) "supports Gzip, Brotli and Zstandard compression", chosen from `Accept-Encoding` in the order of its `encodings` option, with `includedContentTypes` or `excludedContentTypes`, and skips bodies under `minResponseBodyBytes`, 1,024 by default. It never compresses `application/grpc`. It does not rewrite bodies or include anything. [[traefik-compared]] runs it.

**Envoy**'s [compressor filter](https://github.com/envoyproxy/envoy/blob/main/docs/root/configuration/http/http_filters/compressor_filter.rst) "supports gzip, brotli and zstd compression", for responses by default and for requests when configured; it skips responses under 30 bytes, removes strong ETags unless `weaken_etag_on_compress` is set, and inserts `vary: accept-encoding`. A separate decompressor filter decompresses. Body rewriting is code, in a Lua or Wasm filter. [[envoy-compared]] runs it.

**CDNs** compress at the edge, so the origin can send gzip, or nothing, and browsers still get Brotli: [Cloudflare](https://developers.cloudflare.com/speed/optimization/content/compression/) "supports Gzip, Brotli, and Zstandard compression when delivering content to website visitors", from 48 bytes for gzip and 50 for the others, and keeps an origin's own Brotli or gzip when the response says so; [CloudFront](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/ServingCompressedFiles.html) compresses with gzip and Brotli, preferring Brotli, "objects that are between 1,000 bytes and 10,000,000 bytes in size". [[cdns-and-cloud-load-balancers]] compares them.

When you would pick it, for compression and filtering:

- **nginx** when gzip on the fly, precompressed files and light rewriting or page assembly (sub_filter, addition, SSI) should come from the same server that serves the files, at almost no cost; add ngx_brotli, or a CDN, for Brotli.
- **Apache httpd** when you need regular-expression rewriting of bodies, the full SSI language, or Brotli without building a module.
- **HAProxy** when a load balancer should compress for back ends that cannot, and nothing else.
- **Caddy** when zstd and gzip, precompressed sidecars and simple templates should work with no configuration to speak of.
- **Traefik** when containers' routes need gzip, Brotli and zstd from one middleware.
- **Envoy** when a service mesh compresses and decompresses in both directions between services.
- **A CDN** when browsers should get Brotli and zstd and the origin should spend no CPU on compression.

```quiz
id: rv-others
question: "Which of these servers can rewrite response bodies with regular expressions using a module that ships with it?"
options:
  - text: "Apache httpd, with mod_substitute"
    correct: true
  - text: "nginx, with sub_filter"
    why: "sub_filter matches fixed strings; regular expressions need njs or a third-party module."
  - "HAProxy, with the compression filter"
  - "Traefik, with the Compress middleware"
explain: "Caddy's templates and Envoy's Lua filters are code, not a substitution directive."
```
