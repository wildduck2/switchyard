# What of nginx this course covers

Every page of the nginx documentation under `https://nginx.org/en/docs/` (written here without that prefix), and every
directive in its alphabetical index, `dirindex.html`, goes to the module that teaches it. The last table lists each
product the course compares with nginx and every module that must name it. `bun tools/coverage.ts check <module>`
lists the pages and directives a module's lessons never mention, `pages` and `directives` refuse a page or a
directive with no owner, and `lint <module>` refuses a wait loop with no bound, a check that sleeps instead of
polling, a curl with no `-m`, a typed solution that would hang the terminal, and a setup or check whose `pkill -f` or
`pgrep -f` matches its own text.

Every row has one owner, in one of three forms:

- `` `module` `` or `` `module/lesson` ``: that module, or that lesson of it, teaches the row and shows it working on
  the lab's node. Owners start as modules; the lead narrows them to lessons as the lessons are written.
- `` `module` (Plus only: named, not run) ``: an NGINX Plus page or directive. The module names it, says what it does
  and how open-source nginx gets the same result, and the lab never runs it.
- `` `module` (out of scope: <reason>) ``: named and explained there, not run, for the reason given: a Windows page,
  a directive nginx no longer accepts, or a module the lab does not install.

A lesson mentions a page when the page's full URL appears in it (`https://nginx.org/en/docs/http/websocket.html`,
an anchor after it is fine; the docs and njs indexes also count by their folder URL). It mentions a directive when
the directive's name starts an inline code span, or a statement inside one: `` `proxy_pass` `` and
`` `location / { proxy_pass http://app; }` `` both mention `proxy_pass`; a fenced nginx block does not.

## Docs pages

The module reference pages, the guides and how-tos, the FAQ and the njs pages, from the docs index at
`https://nginx.org/en/docs/` and the njs index. A page whose directives several modules share goes to the module whose
topic the page is.

| Page | Owner |
| --- | --- |
| `beginners_guide.html` | `installing-and-running` |
| `configure.html` | `modules-and-building-from-source` |
| `contributing_changes.html` | `modules-and-building-from-source` |
| `control.html` | `reloads-and-upgrades` |
| `debugging_log.html` | `troubleshooting` |
| `dev/development_guide.html` | `modules-and-building-from-source` |
| `dirindex.html` | `the-configuration-language` |
| `events.html` | `performance-tuning` |
| `faq.html` | `troubleshooting` |
| `faq/accept_failed.html` | `troubleshooting` |
| `faq/chunked_encoding_from_backend.html` | `reverse-proxy-basics` |
| `faq/daemon_master_process_off.html` | `nginx-in-containers` |
| `faq/license_copyright.html` | `what-nginx-is` |
| `faq/variables_in_config.html` | `variables-and-maps` |
| `hash.html` | `the-configuration-language` |
| `howto_build_on_win32.html` | `modules-and-building-from-source` (out of scope: Windows only; named, not run) |
| `http/configuring_https_servers.html` | `tls-in-nginx` |
| `http/converting_rewrite_rules.html` | `rewrites-and-redirects` |
| `http/load_balancing.html` | `upstreams-and-load-balancing` |
| `http/ngx_http_access_module.html` | `access-control-and-auth` |
| `http/ngx_http_acme_module.html` | `certificates-and-acme` |
| `http/ngx_http_addition_module.html` | `compression-and-response-filters` |
| `http/ngx_http_api_module.html` | `observability` (Plus only: named, not run) |
| `http/ngx_http_auth_basic_module.html` | `access-control-and-auth` |
| `http/ngx_http_auth_jwt_module.html` | `access-control-and-auth` (Plus only: named, not run) |
| `http/ngx_http_auth_request_module.html` | `access-control-and-auth` |
| `http/ngx_http_auth_require_module.html` | `access-control-and-auth` (Plus only: named, not run) |
| `http/ngx_http_autoindex_module.html` | `serving-static-content` |
| `http/ngx_http_browser_module.html` | `variables-and-maps` |
| `http/ngx_http_charset_module.html` | `compression-and-response-filters` |
| `http/ngx_http_core_module.html` | `servers-and-locations` |
| `http/ngx_http_dav_module.html` | `fastcgi-uwsgi-and-scgi` |
| `http/ngx_http_db_module.html` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `http/ngx_http_empty_gif_module.html` | `serving-static-content` |
| `http/ngx_http_f4f_module.html` | `compression-and-response-filters` (Plus only: named, not run) |
| `http/ngx_http_fastcgi_module.html` | `fastcgi-uwsgi-and-scgi` |
| `http/ngx_http_flv_module.html` | `compression-and-response-filters` |
| `http/ngx_http_geo_module.html` | `variables-and-maps` |
| `http/ngx_http_geoip_module.html` | `variables-and-maps` |
| `http/ngx_http_grpc_module.html` | `grpc-and-http2-backends` |
| `http/ngx_http_gunzip_module.html` | `compression-and-response-filters` |
| `http/ngx_http_gzip_module.html` | `compression-and-response-filters` |
| `http/ngx_http_gzip_static_module.html` | `compression-and-response-filters` |
| `http/ngx_http_headers_module.html` | `headers-and-cors` |
| `http/ngx_http_hls_module.html` | `compression-and-response-filters` (Plus only: named, not run) |
| `http/ngx_http_image_filter_module.html` | `compression-and-response-filters` |
| `http/ngx_http_index_module.html` | `serving-static-content` |
| `http/ngx_http_internal_redirect_module.html` | `rewrites-and-redirects` (Plus only: named, not run) |
| `http/ngx_http_js_module.html` | `njs-scripting` |
| `http/ngx_http_json_module.html` | `variables-and-maps` |
| `http/ngx_http_keyval_module.html` | `njs-scripting` (Plus only: named, not run) |
| `http/ngx_http_limit_conn_module.html` | `rate-and-connection-limits` |
| `http/ngx_http_limit_req_module.html` | `rate-and-connection-limits` |
| `http/ngx_http_log_module.html` | `logging` |
| `http/ngx_http_map_module.html` | `variables-and-maps` |
| `http/ngx_http_memcached_module.html` | `fastcgi-uwsgi-and-scgi` |
| `http/ngx_http_mirror_module.html` | `websockets-and-streaming` |
| `http/ngx_http_mp4_module.html` | `compression-and-response-filters` |
| `http/ngx_http_num_map_module.html` | `variables-and-maps` (Plus only: named, not run) |
| `http/ngx_http_oidc_module.html` | `access-control-and-auth` (Plus only: named, not run) |
| `http/ngx_http_perl_module.html` | `njs-scripting` (out of scope: nginx-module-perl is not in the lab; named, not run) |
| `http/ngx_http_proxy_module.html` | `reverse-proxy-basics` |
| `http/ngx_http_proxy_protocol_vendor_module.html` | `stream-tcp-and-udp` (Plus only: named, not run) |
| `http/ngx_http_random_index_module.html` | `serving-static-content` |
| `http/ngx_http_realip_module.html` | `reverse-proxy-basics` |
| `http/ngx_http_referer_module.html` | `access-control-and-auth` |
| `http/ngx_http_rewrite_module.html` | `rewrites-and-redirects` |
| `http/ngx_http_scgi_module.html` | `fastcgi-uwsgi-and-scgi` |
| `http/ngx_http_secure_link_module.html` | `access-control-and-auth` |
| `http/ngx_http_session_log_module.html` | `logging` (Plus only: named, not run) |
| `http/ngx_http_slice_module.html` | `caching-in-depth` |
| `http/ngx_http_split_clients_module.html` | `variables-and-maps` |
| `http/ngx_http_ssi_module.html` | `compression-and-response-filters` |
| `http/ngx_http_ssl_module.html` | `tls-in-nginx` |
| `http/ngx_http_status_module.html` | `observability` (Plus only: discontinued in 1.13.10 for the api module; named, not run) |
| `http/ngx_http_stub_status_module.html` | `observability` |
| `http/ngx_http_sub_module.html` | `compression-and-response-filters` |
| `http/ngx_http_tunnel_module.html` | `websockets-and-streaming` |
| `http/ngx_http_upstream_conf_module.html` | `upstreams-and-load-balancing` (Plus only: discontinued in 1.13.10 for the api module; named, not run) |
| `http/ngx_http_upstream_hc_module.html` | `health-failover-and-affinity` (Plus only: named, not run) |
| `http/ngx_http_upstream_module.html` | `upstreams-and-load-balancing` |
| `http/ngx_http_userid_module.html` | `variables-and-maps` |
| `http/ngx_http_uwsgi_module.html` | `fastcgi-uwsgi-and-scgi` |
| `http/ngx_http_v2_module.html` | `http2-and-http3` |
| `http/ngx_http_v3_module.html` | `http2-and-http3` |
| `http/ngx_http_xslt_module.html` | `compression-and-response-filters` |
| `http/request_processing.html` | `servers-and-locations` |
| `http/server_names.html` | `servers-and-locations` |
| `http/websocket.html` | `websockets-and-streaming` |
| `index.html` | `what-nginx-is` |
| `install.html` | `installing-and-running` |
| `mail/ngx_mail_auth_http_module.html` | `stream-tcp-and-udp` |
| `mail/ngx_mail_core_module.html` | `stream-tcp-and-udp` |
| `mail/ngx_mail_imap_module.html` | `stream-tcp-and-udp` |
| `mail/ngx_mail_pop3_module.html` | `stream-tcp-and-udp` |
| `mail/ngx_mail_proxy_module.html` | `stream-tcp-and-udp` |
| `mail/ngx_mail_realip_module.html` | `stream-tcp-and-udp` |
| `mail/ngx_mail_smtp_module.html` | `stream-tcp-and-udp` |
| `mail/ngx_mail_ssl_module.html` | `stream-tcp-and-udp` |
| `nginx_dtrace_pid_provider.html` | `troubleshooting` |
| `ngx_core_module.html` | `installing-and-running` |
| `ngx_google_perftools_module.html` | `performance-tuning` (out of scope: needs a build with --with-google_perftools_module; named, not run) |
| `ngx_mgmt_module.html` | `what-nginx-is` (Plus only: named, not run) |
| `ngx_otel_module.html` | `observability` |
| `njs/changes.html` | `njs-scripting` |
| `njs/cli.html` | `njs-scripting` |
| `njs/compatibility.html` | `njs-scripting` |
| `njs/engine.html` | `njs-scripting` |
| `njs/index.html` | `njs-scripting` |
| `njs/install.html` | `njs-scripting` |
| `njs/integration.html` | `njs-scripting` |
| `njs/native_modules.html` | `njs-scripting` |
| `njs/node_modules.html` | `njs-scripting` |
| `njs/preload_objects.html` | `njs-scripting` |
| `njs/reference.html` | `njs-scripting` |
| `njs/security.html` | `njs-scripting` |
| `njs/typescript.html` | `njs-scripting` |
| `quic.html` | `http2-and-http3` |
| `regex_captures.html` | `the-configuration-language` |
| `stream/ngx_stream_access_module.html` | `access-control-and-auth` |
| `stream/ngx_stream_core_module.html` | `stream-tcp-and-udp` |
| `stream/ngx_stream_geo_module.html` | `variables-and-maps` |
| `stream/ngx_stream_geoip_module.html` | `variables-and-maps` |
| `stream/ngx_stream_js_module.html` | `njs-scripting` |
| `stream/ngx_stream_keyval_module.html` | `njs-scripting` (Plus only: named, not run) |
| `stream/ngx_stream_limit_conn_module.html` | `rate-and-connection-limits` |
| `stream/ngx_stream_log_module.html` | `logging` |
| `stream/ngx_stream_map_module.html` | `variables-and-maps` |
| `stream/ngx_stream_mqtt_filter_module.html` | `stream-tcp-and-udp` (Plus only: named, not run) |
| `stream/ngx_stream_mqtt_preread_module.html` | `stream-tcp-and-udp` (Plus only: named, not run) |
| `stream/ngx_stream_num_map_module.html` | `variables-and-maps` (Plus only: named, not run) |
| `stream/ngx_stream_pass_module.html` | `stream-tcp-and-udp` |
| `stream/ngx_stream_proxy_module.html` | `stream-tcp-and-udp` |
| `stream/ngx_stream_proxy_protocol_vendor_module.html` | `stream-tcp-and-udp` (Plus only: named, not run) |
| `stream/ngx_stream_realip_module.html` | `stream-tcp-and-udp` |
| `stream/ngx_stream_return_module.html` | `stream-tcp-and-udp` |
| `stream/ngx_stream_set_module.html` | `variables-and-maps` |
| `stream/ngx_stream_split_clients_module.html` | `variables-and-maps` |
| `stream/ngx_stream_ssl_module.html` | `stream-tcp-and-udp` |
| `stream/ngx_stream_ssl_preread_module.html` | `stream-tcp-and-udp` |
| `stream/ngx_stream_upstream_hc_module.html` | `health-failover-and-affinity` (Plus only: named, not run) |
| `stream/ngx_stream_upstream_module.html` | `stream-tcp-and-udp` |
| `stream/ngx_stream_zone_sync_module.html` | `health-failover-and-affinity` (Plus only: named, not run) |
| `stream/stream_processing.html` | `stream-tcp-and-udp` |
| `switches.html` | `installing-and-running` |
| `syntax.html` | `the-configuration-language` |
| `sys_errlist.html` | `modules-and-building-from-source` |
| `syslog.html` | `logging` |
| `varindex.html` | `variables-and-maps` |
| `welcome_nginx_facebook.html` | `what-nginx-is` |
| `windows.html` | `installing-and-running` (out of scope: Windows only; named, not run) |

