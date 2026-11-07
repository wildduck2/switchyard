---
id: locales
title: "Locales"
summary: "A locale decides how a program sorts, formats dates and numbers, and which characters it understands. Read the LC variables and which one wins, generate locales in the lab machine, set the system's default, and see what changes in sort, date and ls."
minutes: 30
objectives:
  - Read a locale's name, and say what each `LC_*` category controls
  - Say which of `LC_ALL`, `LC_*` and `LANG` wins, and use each on one command
  - Generate locales with `locale-gen`, and set the system default with `update-locale`
  - See what a locale changes in `sort`, `date`, `ls` and `printf`, and why scripts set `LC_ALL=C`
sources:
  - title: "locale(1)"
    url: https://man7.org/linux/man-pages/man1/locale.1.html
  - title: "locale(7)"
    url: https://man7.org/linux/man-pages/man7/locale.7.html
  - title: "localedef(1)"
    url: https://man7.org/linux/man-pages/man1/localedef.1.html
  - title: "locale.conf(5)"
    url: https://www.freedesktop.org/software/systemd/man/latest/locale.conf.html
resources:
  - title: "Locale Environment Variables (POSIX)"
    url: https://pubs.opengroup.org/onlinepubs/9699919799/basedefs/V1_chap08.html
    kind: spec
    note: "What the standard says each category is and which variable wins."
---

## What a locale is

The same bytes can mean different things to different people. `1.234` is a little over one in English and a bit over a thousand in German. `ä` sorts near `a` in German and after `z` in Swedish. The date's month name has to be in some language.

A **locale** is a named bundle of those answers. Its name has this form:

```text
de_DE.UTF-8
│  │  └── the character encoding
│  └───── the country or territory
└──────── the language
```

Programs ask for it through the C library, and they get a character set, sorting rules, number formats, date formats and more. Most programs written for Linux do this without you noticing, which is exactly why a locale can change a script's results without warning.

`locale` prints what the current shell has asked for. `/usr/bin/locale` is the command, and it comes with the C library:

```console runnable
$ command -v locale
/usr/bin/locale
$ locale
LANG=C.UTF-8
LANGUAGE=
LC_CTYPE="C.UTF-8"
LC_NUMERIC="C.UTF-8"
LC_TIME="C.UTF-8"
LC_COLLATE="C.UTF-8"
LC_MONETARY="C.UTF-8"
LC_MESSAGES="C.UTF-8"
LC_PAPER="C.UTF-8"
LC_NAME="C.UTF-8"
LC_ADDRESS="C.UTF-8"
LC_TELEPHONE="C.UTF-8"
LC_MEASUREMENT="C.UTF-8"
LC_IDENTIFICATION="C.UTF-8"
LC_ALL=
$ locale -a
C
C.utf8
POSIX
```

`-a` lists what's installed here. The node has only three: `C`, `C.utf8` and `POSIX`.

`C` and `POSIX` are two names for the same thing: the plain behaviour the C standard defines, with no language at all. `C.UTF-8` is the same but it understands UTF-8 characters. It's what this node's `LANG` is set to.

## The categories

Each `LC_*` line in `locale`'s output is a category, one kind of decision:

| Variable | Decides |
|---|---|
| `LC_CTYPE` | Which characters exist, which are letters, and how case converts |
| `LC_COLLATE` | Sort order |
| `LC_NUMERIC` | Decimal point and thousands separator |
| `LC_TIME` | Day and month names, and date formats |
| `LC_MONETARY` | Currency symbol and format |
| `LC_MESSAGES` | The language of program messages, and yes/no answers |
| `LC_PAPER` | The default paper size |
| `LC_NAME`, `LC_ADDRESS`, `LC_TELEPHONE`, `LC_MEASUREMENT`, `LC_IDENTIFICATION` | Name and address formats, phone formats, metric or imperial, and details about the locale itself |

`LANG` isn't a category. It's the default for all of them.

`LC_ALL` isn't a category either. It's the override for all of them, and it beats everything. Each category's value is settled in this order:

