import sys

# kyaml: reads the YAML that Kubernetes manifests use, for this module's checks (the node has no
# PyYAML). Block mappings and sequences, flow [..] and {..}, quoted and plain scalars, comments,
# and several documents split by ---. No anchors, aliases, tags or block scalars (| and >).


class YAMLError(Exception):
    def __init__(self, line, what):
        if len(what) > 120:
            what = what[:117] + "..."
        Exception.__init__(self, "line %d: %s" % (line, what))


def _uncomment(s):
    q = None
    i = 0
    while i < len(s):
        c = s[i]
        if q == "'":
            if c == "'":
                if s[i + 1:i + 2] == "'":
                    i += 2
                    continue
                q = None
        elif q == '"':
            if c == "\\":
                i += 2
                continue
            if c == '"':
                q = None
        elif c == "#" and (i == 0 or s[i - 1] in " \t"):
            return s[:i].rstrip()
        elif c in "'\"" and (i == 0 or s[i - 1] in " \t[{,"):
            q = c
        i += 1
    return s.rstrip()


def _scalar(s, line):
    s = s.strip()
    if not s:
        return None
    if s[0] == '"':
        out = []
        i = 1
        while i < len(s):
            c = s[i]
            if c == "\\":
                n = s[i + 1:i + 2]
                out.append({"n": "\n", "t": "\t", '"': '"', "\\": "\\", "/": "/"}.get(n, "\\" + n))
                i += 2
                continue
            if c == '"':
                if s[i + 1:].strip():
                    raise YAMLError(line, "text after a closing quote: " + s)
                return "".join(out)
            out.append(c)
            i += 1
        raise YAMLError(line, "a double quote that is never closed: " + s)
    if s[0] == "'":
        out = []
        i = 1
        while i < len(s):
            if s[i] == "'":
                if s[i + 1:i + 2] == "'":
                    out.append("'")
                    i += 2
                    continue
                if s[i + 1:].strip():
                    raise YAMLError(line, "text after a closing quote: " + s)
                return "".join(out)
            out.append(s[i])
            i += 1
        raise YAMLError(line, "a single quote that is never closed: " + s)
    if s[0] in "&*|>%@`" or s[0] == chr(33):
        raise YAMLError(line, "anchors, aliases, tags and block scalars are beyond this checker: " + s)
    if s in ("~", "null", "Null", "NULL"):
        return None
    if s in ("true", "True", "TRUE"):
        return True
    if s in ("false", "False", "FALSE"):
        return False
    digits = s[1:] if s[0] in "+-" else s
    if digits.isdigit():
        return int(s)
    return s


def _token(s, i, line, key):
    j = i
    if s[j:j + 1] in ("'", '"'):
        q = s[j]
        j += 1
        while j < len(s):
            if q == '"' and s[j] == "\\":
                j += 2
                continue
            if s[j] == q:
                if q == "'" and s[j + 1:j + 2] == "'":
                    j += 2
                    continue
                break
            j += 1
        j += 1
        return _scalar(s[i:j], line), j
    while j < len(s) and s[j] not in ",]}":
        if key and s[j] == ":" and (j + 1 >= len(s) or s[j + 1] in " ,]}"):
            break
        j += 1
    return _scalar(s[i:j], line), j


def _skip(s, i):
    while i < len(s) and s[i] == " ":
        i += 1
    return i


def _flow(s, i, line):
    i = _skip(s, i)
    if i >= len(s):
        raise YAMLError(line, "a value is missing: " + s)
    if s[i] not in "[{":
        return _token(s, i, line, False)
    seq = s[i] == "["
    close = "]" if seq else "}"
    out = [] if seq else {}
    i += 1
    while True:
        i = _skip(s, i)
        if i >= len(s):
            raise YAMLError(line, "a bracket that is never closed: " + s)
        if s[i] == close:
            return out, i + 1
        if seq:
            v, i = _flow(s, i, line)
            out.append(v)
        else:
            k, i = _token(s, i, line, True)
            i = _skip(s, i)
            if s[i:i + 1] != ":":
                raise YAMLError(line, "a key with no colon after it in: " + s)
            i = _skip(s, i + 1)
            if s[i:i + 1] in (",", close):
                v = None
            else:
                v, i = _flow(s, i, line)
            out[str(k)] = v
        i = _skip(s, i)
        if s[i:i + 1] == ",":
            i += 1
        elif s[i:i + 1] != close:
            raise YAMLError(line, "expected a comma or a closing bracket in: " + s)


def _depth(s):
    d = 0
    q = None
    for c in s:
        if q:
            if c == q:
                q = None
        elif c in "'\"":
            q = c
        elif c in "[{":
            d += 1
        elif c in "]}":
            d -= 1
    return d


def _value(s, line):
    if s[:1] in "[{":
        v, i = _flow(s, 0, line)
        if s[i:].strip():
            raise YAMLError(line, "text after the closing bracket: " + s)
        return v
    return _scalar(s, line)


def _item(text):
    return text == "-" or text.startswith("- ")


