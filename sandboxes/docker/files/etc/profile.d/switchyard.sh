# Switchyard sandbox shell setup
export PS1='\[\e[1;32m\]learner@\h\[\e[0m\]:\[\e[1;34m\]\w\[\e[0m\]\$ '
export HISTFILE=/root/.bash_history
alias ll='ls -la'
if [ -n "$BASH_VERSION" ] && [ -f /usr/share/bash-completion/bash_completion ]; then . /usr/share/bash-completion/bash_completion; fi
if [ -z "$SWITCHYARD_MOTD" ]; then
  export SWITCHYARD_MOTD=1
  # short lines, so a narrow terminal does not wrap them mid-word
  printf '\033[2mSwitchyard sandbox: a private Docker host.\n'
  printf 'Nothing here touches your machine.\n'
  printf 'Work in /root/lab. Reset it from the app.\033[0m\n\n'
fi
