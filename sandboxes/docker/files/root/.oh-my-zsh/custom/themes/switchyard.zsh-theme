# Switchyard's theme: the user and host and the folder as Ubuntu's prompt shows them, after
# robbyrussell's arrow, green when the last command worked and red when it failed, and before its
# git status: ➜ learner@node1:~/lab/app git:(main ✗)$. Root, whose terminal the Docker sandbox
# opens, shows as learner there, as it always has, and its prompt ends in #
PROMPT='%(?:%{$fg_bold[green]%}:%{$fg_bold[red]%})➜ %{$fg_bold[green]%}%(!.learner.%n)@%m%{$reset_color%}:%{$fg_bold[blue]%}%~%{$reset_color%}$(git_prompt_info)%(!.#.$) '

ZSH_THEME_GIT_PROMPT_PREFIX=" %{$fg_bold[blue]%}git:(%{$fg[red]%}"
ZSH_THEME_GIT_PROMPT_SUFFIX="%{$fg_bold[blue]%})%{$reset_color%}"
ZSH_THEME_GIT_PROMPT_DIRTY=" %{$fg[yellow]%}✗"
ZSH_THEME_GIT_PROMPT_CLEAN=""
