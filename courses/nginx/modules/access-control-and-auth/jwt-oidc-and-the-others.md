---
id: jwt-oidc-and-the-others
title: "Tokens, single sign-on and the others"
summary: "NGINX Plus can check JSON Web Tokens itself, require claims, and run an OpenID Connect login without a helper service. Take a token apart to see what nginx would check, learn the Plus directives for JWT, auth_require and OIDC and the open-source way to each result, then build the usual open-source setup, an office network or a single sign-on session, and compare how Apache httpd, HAProxy, Caddy, Traefik, Envoy and the CDNs control access."
minutes: 35
objectives:
  - "Read a JWT's three parts and say what `auth_jwt` checks: the signature with a key set, the expiry, and claims through `auth_jwt_require`"
  - "Name the NGINX Plus directives for JWT, `auth_require` and OIDC, and the open-source way to each: an auth service through `auth_request`, njs, or a service that answers 403"
  - "Describe the oauth2-proxy setup behind `auth_request`: its `/oauth2/auth` answers, the sign-in redirect and the user headers"
  - "Combine an address rule and a single sign-on check with `satisfy any`"
  - "Compare access control in Apache httpd, HAProxy, Caddy, Traefik, Envoy and a CDN with nginx's"
sources:
  - title: "nginx: ngx_http_auth_jwt_module (NGINX Plus)"
    url: https://nginx.org/en/docs/http/ngx_http_auth_jwt_module.html
  - title: "nginx: ngx_http_auth_require_module (NGINX Plus)"
    url: https://nginx.org/en/docs/http/ngx_http_auth_require_module.html
  - title: "nginx: ngx_http_oidc_module (NGINX Plus)"
    url: https://nginx.org/en/docs/http/ngx_http_oidc_module.html
  - title: "nginx: ngx_http_auth_request_module"
    url: https://nginx.org/en/docs/http/ngx_http_auth_request_module.html
  - title: "oauth2-proxy: Nginx integration"
    url: https://oauth2-proxy.github.io/oauth2-proxy/configuration/integrations/nginx
resources:
  - title: "RFC 7519: JSON Web Token (JWT)"
    url: https://www.rfc-editor.org/rfc/rfc7519
    kind: spec
    note: "The token format auth_jwt checks, with the registered claims exp, nbf, iss, sub and aud."
  - title: "OpenID Connect Core 1.0"
    url: https://openid.net/specs/openid-connect-core-1_0.html
    kind: spec
    note: "The Authorization Code Flow that the OIDC module and oauth2-proxy both implement."
---

## A token instead of a session

The last two lessons sent every check to a service. A **JSON Web Token** lets the proxy check by itself: an identity provider signs a small JSON document about the user, the client sends it with every request, usually as `Authorization: Bearer ...`, and anyone with the provider's key can verify it without asking the provider. Make one to see its shape, signed with HMAC-SHA256 and the key `lab-jwt-secret`:

```console runnable
$ h=$(printf '%s' '{"alg":"HS256","typ":"JWT"}' | openssl base64 -A | tr +/ -_ | tr -d =); p=$(printf '%s' '{"sub":"alice","role":"editor","exp":2147483647}' | openssl base64 -A | tr +/ -_ | tr -d =); s=$(printf '%s' "$h.$p" | openssl dgst -sha256 -hmac lab-jwt-secret -binary | openssl base64 -A | tr +/ -_ | tr -d =); echo "$h.$p.$s"
eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiJhbGljZSIsInJvbGUiOiJlZGl0b3IiLCJleHAiOjIxNDc0ODM2NDd9.q9tFAhQi9Q92n37BKKGo8w_lj2vDVVfmgjcJEQR6exI

$ echo "$p" | tr '_-' '/+' | base64 -d; echo
{"sub":"alice","role":"editor","exp":2147483647}
```

