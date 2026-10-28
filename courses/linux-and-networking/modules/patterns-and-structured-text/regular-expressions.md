---
id: regular-expressions
title: Regular expressions
summary: "Describe the text you want instead of spelling it out. A regular expression matches any one character with a dot, the start and end of a line with ^ and $, a set of characters with brackets and classes such as [[:digit:]], and repeats with *, +, ? and bounds. Group with parentheses, choose with |, and match the same text again with a back-reference. Learn the two flavours POSIX defines in regex(7), basic and extended, which characters are special in each, how a match is chosen (leftmost, then longest), the GNU extensions such as \\b and \\w, and the Perl flavour of grep -P."
minutes: 50
objectives:
  - Match any character, the start and end of a line, and sets of characters with `.`, `^`, `$`, brackets and classes such as `[[:upper:]]`
  - Repeat a part of a pattern with `*`, `+`, `?` and bounds such as `{2,3}`, and say which characters are special in a basic and an extended expression
  - Group with parentheses, choose with `|`, and match repeated text with a back-reference such as `\1`
  - Predict which part of a line a pattern matches, leftmost and then longest, and keep a match short with a negated class
  - Use the GNU extensions `\b`, `\<`, `\>`, `\w` and `\s`, say how `grep -P` differs, and quote a pattern so the shell leaves it alone
sources:
  - title: "regex(7)"
    url: https://man7.org/linux/man-pages/man7/regex.7.html
  - title: "GNU grep manual: Regular Expressions"
    url: https://www.gnu.org/software/grep/manual/html_node/Regular-Expressions.html
  - title: "GNU grep manual: Basic vs Extended Regular Expressions"
    url: https://www.gnu.org/software/grep/manual/html_node/Basic-vs-Extended.html
  - title: "GNU grep manual: Character Classes and Bracket Expressions"
    url: https://www.gnu.org/software/grep/manual/html_node/Character-Classes-and-Bracket-Expressions.html
  - title: "POSIX.1-2024: Regular Expressions"
    url: https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap09.html
  - title: "LPIC-1 objective 103.7"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "GNU grep manual: The Backslash Character and Special Expressions"
    url: https://www.gnu.org/software/grep/manual/html_node/The-Backslash-Character-and-Special-Expressions.html
    kind: docs
    note: "Every GNU backslash extension in one table: \\b, \\B, \\<, \\>, \\w, \\W, \\s and \\S, and the warnings grep gives for a stray backslash."
  - title: "pcre2pattern(3)"
    url: https://www.pcre.org/current/doc/html/pcre2pattern.html
    kind: docs
    note: "The full syntax of the Perl-compatible expressions grep -P uses: \\d, lazy repeats, look-arounds and \\K."
---

## A pattern instead of a word

A **regular expression** describes text instead of spelling it out. Most characters in it match themselves, and a few are special. The most common one is **`.`**, which matches any one character. `grep` prints every line that has a match somewhere in it:

```console runnable
$ mkdir -p ~/lab/patterns-and-structured-text/regular-expressions

$ cd ~/lab/patterns-and-structured-text/regular-expressions

$ printf 'cat\ncot\ncut\ncart\ncoat\nact\nscatter\nc t\nCat\n' > words.txt

$ grep 'c.t' words.txt
cat
cot
cut
scatter
c t
```

`c.t` means a `c`, any one character, then a `t`. The dot matched `a`, `o`, `u` and the space. `cart` and `coat` have two characters between the `c` and the `t`, `act` has none, and `Cat` starts with a capital, which is a different character. `scatter` matched because the pattern only has to match part of the line: its `cat` is in the middle.

**`-o`** (only matching) prints the part of each line that matched instead of the whole line, which shows exactly what the pattern found:

```console runnable
$ grep -o 'c.t' words.txt
cat
cot
cut
cat
c t
```

The fourth `cat` is the one inside `scatter`. Use `-o` whenever a pattern surprises you. The single quotes are not part of the pattern: they stop the shell from changing it before `grep` sees it, which this lesson comes back to at the end.

