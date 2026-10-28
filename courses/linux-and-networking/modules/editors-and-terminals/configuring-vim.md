---
id: configuring-vim
title: "Configuring vim"
summary: "See which files Vim reads when it starts, from the system's /etc/vim/vimrc to defaults.vim, and why a ~/.vimrc of your own turns the defaults off. Write a ~/.vimrc that keeps them and adds your own options, read and change options with :set, and find where one was set with :verbose. Then let the file type decide: syntax highlighting, indentation, and settings for one kind of file in a file-type plugin of your own. Map keys with nnoremap, inoremap and a leader key, add a plugin as a package with its own help, and set up Neovim, which reads a file of its own."
minutes: 50
objectives:
  - Say which files Vim reads at startup, in what order, and why a `~/.vimrc` of your own stops `defaults.vim`
  - Turn options on and off, flip, show and reset them with `:set`, in `~/.vimrc` and while editing, and find where one was set with `:verbose`
  - Turn on syntax highlighting, file-type plugins and indentation, and give one file type its own settings with `setlocal` in `~/.vim/after/ftplugin`
  - Map keys in normal and insert mode with `nnoremap`, `inoremap` and a leader key, and add a plugin as a package with its help tags
sources:
  - title: "Vim help: starting.txt, the vimrc"
    url: https://vimhelp.org/starting.txt.html#vimrc
  - title: "Vim help: starting.txt, defaults.vim"
    url: https://vimhelp.org/starting.txt.html#defaults.vim
  - title: "Vim help: options.txt, :set"
    url: https://vimhelp.org/options.txt.html#%3Aset
  - title: "Vim help: filetype.txt, file-type plugins"
    url: https://vimhelp.org/filetype.txt.html#filetype-plugins
  - title: "Vim help: map.txt, key mapping"
    url: https://vimhelp.org/map.txt.html#key-mapping
  - title: "Vim help: repeat.txt, packages"
    url: https://vimhelp.org/repeat.txt.html#packages
  - title: "Neovim help: starting, the config file"
    url: https://neovim.io/doc/user/starting/#config
resources:
  - title: "Vim's user manual, chapter 5: set your settings"
    url: https://vimhelp.org/usr_05.txt.html
    kind: docs
    note: "The vimrc, options, mappings and packages in the manual's own words, with an example vimrc explained line by line."
  - title: "Vim's user manual, chapter 41: write a Vim script"
    url: https://vimhelp.org/usr_41.txt.html
    kind: docs
    note: "The language a vimrc is written in, for when your settings grow conditions and functions."
---

## Where Vim reads its settings

When Vim starts, it reads its settings from files of Vim commands. `vim --version` names them:

```console runnable
$ mkdir -p ~/lab/editors-and-terminals/configuring-vim

$ cd ~/lab/editors-and-terminals/configuring-vim

$ vim --version | grep -E 'vimrc file|defaults file'
   system vimrc file: "/etc/vim/vimrc"
     user vimrc file: "$HOME/.vimrc"
 2nd user vimrc file: "~/.vim/vimrc"
 3rd user vimrc file: "~/.config/vim/vimrc"
       defaults file: "$VIMRUNTIME/defaults.vim"
```

A **vimrc** is a file of the commands you type after `:`, one a line, without the colon. Vim reads the **system vimrc**, `/etc/vim/vimrc`, first, for every user. Then it reads the first **user vimrc** that exists: `~/.vimrc`, or else `~/.vim/vimrc`, or else `~/.config/vim/vimrc`, only ever one of the three. When none of them exists, it reads the **defaults file**, `defaults.vim`, in its place. `$VIMRUNTIME` is the directory of Vim's own runtime files, `/usr/share/vim/vim91` for this Vim 9.1. It is a variable inside Vim, and the shell does not have it.

Here is the system vimrc without its comments, which start with `"`, or its blank lines:

```console runnable
$ grep -v '^"' /etc/vim/vimrc | grep -v '^$'
runtime! debian.vim
if has("syntax")
  syntax on
endif
if filereadable("/etc/vim/vimrc.local")
  source /etc/vim/vimrc.local
endif
```

**`runtime! debian.vim`** reads Ubuntu's own few settings, which are `nocompatible`, `ruler`, `nomodeline` and a `suffixes` list. **`syntax on`** turns on syntax highlighting, if this Vim was built with it. **`source`** reads another file, `/etc/vim/vimrc.local`, if one exists. That file is where an administrator puts settings for every user. `/etc/vim/vimrc` belongs to the `vim-common` package, and editing it makes each upgrade ask what to do with your changes.

The defaults file holds Vim's suggested settings, each with a comment. Here are five of its lines:

```console runnable
$ grep -n 'skip_defaults_vim\|set scrolloff\|set incsearch\|^map Q\|filetype plugin' /usr/share/vim/vim91/defaults.vim
19:if exists('skip_defaults_vim')
44:set scrolloff=5
48:  set incsearch
62:map Q gq
90:  filetype plugin indent on
```

Line **19** stops the file early when a variable named `skip_defaults_vim` exists. Line **44** keeps five lines visible above and below the cursor. Line **48** searches as you type the pattern. Line **62** is the `Q` you met in the modes lesson, which formats text here instead of entering Ex mode. Line **90** turns on file-type plugins and indentation. `less /usr/share/vim/vim91/defaults.vim` shows all 157 lines.

Inside Vim, **`:scriptnames`** lists every file Vim has read, in order. Make a shell script to look at:

```console runnable
$ printf '#!/bin/sh\nif [ -n "$1" ]; then\n\techo "deploying $1"\nfi\n' > deploy.sh

$ vim deploy.sh
```

