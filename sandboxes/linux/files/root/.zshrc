# ~/.zshrc: root's, bare, without Oh My Zsh: Ubuntu's prompt, root@node1:~#
PROMPT='%B%F{green}%n@%m%f%b:%B%F{blue}%~%f%b%# '
HISTFILE=~/.zsh_history HISTSIZE=5000 SAVEHIST=10000
setopt append_history hist_ignore_dups interactive_comments
unsetopt nomatch
[ -x /usr/bin/dircolors ] && eval "$(dircolors -b)"
alias ls='ls --color=auto' grep='grep --color=auto'