## Anchors: ^ and $

**`^`** matches the start of a line and **`$`** its end. They match a position, not a character, so they make a pattern fit the whole line or one end of it:

```console runnable
$ grep '^c' words.txt
cat
cot
cut
cart
coat
c t

$ grep 't$' words.txt
cat
cot
cut
cart
coat
act
c t
Cat

$ grep '^c.t$' words.txt
cat
cot
cut
c t
```

`^c.t$` says the line starts, then `c`, one character, `t`, and the line ends, so `scatter` no longer matches. With both anchors, a pattern must match the whole line.

The anchors find blank lines and comments in a configuration file. **`-n`** puts each line's number in front of it:

```console runnable
$ printf '# settings\nport=8080\n\n  # indented comment\nhost=example.org\n\n' > app.conf

$ grep -n '^$' app.conf
3:
6:

$ grep -n '^#' app.conf
1:# settings
```

`^$` is a start of line followed straight away by an end of line: an empty line. `^#` found only the first comment, because line 4 starts with two spaces. The section on repeats below finds both.

## Sets of characters: brackets and classes

A **bracket expression** matches one character from a list. **`[aeiou]`** matches any one vowel, and a **`^`** straight after the `[` turns it round: **`[^aeiou]`** matches any one character that is not a vowel:

```console runnable
$ grep 'c[aeiou]t' words.txt
cat
cot
cut
scatter

$ grep 'c[^aeiou]t' words.txt
c t
```

A `-` between two characters is a range: **`[0-9]`** is any digit and **`[a-z]`** any small letter. A range follows the order of the locale; in this machine's `C.UTF-8` that is the characters' numbers, so `[a-z]` is the 26 small letters of English and nothing else. regex(7) warns that ranges depend on the locale, and **character classes** say what you mean in any locale. A class is a name between `[:` and `:]`, and it goes inside a bracket expression, so it has two pairs of brackets:

```console runnable
$ grep '[[:upper:]]' words.txt
Cat

$ echo 'café naïve' | grep -o '[[:alpha:]]*'
café
naïve

$ echo 'café' | grep -o '[a-z]*'
caf
```

`[[:alpha:]]` knows that `é` and `ï` are letters; `[a-z]` stopped at the `é`. The classes regex(7) lists are:

| Class | Matches |
|---|---|
| `[[:digit:]]` | a digit, 0 to 9 |
| `[[:alpha:]]`, `[[:alnum:]]` | a letter; a letter or a digit |
| `[[:upper:]]`, `[[:lower:]]` | a capital; a small letter |
| `[[:space:]]` | a space, tab, newline, carriage return, vertical tab or form feed |
| `[[:blank:]]` | a space or a tab |
| `[[:punct:]]` | punctuation: printable, and not a letter, digit or space |
| `[[:xdigit:]]` | a hexadecimal digit: 0 to 9, A to F, a to f |
| `[[:cntrl:]]`, `[[:print:]]`, `[[:graph:]]` | a control character; a printable one, space included; a printable one except space |

A class needs both pairs of brackets. With one pair, `[:upper:]` would be a list of the characters `:`, `u`, `p`, `e` and `r`, which is never what anyone means, so GNU `grep` refuses it and exits with status 2, its status for an error:

```console runnable
$ grep '[:upper:]' words.txt
grep: character class syntax is [[:space:]], not [:space:]

$ echo $?
2
```

`grep` exits with 0 when it found a line, 1 when it found none, and 2 when something went wrong, such as a broken pattern or a missing file. A script can tell "no match" from "error" by that number.

Inside brackets the special characters lose their meaning: **`[.]`** is a literal dot. Outside brackets, a backslash does the same: **`\.`** is a dot and nothing else. Two characters need care inside brackets: a **`]`** must come first, or it would end the list, and a **`-`** must come first or last, or it would make a range:

```console runnable
$ printf 'a-b\na]b\na.b\naxb\n' > marks.txt

$ grep 'a.b' marks.txt
a-b
a]b
a.b
axb

$ grep 'a[.]b' marks.txt
a.b

$ grep 'a\.b' marks.txt
a.b

$ grep 'a[]-]b' marks.txt
a-b
a]b
```

