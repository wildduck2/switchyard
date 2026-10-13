# checkpoint 3: compose.yaml from "Compose the stack" (restored, so a re-prepare resets it)
cd /home/learner/lab/m12
cat > compose.yaml <<'EOF'
@include compose-basic.yaml
EOF
docker compose up -d --wait >/dev/null 2>&1; true