```text
1. LC_ALL, if it's set            (beats everything)
2. LC_TIME, or whichever LC_*     (for that one category)
3. LANG                           (the default for the rest)
4. C                              (if nothing is set)
```

You can see this in `locale`'s output, with a mix of settings. Values in quotes were worked out from something else, and those without quotes were set directly:

```console runnable
$ LANG=C.UTF-8 LC_TIME=POSIX locale | sed -n 1,5p
LANG=C.UTF-8
LANGUAGE=
LC_CTYPE="C.UTF-8"
LC_NUMERIC="C.UTF-8"
LC_TIME=POSIX
$ LANG=C.UTF-8 LC_TIME=POSIX LC_ALL=POSIX locale | sed -n '1p;4p;$p'
LANG=C.UTF-8
LC_NUMERIC="POSIX"
LC_ALL=POSIX
```

`locale -k` prints what's inside a category. That's the data programs actually get:

```console runnable
$ locale -k decimal_point thousands_sep
decimal_point="."
thousands_sep=""
$ locale -k LC_PAPER | sed -n 1,2p
height=297
width=210
$ locale charmap
UTF-8
```

## Generating locales

The node has so few because each locale is compiled data, and nobody generates them all. There are hundreds. The `locales` package has the sources and the tools, and it's installed in the lab machine, since generating locales changes `/usr/lib/locale` and doesn't belong in the node.

`/etc/locale.gen` lists every locale you could have, one per line and commented out:

```console runnable
$ lab
Ubuntu 26.04 LTS
$ locale -a
C
C.utf8
POSIX
$ wc -l < /etc/locale.gen
519
$ grep -E 'de_DE|en_US|sv_SE' /etc/locale.gen
# de_DE ISO-8859-1
# de_DE.UTF-8 UTF-8
# de_DE@euro ISO-8859-15
# en_US ISO-8859-1
# en_US.ISO-8859-15 ISO-8859-15
# en_US.UTF-8 UTF-8
# sv_SE ISO-8859-1
# sv_SE.ISO-8859-15 ISO-8859-15
# sv_SE.UTF-8 UTF-8
$ ls /usr/share/i18n/locales | wc -l
375
```

To turn one on, remove the `#` and run `locale-gen`. It compiles every uncommented line:

```console runnable
$ sudo sed -i -E 's/^# (de_DE.UTF-8|en_US.UTF-8|sv_SE.UTF-8) /\1 /' /etc/locale.gen
$ grep -E '^[^#]' /etc/locale.gen
de_DE.UTF-8 UTF-8
en_US.UTF-8 UTF-8
sv_SE.UTF-8 UTF-8
$ sudo locale-gen
Generating locales (this might take a while)...
  de_DE.UTF-8... done
  en_US.UTF-8... done
  sv_SE.UTF-8... done
Generation complete.
$ locale -a
C
C.utf8
POSIX
de_DE.utf8
en_US.utf8
sv_SE.utf8
$ ls -l /usr/lib/locale/
total 6192
drwxr-xr-x 3 root root    4096 Sep 27 10:29 C.utf8
-rw-r--r-- 1 root root 6398496 Nov  7 07:14 locale-archive
$ localedef --list-archive
de_DE.utf8
en_US.utf8
sv_SE.utf8
```

`locale-gen` calls `localedef` for each line and packs the result into one file, `/usr/lib/locale/locale-archive`. On Ubuntu `locale-gen de_DE.UTF-8` takes a name on the command line too. Red Hat's systems install them in packages instead (`glibc-langpack-de`), so there's no `locale-gen`.

`localedef` is the compiler underneath, and you can use it directly, to put a locale wherever you can write. `LOCPATH` tells the C library where else to look:

```console runnable
$ mkdir -p ~/lab/loc
$ localedef -i fr_FR -f UTF-8 ~/lab/loc/fr_FR.UTF-8
$ ls ~/lab/loc/fr_FR.UTF-8 | head -n 5
LC_ADDRESS
LC_COLLATE
LC_CTYPE
LC_IDENTIFICATION
LC_MEASUREMENT
$ LOCPATH=~/lab/loc LC_ALL=fr_FR.UTF-8 date -d @1790000000
lun. 21 sept. 2026 14:13:20 UTC
$ date -d @1790000000
Mon Sep 21 14:13:20 UTC 2026
```

