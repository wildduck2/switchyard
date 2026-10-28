---
id: encodings-and-line-endings
title: Encodings and line endings
summary: "Text is bytes, and an encoding says which bytes mean which characters: ASCII for 128 of them, the ISO-8859 family for one region each, UTF-8 for all of Unicode. Tell them apart with file and od, convert between them with iconv, and recognise the damage when the wrong one is used. Show invisible characters with cat -A, fix the Windows line endings that break scripts, remove a byte-order mark, and carry bytes through text with base64."
minutes: 40
objectives:
  - Explain ASCII, Unicode code points, the ISO-8859 family and UTF-8, and read a file's bytes with `od`
  - Guess a file's encoding with `file`, convert it with `iconv -f -t`, and recognise text decoded with the wrong encoding
  - Show tabs, line ends, carriage returns and bytes above 127 with `cat -A`
  - Fix Windows line endings with `tr -d '\r'`, and remove a UTF-8 byte-order mark
  - Encode and decode bytes as text with `base64`, `base32` and `basenc`, and say why that hides nothing
sources:
  - title: "iconv(1)"
    url: https://man7.org/linux/man-pages/man1/iconv.1.html
  - title: "iconvconfig(8)"
    url: https://man7.org/linux/man-pages/man8/iconvconfig.8.html
  - title: "file(1)"
    url: https://man7.org/linux/man-pages/man1/file.1.html
  - title: "utf-8(7)"
    url: https://man7.org/linux/man-pages/man7/utf-8.7.html
  - title: "iso_8859-1(7)"
    url: https://man7.org/linux/man-pages/man7/iso_8859-1.7.html
  - title: "GNU coreutils: cat invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/cat-invocation.html
  - title: "GNU coreutils: base64 invocation"
    url: https://www.gnu.org/software/coreutils/manual/html_node/base64-invocation.html
  - title: "LPIC-1 objective 103.2"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "The Absolute Minimum Every Software Developer Must Know About Unicode"
    url: https://www.joelonsoftware.com/2003/10/08/the-absolute-minimum-every-software-developer-absolutely-positively-must-know-about-unicode-and-character-sets-no-excuses/
    kind: docs
    note: "Joel Spolsky's short history of code pages, Unicode and UTF-8, and why there is no such thing as plain text."
---

## Characters, code points and bytes

A file holds bytes, numbers from 0 to 255. An *encoding* says which character each byte, or run of bytes, stands for.

- **ASCII** has 128 characters, numbered 0 to 127, one byte each: the English letters, digits, punctuation and control characters such as the newline (10), the tab (9) and the carriage return (13). It has no `é`, no `ß` and no `€`.
- **ISO-8859** is a family of one-byte encodings that keep ASCII in 0 to 127 and use 128 to 255 for one region's letters each: ISO-8859-1, called Latin-1, for Western Europe, ISO-8859-2 for Central Europe, ISO-8859-5 for Cyrillic, ISO-8859-15 for Latin-1 with `€` added. The same byte is a different letter in each, and a file does not say which one it uses.
- **Unicode** gives every character in every script one number, its *code point*, written `U+` and hexadecimal: `é` is U+00E9 and `€` is U+20AC. Unicode is the list; an encoding still has to turn the numbers into bytes.
- **UTF-8** is the encoding of Unicode that Linux and the web use. ASCII characters stay one byte, the same byte, so ASCII text is already UTF-8. Every other character takes two to four bytes, all of them 128 or more.

This machine's locale uses UTF-8, which is how the terminal reads the bytes programs send it:

```console runnable
$ mkdir -p ~/lab/text-processing/encodings-and-line-endings

$ cd ~/lab/text-processing/encodings-and-line-endings

$ locale charmap
UTF-8
```

Here is the word `café` in UTF-8 and in Latin-1. `od -t x1`, from this module's lesson Viewing and paging, shows the bytes, and `-A n` leaves out the offsets:

```console runnable
$ printf 'caf\xc3\xa9\n' > utf8.txt

$ cat utf8.txt
café

$ od -A n -t x1 utf8.txt
 63 61 66 c3 a9 0a

$ printf 'caf\xe9\n' > latin1.txt

$ od -A n -t x1 latin1.txt
 63 61 66 e9 0a
```