Type **`:scriptnames`** and press Enter:

```text
:scriptnames
  1: /etc/vim/vimrc
  2: /usr/share/vim/vim91/debian.vim
  3: /usr/share/vim/vim91/syntax/syntax.vim
  4: /usr/share/vim/vim91/syntax/synload.vim
  5: /usr/share/vim/vim91/syntax/syncolor.vim
  6: /usr/share/vim/vim91/colors/lists/default.vim
  7: /usr/share/vim/vim91/filetype.vim
  8: /usr/share/vim/vim91/autoload/dist/ft.vim
  9: /usr/share/vim/vim91/syntax/sh.vim
 10: /usr/share/vim/vim91/defaults.vim
 11: /usr/share/vim/vim91/ftplugin.vim
 12: /usr/share/vim/vim91/indent.vim
 13: /usr/share/vim/vim91/syntax/nosyntax.vim
 14: /usr/share/vim/vim91/plugin/getscriptPlugin.vim
 15: /usr/share/vim/vim91/plugin/gzip.vim
 16: /usr/share/vim/vim91/plugin/logiPat.vim
 17: /usr/share/vim/vim91/plugin/manpager.vim
 18: /usr/share/vim/vim91/plugin/matchparen.vim
 19: /usr/share/vim/vim91/plugin/netrwPlugin.vim
 20: /usr/share/vim/vim91/pack/dist/opt/netrw/plugin/netrwPlugin.vim
 21: /usr/share/vim/vim91/plugin/openPlugin.vim
 22 A: /usr/share/vim/vim91/autoload/dist/vim9.vim
-- More --
```

Vim read **1**, the system vimrc, and **2**, the `debian.vim` it names. **3** to **6** are the files `syntax on` reads, and **7** and **8** the file-type detection they turn on. Detection found a shell script, so **9** is the highlighting for type `sh`. **10** is `defaults.vim`, read because there is no `~/.vimrc`, and its line 90 read **11** and **12**. `defaults.vim` says `syntax on` too, and with highlighting already on, that reads **13**, which clears it before it is set up again. After all the vimrc files, Vim loads every user's plugins from `$VIMRUNTIME/plugin`, which are **14** and on. **`A`** marks an **autoload** file, which Vim reads only when something first needs it. **`-- More --`** means the list goes on: Space shows the next page, and **`q`** stops. Press **`q`**.

`:set incsearch?` would show the option's value. Put **`:verbose`** in front, and Vim also says where the option was last set. Type **`:verbose set incsearch?`** and Enter:

```text
  incsearch
        Last set from /usr/share/vim/vim91/defaults.vim line 48
Press ENTER or type command to continue
```

`incsearch` was set by line 48 of `defaults.vim`, the line grep found. Press Enter, then quit with **`:q`**.

## A ~/.vimrc of your own

Start with a one-line `~/.vimrc`:

```console runnable
$ printf 'set number\n' > ~/.vimrc

$ vim deploy.sh
```

Each line now has a number. This lesson's terminal is 24 lines tall, and the screens here leave out the `~` lines below the end of the file:

```text
  1 #!/bin/sh
  2 if [ -n "$1" ]; then
  3         echo "deploying $1"
  4 fi
"deploy.sh" 4L, 55B                                           1,1           All
```

Type **`:set incsearch? scrolloff? compatible?`** and Enter:

```text
noincsearch
  scrolloff=0
nocompatible
Press ENTER or type command to continue
```

`noincsearch` and `scrolloff=0` mean `defaults.vim` did not run. **A `~/.vimrc` of your own, even one line long, makes Vim skip `defaults.vim`**, because Vim takes it that your file says everything you want. `nocompatible` is the one thing your `~/.vimrc` keeps for you: when Vim finds a user vimrc, it turns compatible mode off. Type **`:filetype`** and Enter:

```text
filetype detection:ON  plugin:OFF  indent:OFF                 1,1           All
```

`:filetype` shows three switches. **Detection** is on, because `syntax on` in the system vimrc needs it. **Plugins** and **indent** are off, because `defaults.vim` turned them on and it did not run this time. Quit with **`:q`**.

To keep the defaults, a `~/.vimrc` reads `defaults.vim` itself, first:

```console runnable
$ cat > ~/.vimrc <<'EOF'
> " Vim's defaults first: a ~/.vimrc of your own turns them off
> unlet! skip_defaults_vim
> source $VIMRUNTIME/defaults.vim
>
> set number
> set tabstop=4 shiftwidth=4 expandtab
> set hlsearch ignorecase smartcase
> set hidden
> EOF
```

Line by line:

- **`"`** starts a comment.
- **`unlet! skip_defaults_vim`** removes the variable that line 19 of `defaults.vim` checks, in case the system vimrc set it. The `!` keeps `unlet` quiet when the variable does not exist.
- **`source $VIMRUNTIME/defaults.vim`** reads the defaults, as Vim would have.
- The settings come after it, so where both set an option, yours wins:
  - **`number`** numbers the lines.
  - **`tabstop=4`** shows a tab character four columns wide.
  - **`shiftwidth=4`** makes one step of indentation four columns, for `>>`, `<<` and automatic indentation.
  - **`expandtab`** makes the Tab key and indenting put in spaces instead of tab characters.
  - **`hlsearch`** highlights every match of a search.
  - **`ignorecase smartcase`** makes searches ignore case, unless the pattern has a capital letter.
  - **`hidden`** lets you leave a changed buffer without saving it, where the search-and-replace lesson got E37.

