# the plugin from "Authorization plugins": the server, and the first policy when there is none
mkdir -p /root/lab/authz
cat > /root/lab/authz/plugin.py <<'PLUGIN'
@include plugin.py
PLUGIN
[ -f /root/lab/authz/policy.py ] || cat > /root/lab/authz/policy.py <<'POLICY'
@include policy.py
POLICY
