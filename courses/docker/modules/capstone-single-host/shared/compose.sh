# checkpoint 3: compose.yaml from "Compose the stack"
cd /root/lab/m12
[ -f compose.yaml ] || cat > compose.yaml <<'EOF'
@include compose-basic.yaml
EOF
