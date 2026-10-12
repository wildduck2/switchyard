# Switchyard sandbox shell setup
# root is "learner" at the prompt; another user, such as one a lesson creates, shows as itself
if [ "$(id -u)" = 0 ]; then
  export PS1='\[\e[1;32m\]learner@\h\[\e[0m\]:\[\e[1;34m\]\w\[\e[0m\]\$ '
  export HISTFILE=/root/.bash_history
else
  export PS1='\[\e[1;32m\]\u@\h\[\e[0m\]:\[\e[1;34m\]\w\[\e[0m\]\$ '
fi
alias ll='ls -la'
if [ -n "$BASH_VERSION" ] && [ -f /usr/share/bash-completion/bash_completion ]; then . /usr/share/bash-completion/bash_completion; fi
# once per terminal: a layer replaces the motd with its own
if [ -z "$SWITCHYARD_MOTD" ] && [ -f /etc/switchyard/motd ]; then
  export SWITCHYARD_MOTD=1
  printf '\033[2m%s\033[0m\n\n' "$(cat /etc/switchyard/motd)"
fi