Forgetting the backslash before a dot is the most common pattern bug, because the dot still matches the dot and the mistake goes unseen. `1.5` also matches `1x5`:

```console runnable
$ echo 'version 1.5 and 1x5' | grep -o '1.5'
1.5
1x5

$ echo 'version 1.5 and 1x5' | grep -o '1\.5'
1.5
```

A backslash on its own is written `\\`, a backslash that stands for itself:

```console runnable
$ printf 'C:\\Users\\ana\n' | grep -o '\\'
\
\
```

## Repeats: *, +, ? and bounds

**`*`** after a character, a bracket expression or a group matches it zero or more times. `b*` matches nothing, `b`, `bb`, and so on:

```console runnable
$ printf 'ab\nabb\nabbb\na\nb\nxyz\n' > bees.txt

$ grep -o 'ab*' bees.txt
ab
abb
abbb
a
```

`a` matched too: an `a` followed by no `b` at all is still "an `a` and zero or more `b`". Zero matters more than it seems. **`x*`** matches every line, because every line has zero `x` in it:

```console runnable
$ grep -c 'x*' bees.txt
6

$ echo 'x' | grep -o 'y*'

$ echo $?
0
```

**`-c`** counts matching lines instead of printing them: all six. `y*` matched the empty text at the start of `x`, so `grep` reported a match, status 0, but `-o` prints no empty matches, so the screen stayed blank. To mean "one or more digits", write the digit twice: **`[0-9][0-9]*`**, one digit and then any number more.

Now both comments in `app.conf` are easy: any number of spaces, then `#`:

```console runnable
$ grep -n '^ *#' app.conf
1:# settings
4:  # indented comment

$ grep -n '^[[:space:]]*#' app.conf
1:# settings
4:  # indented comment
```

The second form also allows tabs. The other repeats are **`+`**, one or more; **`?`**, zero or one; and a **bound** in braces: **`{3}`** exactly three, **`{2,3}`** two to three, **`{2,}`** two or more. Which characters you type for them depends on the flavour of regular expression, the subject of the next section.

## Basic and extended expressions

POSIX defines two flavours, and regex(7), the manual page about them, describes both. `man` fits a page to the width of your terminal; **`MANWIDTH=80`** fixes it at 80 columns, so the lines below wrap where yours do:

```console runnable
$ MANWIDTH=80 man -P cat 7 regex > regex.txt

$ grep -A 7 'Obsolete ("basic")' regex.txt
       Obsolete ("basic") regular expressions differ in several respects.  '|',
       '+',  and  '?'  are  ordinary  characters and there is no equivalent for
       their functionality.  The delimiters for bounds are "\{" and "\}",  with
       '{'  and  '}'  by  themselves  ordinary characters.  The parentheses for
       nested subexpressions are "\(" and "\)", with '(' and ')' by  themselves
       ordinary  characters.  '^' is an ordinary character except at the begin‐
       ning of the RE or(!) the beginning of a parenthesized subexpression, '$'
       is an ordinary character except at the end of the RE or(!) the end of  a
```

**Basic** regular expressions (BRE) are what `grep` and `sed` use unless told otherwise. **Extended** regular expressions (ERE) are what **`grep -E`**, **`sed -E`** and `awk` use; regex(7) calls them "modern". The difference is which characters are special: in a basic expression `+`, `?`, `|`, `(`, `)`, `{` and `}` are ordinary characters, and the extended meaning needs a backslash in front:

```console runnable
$ grep 'ab+' bees.txt

$ echo $?
1

$ grep 'ab\+' bees.txt
ab
abb
abbb

$ grep -E 'ab+' bees.txt
ab
abb
abbb
```

The first `grep` looked for the three characters `a`, `b` and `+`, found none, and exited with 1. `\+` in a basic expression and `+` in an extended one both mean "one or more". POSIX says a basic expression has no `+` at all; `\+`, `\?` and `\|` are GNU extensions, so they work in GNU `grep` and `sed` but not in every `grep`. The same goes for `?`:

```console runnable
$ printf 'color\ncolour\ncolouur\ncolr\n' > spell.txt

$ grep 'colou?r' spell.txt

$ grep 'colou\?r' spell.txt
color
colour

$ grep -E 'colou?r' spell.txt
color
colour
```

Bounds work the same way, `\{2,3\}` in a basic expression and `{2,3}` in an extended one:

```console runnable
$ grep '^ab\{2,3\}$' bees.txt
abb
abbb

$ grep -E '^ab{2}$' bees.txt
abb

$ grep -E '^ab{2,}$' bees.txt
abb
abbb
```

It works the other way round as well: in an extended expression, a backslash makes a special character ordinary. `x+y` is literal text to a basic expression and needs `x\+y` in an extended one:

```console runnable
$ echo 'x+y=z' | grep -o 'x+y'
x+y

$ echo 'x+y=z' | grep -o -E 'x\+y'
x+y
```

**`egrep`** is an old name for `grep -E` and **`fgrep`** for `grep -F`, which turns patterns off entirely and searches for fixed text. On this machine they are small scripts that run `grep` with the option, and GNU `grep` has stopped documenting them, so write `grep -E` and `grep -F`:

```console runnable
$ cat /usr/bin/egrep
#!/bin/sh
cmd=${0##*/}
exec grep -E "$@"

$ echo 'version 1.5 and 1x5' | grep -o -F '1.5'
1.5
```

| Character | Basic (`grep`, `sed`) | Extended (`grep -E`, `sed -E`, `awk`) |
|---|---|---|
| `.` `[` `]` `*` `\` | special | special |
| `^` | special at the start, or after `\(` | special everywhere |
| `$` | special at the end, or before `\)` | special everywhere |
| `+` `?` `\|` | ordinary; each one with a backslash in front is a GNU extension | special |
| `(` `)` | ordinary; `\(` `\)` make a group | special: a group |
| `{` `}` | ordinary; `\{` `\}` make a bound | special: a bound |
| `\1` to `\9` | a back-reference | a back-reference in GNU tools; POSIX has none |

The `^` and `$` rows show in a basic expression: away from the ends they are ordinary characters, so `a^b` is three characters to match:

```console runnable
$ echo 'a^b$c' | grep -o 'a^b'
a^b

$ echo 'a^b$c' | grep -o 'b$c'
b$c
```

## Groups and choices

**Parentheses** make a group, which a repeat treats as one piece, and **`|`** chooses between whole alternatives. Both are extended syntax, so this section uses `grep -E`:

```console runnable
$ printf 'GET /index.html 200\nPOST /login 302\nGET /about 404\nDELETE /cart 204\nHEAD / 200\n' > access.log

$ grep -E '^(GET|POST) ' access.log
GET /index.html 200
POST /login 302
GET /about 404

$ grep -E ' (4|5)[0-9]{2}$' access.log
GET /about 404

$ echo 'ababab' | grep -o -E '(ab)+'
ababab
```

`^(GET|POST) ` is the start of the line, then `GET` or `POST`, then a space. Without the parentheses, `|` splits the whole pattern in two, so `^GET|POST ` would mean "`GET` at the start, or `POST ` anywhere". `(ab)+` repeats the group, `ab` one or more times, where `ab+` would repeat only the `b`.

In a basic expression the same pattern needs backslashes on every special character, `\(`, `\|` and `\)`, which is why the extended flavour is easier to read for anything with groups:

```console runnable
$ grep '^\(GET\|POST\) ' access.log
GET /index.html 200
POST /login 302
GET /about 404
```

The flavours are not only `grep`'s. `sed` and `awk`, later in this module, read the same patterns: `sed` basic unless given `-E`, and `awk` always extended:

```console runnable
$ echo 'port 8080 and 443' | sed 's/[0-9]+/N/g'
port 8080 and 443