`c`, `a` and `f` are the same bytes, `63 61 66`, in both. `é` is the two bytes `c3 a9` in UTF-8 and the one byte `e9` in Latin-1. Bash's `printf` writes a code point given as `\u` in the locale's encoding:

```console runnable
$ printf '€\n'
€

$ printf '€' | od -A n -t x1
 e2 82 ac
```

## Which encoding: file

**`file`**, from [[files-and-directories]], reads a file's bytes and guesses:

```console runnable
$ printf 'cafe\n' > ascii.txt

$ file ascii.txt utf8.txt latin1.txt
ascii.txt:  ASCII text
utf8.txt:   Unicode text, UTF-8 text
latin1.txt: ISO-8859 text

$ file -i latin1.txt
latin1.txt: text/plain; charset=iso-8859-1
```

The guess comes from the bytes alone. Only bytes below 128 is ASCII. Bytes of 128 and more that form valid UTF-8 sequences are UTF-8, since other text almost never does by chance. Other bytes of 128 and more are ISO-8859, but `file` cannot tell which part: `e9` is `é` in Latin-1 and `щ` in ISO-8859-5. **`-i`** prints the answer as a MIME type, and its `iso-8859-1` is the most common case, not a finding. Only the person or program that wrote the file knows.

`iconv`, below, makes a strict test of UTF-8: converting a file from UTF-8 to UTF-8 fails at the first byte that is not valid UTF-8, and gives that byte's position, counted from 0:

```console runnable
$ iconv -f UTF-8 -t UTF-8 latin1.txt > /dev/null
iconv: illegal input sequence at position 3
```

## Converting with iconv

**`iconv`** converts text from one encoding, **`-f`** (from), to another, **`-t`** (to), and writes it to standard output:

```console runnable
$ iconv -f ISO-8859-1 -t UTF-8 latin1.txt
café

$ iconv -f ISO-8859-1 -t UTF-8 latin1.txt > converted.txt

$ file converted.txt
converted.txt: Unicode text, UTF-8 text
```

`iconv` trusts `-f`. Give it the wrong one and it converts anyway, and the text comes out as the wrong letters, which has its own name, *mojibake*:

```console runnable
$ iconv -f ISO-8859-1 -t UTF-8 utf8.txt
cafÃ©
```

Read as Latin-1, the two bytes of a UTF-8 `é`, `c3` and `a9`, are the two letters `Ã` and `©`. Seeing `Ã©`, `Ã¼` or `â‚¬` in text means UTF-8 was read as Latin-1, or its Windows cousin, somewhere along the way.

Going from UTF-8 to a smaller encoding fails at a character the target does not have. Latin-1 has no `€`:

```console runnable
$ printf 'price €5\n' > euro.txt

$ iconv -f UTF-8 -t ISO-8859-1 euro.txt > euro-latin1.txt
iconv: illegal input sequence at position 6

$ iconv -f UTF-8 -t ISO-8859-15 euro.txt | od -A n -t x1
 70 72 69 63 65 20 a4 35 0a
```

ISO-8859-15 has `€`, as the byte `a4`. `//TRANSLIT` after the target writes a look-alike for each character it lacks, and **`-c`** drops them:

```console runnable
$ iconv -f UTF-8 -t ASCII//TRANSLIT euro.txt
price EUR5

$ iconv -c -f UTF-8 -t ASCII euro.txt
price 5
```

Windows programs that export "Unicode" usually write **UTF-16**, which uses two bytes for most characters, so even ASCII letters come with a zero byte each. `iconv` reads it as well:

```console runnable
$ printf '\xff\xfeh\0i\0\n\0' > utf16.txt

$ file utf16.txt
utf16.txt: Unicode text, UTF-16, little-endian text

$ iconv -f UTF-16 -t UTF-8 utf16.txt
hi
```

`iconv -l` lists the encodings it knows, more than a thousand names and aliases. They are glibc modules in a `gconv` folder under `/usr/lib`, and **`iconvconfig`** builds the cache that finds them quickly; the package runs it when it is installed.

## Invisible characters: cat -A

Some characters print as nothing, or as a space. **`cat -A`** makes them visible: a tab as `^I`, other control characters as `^` and a letter, the end of each line as `$`, and every byte of 128 or more as `M-` followed by the character 128 below it:

```console runnable
$ printf 'a\tb \n' | cat -A
a^Ib $

$ cat -A utf8.txt
cafM-CM-)$

$ printf 'a\xc2\xa0b\n' | cat -A
aM-BM- b$
```

The first line shows a space at the end, before the `$`, that `cat` alone would hide. The second shows that `cat -A` makes UTF-8 letters unreadable, `é` as two `M-` bytes. The third is a *no-break space*, U+00A0, the bytes `c2 a0`: it looks like a space but is not one to the shell, and it arrives in commands copied from web pages. `-A` is `-v` (control characters and high bytes), `-E` (`$` at line ends) and `-T` (tabs as `^I`) together.

## Windows line endings

Linux ends each line with one character, the line feed, `\n` (10). Windows ends each with two, a carriage return, `\r` (13), and a line feed, called CRLF, from the typewriter's move back to the left margin and down a line. `cat -A` shows the carriage return as `^M`:

```console runnable
$ printf 'one\r\ntwo\r\n' > crlf.txt

$ file crlf.txt
crlf.txt: ASCII text, with CRLF line terminators

$ cat -A crlf.txt
one^M$
two^M$
```

To Linux tools the `\r` is part of the line. A script saved on Windows fails before it starts, because the first line asks for a program called `/bin/sh` and a carriage return:

```console runnable
$ printf '#!/bin/sh\r\necho hi\r\n' > run.sh

$ chmod +x run.sh

$ ./run.sh
bash: ./run.sh: /bin/sh^M: bad interpreter: No such file or directory
```

The same `\r` makes a value from such a file compare unequal to what it looks like:

```console runnable
$ [ "$(head -n 1 crlf.txt)" = one ] || echo different
different
```

**`tr -d '\r'`** from this module's lesson Translating and formatting deletes the carriage returns. Write the result to a new file, since `>` onto the file being read would empty it first:

```console runnable
$ tr -d '\r' < run.sh > run-fixed.sh

$ chmod +x run-fixed.sh

$ ./run-fixed.sh
hi
```

`sed -i 's/\r$//' file` changes the file in place and removes a carriage return only at the end of a line ([[patterns-and-structured-text]] covers `sed`). The `dos2unix` and `unix2dos` package does both directions, and is not installed here. `sed 's/$/\r/'` adds them back for a Windows user.

## The byte-order mark

The code point U+FEFF at the start of a file is a *byte-order mark* (BOM). In UTF-16 it says which byte of each pair comes first: `ff fe` above meant the low byte first, little-endian. UTF-8 has no byte order, but Windows programs such as spreadsheets still put its three bytes, `ef bb bf`, at the start of UTF-8 files they save:

```console runnable
$ printf '\xef\xbb\xbfname,city\n' > bom.csv

$ file bom.csv
bom.csv: Unicode text, UTF-8 (with BOM) text

$ cat -A bom.csv
M-oM-;M-?name,city$
```

A terminal shows nothing for the mark, but programs read it as part of the first line: a script's `#!` is no longer at the start, and the first column's name is not `name`. **`tail -c +4`** starts at the fourth byte, which removes the three-byte mark:

```console runnable
$ tail -c +4 bom.csv > nobom.csv

$ file nobom.csv
nobom.csv: ASCII text
```

## Bytes as text: base64

Some channels carry only text: email bodies, JSON values, URLs, configuration files. **`base64`** writes any bytes as text made of the 64 characters `A` to `Z`, `a` to `z`, `0` to `9`, `+` and `/`, every 3 bytes as 4 characters, and **`-d`** decodes it:

```console runnable
$ echo hello | base64
aGVsbG8K

$ echo aGVsbG8K | base64 -d
hello
```

The text is a third longer than the bytes, and `=` pads the end when the bytes do not divide by 3. `base64` breaks its output into lines of 76 characters, and **`-w 0`** keeps it on one. **`base32`** uses 32 characters, capitals and digits, for places that ignore case. **`basenc`** does both and more, including `--base16`, plain hexadecimal, and `--base64url`, which uses `-` and `_` in place of `+` and `/` so the text is safe in URLs and file names:

```console runnable
$ echo hello | base32
NBSWY3DPBI======

$ echo hello | basenc --base16
68656C6C6F0A

$ printf '\xfb\xff' | base64
+/8=

$ printf '\xfb\xff' | basenc --base64url
-_8=
```

