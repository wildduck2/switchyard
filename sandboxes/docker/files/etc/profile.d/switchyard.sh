# Switchyard sandbox shell setup
# root is "learner" at the prompt; another user, such as one a lesson creates, shows as itself.
# zsh, the terminal's, draws its own prompt, from Oh My Zsh's theme, and keeps ~/.zsh_history
if [ -n "$ZSH_VERSION" ]; then
  :
elif [ "$(id -u)" = 0 ]; then
  export PS1='\[\e[1;32m\]learner@\h\[\e[0m\]:\[\e[1;34m\]\w\[\e[0m\]\$ '
  export HISTFILE=/root/.bash_history
else
  export PS1='\[\e[1;32m\]\u@\h\[\e[0m\]:\[\e[1;34m\]\w\[\e[0m\]\$ '
fi
alias ll='ls -la'
if [ -n "$BASH_VERSION" ] && [ -f /usr/share/bash-completion/bash_completion ]; then . /usr/share/bash-completion/bash_completion; fi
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
if [ -z "$SWITCHYARD_MOTD" ]; then
  export SWITCHYARD_MOTD=1
  # short lines, so a narrow terminal does not wrap them mid-word
  printf '\033[2mSwitchyard sandbox: a private Docker host.\n'
  printf 'Nothing here touches your machine.\n'
  printf 'Work in /root/lab. Reset it from the app.\033[0m\n\n'
fi
