---
id: apache-access-and-modules
title: "Apache access and modules"
summary: "Who may ask Apache for what: `Require` rules by address from `mod_authz_host`, combined with `<RequireAll>` and `<RequireAny>`, and the `Order`, `Allow` and `Deny` of Apache 2.2 that `mod_access_compat` still reads; passwords with `mod_auth_basic`, `htpasswd`, `AuthUserFile` and `AuthGroupFile`, and what Basic authentication sends; `.htaccess` files and the `AllowOverride` that lets them count; PHP through PHP-FPM, CGI, and what `mod_perl` and `mod_php` did inside the server; and the MPM's limits on processes and threads, seen in `/server-status` and hit with `ab`."
minutes: 50
objectives:
  - Allow and refuse clients by address with `Require ip` and `Require local`, combine rules with `<RequireAll>` and `<RequireAny>`, and read the `Order`, `Allow` and `Deny` lines of `mod_access_compat`
  - Ask for a password with `mod_auth_basic`, keep users with `htpasswd` in an `AuthUserFile` and groups in an `AuthGroupFile`, and say what Basic authentication sends on the wire
  - Let `.htaccess` files change settings with `AllowOverride`, and say what it costs and what they may not do
  - Run PHP through PHP-FPM and a CGI script, and say what `mod_php` and `mod_perl` did inside the server
  - Read the `event` and `prefork` MPMs' limits, see the workers in `/server-status`, and hit `MaxRequestWorkers` with `ab`
sources:
  - title: "Apache HTTP Server: Authentication and Authorization"
    url: https://httpd.apache.org/docs/2.4/howto/auth.html
  - title: "Apache HTTP Server: mod_authz_host"
    url: https://httpd.apache.org/docs/2.4/mod/mod_authz_host.html
  - title: "Apache HTTP Server: mod_authz_core"
    url: https://httpd.apache.org/docs/2.4/mod/mod_authz_core.html
  - title: "Apache HTTP Server: mod_auth_basic"
    url: https://httpd.apache.org/docs/2.4/mod/mod_auth_basic.html
  - title: "Apache HTTP Server: htpasswd"
    url: https://httpd.apache.org/docs/2.4/programs/htpasswd.html
  - title: "Apache HTTP Server: .htaccess files"
    url: https://httpd.apache.org/docs/2.4/howto/htaccess.html
  - title: "Apache HTTP Server: MPM common directives"
    url: https://httpd.apache.org/docs/2.4/mod/mpm_common.html
  - title: "Apache HTTP Server: event"
    url: https://httpd.apache.org/docs/2.4/mod/event.html
resources:
  - title: "Apache HTTP Server: mod_access_compat"
    url: https://httpd.apache.org/docs/2.4/mod/mod_access_compat.html
    kind: reference
    note: "`Order`, `Allow`, `Deny` and `Satisfy`, as Apache 2.2 had them, and why they should not be mixed with `Require`."
  - title: "Apache HTTP Server: prefork"
    url: https://httpd.apache.org/docs/2.4/mod/prefork.html
    kind: reference
    note: "The MPM with a process for each connection, which modules that are not thread-safe need."
  - title: "Apache HTTP Server: mod_proxy_fcgi"
    url: https://httpd.apache.org/docs/2.4/mod/mod_proxy_fcgi.html
    kind: reference
    note: "How Apache hands `.php` files to PHP-FPM over FastCGI."
  - title: "Apache HTTP Server: mod_status"
    url: https://httpd.apache.org/docs/2.4/mod/mod_status.html
    kind: reference
    note: "`/server-status`, its `?auto` form for scripts, and the letters of the scoreboard."
  - title: "Apache HTTP Server: Performance tuning"
    url: https://httpd.apache.org/docs/2.4/misc/perf-tuning.html
    kind: guide
    note: "Sizing `MaxRequestWorkers` to the memory a machine has, and the cost of `.htaccess` and of DNS lookups."
  - title: "mod_perl"
    url: https://perl.apache.org/
    kind: reference
    note: "The Perl interpreter inside Apache: its handlers, and the documentation of mod_perl 2."
---

## Two questions

*Apache* served every page to everyone. Apache 2.4 decides whether a request may have a page by asking two questions, each answered by modules:

- **Authentication**: who is asking? The client sends a user name and a password, and a module checks them against a file or a database.
- **Authorization**: may this client have this page? A **`Require`** line says who may: an address, any user who logged in, a user by name, a group.

A rule by address needs only the second. The lab machine, with the sites of *Apache*'s default page and four directories to protect:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/web-lab

$ sudo systemctl start apache2; echo "ServerName lab1" | sudo tee /etc/apache2/conf-available/servername.conf >/dev/null; sudo a2enconf -q servername; sudo systemctl reload apache2
Enabling conf servername.

$ sudo mkdir /var/www/html/staff /var/www/html/private /var/www/html/team /var/www/html/docs; for d in staff private team docs; do echo "<h1>$d</h1>" | sudo tee /var/www/html/$d/index.html; done
<h1>staff</h1>
<h1>private</h1>
<h1>team</h1>
<h1>docs</h1>
```

`a2enconf -q` says less. The modules that answer the two questions, all but one already on:

| Module | Question | What it gives |
| --- | --- | --- |
| `mod_authz_core` | Authorization | `Require`, `<RequireAll>`, `<RequireAny>`, `<RequireNone>`; `Require all granted` and `all denied` |
| `mod_authz_host` | Authorization | `Require ip`, `Require host`, `Require forward-dns`, `Require local` |
| `mod_authz_user` | Authorization | `Require user`, `Require valid-user` |
| `mod_authz_groupfile` | Authorization | `Require group`, `AuthGroupFile`; off until this lesson turns it on |
| `mod_auth_basic` | Authentication | `AuthType Basic`: the user name and password in the request |
| `mod_authn_core`, `mod_authn_file` | Authentication | `AuthName`; `AuthUserFile`, the file of users that `htpasswd` writes |
| `mod_access_compat` | Both | `Order`, `Allow`, `Deny` and `Satisfy`, as Apache 2.2 had them |

## By address: Require ip

The rules go in a snippet, for one directory:

```console runnable
$ sudo tee /etc/apache2/conf-available/lab-access.conf >/dev/null <<'EOF'
> <Directory /var/www/html/staff>
>     Require ip 192.168.10.11
> </Directory>
> EOF

$ sudo a2enconf lab-access && sudo apache2ctl configtest && sudo systemctl reload apache2
Enabling conf lab-access.
To activate the new configuration, you need to run:
  systemctl reload apache2
Syntax OK
```

**`<Directory /var/www/html/staff>`** applies to that directory and everything under it, and its `Require` replaces the `Require all granted` that `apache2.conf` gives `/var/www/`. From `pc1`, `pc2` and the lab machine itself:

```console runnable
$ sudo ip netns exec pc1 curl -s -w "%{http_code}\n" http://192.168.10.1/staff/; sudo ip netns exec pc2 curl -s -o /dev/null -w "%{http_code}\n" http://192.168.10.1/staff/; curl -s -o /dev/null -w "%{http_code}\n" http://localhost/staff/
<h1>staff</h1>
200
403
403
```

`pc1`, at `192.168.10.11`, gets the page. `pc2` and the lab machine get **`403 Forbidden`**: `localhost` is `::1`, which is not `192.168.10.11` either. The error log says why:

```console runnable
$ sudo tail -n 2 /var/log/apache2/error.log
[Sat Oct 31 20:37:07.465283 2026] [authz_core:error] [pid 468:tid 483] [client 192.168.10.12:51690] AH01630: client denied by server configuration: /var/www/html/staff/
[Sat Oct 31 20:37:07.469392 2026] [authz_core:error] [pid 468:tid 496] [client ::1:55318] AH01630: client denied by server configuration: /var/www/html/staff/

