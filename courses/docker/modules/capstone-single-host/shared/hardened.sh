# checkpoint 4: the hardened compose.yaml from "Harden and limit" (restored, so a re-prepare resets it)
cd /home/learner/lab/m12
cat > compose.yaml <<'EOF'
@include compose-hardened.yaml
EOF