One `set` line can hold several options. Open the script again:

```console runnable
$ vim deploy.sh
```

```text
  1 #!/bin/sh
  2 if [ -n "$1" ]; then
  3     echo "deploying $1"
  4 fi
"deploy.sh" 4L, 55B                                           1,1           All
```

Line 3 starts with a tab character, and `tabstop=4` now shows it four columns wide. Type **`:set list`** and Enter:

```text
  1 #!/bin/sh$
  2 if [ -n "$1" ]; then$
  3 ^Iecho "deploying $1"$
  4 fi$
:set list                                                     1,1           All
```

**`list`** shows the characters you cannot see: `^I` is a tab, and `$` marks the end of each line. `expandtab` changes only what you type from now on, so the tab already in the file is still a tab. **`:retab`** redoes the file's tabs with the current settings:

```text
  1 #!/bin/sh$
  2 if [ -n "$1" ]; then$
  3     echo "deploying $1"$
  4 fi$
:retab                                                        1,1           All
```

The tab is four spaces now. Type **`:set nolist`** to hide the marks again, then **`:set tabstop? shiftwidth? expandtab?`** and Enter:

```text
  tabstop=4
  shiftwidth=4
  expandtab
Press ENTER or type command to continue
```

Press Enter.

## Options with :set

**`:set`** with nothing after it lists every option whose value is not Vim's own default. Type **`:set`** and Enter:

```text
:set
--- Options ---
  comments=b:#        ignorecase          mouse=a             smartcase
  display=truncate    incsearch           nrformats=bin,hex   syntax=sh
  expandtab           langnoremap         number              tabstop=4
  filetype=sh       nolangremap           scroll=11           ttimeout
  hidden            nomodeline            scrolloff=5         ttimeoutlen=100
  hlsearch            modified            shiftwidth=4        ttymouse=sgr
  commentstring=# %s
  errorformat=%f:%l:%c: %trror: %m [SC%n],%f:%l:%c: %tarning: %m [SC%n],%f:%l:%c
: %tote: %m [SC%n],%-G%.%#
  fileencoding=utf-8
  fileencodings=ucs-bom,utf-8,default,latin1
  formatoptions=croql
  indentexpr=GetShIndent()
  indentkeys=0{,0},0),0],!^F,o,O,e,0=then,0=do,0=else,0=elif,0=fi,0=esac,0=done,
0=end,),0=;;,0=;&,0=fin,0=fil,0=fip,0=fir,0=fix
  makeprg=shellcheck -f gcc
  runtimepath=~/.vim,/var/lib/vim/addons,/etc/vim,/usr/share/vim/vimfiles,/usr/s
hare/vim/vim91,/usr/share/vim/vim91/pack/dist/opt/netrw,/usr/share/vim/vimfiles/
after,/etc/vim/after,/var/lib/vim/addons/after,~/.vim/after
  suffixes=.bak,~,.swp,.o,.info,.aux,.log,.dvi,.bbl,.blg,.brf,.cb,.ind,.idx,.ilg
,.inx,.out,.toc
Press ENTER or type command to continue
```

Short values share the columns at the top, and a long one takes a line of its own, wrapping at the screen's edge. The options come from four places:

- **Your `~/.vimrc`:** `expandtab`, `hidden`, `hlsearch`, `ignorecase`, `number`, `shiftwidth=4`, `smartcase` and `tabstop=4`.
- **`defaults.vim`:** `display=truncate` shows `@@@` where a long last line does not fit, `incsearch`, `nolangremap` (which shows its opposite, `langnoremap`, too), `mouse=a` lets the mouse move the cursor, `nrformats=bin,hex` stops Ctrl+A counting `010` as octal, `scrolloff=5`, and `ttimeout` with `ttimeoutlen=100` waits a tenth of a second for the rest of a key's code. It also sets `ruler`, `showcmd`, `wildmenu`, `history=200` and `backspace=indent,eol,start`, but with `nocompatible` those are Vim's own defaults already, so `:set` leaves them out.
- **`debian.vim`:** `nomodeline`, which stops Vim obeying settings written inside the files it opens, and the `suffixes` list.
- **This buffer and terminal:** `filetype=sh` and `syntax=sh`, and the settings Vim's own `sh` files gave this script: `comments`, `commentstring`, `formatoptions`, `indentexpr` and `indentkeys`, and `makeprg` and `errorformat`, which make `:make` run `shellcheck` on it. `fileencoding=utf-8` is the encoding Vim found in the file, and `fileencodings` the ones it tries. `modified` is there because `:retab` changed the text, `scroll=11` is half the window's height, and `ttymouse=sgr` is how this terminal reports the mouse.

`runtimepath` is the list of directories Vim searches for its files: `~/.vim` first, then Debian's `/var/lib/vim/addons`, `/etc/vim` and `/usr/share/vim/vimfiles`, then Vim's own directory, and the `after` directories last. **`:set all`** lists every option there is, over several pages.

Press Enter. An option goes back to Vim's own default with **`&`**. Type **`:set tabstop&`**, Enter, then **`:set tabstop?`** and Enter:

```text
  tabstop=8                                                   1,1           All
```

The default is 8, Vim's own, and not the 4 your `~/.vimrc` set. `:retab` changed the file, so quit without saving with **`:q!`**.

Every way to write `:set`:

| Command | Does |
|---|---|
| `:set number` | turn an on-or-off option on |
| `:set nonumber` | turn it off |
| `:set number!`, `:set invnumber` | flip it |
| `:set number?` | show it |
| `:set tabstop=4` | give an option a value, with no spaces around `=` |
| `:set tabstop&` | put it back to Vim's own default |
| `:set path+=/opt/include`, `-=`, `^=` | add to a list or a number, take away, put in front |
| `:set`, `:set all` | list the options that are not the default; list every option |
| `:verbose set tabstop?` | show it, and where it was last set |
| `:setlocal tabstop=2` | set it for this buffer or window only |
| `:help 'tabstop'` | an option's help, with its name in single quotes |

Every option has a short name too, and a vimrc may use either: `:set ts=4 sw=4 et` is `:set tabstop=4 shiftwidth=4 expandtab`. The options most vimrc files set:

| Option | Short | What it does |
|---|---|---|
| `number`, `relativenumber` | `nu`, `rnu` | line numbers; or each line's distance from the cursor |
| `tabstop` | `ts` | how wide a tab character shows |
| `shiftwidth` | `sw` | one step of indentation; `0` means the same as `tabstop` |
| `softtabstop` | `sts` | how far Tab and Backspace move in insert mode |
| `expandtab` | `et` | spaces for the Tab key and for indenting |
| `autoindent` | `ai` | a new line starts with the indentation of the line before |
| `hlsearch`, `incsearch` | `hls`, `is` | highlight every match; search as you type |
| `ignorecase`, `smartcase` | `ic`, `scs` | ignore case, unless the pattern has a capital |
| `hidden` | `hid` | leave a changed buffer without saving it |
| `scrolloff` | `so` | lines kept visible above and below the cursor |
| `wrap` | | long lines go on to the next screen line; `nowrap` scrolls sideways |
| `list`, `listchars` | `lcs` | show tabs and line ends; the characters they show as |
| `mouse` | | `a` gives the mouse to Vim in every mode; empty leaves it to the terminal |
| `cursorline` | `cul` | highlight the cursor's line |
| `laststatus` | `ls` | `2` gives every window a status line |
| `undofile` | `udf` | keep undo history in a file, so it survives quitting |
| `background` | `bg` | `dark` or `light`, so the colours suit the terminal |

## Syntax, file types and indentation

Vim knows hundreds of kinds of file, and three switches decide what it does with them:

- **Detection** sets the `filetype` option, from the file's name or its first line.
- **Plugins** load settings for that type.
- **Indent** loads that type's rules for indenting.

A script with no `.sh` in its name:

```console runnable
$ printf '#!/bin/sh\necho hi\n' > deploy

$ vim deploy
```

Type **`:filetype`** and Enter. With the defaults read, all three switches are on:

```text
filetype detection:ON  plugin:ON  indent:ON                   1,1           All
```

Then type **`:set filetype?`** and Enter:

```text
  1 #!/bin/sh
  2 echo hi
  filetype=sh                                                 1,1           All
```

The name says nothing, but the first line, `#!/bin/sh`, does. Quit with **`:q`**. Each type has up to three files of its own in Vim's directory:

```console runnable
$ ls /usr/share/vim/vim91/syntax/sh.vim /usr/share/vim/vim91/ftplugin/sh.vim /usr/share/vim/vim91/indent/sh.vim
/usr/share/vim/vim91/ftplugin/sh.vim  /usr/share/vim/vim91/syntax/sh.vim
/usr/share/vim/vim91/indent/sh.vim
```

**`syntax/sh.vim`** holds the highlighting rules, **`ftplugin/sh.vim`** the settings for the type, and **`indent/sh.vim`** its indenting rules. In a vimrc of your own, **`syntax on`** and **`filetype plugin indent on`** turn them all on. `defaults.vim` already does both, and `syntax off` and `filetype indent off` turn them off again.

### Settings for one file type

Shell scripts are often indented by two spaces, while your `~/.vimrc` says four. A **file-type plugin** of your own sets options for one type. For type `sh`, Vim runs `ftplugin/sh.vim` from every directory in `runtimepath`, in order: yours in `~/.vim`, Vim's own, and then `~/.vim/after`. One in **`~/.vim/after/ftplugin`** runs after Vim's own, so its settings win:

```console runnable
$ mkdir -p ~/.vim/after/ftplugin

$ printf 'setlocal shiftwidth=2 softtabstop=2 expandtab\n' > ~/.vim/after/ftplugin/sh.vim
```

**`setlocal`** sets the options for this buffer only. `set` would change the global value as well, and every file opened after it starts from the global value. Here is a script with no indentation at all, and a file of another type:

```console runnable
$ printf 'if [ -n "$1" ]; then\necho "one"\nif true; then\necho "two"\nfi\nfi\n' > fix.sh

$ printf 'notes\n' > notes.txt

$ vim fix.sh
```

Type **`:verbose set shiftwidth?`** and Enter:

```text
  shiftwidth=2
        Last set from ~/.vim/after/ftplugin/sh.vim line 1
Press ENTER or type command to continue
```

Press Enter. **`=`** is the operator that indents lines by the file type's rules, and **`gg=G`** runs it over the whole file, from the first line to the last:

```text
  1 if [ -n "$1" ]; then
  2   echo "one"
  3   if true; then
  4     echo "two"
  5   fi
  6 fi
6 lines indented                                              1,1           All
```

Each level is two spaces, from your plugin's `shiftwidth`. Now type **`:e notes.txt`**: `hidden` lets you leave `fix.sh` with its change unsaved. Then **`:set shiftwidth?`**:

```text
  shiftwidth=4                                                1,1           All
```

`notes.txt` is a text file, so it keeps the global four. Quit both without saving with **`:qa!`**.