## What a locale changes

You're still in the lab machine. Start with `date` and numbers, which use `LC_TIME` and `LC_NUMERIC`:

```console runnable
$ LC_TIME=de_DE.UTF-8 date -d @1790000000
Mo 21. Sep 14:13:20 UTC 2026
$ LC_TIME=sv_SE.UTF-8 date -d @1790000000
mån 21 sep 2026 14:13:20 UTC
$ LC_TIME=de_DE.UTF-8 date -d @1790000000 '+%x %A %B'
21.09.2026 Montag September
$ LC_NUMERIC=en_US.UTF-8 printf "%'d\n" 1234567
bash: warning: setlocale: LC_NUMERIC: cannot change locale (en_US.UTF-8): No such file or directory
1234567
$ LC_NUMERIC=en_US.UTF-8 env printf "%'d\n" 1234567
1,234,567
$ LC_NUMERIC=de_DE.UTF-8 env printf "%'d\n" 1234567
1.234.567
$ LC_NUMERIC=C env printf "%'d\n" 1234567
1234567
$ LC_NUMERIC=de_DE.UTF-8 env printf '%.2f\n' 3,14
3,14
```

The first `printf` line is worth a look. This shell started before those locales existed. The C library looks for its archive once, the first time a program asks, so a running `bash` goes on saying `cannot change locale` about a locale that's there now. `env printf` runs the separate `printf` program, which starts fresh and sees it. So does any new shell.

`printf`'s `'` flag asks for a thousands separator. The last line has a comma in it, since that's what a German-locale `printf` accepts. Scripts that pass numbers between tools can break on exactly this.

Sorting uses `LC_COLLATE`, and this one surprises people:

```sh runnable
cd ~/lab/loc
printf '%s\n' apple Zebra banana Apple 'äpple' zebra '_under' '10' '9' > words
```

```console runnable
$ cd ~/lab/loc
$ LC_ALL=C sort words
10
9
Apple
Zebra
_under
apple
banana
zebra
äpple
$ LC_ALL=en_US.UTF-8 sort words
10
9
apple
Apple
äpple
banana
_under
zebra
Zebra
$ LC_ALL=sv_SE.UTF-8 sort words
10
9
apple
Apple
banana
_under
zebra
Zebra
äpple
```

In `C`, order is just byte values: digits, then capitals, then `_`, then lowercase, with `äpple` at the end because its first byte is above all of those. `en_US` sorts as a dictionary would, ignoring case at first and punctuation altogether, and it treats `ä` as an `a`. In Swedish, `ä` is its own letter after `z`.

`ls` sorts through the same rules, and `grep` ranges and `tr` classes depend on them too:

```console runnable
$ mkdir -p names && touch names/a names/B names/c names/D
$ LC_ALL=C ls names
B  D  a  c
$ LC_ALL=en_US.UTF-8 ls names
a  B  c  D
$ LC_ALL=C sh -c 'cd names; echo [a-c]*'
a c
$ printf 'straße\n' | LC_ALL=C grep -o '[[:alpha:]]*'
stra
e
$ printf 'straße\n' | LC_ALL=de_DE.UTF-8 grep -o '[[:alpha:]]*'
straße
```

The last two lines show `LC_CTYPE`. In `C`, the `ß` is two bytes that aren't letters, so `grep` stops before them and starts again after. In a UTF-8 German locale it's one letter.

`LC_MESSAGES` is the one that disappoints:

```console runnable
$ LC_ALL=de_DE.UTF-8 ls /nothing
ls: cannot access '/nothing': No such file or directory
$ LC_ALL=de_DE.UTF-8 locale -k yesexpr
yesexpr="^[+1jJyY]"
$ ls /usr/share/locale/de/LC_MESSAGES | wc -l
7
$ ls /usr/share/locale/de/LC_MESSAGES/coreutils.mo
ls: cannot access '/usr/share/locale/de/LC_MESSAGES/coreutils.mo': No such file or directory
```

The messages stayed in English, although the locale is German. A locale says *which* language, but the translations are separate files under `/usr/share/locale`, one for each program, and they come in packages such as `language-pack-de`, which aren't installed here. A few programs brought their own German file, and `ls`, from `coreutils`, isn't one of them. `LANGUAGE` is a further variable that gives a list of languages to try for messages (`LANGUAGE=de:en`), and it's used only by programs that have translations.

## Why scripts set LC_ALL=C

Nearly every long-lived script that parses text starts its pipeline with `LC_ALL=C`. Without it, the script's results depend on what the person running it has set. Sort order changes. A decimal point may become a comma. Dates change language. With `C`, you get the same bytes everywhere, and sorting is much faster too.

Setting `LC_ALL` in your shell's startup file is the wrong fix for your own preference, since it beats everything. Set `LANG`, and add individual `LC_*` variables for what you'd like to differ, such as `LC_TIME` for dates.

## The system's default

A login session gets its `LANG` from a file. On this Ubuntu, `/etc/default/locale` is a link to `/etc/locale.conf`, and `update-locale` writes it:

```console runnable
$ readlink /etc/default/locale
../locale.conf
$ sudo update-locale LANG=en_US.UTF-8 LC_TIME=de_DE.UTF-8
$ cat /etc/locale.conf
#  File generated by update-locale
LANG=en_US.UTF-8
LC_TIME=de_DE.UTF-8
$ localectl status | sed -n 1,2p
System Locale: LANG=en_US.UTF-8
               LC_TIME=de_DE.UTF-8
