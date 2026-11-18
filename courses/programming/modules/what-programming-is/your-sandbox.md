---
id: your-sandbox
title: Your sandbox, its terminal and its editor
summary: Programmers work in two windows, a terminal for commands and an editor for code. Meet both in your sandbox, find your way around its folders with ten commands, and open, change and save a file in the editor.
minutes: 35
objectives:
  - Say what the sandbox, the terminal, the shell and the editor are, and what each is for
  - Move around folders and read paths with `pwd`, `ls` and `cd`
  - Make, look at, copy, move, rename and delete files and folders with `mkdir`, `touch`, `echo`, `cat`, `cp`, `mv` and `rm`
  - Open a folder in the editor, change a file and save it
sources:
  - title: The Linux command line for beginners
    url: https://ubuntu.com/tutorials/command-line-for-beginners
  - title: GNU Coreutils manual
    url: https://www.gnu.org/software/coreutils/manual/coreutils.html
  - title: VS Code docs, User Interface
    url: https://code.visualstudio.com/docs/getstarted/userinterface
  - title: VS Code docs, Basic Editing
    url: https://code.visualstudio.com/docs/editing/codebasics
resources:
  - title: The Missing Semester, The Shell
    url: https://missing.csail.mit.edu/2020/course-shell/
    kind: video
    note: MIT's first lecture on the shell, for when you want more than these ten commands.
  - title: VS Code docs, Terminal Basics
    url: https://code.visualstudio.com/docs/terminal/getting-started
    kind: docs
    note: The terminal inside the editor, which runs in the same sandbox as the Terminal tab.
---

## Two windows

A programmer's day happens mostly in two windows. In one, the **terminal**, they type commands: make a folder, run a program, see what is in a file. In the other, the **editor**, they write and change the code. Your sandbox has both, and this lesson shows you around them. By the end you can find any file, make and tidy folders, and change a file and save it.

## Your sandbox

The **sandbox** is a small computer of your own that the course starts for you. It is separate from the computer you are using to read this: nothing you do in it can harm your own files, and if you break something, you can start it fresh. It runs **Linux**, an **operating system**, which is the program that runs a computer and lets other programs use it, the way Windows or macOS does on yours.

The sandbox panel has two tabs at the top:

- **Terminal**, where you type commands.
- **Editor**, which opens VS Code, the editor, in the panel.

Beside them, **Reset** (the round arrow) empties your `lab` folder, where all your work goes, and **Recreate from scratch** (the bin) throws the whole sandbox away and starts a new one. Both delete your work, so use them only when you want a clean start.

## The terminal

Click the **Terminal** tab. It opens with a line naming the sandbox's system, `Ubuntu 26.04 LTS` (Ubuntu is one kind of Linux), and under it the **prompt**, where the terminal waits for you to type:

```text
➜ learner@node1:~$
```

It tells you who and where you are. `learner` is your user name in the sandbox, and `node1` is the sandbox computer's name. After the colon comes the folder you are in: `~` is short for your home folder, more on that below. The `$` at the end means "ready, type a command".

A **command** is an instruction for the computer, typed as one line. The program inside the terminal that reads your commands and runs them is called the **shell**; the sandbox's shell is named zsh. Type `pwd` and press Enter:

```console runnable
$ pwd
/home/learner
```

The shell ran the command `pwd`, and the command printed its answer under it. Then the prompt came back, ready for the next one. In the boxes that show a command and what it printed, the command comes after a `$ `: you type what comes after it, not the `$` itself. The lines under it, without a `$`, are what it printed. Each command in these boxes also has a **Run** button, which types it into your terminal for you, but typing them yourself is how your fingers learn them.

## Folders, files and paths

A **file** is a named piece of stored information: a letter, a photo, a program. A **folder**, also called a **directory**, is a named container that holds files and other folders. Folders inside folders make a tree, which is how every file on a computer has a place:

```text
/                                 the top of the tree, called the root
└── home
    └── learner                   your home folder, ~
        └── lab                   where your work goes
            └── what-programming-is     this module's work
                └── practice
```

The folder at the very top, which holds everything else, is the **root**, written `/`. A **path** names a place in the tree: the folders on the way to it, joined by `/`. `/home/learner/lab` means "start at the root, go into `home`, then `learner`, then `lab`". A path that starts with `/` is an **absolute path**: it starts at the root, so it means the same thing wherever you are. A path that does not start with `/`, such as `lab`, is a **relative path**: it starts from the folder you are in.

The folder you are in is your **working directory**, and that is what `pwd` printed: it stands for "print working directory". Your **home folder** is the folder that belongs to you, `/home/learner`, and the terminal starts in it; `~` is a short way to write it. And `..`, two dots, means the folder one level up from where you are.