A vimrc can do the same with an **autocommand**, a command Vim runs when an event happens. The `FileType` event happens when a buffer's `filetype` is set:

```text
augroup my_filetypes
  autocmd!
  autocmd FileType sh setlocal shiftwidth=2 softtabstop=2 expandtab
augroup END
```

`augroup` puts the autocommands in a named group, and `autocmd!` empties the group first. Without it, each `:source ~/.vimrc` would add another copy of every autocommand. Both ways work. A file per type keeps `~/.vimrc` short.

## Mappings

A **mapping** makes a key, or a few keys, do other keys. `defaults.vim` has one:

```console runnable
$ vim notes.txt
```

Type **`:verbose map Q`** and Enter:

```text
noxQ             gq
        Last set from /usr/share/vim/vim91/defaults.vim line 62
Press ENTER or type command to continue
```

The first column is the modes the mapping works in: **`n`** normal, **`o`** operator-pending, after an operator such as `d`, and **`x`** visual. Next is the key, **`Q`**, and then what it does, **`gq`**. Press Enter and quit with **`:q`**.

The commands that map are named by mode:

| Command | Maps in |
|---|---|
| `nnoremap` | normal mode |
| `inoremap` | insert mode |
| `xnoremap`, `vnoremap` | visual mode; visual and select mode |
| `onoremap` | operator-pending mode |
| `cnoremap` | command-line mode |
| `noremap` | normal, visual and operator-pending mode |

`nore` means **no remapping**: the keys on the right run as Vim's own, never through another mapping. `nmap`, `imap` and `map` do remap, so a mapping can set off another, or itself. Use the `noremap` forms unless you mean that. `:nunmap KEY` removes a normal-mode mapping, and `:nmap` alone lists them all. Special keys go in angle brackets: `<CR>` is Enter, `<Esc>`, `<Space>`, `<Tab>`, and `<C-s>` is Ctrl+S.

Most single keys already do something, so mappings of your own usually start with a **leader**, a key that you give up for your own use. `<leader>` in a mapping stands for the value of the `mapleader` variable at the moment the mapping is made, and a backslash when it is not set. Add a leader and two mappings to `~/.vimrc`:

```console runnable
$ printf 'let mapleader = ","\nnnoremap <leader>n :set number!<CR>\ninoremap jk <Esc>\n' >> ~/.vimrc

$ tail -3 ~/.vimrc
let mapleader = ","
nnoremap <leader>n :set number!<CR>
inoremap jk <Esc>

$ vim notes.txt
```

**`let`** sets a variable, here the leader, and it must come before the mappings that use it. **`,n`** in normal mode types `:set number!` and Enter. **`jk`** in insert mode is Esc, so you can leave insert mode without reaching for Esc. Press **`,n`**:

```text
notes
:set number!                                                  1,1           All
```

The numbers are gone, and the command the mapping typed is on the last line. Press **`,n`** again:

```text
  1 notes
:set number!                                                  1,1           All
```

`,` is also a key of Vim's own, which repeats an `f` search backwards. After you press it, Vim waits a second, the `timeoutlen` option, to see whether `n` follows. Now press **`o`**, type **`added in insert mode`**, and type **`jk`**:

```text
  1 notes
  2 added in insert mode
                       ^  jk
                                                              2,20          All
```

`-- INSERT --` is gone from the last line, and the cursor is back on the last character, as after Esc. Type **`:nmap ,n`** and Enter:

```text
n  ,n          * :set number!<CR>                             2,20          All
```

`n` is the mode, and `,n` the keys, with the leader already put in. **`*`** marks a mapping that does not remap. Type **`:verbose imap jk`** and Enter:

```text
i  jk          * <Esc>
        Last set from ~/.vimrc line 11
Press ENTER or type command to continue
```

Press Enter. Vim keeps the path of the vimrc it read in **`$MYVIMRC`**. Type **`:echo $MYVIMRC`** and Enter:

```text
/home/learner/.vimrc                                          2,20          All
```

After you change your vimrc, **`:source $MYVIMRC`** reads it again without restarting Vim. Quit without saving with **`:q!`**.

## Plugins and packages

A **plugin** is a file of Vim script that adds commands, mappings or settings. At startup, Vim loads every `.vim` file in the `plugin` directory of each directory in `runtimepath`, which are the `plugin/` lines `:scriptnames` showed. A **package** is a directory of plugins. Each directory under **`~/.vim/pack/NAME/start/`** is added to `runtimepath` at startup and its plugins load. One under **`~/.vim/pack/NAME/opt/`** waits until you type **`:packadd`** with its name. Vim comes with optional packages of its own:

```console runnable
$ ls /usr/share/vim/vim91/pack/dist/opt
cfilter  editexisting  helptoc  matchit     osc52      termdebug
comment  editorconfig  hlyank   netrw       shellmenu
dvorak   helpcurwin    justify  nohlsearch  swapmouse
```

**`comment`** adds `gc`, an operator that comments lines out and back in, and **`matchit`** makes `%` jump between words such as `if` and `fi`, not only brackets. Try `comment` on the script:

```console runnable
$ vim deploy.sh
```

Type **`:packadd comment`** and Enter, then **`3G`** and **`gcc`**:

```text
  1 #!/bin/sh
  2 if [ -n "$1" ]; then
  3     # echo "deploying $1"
  4 fi
:packadd comment                                              3,2-5         All
```

`gc` takes a motion, as `d` does, and `gcc` is the current line. It uses `commentstring`, which the `sh` plugin set to `# %s`. Quit without saving with **`:q!`**. To load a package on every start, put `packadd comment` in `~/.vimrc`.