$ validlocale de_DE.UTF-8; echo status $?
locale 'de_DE.UTF-8' valid and available
status 0
$ validlocale xx_XX.UTF-8; echo status $?
locale 'xx_XX.UTF-8' not available
xx_XX.UTF-8 UTF-8
status 1
$ sudo update-locale LANG=xx_XX.UTF-8; echo status $?
*** update-locale: Error: invalid locale settings:  LANG=xx_XX.UTF-8 LC_TIME=de_DE.UTF-8
----------
locale: Cannot set LC_CTYPE to default locale: No such file or directory
locale: Cannot set LC_MESSAGES to default locale: No such file or directory
locale: Cannot set LC_ALL to default locale: No such file or directory
ANSI_X3.4-1968
----------
status 255
$ exit
logout
```

`update-locale` refuses a locale that isn't generated, and that's its value over editing by hand. `localectl set-locale` is the systemd way to write the same file. Your next login in the lab machine gets those values:

```console runnable
$ lab run 'cat /etc/locale.conf'
#  File generated by update-locale
LANG=en_US.UTF-8
LC_TIME=de_DE.UTF-8
$ lab
Ubuntu 26.04 LTS
$ locale | sed -n '1p;4p'
LANG=en_US.UTF-8
LC_NUMERIC="en_US.UTF-8"
$ date -d @1790000000
Mo 21. Sep 14:13:20 UTC 2026
$ sudo update-locale LANG=C.UTF-8 LC_TIME=C.UTF-8
$ exit
logout
```

## A warning you'll meet

Ssh passes `LANG` and `LC_*` from your laptop to the server, if `SendEnv` and `AcceptEnv` allow it. When the server doesn't have that locale, you get warnings like this one:

```console runnable
$ LC_ALL=xx_XX.UTF-8 bash -c 'echo hello'
bash: warning: setlocale: LC_ALL: cannot change locale (xx_XX.UTF-8): No such file or directory
hello
$ LC_ALL=xx_XX.UTF-8 ls /nothing
ls: cannot access '/nothing': No such file or directory
$ LC_ALL=xx_XX.UTF-8 locale -a | wc -l
locale: Cannot set LC_CTYPE to default locale: No such file or directory
locale: Cannot set LC_MESSAGES to default locale: No such file or directory
locale: Cannot set LC_COLLATE to default locale: No such file or directory
3
```

`bash` warns, and `ls` falls back to `C` in silence. The fix is to generate the locale on the server, or to stop sending your own, with `LC_ALL` on the command.

## The commands

| Command | What it does |
|---|---|
| `locale` | Show the current settings |
| `locale -a` | List the locales installed |
| `locale -k NAME` | Print one item, or all of one category |
| `locale charmap` | Print the current encoding |
| `locale-gen` | Compile the lines uncommented in `/etc/locale.gen` |
| `localedef -i SRC -f ENC DIR` | Compile a locale into a folder |
| `localedef --list-archive` | List what's in `locale-archive` |
| `update-locale VAR=VALUE` | Set the system's default |
| `localectl status` | The systemd view of the same settings |
| `validlocale NAME` | Check whether a locale is generated |

## Practice

```quiz
id: loc-wins
question: '`LANG=en_US.UTF-8`, `LC_TIME=de_DE.UTF-8` and `LC_ALL=C` are all set. What language do `date`''s month names use?'
options:
  - text: 'C: `LC_ALL` beats everything, so they''re English abbreviations with no locale at all'
    correct: true
  - text: 'German, because `LC_TIME` names that category'
  - text: 'English from `en_US`, because `LANG` is the system''s language'
  - text: 'It''s an error, since the settings disagree'
