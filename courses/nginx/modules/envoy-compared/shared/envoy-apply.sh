# The lessons' helper ~/lab/envoy/apply: check a bootstrap with envoy --mode validate, start nlab's Envoy
# with it, and wait until the admin interface on 127.0.0.1:8588 answers LIVE on /ready. No #-bang line:
# blocks that include this are typed into zsh, whose history expansion would eat it; shells run a
# script without one with sh
mkdir -p /home/learner/lab/envoy
cat > /home/learner/lab/envoy/apply <<'EOF'
# apply [FILE]: check FILE (default ~/lab/envoy/envoy.yaml), start Envoy with it, wait for /ready
cfg=${1:-/home/learner/lab/envoy/envoy.yaml}
envoy --mode validate -l error -c "$cfg" || exit 1
nlab start envoy "$cfg" || exit 1
i=0
until [ "$(curl -sS -m 2 http://127.0.0.1:8588/ready 2>/dev/null)" = LIVE ] || [ $i -ge 40 ]; do
    i=$((i+1)); sleep 0.25
done
echo "ready: $(curl -sS -m 2 http://127.0.0.1:8588/ready 2>&1)"
EOF
chmod +x /home/learner/lab/envoy/apply
