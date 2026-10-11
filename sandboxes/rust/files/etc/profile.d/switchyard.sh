# Switchyard sandbox shell setup
export PATH="$HOME/.cargo/bin:$PATH"
if [ "$(id -u)" = 0 ]; then
  export PS1='\[\e[1;32m\]learner@\h\[\e[0m\]:\[\e[1;34m\]\w\[\e[0m\]\$ '
  export HISTFILE=/root/.bash_history
else
  export PS1='\[\e[1;32m\]\u@\h\[\e[0m\]:\[\e[1;34m\]\w\[\e[0m\]\$ '
fi
alias ll='ls -la'
if [ -n "$BASH_VERSION" ] && [ -f /usr/share/bash-completion/bash_completion ]; then . /usr/share/bash-completion/bash_completion; fi
if [ -z "$SWITCHYARD_MOTD" ]; then
  export SWITCHYARD_MOTD=1
  # short lines, so a narrow terminal does not wrap them mid-word
  printf '\033[2mSwitchyard sandbox: Rust %s and Neovim.\n' "$(rustc --version 2>/dev/null | cut -d' ' -f2)"
  printf 'Nothing here touches your machine.\n'
  printf 'Work in /root/lab. Reset it from the app.\033[0m\n\n'
fi