$ echo 'port 8080 and 443' | sed -E 's/[0-9]+/N/g'
port N and N

$ awk '/^(GET|POST) /' access.log
GET /index.html 200
POST /login 302
GET /about 404
```

## Which part matches: leftmost, then longest

When a pattern could match a line in several places, regex(7) gives the rule:

```console runnable
$ grep -A 3 'could match more than one' regex.txt
       In the event that an RE could match more than one substring of  a  given
       string,  the RE matches the one starting earliest in the string.  If the
       RE could match more than  one  substring  starting  at  that  point,  it
       matches  the  longest.   Subexpressions  also match the longest possible
```

First the match that starts furthest left, then, of the matches that start there, the longest. A `*` therefore takes as much as it can, which is called being **greedy**:

```console runnable
$ echo abbbc | grep -o 'bb*'
bbb

$ echo 'a1b a2b' | grep -o 'a.*b'
a1b a2b

$ echo '<b>bold</b> and <i>it</i>' | grep -o '<.*>'
<b>bold</b> and <i>it</i>
```

`a.*b` was meant to find `a1b` and `a2b`, but `.*` can match `b` and spaces too, so the longest match ran from the first `a` to the last `b`. The figure shows how the engine gets there: `.*` first takes everything to the end of the line, and gives characters back one at a time until the rest of the pattern can match.

```figure regex-matching
Two panels, each a row of eleven character cells holding <b>bold</b>. The left panel, grep -o '<.*>', shows three steps: first < matches the first cell; then .* takes all ten cells that are left and the final > finds only the end of the line, so the try fails; then .* gives back one cell and > matches the last cell, so the match is all eleven characters. The right panel, grep -o '<[^>]*>', shows two steps: < matches the first cell, [^>]* takes only the b because it cannot match >, and > matches the third cell, giving <b>; then the next try starts after that match, skips b, o, l and d, which are not <, and matches </b> in the last four cells.
```

The cure is to say what the middle may not contain. **`[^>]*`** is any number of characters that are not `>`, so the match cannot run past the first `>`; `[^b]*` does the same for `b`:

```console runnable
$ echo '<b>bold</b> and <i>it</i>' | grep -o '<[^>]*>'
<b>
</b>
<i>
</i>

$ echo 'a1b a2b' | grep -o 'a[^b]*b'
a1b
a2b
```

With `-o`, `grep` starts looking again right after each match, which is how it found four tags on one line.

The rule applies to alternatives too. POSIX takes the longest alternative, whatever order they are written in. The Perl flavour of **`grep -P`** takes the first alternative that works and lets `*?` match as little as it can:

```console runnable
$ echo abcd | grep -o -E 'a|ab'
ab

$ echo abcd | grep -o -P 'a|ab'
a

$ echo 'a1b a2b' | grep -o -P 'a.*?b'
a1b
a2b
```

`grep -P` understands Perl-compatible expressions, the kind Python, JavaScript and most programming languages use. It adds **`\d`** for a digit, lazy repeats such as `*?`, and more, but regex(7) does not describe it and `sed` and `awk` do not understand it. Learn it from pcre2pattern(3), in this lesson's resources, and use it with `grep` only.

## Back-references: the same text again

A group remembers what it matched, and **`\1`** matches that same text again; `\2` is the second group, counted by its opening parenthesis, and so on to `\9`. regex(7) describes back-references for basic expressions; GNU tools allow them in extended ones as well:

```console runnable
$ printf 'this is is wrong\nthe theory holds\nno no no\nfine line\nabcabc\n' > draft.txt

$ grep '\(is\) \1' draft.txt
this is is wrong

$ grep -E '([a-z]+) \1' draft.txt
this is is wrong
the theory holds
no no no

$ grep -E '^(.+)\1$' draft.txt
abcabc
```

`([a-z]+) \1` is meant to find a word typed twice, but `the theory` matched: `the`, a space, and then `the` again at the start of `theory`. `^(.+)\1$` matches a line that is one piece twice over, and only `abcabc` is.

## GNU extensions: words and spaces

To say "a whole word", GNU tools add a few backslash sequences that POSIX does not have. **`\b`** matches the edge of a word, and **`\<`** and **`\>`** its start and its end. A word, to them, is letters, digits and underscores:

```console runnable
$ echo 'cat category concat' | grep -o '\bcat\b'
cat