explain: 'The order is `LC_ALL`, then the category''s own variable, then `LANG`, then `C`. That''s why you shouldn''t set `LC_ALL` as a preference.'
```

```quiz
id: loc-sort
question: 'Why does a script''s `sort` give a different order on a colleague''s machine?'
options:
  - text: '`LC_COLLATE` differs, so the script should run it as `LC_ALL=C sort`'
    correct: true
  - text: '`sort` uses the file system''s order, and that differs between machines'
  - text: 'Their `sort` is a different version with different rules'
  - text: 'Sort order depends on the time zone'
explain: 'In `C` the order is byte values. In `en_US` it''s dictionary order, ignoring case and punctuation at first. `LC_ALL=C` makes it the same everywhere.'
```

```quiz
id: loc-messages
question: 'You set `LC_ALL=de_DE.UTF-8`, and the month names turn German but `ls` errors stay English. Why?'
options:
  - text: 'A locale names the language, but translations are separate files that aren''t installed here'
    correct: true
  - text: '`ls` ignores `LC_MESSAGES`, since error messages are always English'
  - text: 'The locale wasn''t generated properly'
  - text: 'Messages need `LANG` rather than `LC_ALL`'
explain: 'Month names are in the locale itself. Program messages are in `/usr/share/locale`, and packages like `language-pack-de` supply them.'
```

```quiz
id: loc-gen
question: 'What''s the Debian and Ubuntu way to make `sv_SE.UTF-8` available?'
options:
  - text: 'Uncomment its line in `/etc/locale.gen`, and run `locale-gen`'
    correct: true
  - text: 'Set `LANG=sv_SE.UTF-8`, and it''s generated on first use'
  - text: 'Run `update-locale sv_SE.UTF-8`'
  - text: 'Copy a file into `/etc/default/locale`'
explain: '`locale-gen` compiles each uncommented line into `/usr/lib/locale/locale-archive`. `update-locale` only sets which one is the default, and it refuses one that isn''t generated.'
```

```quiz
id: loc-c
question: 'What are the `C` and `POSIX` locales?'
options:
  - text: 'Two names for one locale: plain byte behaviour, with no language'
    correct: true
  - text: 'The default for American English'
  - text: 'A locale for C programmers, with different sorting from `POSIX`'
  - text: 'Locales that come from the `locales` package'
explain: 'They''re built into the C library, which is why they''re there with no package installed. `C.UTF-8` adds UTF-8 characters to that.'
```

```task
id: loc-generate
title: Generate locales, and set the default
goal: |
  In the lab machine:

  1. Generate `fr_FR.UTF-8` and `ja_JP.UTF-8`, and leave any others as they were.
  2. Set the system's default so that `LANG` is `fr_FR.UTF-8` and `LC_TIME` is `ja_JP.UTF-8`.