$ sudo ip netns exec pc2 curl -s http://192.168.10.1/staff/ | head -n 5
<!DOCTYPE HTML PUBLIC "-//W3C//DTD HTML 4.01//EN" "http://www.w3.org/TR/html4/strict.dtd">
<html><head>
<title>403 Forbidden</title>
</head><body>
<h1>Forbidden</h1>
```

**`AH01630: client denied by server configuration`** is the line every refusal by a `Require` rule writes, with the client and the path. The client gets Apache's own error page, which tells it nothing more.

## Several rules: RequireAll and RequireAny

The LAN but `pc2`, and the lab machine itself:

```console runnable
$ sudo tee /etc/apache2/conf-available/lab-access.conf >/dev/null <<'EOF'
> <Directory /var/www/html/staff>
>     <RequireAny>
>         Require local
>         <RequireAll>
>             Require ip 192.168.10.0/24
>             Require not ip 192.168.10.12
>         </RequireAll>
>     </RequireAny>
> </Directory>
> EOF

$ sudo apache2ctl configtest && sudo systemctl reload apache2
Syntax OK

$ sudo ip netns exec pc1 curl -s -o /dev/null -w "%{http_code}\n" http://192.168.10.1/staff/; sudo ip netns exec pc2 curl -s -o /dev/null -w "%{http_code}\n" http://192.168.10.1/staff/; curl -s -o /dev/null -w "%{http_code}\n" http://localhost/staff/
200
403
200
```

- **`<RequireAny>`** lets the request in when any rule inside it does: `pc1` and the lab machine.
- **`<RequireAll>`** lets it in only when every rule inside does: in `192.168.10.0/24`, and not `192.168.10.12`. **`Require not`** can only take something away, so it must sit in a `<RequireAll>` with a rule that grants.
- **`Require local`** is `127.0.0.0/8`, `::1`, and a connection whose two ends are the same address, such as the lab machine to its own `192.168.10.1`.
- **`<RequireNone>`** lets the request in when no rule inside does, and is also only for taking away.

Two `Require` lines in a `<Directory>` with no section around them are a `<RequireAny>`. The rules `Require` takes:

| Rule | Lets in |
| --- | --- |
| `Require all granted`, `Require all denied` | Everyone; no one |
| `Require ip 192.168.10.11 10.0.80` | An address, a network as `192.168.10.0/24` or `192.168.10.0/255.255.255.0`, or the first bytes of one, `10.0.80`; IPv6 too, as `2001:db8::/32` |
| `Require local` | The machine itself |
| `Require host lab.example` | A client whose address's reverse lookup is in that domain, and whose name looks up to the same address again: two DNS lookups for each new client, which is why it is rare |
| `Require forward-dns pc1.lab` | A client at the address that name looks up to |
| `Require valid-user`, `Require user alice bob` | Any user who logged in; those users |
| `Require group staff` | The members of a group, from `mod_authz_groupfile` |
| `Require method GET HEAD` | Those methods alone |
| `Require expr "%{HTTP_USER_AGENT} =~ /curl/"` | Any expression Apache's `ap_expr` can test |

## The old way: Order, Allow and Deny

Apache 2.2 had another syntax, and Ubuntu still loads the module that reads it, **`mod_access_compat`**, for old files:

```console runnable
$ sudo tee /etc/apache2/conf-available/lab-access.conf >/dev/null <<'EOF'
> <Directory /var/www/html/staff>
>     Order deny,allow
>     Deny from all
>     Allow from 192.168.10.11 127.0.0.1 ::1
> </Directory>
> EOF

$ sudo apache2ctl configtest && sudo systemctl reload apache2
Syntax OK

$ sudo ip netns exec pc1 curl -s -o /dev/null -w "%{http_code}\n" http://192.168.10.1/staff/; sudo ip netns exec pc2 curl -s -o /dev/null -w "%{http_code}\n" http://192.168.10.1/staff/; curl -s -o /dev/null -w "%{http_code}\n" http://localhost/staff/
200
403
200

$ sudo tail -n 1 /var/log/apache2/error.log
[Sat Oct 31 20:37:09.757920 2026] [access_compat:error] [pid 639:tid 643] [client 192.168.10.12:51704] AH01797: client denied by server configuration: /var/www/html/staff/
```

The same answers, and a refusal from another module, **`AH01797`**. **`Order`** says which list is read first, and the second one wins where both match:

| `Order` | Read | A client in neither list | A client in both |
| --- | --- | --- | --- |
| `deny,allow` | `Deny`, then `Allow` | Let in | Let in: `Allow` came last |
| `allow,deny` | `Allow`, then `Deny` | Refused | Refused: `Deny` came last |

`Order deny,allow` with `Deny from all` refuses everyone that `Allow` does not name, as `Require ip` did. `Allow from` and `Deny from` take addresses, networks, names, and `all`. **`Satisfy Any`**, which 2.2 used to let in either an address or a password, is a `<RequireAny>` now. Without the module, these lines are errors:

```console runnable
$ sudo a2dismod access_compat; sudo apache2ctl configtest; echo "exit $?"
Module access_compat disabled.
To activate the new configuration, you need to run:
  systemctl restart apache2
AH00526: Syntax error on line 2 of /etc/apache2/conf-enabled/lab-access.conf:
Invalid command 'Order', perhaps misspelled or defined by a module not included in the server configuration
exit 1

$ sudo a2enmod -q access_compat
Enabling module access_compat.
```

An old file that fails like this needs the module, or, better, its lines turned into `Require` rules. Where one place has both kinds, Apache combines them in ways that surprise: the upstream documentation says not to mix them.

## Passwords: htpasswd

The users and their passwords go in a file that **`htpasswd`** writes. It comes with Apache's tools:

```console runnable
$ ls -l /usr/bin/htpasswd; dpkg -S /usr/bin/htpasswd
-rwxr-xr-x 1 root root 67952 Oct  5 17:24 /usr/bin/htpasswd
apache2-utils: /usr/bin/htpasswd

