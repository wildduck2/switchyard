# the plugin from "Authorization plugins": the server, and the first policy when there is none
mkdir -p /home/learner/lab/authz
cat > /home/learner/lab/authz/plugin.py <<'PLUGIN'
@include plugin.py
PLUGIN
[ -f /home/learner/lab/authz/policy.py ] || cat > /home/learner/lab/authz/policy.py <<'POLICY'
@include policy.py
POLICY
