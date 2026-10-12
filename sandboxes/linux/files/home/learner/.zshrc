# ~/.zshrc: Oh My Zsh, kept light: one theme, the git plugin, and nothing that checks for updates
# or rewrites what is typed, so a lesson's command runs as it reads
export ZSH=/usr/share/oh-my-zsh
ZSH_THEME=robbyrussell
plugins=(git)
zstyle ':omz:update' mode disabled
DISABLE_MAGIC_FUNCTIONS=true
ZSH_CACHE_DIR=$HOME/.cache/oh-my-zsh
ZSH_COMPDUMP=$ZSH_CACHE_DIR/zcompdump
source $ZSH/oh-my-zsh.sh
# a lesson's commands as bash runs them: a word with * or ? that matches no file stays as typed,
# as a URL does, and # starts a comment
unsetopt nomatch
setopt interactive_comments