## Ten commands

These ten commands are enough to find your way around, and the rest of the course uses little else. [The Linux course](#/learn/linux-and-networking) in this catalog teaches the terminal in depth, for when you want more:

| Command | Short for | What it does |
| --- | --- | --- |
| `pwd` | print working directory | Prints the folder you are in |
| `ls` | list | Lists what is in a folder |
| `cd` | change directory | Moves you into another folder |
| `mkdir` | make directory | Makes a new folder |
| `touch` | | Makes a new, empty file |
| `echo` | | Prints the words you give it |
| `cat` | concatenate | Prints what is in a file |
| `cp` | copy | Copies a file |
| `mv` | move | Moves a file to another folder, or gives it a new name |
| `rm` | remove | Deletes a file, or a folder with `-r` |

### Moving around: `pwd`, `ls` and `cd`

```console runnable
$ ls
lab
$ cd lab
$ pwd
/home/learner/lab
```

`ls` lists what is in your working directory: one folder, `lab`. `cd lab` moves you into it, and prints nothing, as most commands do when they work. `pwd` confirms where you are. The word after `cd` is an **argument**: extra information that tells a command what to work on. `cd` needs to know where to go, and `lab` tells it.

Now make a folder for this module, and one inside it to practise in:

```console runnable
$ mkdir what-programming-is
$ cd what-programming-is
$ mkdir practice
$ cd practice
$ pwd
/home/learner/lab/what-programming-is/practice
```

If `mkdir what-programming-is` says `File exists`, the folder is already there, perhaps from a task's **Prepare** button, and that is fine: go on with the `cd`.

### Making and reading files: `touch`, `echo` and `cat`

```console runnable
$ touch notes.txt
$ ls
notes.txt
$ echo "Buy milk"
Buy milk
$ echo "Buy milk" > notes.txt
$ cat notes.txt
Buy milk
$ echo "Return the library books" >> notes.txt
$ cat notes.txt
Buy milk
Return the library books
```

- `touch notes.txt` makes an empty file named `notes.txt`, and `ls` shows it.
- `echo` prints its argument back. The double quotes keep `Buy milk` together as one piece of text.
- `>` sends what a command prints into a file instead of to the screen, replacing whatever the file held. So `echo "Buy milk" > notes.txt` printed nothing: the line went into the file.
- `cat notes.txt` prints what is in the file.
- `>>`, two of them, adds to the end of the file instead of replacing it, so the file now has two lines.

### Copying, moving and deleting: `cp`, `mv` and `rm`

```console runnable
$ cp notes.txt monday.txt
$ ls
monday.txt  notes.txt
$ cat monday.txt
Buy milk
Return the library books
$ mv monday.txt tuesday.txt
$ ls
notes.txt  tuesday.txt
$ mkdir old
$ mv tuesday.txt old
$ ls
notes.txt  old
$ ls old
tuesday.txt
```

- `cp notes.txt monday.txt` copies the first file to a new one with the second name. Both arguments matter, and their order too: from, then to.
- `mv monday.txt tuesday.txt` gives the file a new name. There is no separate command for renaming: renaming is moving a file to a new name in the same folder.
- `mv tuesday.txt old` moves the file into the folder `old`, because `old` is a folder. `ls old` lists that folder, without going into it.

Now delete them:

```console runnable
$ rm old/tuesday.txt
$ ls old
$ rm old
rm: cannot remove 'old': Is a directory
$ rm -r old
$ ls
notes.txt
```

`rm old/tuesday.txt` deletes the file, using a relative path that goes into `old`. `ls old` then prints nothing: the folder is empty. Plain `rm` refuses to delete a folder, and says why. `-r` is an **option**: an argument that starts with a dash and changes how a command works. `rm -r` deletes a folder and everything in it.

```warning rm has no undo
A file deleted with `rm` is gone. There is no bin to take it back from. Read an `rm` command twice before you press Enter, especially an `rm -r`.
```

### Going back up

```console runnable
$ cd ..
$ pwd
/home/learner/lab/what-programming-is
$ cd
$ pwd
/home/learner
$ cd ~/lab/what-programming-is/practice
$ pwd
/home/learner/lab/what-programming-is/practice
```

`cd ..` goes up one folder. `cd` with no argument goes home, from anywhere. And a path that starts with `~` or `/` works from anywhere too, so `cd ~/lab/what-programming-is/practice` jumps straight back.

### Three keys and a button

- **Tab** finishes a name for you. Type `cd ~/lab/wh` and press Tab, and the shell fills in `what-programming-is/`. If nothing happens, more than one name fits, or none does: type another letter and press Tab again. It also saves you from typing mistakes.
- **Up arrow** brings back the command you ran before, and pressing it again goes further back. Change it, or press Enter to run it again.
- **Ctrl+C** stops the command that is running, when one takes too long or seems stuck, and gives you the prompt back.
- **Clear the screen**, the eraser button in the panel, clears the terminal when it gets full. It deletes nothing but the text on the screen.

## The editor

An **editor**, or code editor, is a program for writing and changing text files, with extra help for code. The sandbox's is **VS Code**, one of the most used editors in the world. It is also an **IDE**, short for integrated development environment: an editor with the other tools for programming built in, such as a terminal, messages about mistakes shown beside your code, and a **debugger**, a tool for watching a program run one step at a time, which [[errors-and-debugging]] uses.

Click the **Editor** tab. VS Code opens on your `lab` folder. Its window has three parts you need now:

```text
┌──────────────────┬───────────────────────────────────┐
│ EXPLORER         │ notes.txt ×                       │
│ LAB              │                                   │
│ > what-program…  │  1  Buy milk                      │
│                  │  2  Return the library books      │
│                  │                                   │
│                  ├───────────────────────────────────┤
│                  │ TERMINAL                          │
│                  │ ➜ learner@node1:~/lab$            │
└──────────────────┴───────────────────────────────────┘
```

- The **Explorer**, on the left, lists the folder that is open, `LAB` here. Click a folder to open it, and a file to open that file. Pointing at `LAB`, the open folder's name at the top, shows small buttons to make a **New File** or a **New Folder** in it.
- Each file you open gets a **tab** at the top, and its text below, with line numbers on the left. Click in the text and type to change it.
- The **terminal panel** at the bottom is a terminal like the Terminal tab, in the same sandbox, so a file you save in the editor is there for commands at once. ``Ctrl+` `` (Ctrl and the backtick key, left of 1) opens and closes it.

Open `what-programming-is`, then `practice`, then click `notes.txt`. Add a third line, `Book a dentist appointment`. A dot appears on the tab in place of the ×: the change is not saved yet, so the file in the sandbox does not have it. Press `Ctrl+S` (`Cmd+S` on a Mac) to save, and the dot goes. VS Code also saves a changed file for you when you click away from it to another part of VS Code, such as the Explorer or its terminal panel, but `Ctrl+S` is the sure way. Then, in the terminal:

```console runnable
$ cat ~/lab/what-programming-is/practice/notes.txt
Buy milk
Return the library books
Book a dentist appointment
```

```tip Keys the browser takes
VS Code runs inside your browser, and a few keys belong to the browser first. `Ctrl+W` (`Cmd+W`), which closes a file in the desktop VS Code, closes the browser's tab instead. Close a file with the × on its tab.
```

Each task in this course works in a folder, and its **Open in the editor** button opens VS Code on that folder, so the Explorer shows only that task's files. Its **Prepare the sandbox for this task** button makes the files the task starts from, and **Check my work** runs the checks that say whether you are done.

## Check yourself

```quiz
id: absolute-path
question: Which of these is an absolute path?
options:
  - text: "`/home/learner/lab`"
    correct: true
  - text: "`lab/what-programming-is`"
    why: It does not start with `/`, so it is relative. It starts from the folder you are in, and means something different in each folder.
  - text: "`..`"
    why: "`..` is relative: it means the folder one level up from wherever you are."
explain: An absolute path starts at the root, `/`, so it names the same place whatever your working directory is.
```

```quiz
id: where-am-i
question: "You are in `/home/learner/lab/what-programming-is`, and you type `cd ..`. What does `pwd` print next?"
options:
  - text: "`/home/learner/lab`"
    correct: true
  - text: "`/home/learner`"
    why: That is two levels up. `..` goes up one folder.
  - text: "`/`"
    why: "`/` is the root, the very top. `cd /` would go there."
explain: "`..` is the folder one level above the working directory."
```

```quiz
id: redirect-replaces
question: "`notes.txt` holds two lines. You type `echo \"Call the plumber\" > notes.txt`. What does the file hold now?"
options:
  - text: Only `Call the plumber`
    correct: true
  - text: The two lines, then `Call the plumber`
    why: That is what `>>` does. A single `>` replaces what the file held.
  - text: It is unchanged, and the line is printed on the screen
    why: "`>` sends the line into the file instead of to the screen."
explain: "`>` replaces the file's contents, and `>>` adds to the end. When in doubt, use `>>`, or `cat` the file first."
```

```quiz
id: unsaved-dot
question: You changed a file in the editor, and its tab shows a dot where the × was. Before you save it, `cat` reads the file in the terminal. What does it print?
options:
  - text: The file as it was before your change, because the change is not saved yet
    correct: true
  - text: The file with your change, because the editor and the terminal are in the same sandbox
    why: They are, but the terminal reads the file as it is stored. The dot says the change is only in the editor so far.
  - text: An error, because the file is open in the editor
    why: A file can be open in the editor and read by commands at the same time.
explain: "`Ctrl+S` (`Cmd+S` on a Mac) saves it. A task's checks read the saved file too, so save before you press Check my work."
```

```command
id: list-old
question: You are in `~/lab/what-programming-is/practice`. Type the command that lists what is inside its folder `old`, without going into it.
accept: [ls old, ls old/, ls ./old]
pattern: '^ls (\./)?old/?$'
placeholder: ls …
```

```command
id: copy-list
question: Type the command that copies the file `list.txt` to a new file named `list-backup.txt` in the same folder.
accept: [cp list.txt list-backup.txt]
placeholder: cp …
```

```command
id: remove-folder
question: Type the command that deletes the folder `drafts` and everything in it.
accept: [rm -r drafts, rm -r drafts/, rm -rf drafts]
pattern: '^rm -(r|R|rf|fr) drafts/?$'
placeholder: rm …
```

## Practice

The **Prepare the sandbox for this task** button makes the folders these tasks start from in `~/lab/what-programming-is`, if they are not there yet: `desk` and `letter`. It never changes a folder that is already there, so pressing it again keeps your work.

```task
id: shopping-list
title: A shopping list
goal: |
  In `~/lab/what-programming-is`, make a folder named `shopping`, and in it a file named `list.txt` with three lines: `milk`, then `bread`, then `apples`. Use the terminal, the editor, or both.
hints:
  - "`mkdir shopping` makes the folder, and `cd shopping` goes into it."
  - "`echo milk > list.txt` makes the file with its first line; `>>` adds the next ones."
  - "`cat list.txt` shows what is in the file, so you can see it before you check."
folder: /home/learner/lab/what-programming-is/shopping
setup: |
  @include shared/sandbox.sh
checks:
  - name: The folder ~/lab/what-programming-is/shopping is there
    run: test -d /home/learner/lab/what-programming-is/shopping && echo there || echo missing
    expect: there
  - name: list.txt holds milk, bread and apples, one on each line
    run: cat /home/learner/lab/what-programming-is/shopping/list.txt 2>&1
    expect: |-
      milk
      bread
      apples
solution: |
  cd /home/learner/lab/what-programming-is
  mkdir shopping
  cd shopping
  echo milk > list.txt
  echo bread >> list.txt
  echo apples >> list.txt
  cat list.txt
```

```task
id: tidy-the-desk
title: Tidy the desk
goal: |
  `~/lab/what-programming-is/desk` holds four files: two recipes, `pancakes.txt` and `soup.txt`, a to-do list, `notes.txt`, and an old list, `notes-old.txt`. Tidy it:

  1. Make a folder named `recipes` in `desk`, and move both recipes into it.
  2. Rename `notes.txt` to `todo.txt`.
  3. Copy `todo.txt` to a new file named `todo-backup.txt`, also in `desk`.
  4. Delete `notes-old.txt`.

  When you are done, `desk` holds `recipes`, `todo-backup.txt` and `todo.txt`, and nothing else.
hints:
  - "Start with `cd ~/lab/what-programming-is/desk`, then `ls` to see what is there."
  - "`mv pancakes.txt recipes` moves a file into a folder; renaming is `mv` too, from the old name to the new one."
  - "`cp` copies from the first name to the second, and `rm` deletes a file. Run `ls` after each step."
folder: /home/learner/lab/what-programming-is/desk
setup: |
  @include shared/sandbox.sh
checks:
  - name: desk holds recipes, todo-backup.txt and todo.txt, and nothing else
    run: LC_ALL=C ls -1 /home/learner/lab/what-programming-is/desk 2>&1
    expect: |-
      recipes
      todo-backup.txt
      todo.txt
  - name: recipes holds the two recipes, unchanged
    run: |
      cd /home/learner/lab/what-programming-is/desk/recipes 2>/dev/null || { echo "There is no folder desk/recipes"; exit 0; }
      LC_ALL=C ls -1
      head -q -n 1 pancakes.txt soup.txt 2>&1
    expect: |-
      pancakes.txt
      soup.txt
      Pancakes for four
      Tomato soup for two
  - name: todo.txt and todo-backup.txt both hold the to-do list
    run: cat /home/learner/lab/what-programming-is/desk/todo.txt /home/learner/lab/what-programming-is/desk/todo-backup.txt 2>&1
    expect: |-
      Water the plants
      Return the library books
      Water the plants
      Return the library books
solution: |
  cd /home/learner/lab/what-programming-is/desk
  mkdir recipes
  mv pancakes.txt recipes
  mv soup.txt recipes
  mv notes.txt todo.txt
  cp todo.txt todo-backup.txt
  rm notes-old.txt
  ls
```

```task
id: finish-the-letter
title: Finish the letter in the editor
goal: |
  `~/lab/what-programming-is/letter/letter.txt` is a letter to the library with a gap in it. Press **Open in the editor**, open `letter.txt` in the Explorer, and replace `NAME OF THE BOOK` with `Treasure Island`, so that the line reads `Please keep the book Treasure Island for me.` Leave the rest of the letter as it is. Save it, and look at it in the terminal with `cat`.
hints:
  - "Double-click `NAME` to select the word, or drag over all four words, then type over them."
  - "A dot on the tab means the change is not saved yet: press `Ctrl+S` (`Cmd+S` on a Mac)."
folder: /home/learner/lab/what-programming-is/letter
setup: |
  @include shared/sandbox.sh
checks:
  - name: letter.txt asks for Treasure Island, and the rest is unchanged
    run: cat /home/learner/lab/what-programming-is/letter/letter.txt 2>&1
    expect: |-
      Dear librarian,

      Please keep the book Treasure Island for me.
      I will collect it on Saturday.

      Thank you!
solution: |
  cd /home/learner/lab/what-programming-is/letter
  cat > letter.txt <<'EOF'
  Dear librarian,

  Please keep the book Treasure Island for me.
  I will collect it on Saturday.

  Thank you!
  EOF
  cat letter.txt
```

````mistakes
- **A typing slip in a name.** Names must be exact, letter for letter. A wrong letter, and the shell cannot find the folder:

  ```console
  $ cd practise
  cd: no such file or directory: practise
  ```

  Tab completion prevents most of these: type the start of the name and let Tab finish it.
- **The wrong capital letter.** On Linux, `Notes.txt` and `notes.txt` are two different names:

  ```console
  $ ls Notes.txt
  ls: cannot access 'Notes.txt': No such file or directory
  ```

- **A misspelled command.** The shell says so, with the name it could not find:

  ```console
  $ pwdd
  zsh: command not found: pwdd
  ```

- **A space in a name.** The shell splits arguments at spaces, so this makes two folders, `shopping` and `list`, not one:

  ```console
  $ mkdir shopping list
  $ ls
  list  notes.txt  shopping
  ```

  Use a dash or an underscore in names instead: `shopping-list` or `shopping_list`. `rm -r shopping list` removes both.
- **`cd` into a file.** Only folders can be moved into:

  ```console
  $ cd notes.txt
  cd: not a directory: notes.txt
  ```

- **`rm` on a folder.** Plain `rm` deletes files only, and says so: `rm: cannot remove 'old': Is a directory`. Add `-r` once you are sure you want the folder and everything in it gone.
- **A terminal that seems stuck.** `cat` with no file name waits for you to type something, and so do some other commands. Press **Ctrl+C** to stop it and get the prompt back.
````

## Words from this lesson

- **sandbox**: a small computer of your own that the course runs for you, apart from your own computer.
- **Linux**: the operating system the sandbox runs.
- **operating system**: the program that runs a computer and lets other programs use it.
- **terminal**: a window where you type commands and read what they print.
- **prompt**: the text at the start of the terminal's line, where it waits for a command.
- **command**: an instruction for the computer, typed as one line.
- **shell**: the program in the terminal that reads your commands and runs them; the sandbox's is zsh.
- **file**: a named piece of stored information.
- **folder**, or **directory**: a named container for files and other folders.
- **root**: the folder at the top of the tree, `/`, which holds every other folder.
- **path**: the folders on the way to a file or folder, joined by `/`.
- **absolute path**: a path that starts at the root, `/`, and means the same from anywhere.
- **relative path**: a path that starts from the folder you are in.
- **working directory**: the folder you are in; `pwd` prints it.
- **home folder**: the folder that belongs to you, `/home/learner`, written `~` for short.
- **argument**: extra information after a command's name, telling it what to work on.
- **option**: an argument starting with a dash that changes how a command works, such as `-r`.
- **editor**: a program for writing and changing text files.
- **VS Code**: the editor in the sandbox.
- **IDE**: an editor with the other tools for programming built in.
- **debugger**: a tool for watching a program run one step at a time.