def _key(text, line):
    if text[:1] in "[{":
        return None
    if text[:1] in "'\"":
        k, j = _token(text, 0, line, True)
        rest = text[j:].lstrip(" ")
        if rest == ":" or rest.startswith(": "):
            return str(k), rest[1:].strip()
        return None
    j = text.find(": ")
    if j < 0 and text.endswith(":"):
        j = len(text) - 1
    if j <= 0:
        return None
    return text[:j].rstrip(), text[j + 1:].strip()


def _collect(L, i, text, line):
    i += 1
    if text[:1] in "[{":
        while _depth(text) > 0 and i < len(L):
            text = text + " " + L[i][2]
            i += 1
    return _value(text, line), i


def _block(L, i, ind):
    n, _, text = L[i]
    if _item(text):
        return _seq(L, i, ind)
    if _key(text, n) is not None:
        return _map(L, i, ind)
    return _collect(L, i, text, n)


def _map(L, i, ind):
    m = {}
    while i < len(L):
        n, li, text = L[i]
        if li < ind:
            break
        if li > ind:
            raise YAMLError(n, "indented more than the key above it: " + text)
        if _item(text):
            break
        kv = _key(text, n)
        if kv is None:
            raise YAMLError(n, 'expected "key: value": ' + text)
        k, rest = kv
        if k in m:
            raise YAMLError(n, "the key " + k + " appears twice in one mapping")
        if rest:
            m[k], i = _collect(L, i, rest, n)
            continue
        i += 1
        if i < len(L) and L[i][1] > ind:
            m[k], i = _block(L, i, L[i][1])
        elif i < len(L) and L[i][1] == ind and _item(L[i][2]):
            m[k], i = _seq(L, i, ind)
        else:
            m[k] = None
    return m, i


def _seq(L, i, ind):
    out = []
    while i < len(L):
        n, li, text = L[i]
        if li < ind:
            break
        if li > ind:
            raise YAMLError(n, "indented more than the item above it: " + text)
        if not _item(text):
            break
        rest = text[1:].lstrip(" ")
        if not rest:
            i += 1
            if i < len(L) and L[i][1] > ind:
                v, i = _block(L, i, L[i][1])
            else:
                v = None
            out.append(v)
            continue
        off = ind + len(text) - len(rest)
        L[i] = [n, off, rest]
        v, i = _block(L, i, off)
        out.append(v)
    return out, i


def load_all(text):
    docs = [[]]
    for n, raw in enumerate(text.splitlines(), 1):
        body = _uncomment(raw)
        if body in ("---", "..."):
            docs.append([])
            continue
        if body.startswith("--- "):
            raise YAMLError(n, "start the document on the line after ---")
        if not body.strip():
            continue
        lead = body[:len(body) - len(body.lstrip(" \t"))]
        if "\t" in lead:
            raise YAMLError(n, "a tab in the indentation; YAML indents with spaces")
        docs[-1].append([n, len(lead), body.strip()])
    out = []
    for L in docs:
        if not L:
            continue
        v, i = _block(L, 0, L[0][1])
        if i < len(L):
            raise YAMLError(L[i][0], "this line does not fit the structure above it: " + L[i][2])
        out.append(v)
    return out


# ---- helpers for the checks ----

def fail(what):
    print(what)
    sys.exit(0)


def d(x):
    return x if isinstance(x, dict) else {}


def lst(x):
    return x if isinstance(x, list) else []


def load(path):
    try:
        with open(path) as f:
            text = f.read()
    except OSError:
        fail("there is no file " + path)
    try:
        return load_all(text)
    except YAMLError as e:
        fail(path + ", " + str(e))


def httproutes(path):
    rs = [x for x in load(path) if d(x).get("kind") == "HTTPRoute"]
    if not rs:
        fail("no document in " + path + " has kind: HTTPRoute")
    return rs


def rules(path):
    out = []
    for r in httproutes(path):
        for rule in lst(d(r.get("spec")).get("rules")):
            out.append(d(rule))
    if not out:
        fail("the HTTPRoute has no rules")
    return out


def matches(rule):
    # a rule's matches as (path type, path value, headers, query params); a rule with no
    # matches, or a match with no path, matches the prefix /
    out = []
    for m in lst(rule.get("matches")) or [{}]:
        m = d(m)
        p = d(m.get("path"))
        hs = sorted((str(d(h).get("name", "")).lower(), d(h).get("type", "Exact"), d(h).get("value")) for h in lst(m.get("headers")))
        qs = sorted((str(d(h).get("name", "")), d(h).get("type", "Exact"), d(h).get("value")) for h in lst(m.get("queryParams")))
        out.append((p.get("type", "PathPrefix"), p.get("value", "/"), hs, qs))
    return out


def backends(rule):
    # the back ends that get traffic, as {(name, port): weight}; weight is 1 when absent
    out = {}
    for b in lst(rule.get("backendRefs")):
        b = d(b)
        w = b.get("weight", 1)
        if not isinstance(w, int) or isinstance(w, bool):
            fail("weight %r of %s is not a number; write it without quotes" % (w, b.get("name")))
        if w:
            out[(b.get("name"), b.get("port"))] = w
    return out


def filters(rule, kind):
    return [d(f) for f in lst(rule.get("filters")) if d(f).get("type") == kind]