$ echo 'cat category concat' | grep -o '\<cat'
cat
cat

$ echo 'cat category concat' | grep -o 'cat\>'
cat
cat

$ grep -o -E '\b([a-z]+) \1\b' draft.txt
is is
no no
```

`\<cat` matched the start of `cat` and of `category`; `cat\>` matched `cat` and the end of `concat`. With a word edge at each end, the doubled-word pattern no longer matches `the theory`.

**`\w`** is one word character, `[_[:alnum:]]`, and **`\W`** any other. **`\s`** is one space character, `[[:space:]]`, and **`\S`** any other. `cat -A`, from [[text-processing]], shows a tab as `^I`:

```console runnable
$ echo 'user_name-2 x' | grep -o '\w\+'
user_name
2
x

$ printf 'tab\there  and  spaces\n' | grep -o '\s\+' | cat -A
^I$
  $
  $
```

The underscore is part of a word and the `-` is not, which split `user_name-2` in two.

## Characters, bytes and the locale

A dot matches one *character*, and under a UTF-8 locale a character can be several bytes. `é` is two bytes in UTF-8, as [[text-processing]] showed; `od -c` prints them:

```console runnable
$ printf 'caf\303\251\n' > cafe.txt

$ grep -o 'caf.' cafe.txt | od -c
0000000   c   a   f 303 251  \n
0000006