$ sudo htpasswd -c -B -b /etc/apache2/passwords alice red-shoes-42
Adding password for user alice
```

- **`-c`** creates the file. On a file that exists, it empties it first: only the first user gets `-c`.
- **`-B`** stores the password as a **bcrypt** hash.
- **`-b`** takes the password from the command line, where it stays in the shell's history and shows in `ps` while `htpasswd` runs. Without `-b`, `htpasswd` asks for it twice and shows nothing, which is the way to set a real password; `-i` reads it from standard input.

Two more users:

```console runnable
$ sudo htpasswd -B -b /etc/apache2/passwords bob blue-hat-7; sudo htpasswd -B -b /etc/apache2/passwords carol green-cap-3; sudo cat /etc/apache2/passwords
Adding password for user bob
Adding password for user carol
alice:$2y$05$HT4XFvKwtsXVlnuL/d21ROjCeoy9N/dwD6JsLENGhYEKvoCn4CQSa
bob:$2y$05$U08SVzCVS3Z4HnPEiCRUUulHkbe9uUXUsy/9OZ/U1A.SvF9qMXKi.
carol:$2y$05$AUxD6BYASc26TYNJqFGs3ufg4pIMeVE7aYOab3p/5TZzkdLiusRSq
```

A line a user: the name, a colon, the hash. **`$2y$`** is bcrypt, **`05`** its cost, the power of two of rounds it runs (`-C` raises it, and each step doubles the time an attacker needs for each guess), then the salt and the hash. The other formats `htpasswd` writes, to compare:

```console runnable
$ sudo htpasswd -b /etc/apache2/passwords dave md5-5; sudo htpasswd -s -b /etc/apache2/passwords erin sha-6; sudo tail -n 2 /etc/apache2/passwords
Adding password for user dave
Adding password for user erin
dave:$apr1$/iTpMVax$9B6W3SkPZSJs/aJOM09MV0
erin:{SHA}nIwlcn/7zMlmS/v1s6iNg4tv7y0=
```

| Option | Prefix | Hash |
| --- | --- | --- |
| `-B` | `$2y$` | bcrypt: slow on purpose, the one to use |
| none, or `-m` | `$apr1$` | Apache's MD5, run 1000 times: the default, and fast to guess at |
| `-s` | `{SHA}` | SHA-1, once and without a salt: two users with the same password get the same line |
| `-2`, `-5` | `$5$`, `$6$` | SHA-256 and SHA-512 crypt |

Removing and checking:

```console runnable
$ sudo htpasswd -D /etc/apache2/passwords dave; sudo htpasswd -D /etc/apache2/passwords erin; sudo htpasswd -v -b /etc/apache2/passwords alice red-shoes-42; sudo htpasswd -v -b /etc/apache2/passwords alice wrong; echo "exit $?"
Deleting password for user dave
Deleting password for user erin
Password for user alice correct.
password verification failed
exit 3

$ echo "secret-pass" | sudo htpasswd -i -B /etc/apache2/passwords frank; sudo htpasswd -D /etc/apache2/passwords frank
Adding password for user frank
Deleting password for user frank
```

**`-D`** deletes a user and **`-v`** checks a password, with exit status `3` when it is wrong. The file belongs outside the `DocumentRoot`, so it is never served, and readable by the server alone:

```console runnable
$ sudo chown root:www-data /etc/apache2/passwords; sudo chmod 640 /etc/apache2/passwords; ls -l /etc/apache2/passwords
-rw-r----- 1 root www-data 199 Oct 31 20:37 /etc/apache2/passwords
```

## Basic authentication

The private directory asks for any user in the file:

```console runnable
$ sudo tee -a /etc/apache2/conf-available/lab-access.conf >/dev/null <<'EOF'
> <Directory /var/www/html/private>
>     AuthType Basic
>     AuthName "Staff only"
>     AuthBasicProvider file
>     AuthUserFile /etc/apache2/passwords
>     Require valid-user
> </Directory>
> EOF

$ sudo apache2ctl configtest && sudo systemctl reload apache2
Syntax OK
```

| Directive | What it sets |
| --- | --- |
| `AuthType Basic` | Authentication by **Basic**, from `mod_auth_basic`: the user name and password in each request |
| `AuthName "Staff only"` | The **realm**: the name a browser shows when it asks for the password, and under which it keeps it for later requests |
| `AuthBasicProvider file` | Where the users are: `file`, the default, is `mod_authn_file`. `dbm`, `dbd` for SQL, and `ldap` are others |
| `AuthUserFile /etc/apache2/passwords` | The file `htpasswd` wrote |
| `Require valid-user` | Any user whose password is right; `Require user alice bob` names them |

Without a password:

```console runnable
$ curl -s -i http://localhost/private/ | head -n 6
HTTP/1.1 401 Unauthorized
Date: Sat, 31 Oct 2026 20:37:10 GMT
Server: Apache/2.4.66 (Ubuntu)
WWW-Authenticate: Basic realm="Staff only"
Content-Length: 496
Content-Type: text/html; charset=iso-8859-1
```

**`401 Unauthorized`** with **`WWW-Authenticate: Basic realm="Staff only"`**: log in, by Basic, for that realm. A browser asks for the password now and sends the request again. curl sends it with **`-u`**:

```console runnable
$ curl -s -u alice:red-shoes-42 http://localhost/private/; curl -s -o /dev/null -w "%{http_code}\n" -u alice:wrong http://localhost/private/
<h1>private</h1>
401

$ curl -s -v -u alice:red-shoes-42 -o /dev/null http://localhost/private/ 2>&1 | grep "^> Authorization"; echo YWxpY2U6cmVkLXNob2VzLTQy | base64 -d; echo
> Authorization: Basic YWxpY2U6cmVkLXNob2VzLTQy
alice:red-shoes-42
```

**`Authorization: Basic`** carries `alice:red-shoes-42` in **base64**, which is a way to write bytes as letters, not a cipher: `base64 -d` reads it back. Anyone who can see the request can read the password, in every request the client sends to that realm. Basic authentication over plain HTTP is for a lab; on a real network it goes over HTTPS, as *TLS on web servers* sets up. The two logs:

```console runnable
$ sudo tail -n 1 /var/log/apache2/error.log; sudo tail -n 2 /var/log/apache2/access.log
[Sat Oct 31 20:37:10.995472 2026] [auth_basic:error] [pid 802:tid 814] [client ::1:55362] AH01617: user alice: authentication failure for "/private/": Password Mismatch
::1 - alice [31/Oct/2026:20:37:10 +0000] "GET /private/ HTTP/1.1" 401 704 "-" "curl/8.18.0"
::1 - alice [31/Oct/2026:20:37:11 +0000] "GET /private/ HTTP/1.1" 200 244 "-" "curl/8.18.0"
```

- **`AH01617 ... Password Mismatch`**: the wrong password. A user not in the file is `AH01618: user ... not found`.
- **`alice`** in the access log is **`%u`**, the user the request named, even on the `401`, where the password was wrong. The `401` line is the wrong password, and the `200` the `-v` request after it.

The modules that did it:

```console runnable
$ sudo apache2ctl -M 2>/dev/null | grep -E "auth|access"
 access_compat_module (shared)
 auth_basic_module (shared)
 authn_core_module (shared)
 authn_file_module (shared)
 authz_core_module (shared)
 authz_host_module (shared)
 authz_user_module (shared)
```

`mod_auth_digest`, the other scheme, sends a hash of the password instead, and is rare now that HTTPS is everywhere.

## Groups: AuthGroupFile

A group file is a line a group: its name, a colon, and its users:

```console runnable
$ printf "staff: alice bob\nsales: carol\n" | sudo tee /etc/apache2/groups
staff: alice bob
sales: carol

$ sudo tee -a /etc/apache2/conf-available/lab-access.conf >/dev/null <<'EOF'
> <Directory /var/www/html/team>
>     AuthType Basic
>     AuthName "Staff team"
>     AuthUserFile /etc/apache2/passwords
>     AuthGroupFile /etc/apache2/groups
>     Require group staff
> </Directory>
> EOF