A package of your own needs only directories and files. This one adds a `:Hello` command and its help:

```console runnable
$ mkdir -p ~/.vim/pack/my/start/hello/plugin ~/.vim/pack/my/start/hello/doc

$ printf 'command Hello echo "hello from my plugin"\n' > ~/.vim/pack/my/start/hello/plugin/hello.vim

$ printf '*hello.txt*  My first plugin\n\n*:Hello*\n:Hello    Says hello.\n' > ~/.vim/pack/my/start/hello/doc/hello.txt

$ helpztags ~/.vim/pack/my/start/hello/doc
Processing /home/learner/.vim/pack/my/start/hello/doc

$ cat ~/.vim/pack/my/start/hello/doc/tags
:Hello	hello.txt	/*:Hello*
hello.txt	hello.txt	/*hello.txt*
```

**`command Hello`** defines a command of your own. Its name must start with a capital letter, which keeps it apart from Vim's. In a help file, a word between stars, such as `*:Hello*`, is a **tag**, a place `:help` can jump to. `:help` finds tags through a file named `tags`, and **`helpztags`**, Debian's script from the `vim-common` package, writes one for each directory you name. Each line of `tags` holds a tag, the file it is in, and the search that finds it, with tabs between them. Inside Vim, **`:helptags ~/.vim/pack/my/start/hello/doc`** does the same for one directory, and **`:helptags ALL`** for every `doc` directory in `runtimepath`. Start Vim:

```console runnable
$ vim
```

Type **`:Hello`** and Enter:

```text
hello from my plugin                                          0,0-1         All
```

Then **`:help :Hello`** and Enter:

```text
hello.txt  My first plugin

:Hello
:Hello    Says hello.
hello.txt [Help][RO]                                          3,1            All
  1
[No Name]                                                     0,0-1          All
"hello.txt" [readonly] 4L, 61B
```

The help opens in a window of its own above the empty buffer, with the cursor on the tag, line 3. The help window hides the stars around tags. Quit both windows with **`:qa`**.

Plugins other people write are usually git repositories with the same `plugin` and `doc` directories, and installing one is a clone into a package. On a machine with network access, it looks like this:

```console
$ git clone https://github.com/tpope/vim-surround ~/.vim/pack/plugins/start/vim-surround

$ vim -c 'helptags ALL' -c q
```

Plugin managers such as vim-plug do the cloning and updating for you. Packages need nothing but Vim.

## Neovim

Neovim reads none of the files above. Open it:

```console runnable
$ nvim notes.txt
```

```text
notes
notes.txt                                                     1,1            All
```

There are no line numbers, so `~/.vimrc` was not read. Neovim always has a status line, and keeps the last line for messages. Type **`:echo stdpath("config")`** and Enter:

```text
/home/learner/.config/nvim
```

That is Neovim's directory, which holds either **`init.vim`**, in Vim script, or **`init.lua`**, in Lua. Now type **`:set incsearch? hlsearch? hidden?`** and Enter:

```text
  incsearch
  hlsearch
  hidden
Press ENTER or type command to continue
```

Neovim's own defaults already have what `defaults.vim` and most vimrc files add, including `filetype plugin indent on` and `syntax on`, so a Neovim config is often short. Press Enter and quit with **`:q`**. Here is one in Lua:

```console runnable
$ mkdir -p ~/.config/nvim

$ printf 'vim.opt.number = true\nvim.opt.tabstop = 4\nvim.opt.shiftwidth = 4\nvim.opt.expandtab = true\n' > ~/.config/nvim/init.lua

$ nvim notes.txt
```

```text
  1 notes
notes.txt                                                     1,1            All
```

**`vim.opt.NAME = VALUE`** is Lua's `:set`. A leader is `vim.g.mapleader = ","`, and `vim.keymap.set("n", "<leader>n", ":set number!<CR>")` maps without remapping, as `nnoremap` does. An `init.vim` holding the same lines as a vimrc works as well, but Neovim refuses to have both: with the two files it says `E5422: Conflicting configs`. Quit with **`:q`**.

## The commands

| Command | Does |
|---|---|
| `vim --version` | the vimrc and defaults files this Vim reads, among much else |
| `/etc/vim/vimrc`, `/etc/vim/vimrc.local` | the system vimrc; the place for every user's local settings |
| `~/.vimrc`, `~/.vim/vimrc`, `~/.config/vim/vimrc` | your vimrc: the first one that exists |
| `unlet! skip_defaults_vim`, `source $VIMRUNTIME/defaults.vim` | keep the defaults in a vimrc of your own |
| `:scriptnames` | every file Vim has read |
| `:set OPTION`, `no`, `!`, `?`, `=`, `&` | on, off, flip, show, give a value, the default |
| `:set`, `:set all` | the options not at their default; every option |
| `:verbose set OPTION?`, `:verbose map KEY` | where an option or a mapping was last set |
| `:setlocal` | an option for this buffer or window only |
| `:retab` | redo the tabs with the current `tabstop` and `expandtab` |
| `syntax on`, `filetype plugin indent on`, `:filetype` | turn on highlighting; plugins and indenting; show the switches |
| `~/.vim/after/ftplugin/TYPE.vim` | your settings for one file type |
| `autocmd FileType TYPE CMD` in an `augroup` | the same, inside a vimrc |
| `=`, `gg=G` | indent by the file type's rules; the whole file |
| `nnoremap`, `inoremap`, `xnoremap`, `noremap` | map keys in a mode, without remapping |
| `:nmap`, `:imap`, `:nunmap` | list mappings; remove one |
| `let mapleader = ","`, `<leader>` | the leader key, and its place in a mapping |
| `$MYVIMRC`, `:source $MYVIMRC` | the vimrc Vim read; read it again |
| `~/.vim/pack/NAME/start/`, `opt/`, `:packadd` | packages loaded at startup; when you ask |
| `helpztags DIR`, `:helptags DIR`, `:helptags ALL` | make the `tags` file for help |
| `~/.config/nvim/init.vim`, `init.lua` | Neovim's config, in Vim script or in Lua |