Base64 hides nothing: anyone can decode it, with no key. A password in base64, in a Kubernetes secret or an HTTP `Authorization: Basic` header, is a password anyone who sees it can read.

## The commands

| Command | Does |
|---|---|
| `locale charmap` | the encoding the locale uses |
| `od -A n -t x1 file` | the file's bytes in hexadecimal |
| `printf '€'` | the character U+20AC in the locale's encoding |
| `file f`, `file -i f` | guess the encoding, in words or as a MIME type |
| `iconv -f FROM -t TO file > new` | convert between encodings |
| `iconv -f UTF-8 -t UTF-8 file > /dev/null` | test that a file is valid UTF-8 |
| `iconv -t ASCII//TRANSLIT`, `iconv -c` | look-alikes for missing characters; drop them |
| `iconv -l`, `iconvconfig` | list encodings; rebuild the converters' cache |
| `cat -A`, `cat -v`, `cat -E`, `cat -T` | show everything; control and high bytes; line ends; tabs |
| `tr -d '\r' < in > out` | Windows line endings to Linux ones |
| `tail -c +4 in > out` | drop a UTF-8 byte-order mark |
| `base64`, `base64 -d`, `base64 -w 0` | bytes to text and back; on one line |
| `base32`, `basenc --base16`, `basenc --base64url` | other alphabets |

```quiz
id: ec-ascii-is-utf8
question: "A file holds only ASCII characters. Which is true?"
options:
  - "It must be converted with iconv before UTF-8 programs can read it"
  - text: "It is also valid UTF-8 and valid ISO-8859-1, byte for byte"
    correct: true
  - "file will call it UTF-8 text"
  - "Each character takes two bytes"
explanation: "UTF-8 and the ISO-8859 encodings keep ASCII's 128 characters as the same single bytes, so ASCII text is all three at once. file calls it ASCII text, the narrowest name that fits."
```

```quiz
id: ec-mojibake
question: "A customer's name, José, shows on a web page as JosÃ©. What happened?"
options:
  - "The file was saved in ASCII"
  - text: "The UTF-8 bytes of é were read as Latin-1, as two characters"
    correct: true
  - "The terminal does not support colours"
  - "The name was encoded in base64"
explanation: "é is c3 a9 in UTF-8. Read as Latin-1, c3 is Ã and a9 is ©. The fix is to read the text as UTF-8, not to change the letters."
```

```quiz
id: ec-crlf
question: "cat -A shows each line of a script ending in  ^M$ . What does that mean?"
options:
  - "The lines end with a Ctrl-M key the user pressed"
  - text: "The lines end with a carriage return and a line feed, Windows line endings"
    correct: true
  - "The file is UTF-16"
  - "Each line has a trailing space"
explanation: "^M is the carriage return, \\r, and $ marks the line feed. Remove the carriage returns with tr -d '\\r' into a new file, or sed -i 's/\\r$//'."
```

```quiz
id: ec-base64
question: "A configuration file stores a database password as  c2VjcmV0 . How safe is the password?"
options:
  - "Safe: it is encrypted"
  - "Safe unless someone knows the key"
  - text: "Not at all: echo c2VjcmV0 | base64 -d prints it"
    correct: true
  - "Safe, because base64 cannot be reversed"
explanation: "base64 is an encoding, not encryption: it turns bytes into text and back with no key. Treat base64 values as plain text."
```

```mistakes
- **`iconv` with the wrong `-f`.** It converts anyway and the text becomes mojibake. Look at the bytes with `od` and ask where the file came from first.
- **`iconv … file > file`.** The shell empties the file before `iconv` reads it. Write to a new file and move it over.
- **Taking `file`'s ISO-8859 guess as the answer.** It cannot tell Latin-1 from the other parts of the family. `-i`'s `iso-8859-1` is only the likeliest.
- **A script saved with Windows line endings.** It fails with `bad interpreter` and `^M`. Remove the carriage returns with `tr -d '\r'` or `sed -i 's/\r$//'`.
- **A byte-order mark in a script or a CSV file.** It breaks the `#!` line and the first column's name. Remove the first three bytes.
- **Commands copied from a web page.** They can carry no-break spaces and curly quotes that look right and are not. `cat -A` shows them.
- **Base64 as a way to hide a secret.** Anyone can decode it.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/text-processing/encodings-and-line-endings`.

```task
id: ec-to-utf8
title: An old file in UTF-8
goal: |
  `~/lab/text-processing/encodings-and-line-endings/legacy.txt` was written in ISO-8859-1 by an old program, and shows wrong letters in the terminal. Write `legacy-utf8.txt` in that folder with the same text in UTF-8. Leave `legacy.txt` as it is.