$ sudo apache2ctl configtest; echo "exit $?"
AH00526: Syntax error on line 17 of /etc/apache2/conf-enabled/lab-access.conf:
Invalid command 'AuthGroupFile', perhaps misspelled or defined by a module not included in the server configuration
exit 1
```

**`AuthGroupFile`** and `Require group` belong to **`mod_authz_groupfile`**, which is off:

```console runnable
$ sudo a2enmod authz_groupfile && sudo apache2ctl configtest && sudo systemctl restart apache2
Considering dependency authz_core for authz_groupfile:
Module authz_core already enabled
Enabling module authz_groupfile.
To activate the new configuration, you need to run:
  systemctl restart apache2
Syntax OK

$ curl -s -u bob:blue-hat-7 http://localhost/team/; curl -s -o /dev/null -w "%{http_code}\n" -u carol:green-cap-3 http://localhost/team/; sudo tail -n 1 /var/log/apache2/error.log
<h1>team</h1>
401
[Sat Oct 31 20:37:12.233985 2026] [authz_core:error] [pid 928:tid 937] [client ::1:55382] AH01631: user carol: authorization failure for "/team/":
```

`a2enmod` turns on the modules a module needs first, here `authz_core`, already on. `bob`, in `staff`, gets in. `carol`'s password is right, and `carol` is not in `staff`: **`AH01631 ... authorization failure`**, where `alice`'s wrong password was an authentication failure. The two questions, answered by two modules, in the error log. A user name may be in several groups, and the file is read again on each request, so a change to it needs no reload.

## .htaccess

An **`.htaccess`** file in a directory holds settings for that directory, which Apache reads on every request, so the owner of a site can change them without touching the server's files. That is what shared hosting is built on. A rule in one:

```console runnable
$ echo "Require all denied" | sudo tee /var/www/html/docs/.htaccess; curl -s -o /dev/null -w "%{http_code}\n" http://localhost/docs/
Require all denied
200
```

`200`: Apache did not read it. `apache2.conf` has **`AllowOverride None`** for `/var/www/`: the files are ignored, and Apache does not even look for them. **`AllowOverride`** says which kinds of directive an `.htaccess` may hold:

```console runnable
$ sudo tee -a /etc/apache2/conf-available/lab-access.conf >/dev/null <<'EOF'
> <Directory /var/www/html/docs>
>     AllowOverride AuthConfig
> </Directory>
> EOF

$ sudo systemctl reload apache2

$ curl -s -o /dev/null -w "%{http_code}\n" http://localhost/docs/; sudo tail -n 1 /var/log/apache2/error.log
403
[Sat Oct 31 20:37:13.344669 2026] [authz_core:error] [pid 1007:tid 1010] [client ::1:55402] AH01630: client denied by server configuration: /var/www/html/docs/
```

The rule counts now. A password in it instead, with no reload:

```console runnable
$ sudo tee /var/www/html/docs/.htaccess >/dev/null <<'EOF'
> AuthType Basic
> AuthName "Docs"
> AuthUserFile /etc/apache2/passwords
> Require user carol
> EOF

$ curl -s -o /dev/null -w "%{http_code}\n" http://localhost/docs/; curl -s -u carol:green-cap-3 http://localhost/docs/
401
<h1>docs</h1>
```

The file is read on each request, so the change counted at once. A directive of a kind `AuthConfig` does not allow:

```console runnable
$ echo "Options +Indexes" | sudo tee -a /var/www/html/docs/.htaccess; curl -s -o /dev/null -w "%{http_code}\n" -u carol:green-cap-3 http://localhost/docs/; sudo tail -n 1 /var/log/apache2/error.log
Options +Indexes
500
[Sat Oct 31 20:37:13.384990 2026] [core:alert] [pid 1007:tid 1012] [client ::1:55432] /var/www/html/docs/.htaccess: Options not allowed here
```

**`500 Internal Server Error`** for the whole directory, and **`Options not allowed here`** in the log: a line an `.htaccess` may not hold breaks every request under it, which is how a site owner finds out. The kinds:

| `AllowOverride` | Lets an `.htaccess` hold |
| --- | --- |
| `None` | Nothing, and Apache does not look for the files |
| `AuthConfig` | `AuthType`, `AuthName`, `AuthUserFile`, `AuthGroupFile`, `Require` |
| `Limit` | `Order`, `Allow`, `Deny` |
| `FileInfo` | `Redirect`, `RewriteRule`, `ErrorDocument`, `AddType`, `SetHandler` and more: what changes how a file is served |
| `Indexes` | `DirectoryIndex`, `IndexOptions`: the listing of a directory |
| `Options=Indexes,FollowSymLinks` | `Options`, with only those options |
| `All` | Everything allowed in an `.htaccess` |

**`AllowOverrideList Redirect RewriteRule`** allows single directives by name instead. The cost is on every request: with an `AllowOverride` other than `None`, Apache looks for an `.htaccess` in each directory from `/` to the file, and reads every one it finds. A setting the server's own files can hold belongs there, read once at start. Clients never see the file:

```console runnable
$ sudo sed -i "/Options +Indexes/d" /var/www/html/docs/.htaccess

$ curl -s -o /dev/null -w "%{http_code}\n" http://localhost/docs/.htaccess; curl -s -o /dev/null -w "%{http_code}\n" http://localhost/.htpasswd
403
403
```

`<FilesMatch "^\.ht">` in `apache2.conf` refuses any name that starts with `.ht`, whether or not the file exists.

## PHP

Apache serves files; a program that makes the page for each request runs beside it. PHP's is **PHP-FPM**, the FastCGI Process Manager, installed and stopped:

```console runnable
$ systemctl is-active php8.5-fpm; ls /etc/php/8.5; ls /etc/php/8.5/fpm/pool.d
inactive
cli  fpm  mods-available
www.conf

$ grep -v -E "^\s*(;|$)" /etc/php/8.5/fpm/pool.d/www.conf
[www]
user = www-data
group = www-data
listen = /run/php/php8.5-fpm.sock
listen.owner = www-data
listen.group = www-data
pm = dynamic
pm.max_children = 5
pm.start_servers = 2
pm.min_spare_servers = 1
pm.max_spare_servers = 3
```

`/etc/php/8.5/cli` is the settings for `php` on the command line, and `fpm` for the server. A **pool**, `[www]`, is a set of PHP processes:

- **`user`**, **`group`**: the account they run as. A pool for each site, each with its own account, keeps one site's scripts from reading another's files.
- **`listen = /run/php/php8.5-fpm.sock`**: a Unix socket that Apache connects to, owned by `www-data`.
- **`pm = dynamic`**, **`pm.max_children = 5`**: between 1 and 3 idle processes, and 5 at most, so no more than 5 PHP requests run at once. `static` keeps `max_children` running; `ondemand` starts them as requests come.

```console runnable
$ sudo systemctl start php8.5-fpm; ps -o user,pid,ppid,args -C php-fpm8.5; ls -l /run/php
USER         PID    PPID COMMAND
root        1095       1 php-fpm: master process (/etc/php/8.5/fpm/php-fpm.conf)
www-data    1096    1095 php-fpm: pool www
www-data    1097    1095 php-fpm: pool www
total 4
lrwxrwxrwx 1 root     root     30 Oct 31 20:37 php-fpm.sock -> /etc/alternatives/php-fpm.sock
-rw-r--r-- 1 root     root      4 Oct 31 20:37 php8.5-fpm.pid
srw-rw---- 1 www-data www-data  0 Oct 31 20:37 php8.5-fpm.sock
```

A master as `root`, and the two processes of `pm.start_servers`. The `s` in `srw-rw----` is a socket. Ubuntu's snippet for Apache:

```console runnable
$ grep -v -E "^\s*(#|$)" /etc/apache2/conf-available/php8.5-fpm.conf
<IfModule !mod_php8.c>
<IfModule proxy_fcgi_module>
    <IfModule setenvif_module>
    SetEnvIfNoCase ^Authorization$ "(.+)" HTTP_AUTHORIZATION=$1
    </IfModule>
    <FilesMatch "\.ph(?:ar|p|tml)$">
        SetHandler "proxy:unix:/run/php/php8.5-fpm.sock|fcgi://localhost"
    </FilesMatch>
    <FilesMatch ".\.phps$">
        Require all denied
    </FilesMatch>
    <FilesMatch "^\.ph(?:ar|p|ps|tml)$">
        Require all denied
    </FilesMatch>
