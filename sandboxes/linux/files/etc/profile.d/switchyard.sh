# Switchyard sandbox shell setup
# Ubuntu's colored prompt, for every user: learner@node1:~/lab$ and root@node1:~#. zsh draws its
# own, from Oh My Zsh's theme or root's ~/.zshrc. Not exported, as Ubuntu's is not: sh started from
# bash would read it from the environment and print its \u@\h as they are
[ -z "$ZSH_VERSION" ] && PS1='\[\e[01;32m\]\u@\h\[\e[00m\]:\[\e[01;34m\]\w\[\e[00m\]\$ '
alias ll='ls -la'
if [ -n "$BASH_VERSION" ] && [ -f /usr/share/bash-completion/bash_completion ]; then . /usr/share/bash-completion/bash_completion; fi
# once per terminal, the learner's: root's shells, from sudo -i, start bare
if [ -z "$SWITCHYARD_MOTD" ] && [ "$(id -u)" != 0 ] && [ -f /etc/switchyard/motd ]; then
  export SWITCHYARD_MOTD=1
  printf '\033[2m%s\033[0m\n\n' "$(cat /etc/switchyard/motd)"
fi