setup: |
  lab stop
  lab run 'sed -i -E "s/^(fr_FR.UTF-8|ja_JP.UTF-8) /# \1 /" /etc/locale.gen; locale-gen > /dev/null 2>&1; update-locale LANG=C.UTF-8 LC_TIME=C.UTF-8'
hints:
  - '`sudo sed -i` can remove the `# ` at the start of those two lines in `/etc/locale.gen`. Or, `sudo locale-gen fr_FR.UTF-8 ja_JP.UTF-8`, if you add the lines by hand.'
  - '`sudo locale-gen` compiles them. It takes a moment.'
  - '`sudo update-locale LANG=fr_FR.UTF-8 LC_TIME=ja_JP.UTF-8`.'
checks:
  - name: both are generated
    run: |
      lab run 'locale -a | grep -E "^(fr_FR|ja_JP).utf8$" | sort'
    expect: |
      fr_FR.utf8
      ja_JP.utf8
    timeout: 120
  - name: the default
    run: |
      lab run 'grep -E "^(LANG|LC_TIME)=" /etc/locale.conf | sort'
    expect: |
      LANG=fr_FR.UTF-8
      LC_TIME=ja_JP.UTF-8
solution: |
  lab run 'sed -i -E "s/^# (fr_FR.UTF-8|ja_JP.UTF-8) /\1 /" /etc/locale.gen'
  lab run 'locale-gen > /dev/null 2>&1'
  lab run 'update-locale LANG=fr_FR.UTF-8 LC_TIME=ja_JP.UTF-8'
```

```task
id: loc-compare
title: Prove what a locale changes
goal: |
  `/home/learner/lab/loc2/names` holds a short list of names. Using a locale compiled into `/home/learner/lab/loc2/compiled` with `localedef` (from `en_US`, in `UTF-8`), make two files in `/home/learner/lab/loc2/`:

  - `c.txt`: `names` sorted with `LC_ALL=C`
  - `us.txt`: `names` sorted with `LC_ALL=en_US.UTF-8`

  Do all of this inside the lab machine, which has `localedef`'s sources. `LOCPATH` points at the compiled folder. Your home is the same in the node and in the machine, so the files appear in both.
setup: |
  rm -rf /home/learner/lab/loc2
  mkdir -p /home/learner/lab/loc2
  printf '%s\n' bob Alice carol Dave alice > /home/learner/lab/loc2/names
  chown -R learner:learner /home/learner/lab/loc2
  lab stop
hints:
  - '`localedef -i en_US -f UTF-8 ~/lab/loc2/compiled/en_US.UTF-8`, after `mkdir`.'
  - '`LOCPATH=~/lab/loc2/compiled LC_ALL=en_US.UTF-8 sort names > us.txt`.'
checks:
  - name: byte order
    run: |
      cat /home/learner/lab/loc2/c.txt
    expect: |
      Alice
      Dave
      alice
      bob
      carol
  - name: dictionary order
    run: |
      cat /home/learner/lab/loc2/us.txt
    expect: |
      alice
      Alice
      bob
      carol
      Dave
solution: |
  lab
  cd ~/lab/loc2
  mkdir -p compiled
  localedef -i en_US -f UTF-8 compiled/en_US.UTF-8
  LC_ALL=C sort names > c.txt
  LOCPATH=$PWD/compiled LC_ALL=en_US.UTF-8 sort names > us.txt
```

```mistakes
- Setting `LC_ALL` as a preference. It overrides everything, so nothing else you set will work. Use `LANG` and individual `LC_*` variables.
- Writing a script that parses `sort`, `date` or `printf` output without `LC_ALL=C`. It will break on someone's machine.
- Expecting translated messages from a locale alone. They come in separate language packs.
- Editing `/etc/default/locale` to name a locale that isn't generated. Programs fall back to `C`, with no error from `ls` and a warning from `bash`.
```
