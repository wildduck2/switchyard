# ~/.zshrc: root's, for the Admin terminal and sudo -i: bare, without Oh My Zsh, with Ubuntu's
# prompt, root@node1:~#
PROMPT='%B%F{green}%n@%m%f%b:%B%F{blue}%~%f%b%# '
HISTFILE=~/.zsh_history HISTSIZE=5000 SAVEHIST=10000
setopt append_history hist_ignore_dups
[ -x /usr/bin/dircolors ] && eval "$(dircolors -b)"
alias ls='ls --color=auto' grep='grep --color=auto'

# lessons are written for bash, and their Run buttons type them here. These make zsh
# read them as bash does: a word with * or ? that matches no file stays as typed, as a URL does;
# # starts a comment; $var splits into words; echo leaves \n alone without -e; >file in a pipe
# sends the output to the file alone; == compares; rm * asks nothing; jobs live past an exit; time
# prints real, user and sys a line each; and $EPOCHREALTIME and ${PIPESTATUS[0]} are there
unsetopt nomatch multios equals hup
setopt interactive_comments sh_word_split bsd_echo rm_star_silent
TIMEFMT=$'\nreal\t%*Es\nuser\t%*Us\nsys\t%*Ss'
zmodload zsh/datetime
# zsh keeps a pipe's statuses in $pipestatus, from 1; before each command, PIPESTATUS gets them from 0
TRAPDEBUG() { local -a s=("${pipestatus[@]}"); local -i i; typeset -gA PIPESTATUS=(); for i in {1..$#s}; do PIPESTATUS[$((i - 1))]=$s[i]; done }
