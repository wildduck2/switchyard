# checkpoint 4: the hardened compose.yaml from "Harden and limit"
cd /root/lab/m12
grep -q 'cap_drop' compose.yaml 2>/dev/null || cat > compose.yaml <<'EOF'
@include compose-hardened.yaml
EOF
