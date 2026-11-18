"""The WSGI app `nlab uwsgi` runs under uWSGI on 127.0.0.1:3031, for the nginx course's uwsgi_pass
lessons. Every request answers JSON with what uWSGI handed the app, so a lesson can see how
uwsgi_params turned nginx's request into WSGI variables, and the header X-App: uwsgi.
"""
import json


def application(environ, start_response):
    headers = {}
    for k, v in environ.items():
        if k.startswith("HTTP_"):
            headers[k[5:].replace("_", "-").title()] = v
    if environ.get("CONTENT_TYPE"):
        headers["Content-Type"] = environ["CONTENT_TYPE"]
    length = environ.get("CONTENT_LENGTH") or ""
    if length:
        headers["Content-Length"] = length
    body_bytes = 0
    if length.isdigit():
        body_bytes = len(environ["wsgi.input"].read(int(length)))
    out = {
        "app": "uwsgi",
        "method": environ.get("REQUEST_METHOD", ""),
        "path": environ.get("PATH_INFO", ""),
        "query": environ.get("QUERY_STRING", ""),
        "request_uri": environ.get("REQUEST_URI", ""),
        "script_name": environ.get("SCRIPT_NAME", ""),
        "server_protocol": environ.get("SERVER_PROTOCOL", ""),
        "https": environ.get("HTTPS", ""),
        "headers": headers,
        "body_bytes": body_bytes,
        "client": environ.get("REMOTE_ADDR", ""),
    }
    data = (json.dumps(out) + "\n").encode()
    start_response("200 OK", [
        ("Content-Type", "application/json"),
        ("Content-Length", str(len(data))),
        ("X-App", "uwsgi"),
    ])
    return [data]