setup: |
  mkdir -p /home/learner/lab/text-processing/encodings-and-line-endings
  cd /home/learner/lab/text-processing/encodings-and-line-endings && rm -f legacy-utf8.txt && printf 'Gr\374\337e aus M\341laga\nA\361o nuevo\n' > legacy.txt
hints:
  - '`file legacy.txt` and `od -c legacy.txt` show what you have.'
  - '`iconv -f ISO-8859-1 -t UTF-8` converts it; send the output to the new file.'
checks:
  - name: legacy-utf8.txt is valid UTF-8 and reads correctly, and legacy.txt is unchanged
    run: cd /home/learner/lab/text-processing/encodings-and-line-endings && iconv -f UTF-8 -t UTF-8 legacy-utf8.txt && od -A n -t x1 -N 4 legacy.txt
    expect: |
      Grüße aus Málaga
      Año nuevo
       47 72 fc df
solution: |
  cd ~/lab/text-processing/encodings-and-line-endings
  iconv -f ISO-8859-1 -t UTF-8 legacy.txt > legacy-utf8.txt
  cat legacy-utf8.txt
```

```task
id: ec-script-crlf
title: A script from Windows
goal: |
  `~/lab/text-processing/encodings-and-line-endings/deploy.sh` was saved on Windows, and `./deploy.sh` fails with `bad interpreter`. Fix `deploy.sh` itself, so that it has no carriage returns left and `./deploy.sh` prints `deployed`.
setup: |
  mkdir -p /home/learner/lab/text-processing/encodings-and-line-endings
  cd /home/learner/lab/text-processing/encodings-and-line-endings && rm -f deploy.tmp && printf '#!/bin/sh\r\necho deployed\r\n' > deploy.sh && chmod 755 deploy.sh
hints:
  - '`cat -A deploy.sh` shows a `^M` at the end of each line.'
  - '`tr -d ''\r''` removes them, but `> deploy.sh` would empty the file before `tr` reads it: write a new file and `mv` it over the old one.'
  - '`mv` keeps the new file''s permissions, so `chmod +x` it again.'
checks:
  - name: ./deploy.sh prints deployed
    run: cd /home/learner/lab/text-processing/encodings-and-line-endings && ./deploy.sh
    expect: deployed
  - name: deploy.sh has no carriage returns
    run: grep -c "$(printf '\r')" /home/learner/lab/text-processing/encodings-and-line-endings/deploy.sh
    expect: "0"
solution: |
  cd ~/lab/text-processing/encodings-and-line-endings
  tr -d '\r' < deploy.sh > deploy.tmp
  mv deploy.tmp deploy.sh
  chmod +x deploy.sh
  ./deploy.sh
```

```task
id: ec-clean-csv
title: Clean a spreadsheet export
goal: |
  `~/lab/text-processing/encodings-and-line-endings/export.csv` came from a spreadsheet: it starts with a UTF-8 byte-order mark and its lines end the Windows way. Write `clean.csv` in that folder with the same text, without the byte-order mark and with Linux line endings.
setup: |
  mkdir -p /home/learner/lab/text-processing/encodings-and-line-endings
  cd /home/learner/lab/text-processing/encodings-and-line-endings && rm -f clean.csv && printf '\357\273\277name,city\r\nana,Lisbon\r\nben,Porto\r\n' > export.csv
hints:
  - '`cat -A export.csv` shows the mark as `M-oM-;M-?` and the carriage returns as `^M`.'
  - '`tail -c +4` starts after the three bytes of the mark.'
  - '`tr -d ''\r''` removes the carriage returns.'
checks:
  - name: clean.csv has the text, no mark and no carriage returns
    run: cat -A /home/learner/lab/text-processing/encodings-and-line-endings/clean.csv
    expect: |
      name,city$
      ana,Lisbon$
      ben,Porto$
solution: |
  cd ~/lab/text-processing/encodings-and-line-endings
  tail -c +4 export.csv | tr -d '\r' > clean.csv
  cat -A clean.csv
```
