def decide(method, path, body):
    """None allows the request; a string refuses it, and is what the client sees"""
    if method == "POST" and path == "/containers/create":
        host = body.get("HostConfig") or {}
        if host.get("Privileged"):
            return "privileged containers are not allowed"
    return None