- **Three parts, separated by dots**, each base64url like a secure link's signature: the header (which algorithm), the payload (the **claims**), and the signature over the first two.
- **`openssl dgst -sha256 -hmac KEY -binary`**: the HMAC of `header.payload`. A provider usually signs with a private RSA or EC key instead, and publishes the public keys as a JSON Web Key Set.
- **The payload is readable by anyone**: `base64 -d` is all it takes. A JWT is signed, not encrypted (unless it is a JWE), so it must not carry secrets.
- **The claims**: `sub` is the user, `exp` the expiry in epoch seconds, and `role` a claim the provider chose to add.

A proxy that checks a token verifies the signature with the key, refuses it after `exp`, and may require claims, such as `role` being `editor`. Open source nginx has no directive for that. NGINX Plus has three modules for it, which this lesson names and does not run, each with the open-source way to the same result.

## auth_jwt (NGINX Plus)

The [ngx_http_auth_jwt_module](https://nginx.org/en/docs/http/ngx_http_auth_jwt_module.html) (1.11.3) "implements client authorization by validating the provided JSON Web Token (JWT) using the specified keys". It supports signed tokens (JWS), encrypted ones (JWE, 1.19.7) and signed-then-encrypted (Nested, 1.21.0), with the HS, RS, ES and PS families and EdDSA.

```nginx
location /api/ {
    auth_jwt          "api";
    auth_jwt_key_file conf/keys.json;
    auth_jwt_require  $jwt_editor;
    proxy_set_header  X-User $jwt_claim_sub;
    proxy_pass        http://app;
}
```

The directives, all NGINX Plus:

- **`auth_jwt string [token=$variable] | off;`** (`http`, `server`, `location`, `limit_except`): turns the check on, with the string as the realm of the 401. The token comes from `Authorization: Bearer` by default, or from a variable: `auth_jwt "closed site" token=$cookie_auth_token;`.
- **`auth_jwt_key_file file;`**: a JSON Web Key Set on disk. Several may be given (1.21.1).
- **`auth_jwt_key_request uri;`** (1.15.6): fetches the key set by a subrequest, usually to an `internal` location that proxies to the provider's `jwks_uri` with `proxy_cache`, as the docs recommend.
- **`auth_jwt_key_cache time;`** (1.21.4, default `0`): caches keys from files or subrequests.
- **`auth_jwt_leeway time;`** (1.13.10, default `0s`): clock skew allowed when checking `exp` and `nbf`.
- **`auth_jwt_type signed | encrypted | nested;`** (1.19.7, default `signed`).
- **`auth_jwt_require $value ... [error=401 | 403];`** (1.21.2): extra checks; "The authentication will succeed only if all the values are not empty and are not equal to '0'", 401 by default, 403 with `error=403` (1.21.7). The values usually come from a `map` on a claim.
- **`auth_jwt_claim_set $variable name ...;`** and **`auth_jwt_header_set $variable name ...;`** (1.11.10, `http` only): a variable from a nested claim or a header parameter. Plain top-level claims are the variables `$jwt_claim_name` and `$jwt_header_name`.

For the example's `$jwt_editor`, a `map $jwt_claim_role $jwt_editor { editor 1; }` in `http`. `auth_jwt` combines with `allow`, `auth_basic` and `auth_request` through `satisfy` ([the lesson on satisfy](satisfy-and-limit-except)), and it is allowed in `limit_except`, which `auth_request` is not. `auth_delay` delays its 401s like the others'.

**The open-source way:**

- **`auth_request` to a service that checks tokens**: the shape of [the auth_request lesson](auth-request), with the check moved out of nginx. Cache its answers keyed on `$http_authorization`.
- **njs** ([[njs-scripting]]): a `js_set` variable can decode the token and check an HMAC signature with njs's `crypto` module, and the location returns 401 when the variable is empty. Public-key signatures and key sets are more work there; a service is usually simpler.

## auth_require (NGINX Plus)

The [ngx_http_auth_require_module](https://nginx.org/en/docs/http/ngx_http_auth_require_module.html) (1.29.0) "implements variable-based client authorization", using variables from other access modules, `auth_request` and OIDC included:

- **`auth_require $value ... [error=4xx | 5xx];`** (`http`, `server`, `location`, `limit_except`, default `off`): "The access is allowed only if all the variables are not empty and are not equal to '0'. Otherwise, the module returns 403 code", or the code of `error=`.

The docs' example requires a role claim from an OIDC login:

```nginx
map $oidc_claim_role $admin_role {
    "admin" 1;
}

server {
    auth_oidc my_idp;

    location /admin {
        auth_require $admin_role;
    }
}
```

**The open-source way:** let the service decide and answer 403, as labapp's `/status/403` did in place of a service. The `if` that would test an `auth_request_set` variable cannot work, since `if` runs before the access phase, as the auth_request lesson showed.

## The OIDC module (NGINX Plus)

The [ngx_http_oidc_module](https://nginx.org/en/docs/http/ngx_http_oidc_module.html) (1.27.4) makes nginx itself the client of a single sign-on provider: it "implements authentication as a Relying Party in OpenID Connect using the Authorization Code Flow". A user without a session is redirected to the provider, signs in there, comes back to nginx's redirect URI with a code, and nginx exchanges the code for tokens and keeps a session behind a cookie. The docs' example:

```nginx
http {
    resolver 10.0.0.1;

    oidc_provider my_idp {
        issuer        "https://provider.domain";
        client_id     "unique_id";
        client_secret "unique_secret";
    }

    server {
        location / {
            auth_oidc my_idp;
            proxy_set_header username $oidc_claim_sub;
            proxy_pass       http://backend;
        }
    }
}
```

It "expects the OpenID Provider's configuration to be available via metadata and requires dynamic resolver", and it "may still block requests even with `satisfy any`", since a provider might not send the user back. The directives:

- **`oidc_provider name { ... }`** (`http`): a provider, used by `auth_oidc`.
- **`auth_oidc name | off;`** (`http`, `server`, `location`): the check, with `off` to open a location again, such as the page after logout.

Inside `oidc_provider`:

- **`issuer URL;`** and **`client_id string;`**: required. The issuer must match the provider's metadata exactly and use `https`.
- **`client_secret string;`**: how nginx authenticates to the provider.
- **`config_url URL;`**: the metadata, by default `<issuer>/.well-known/openid-configuration`.
- **`redirect_uri uri;`**: where the provider sends the user back, by default `/oidc_callback`.
- **`scope scope ...;`**: by default `openid`, which "is always required by OIDC".
- **`extra_auth_args string;`**: more query arguments for the provider's login URL, such as `"display=page&prompt=login"`.
- **`pkce on | off;`** (1.29.3): PKCE, on automatically when the provider's metadata supports it.
- **`cookie_name name;`**: the session cookie, by default `NGX_OIDC_SESSION`.
- **`session_store name;`**: the key-value zone for sessions, by default an 8-megabyte one per provider.
- **`session_timeout time;`**: by default `8h`.
- **`session_sync_leeway time;`** (1.31.6, default `0`): how long to wait for a session to arrive from another cluster node.
- **`userinfo on | off;`** (1.29.0, default `off`): also fetch the UserInfo claims.
- **`logout_uri uri;`**, **`post_logout_uri uri;`** and **`logout_token_hint on | off;`** (1.29.0): logout, where to go afterwards, and the `id_token_hint` some providers require.
- **`frontchannel_logout_uri uri;`** (1.29.3): the path for front-channel logout, which the provider loads in the user's browser to end the session when the user signs out elsewhere.
- **`ssl_trusted_certificate file;`** (default: the system CA bundle) and **`ssl_crl file;`**: how nginx verifies the provider's endpoints.

The claims become `$oidc_claim_name` variables, and `$oidc_id_token` and `$oidc_access_token` hold the tokens.

## The open-source way: oauth2-proxy behind auth_request

Without Plus, a small service does the OIDC part, and `auth_request` asks it about every request. [oauth2-proxy](https://oauth2-proxy.github.io/oauth2-proxy/configuration/integrations/nginx) is the common choice, and its docs give the nginx side; shortened:

```nginx
location /oauth2/ {
    proxy_pass       http://127.0.0.1:4180;
    proxy_set_header Host                    $host;
    proxy_set_header X-Real-IP               $remote_addr;
    proxy_set_header X-Auth-Request-Redirect $request_uri;
}

location = /oauth2/auth {
    proxy_pass       http://127.0.0.1:4180;
    proxy_set_header Host             $host;
    proxy_set_header X-Real-IP        $remote_addr;
    proxy_set_header X-Forwarded-Uri  $request_uri;
    # nginx auth_request includes headers but not body
    proxy_set_header Content-Length   "";
    proxy_pass_request_body           off;
}

location / {
    auth_request /oauth2/auth;
    error_page 401 = @oauth2_signin;

    auth_request_set $user   $upstream_http_x_auth_request_user;
    auth_request_set $email  $upstream_http_x_auth_request_email;
    proxy_set_header X-User  $user;
    proxy_set_header X-Email $email;

    proxy_pass http://backend/;
}

location @oauth2_signin {
    return 302 /oauth2/sign_in?rd=$scheme://$host$request_uri;
}
```

Every piece is from the auth_request lesson:

- **`/oauth2/auth`** "only returns a 202 Accepted response or a 401 Unauthorized response": a 2xx or a 401, the two answers `auth_request` acts on. The `Content-Length` pair is there for the reason the lesson showed.
- **`/oauth2/`** carries the rest of oauth2-proxy's pages to the browser: the sign-in page, and the callback from the provider. It is not `internal`, because browsers use it.
- **`error_page 401 = @oauth2_signin;`** turns the 401 into a 302 to the sign-in page, with `rd` saying where to come back. The docs warn against the older `error_page 401 =403 /oauth2/sign_in`, since browsers do not follow a `Location` on a 403.
- **`X-Auth-Request-User` and `X-Auth-Request-Email`** come back only when oauth2-proxy runs with `--set-xauthrequest`, and the whole setup "requires `--reverse-proxy` option to be set". With nginx on the same machine, the docs also ask for `--trusted-proxy-ip=127.0.0.1/32`, and the configuration overwrites `X-Real-IP` with `$remote_addr` rather than passing on a value the client sent: the rule from the first lesson's realip section, applied to the auth service.

## What NGINX Plus adds here

| Job | Open source nginx | NGINX Plus |
| --- | --- | --- |
| Check a JWT | `auth_request` to a token service, or njs | `auth_jwt`, `auth_jwt_key_file`, `auth_jwt_key_request` |
| Require a claim or role | the service answers 403 | `auth_jwt_require`, `auth_require` |
| Single sign-on | oauth2-proxy (or similar) behind `auth_request` | `oidc_provider` and `auth_oidc` |
| Keys and sessions | in the service | `auth_jwt_key_cache`, `session_store` in a key-value zone |

```mistakes
- **Putting secrets in a JWT's claims.** The payload is base64, readable by anyone who sees the token.
- **Checking `exp` without allowing for clock skew, or allowing a lot.** Keep clocks in sync; `auth_jwt_leeway` is for seconds, not hours.
- **Copying `if ($jwt_claim_role ...)` or `if ($user ...)` patterns.** `if` runs before the access phase; use `auth_jwt_require`, `auth_require` or the service's 403.
- **Forgetting the `Content-Length` pair in `/oauth2/auth`.** POSTs with a body hang until a timeout.
- **`error_page 401 =403 /oauth2/sign_in`.** Browsers do not follow a 403's Location; use a named location with `return 302`.
```

## Practice

```quiz
id: jw-readable
question: "A JWT's payload holds `{\"sub\":\"alice\",\"role\":\"editor\"}`. Who can read it?"
options:
  - "Only the identity provider"
  - "Only servers with the signing key"
  - text: "Anyone who has the token: the payload is base64url, signed but not encrypted"
    correct: true
  - "Nobody: it is hashed"
explain: "Only a JWE is encrypted. A signed token proves who made it; it hides nothing."
```

```quiz
id: jw-oss
question: "You run open source nginx and need to check JWTs on `/api/`. Which approaches work? Choose all that apply."
options:
  - text: "`auth_request` to a service that verifies the token"
    correct: true
  - text: "njs code that checks the token in a `js_set` variable"
    correct: true
  - "`auth_jwt` with a key file"
  - "`valid_referers` on the issuer's name"
explain: "auth_jwt is NGINX Plus only."
```

```quiz
id: jw-require-code
question: "`auth_jwt_require $is_editor;` fails for a valid token whose role is `viewer`. What does the client get, without an `error=` parameter?"
options:
  - text: "401"
    correct: true
  - "403"
  - "500"
  - "200 with an empty variable"
explain: "auth_jwt_require answers 401 by default and 403 with `error=403`; auth_require answers 403 by default."
```

```quiz
id: jw-oauth2-answers
question: "What does oauth2-proxy's `/oauth2/auth` endpoint answer, according to its docs?"
options:
  - "200 or 302 to the sign-in page"
  - text: "202 Accepted or 401 Unauthorized"
    correct: true
  - "200 or 403"
  - "The protected page itself"
explain: "202 is a 2xx, so auth_request allows the request; 401 goes to `error_page`."
```

```quiz
id: jw-oidc-parts
question: "In NGINX Plus, which two directives are required inside `oidc_provider`?"
options:
  - text: "`issuer` and `client_id`"
    correct: true
  - "`client_secret` and `redirect_uri`"
  - "`config_url` and `scope`"
  - "`cookie_name` and `session_store`"
explain: "The others have defaults or are optional; `redirect_uri` defaults to `/oidc_callback`."
```

```task
id: jw-office-or-sso-task
title: The office, or a signed-in user
goal: |
  The setup started lab-auth on 127.0.0.1:9001 and app1 on 127.0.0.1:8081, and wrote `/etc/nginx/conf.d/sso.conf` for `www.example.test`: `/intranet/` proxies to app1 with no check, and `/login` is a stand-in sign-in page. Change it so that clients from 127.0.0.1 (the office) reach `/intranet/` with no check at all, and everyone else needs a lab-auth session (`Authorization: Bearer lab-token` or the cookie `session=lab-token`), checked by `auth_request` through an internal `location = /auth`. Clients without one get a 302 to `/login?next=` followed by the original URI. app1 gets `X-User` from lab-auth's answer and never a value the client sent. Reload when done.
hints:
  - "`satisfy any;`, `allow 127.0.0.1;`, `deny all;` and `auth_request /auth;` in `/intranet/`."
  - "`auth_request_set $user $upstream_http_x_user;` and `proxy_set_header X-User $user;`: for the office the variable is empty, so the header is dropped."
  - "`error_page 401 = @login;` and `location @login { return 302 /login?next=$request_uri; }`."
  - "The auth location needs `internal`, `proxy_pass_request_body off;` and `proxy_set_header Content-Length \"\";`."
setup: |
  ss -Hltn '( sport = :9001 )' | grep -q . || nlab auth > /dev/null
  ss -Hltn '( sport = :8081 )' | grep -q . || nlab backends 1 > /dev/null
  sudo tee /etc/nginx/conf.d/sso.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name www.example.test;

      location /intranet/ {
          proxy_pass http://127.0.0.1:8081;
      }

      location = /login {
          default_type text/plain;
          return 200 "sign in here\n";
      }
  }
  EOF
  sudo nginx -s reload
checks:
  - name: Outside the office, no session means a redirect to the sign-in page
    run: curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}' --interface 127.0.0.2 http://www.example.test/intranet/news 2>&1
    expect: "302 http://www.example.test/login?next=/intranet/news"
    within: 30
  - name: The office gets in with no session
    run: curl -sS -m 10 http://www.example.test/intranet/news 2>&1 | jq -r .path 2>&1
    expect: "/intranet/news"
  - name: An office client cannot name itself to app1
    run: |
      curl -sS -m 10 -H 'X-User: mallory' http://www.example.test/intranet/news 2>&1 | jq -r '.headers["X-User"] // "none"' 2>&1
    expect: "none"
  - name: Outside the office, the session cookie gets alice in
    run: curl -sS -m 10 -b session=lab-token --interface 127.0.0.2 http://www.example.test/intranet/news 2>&1 | jq -r '.headers["X-User"]' 2>&1
    expect: "alice"
  - name: Clients cannot ask /auth
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' http://www.example.test/auth 2>&1
    expect: "404"
solution: |
  sudo tee /etc/nginx/conf.d/sso.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name www.example.test;

      location /intranet/ {
          satisfy any;
          allow 127.0.0.1;
          deny  all;

          auth_request     /auth;
          auth_request_set $user $upstream_http_x_user;
          error_page       401 = @login;

          proxy_set_header X-User $user;
          proxy_pass       http://127.0.0.1:8081;
      }

      location = /auth {
          internal;
          proxy_pass              http://127.0.0.1:9001;
          proxy_pass_request_body off;
          proxy_set_header        Content-Length "";
          proxy_set_header        X-Original-URI $request_uri;
      }

      location @login {
          return 302 /login?next=$request_uri;
      }

      location = /login {
          default_type text/plain;
          return 200 "sign in here\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

## How others do it

Every server in this course controls access with the same four tools: rules on the client's address, passwords in a file, a call to a service that decides, and tokens it can check itself. They differ in which come built in and how a refusal looks.

| | Address rules | Passwords | Asking a service | Tokens and single sign-on |
| --- | --- | --- | --- | --- |
| **nginx** | `allow`, `deny`, first match wins; realip for proxies | `auth_basic`, a htpasswd file (apr1, SHA, SSHA, PLAIN; bcrypt through crypt(3)) | `auth_request`: 2xx, 401, 403; anything else is 500 | NGINX Plus `auth_jwt` and `auth_oidc`; open source through `auth_request` |
| **Apache httpd** | `Require ip` (mod_authz_host), `RequireAll`/`RequireAny` | `AuthType Basic` with `AuthUserFile` (htpasswd: bcrypt, MD5, SHA1, crypt) | providers such as mod_authnz_ldap; mod_auth_form for a login page | third-party modules |
| **HAProxy** | ACLs on `src` with `http-request deny` | `userlist` and `http_auth()`, checked with crypt(3) | Lua or SPOE agents | the `jwt_verify` converter |
| **Caddy** | `remote_ip` and `client_ip` matchers | `basic_auth` (bcrypt by default) | `forward_auth`, which returns the service's own answer on refusal | through `forward_auth` |
| **Traefik** | IPAllowList middleware | BasicAuth middleware (MD5, SHA1, bcrypt) | ForwardAuth middleware, which returns the service's answer on refusal | through ForwardAuth; JWT and OIDC middlewares in the commercial Traefik Hub |
| **Envoy** | RBAC filter on addresses, headers and certificates | `basic_auth` filter, htpasswd lines, `{SHA}` hashes only | `ext_authz` filter, gRPC or HTTP; a refusal passes on the service's answer, 403 by default | `jwt_authn` filter with local or remote key sets |

**Apache httpd.** [mod_authz_host](https://httpd.apache.org/docs/2.4/mod/mod_authz_host.html) gives `Require ip 10.1.0.0/16` and `Require host`, and the [authentication how-to](https://httpd.apache.org/docs/2.4/howto/auth.html) builds a password area from `AuthType Basic`, `AuthName`, `AuthBasicProvider file`, `AuthUserFile` and `Require valid-user`, with the same htpasswd tool and the same advice to keep the file outside the document tree. Where nginx combines checks with one `satisfy`, Apache nests `<RequireAll>` and `<RequireAny>` blocks, and several `Require` lines outside a block "are implicitly contained within a `<RequireAny>` directive" ([mod_authz_core](https://httpd.apache.org/docs/2.4/mod/mod_authz_core.html)): Apache's default is nginx's `satisfy any`. It has more providers built in: [mod_authnz_ldap](https://httpd.apache.org/docs/2.4/mod/mod_authnz_ldap.html) checks passwords against a directory, and [mod_auth_form](https://httpd.apache.org/docs/2.4/mod/mod_auth_form.html) shows an HTML login form and keeps the session in a mod_session cookie, which nginx would hand to a service.

**HAProxy.** Address rules are ACLs: `acl office src 192.0.2.0/24` and `http-request deny unless office`. Passwords live in a `userlist`, with `user <name> password <hash>`, checked by `http_auth(<userlist>)` and challenged by `http-request auth realm <name>` ([3.2 manual](https://docs.haproxy.org/3.2/configuration.html)). Its hashes go to crypt(3) as nginx's bcrypt does, "so depending on the system's capabilities, different algorithms are supported", and the manual warns that slow hashes "can quickly become a major factor in HAProxy's overall CPU consumption". It verifies tokens itself with the `jwt_verify` converter, as in `http-request deny unless { var(txn.bearer),jwt_verify(txn.jwt_alg,"/path/to/pubkey.pem") 1 }`; anything else is a Lua script or an SPOE agent, a service HAProxy streams requests to.

**Caddy.** [`basic_auth`](https://caddyserver.com/docs/caddyfile/directives/basic_auth) takes users and hashes inline, bcrypt by default, with `caddy hash-password` to make them. [`forward_auth`](https://caddyserver.com/docs/caddyfile/directives/forward_auth) is `auth_request`: "An opinionated directive which proxies a clone of the request to an authentication gateway, which can decide whether handling should continue, or needs to be sent to a login page". It sends a GET with `X-Forwarded-Method` and `X-Forwarded-Uri`, copies the headers named in `copy_headers` on a 2xx, and otherwise sends the service's own response to the client, so a service that answers 302 to its login page just works, where nginx would answer 500. Address rules are [matchers](https://caddyserver.com/docs/caddyfile/matchers): `remote_ip` is the connection's address, `client_ip` the address after `trusted_proxies`, which is realip.

**Traefik.** Access control is middleware on a router. [IPAllowList](https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/ipallowlist/) takes a `sourceRange` list, an `ipStrategy` with `depth` or `excludedIPs` to pick the client's address out of `X-Forwarded-For`, and a `rejectStatusCode`, 403 by default. [BasicAuth](https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/basicauth/) reads `users` or a `usersFile` in htpasswd format. [ForwardAuth](https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/forwardauth/): "If the service answers with a 2XX code, access is granted, and the original request is performed. Otherwise, the response from the authentication server is returned." `authResponseHeaders` is `auth_request_set` with `proxy_set_header` in one list, and it sends the `X-Forwarded-Method`, `-Uri` and `-For` headers that nginx makes you add by hand. Its [JWT](https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/jwt/) and [OIDC](https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/oidc/) middlewares are "available exclusively in Traefik Hub", the commercial edition: the same split as `auth_jwt` and `auth_oidc` in NGINX Plus.

**Envoy.** The [RBAC filter](https://www.envoyproxy.io/docs/envoy/latest/configuration/http/http_filters/rbac_filter) "is used to authorize actions by identified downstream clients": a safe-list (ALLOW) or block-list (DENY) of policies whose principals match addresses, headers or the client certificate's subject, with a shadow mode that logs what it would do without enforcing it. Its [`basic_auth`](https://www.envoyproxy.io/docs/envoy/latest/configuration/http/http_filters/basic_auth_filter) filter reads htpasswd lines but says "only SHA format is currently supported": the unsalted `{SHA}` that nginx's docs say should not be used. [`ext_authz`](https://www.envoyproxy.io/docs/envoy/latest/configuration/http/http_filters/ext_authz_filter) asks a gRPC or HTTP service, and "If the request is unauthorized, Envoy returns a 403 (Forbidden) response", unless the service says otherwise: the [API reference](https://www.envoyproxy.io/docs/envoy/latest/api-v3/extensions/filters/http/ext_authz/v3/ext_authz.proto) sends a denied answer's own status, headers and body to the client, so a 302 to a login page reaches the browser, as with Caddy and Traefik. [`jwt_authn`](https://www.envoyproxy.io/docs/envoy/latest/configuration/http/http_filters/jwt_authn_filter) checks signature, issuer, audiences, `exp` and `nbf` against `local_jwks` or `remote_jwks`, and can forward the payload in a header: open-source Envoy does what `auth_jwt` does in Plus.

**Load balancers and CDNs in front.** A CDN can refuse requests at the edge, by address, country or rule, before they reach nginx. Zero-trust products go further: with [Cloudflare Access](https://developers.cloudflare.com/cloudflare-one/access-controls/policies/), "Cloudflare Access determines who can reach your application by applying the Access policies you configure", with actions Allow, Block, Bypass and Service Auth, and the user signs in to the identity provider at the edge. The origin then gets a signed token in the `Cf-Access-Jwt-Assertion` header and [should validate it](https://developers.cloudflare.com/cloudflare-one/access-controls/applications/http-apps/authorization-cookie/validating-json/), since Cloudflare "signs the token with a key pair unique to your account". For nginx behind it, that is `auth_jwt` with `auth_jwt_key_request` in Plus, or a validating service behind `auth_request`, plus `allow` rules for the CDN's addresses so nobody can go around it.

When you would pick each for this job:

- **nginx**, when the checks must combine freely per location (address, password, service, signed link) and the decision service is yours to write; with Plus, when tokens and single sign-on should need no extra service.
- **Apache httpd**, when passwords live in LDAP or a database and the built-in providers and login form save a service.
- **HAProxy**, when address rules and token checks belong at the load balancer, with Lua or SPOE for the rest.
- **Caddy**, when a forward-auth service that answers redirects should just work, with bcrypt passwords and little configuration.
- **Traefik**, when access rules are middleware labels on containers or Kubernetes objects.
- **Envoy**, when a mesh needs role rules, external authorization and JWT checks in open source, driven by a control plane.
- **A CDN's zero-trust access**, when the sign-in should happen before traffic reaches your network at all.

```quiz
id: ot-forward-redirect
question: "An auth service answers 302 to its login page for users without a session. Which proxies send that 302 on to the client? Choose all that apply."
options:
  - text: "Caddy with `forward_auth`"
    correct: true
  - text: "Traefik with ForwardAuth"
    correct: true
  - text: "Envoy with `ext_authz` and an HTTP service"
    correct: true
  - "nginx with `auth_request`"
explain: "The other three pass a refusal on as the service wrote it. nginx treats any status other than 2xx, 401 and 403 as an error and answers 500; answer 401 and redirect with error_page."
```

```quiz
id: ot-crypt
question: "Which of these hand some password hashes to the system's crypt(3), so the formats they accept depend on the machine? Choose all that apply."
options:
  - text: "nginx, for every format but apr1, SHA, SSHA and PLAIN"
    correct: true
  - text: "HAProxy, for every encrypted password in a userlist"
    correct: true
  - "Caddy's `basic_auth`"
  - "Envoy's `basic_auth` filter"
explain: "Caddy checks bcrypt or argon2id itself, and Envoy only {SHA}. Apache httpd also uses the system's crypt() for htpasswd's crypt format."
```

```quiz
id: ot-jwt-oss
question: "Which of these check JWTs without a separate service and without a commercial edition? Choose all that apply."
options:
  - text: "Envoy's `jwt_authn` filter"
    correct: true
  - text: "HAProxy's `jwt_verify` converter"
    correct: true
  - "Open source nginx's `auth_jwt`"
  - "Apache httpd's mod_authz_host"
explain: "auth_jwt is NGINX Plus only; open source nginx asks a service through auth_request or uses njs."
```