## Directives

Every directive in `dirindex.html`. A name that several nginx modules define appears once per module, as
`name (module)`, the way the index writes it. Where stream {} or mail {} has a directive with the same name and
meaning as one in http {}, its owner is the http one's, and that module says where else it works: the TLS directives
(`ssl_*` and stream's `proxy_ssl_*`), `allow` and `deny`, `limit_conn*`, the log directives, `map`, `geo`, `geoip_*`,
`split_clients`, `set`, `js_*`, `keyval*`, `num_map`, `health_check` and `match`. The rest of stream {} and mail {},
upstreams included, is `stream-tcp-and-udp`'s. The fastcgi_, uwsgi_, scgi_ and memcached_ twins of the proxy_
buffering, timeout and retry directives belong to `buffering-timeouts-and-errors`, the twins of the cache directives
to `caching-in-depth`, and `uwsgi_ssl_*` to `mutual-tls-and-upstream-tls`; one table of twins in each covers them.

| Directive | Owner |
| --- | --- |
| `absolute_redirect` | `rewrites-and-redirects` |
| `accept_mutex` | `performance-tuning` |
| `accept_mutex_delay` | `performance-tuning` |
| `accept_terms_of_service` | `certificates-and-acme` |
| `access_log (ngx_http_log_module)` | `logging` |
| `access_log (ngx_stream_log_module)` | `logging` |
| `account_key` | `certificates-and-acme` |
| `acme_certificate` | `certificates-and-acme` |
| `acme_issuer` | `certificates-and-acme` |
| `acme_shared_zone` | `certificates-and-acme` |
| `add_after_body` | `compression-and-response-filters` |
| `add_before_body` | `compression-and-response-filters` |
| `add_header` | `headers-and-cors` |
| `add_header_inherit` | `headers-and-cors` |
| `add_trailer` | `headers-and-cors` |
| `add_trailer_inherit` | `headers-and-cors` |
| `addition_types` | `compression-and-response-filters` |
| `aio` | `performance-tuning` |
| `aio_write` | `performance-tuning` |
| `alias` | `serving-static-content` |
| `allow (ngx_http_access_module)` | `access-control-and-auth` |
| `allow (ngx_stream_access_module)` | `access-control-and-auth` |
| `ancient_browser` | `variables-and-maps` |
| `ancient_browser_value` | `variables-and-maps` |
| `api` | `observability` (Plus only: named, not run) |
| `auth_basic` | `access-control-and-auth` |
| `auth_basic_user_file` | `access-control-and-auth` |
| `auth_delay` | `access-control-and-auth` |
| `auth_http` | `stream-tcp-and-udp` |
| `auth_http_header` | `stream-tcp-and-udp` |
| `auth_http_pass_client_cert` | `stream-tcp-and-udp` |
| `auth_http_timeout` | `stream-tcp-and-udp` |
| `auth_jwt` | `access-control-and-auth` (Plus only: named, not run) |
| `auth_jwt_claim_set` | `access-control-and-auth` (Plus only: named, not run) |
| `auth_jwt_header_set` | `access-control-and-auth` (Plus only: named, not run) |
| `auth_jwt_key_cache` | `access-control-and-auth` (Plus only: named, not run) |
| `auth_jwt_key_file` | `access-control-and-auth` (Plus only: named, not run) |
| `auth_jwt_key_request` | `access-control-and-auth` (Plus only: named, not run) |
| `auth_jwt_leeway` | `access-control-and-auth` (Plus only: named, not run) |
| `auth_jwt_require` | `access-control-and-auth` (Plus only: named, not run) |
| `auth_jwt_type` | `access-control-and-auth` (Plus only: named, not run) |
| `auth_oidc` | `access-control-and-auth` (Plus only: named, not run) |
| `auth_request` | `access-control-and-auth` |
| `auth_request_set` | `access-control-and-auth` |
| `auth_require` | `access-control-and-auth` (Plus only: named, not run) |
| `autoindex` | `serving-static-content` |
| `autoindex_exact_size` | `serving-static-content` |
| `autoindex_format` | `serving-static-content` |
| `autoindex_localtime` | `serving-static-content` |
| `break` | `rewrites-and-redirects` |
| `challenge` | `certificates-and-acme` |
| `charset` | `serving-static-content` |
| `charset_map` | `compression-and-response-filters` |
| `charset_types` | `serving-static-content` |
| `chunked_transfer_encoding` | `connections-and-limits` |
| `client_body_buffer_size` | `connections-and-limits` |
| `client_body_early_read` | `buffering-timeouts-and-errors` |
| `client_body_in_file_only` | `connections-and-limits` |
| `client_body_in_single_buffer` | `connections-and-limits` |
| `client_body_temp_path` | `connections-and-limits` |
| `client_body_timeout` | `connections-and-limits` |
| `client_header_buffer_size` | `connections-and-limits` |
| `client_header_timeout` | `connections-and-limits` |
| `client_id` | `access-control-and-auth` (Plus only: named, not run) |
| `client_max_body_size` | `connections-and-limits` |
| `client_secret` | `access-control-and-auth` (Plus only: named, not run) |
| `common_name_in_csr` | `certificates-and-acme` |
| `config_url` | `access-control-and-auth` (Plus only: named, not run) |
| `connection_pool_size` | `connections-and-limits` |
| `contact` | `certificates-and-acme` |
| `cookie_name` | `access-control-and-auth` (Plus only: named, not run) |
| `create_full_put_path` | `fastcgi-uwsgi-and-scgi` |
| `daemon` | `nginx-in-containers` |
| `dav_access` | `fastcgi-uwsgi-and-scgi` |
| `dav_methods` | `fastcgi-uwsgi-and-scgi` |
| `db_auth` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `db_bind` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `db_buffer_size` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `db_cache` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `db_connect_timeout` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `db_get` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `db_name` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `db_next_upstream` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `db_next_upstream_timeout` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `db_next_upstream_tries` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `db_pass` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `db_read_timeout` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `db_send_timeout` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `db_socket_keepalive` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `db_ssl` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `db_ssl_certificate` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `db_ssl_certificate_cache` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `db_ssl_certificate_key` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `db_ssl_ciphers` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `db_ssl_conf_command` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `db_ssl_crl` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `db_ssl_key_log` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `db_ssl_name` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `db_ssl_password_file` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `db_ssl_protocols` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `db_ssl_server_name` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `db_ssl_session_reuse` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `db_ssl_trusted_certificate` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `db_ssl_verify` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `db_ssl_verify_depth` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `db_type` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `db_var` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `debug_connection` | `troubleshooting` |
| `debug_points` | `troubleshooting` |
| `default_type` | `serving-static-content` |
| `deny (ngx_http_access_module)` | `access-control-and-auth` |
| `deny (ngx_stream_access_module)` | `access-control-and-auth` |
| `directio` | `performance-tuning` |
| `directio_alignment` | `performance-tuning` |
| `disable_symlinks` | `hardening-nginx` |
| `early_hints` | `http2-and-http3` |
| `empty_gif` | `serving-static-content` |
| `enforce_initial_report` | `what-nginx-is` (Plus only: named, not run) |
| `env` | `nginx-in-containers` |
| `error_log` | `logging` |
| `error_log_tag` | `logging` (Plus only: named, not run) |
| `error_page` | `serving-static-content` |
| `etag` | `serving-static-content` |
| `events` | `the-configuration-language` |
| `expires` | `serving-static-content` |
| `external_account_key` | `certificates-and-acme` |
| `extra_auth_args` | `access-control-and-auth` (Plus only: named, not run) |
| `f4f` | `compression-and-response-filters` (Plus only: named, not run) |
| `f4f_buffer_size` | `compression-and-response-filters` (Plus only: named, not run) |
| `fastcgi_allow_upstream` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `fastcgi_bind` | `fastcgi-uwsgi-and-scgi` |
| `fastcgi_bind_dynamic` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `fastcgi_buffer_size` | `buffering-timeouts-and-errors` |
| `fastcgi_buffering` | `buffering-timeouts-and-errors` |
| `fastcgi_buffers` | `buffering-timeouts-and-errors` |
| `fastcgi_busy_buffers_size` | `buffering-timeouts-and-errors` |
| `fastcgi_cache` | `caching-in-depth` |
| `fastcgi_cache_background_update` | `caching-in-depth` |
| `fastcgi_cache_bypass` | `caching-in-depth` |
| `fastcgi_cache_key` | `caching-in-depth` |
| `fastcgi_cache_lock` | `caching-in-depth` |
| `fastcgi_cache_lock_age` | `caching-in-depth` |
| `fastcgi_cache_lock_timeout` | `caching-in-depth` |
| `fastcgi_cache_max_range_offset` | `caching-in-depth` |
| `fastcgi_cache_methods` | `caching-in-depth` |
| `fastcgi_cache_min_uses` | `caching-in-depth` |
| `fastcgi_cache_path` | `caching-in-depth` |
| `fastcgi_cache_purge` | `caching-in-depth` (Plus only: named, not run) |
| `fastcgi_cache_revalidate` | `caching-in-depth` |
| `fastcgi_cache_use_stale` | `caching-in-depth` |
| `fastcgi_cache_valid` | `caching-in-depth` |
| `fastcgi_catch_stderr` | `fastcgi-uwsgi-and-scgi` |
| `fastcgi_connect_timeout` | `buffering-timeouts-and-errors` |
| `fastcgi_force_ranges` | `compression-and-response-filters` |
| `fastcgi_hide_header` | `fastcgi-uwsgi-and-scgi` |
| `fastcgi_ignore_client_abort` | `buffering-timeouts-and-errors` |
| `fastcgi_ignore_headers` | `caching-in-depth` |
| `fastcgi_index` | `fastcgi-uwsgi-and-scgi` |
| `fastcgi_intercept_errors` | `buffering-timeouts-and-errors` |
| `fastcgi_keep_conn` | `fastcgi-uwsgi-and-scgi` |
| `fastcgi_limit_rate` | `buffering-timeouts-and-errors` |
| `fastcgi_max_temp_file_size` | `buffering-timeouts-and-errors` |
| `fastcgi_next_upstream` | `buffering-timeouts-and-errors` |
| `fastcgi_next_upstream_timeout` | `buffering-timeouts-and-errors` |
| `fastcgi_next_upstream_tries` | `buffering-timeouts-and-errors` |
| `fastcgi_no_cache` | `caching-in-depth` |
| `fastcgi_param` | `fastcgi-uwsgi-and-scgi` |
| `fastcgi_pass` | `fastcgi-uwsgi-and-scgi` |
| `fastcgi_pass_header` | `fastcgi-uwsgi-and-scgi` |
| `fastcgi_pass_request_body` | `fastcgi-uwsgi-and-scgi` |
| `fastcgi_pass_request_headers` | `fastcgi-uwsgi-and-scgi` |
| `fastcgi_read_timeout` | `buffering-timeouts-and-errors` |
| `fastcgi_request_buffering` | `buffering-timeouts-and-errors` |
| `fastcgi_request_dynamic` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `fastcgi_send_lowat` | `buffering-timeouts-and-errors` |
| `fastcgi_send_timeout` | `buffering-timeouts-and-errors` |
| `fastcgi_socket_keepalive` | `buffering-timeouts-and-errors` |
| `fastcgi_socket_rcvbuf` | `buffering-timeouts-and-errors` |
| `fastcgi_socket_sndbuf` | `buffering-timeouts-and-errors` |
| `fastcgi_split_path_info` | `fastcgi-uwsgi-and-scgi` |
| `fastcgi_store` | `caching-in-depth` |
| `fastcgi_store_access` | `caching-in-depth` |
| `fastcgi_temp_file_write_size` | `buffering-timeouts-and-errors` |
| `fastcgi_temp_path` | `buffering-timeouts-and-errors` |
| `flv` | `compression-and-response-filters` |
| `frontchannel_logout_uri` | `access-control-and-auth` (Plus only: named, not run) |
| `geo (ngx_http_geo_module)` | `variables-and-maps` |
| `geo (ngx_stream_geo_module)` | `variables-and-maps` |
| `geoip_city (ngx_http_geoip_module)` | `variables-and-maps` |
| `geoip_city (ngx_stream_geoip_module)` | `variables-and-maps` |
| `geoip_country (ngx_http_geoip_module)` | `variables-and-maps` |
| `geoip_country (ngx_stream_geoip_module)` | `variables-and-maps` |
| `geoip_org (ngx_http_geoip_module)` | `variables-and-maps` |
| `geoip_org (ngx_stream_geoip_module)` | `variables-and-maps` |
| `geoip_proxy` | `variables-and-maps` |
| `geoip_proxy_recursive` | `variables-and-maps` |
| `google_perftools_profiles` | `performance-tuning` (out of scope: needs a build with --with-google_perftools_module; named, not run) |
| `grpc_allow_upstream` | `grpc-and-http2-backends` (Plus only: named, not run) |
| `grpc_bind` | `grpc-and-http2-backends` |
| `grpc_bind_dynamic` | `grpc-and-http2-backends` (Plus only: named, not run) |
| `grpc_buffer_size` | `grpc-and-http2-backends` |
| `grpc_connect_timeout` | `grpc-and-http2-backends` |
| `grpc_hide_header` | `grpc-and-http2-backends` |
| `grpc_ignore_headers` | `grpc-and-http2-backends` |
| `grpc_intercept_errors` | `grpc-and-http2-backends` |
| `grpc_next_upstream` | `grpc-and-http2-backends` |
| `grpc_next_upstream_timeout` | `grpc-and-http2-backends` |
| `grpc_next_upstream_tries` | `grpc-and-http2-backends` |
| `grpc_pass` | `grpc-and-http2-backends` |
| `grpc_pass_header` | `grpc-and-http2-backends` |
| `grpc_read_timeout` | `grpc-and-http2-backends` |
| `grpc_request_dynamic` | `grpc-and-http2-backends` (Plus only: named, not run) |
| `grpc_send_timeout` | `grpc-and-http2-backends` |
| `grpc_set_header` | `grpc-and-http2-backends` |
| `grpc_socket_keepalive` | `grpc-and-http2-backends` |
| `grpc_socket_rcvbuf` | `grpc-and-http2-backends` |
| `grpc_socket_sndbuf` | `grpc-and-http2-backends` |
| `grpc_ssl_certificate` | `grpc-and-http2-backends` |
| `grpc_ssl_certificate_cache` | `grpc-and-http2-backends` |
| `grpc_ssl_certificate_key` | `grpc-and-http2-backends` |
| `grpc_ssl_ciphers` | `grpc-and-http2-backends` |
| `grpc_ssl_conf_command` | `grpc-and-http2-backends` |
| `grpc_ssl_crl` | `grpc-and-http2-backends` |
| `grpc_ssl_key_log` | `grpc-and-http2-backends` (Plus only: named, not run) |
| `grpc_ssl_name` | `grpc-and-http2-backends` |
| `grpc_ssl_password_file` | `grpc-and-http2-backends` |
| `grpc_ssl_protocols` | `grpc-and-http2-backends` |
| `grpc_ssl_server_name` | `grpc-and-http2-backends` |
| `grpc_ssl_session_reuse` | `grpc-and-http2-backends` |
| `grpc_ssl_trusted_certificate` | `grpc-and-http2-backends` |
| `grpc_ssl_verify` | `grpc-and-http2-backends` |
| `grpc_ssl_verify_depth` | `grpc-and-http2-backends` |
| `gunzip` | `compression-and-response-filters` |
| `gunzip_buffers` | `compression-and-response-filters` |
| `gzip` | `compression-and-response-filters` |
| `gzip_buffers` | `compression-and-response-filters` |
| `gzip_comp_level` | `compression-and-response-filters` |
| `gzip_disable` | `compression-and-response-filters` |
| `gzip_http_version` | `compression-and-response-filters` |
| `gzip_min_length` | `compression-and-response-filters` |
| `gzip_proxied` | `compression-and-response-filters` |
| `gzip_static` | `compression-and-response-filters` |
| `gzip_types` | `compression-and-response-filters` |
| `gzip_vary` | `compression-and-response-filters` |
| `hash (ngx_http_upstream_module)` | `upstreams-and-load-balancing` |
| `hash (ngx_stream_upstream_module)` | `stream-tcp-and-udp` |
| `health_check (ngx_http_upstream_hc_module)` | `health-failover-and-affinity` (Plus only: named, not run) |
| `health_check (ngx_stream_upstream_hc_module)` | `health-failover-and-affinity` (Plus only: named, not run) |
| `health_check_timeout` | `health-failover-and-affinity` (Plus only: named, not run) |
| `hls` | `compression-and-response-filters` (Plus only: named, not run) |
| `hls_buffers` | `compression-and-response-filters` (Plus only: named, not run) |
| `hls_forward_args` | `compression-and-response-filters` (Plus only: named, not run) |
| `hls_fragment` | `compression-and-response-filters` (Plus only: named, not run) |
| `hls_mp4_buffer_size` | `compression-and-response-filters` (Plus only: named, not run) |
| `hls_mp4_max_buffer_size` | `compression-and-response-filters` (Plus only: named, not run) |
| `http` | `the-configuration-language` |
| `http2` | `http2-and-http3` |
| `http2_body_preread_size` | `http2-and-http3` |
| `http2_chunk_size` | `http2-and-http3` |
| `http2_idle_timeout` | `http2-and-http3` (out of scope: obsolete since 1.19.7; named, not run) |
| `http2_max_concurrent_pushes` | `http2-and-http3` (out of scope: obsolete since 1.25.1; named, not run) |
| `http2_max_concurrent_streams` | `http2-and-http3` |
| `http2_max_field_size` | `http2-and-http3` (out of scope: obsolete since 1.19.7; named, not run) |
| `http2_max_header_size` | `http2-and-http3` (out of scope: obsolete since 1.19.7; named, not run) |
| `http2_max_requests` | `http2-and-http3` (out of scope: obsolete since 1.19.7; named, not run) |
| `http2_push` | `http2-and-http3` (out of scope: obsolete since 1.25.1; named, not run) |
| `http2_push_preload` | `http2-and-http3` (out of scope: obsolete since 1.25.1; named, not run) |
| `http2_recv_buffer_size` | `http2-and-http3` |
| `http2_recv_timeout` | `http2-and-http3` (out of scope: obsolete since 1.19.7; named, not run) |
| `http3` | `http2-and-http3` |
| `http3_hq` | `http2-and-http3` |
| `http3_max_concurrent_streams` | `http2-and-http3` |
| `http3_stream_buffer_size` | `http2-and-http3` |
| `if` | `rewrites-and-redirects` |
| `if_modified_since` | `serving-static-content` |
| `ignore_invalid_headers` | `hardening-nginx` |
| `image_filter` | `compression-and-response-filters` |
| `image_filter_buffer` | `compression-and-response-filters` |
| `image_filter_interlace` | `compression-and-response-filters` |
| `image_filter_jpeg_quality` | `compression-and-response-filters` |
| `image_filter_sharpen` | `compression-and-response-filters` |
| `image_filter_transparency` | `compression-and-response-filters` |
| `image_filter_webp_quality` | `compression-and-response-filters` |
| `imap_auth` | `stream-tcp-and-udp` |
| `imap_capabilities` | `stream-tcp-and-udp` |
| `imap_client_buffer` | `stream-tcp-and-udp` |
| `include` | `the-configuration-language` |
| `index` | `serving-static-content` |
| `internal` | `servers-and-locations` |
| `internal_redirect` | `rewrites-and-redirects` (Plus only: named, not run) |
| `ip_hash` | `upstreams-and-load-balancing` |
| `issuer` | `access-control-and-auth` (Plus only: named, not run) |
| `js_access (ngx_http_js_module)` | `njs-scripting` |
| `js_access (ngx_stream_js_module)` | `njs-scripting` |
| `js_body_filter` | `njs-scripting` |
| `js_content` | `njs-scripting` |
| `js_context_reuse (ngx_http_js_module)` | `njs-scripting` |
| `js_context_reuse (ngx_stream_js_module)` | `njs-scripting` |
| `js_engine (ngx_http_js_module)` | `njs-scripting` |
| `js_engine (ngx_stream_js_module)` | `njs-scripting` |
| `js_fetch_buffer_size (ngx_http_js_module)` | `njs-scripting` |
| `js_fetch_buffer_size (ngx_stream_js_module)` | `njs-scripting` |
| `js_fetch_ciphers (ngx_http_js_module)` | `njs-scripting` |
| `js_fetch_ciphers (ngx_stream_js_module)` | `njs-scripting` |
| `js_fetch_keepalive (ngx_http_js_module)` | `njs-scripting` |
| `js_fetch_keepalive (ngx_stream_js_module)` | `njs-scripting` |
| `js_fetch_keepalive_requests (ngx_http_js_module)` | `njs-scripting` |
| `js_fetch_keepalive_requests (ngx_stream_js_module)` | `njs-scripting` |
| `js_fetch_keepalive_time (ngx_http_js_module)` | `njs-scripting` |
| `js_fetch_keepalive_time (ngx_stream_js_module)` | `njs-scripting` |
| `js_fetch_keepalive_timeout (ngx_http_js_module)` | `njs-scripting` |
| `js_fetch_keepalive_timeout (ngx_stream_js_module)` | `njs-scripting` |
| `js_fetch_max_response_buffer_size (ngx_http_js_module)` | `njs-scripting` |
| `js_fetch_max_response_buffer_size (ngx_stream_js_module)` | `njs-scripting` |
| `js_fetch_protocols (ngx_http_js_module)` | `njs-scripting` |
| `js_fetch_protocols (ngx_stream_js_module)` | `njs-scripting` |
| `js_fetch_proxy (ngx_http_js_module)` | `njs-scripting` |
| `js_fetch_proxy (ngx_stream_js_module)` | `njs-scripting` |
| `js_fetch_timeout (ngx_http_js_module)` | `njs-scripting` |
| `js_fetch_timeout (ngx_stream_js_module)` | `njs-scripting` |
| `js_fetch_trusted_certificate (ngx_http_js_module)` | `njs-scripting` |
| `js_fetch_trusted_certificate (ngx_stream_js_module)` | `njs-scripting` |
| `js_fetch_verify (ngx_http_js_module)` | `njs-scripting` |
| `js_fetch_verify (ngx_stream_js_module)` | `njs-scripting` |
| `js_fetch_verify_depth (ngx_http_js_module)` | `njs-scripting` |
| `js_fetch_verify_depth (ngx_stream_js_module)` | `njs-scripting` |
| `js_filter` | `njs-scripting` |
| `js_header_filter` | `njs-scripting` |
| `js_import (ngx_http_js_module)` | `njs-scripting` |
| `js_import (ngx_stream_js_module)` | `njs-scripting` |
| `js_include (ngx_http_js_module)` | `njs-scripting` (out of scope: removed in njs 0.7.1; named, not run) |
| `js_include (ngx_stream_js_module)` | `njs-scripting` (out of scope: removed in njs 0.7.1; named, not run) |
| `js_load_http_native_module` | `njs-scripting` |
| `js_load_stream_native_module` | `njs-scripting` |
| `js_path (ngx_http_js_module)` | `njs-scripting` |
| `js_path (ngx_stream_js_module)` | `njs-scripting` |
| `js_periodic (ngx_http_js_module)` | `njs-scripting` |
| `js_periodic (ngx_stream_js_module)` | `njs-scripting` |
| `js_preload_object (ngx_http_js_module)` | `njs-scripting` |
| `js_preload_object (ngx_stream_js_module)` | `njs-scripting` |
| `js_preread` | `njs-scripting` |
| `js_set (ngx_http_js_module)` | `njs-scripting` |
| `js_set (ngx_stream_js_module)` | `njs-scripting` |
| `js_shared_dict_zone (ngx_http_js_module)` | `njs-scripting` |
| `js_shared_dict_zone (ngx_stream_js_module)` | `njs-scripting` |
| `js_var (ngx_http_js_module)` | `njs-scripting` |
| `js_var (ngx_stream_js_module)` | `njs-scripting` |
| `json_max_depth` | `variables-and-maps` |
| `json_set` | `variables-and-maps` |
| `keepalive` | `upstreams-and-load-balancing` |
| `keepalive_disable` | `connections-and-limits` |
| `keepalive_min_timeout` | `connections-and-limits` |
| `keepalive_requests (ngx_http_core_module)` | `connections-and-limits` |
| `keepalive_requests (ngx_http_upstream_module)` | `upstreams-and-load-balancing` |
| `keepalive_time (ngx_http_core_module)` | `connections-and-limits` |
| `keepalive_time (ngx_http_upstream_module)` | `upstreams-and-load-balancing` |
| `keepalive_timeout (ngx_http_core_module)` | `connections-and-limits` |
| `keepalive_timeout (ngx_http_upstream_module)` | `upstreams-and-load-balancing` |
| `keyval (ngx_http_keyval_module)` | `njs-scripting` (Plus only: named, not run) |
| `keyval (ngx_stream_keyval_module)` | `njs-scripting` (Plus only: named, not run) |
| `keyval_zone (ngx_http_keyval_module)` | `njs-scripting` (Plus only: named, not run) |
| `keyval_zone (ngx_stream_keyval_module)` | `njs-scripting` (Plus only: named, not run) |
| `large_client_header_buffers` | `connections-and-limits` |
| `least_conn (ngx_http_upstream_module)` | `upstreams-and-load-balancing` |
| `least_conn (ngx_stream_upstream_module)` | `stream-tcp-and-udp` |
| `least_time (ngx_http_upstream_module)` | `upstreams-and-load-balancing` |
| `least_time (ngx_stream_upstream_module)` | `stream-tcp-and-udp` |
| `license_pending_token` | `what-nginx-is` (Plus only: named, not run) |
| `license_token` | `what-nginx-is` (Plus only: named, not run) |
| `limit_conn (ngx_http_limit_conn_module)` | `rate-and-connection-limits` |
| `limit_conn (ngx_stream_limit_conn_module)` | `rate-and-connection-limits` |
| `limit_conn_dry_run (ngx_http_limit_conn_module)` | `rate-and-connection-limits` |
| `limit_conn_dry_run (ngx_stream_limit_conn_module)` | `rate-and-connection-limits` |
| `limit_conn_log_level (ngx_http_limit_conn_module)` | `rate-and-connection-limits` |
| `limit_conn_log_level (ngx_stream_limit_conn_module)` | `rate-and-connection-limits` |
| `limit_conn_status` | `rate-and-connection-limits` |
| `limit_conn_zone (ngx_http_limit_conn_module)` | `rate-and-connection-limits` |
| `limit_conn_zone (ngx_stream_limit_conn_module)` | `rate-and-connection-limits` |
| `limit_except` | `access-control-and-auth` |
| `limit_rate` | `rate-and-connection-limits` |
| `limit_rate_after` | `rate-and-connection-limits` |
| `limit_req` | `rate-and-connection-limits` |
| `limit_req_dry_run` | `rate-and-connection-limits` |
| `limit_req_log_level` | `rate-and-connection-limits` |
| `limit_req_status` | `rate-and-connection-limits` |
| `limit_req_zone` | `rate-and-connection-limits` |
| `limit_zone` | `rate-and-connection-limits` (out of scope: removed in 1.7.6; named, not run) |
| `lingering_close` | `connections-and-limits` |
| `lingering_time` | `connections-and-limits` |
| `lingering_timeout` | `connections-and-limits` |
| `listen (ngx_http_core_module)` | `servers-and-locations` |
| `listen (ngx_mail_core_module)` | `stream-tcp-and-udp` |
| `listen (ngx_stream_core_module)` | `stream-tcp-and-udp` |
| `load_module` | `modules-and-building-from-source` |
| `location` | `servers-and-locations` |
| `lock_file` | `performance-tuning` |
| `log_format (ngx_http_log_module)` | `logging` |
| `log_format (ngx_stream_log_module)` | `logging` |
| `log_not_found` | `logging` |
| `log_subrequest` | `logging` |
| `logout_token_hint` | `access-control-and-auth` (Plus only: named, not run) |
| `logout_uri` | `access-control-and-auth` (Plus only: named, not run) |
| `mail` | `stream-tcp-and-udp` |
| `map (ngx_http_map_module)` | `variables-and-maps` |
| `map (ngx_stream_map_module)` | `variables-and-maps` |
| `map_hash_bucket_size (ngx_http_map_module)` | `variables-and-maps` |
| `map_hash_bucket_size (ngx_stream_map_module)` | `variables-and-maps` |
| `map_hash_max_size (ngx_http_map_module)` | `variables-and-maps` |
| `map_hash_max_size (ngx_stream_map_module)` | `variables-and-maps` |
| `master_process` | `installing-and-running` |
| `match (ngx_http_upstream_hc_module)` | `health-failover-and-affinity` (Plus only: named, not run) |
| `match (ngx_stream_upstream_hc_module)` | `health-failover-and-affinity` (Plus only: named, not run) |
| `max_errors` | `stream-tcp-and-udp` |
| `max_headers` | `connections-and-limits` |
| `max_ranges` | `compression-and-response-filters` |
| `memcached_allow_upstream` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `memcached_bind` | `fastcgi-uwsgi-and-scgi` |
| `memcached_bind_dynamic` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `memcached_buffer_size` | `buffering-timeouts-and-errors` |
| `memcached_connect_timeout` | `buffering-timeouts-and-errors` |
| `memcached_gzip_flag` | `fastcgi-uwsgi-and-scgi` |
| `memcached_next_upstream` | `buffering-timeouts-and-errors` |
| `memcached_next_upstream_timeout` | `buffering-timeouts-and-errors` |
| `memcached_next_upstream_tries` | `buffering-timeouts-and-errors` |
| `memcached_pass` | `fastcgi-uwsgi-and-scgi` |
| `memcached_read_timeout` | `buffering-timeouts-and-errors` |
| `memcached_send_timeout` | `buffering-timeouts-and-errors` |
| `memcached_socket_keepalive` | `buffering-timeouts-and-errors` |
| `merge_slashes` | `servers-and-locations` |
| `mgmt` | `what-nginx-is` (Plus only: named, not run) |
| `min_delete_depth` | `fastcgi-uwsgi-and-scgi` |
| `mirror` | `websockets-and-streaming` |
| `mirror_request_body` | `websockets-and-streaming` |
| `modern_browser` | `variables-and-maps` |
| `modern_browser_value` | `variables-and-maps` |
| `mp4` | `compression-and-response-filters` |
| `mp4_buffer_size` | `compression-and-response-filters` |
| `mp4_limit_rate` | `compression-and-response-filters` (Plus only: named, not run) |
| `mp4_limit_rate_after` | `compression-and-response-filters` (Plus only: named, not run) |
| `mp4_max_buffer_size` | `compression-and-response-filters` |
| `mp4_start_key_frame` | `compression-and-response-filters` |
| `mqtt` | `stream-tcp-and-udp` (Plus only: named, not run) |
| `mqtt_buffers` | `stream-tcp-and-udp` (Plus only: named, not run) |
| `mqtt_preread` | `stream-tcp-and-udp` (Plus only: named, not run) |
| `mqtt_rewrite_buffer_size` | `stream-tcp-and-udp` (Plus only: named, not run) |
| `mqtt_set_connect` | `stream-tcp-and-udp` (Plus only: named, not run) |
| `msie_padding` | `serving-static-content` |
| `msie_refresh` | `rewrites-and-redirects` |
| `multi_accept` | `performance-tuning` |
| `ntlm` | `health-failover-and-affinity` (Plus only: named, not run) |
| `num_map (ngx_http_num_map_module)` | `variables-and-maps` (Plus only: named, not run) |
| `num_map (ngx_stream_num_map_module)` | `variables-and-maps` (Plus only: named, not run) |
| `oidc_provider` | `access-control-and-auth` (Plus only: named, not run) |
| `open_file_cache` | `serving-static-content` |
| `open_file_cache_errors` | `serving-static-content` |
| `open_file_cache_min_uses` | `serving-static-content` |
| `open_file_cache_valid` | `serving-static-content` |
| `open_log_file_cache (ngx_http_log_module)` | `logging` |
| `open_log_file_cache (ngx_stream_log_module)` | `logging` |
| `otel_exporter` | `observability` |
| `otel_resource_attr` | `observability` |
| `otel_service_name` | `observability` |
| `otel_span_attr` | `observability` |
| `otel_span_name` | `observability` |
| `otel_trace` | `observability` |
| `otel_trace_context` | `observability` |
| `output_buffers` | `performance-tuning` |
| `override_charset` | `compression-and-response-filters` |
| `pass` | `stream-tcp-and-udp` |
| `pcre_jit` | `performance-tuning` |
| `perl` | `njs-scripting` (out of scope: nginx-module-perl is not in the lab; named, not run) |
| `perl_modules` | `njs-scripting` (out of scope: nginx-module-perl is not in the lab; named, not run) |
| `perl_require` | `njs-scripting` (out of scope: nginx-module-perl is not in the lab; named, not run) |
| `perl_set` | `njs-scripting` (out of scope: nginx-module-perl is not in the lab; named, not run) |
| `pid` | `installing-and-running` |
| `pkce` | `access-control-and-auth` (Plus only: named, not run) |
| `pop3_auth` | `stream-tcp-and-udp` |
| `pop3_capabilities` | `stream-tcp-and-udp` |
| `port_in_redirect` | `rewrites-and-redirects` |
| `post_logout_uri` | `access-control-and-auth` (Plus only: named, not run) |
| `postpone_output` | `performance-tuning` |
| `preferred_chain` | `certificates-and-acme` |
| `preread_buffer_size` | `stream-tcp-and-udp` |
| `preread_timeout` | `stream-tcp-and-udp` |
| `profile` | `certificates-and-acme` |
| `protocol` | `stream-tcp-and-udp` |
| `proxy` | `what-nginx-is` (Plus only: named, not run) |
| `proxy_allow_upstream` | `reverse-proxy-basics` (Plus only: named, not run) |
| `proxy_bind (ngx_http_proxy_module)` | `reverse-proxy-basics` |
| `proxy_bind (ngx_stream_proxy_module)` | `stream-tcp-and-udp` |
| `proxy_bind_dynamic (ngx_http_proxy_module)` | `reverse-proxy-basics` (Plus only: named, not run) |
| `proxy_bind_dynamic (ngx_stream_proxy_module)` | `stream-tcp-and-udp` (Plus only: named, not run) |
| `proxy_buffer` | `stream-tcp-and-udp` |
| `proxy_buffer_size (ngx_http_proxy_module)` | `buffering-timeouts-and-errors` |
| `proxy_buffer_size (ngx_stream_proxy_module)` | `stream-tcp-and-udp` |
| `proxy_buffering` | `buffering-timeouts-and-errors` |
| `proxy_buffers` | `buffering-timeouts-and-errors` |
| `proxy_busy_buffers_size` | `buffering-timeouts-and-errors` |
| `proxy_cache` | `proxy-caching` |
| `proxy_cache_background_update` | `proxy-caching` |
| `proxy_cache_bypass` | `proxy-caching` |
| `proxy_cache_convert_head` | `proxy-caching` |
| `proxy_cache_key` | `proxy-caching` |
| `proxy_cache_lock` | `proxy-caching` |
| `proxy_cache_lock_age` | `proxy-caching` |
| `proxy_cache_lock_timeout` | `proxy-caching` |
| `proxy_cache_max_range_offset` | `caching-in-depth` |
| `proxy_cache_methods` | `proxy-caching` |
| `proxy_cache_min_uses` | `proxy-caching` |
| `proxy_cache_path` | `proxy-caching` |
| `proxy_cache_purge` | `caching-in-depth` (Plus only: named, not run) |
| `proxy_cache_revalidate` | `proxy-caching` |
| `proxy_cache_use_stale` | `proxy-caching` |
| `proxy_cache_valid` | `proxy-caching` |
| `proxy_connect_timeout (ngx_http_proxy_module)` | `buffering-timeouts-and-errors` |
| `proxy_connect_timeout (ngx_stream_proxy_module)` | `stream-tcp-and-udp` |
| `proxy_cookie_domain` | `reverse-proxy-basics` |
| `proxy_cookie_flags` | `reverse-proxy-basics` |
| `proxy_cookie_path` | `reverse-proxy-basics` |
| `proxy_download_rate` | `stream-tcp-and-udp` |
| `proxy_force_ranges` | `compression-and-response-filters` |
| `proxy_half_close` | `stream-tcp-and-udp` |
| `proxy_headers_hash_bucket_size` | `reverse-proxy-basics` |
| `proxy_headers_hash_max_size` | `reverse-proxy-basics` |
| `proxy_hide_header` | `reverse-proxy-basics` |
| `proxy_http_version` | `reverse-proxy-basics` |
| `proxy_ignore_client_abort` | `buffering-timeouts-and-errors` |
| `proxy_ignore_headers` | `proxy-caching` |
| `proxy_intercept_errors` | `buffering-timeouts-and-errors` |
| `proxy_limit_rate` | `buffering-timeouts-and-errors` |
| `proxy_max_temp_file_size` | `buffering-timeouts-and-errors` |
| `proxy_method` | `reverse-proxy-basics` |
| `proxy_next_upstream (ngx_http_proxy_module)` | `buffering-timeouts-and-errors` |
| `proxy_next_upstream (ngx_stream_proxy_module)` | `stream-tcp-and-udp` |
| `proxy_next_upstream_timeout (ngx_http_proxy_module)` | `buffering-timeouts-and-errors` |
| `proxy_next_upstream_timeout (ngx_stream_proxy_module)` | `stream-tcp-and-udp` |
| `proxy_next_upstream_tries (ngx_http_proxy_module)` | `buffering-timeouts-and-errors` |
| `proxy_next_upstream_tries (ngx_stream_proxy_module)` | `stream-tcp-and-udp` |
| `proxy_no_cache` | `proxy-caching` |
| `proxy_pass (ngx_http_proxy_module)` | `reverse-proxy-basics` |
| `proxy_pass (ngx_stream_proxy_module)` | `stream-tcp-and-udp` |
| `proxy_pass_error_message` | `stream-tcp-and-udp` |
| `proxy_pass_header` | `reverse-proxy-basics` |
| `proxy_pass_request_body` | `reverse-proxy-basics` |
| `proxy_pass_request_headers` | `reverse-proxy-basics` |
| `proxy_pass_trailers` | `reverse-proxy-basics` |
| `proxy_password` | `what-nginx-is` (Plus only: named, not run) |
| `proxy_protocol (ngx_mail_proxy_module)` | `stream-tcp-and-udp` |
| `proxy_protocol (ngx_stream_proxy_module)` | `stream-tcp-and-udp` |
| `proxy_protocol_timeout` | `stream-tcp-and-udp` |
| `proxy_read_timeout` | `buffering-timeouts-and-errors` |
| `proxy_redirect` | `reverse-proxy-basics` |
| `proxy_request_buffering` | `buffering-timeouts-and-errors` |
| `proxy_request_dynamic` | `reverse-proxy-basics` (Plus only: named, not run) |
| `proxy_requests` | `stream-tcp-and-udp` |
| `proxy_responses` | `stream-tcp-and-udp` |
| `proxy_send_lowat` | `buffering-timeouts-and-errors` |
| `proxy_send_timeout` | `buffering-timeouts-and-errors` |
| `proxy_session_drop` | `stream-tcp-and-udp` (Plus only: named, not run) |
| `proxy_set_body` | `reverse-proxy-basics` |
| `proxy_set_header` | `reverse-proxy-basics` |
| `proxy_smtp_auth` | `stream-tcp-and-udp` |
| `proxy_socket_keepalive (ngx_http_proxy_module)` | `buffering-timeouts-and-errors` |
| `proxy_socket_keepalive (ngx_stream_proxy_module)` | `stream-tcp-and-udp` |
| `proxy_socket_rcvbuf (ngx_http_proxy_module)` | `buffering-timeouts-and-errors` |
| `proxy_socket_rcvbuf (ngx_stream_proxy_module)` | `stream-tcp-and-udp` |
| `proxy_socket_sndbuf (ngx_http_proxy_module)` | `buffering-timeouts-and-errors` |
| `proxy_socket_sndbuf (ngx_stream_proxy_module)` | `stream-tcp-and-udp` |
| `proxy_ssl` | `stream-tcp-and-udp` |
| `proxy_ssl_alpn` | `stream-tcp-and-udp` |
| `proxy_ssl_certificate (ngx_http_proxy_module)` | `mutual-tls-and-upstream-tls` |
| `proxy_ssl_certificate (ngx_stream_proxy_module)` | `mutual-tls-and-upstream-tls` |
| `proxy_ssl_certificate_cache (ngx_http_proxy_module)` | `mutual-tls-and-upstream-tls` |
| `proxy_ssl_certificate_cache (ngx_stream_proxy_module)` | `mutual-tls-and-upstream-tls` |
| `proxy_ssl_certificate_key (ngx_http_proxy_module)` | `mutual-tls-and-upstream-tls` |
| `proxy_ssl_certificate_key (ngx_stream_proxy_module)` | `mutual-tls-and-upstream-tls` |
| `proxy_ssl_ciphers (ngx_http_proxy_module)` | `mutual-tls-and-upstream-tls` |
| `proxy_ssl_ciphers (ngx_stream_proxy_module)` | `mutual-tls-and-upstream-tls` |
| `proxy_ssl_conf_command (ngx_http_proxy_module)` | `mutual-tls-and-upstream-tls` |
| `proxy_ssl_conf_command (ngx_stream_proxy_module)` | `mutual-tls-and-upstream-tls` |
| `proxy_ssl_crl (ngx_http_proxy_module)` | `mutual-tls-and-upstream-tls` |
| `proxy_ssl_crl (ngx_stream_proxy_module)` | `mutual-tls-and-upstream-tls` |
| `proxy_ssl_key_log (ngx_http_proxy_module)` | `mutual-tls-and-upstream-tls` (Plus only: named, not run) |
| `proxy_ssl_key_log (ngx_stream_proxy_module)` | `mutual-tls-and-upstream-tls` (Plus only: named, not run) |
| `proxy_ssl_name (ngx_http_proxy_module)` | `mutual-tls-and-upstream-tls` |
| `proxy_ssl_name (ngx_stream_proxy_module)` | `mutual-tls-and-upstream-tls` |
| `proxy_ssl_password_file (ngx_http_proxy_module)` | `mutual-tls-and-upstream-tls` |
| `proxy_ssl_password_file (ngx_stream_proxy_module)` | `mutual-tls-and-upstream-tls` |
| `proxy_ssl_protocols (ngx_http_proxy_module)` | `mutual-tls-and-upstream-tls` |
| `proxy_ssl_protocols (ngx_stream_proxy_module)` | `mutual-tls-and-upstream-tls` |
| `proxy_ssl_server_name (ngx_http_proxy_module)` | `mutual-tls-and-upstream-tls` |
| `proxy_ssl_server_name (ngx_stream_proxy_module)` | `mutual-tls-and-upstream-tls` |
| `proxy_ssl_session_reuse (ngx_http_proxy_module)` | `mutual-tls-and-upstream-tls` |
| `proxy_ssl_session_reuse (ngx_stream_proxy_module)` | `mutual-tls-and-upstream-tls` |
| `proxy_ssl_trusted_certificate (ngx_http_proxy_module)` | `mutual-tls-and-upstream-tls` |
| `proxy_ssl_trusted_certificate (ngx_stream_proxy_module)` | `mutual-tls-and-upstream-tls` |
| `proxy_ssl_verify (ngx_http_proxy_module)` | `mutual-tls-and-upstream-tls` |
| `proxy_ssl_verify (ngx_stream_proxy_module)` | `mutual-tls-and-upstream-tls` |
| `proxy_ssl_verify_depth (ngx_http_proxy_module)` | `mutual-tls-and-upstream-tls` |
| `proxy_ssl_verify_depth (ngx_stream_proxy_module)` | `mutual-tls-and-upstream-tls` |
| `proxy_store` | `caching-in-depth` |
| `proxy_store_access` | `caching-in-depth` |
| `proxy_temp_file_write_size` | `buffering-timeouts-and-errors` |
| `proxy_temp_path` | `buffering-timeouts-and-errors` |
| `proxy_timeout (ngx_mail_proxy_module)` | `stream-tcp-and-udp` |
| `proxy_timeout (ngx_stream_proxy_module)` | `stream-tcp-and-udp` |
| `proxy_upload_rate` | `stream-tcp-and-udp` |
| `proxy_username` | `what-nginx-is` (Plus only: named, not run) |
| `queue` | `health-failover-and-affinity` (Plus only: named, not run) |
| `quic_active_connection_id_limit` | `http2-and-http3` |
| `quic_bpf` | `reloads-and-upgrades` |
| `quic_gso` | `http2-and-http3` |
| `quic_host_key` | `http2-and-http3` |
| `quic_retry` | `http2-and-http3` |
| `random (ngx_http_upstream_module)` | `upstreams-and-load-balancing` |
| `random (ngx_stream_upstream_module)` | `stream-tcp-and-udp` |
| `random_index` | `serving-static-content` |
| `read_ahead` | `performance-tuning` |
| `real_ip_header` | `reverse-proxy-basics` |
| `real_ip_recursive` | `reverse-proxy-basics` |
| `recursive_error_pages` | `serving-static-content` |
| `redirect_uri` | `access-control-and-auth` (Plus only: named, not run) |
| `referer_hash_bucket_size` | `access-control-and-auth` |
| `referer_hash_max_size` | `access-control-and-auth` |
| `request_pool_size` | `connections-and-limits` |
| `reset_timedout_connection` | `connections-and-limits` |
| `resolver (ngx_http_core_module)` | `upstreams-and-load-balancing` |
| `resolver (ngx_http_upstream_module)` | `upstreams-and-load-balancing` |
| `resolver (ngx_mail_core_module)` | `stream-tcp-and-udp` |
| `resolver (ngx_mgmt_module)` | `what-nginx-is` (Plus only: named, not run) |
| `resolver (ngx_stream_core_module)` | `stream-tcp-and-udp` |
| `resolver (ngx_stream_upstream_module)` | `stream-tcp-and-udp` |
| `resolver_timeout (ngx_http_core_module)` | `upstreams-and-load-balancing` |
| `resolver_timeout (ngx_http_upstream_module)` | `upstreams-and-load-balancing` |
| `resolver_timeout (ngx_mail_core_module)` | `stream-tcp-and-udp` |
| `resolver_timeout (ngx_stream_core_module)` | `stream-tcp-and-udp` |
| `resolver_timeout (ngx_stream_upstream_module)` | `stream-tcp-and-udp` |
| `return (ngx_http_rewrite_module)` | `rewrites-and-redirects` |
| `return (ngx_stream_return_module)` | `stream-tcp-and-udp` |
| `rewrite` | `rewrites-and-redirects` |
| `rewrite_log` | `rewrites-and-redirects` |
| `root` | `serving-static-content` |
| `satisfy` | `access-control-and-auth` |
| `scgi_allow_upstream` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `scgi_bind` | `fastcgi-uwsgi-and-scgi` |
| `scgi_bind_dynamic` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `scgi_buffer_size` | `buffering-timeouts-and-errors` |
| `scgi_buffering` | `buffering-timeouts-and-errors` |
| `scgi_buffers` | `buffering-timeouts-and-errors` |
| `scgi_busy_buffers_size` | `buffering-timeouts-and-errors` |
| `scgi_cache` | `caching-in-depth` |
| `scgi_cache_background_update` | `caching-in-depth` |
| `scgi_cache_bypass` | `caching-in-depth` |
| `scgi_cache_key` | `caching-in-depth` |
| `scgi_cache_lock` | `caching-in-depth` |
| `scgi_cache_lock_age` | `caching-in-depth` |
| `scgi_cache_lock_timeout` | `caching-in-depth` |
| `scgi_cache_max_range_offset` | `caching-in-depth` |
| `scgi_cache_methods` | `caching-in-depth` |
| `scgi_cache_min_uses` | `caching-in-depth` |
| `scgi_cache_path` | `caching-in-depth` |
| `scgi_cache_purge` | `caching-in-depth` (Plus only: named, not run) |
| `scgi_cache_revalidate` | `caching-in-depth` |
| `scgi_cache_use_stale` | `caching-in-depth` |
| `scgi_cache_valid` | `caching-in-depth` |
| `scgi_connect_timeout` | `buffering-timeouts-and-errors` |
| `scgi_force_ranges` | `compression-and-response-filters` |
| `scgi_hide_header` | `fastcgi-uwsgi-and-scgi` |
| `scgi_ignore_client_abort` | `buffering-timeouts-and-errors` |
| `scgi_ignore_headers` | `caching-in-depth` |
| `scgi_intercept_errors` | `buffering-timeouts-and-errors` |
| `scgi_limit_rate` | `buffering-timeouts-and-errors` |
| `scgi_max_temp_file_size` | `buffering-timeouts-and-errors` |
| `scgi_next_upstream` | `buffering-timeouts-and-errors` |
| `scgi_next_upstream_timeout` | `buffering-timeouts-and-errors` |
| `scgi_next_upstream_tries` | `buffering-timeouts-and-errors` |
| `scgi_no_cache` | `caching-in-depth` |
| `scgi_param` | `fastcgi-uwsgi-and-scgi` |
| `scgi_pass` | `fastcgi-uwsgi-and-scgi` |
| `scgi_pass_header` | `fastcgi-uwsgi-and-scgi` |
| `scgi_pass_request_body` | `fastcgi-uwsgi-and-scgi` |
| `scgi_pass_request_headers` | `fastcgi-uwsgi-and-scgi` |
| `scgi_read_timeout` | `buffering-timeouts-and-errors` |
| `scgi_request_buffering` | `buffering-timeouts-and-errors` |
| `scgi_request_dynamic` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `scgi_send_timeout` | `buffering-timeouts-and-errors` |
| `scgi_socket_keepalive` | `buffering-timeouts-and-errors` |
| `scgi_socket_rcvbuf` | `buffering-timeouts-and-errors` |
| `scgi_socket_sndbuf` | `buffering-timeouts-and-errors` |
| `scgi_store` | `caching-in-depth` |
| `scgi_store_access` | `caching-in-depth` |
| `scgi_temp_file_write_size` | `buffering-timeouts-and-errors` |
| `scgi_temp_path` | `buffering-timeouts-and-errors` |
| `scope` | `access-control-and-auth` (Plus only: named, not run) |
| `secure_link` | `access-control-and-auth` |
| `secure_link_md5` | `access-control-and-auth` |
| `secure_link_secret` | `access-control-and-auth` |
| `send_lowat` | `performance-tuning` |
| `send_timeout` | `connections-and-limits` |
| `sendfile` | `serving-static-content` |
| `sendfile_max_chunk` | `performance-tuning` |
| `server (ngx_http_core_module)` | `servers-and-locations` |
| `server (ngx_http_upstream_module)` | `upstreams-and-load-balancing` |
| `server (ngx_mail_core_module)` | `stream-tcp-and-udp` |
| `server (ngx_stream_core_module)` | `stream-tcp-and-udp` |
| `server (ngx_stream_upstream_module)` | `stream-tcp-and-udp` |
| `server_name (ngx_http_core_module)` | `servers-and-locations` |
| `server_name (ngx_mail_core_module)` | `stream-tcp-and-udp` |
| `server_name (ngx_stream_core_module)` | `stream-tcp-and-udp` |
| `server_name_in_redirect` | `rewrites-and-redirects` |
| `server_names_hash_bucket_size (ngx_http_core_module)` | `servers-and-locations` |
| `server_names_hash_bucket_size (ngx_stream_core_module)` | `stream-tcp-and-udp` |
| `server_names_hash_max_size (ngx_http_core_module)` | `servers-and-locations` |
| `server_names_hash_max_size (ngx_stream_core_module)` | `stream-tcp-and-udp` |
| `server_tokens` | `headers-and-cors` |
| `session_log` | `logging` (Plus only: named, not run) |
| `session_log_format` | `logging` (Plus only: named, not run) |
| `session_log_zone` | `logging` (Plus only: named, not run) |
| `session_store` | `access-control-and-auth` (Plus only: named, not run) |
| `session_sync_leeway` | `access-control-and-auth` (Plus only: named, not run) |
| `session_timeout` | `access-control-and-auth` (Plus only: named, not run) |
| `set (ngx_http_rewrite_module)` | `variables-and-maps` |
| `set (ngx_stream_set_module)` | `variables-and-maps` |
| `set_real_ip_from (ngx_http_realip_module)` | `reverse-proxy-basics` |
| `set_real_ip_from (ngx_mail_realip_module)` | `stream-tcp-and-udp` |
| `set_real_ip_from (ngx_stream_realip_module)` | `stream-tcp-and-udp` |
| `slice` | `caching-in-depth` |
| `smtp_auth` | `stream-tcp-and-udp` |
| `smtp_capabilities` | `stream-tcp-and-udp` |
| `smtp_client_buffer` | `stream-tcp-and-udp` |
| `smtp_greeting_delay` | `stream-tcp-and-udp` |
| `source_charset` | `compression-and-response-filters` |
| `split_clients (ngx_http_split_clients_module)` | `variables-and-maps` |
| `split_clients (ngx_stream_split_clients_module)` | `variables-and-maps` |
| `ssi` | `compression-and-response-filters` |
| `ssi_last_modified` | `compression-and-response-filters` |
| `ssi_min_file_chunk` | `compression-and-response-filters` |
| `ssi_silent_errors` | `compression-and-response-filters` |
| `ssi_types` | `compression-and-response-filters` |
| `ssi_value_length` | `compression-and-response-filters` |
| `ssl (ngx_http_ssl_module)` | `tls-in-nginx` (out of scope: removed in 1.25.1; named, not run) |
| `ssl (ngx_mail_ssl_module)` | `tls-in-nginx` (out of scope: removed in 1.25.1; named, not run) |
| `ssl_alpn` | `stream-tcp-and-udp` |
| `ssl_buffer_size` | `tls-in-nginx` |
| `ssl_certificate (ngx_http_ssl_module)` | `tls-in-nginx` |
| `ssl_certificate (ngx_mail_ssl_module)` | `tls-in-nginx` |
| `ssl_certificate (ngx_stream_ssl_module)` | `tls-in-nginx` |
| `ssl_certificate_cache (ngx_http_ssl_module)` | `tls-in-nginx` |
| `ssl_certificate_cache (ngx_stream_ssl_module)` | `tls-in-nginx` |
| `ssl_certificate_compression (ngx_http_ssl_module)` | `tls-in-nginx` |
| `ssl_certificate_compression (ngx_mail_ssl_module)` | `tls-in-nginx` |
| `ssl_certificate_compression (ngx_stream_ssl_module)` | `tls-in-nginx` |
| `ssl_certificate_key (ngx_http_ssl_module)` | `tls-in-nginx` |
| `ssl_certificate_key (ngx_mail_ssl_module)` | `tls-in-nginx` |
| `ssl_certificate_key (ngx_stream_ssl_module)` | `tls-in-nginx` |
| `ssl_ciphers (ngx_http_ssl_module)` | `tls-in-nginx` |
| `ssl_ciphers (ngx_mail_ssl_module)` | `tls-in-nginx` |
| `ssl_ciphers (ngx_stream_ssl_module)` | `tls-in-nginx` |
| `ssl_client_certificate (ngx_http_ssl_module)` | `mutual-tls-and-upstream-tls` |
| `ssl_client_certificate (ngx_mail_ssl_module)` | `mutual-tls-and-upstream-tls` |
| `ssl_client_certificate (ngx_stream_ssl_module)` | `mutual-tls-and-upstream-tls` |
| `ssl_conf_command (ngx_http_ssl_module)` | `tls-in-nginx` |
| `ssl_conf_command (ngx_mail_ssl_module)` | `tls-in-nginx` |
| `ssl_conf_command (ngx_stream_ssl_module)` | `tls-in-nginx` |
| `ssl_crl (ngx_http_oidc_module)` | `access-control-and-auth` (Plus only: named, not run) |
| `ssl_crl (ngx_http_ssl_module)` | `mutual-tls-and-upstream-tls` |
| `ssl_crl (ngx_mail_ssl_module)` | `mutual-tls-and-upstream-tls` |
| `ssl_crl (ngx_mgmt_module)` | `what-nginx-is` (Plus only: named, not run) |
| `ssl_crl (ngx_stream_ssl_module)` | `mutual-tls-and-upstream-tls` |
| `ssl_dhparam (ngx_http_ssl_module)` | `tls-in-nginx` |
| `ssl_dhparam (ngx_mail_ssl_module)` | `tls-in-nginx` |
| `ssl_dhparam (ngx_stream_ssl_module)` | `tls-in-nginx` |
| `ssl_early_data` | `http2-and-http3` |
| `ssl_ecdh_curve (ngx_http_ssl_module)` | `tls-in-nginx` |
| `ssl_ecdh_curve (ngx_mail_ssl_module)` | `tls-in-nginx` |
| `ssl_ecdh_curve (ngx_stream_ssl_module)` | `tls-in-nginx` |
| `ssl_ech_file (ngx_http_ssl_module)` | `mutual-tls-and-upstream-tls` |
| `ssl_ech_file (ngx_stream_ssl_module)` | `mutual-tls-and-upstream-tls` |
| `ssl_engine` | `tls-in-nginx` |
| `ssl_handshake_timeout` | `stream-tcp-and-udp` |
| `ssl_key_log (ngx_http_ssl_module)` | `tls-in-nginx` (Plus only: named, not run) |
| `ssl_key_log (ngx_stream_ssl_module)` | `tls-in-nginx` (Plus only: named, not run) |
| `ssl_object_cache_inheritable` | `reloads-and-upgrades` |
| `ssl_ocsp (ngx_http_ssl_module)` | `mutual-tls-and-upstream-tls` |
| `ssl_ocsp (ngx_stream_ssl_module)` | `mutual-tls-and-upstream-tls` |
| `ssl_ocsp_cache (ngx_http_ssl_module)` | `mutual-tls-and-upstream-tls` |
| `ssl_ocsp_cache (ngx_stream_ssl_module)` | `mutual-tls-and-upstream-tls` |
| `ssl_ocsp_responder (ngx_http_ssl_module)` | `mutual-tls-and-upstream-tls` |
| `ssl_ocsp_responder (ngx_stream_ssl_module)` | `mutual-tls-and-upstream-tls` |
| `ssl_password_file (ngx_http_ssl_module)` | `tls-in-nginx` |
| `ssl_password_file (ngx_mail_ssl_module)` | `tls-in-nginx` |
| `ssl_password_file (ngx_stream_ssl_module)` | `tls-in-nginx` |
| `ssl_prefer_server_ciphers (ngx_http_ssl_module)` | `tls-in-nginx` |
| `ssl_prefer_server_ciphers (ngx_mail_ssl_module)` | `tls-in-nginx` |
| `ssl_prefer_server_ciphers (ngx_stream_ssl_module)` | `tls-in-nginx` |
| `ssl_preread` | `stream-tcp-and-udp` |
| `ssl_protocols (ngx_http_ssl_module)` | `tls-in-nginx` |
| `ssl_protocols (ngx_mail_ssl_module)` | `tls-in-nginx` |
| `ssl_protocols (ngx_stream_ssl_module)` | `tls-in-nginx` |
| `ssl_reject_handshake (ngx_http_ssl_module)` | `tls-in-nginx` |
| `ssl_reject_handshake (ngx_stream_ssl_module)` | `tls-in-nginx` |
| `ssl_session_cache (ngx_http_ssl_module)` | `tls-in-nginx` |
| `ssl_session_cache (ngx_mail_ssl_module)` | `tls-in-nginx` |
| `ssl_session_cache (ngx_stream_ssl_module)` | `tls-in-nginx` |
| `ssl_session_ticket_key (ngx_http_ssl_module)` | `tls-in-nginx` |
| `ssl_session_ticket_key (ngx_mail_ssl_module)` | `tls-in-nginx` |
| `ssl_session_ticket_key (ngx_stream_ssl_module)` | `tls-in-nginx` |
| `ssl_session_tickets (ngx_http_ssl_module)` | `tls-in-nginx` |
| `ssl_session_tickets (ngx_mail_ssl_module)` | `tls-in-nginx` |
| `ssl_session_tickets (ngx_stream_ssl_module)` | `tls-in-nginx` |
| `ssl_session_timeout (ngx_http_ssl_module)` | `tls-in-nginx` |
| `ssl_session_timeout (ngx_mail_ssl_module)` | `tls-in-nginx` |
| `ssl_session_timeout (ngx_stream_ssl_module)` | `tls-in-nginx` |
| `ssl_stapling (ngx_http_ssl_module)` | `certificates-and-acme` |
| `ssl_stapling (ngx_stream_ssl_module)` | `certificates-and-acme` |
| `ssl_stapling_file (ngx_http_ssl_module)` | `certificates-and-acme` |
| `ssl_stapling_file (ngx_stream_ssl_module)` | `certificates-and-acme` |
| `ssl_stapling_responder (ngx_http_ssl_module)` | `certificates-and-acme` |
| `ssl_stapling_responder (ngx_stream_ssl_module)` | `certificates-and-acme` |
| `ssl_stapling_verify (ngx_http_ssl_module)` | `certificates-and-acme` |
| `ssl_stapling_verify (ngx_stream_ssl_module)` | `certificates-and-acme` |
| `ssl_trusted_certificate (ngx_http_acme_module)` | `certificates-and-acme` |
| `ssl_trusted_certificate (ngx_http_oidc_module)` | `access-control-and-auth` (Plus only: named, not run) |
| `ssl_trusted_certificate (ngx_http_ssl_module)` | `mutual-tls-and-upstream-tls` |
| `ssl_trusted_certificate (ngx_mail_ssl_module)` | `mutual-tls-and-upstream-tls` |
| `ssl_trusted_certificate (ngx_mgmt_module)` | `what-nginx-is` (Plus only: named, not run) |
| `ssl_trusted_certificate (ngx_stream_ssl_module)` | `mutual-tls-and-upstream-tls` |
| `ssl_verify (ngx_http_acme_module)` | `certificates-and-acme` |
| `ssl_verify (ngx_mgmt_module)` | `what-nginx-is` (Plus only: named, not run) |
| `ssl_verify_client (ngx_http_ssl_module)` | `mutual-tls-and-upstream-tls` |
| `ssl_verify_client (ngx_mail_ssl_module)` | `mutual-tls-and-upstream-tls` |
| `ssl_verify_client (ngx_stream_ssl_module)` | `mutual-tls-and-upstream-tls` |
| `ssl_verify_depth (ngx_http_ssl_module)` | `mutual-tls-and-upstream-tls` |
| `ssl_verify_depth (ngx_mail_ssl_module)` | `mutual-tls-and-upstream-tls` |
| `ssl_verify_depth (ngx_stream_ssl_module)` | `mutual-tls-and-upstream-tls` |
| `stall_threshold` | `troubleshooting` (Plus only: named, not run) |
| `starttls` | `stream-tcp-and-udp` |
| `state (ngx_http_upstream_module)` | `upstreams-and-load-balancing` (Plus only: named, not run) |
| `state (ngx_stream_upstream_module)` | `stream-tcp-and-udp` (Plus only: named, not run) |
| `state_path (ngx_http_acme_module)` | `certificates-and-acme` |
| `state_path (ngx_mgmt_module)` | `what-nginx-is` (Plus only: named, not run) |
| `status` | `observability` (Plus only: discontinued in 1.13.10 for the api module; named, not run) |
| `status_format` | `observability` (Plus only: discontinued in 1.13.10 for the api module; named, not run) |
| `status_zone (ngx_http_api_module)` | `observability` (Plus only: named, not run) |
| `status_zone (ngx_http_status_module)` | `observability` (Plus only: discontinued in 1.13.10 for the api module; named, not run) |
| `sticky` | `health-failover-and-affinity` |
| `stream` | `stream-tcp-and-udp` |
| `stub_status` | `observability` |
| `sub_filter` | `compression-and-response-filters` |
| `sub_filter_last_modified` | `compression-and-response-filters` |
| `sub_filter_once` | `compression-and-response-filters` |
| `sub_filter_types` | `compression-and-response-filters` |
| `subrequest_output_buffer_size` | `performance-tuning` |
| `tcp_nodelay (ngx_http_core_module)` | `performance-tuning` |
| `tcp_nodelay (ngx_stream_core_module)` | `stream-tcp-and-udp` |
| `tcp_nopush` | `performance-tuning` |
| `thread_pool` | `performance-tuning` |
| `timeout` | `stream-tcp-and-udp` |
| `timer_resolution` | `performance-tuning` |
| `try_files` | `serving-static-content` |
| `tunnel_allow_upstream` | `websockets-and-streaming` (Plus only: named, not run) |
| `tunnel_bind` | `websockets-and-streaming` |
| `tunnel_bind_dynamic` | `websockets-and-streaming` (Plus only: named, not run) |
| `tunnel_buffer_size` | `websockets-and-streaming` |
| `tunnel_connect_timeout` | `websockets-and-streaming` |
| `tunnel_next_upstream` | `websockets-and-streaming` |
| `tunnel_next_upstream_timeout` | `websockets-and-streaming` |
| `tunnel_next_upstream_tries` | `websockets-and-streaming` |
| `tunnel_pass` | `websockets-and-streaming` |
| `tunnel_read_timeout` | `websockets-and-streaming` |
| `tunnel_send_lowat` | `websockets-and-streaming` |
| `tunnel_send_timeout` | `websockets-and-streaming` |
| `tunnel_socket_keepalive` | `websockets-and-streaming` |
| `tunnel_socket_rcvbuf` | `websockets-and-streaming` |
| `tunnel_socket_sndbuf` | `websockets-and-streaming` |
| `types` | `serving-static-content` |
| `types_hash_bucket_size` | `serving-static-content` |
| `types_hash_max_size` | `serving-static-content` |
| `underscores_in_headers` | `hardening-nginx` |
| `uninitialized_variable_warn` | `variables-and-maps` |
| `upstream (ngx_http_upstream_module)` | `upstreams-and-load-balancing` |
| `upstream (ngx_stream_upstream_module)` | `stream-tcp-and-udp` |
| `upstream_conf` | `upstreams-and-load-balancing` (Plus only: discontinued in 1.13.10 for the api module; named, not run) |
| `uri` | `certificates-and-acme` |
| `usage_report` | `what-nginx-is` (Plus only: named, not run) |
| `use` | `performance-tuning` |
| `user` | `hardening-nginx` |
| `userid` | `variables-and-maps` |
| `userid_domain` | `variables-and-maps` |
| `userid_expires` | `variables-and-maps` |
| `userid_flags` | `variables-and-maps` |
| `userid_mark` | `variables-and-maps` |
| `userid_name` | `variables-and-maps` |
| `userid_p3p` | `variables-and-maps` |
| `userid_path` | `variables-and-maps` |
| `userid_service` | `variables-and-maps` |
| `userinfo` | `access-control-and-auth` (Plus only: named, not run) |
| `uwsgi_allow_upstream` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `uwsgi_bind` | `fastcgi-uwsgi-and-scgi` |
| `uwsgi_bind_dynamic` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `uwsgi_buffer_size` | `buffering-timeouts-and-errors` |
| `uwsgi_buffering` | `buffering-timeouts-and-errors` |
| `uwsgi_buffers` | `buffering-timeouts-and-errors` |
| `uwsgi_busy_buffers_size` | `buffering-timeouts-and-errors` |
| `uwsgi_cache` | `caching-in-depth` |
| `uwsgi_cache_background_update` | `caching-in-depth` |
| `uwsgi_cache_bypass` | `caching-in-depth` |
| `uwsgi_cache_key` | `caching-in-depth` |
| `uwsgi_cache_lock` | `caching-in-depth` |
| `uwsgi_cache_lock_age` | `caching-in-depth` |
| `uwsgi_cache_lock_timeout` | `caching-in-depth` |
| `uwsgi_cache_max_range_offset` | `caching-in-depth` |
| `uwsgi_cache_methods` | `caching-in-depth` |
| `uwsgi_cache_min_uses` | `caching-in-depth` |
| `uwsgi_cache_path` | `caching-in-depth` |
| `uwsgi_cache_purge` | `caching-in-depth` (Plus only: named, not run) |
| `uwsgi_cache_revalidate` | `caching-in-depth` |
| `uwsgi_cache_use_stale` | `caching-in-depth` |
| `uwsgi_cache_valid` | `caching-in-depth` |
| `uwsgi_connect_timeout` | `buffering-timeouts-and-errors` |
| `uwsgi_force_ranges` | `compression-and-response-filters` |
| `uwsgi_hide_header` | `fastcgi-uwsgi-and-scgi` |
| `uwsgi_ignore_client_abort` | `buffering-timeouts-and-errors` |
| `uwsgi_ignore_headers` | `caching-in-depth` |
| `uwsgi_intercept_errors` | `buffering-timeouts-and-errors` |
| `uwsgi_limit_rate` | `buffering-timeouts-and-errors` |
| `uwsgi_max_temp_file_size` | `buffering-timeouts-and-errors` |
| `uwsgi_modifier1` | `fastcgi-uwsgi-and-scgi` |
| `uwsgi_modifier2` | `fastcgi-uwsgi-and-scgi` |
| `uwsgi_next_upstream` | `buffering-timeouts-and-errors` |
| `uwsgi_next_upstream_timeout` | `buffering-timeouts-and-errors` |
| `uwsgi_next_upstream_tries` | `buffering-timeouts-and-errors` |
| `uwsgi_no_cache` | `caching-in-depth` |
| `uwsgi_param` | `fastcgi-uwsgi-and-scgi` |
| `uwsgi_pass` | `fastcgi-uwsgi-and-scgi` |
| `uwsgi_pass_header` | `fastcgi-uwsgi-and-scgi` |
| `uwsgi_pass_request_body` | `fastcgi-uwsgi-and-scgi` |
| `uwsgi_pass_request_headers` | `fastcgi-uwsgi-and-scgi` |
| `uwsgi_read_timeout` | `buffering-timeouts-and-errors` |
| `uwsgi_request_buffering` | `buffering-timeouts-and-errors` |
| `uwsgi_request_dynamic` | `fastcgi-uwsgi-and-scgi` (Plus only: named, not run) |
| `uwsgi_send_timeout` | `buffering-timeouts-and-errors` |
| `uwsgi_socket_keepalive` | `buffering-timeouts-and-errors` |
| `uwsgi_socket_rcvbuf` | `buffering-timeouts-and-errors` |
| `uwsgi_socket_sndbuf` | `buffering-timeouts-and-errors` |
| `uwsgi_ssl_certificate` | `mutual-tls-and-upstream-tls` |
| `uwsgi_ssl_certificate_cache` | `mutual-tls-and-upstream-tls` |
| `uwsgi_ssl_certificate_key` | `mutual-tls-and-upstream-tls` |
| `uwsgi_ssl_ciphers` | `mutual-tls-and-upstream-tls` |
| `uwsgi_ssl_conf_command` | `mutual-tls-and-upstream-tls` |
| `uwsgi_ssl_crl` | `mutual-tls-and-upstream-tls` |
| `uwsgi_ssl_key_log` | `mutual-tls-and-upstream-tls` (Plus only: named, not run) |
| `uwsgi_ssl_name` | `mutual-tls-and-upstream-tls` |
| `uwsgi_ssl_password_file` | `mutual-tls-and-upstream-tls` |
| `uwsgi_ssl_protocols` | `mutual-tls-and-upstream-tls` |
| `uwsgi_ssl_server_name` | `mutual-tls-and-upstream-tls` |
| `uwsgi_ssl_session_reuse` | `mutual-tls-and-upstream-tls` |
| `uwsgi_ssl_trusted_certificate` | `mutual-tls-and-upstream-tls` |
| `uwsgi_ssl_verify` | `mutual-tls-and-upstream-tls` |
| `uwsgi_ssl_verify_depth` | `mutual-tls-and-upstream-tls` |
| `uwsgi_store` | `caching-in-depth` |
| `uwsgi_store_access` | `caching-in-depth` |
| `uwsgi_temp_file_write_size` | `buffering-timeouts-and-errors` |
| `uwsgi_temp_path` | `buffering-timeouts-and-errors` |
| `valid_referers` | `access-control-and-auth` |
| `variables_hash_bucket_size (ngx_http_core_module)` | `the-configuration-language` |
| `variables_hash_bucket_size (ngx_stream_core_module)` | `stream-tcp-and-udp` |
| `variables_hash_max_size (ngx_http_core_module)` | `the-configuration-language` |
| `variables_hash_max_size (ngx_stream_core_module)` | `stream-tcp-and-udp` |
| `worker_aio_requests` | `performance-tuning` |
| `worker_connections` | `performance-tuning` |
| `worker_cpu_affinity` | `performance-tuning` |
| `worker_priority` | `performance-tuning` |
| `worker_processes` | `performance-tuning` |
| `worker_rlimit_core` | `troubleshooting` |
| `worker_rlimit_nofile` | `performance-tuning` |
| `worker_shutdown_timeout` | `reloads-and-upgrades` |
| `working_directory` | `troubleshooting` |
| `xclient` | `stream-tcp-and-udp` |
| `xml_entities` | `compression-and-response-filters` |
| `xml_external_entities` | `compression-and-response-filters` |
| `xslt_last_modified` | `compression-and-response-filters` |
| `xslt_param` | `compression-and-response-filters` |
| `xslt_string_param` | `compression-and-response-filters` |
| `xslt_stylesheet` | `compression-and-response-filters` |
| `xslt_types` | `compression-and-response-filters` |
| `zone (ngx_http_upstream_module)` | `upstreams-and-load-balancing` |
| `zone (ngx_stream_upstream_module)` | `stream-tcp-and-udp` |
| `zone_sync` | `health-failover-and-affinity` (Plus only: named, not run) |
| `zone_sync_buffers` | `health-failover-and-affinity` (Plus only: named, not run) |
| `zone_sync_connect_retry_interval` | `health-failover-and-affinity` (Plus only: named, not run) |
| `zone_sync_connect_timeout` | `health-failover-and-affinity` (Plus only: named, not run) |
| `zone_sync_interval` | `health-failover-and-affinity` (Plus only: named, not run) |
| `zone_sync_recv_buffer_size` | `health-failover-and-affinity` (Plus only: named, not run) |
| `zone_sync_server` | `health-failover-and-affinity` (Plus only: named, not run) |
| `zone_sync_ssl` | `health-failover-and-affinity` (Plus only: named, not run) |
| `zone_sync_ssl_certificate` | `health-failover-and-affinity` (Plus only: named, not run) |
| `zone_sync_ssl_certificate_key` | `health-failover-and-affinity` (Plus only: named, not run) |
| `zone_sync_ssl_ciphers` | `health-failover-and-affinity` (Plus only: named, not run) |
| `zone_sync_ssl_conf_command` | `health-failover-and-affinity` (Plus only: named, not run) |
| `zone_sync_ssl_crl` | `health-failover-and-affinity` (Plus only: named, not run) |
| `zone_sync_ssl_name` | `health-failover-and-affinity` (Plus only: named, not run) |
| `zone_sync_ssl_password_file` | `health-failover-and-affinity` (Plus only: named, not run) |
| `zone_sync_ssl_protocols` | `health-failover-and-affinity` (Plus only: named, not run) |
| `zone_sync_ssl_server_name` | `health-failover-and-affinity` (Plus only: named, not run) |
| `zone_sync_ssl_trusted_certificate` | `health-failover-and-affinity` (Plus only: named, not run) |
| `zone_sync_ssl_verify` | `health-failover-and-affinity` (Plus only: named, not run) |
| `zone_sync_ssl_verify_depth` | `health-failover-and-affinity` (Plus only: named, not run) |
| `zone_sync_timeout` | `health-failover-and-affinity` (Plus only: named, not run) |

## Products

A module is listed when it must name the product, in course order. From Part 2 on every module ends with
"How others do it", which names Apache httpd, HAProxy, Caddy, Traefik and Envoy as the job allows; the managed
services, the forks and the Kubernetes controllers go where their job is taught. NGINX Plus goes to every module that
owns a Plus-only row.

| Product | Modules that name it |
| --- | --- |
| Apache httpd | `what-nginx-is`, `rewrites-and-redirects`, `variables-and-maps`, `logging`, `connections-and-limits`, `headers-and-cors`, `compression-and-response-filters`, `http2-and-http3`, `reverse-proxy-basics`, `buffering-timeouts-and-errors`, `upstreams-and-load-balancing`, `health-failover-and-affinity`, `websockets-and-streaming`, `grpc-and-http2-backends`, `fastcgi-uwsgi-and-scgi`, `proxy-caching`, `caching-in-depth`, `tls-in-nginx`, `certificates-and-acme`, `mutual-tls-and-upstream-tls`, `access-control-and-auth`, `rate-and-connection-limits`, `hardening-nginx`, `stream-tcp-and-udp`, `njs-scripting`, `modules-and-building-from-source`, `performance-tuning`, `observability`, `reloads-and-upgrades`, `troubleshooting`, `config-management-and-testing`, `nginx-in-containers`, `nginx-and-kubernetes`, `apache-httpd-compared`, `choosing-a-web-server-or-proxy` |
| HAProxy | `what-nginx-is`, `variables-and-maps`, `logging`, `connections-and-limits`, `headers-and-cors`, `compression-and-response-filters`, `http2-and-http3`, `reverse-proxy-basics`, `buffering-timeouts-and-errors`, `upstreams-and-load-balancing`, `health-failover-and-affinity`, `websockets-and-streaming`, `grpc-and-http2-backends`, `fastcgi-uwsgi-and-scgi`, `proxy-caching`, `caching-in-depth`, `tls-in-nginx`, `certificates-and-acme`, `mutual-tls-and-upstream-tls`, `access-control-and-auth`, `rate-and-connection-limits`, `hardening-nginx`, `stream-tcp-and-udp`, `njs-scripting`, `modules-and-building-from-source`, `performance-tuning`, `observability`, `reloads-and-upgrades`, `troubleshooting`, `config-management-and-testing`, `nginx-in-containers`, `nginx-and-kubernetes`, `haproxy-compared`, `choosing-a-web-server-or-proxy` |
| Caddy | `what-nginx-is`, `variables-and-maps`, `logging`, `connections-and-limits`, `headers-and-cors`, `compression-and-response-filters`, `http2-and-http3`, `reverse-proxy-basics`, `buffering-timeouts-and-errors`, `upstreams-and-load-balancing`, `health-failover-and-affinity`, `websockets-and-streaming`, `grpc-and-http2-backends`, `fastcgi-uwsgi-and-scgi`, `proxy-caching`, `caching-in-depth`, `tls-in-nginx`, `certificates-and-acme`, `mutual-tls-and-upstream-tls`, `access-control-and-auth`, `rate-and-connection-limits`, `hardening-nginx`, `stream-tcp-and-udp`, `njs-scripting`, `modules-and-building-from-source`, `performance-tuning`, `observability`, `reloads-and-upgrades`, `troubleshooting`, `config-management-and-testing`, `nginx-in-containers`, `nginx-and-kubernetes`, `caddy-compared`, `choosing-a-web-server-or-proxy` |
| Traefik | `variables-and-maps`, `logging`, `connections-and-limits`, `headers-and-cors`, `compression-and-response-filters`, `http2-and-http3`, `reverse-proxy-basics`, `buffering-timeouts-and-errors`, `upstreams-and-load-balancing`, `health-failover-and-affinity`, `websockets-and-streaming`, `grpc-and-http2-backends`, `fastcgi-uwsgi-and-scgi`, `proxy-caching`, `caching-in-depth`, `tls-in-nginx`, `certificates-and-acme`, `mutual-tls-and-upstream-tls`, `access-control-and-auth`, `rate-and-connection-limits`, `hardening-nginx`, `stream-tcp-and-udp`, `njs-scripting`, `modules-and-building-from-source`, `performance-tuning`, `observability`, `reloads-and-upgrades`, `troubleshooting`, `config-management-and-testing`, `nginx-in-containers`, `nginx-and-kubernetes`, `traefik-compared`, `choosing-a-web-server-or-proxy` |
| Envoy | `what-nginx-is`, `variables-and-maps`, `logging`, `connections-and-limits`, `headers-and-cors`, `compression-and-response-filters`, `http2-and-http3`, `reverse-proxy-basics`, `buffering-timeouts-and-errors`, `upstreams-and-load-balancing`, `health-failover-and-affinity`, `websockets-and-streaming`, `grpc-and-http2-backends`, `fastcgi-uwsgi-and-scgi`, `proxy-caching`, `caching-in-depth`, `tls-in-nginx`, `certificates-and-acme`, `mutual-tls-and-upstream-tls`, `access-control-and-auth`, `rate-and-connection-limits`, `hardening-nginx`, `stream-tcp-and-udp`, `njs-scripting`, `modules-and-building-from-source`, `performance-tuning`, `observability`, `reloads-and-upgrades`, `troubleshooting`, `config-management-and-testing`, `nginx-in-containers`, `nginx-and-kubernetes`, `envoy-compared`, `choosing-a-web-server-or-proxy` |
| Angie | `what-nginx-is`, `certificates-and-acme`, `forks-and-relatives`, `choosing-a-web-server-or-proxy` |
| freenginx | `what-nginx-is`, `forks-and-relatives` |
| OpenResty | `what-nginx-is`, `njs-scripting`, `forks-and-relatives`, `choosing-a-web-server-or-proxy` |
| Tengine | `what-nginx-is`, `forks-and-relatives` |
| Pingora | `forks-and-relatives`, `cdns-and-cloud-load-balancers` |
| NGINX Unit | `what-nginx-is`, `forks-and-relatives` |
| NGINX Plus | `what-nginx-is`, `rewrites-and-redirects`, `variables-and-maps`, `logging`, `compression-and-response-filters`, `reverse-proxy-basics`, `upstreams-and-load-balancing`, `health-failover-and-affinity`, `websockets-and-streaming`, `grpc-and-http2-backends`, `fastcgi-uwsgi-and-scgi`, `caching-in-depth`, `tls-in-nginx`, `mutual-tls-and-upstream-tls`, `access-control-and-auth`, `stream-tcp-and-udp`, `njs-scripting`, `observability`, `troubleshooting`, `choosing-a-web-server-or-proxy` |
| Cloudflare | `http2-and-http3`, `caching-in-depth`, `rate-and-connection-limits`, `hardening-nginx`, `forks-and-relatives`, `cdns-and-cloud-load-balancers`, `choosing-a-web-server-or-proxy` |
| AWS CloudFront | `caching-in-depth`, `cdns-and-cloud-load-balancers`, `choosing-a-web-server-or-proxy` |
| ALB | `upstreams-and-load-balancing`, `health-failover-and-affinity`, `grpc-and-http2-backends`, `cdns-and-cloud-load-balancers`, `choosing-a-web-server-or-proxy` |
| NLB | `stream-tcp-and-udp`, `cdns-and-cloud-load-balancers`, `choosing-a-web-server-or-proxy` |
| Google Cloud Load Balancing | `upstreams-and-load-balancing`, `cdns-and-cloud-load-balancers`, `choosing-a-web-server-or-proxy` |
| Azure Front Door | `caching-in-depth`, `cdns-and-cloud-load-balancers`, `choosing-a-web-server-or-proxy` |
| Azure Application Gateway | `hardening-nginx`, `cdns-and-cloud-load-balancers`, `choosing-a-web-server-or-proxy` |
| ingress-nginx | `nginx-and-kubernetes` |
| NGINX Ingress Controller | `nginx-and-kubernetes` |
| NGINX Gateway Fabric | `nginx-and-kubernetes` |