</IfModule>
</IfModule>
```

- **`<IfModule !mod_php8.c>`**: only when `mod_php` is not loaded; the `!` is "not".
- **`SetHandler "proxy:unix:...|fcgi://localhost"`**: a file whose name ends in `.php`, `.phtml` or `.phar` is not sent as it is, but handed to **`mod_proxy_fcgi`**, which sends the request over the socket to PHP-FPM, by the FastCGI protocol, and sends its answer back to the client.
- **`SetEnvIfNoCase ^Authorization$`**: passes the `Authorization` field on, so a PHP script can do its own login.
- The last two refuse `.phps`, PHP source to show, and files named only `.php`.

It needs `mod_proxy_fcgi`, and that `mod_proxy`:

```console runnable
$ sudo a2enmod proxy_fcgi setenvif; sudo a2enconf php8.5-fpm
Considering dependency proxy for proxy_fcgi:
Enabling module proxy.
Enabling module proxy_fcgi.
Module setenvif already enabled
To activate the new configuration, you need to run:
  systemctl restart apache2
Enabling conf php8.5-fpm.
To activate the new configuration, you need to run:
  systemctl reload apache2

$ sudo apache2ctl configtest && sudo systemctl restart apache2
Syntax OK
```

A script that says where it runs:

```console runnable
$ sudo tee /var/www/html/hello.php >/dev/null <<'EOF'
> <?php
> $me = posix_getpwuid(posix_geteuid());
> echo "PHP ", PHP_VERSION, " (", php_sapi_name(), ") as ", $me["name"], ", pid ", getmypid(), "\n";
> echo "for ", $_SERVER["REQUEST_URI"], " from ", $_SERVER["REMOTE_ADDR"], "\n";
> EOF

$ curl -s http://localhost/hello.php?x=1; curl -s -I http://localhost/hello.php | grep -E "^(HTTP|Content-Type)"
PHP 8.5.4 (fpm-fcgi) as www-data, pid 1096
for /hello.php?x=1 from ::1
HTTP/1.1 200 OK
Content-Type: text/html; charset=UTF-8

$ curl -s http://localhost/hello.php; curl -s http://localhost/hello.php
PHP 8.5.4 (fpm-fcgi) as www-data, pid 1096
for /hello.php from ::1
PHP 8.5.4 (fpm-fcgi) as www-data, pid 1097
for /hello.php from ::1
```

- **`fpm-fcgi`** is how the script was run: by PHP-FPM, over FastCGI. On the command line it would be `cli`.
- **`www-data`**, and the **pid** of a pool process, not of Apache: the two requests may land on either of the pool's processes.
- **`$_SERVER`** holds what Apache passed on: the request target with its query, and the client's address, `::1`.

PHP-FPM is a server of its own, and Apache depends on it:

```console runnable
$ sudo systemctl stop php8.5-fpm; curl -s -o /dev/null -w "%{http_code}\n" http://localhost/hello.php; sudo tail -n 1 /var/log/apache2/error.log; sudo systemctl start php8.5-fpm
503
[Sat Oct 31 20:37:14.718451 2026] [proxy_fcgi:error] [pid 1147:tid 1164] [client ::1:55496] AH01079: failed to make connection to backend: localhost
```

**`503 Service Unavailable`** and **`AH01079: failed to make connection to backend`**: nothing listens on the socket. The static pages are still served; only PHP is down.

### mod_php and mod_perl

Before PHP-FPM, PHP ran inside Apache: **`mod_php`**, packaged as `libapache2-mod-php`, loaded the PHP interpreter into every Apache process, and a `.php` file ran in the process that took the request. It was quick to set up and needed no second server, but every Apache process carried PHP, even to send an image, every script ran as the server's account, and PHP's extensions were not safe with threads, so `mod_php` needs the `prefork` MPM below. That is why the snippet above checks for it.

**`mod_perl`** did the same for Perl, and more: it put a Perl interpreter in each Apache process and let Perl code handle any phase of a request, from mapping the URL to a file, to authentication, to writing the log, with database connections kept open between requests. A program written for it was fast in its time, and tied to Apache and to the memory of each process. It is packaged as `libapache2-mod-perl2`, for Apache 2. Perl web programs are now mostly run by servers of their own, through the PSGI interface, behind a proxy as *Reverse proxies and load balancing* sets up, which is where PHP went with PHP-FPM.

### CGI

The oldest way is **CGI**: a new process for every request. Apache runs the program with the request in its environment, and sends back what it prints, header first. `/usr/lib/cgi-bin` is the place for them, which Ubuntu's `serve-cgi-bin.conf` maps to `/cgi-bin/`. A script that takes two seconds, for the next section:

```console runnable
$ printf '%s\n' '#!/bin/sh' 'sleep 2' 'printf "Content-Type: text/plain\r\n\r\n"' 'echo "slept 2 seconds as $(id -un), pid $$"' | sudo tee /usr/lib/cgi-bin/slow >/dev/null; sudo chmod 755 /usr/lib/cgi-bin/slow

$ sudo a2enmod cgid; sudo systemctl restart apache2
Enabling module cgid.
To activate the new configuration, you need to run:
  systemctl restart apache2