$ LC_ALL=C grep -o 'caf.' cafe.txt | od -c
0000000   c   a   f 303  \n
0000005
```

In `C.UTF-8` the dot took both bytes of `é`. With `LC_ALL=C`, which treats every byte as a character, the dot took one byte and cut the `é` in half. A script that matches text with accents needs a UTF-8 locale.

## Quote the pattern

The shell reads a command line before `grep` does, and `*`, `?` and `[` are wildcards to the shell as well. [[the-command-line]] showed how it replaces a word such as `a*` with the names of the files that match. Unquoted, a pattern can turn into file names:

```console runnable
$ touch at.txt

$ grep a* words.txt

$ echo grep a* words.txt
grep access.log app.conf at.txt words.txt
```

The shell turned `a*` into four file names, so `grep` searched for the text `access.log` in `app.conf`, `at.txt` and `words.txt`, found nothing and printed nothing. With no file names starting with `a`, the same command would have worked, which makes this bug come and go. Put every pattern in single quotes, where the shell changes nothing, not even `$` or `\`.

Finally, a broken pattern is an error, status 2, rather than a pattern that matches nothing:

```console runnable
$ grep -E '(' bees.txt
grep: Unmatched ( or \(

$ grep -E '*a' bees.txt
grep: warning: * at start of expression
ab
abb
abbb
a
```

A `*` with nothing before it has nothing to repeat: a basic expression treats it as a plain `*`, and `grep -E` warns and ignores it.

## The commands

| Pattern | Matches |
|---|---|
| `.` | any one character |
| `^`, `$` | the start of the line; the end of the line |
| `[abc]`, `[^abc]`, `[a-z]` | one of a, b, c; one character that is none of them; one in the range |
| `[[:digit:]]`, `[[:alpha:]]`, `[[:space:]]`, `[[:upper:]]` | one character of a class, in any locale |
| `\.`, `[.]`, `\\` | a literal dot; a literal dot; a backslash |
| `*` | the piece before it, zero or more times |
| `+`, `?` (ERE); `\+`, `\?` (GNU BRE) | one or more; zero or one |
| `{3}`, `{2,3}`, `{2,}` (ERE); `\{2,3\}` (BRE) | exactly 3; 2 to 3; 2 or more |
| `(ab)`, `a\|b` (ERE); `\(ab\)` (BRE) | a group; either side |
| `\1` | the text group 1 matched, again |
| `\b`, `\<`, `\>`, `\w`, `\s` (GNU) | a word edge, start, end; a word character; a space character |
| `grep -E`, `grep -F`, `grep -P` | extended patterns; fixed text; Perl-compatible patterns |
| `grep -o`, `-n`, `-c` | only the matched parts; line numbers; a count of lines |
| `man 7 regex` | the two POSIX flavours, basic and extended |

```quiz
id: re-dot-literal
question: "versions.txt holds the lines 1.5 and 1x5. Which command prints only 1.5?"
options:
  - "grep '1.5' versions.txt"
  - "grep -E '1.5' versions.txt"
  - text: "grep '1\\.5' versions.txt"
    correct: true
  - "grep '1*5' versions.txt"
explanation: "A dot matches any one character, so 1.5 also matches 1x5, in either flavour. A backslash makes it a literal dot, and so does [.]."
```

```quiz
id: re-bre-plus
question: "In plain grep, without -E, what does the pattern  ab+  match?"
options:
  - "An a and then one or more b"
  - text: "The three characters a, b and +"
    correct: true
  - "An a and then zero or more b"
  - "Nothing: grep reports an error"
explanation: "In a basic expression + is an ordinary character. Write ab\\+ (a GNU extension) or grep -E 'ab+' for one or more b."
```

```quiz
id: re-star-zero
question: "What does  grep -c 'x*' file  count in a file of 10 lines, only 2 of which contain an x?"
options:
  - "2"
  - "0"
  - text: "10"
    correct: true
  - "The number of x characters"
explanation: "x* matches zero or more x, and every line has zero x in it, so every line matches. One or more is xx* in a basic expression or x+ in an extended one."
```

```quiz
id: re-greedy
question: "What does  echo 'say \"hi\" and \"bye\"' | grep -o '\".*\"'  print?"
options:
  - "\"hi\" and \"bye\" on two lines"
  - "\"hi\""
  - text: "\"hi\" and \"bye\", the whole quoted stretch on one line"
    correct: true
  - "Nothing"
explanation: "A match starts as far left as it can and is then as long as it can be, so .* runs to the last quote. '\"[^\"]*\"' stops at the first closing quote and prints \"hi\" and \"bye\" on two lines."
```

```quiz
id: re-class-brackets
question: "Why does  grep '[:digit:]' file  fail with an error in GNU grep?"
options:
  - "digit is not a class name"
  - "Classes only work with grep -E"
  - "The quotes stop the class from working"
  - text: "A class must go inside a bracket expression, as [[:digit:]]; [:digit:] alone would be a list of the characters : d i g t"
    correct: true
explanation: "The class name between [: and :] is only special inside another pair of brackets. GNU grep refuses the one-bracket form because it is almost always a mistake, and exits with status 2."
```

```mistakes
- **A dot meant as a dot.** `.` matches any character, so `1.5` also matches `1x5`. Write `\.` or `[.]`.
- **`+`, `?`, `|` or `{}` in a basic expression.** They are ordinary characters there. Use `grep -E`, or the backslashed forms.
- **`*` meant as "one or more".** It allows zero, so `[0-9]*` matches every line. Write `[0-9][0-9]*` or `[0-9]+` with `-E`.
- **`.*` in the middle of a pattern.** It runs to the last possible match. Say what the middle may not contain, such as `[^>]*`.
- **One pair of brackets round a class.** `[:digit:]` is an error in GNU `grep`. Write `[[:digit:]]`.
- **An unquoted pattern.** The shell expands `*`, `?` and `[...]` into file names first. Single-quote every pattern.
- **`\d` outside `grep -P`.** Basic and extended expressions have no `\d`. Write `[0-9]` or `[[:digit:]]`.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/patterns-and-structured-text/regular-expressions`.

```task
id: re-iso-dates
title: Only the dates in ISO form
goal: |
  `~/lab/patterns-and-structured-text/regular-expressions/dates.txt` has one entry per line. Some are dates written as four digits, a dash, two digits, a dash and two digits, such as `2026-10-28`, and nothing else on the line. Write `iso-dates.txt` in that folder with exactly those lines, in the file's order.
setup: |
  mkdir -p /home/learner/lab/patterns-and-structured-text/regular-expressions
  cd /home/learner/lab/patterns-and-structured-text/regular-expressions && rm -f iso-dates.txt && printf '2026-10-28\n2026-1-5\n26-10-28\n2025-12-31 deploy\nx2024-02-29\n2024-02-29\n20261028\n1999-07-04\n' > dates.txt
hints:
  - '`[0-9]{4}` is four digits in an extended expression, so use `grep -E`.'
  - 'Without `^` and `$`, a line with more text around a date matches too.'
checks:
  - name: iso-dates.txt has the three lines that are only an ISO date
    run: cat /home/learner/lab/patterns-and-structured-text/regular-expressions/iso-dates.txt
    expect: |
      2026-10-28
      2024-02-29
      1999-07-04
solution: |
  cd ~/lab/patterns-and-structured-text/regular-expressions
  grep -E '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' dates.txt > iso-dates.txt
  cat iso-dates.txt
```

```task
id: re-doubled-words
title: Words typed twice
goal: |
  `~/lab/patterns-and-structured-text/regular-expressions/report.txt` is a draft with some words typed twice in a row, such as `the the`. Write `doubled.txt` in that folder with each doubled pair, as the two words and the space between them, one pair a line, in the order they appear. A word that only starts or ends with the same letters, as in `the theory` or `This is`, is not doubled.
setup: |
  mkdir -p /home/learner/lab/patterns-and-structured-text/regular-expressions
  cd /home/learner/lab/patterns-and-structured-text/regular-expressions && rm -f doubled.txt && printf 'We ran the the tests on Monday.\nThen the theory held up.\nThe results were were good.\nThis is fine.\nNobody saw it it twice.\n' > report.txt
hints:
  - 'A group and a back-reference match the same word again: `([a-z]+) \1` with `grep -E`.'
  - 'That alone also matches `the the` in `the theory` and `is is` in `This is`. GNU `\b` marks the edge of a word.'
  - '`-o` prints only the matched part.'
checks:
  - name: doubled.txt has the three doubled pairs and nothing else
    run: cat /home/learner/lab/patterns-and-structured-text/regular-expressions/doubled.txt
    expect: |
      the the
      were were
      it it
solution: |
  cd ~/lab/patterns-and-structured-text/regular-expressions
  grep -o -E '\b([a-z]+) \1\b' report.txt > doubled.txt
  cat doubled.txt
```

```task
id: re-settings
title: The settings that are set
goal: |
  `~/lab/patterns-and-structured-text/regular-expressions/service.conf` mixes settings with comments and mistakes. A setting is a line that is a name made of small letters and underscores, an `=`, and a value of at least one character, with no spaces round the `=`. Write `settings.txt` in that folder with exactly those lines, in the file's order.
setup: |
  mkdir -p /home/learner/lab/patterns-and-structured-text/regular-expressions
  cd /home/learner/lab/patterns-and-structured-text/regular-expressions && rm -f settings.txt && printf '# service settings\nport=8080\n# port=80\nhost = example.org\nmax_conn=100\nPORT=9090\ntimeout=\nlog_level=debug\n  name=web-1\nname=web-1\n' > service.conf
hints:
  - '`[a-z_]` is one small letter or underscore, and `+` after it allows more of them, with `grep -E`.'
  - 'A value of at least one character is `.+`, or `..*` in a basic expression.'
  - 'Anchor both ends, or the commented and indented lines match too.'
checks:
  - name: settings.txt has the four well-formed settings
    run: cat /home/learner/lab/patterns-and-structured-text/regular-expressions/settings.txt
    expect: |
      port=8080
      max_conn=100
      log_level=debug
      name=web-1
solution: |
  cd ~/lab/patterns-and-structured-text/regular-expressions
  grep -E '^[a-z_]+=.+$' service.conf > settings.txt
  cat settings.txt
```