```quiz
id: vc-defaults-skipped
question: "You make a  ~/.vimrc  with one line,  set number . Searching no longer moves as you type, and  scrolloff  is 0. Why?"
options:
  - "set number turns incsearch off"
  - text: "With a ~/.vimrc of your own, Vim no longer reads defaults.vim"
    correct: true
  - "~/.vimrc replaces /etc/vim/vimrc"
  - "The file needs a  :  before each command"
explanation: "defaults.vim is read only when no user vimrc exists. A ~/.vimrc that wants the defaults starts with  unlet! skip_defaults_vim  and  source $VIMRUNTIME/defaults.vim . The system vimrc is still read."
```

```quiz
id: vc-setlocal
question: "Why does a file-type plugin use  setlocal shiftwidth=2  rather than  set shiftwidth=2 ?"
options:
  - "set does not work in a plugin"
  - text: "set also changes the global value, and files opened later start from it"
    correct: true
  - "setlocal is faster"
  - "setlocal keeps the value after Vim quits"
explanation: "setlocal changes only the buffer's own value. With set, the first shell script you open would change the global value, and every file you open after it would get 2."
```

```quiz
id: vc-after
question: "Why does your plugin for type  sh  go in  ~/.vim/after/ftplugin/  rather than  ~/.vim/ftplugin/ ?"
options:
  - "Vim never reads ~/.vim/ftplugin"
  - text: "after runs last, after Vim's own ftplugin/sh.vim, so its settings win"
    correct: true
  - "after is read only for shell scripts"
  - "~/.vim/ftplugin is for Neovim"
explanation: "runtimepath lists ~/.vim first and ~/.vim/after last. A plugin in ~/.vim/ftplugin runs before Vim's own, which may set the same options again."
```

```quiz
id: vc-noremap
question: "What does  nnoremap  do that  nmap  does not?"
options:
  - "It works in every mode"
  - text: "It runs the keys on its right as Vim's own, never through other mappings"
    correct: true
  - "It cannot be removed"
  - "It needs a leader key"
explanation: "Both map in normal mode. With nmap, the keys on the right go through the mappings again, so one mapping can set off another, or itself."
```

```mistakes
- **A `~/.vimrc` without the defaults.** Your own vimrc turns `defaults.vim` off. Start it with `unlet! skip_defaults_vim` and `source $VIMRUNTIME/defaults.vim`.
- **Spaces around `=`.** `set tabstop = 4` fails with `E521: Number required after =`. Write `set tabstop=4`.
- **`set` in a file-type plugin.** It changes the global value, and every file opened after it gets the type's settings. Use `setlocal`.
- **The plugin in `~/.vim/ftplugin`.** It runs before Vim's own, which may set the same options again. Put it in `~/.vim/after/ftplugin`.
- **`map` instead of `nnoremap`.** `map` works in three modes and remaps the keys on its right. Name the mode and use `noremap`.
- **`mapleader` after the mappings.** Each mapping takes the leader as it was when it was made. Set `mapleader` first.
- **Editing `/etc/vim/vimrc`.** Your settings go in `~/.vimrc`, and every user's in `/etc/vim/vimrc.local`.
- **Help with no tags.** `:help :Hello` fails with `E149: Sorry, no help for :Hello` until `helpztags` or `:helptags` writes the `tags` file.
- **Expecting Neovim to read `~/.vimrc`.** It reads `~/.config/nvim/init.vim` or `init.lua`.
```

## Practice

These tasks run in your sandbox. Each one works in `~/lab/editors-and-terminals/configuring-vim`. Write the files with Vim or with the shell, then press **Check my work**.

```task
id: vc-vimrc
title: A vimrc that keeps the defaults
goal: |
  Write `~/.vimrc` so that Vim starts with its own defaults from `defaults.vim`, and on top of them has:
  - line numbers,
  - tabs shown two columns wide, indentation in steps of two, and spaces instead of tab characters,
  - searches that ignore case, unless the pattern has a capital letter.
setup: |
  mkdir -p /home/learner/lab/editors-and-terminals/configuring-vim
hints:
  - 'Start with `unlet! skip_defaults_vim` and `source $VIMRUNTIME/defaults.vim`: with a `~/.vimrc` of your own, Vim no longer reads `defaults.vim` by itself.'
  - 'The options are `number`, `tabstop`, `shiftwidth`, `expandtab`, `ignorecase` and `smartcase`. Several can share one `set` line, with no spaces around `=`.'
  - 'Open Vim and type `:set incsearch? tabstop?`. `incsearch` comes from `defaults.vim`, and `tabstop=2` from your file.'
checks:
  - name: "~/.vimrc sets the six options"
    run: vim -N -es -n -i NONE -u ~/.vimrc -c 'call writefile(map(split(execute("set number? tabstop? shiftwidth? expandtab? ignorecase? smartcase?"), "\n"), "trim(v:val)"), "/dev/stdout")' -c 'qa!'
    expect: |
      number
      tabstop=2
      shiftwidth=2
      expandtab
      ignorecase
      smartcase
  - name: "Vim's defaults still load"
    run: vim -N -es -n -i NONE -u ~/.vimrc -c 'call writefile(map(split(execute("set incsearch? scrolloff?"), "\n"), "trim(v:val)"), "/dev/stdout")' -c 'qa!'
    expect: |
      incsearch
      scrolloff=5
solution: |
  cat > ~/.vimrc <<'EOF'
  unlet! skip_defaults_vim
  source $VIMRUNTIME/defaults.vim
  set number tabstop=2 shiftwidth=2 expandtab
  set ignorecase smartcase
  EOF
  cat ~/.vimrc
```