$ curl -s http://localhost/cgi-bin/slow; curl -s http://localhost/cgi-bin/slow
slept 2 seconds as www-data, pid 1325
slept 2 seconds as www-data, pid 1328
```

**`mod_cgid`** is CGI for a threaded MPM: forking a process with many threads is costly, so it starts a small process at the start that forks the scripts. A new pid for each request: the process started, ran and ended, which is the cost CGI pays and FastCGI, PHP-FPM and `mod_perl` were made to avoid.

## Processes and threads: the MPM

*Apache*'s `ps` showed two children with 27 threads each. The `event` MPM's settings:

```console runnable
$ grep -v -E "^\s*(#|$)" /etc/apache2/mods-available/mpm_event.conf
StartServers            2
MinSpareThreads         25
MaxSpareThreads         75
ThreadLimit             64
ThreadsPerChild         25
MaxRequestWorkers       150
MaxConnectionsPerChild  0
```

| Directive | What it sets |
| --- | --- |
| `StartServers 2` | Children to start with |
| `ThreadsPerChild 25` | Threads that serve requests in each child, the 25 of the 27 |
| `ThreadLimit 64` | The most `ThreadsPerChild` can be raised to without a restart |
| `MinSpareThreads 25`, `MaxSpareThreads 75` | Idle threads to keep, over all children: Apache starts a child when fewer are idle, and stops one when more are |
| `MaxRequestWorkers 150` | Requests served at once, over all children: here 6 children of 25. A connection beyond it waits in the queue of the listening socket |
| `ServerLimit` | The most children; 16 by default, so `MaxRequestWorkers` can reach 16 × 25 = 400 before it too must be raised |
| `MaxConnectionsPerChild 0` | Connections a child serves before it is replaced; `0` is never. A number is a cure for a module that leaks memory |

With `event`, a connection that is idle between requests waits in the listener thread, not in a worker, so keep-alive costs no worker; a client that is slow to send its request does hold one. `/server-status` shows them, and `?auto` prints it for scripts:

```console runnable
$ curl -s "http://localhost/server-status?auto" | grep -E "^(ServerMPM|Total Accesses|BusyWorkers|IdleWorkers|Processes|Scoreboard)"
ServerMPM: event
Total Accesses: 2
BusyWorkers: 1
IdleWorkers: 49
Processes: 2
Scoreboard: _________________________W________________________....................................................................................................
```

- **`BusyWorkers`**: the threads serving a request, here the one serving this one. **`IdleWorkers`**: the threads waiting for one. **`Processes`**: the children.
- **`Scoreboard`** is a letter a thread: **`_`** waiting, **`W`** sending an answer, **`R`** reading a request, **`K`** keep-alive, **`L`** logging, **`G`** finishing for a graceful restart, and **`.`** a slot with no thread, one for each that `ServerLimit` and `ThreadLimit` leave room for.

**`ab`**, ApacheBench, from the same `apache2-utils`, sends many requests at once:

```console runnable
$ ab -n 2000 -c 50 -q http://localhost/ | grep -E "^(Concurrency|Complete|Failed|Requests per|Time per request)"
Concurrency Level:      50
Complete requests:      2000
Failed requests:        0
Requests per second:    42780.75 [#/sec] (mean)
Time per request:       1.169 [ms] (mean)
Time per request:       0.023 [ms] (mean, across all concurrent requests)
```

**`-n 2000`** requests, **`-c 50`** at a time, **`-q`** without the progress lines. Two thousand requests for a file in memory took a few hundredths of a second; the first `Time per request` is how long each client waited, and the second the server's time per request, `-c` times less. A page this cheap never fills the workers. Slow requests do. Limits small enough to hit:

```console runnable
$ sudo tee /etc/apache2/conf-available/lab-limits.conf >/dev/null <<'EOF'
> <IfModule mpm_event_module>
>     StartServers 1
>     ServerLimit 1
>     ThreadsPerChild 4
>     MinSpareThreads 1
>     MaxSpareThreads 5
>     MaxRequestWorkers 4
> </IfModule>
> EOF

$ sudo a2enconf -q lab-limits && sudo apache2ctl configtest && sudo systemctl restart apache2
Enabling conf lab-limits.
Syntax OK

$ ps -o user,pid,ppid,nlwp,args -C apache2
USER         PID    PPID NLWP COMMAND
root        1368       1    1 /usr/sbin/apache2 -k start -DFOREGROUND
www-data    1371    1368    1 /usr/sbin/apache2 -k start -DFOREGROUND
www-data    1372    1368    6 /usr/sbin/apache2 -k start -DFOREGROUND
```

`conf-enabled` is read after `mods-enabled`, so these lines come after `mpm_event.conf`'s and win. One child, with six threads: the four workers, the listener and the process's own. The child of one thread is `mod_cgid`'s process, which forks the scripts. One child keeps the waiting connections in one queue: each child's listener takes connections for its own workers only, and with two children of two workers the rounds below come out uneven.

Twelve clients at once for the CGI script, which takes two seconds. `ab` would do, but it sends its first request alone and the rest after it, which blurs the rounds; twelve `curl`s in the background, in a subshell so the shell prints no job numbers, start together. Each prints how long it waited, cut to whole seconds, and `uniq -c` counts them:

```console runnable
$ (for i in $(seq 12); do curl -s -o /dev/null -w "%{time_total}\n" http://localhost/cgi-bin/slow & done; wait) | cut -d. -f1 | sort -n | uniq -c
      4 2
      4 4
      4 6

$ sudo grep AH00484 /var/log/apache2/error.log | tail -n 1
[Sat Oct 31 20:37:22.190011 2026] [mpm_event:error] [pid 1368:tid 1368] AH00484: server reached MaxRequestWorkers setting, consider raising the MaxRequestWorkers setting
```

Four workers, twelve requests of two seconds: four clients got their answer after two seconds, four after four, and four after six, and none failed. The eight that found no worker waited, and **`AH00484: server reached MaxRequestWorkers setting`** is the line that says it happened. While they wait, they are connections the kernel has taken and Apache has not:

```console runnable
$ (for i in $(seq 12); do curl -s -o /dev/null http://localhost/cgi-bin/slow & done; sleep 1; ss -Hltn "sport = :80"; wait)
LISTEN 8      511    *:80 *:*
```

For a listening socket, `ss` shows in **`Recv-Q`** the connections waiting in its queue to be taken, and in **`Send-Q`** how many it may hold, `ListenBacklog`, 511. The `event` listener takes a connection only when a worker is free to serve it. On a real server, `AH00484`, and clients that wait while the machine is idle, are the signs the limit is too low; a limit too high is a machine out of memory, as each worker can hold the memory of a request. `/server-status` itself needs a worker, so it is slow to answer just when it would say most.

### prefork

**`prefork`** is the MPM with no threads: a child for each connection. It is what `mod_php` needs:

```console runnable
$ sudo a2disconf -q lab-limits; sudo a2dismod -q mpm_event; sudo a2enmod mpm_prefork; sudo apache2ctl configtest && sudo systemctl restart apache2
Conf lab-limits disabled.
Module mpm_event disabled.
Considering conflict mpm_event for mpm_prefork:
Considering conflict mpm_worker for mpm_prefork:
Enabling module mpm_prefork.
To activate the new configuration, you need to run:
  systemctl restart apache2
Syntax OK

$ ps -o user,pid,ppid,nlwp,args -C apache2; apache2ctl -V | grep -A2 "Server MPM"
USER         PID    PPID NLWP COMMAND
root        1540       1    1 /usr/sbin/apache2 -k start -DFOREGROUND
www-data    1543    1540    1 /usr/sbin/apache2 -k start -DFOREGROUND
www-data    1544    1540    1 /usr/sbin/apache2 -k start -DFOREGROUND
www-data    1545    1540    1 /usr/sbin/apache2 -k start -DFOREGROUND
www-data    1546    1540    1 /usr/sbin/apache2 -k start -DFOREGROUND
www-data    1547    1540    1 /usr/sbin/apache2 -k start -DFOREGROUND
www-data    1548    1540    1 /usr/sbin/apache2 -k start -DFOREGROUND
Server MPM:     prefork
  threaded:     no
    forked:     yes (variable process count)

$ grep -v -E "^\s*(#|$)" /etc/apache2/mods-available/mpm_prefork.conf
StartServers            5
MinSpareServers         5
MaxSpareServers         10
MaxRequestWorkers       150
MaxConnectionsPerChild  0
```

Six children of one thread: the five of `StartServers`, and `mod_cgid`'s. A child for each request in flight, and the spares counted in processes: **`MinSpareServers`** and **`MaxSpareServers`**. `MaxRequestWorkers 150` is 150 processes here, each with its own memory, where `event` needed 6. **`worker`**, the third MPM, is `event` without the listener that holds idle connections. PHP through PHP-FPM does not care which MPM Apache runs:

```console runnable
$ curl -s http://localhost/hello.php
PHP 8.5.4 (fpm-fcgi) as www-data, pid 1229
for /hello.php from ::1

$ sudo a2dismod -q mpm_prefork; sudo a2enmod -q mpm_event; sudo apache2ctl configtest && sudo systemctl restart apache2; apache2ctl -V | grep "Server MPM"
Module mpm_prefork disabled.
Enabling module mpm_event.
Syntax OK
Server MPM:     event
```

## Cleaning up

```console runnable
$ sudo systemctl stop apache2 php8.5-fpm
```

```mistakes
- **Running `htpasswd -c` to add a user.** `-c` creates the file, and empties one that exists: every other user is gone. Only the first user gets `-c`.
- **Keeping the password file in the `DocumentRoot`.** `<FilesMatch "^\.ht">` protects only names that start with `.ht`; `/var/www/html/passwords` would be served to anyone. Keep it in `/etc/apache2`, readable by `www-data` alone.
- **Basic authentication over plain HTTP.** The password is in base64 in every request, which anyone on the path reads back. Serve it over HTTPS.
- **Writing an `.htaccess` that Apache never reads.** With `AllowOverride None`, the file is ignored and nothing says so. `AllowOverride AuthConfig` for the directory, in the server's files, turns it on.
- **`AllowOverride All` for a site owner who needs a password.** Any `.htaccess` under it may then set handlers and rewrite rules, and Apache looks for the files in every directory on every request. Allow the kinds it needs.
- **Mixing `Require` with `Order`, `Allow` and `Deny` in one place.** Apache combines them in ways that surprise. Turn the old lines into `Require` rules.
- **Expecting `Require not ip` to work alone.** It only takes away: it goes in a `<RequireAll>` with a rule that grants.
- **Blaming Apache for a `503` from a `.php` page.** `AH01079: failed to make connection to backend` is PHP-FPM down; `systemctl status php8.5-fpm` is the next place to look.
- **Raising `MaxRequestWorkers` past the memory the machine has.** Each worker can hold a request's memory, more with a module in the process. A server that swaps is slower than one whose clients wait in the queue.
```

```quiz
id: acc-two-steps
question: "`carol` sends the right password for `/team/`, which has `Require group staff`, and gets `401` with `AH01631: user carol: authorization failure` in the error log. Which step refused carol?"
options:
  - text: "Authorization: Apache knows who the user is, and carol is not in `staff`"
    correct: true
  - "Authentication: the password is wrong"
  - "`mod_access_compat`: the client's address is not allowed"
  - "`AllowOverride`: the group file is in an `.htaccess`"
explain: "A wrong password is an authentication failure, `AH01617`. `AH01631` comes after it: the user is known, and the `Require` rule does not let carol in."
```

```quiz
id: acc-require-any
question: "A directory has `<RequireAny>` with `Require local`, and a `<RequireAll>` with `Require ip 192.168.10.0/24` and `Require not ip 192.168.10.12`. Which clients get in?"
options:
  - text: "The machine itself, and the LAN but `192.168.10.12`"
    correct: true
  - "Only `192.168.10.12`"
  - "The LAN alone, as `Require local` is inside a `<RequireAny>`"
  - "No one, as `Require not` refuses everyone"
explain: "`<RequireAny>` lets in a client that any of its rules lets in: `local`, or the `<RequireAll>`, which needs both the network and not that address."
```

```quiz
id: acc-order
question: "A directory has `Order deny,allow`, `Deny from all` and `Allow from 192.168.10.11`. Which clients get in?"
options:
  - text: "`192.168.10.11` alone"
    correct: true
  - "Everyone but `192.168.10.11`"
  - "No one: `Deny from all` matches every client"
  - "Everyone: `Order deny,allow` lets in by default"
explain: "`deny,allow` reads `Deny` first and `Allow` second, and the second wins where both match. `192.168.10.11` is in both, and gets in; every other client is in `Deny` alone."
```

```quiz
id: acc-basic
question: "A client sends `Authorization: Basic YWxpY2U6cmVkLXNob2VzLTQy`. What is in it?"
options:
  - text: "The user name and password, `alice:red-shoes-42`, in base64, which anyone can read back"
    correct: true
  - "A bcrypt hash of the password"
  - "A token the server gave the client after it logged in"
  - "The password, encrypted with the server's key"
explain: "Basic authentication sends the name and password in every request, in base64, which is a way to write bytes, not a cipher. Only HTTPS keeps them from others on the path."
```

```quiz
id: acc-htaccess-none
question: "`/var/www/html/docs/.htaccess` holds `Require all denied`, and the directory is still served to everyone. Why?"
options:
  - text: "`AllowOverride None` applies to the directory, so Apache does not read `.htaccess` files there"
    correct: true
  - "Apache must be reloaded after an `.htaccess` changes"
  - "`Require` is not allowed in an `.htaccess`"
  - "The file must be called `.htpasswd`"
explain: "`apache2.conf` gives `/var/www/` `AllowOverride None`. With `AllowOverride AuthConfig`, the `Require` counts, and changes to the file count on the next request, with no reload."
```

```quiz
id: acc-htaccess-500
question: "A directory has `AllowOverride AuthConfig`, and its `.htaccess` gains the line `Options +Indexes`. What do requests under it get?"
options:
  - text: "`500 Internal Server Error`, and `Options not allowed here` in the error log"
    correct: true
  - "The directory listing, as `Options` is ignored"
  - "`403 Forbidden`"
  - "The pages as before: Apache skips the line"
explain: "A directive of a kind `AllowOverride` does not allow breaks every request under the file. `Options` needs `AllowOverride Options`, or `All`."
```

```quiz
id: acc-fpm
question: "`systemctl stop php8.5-fpm`. What do clients of Apache get?"
options:
  - text: "`503` for `.php` pages, and the static pages as before"
    correct: true
  - "`503` for every page, as Apache depends on PHP-FPM"
  - "The PHP source of the `.php` pages"
  - "The `.php` pages, run by Apache instead"
explain: "`mod_proxy_fcgi` hands `.php` files to PHP-FPM's socket, and answers `503` when nothing listens there. The rest of the site does not go through it."
```

```quiz
id: acc-workers
question: "The `event` MPM has `MaxRequestWorkers 4`, and twelve clients ask at once for a page that takes two seconds to make. What happens?"
options:
  - text: "Four are served at a time and eight wait in the queue: all twelve are done in about six seconds, and the error log says `AH00484`"
    correct: true
  - "Four are served and eight get `503`"
  - "Apache starts more workers, as the limit counts only idle ones"
  - "All twelve are served in two seconds, as `event` does not use a thread for each request"
explain: "A connection beyond `MaxRequestWorkers` waits in the queue of the listening socket until a worker is free. `event` saves workers on idle keep-alive connections, not on requests being served."
```

```task
id: access-by-address
title: Only some addresses
goal: |
  In the lab machine, `web-lab` is running and Apache serves `/var/www/html/reports` to everyone. Let only `pc1`, at `192.168.10.11`, and the lab machine itself see it: `pc2` must get `403 Forbidden`.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/web-lab; mkdir -p /var/www/html/reports; echo "<h1>Reports</h1>" > /var/www/html/reports/index.html; systemctl start apache2'
hints:
  - 'A `<Directory /var/www/html/reports>` section, in a snippet in `/etc/apache2/conf-available` that `a2enconf` turns on.'
  - 'Two `Require` lines in it, with no section around them, let in a client that either lets in: `Require local` and `Require ip 192.168.10.11`.'
  - '`sudo apache2ctl configtest`, `sudo systemctl reload apache2`, then `sudo ip netns exec pc2 curl -I http://192.168.10.1/reports/`.'
checks:
  - name: pc1 gets the reports, and pc2 gets 403
    run: |
      lab run 'for i in $(seq 20); do a=$(ip netns exec pc1 curl -s -o /dev/null -w "%{http_code}" http://192.168.10.1/reports/); b=$(ip netns exec pc2 curl -s -o /dev/null -w "%{http_code}" http://192.168.10.1/reports/); [ "$a $b" = "200 403" ] && break; sleep 0.5; done; echo "pc1 $a, pc2 $b"'
    expect: "pc1 200, pc2 403"
  - name: the lab machine itself gets the reports
    run: |
      lab run 'curl -s http://localhost/reports/'
    expect: "<h1>Reports</h1>"
solution: |
  lab run 'printf "%s\n" "<Directory /var/www/html/reports>" "    Require local" "    Require ip 192.168.10.11" "</Directory>" > /etc/apache2/conf-available/reports.conf; a2enconf reports; systemctl reload apache2'
```

```task
id: access-group
title: A password and a group
goal: |
  In the lab machine, Apache serves `/var/www/html/payroll` to everyone. Ask for a password there and let in only the group `finance`. Make `/etc/apache2/payroll.passwd` with two users, `dana` with the password `ledger-19` and `eli` with `ledger-20`, and `/etc/apache2/payroll.groups` with `dana` alone in `finance`. `dana` gets the page; `eli`, who is a user but not in `finance`, and a client with no password do not.
setup: |
  lab stop
  lab run 'mkdir -p /var/www/html/payroll; echo "<h1>Payroll</h1>" > /var/www/html/payroll/index.html; systemctl start apache2'
hints:
  - '`sudo htpasswd -c -B -b /etc/apache2/payroll.passwd dana ledger-19` makes the file; add `eli` without `-c`.'
  - 'The group file is a line `finance: dana`. `AuthGroupFile` and `Require group` need `sudo a2enmod authz_groupfile`, and a restart.'
  - 'A `<Directory /var/www/html/payroll>` with `AuthType Basic`, an `AuthName`, `AuthUserFile`, `AuthGroupFile` and `Require group finance`.'
checks:
  - name: dana gets the page, and a client with no password gets 401
    run: |
      lab run 'for i in $(seq 20); do a=$(curl -s -u dana:ledger-19 http://localhost/payroll/); b=$(curl -s -o /dev/null -w "%{http_code}" http://localhost/payroll/); [ "$a $b" = "<h1>Payroll</h1> 401" ] && break; sleep 0.5; done; echo "$a $b"'
    expect: "<h1>Payroll</h1> 401"
  - name: eli is a user in payroll.passwd, and is refused
    run: |
      lab run 'htpasswd -v -b /etc/apache2/payroll.passwd eli ledger-20 >/dev/null 2>&1 && printf "eli is a user, "; curl -s -o /dev/null -w "%{http_code}\n" -u eli:ledger-20 http://localhost/payroll/'
    expect: "eli is a user, 401"
solution: |
  lab run 'htpasswd -c -B -b /etc/apache2/payroll.passwd dana ledger-19; htpasswd -B -b /etc/apache2/payroll.passwd eli ledger-20; echo "finance: dana" > /etc/apache2/payroll.groups; a2enmod authz_groupfile; printf "%s\n" "<Directory /var/www/html/payroll>" "    AuthType Basic" "    AuthName Payroll" "    AuthUserFile /etc/apache2/payroll.passwd" "    AuthGroupFile /etc/apache2/payroll.groups" "    Require group finance" "</Directory>" > /etc/apache2/conf-available/payroll.conf; a2enconf payroll; systemctl restart apache2'
```

```task
id: access-htaccess
title: .htaccess, and only for passwords
goal: |
  In the lab machine, `/var/www/html/wiki/.htaccess` asks for a password, for the user `wiki` with the password `pages-77`, and `/var/www/html/wiki/raw/.htaccess` turns on directory listings with `Options +Indexes`. Apache reads neither. Let `.htaccess` files in `/var/www/html/wiki` and below set authentication and access rules, and nothing else: the password must work, and the `Options` line must be refused.
setup: |
  lab stop
  lab run 'mkdir -p /var/www/html/wiki/raw; echo "<h1>Wiki</h1>" > /var/www/html/wiki/index.html; echo "<h1>Raw</h1>" > /var/www/html/wiki/raw/index.html; htpasswd -v -b /etc/apache2/wiki.passwd wiki pages-77 >/dev/null 2>&1 || htpasswd -c -B -b /etc/apache2/wiki.passwd wiki pages-77; printf "%s\n" "AuthType Basic" "AuthName Wiki" "AuthUserFile /etc/apache2/wiki.passwd" "Require valid-user" > /var/www/html/wiki/.htaccess; echo "Options +Indexes" > /var/www/html/wiki/raw/.htaccess; systemctl start apache2'
hints:
  - '`apache2.conf` gives `/var/www/` `AllowOverride None`. A `<Directory /var/www/html/wiki>` of your own, in a snippet, can say otherwise.'
  - '`AllowOverride AuthConfig` allows `AuthType`, `AuthUserFile` and `Require`, and not `Options`.'
  - 'After a reload, `curl -u wiki:pages-77 http://localhost/wiki/raw/` should get `500`, and `Options not allowed here` in the error log.'
checks:
  - name: the wiki asks for a password, and wiki gets in
    run: |
      lab run 'for i in $(seq 20); do a=$(curl -s -o /dev/null -w "%{http_code}" http://localhost/wiki/); b=$(curl -s -u wiki:pages-77 http://localhost/wiki/); [ "$a $b" = "401 <h1>Wiki</h1>" ] && break; sleep 0.5; done; echo "$a $b"'
    expect: "401 <h1>Wiki</h1>"
  - name: the Options line in raw/.htaccess is refused
    run: |
      lab run 'curl -s -o /dev/null -w "%{http_code}\n" -u wiki:pages-77 http://localhost/wiki/raw/'
    expect: "500"
solution: |
  lab run 'printf "%s\n" "<Directory /var/www/html/wiki>" "    AllowOverride AuthConfig" "</Directory>" > /etc/apache2/conf-available/wiki.conf; a2enconf wiki; systemctl reload apache2'
```
