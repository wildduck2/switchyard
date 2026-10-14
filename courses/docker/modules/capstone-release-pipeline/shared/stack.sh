# checkpoint 5: stack.yaml from "Deploy the stack", deployed with release 1 unless the stack runs
cd /home/learner/lab/release
[ -s stack.yaml ] || cat > stack.yaml <<'EOF'
services:
  status:
    image: 127.0.0.1:5000/status@${DIGEST:?set DIGEST to the digest the gate passed}
    ports:
      - "8090:8080"
    stop_grace_period: 10s
    deploy:
      replicas: 3
      update_config:
        parallelism: 1
        delay: 5s
        order: start-first
        failure_action: rollback
        monitor: 15s
      rollback_config:
        parallelism: 1
        order: start-first
      restart_policy:
        condition: any
        delay: 2s
EOF
if ! docker service inspect status_status >/dev/null 2>&1; then
  @include vxlan-sweep.sh
  d1=$(docker buildx imagetools inspect 127.0.0.1:5000/status:1 --format '{{json .Manifest}}' | jq -r .digest)
  DIGEST=$d1 docker stack deploy -d=false -c stack.yaml status >/dev/null 2>&1
fi
