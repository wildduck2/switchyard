# The Docker course's shell setup, for every login on a node with the docker-tools add-on
# `ssh node2 <command>` typed at the prompt would read the lines pasted after it as the remote
# command's input, and they would never run here. Given a command, it reads nothing (-n) instead,
# unless it has input piped in or asks for a terminal over there (-t).
ssh() {
  local a value= words=0
  if [ -t 0 ]; then
    for a in "$@"; do
      if [ -n "$value" ]; then value=; continue; fi
      case $a in
        -[BbcDEeFIiJLlmOoPpQRSWw]) value=1 ;;
        -*t*) words=-99 ;;
        -*) ;;
        *) words=$((words + 1)) ;;
      esac
    done
  fi
  if [ "$words" -gt 1 ]; then command ssh -n "$@"; else command ssh "$@"; fi
}
# Docker Model Runner pulls models itself, not through the Engine, so it never uses the Engine's
# registry mirror. `docker model install-runner` passes this variable to the runner container,
# which then tries the sandbox's Docker Hub cache before Docker Hub. Containers on the default
# bridge cannot resolve the name `mirror`, so the runner is given its address
m=$(getent hosts mirror 2>/dev/null | awk '{print $1; exit}')
[ -n "$m" ] && export MODEL_RUNNER_REGISTRY_MIRRORS="http://$m:5000"
unset m
# Docker Agent sends anonymous usage data unless this is false
export TELEMETRY_ENABLED=false