```task
id: vc-ftplugin
title: Two spaces for JavaScript and HTML
goal: |
  Make JavaScript and HTML files indent by two spaces: `shiftwidth=2`, `softtabstop=2` and `expandtab`, set in their own buffers only, by file-type plugins of your own in `~/.vim/after/ftplugin`. Every other file keeps the global values. `app.js`, `index.html` and `notes.txt` in `~/lab/editors-and-terminals/configuring-vim` are there to try them on.
setup: |
  mkdir -p /home/learner/lab/editors-and-terminals/configuring-vim
  cd /home/learner/lab/editors-and-terminals/configuring-vim && printf 'function hello() {\nreturn 1;\n}\n' > app.js && printf '<ul>\n<li>one</li>\n</ul>\n' > index.html && printf 'notes\n' > notes.txt
hints:
  - 'Open `app.js` and type `:set filetype?` to see the type''s name, and do the same for `index.html`.'
  - 'One file per type: `~/.vim/after/ftplugin/javascript.vim` and `~/.vim/after/ftplugin/html.vim`, each with one `setlocal` line.'
  - '`setlocal`, not `set`: `set` also changes the global value, and every file opened after it gets two.'
  - 'Open `app.js` and type `gg=G` to see the lines indented by two.'
checks:
  - name: JavaScript files get two spaces
    run: cd /home/learner/lab/editors-and-terminals/configuring-vim && vim -N -es -n -i NONE -u NONE --cmd 'filetype plugin indent on' -c 'call writefile(map(split(execute("set filetype? shiftwidth? softtabstop? expandtab?"), "\n"), "trim(v:val)"), "/dev/stdout")' -c 'qa!' app.js
    expect: |
      filetype=javascript
      shiftwidth=2
      softtabstop=2
      expandtab
  - name: HTML files get two spaces
    run: cd /home/learner/lab/editors-and-terminals/configuring-vim && vim -N -es -n -i NONE -u NONE --cmd 'filetype plugin indent on' -c 'call writefile(map(split(execute("set filetype? shiftwidth? softtabstop? expandtab?"), "\n"), "trim(v:val)"), "/dev/stdout")' -c 'qa!' index.html
    expect: |
      filetype=html
      shiftwidth=2
      softtabstop=2
      expandtab
  - name: Other files keep the global values
    run: cd /home/learner/lab/editors-and-terminals/configuring-vim && vim -N -es -n -i NONE -u NONE --cmd 'filetype plugin indent on' --cmd 'set shiftwidth=4 softtabstop=0 noexpandtab' -c 'e index.html' -c 'e notes.txt' -c 'call writefile(map(split(execute("set filetype? shiftwidth? softtabstop? expandtab?"), "\n"), "trim(v:val)"), "/dev/stdout")' -c 'qa!' app.js
    expect: |
      filetype=text
      shiftwidth=4
      softtabstop=0
      noexpandtab
solution: |
  mkdir -p ~/.vim/after/ftplugin
  printf 'setlocal shiftwidth=2 softtabstop=2 expandtab\n' > ~/.vim/after/ftplugin/javascript.vim
  cp ~/.vim/after/ftplugin/javascript.vim ~/.vim/after/ftplugin/html.vim
  cat ~/.vim/after/ftplugin/html.vim
```

```task
id: vc-mapping
title: A leader and two mappings
goal: |
  Add to `~/.vimrc`:
  - Space as the leader key,
  - `<leader>l` in normal mode, which flips the `list` option on and off,
  - `jj` in insert mode, which goes back to normal mode as Esc does.
setup: |
  mkdir -p /home/learner/lab/editors-and-terminals/configuring-vim
hints:
  - '`let mapleader = " "` makes Space the leader. It must come before the mappings that use `<leader>`, since each takes the leader as it is when it is made.'
  - '`nnoremap <leader>l :set list!<CR>`: `!` after an on-or-off option flips it, and `<CR>` presses Enter.'
  - '`inoremap jj <Esc>` is the insert-mode one. Open a file, press Space and `l` twice, and type `jj` in insert mode, to try them.'
checks:
  - name: Space then l flips list, both ways
    run: |-
      vim -N -es -n -i NONE -u ~/.vimrc -c 'let a = &list' -c 'call feedkeys(" l", "x")' -c 'let b = &list' -c 'call feedkeys(" l", "x")' -c 'call writefile([a == b ? "no change" : "flipped", b == &list ? "no change" : "flipped"], "/dev/stdout")' -c 'qa!'
    expect: |
      flipped
      flipped
  - name: jj leaves insert mode
    run: vim -N -es -n -i NONE -u ~/.vimrc -c 'call feedkeys("ionejjotwo\<Esc>", "x")' -c 'call writefile(getline(1, "$"), "/dev/stdout")' -c 'qa!'
    expect: |
      one
      two
solution: |
  printf 'let mapleader = " "\nnnoremap <leader>l :set list!<CR>\ninoremap jj <Esc>\n' >> ~/.vimrc
  tail -3 ~/.vimrc
```
