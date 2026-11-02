---
id: custom-settings-and-validators
title: "Settings and validators"
summary: "Define a module's own settings with contexts, units and a check hook, and read the interface an OAuth validator module has to implement."
minutes: 50
objectives:
  - "Define bool, integer, string and enum settings from a module and give each one the right context."
  - "Refuse a bad value from a check hook with a detail, a hint and a code of your own."
  - "Say what a placeholder is, what a reserved prefix changes, and which settings a module may only define at postmaster start."
  - "Name the three callbacks an OAuth validator module may define and say what the server does with its answer."
---

Every setting the server has is a C variable with a row in a table of descriptions, and `pg_settings` is a view over that table. A module can add to it. Six lines in an entry point are enough to give a module settings that behave like the server's own: they show up in the view, they can be set in the configuration file or in a session, they carry a unit and a default and a description, and the value lands in a C variable the module reads with no lookup at all.

That is the first half of this lesson, and most of it is about the parts that are not the definition: which settings a user may change, when a value is checked, what happens to a setting whose module has not been loaded yet, and what a module may do about a value it does not like. The second half is one particular interface built on the same idea. PostgreSQL 18 can authenticate a connection with an OAuth 2.0 bearer token, and the part that decides whether a token is good is not in the server. It is a module you write, named in a setting, with three callbacks. The module on [[configuration]] read the settings the server ships with; the module on [[client-authentication]] set up the methods in the hba file. This lesson is the other side of both.

The lab is one module of ours, a validator we read but cannot build, and a PostgreSQL cluster of our own, because a module with a setting that may only be defined at startup has to be preloaded and because the readings come out of the server log. Beside it are the course MySQL server and a SQLite file for the last two sections.

```console runnable
$ cd /home/learner/lab/gc
```

## A setting nobody has defined

Before any of our code exists, the server will already accept a setting under our name.

```console runnable
$ psql -w -X -d learner -c "set obg.enabled = on" -c "show obg.enabled"
SET
 obg.enabled 
-------------
 on
(1 row)
```

That is not an error being swallowed. A name with a dot in it is treated as a setting belonging to some module, and since the server cannot know which modules a session will load, it keeps the value for later under the name it was given. A value like that is a placeholder: a name, a string, and nothing else.

```console runnable
$ psql -w -X -d learner -c "set obg.enabled = on" -c "select count(*) as rows_in_the_view from pg_settings where name like 'obg.%'"
SET
 rows_in_the_view 
------------------
                0
(1 row)
```

Nothing in `pg_settings`. The view is built from the table of descriptions, and a placeholder has no description, no type, no default, no context and no C variable, so there is nothing for the view to show. `SHOW` finds it because `SHOW` falls back to the placeholder list.

A name without a dot gets the treatment you would expect.

```console runnable
$ psql -w -X -d learner -c "set obgenabled = on"
ERROR:  unrecognized configuration parameter "obgenabled"
```

So the dot is the whole rule: with one, the server assumes a module; without one, the name has to be a setting it knows.

```console runnable
$ psql -w -X -d learner -tAc "select current_setting('obg.enabled', true) is null as unknown_in_a_new_session"
t
```

And the placeholder is per session. The value set in one session is gone in the next, because nothing wrote it anywhere. That matters later: a placeholder in `postgresql.conf` is read at startup and applied to the real setting the moment the module defines it, and a bad value there is found at load time rather than at startup.

## Where the settings come from

One header has everything a module needs.

```console runnable
$ H=$(pg_config --includedir-server)
```

```console runnable
$ grep -c "" $H/utils/guc.h
489
```

```console runnable
$ grep -n "^extern void DefineCustom" $H/utils/guc.h
332:extern void DefineCustomBoolVariable(const char *name,
343:extern void DefineCustomIntVariable(const char *name,
356:extern void DefineCustomRealVariable(const char *name,
369:extern void DefineCustomStringVariable(const char *name,
380:extern void DefineCustomEnumVariable(const char *name,
```

Five functions, one per type of value, and the shape of all five is the same: a name, a short description, a long description, the address of the C variable, a default, a context, a set of flags, and three hook pointers. The integer and real ones take a minimum and a maximum as well; the enum one takes a table of names and values. There is no function for a date or a list: a list is a string with a flag set, and anything more complicated is a string the module parses itself.

The context is the one argument that cannot be changed later, and it is the one worth getting right.

```console runnable
$ sed -n '69,82p' $H/utils/guc.h
 * USERSET options can be set by anyone any time.
 */
typedef enum
{
	PGC_INTERNAL,
	PGC_POSTMASTER,
	PGC_SIGHUP,
	PGC_SU_BACKEND,
	PGC_BACKEND,
	PGC_SUSET,
	PGC_USERSET,
} GucContext;

/*
```

Seven of them, in order from the least changeable to the most. `PGC_INTERNAL` is for values the server computes and nobody sets. `PGC_POSTMASTER` is read once at startup and cannot be changed without a restart. `PGC_SIGHUP` can be changed in the file and reloaded. The two backend ones are fixed for the life of a connection and set at connection time. `PGC_SUSET` needs privilege to change. `PGC_USERSET` is anybody's to change at any time. Our module uses four of the seven.

The three hooks are the other half of a definition.

```console runnable
$ sed -n '183,195p' $H/utils/guc.h
typedef bool (*GucBoolCheckHook) (bool *newval, void **extra, GucSource source);
typedef bool (*GucIntCheckHook) (int *newval, void **extra, GucSource source);
typedef bool (*GucRealCheckHook) (double *newval, void **extra, GucSource source);
typedef bool (*GucStringCheckHook) (char **newval, void **extra, GucSource source);
typedef bool (*GucEnumCheckHook) (int *newval, void **extra, GucSource source);

typedef void (*GucBoolAssignHook) (bool newval, void *extra);
typedef void (*GucIntAssignHook) (int newval, void *extra);
typedef void (*GucRealAssignHook) (double newval, void *extra);
typedef void (*GucStringAssignHook) (const char *newval, void *extra);
typedef void (*GucEnumAssignHook) (int newval, void *extra);

typedef const char *(*GucShowHook) (void);
```

The check hook runs before a value is stored and may refuse it. Its signature is the interesting one: the new value arrives by pointer, so the hook can change it as well as refuse it, and the extra pointer lets it hand a parsed form of the value to the assign hook so that the parsing is not done twice. The assign hook runs after the value is known to be good and returns nothing, because at that point it is too late to fail. The show hook replaces the string a user sees, which is how a setting can be stored as a number and displayed as something else.

The flags are a bitmask, and these are the ones a module is likely to want.

```console runnable
$ grep -n "GUC_LIST_INPUT\|GUC_NOT_IN_SAMPLE\|GUC_DISALLOW_IN_FILE\|GUC_SUPERUSER_ONLY\|GUC_EXPLAIN\|GUC_UNIT_KB\|GUC_UNIT_MS\|GUC_UNIT_S " $H/utils/guc.h
214:#define GUC_LIST_INPUT		   0x000001 /* input can be list format */
219:#define GUC_EXPLAIN			   0x000020 /* include in EXPLAIN */
221:#define GUC_NOT_IN_SAMPLE	   0x000080 /* not in postgresql.conf.sample */
222:#define GUC_DISALLOW_IN_FILE   0x000100 /* can't set in postgresql.conf */
224:#define GUC_SUPERUSER_ONLY	   0x000400 /* show only to superusers */
232:#define GUC_UNIT_KB			 0x01000000 /* value is in kilobytes */
239:#define GUC_UNIT_MS			 0x10000000 /* value is in milliseconds */
```

A unit flag means the value is a quantity rather than a number: the server accepts `2s` or `4MB` on the way in and shows the value with a unit on the way out. The list flag means a comma separated string. The sample flag keeps a setting out of the generated `postgresql.conf.sample`. The file flag refuses a setting written in the configuration file, for a value that only makes sense per session. The superuser flag hides the value from anybody who may not read it. The explain flag puts the setting into `EXPLAIN` output when the plan depended on it.

Two more things in the header, both about names.

```console runnable
$ grep -n "MarkGUCPrefixReserved\|EmitWarningsOnPlaceholders" $H/utils/guc.h
392:extern void MarkGUCPrefixReserved(const char *className);
394:/* old name for MarkGUCPrefixReserved, for backwards compatibility: */
395:#define EmitWarningsOnPlaceholders(className) MarkGUCPrefixReserved(className)
```

A module that defines settings under a prefix can claim the prefix. After that, an unknown name under it is an error rather than a placeholder, which turns a typo into a complaint instead of a value nothing will ever read. The second line is the old name of the same function, kept so that modules written before the rename still compile.

```console runnable
$ grep -n "define GUC_check_err" $H/utils/guc.h
477:#define GUC_check_errmsg \
481:#define GUC_check_errdetail \
485:#define GUC_check_errhint \
```

And these are how a check hook explains itself. They set the message, the detail and the hint of the error the server is about to raise, and there is a fourth for the SQLSTATE. A check hook that just returns false gets the server's own message, which says the value is invalid and nothing else.

## The module

The whole of the first half of this lesson is one source file.

```console runnable
$ grep -c "" obg.c
168
```

```console runnable
$ grep -n "^static bool obg\|^static int\|^static char" obg.c
18:static bool obg_enabled = false;
19:static int	obg_delay_ms = 250;
20:static int	obg_pool_kb = 1024;
21:static char *obg_label = NULL;
22:static int	obg_mode = 1;
23:static char *obg_file = NULL;
26:static int	obg_assigns = 0;
```

Six C variables, one per setting, and a seventh that is not a setting at all: a counter of how many times the assign hook has run in this process. The settings are a bool, three integers, two strings and an enum, and the enum's C variable is an int, because an enum setting stores the value from a table.

```console runnable
$ sed -n '28,33p' obg.c
static const struct config_enum_entry obg_mode_options[] = {
	{"quiet", 0, false},
	{"normal", 1, false},
	{"loud", 2, false},
	{NULL, 0, false}
};
```

That is the table. Three names, three values, and a terminating row. The third field of each row says whether the name is hidden, which is how a setting can accept an old spelling without advertising it.

```console runnable
$ sed -n '40,67p' obg.c
obg_check_label(char **newval, void **extra, GucSource source)
{
	const char *v = *newval;
	const char *p;

	if (v == NULL || *v == '\0')
		return true;

	if (strlen(v) > 8)
	{
		GUC_check_errdetail("A label may be at most 8 characters, and this one is %d.",
							(int) strlen(v));
		GUC_check_errhint("Try a shorter label.");
		return false;
	}

	for (p = v; *p; p++)
	{
		if (*p == ' ')
		{
			GUC_check_errcode(ERRCODE_SYNTAX_ERROR);
			GUC_check_errdetail("A label may not contain a space.");
			return false;
		}
	}

	return true;
}
```

The check hook. It is called with the proposed value and it returns false to refuse it, and the two refusals it can make are deliberately different. The length one sets a detail and a hint and leaves the code alone, so the error carries the server's default for a bad setting. The space one sets a code of its own before the detail, which is a module saying that this particular refusal is a different kind of mistake. Both return false, and neither writes anything to the C variable, which the server has not touched yet.

```console runnable
$ sed -n '70,81p' obg.c
 * The assign hook. It runs after the value is known to be good, and it may
 * not fail, so everything that can be refused belongs in the check hook.
 */
static void
obg_assign_label(const char *newval, void *extra)
{
	obg_assigns++;

	if (IsUnderPostmaster)
		ereport(LOG,
				(errmsg("obg: label is now %s",
						(newval && *newval) ? newval : "unset")));
```

The assign hook. It cannot fail, so there is nothing in it that could, and it does the two things an assign hook is for: it keeps a derived value, which here is just a count, and it has a side effect, which here is a line in the log. The test around the log line is there because this hook also runs in the postmaster while the library is being preloaded, before there is a log to write to.

```console runnable
$ grep -n "DefineCustom\|MarkGUCPrefixReserved" obg.c
87:	DefineCustomBoolVariable("obg.enabled",
96:	DefineCustomIntVariable("obg.delay",
106:	DefineCustomStringVariable("obg.label",
117:	DefineCustomEnumVariable("obg.mode",
127:	DefineCustomIntVariable("obg.pool_size",
137:	DefineCustomStringVariable("obg.file",
146:	MarkGUCPrefixReserved("obg");
```

And this is the entry point, as six definitions and one claim on the prefix. Everything about each setting is in its own call: the name, what it is for, where the value goes, the default, who may change it, and what the value means. Four contexts are used here. The bool, the integer with a time unit, the string with the check hook and the enum are all `PGC_USERSET`, so any session may change them. The second string is `PGC_SUSET` with the superuser flag, which is the shape of a setting that names a file or carries anything a module would rather not show everybody. The second integer is `PGC_POSTMASTER` with a size unit, which is the shape of a setting a module reads once while it is reserving something at startup, and which is about to cost us a restart.

## Building and installing it

The makefile is the one from the lesson on hooks, with one module in it.

```console runnable
$ make 2>&1 | grep -c -E "^(gcc|clang)"
2
```

```console runnable
$ ls -1 obg.o obg.so obg.bc
obg.bc
obg.o
obg.so
```

Two commands, three files: an object file, the library, and the bitcode the server can use for inlining.

```console runnable
$ sudo make install 2>&1 | grep "obg"
/usr/bin/install -c -m 755  obg.so '/usr/lib/postgresql/18/lib/'
/bin/mkdir -p '/usr/lib/postgresql/18/lib/bitcode/obg'
/bin/mkdir -p '/usr/lib/postgresql/18/lib/bitcode'/obg/
/usr/bin/install -c -m 644 obg.bc '/usr/lib/postgresql/18/lib/bitcode'/obg/./
cd '/usr/lib/postgresql/18/lib/bitcode' && /usr/lib/llvm-21/bin/llvm-lto -thinlto -thinlto-action=thinlink -o obg.index.bc obg/obg.bc
```

```console runnable
$ stat -c '%a %U:%G %n' /usr/lib/postgresql/18/lib/obg.so
755 root:root /usr/lib/postgresql/18/lib/obg.so
```

Owned by root in a directory owned by root, which is why the install needed privilege and why a module is something an administrator puts on a machine rather than something a session brings with it.

## What a postmaster setting costs

The library is in place, so a session can load it.

```console runnable
$ psql -w -X -d learner -c "load 'obg'" 2>&1 | head -2
FATAL:  cannot create PGC_POSTMASTER variables after startup
server closed the connection unexpectedly
```

It cannot. The message is exact and it is fatal: a `PGC_POSTMASTER` setting may only be defined while the server is starting up, because the whole point of that context is that the value is fixed before anything that might depend on it has run. A module that defines one cannot be loaded by a session at all, however harmless the rest of it is, and the session that tried is gone.

```console runnable
$ psql -w -X -d learner -c "select count(*) as still_running from pg_stat_activity where backend_type = 'client backend'"
 still_running 
---------------
             1
(1 row)
```

The cluster is fine. A fatal error ends one backend, and the count above comes from the next connection, which is the only client backend there is. But it does mean the rest of this lesson needs a server with the module in `shared_preload_libraries`, which is not something to do to a cluster other people are using.

## A cluster of our own

The course cluster is not ours to restart, so the module gets a server of its own, on another port, with a socket directory we can write to, the library preloaded, and a log with no prefix so that the lines in this lesson are the lines the server wrote.

```console runnable
$ mkdir -p sock
```

```console runnable
$ initdb -D pgd -U learner --auth=trust -E UTF8 > /dev/null 2>&1
```

```console runnable
$ printf "port = 5491\nunix_socket_directories = '/home/learner/lab/gc/sock'\nshared_preload_libraries = 'obg'\nlogging_collector = off\nlog_line_prefix = ''\n" >> pgd/postgresql.conf
```

```console runnable
$ pg_ctl -D pgd -l pg.log start > /dev/null
```

```console runnable
$ Q="psql -w -X -h 127.0.0.1 -p 5491 -d postgres"
```

```console runnable
$ $Q -c "select name, setting, unit, vartype, context, boot_val, source from pg_settings where name like 'obg.%' order by name"
     name      | setting | unit | vartype |  context   | boot_val | source  
---------------+---------+------+---------+------------+----------+---------
 obg.delay     | 250     | ms   | integer | user       | 250      | default
 obg.enabled   | off     |      | bool    | user       | off      | default
 obg.file      |         |      | string  | superuser  |          | default
 obg.label     |         |      | string  | user       |          | default
 obg.mode      | normal  |      | enum    | user       | normal   | default
 obg.pool_size | 1024    | kB   | integer | postmaster | 1024     | default
(6 rows)
```

Six settings, with everything the view knows about them. The unit column is filled in for the two that have a unit flag. The type is the one implied by the function that defined it. The context column has the three contexts we chose, spelled the way the view spells them: `user` for `PGC_USERSET`, `superuser` for `PGC_SUSET` and `postmaster` for `PGC_POSTMASTER`. The default is the value in the definition, and the source says `default` because nothing has set any of them.

The two with units behave like the server's own.

```console runnable
$ $Q -c "show obg.delay" -c "show obg.pool_size"
 obg.delay 
-----------
 250ms
(1 row)

 obg.pool_size 
---------------
 1MB
(1 row)
```

A number in the definition, a unit in the flags, and the value is shown with a unit chosen for its size. Reading it back is where the unit earns itself.

```console runnable
$ $Q -c "set obg.delay = '2s'" -c "show obg.delay" -c "select setting, unit from pg_settings where name = 'obg.delay'"
SET
 obg.delay 
-----------
 2s
(1 row)

 setting | unit 
---------+------
 2000    | ms
(1 row)
```

Two seconds on the way in, two seconds on the way out, and two thousand in the view, because the view shows the raw value and the unit beside it. The module's C variable holds two thousand as well: the conversion happens once, where the value is parsed, and the module never sees the string.

Everything else the view knows comes from the definition too.

```console runnable
$ $Q -x -c "select name, short_desc, min_val, max_val, enumvals, vartype from pg_settings where name = 'obg.mode'"
-[ RECORD 1 ]-------------------------
name       | obg.mode
short_desc | How much the module says.
min_val    | 
max_val    | 
enumvals   | {quiet,normal,loud}
vartype    | enum
```

The description is the one in the call. The minimum and maximum are empty because an enum has neither; an integer setting has both, taken from its definition. The list of names is the table from the module, in the order the module wrote it.

## The validator

The check hook is the reason to define a string setting rather than let a module parse a value itself.

```console runnable
$ $Q -c "set obg.label = 'much too long'"
ERROR:  invalid value for parameter "obg.label": "much too long"
DETAIL:  A label may be at most 8 characters, and this one is 13.
HINT:  Try a shorter label.
```

```console runnable
$ $Q -c "set obg.label = 'a b'"
ERROR:  invalid value for parameter "obg.label": "a b"
DETAIL:  A label may not contain a space.
```

Two refusals from the same hook, with the detail the module wrote. The first also carries a hint, because that mistake has an obvious cure. Neither value reached the C variable: the hook runs first, and a false return turns into this error.

```console runnable
$ $Q -c "\set VERBOSITY verbose" -c "set obg.label = 'a b'"
ERROR:  42601: invalid value for parameter "obg.label": "a b"
DETAIL:  A label may not contain a space.
LOCATION:  call_string_check_hook, guc.c:6936
```

In verbose mode the difference between the two shows up. The code is the one the module chose for this case, and the location is where the server called our hook rather than anywhere in our module, because the error is raised by the caller once the hook says no. A check hook is therefore a validator in the strict sense: it answers a question and the server does the complaining.

A value it likes goes through.

```console runnable
$ $Q -c "set obg.label = 'short'" -c "show obg.label"
SET
 obg.label 
-----------
 short
(1 row)
```

## The assign hook

```console runnable
$ grep -a "obg:" pg.log
LOG:  obg: label is now short
```

That line was written by the assign hook, after the check hook had agreed. It is the only place a module can react to a setting changing, and the two useful things to do in one are both here: keep something derived from the value, and tell somebody.

## The C variables

The settings are not what the module reads. It reads the C variables, and we can see them from SQL by giving the module's report function a row of its own.

```console runnable
$ $Q -q -c "create function obg_report() returns text as 'obg', 'obg_report' language c" > /dev/null
```

```console runnable
$ $Q -tAc "select obg_report()"
enabled=false delay=250 pool=1024 mode=1 label=(none) assigns=1
```

A fresh session, so every value is the default, and the counter says the assign hook has already run once. That is worth knowing about assign hooks: they run at startup, with the default or whatever the configuration file said, before any client has set anything. A hook that assumes it only runs when somebody changes the setting is wrong on its first call.

```console runnable
$ $Q -c "set obg.enabled = on" -c "set obg.delay = '2s'" -c "set obg.mode = 'loud'" -c "set obg.label = 'abc'" -tAc "select obg_report()"
SET
SET
SET
SET
enabled=true delay=2000 pool=1024 mode=2 label=abc assigns=2
```

Four settings changed, and all four are in the C variables: the bool as a bool, the delay already converted to milliseconds, the enum as the integer from the table, and the label as the string. The module did no parsing and no lookup. The counter is at two because the assign hook has run once more, for the label.

```console runnable
$ grep -a -c "obg: label" pg.log
2
```

Twice in the log for the same reason, one per label assignment in this cluster so far.

## The one that needs a restart

```console runnable
$ $Q -c "set obg.pool_size = 2048"
ERROR:  parameter "obg.pool_size" cannot be changed without restarting the server
```

The context is not advice. A `PGC_POSTMASTER` setting is refused in a session with the server's own message for that case, the same one you get for `shared_buffers`.

```console runnable
$ $Q -c "alter system set obg.pool_size = '4MB'" -c "select pg_reload_conf()" > /dev/null
```

```console runnable
$ $Q -c "select name, setting, reset_val, pending_restart, source from pg_settings where name = 'obg.pool_size'"
     name      | setting | reset_val | pending_restart | source  
---------------+---------+-----------+-----------------+---------
 obg.pool_size | 1024    | 1024      | t               | default
(1 row)
```

The statement wrote the value to `postgresql.auto.conf` and the reload read it, and all the reload could do with it was raise a flag. The value is still the old one, the reset value is still the old one, and `pending_restart` is the view's way of saying that the file and the running server disagree.

```console runnable
$ pg_ctl -D pgd -l pg.log -m fast restart > /dev/null
```

```console runnable
$ $Q -c "select name, setting, reset_val, pending_restart, source, sourcefile is not null as from_a_file from pg_settings where name = 'obg.pool_size'"
     name      | setting | reset_val | pending_restart |       source       | from_a_file 
---------------+---------+-----------+-----------------+--------------------+-------------
 obg.pool_size | 4096    | 4096      | f               | configuration file | t
(1 row)
```

Four megabytes, in kilobytes, from a file. The flag is down again and the source says where the value came from. A module reading its C variable at startup now gets the new number.

```console runnable
$ $Q -tAc "select obg_report()"
enabled=false delay=250 pool=4096 mode=1 label=(none) assigns=1
```

Which it does: the same report function in a new session reads four thousand and ninety six, and everything else is back to its default because this is a new backend and session settings do not survive one.

## A reserved prefix

The last line of the entry point was a claim on the name.

```console runnable
$ $Q -c "set obg.nosuch = 1"
ERROR:  invalid configuration parameter name "obg.nosuch"
DETAIL:  "obg" is a reserved prefix.
```

```console runnable
$ $Q -c "\set VERBOSITY verbose" -c "set obg.nosuch = 1"
ERROR:  42602: invalid configuration parameter name "obg.nosuch"
DETAIL:  "obg" is a reserved prefix.
LOCATION:  assignable_custom_variable_name, guc.c:1151
```

A typo under a claimed prefix is an error, with a detail naming the prefix and a code for an invalid name. Without the claim this would have been accepted and stored as a placeholder that nothing would ever read, which is the kind of mistake that survives for months in a configuration file.

The claim belongs to the process, not to the cluster.

```console runnable
$ psql -w -X -d learner -c "set obg.nosuch = 1" -c "show obg.nosuch"
SET
 obg.nosuch 
------------
 1
(1 row)
```

In a session that has never loaded the module there is no claim and no definition, so the name is a placeholder again, and `SHOW` reads it straight back. That is not a loophole: the value is in one backend's placeholder list and no module will ever ask for it.

## A role that is not a superuser

Two of the six settings are not everybody's.

```console runnable
$ $Q -q -c "create role obgplain login" > /dev/null
```

```console runnable
$ P="psql -w -X -h 127.0.0.1 -p 5491 -U obgplain -d postgres"
```

```console runnable
$ $P -c "show obg.enabled"
 obg.enabled 
-------------
 off
(1 row)
```

The bool is `PGC_USERSET`, so the new role may read it.

```console runnable
$ $P -c "show obg.file"
ERROR:  permission denied to examine "obg.file"
DETAIL:  Only roles with privileges of the "pg_read_all_settings" role may examine this parameter.
```

The string is `PGC_SUSET` with the superuser flag, and that flag is about reading rather than writing. The detail names the role that would be allowed, which is the server's way of saying that this is a privilege somebody can be granted rather than a property of being a superuser.

```console runnable
$ $P -c "select count(*) as rows_for_the_file_setting from pg_settings where name = 'obg.file'"
 rows_for_the_file_setting 
---------------------------
                         0
(1 row)
```

And the view does not show it either. A setting with that flag is filtered out of `pg_settings` for a role that may not read it, which is stronger than showing the row with the value blanked out.

```console runnable
$ $P -c "set obg.file = '/var/tmp/x'"
ERROR:  permission denied to set parameter "obg.file"
```

Writing it is refused separately, with the message for a setting whose context needs privilege.

```console runnable
$ $P -c "set obg.enabled = on" -c "show obg.enabled"
SET
 obg.enabled 
-------------
 on
(1 row)
```

A `PGC_USERSET` setting, on the other hand, is theirs to change, and the change is theirs alone: it lives in their session and nobody else sees it.

## Defaults per database and per role

A session is not the only place a value can come from.

```console runnable
$ $Q -q -c "alter database postgres set obg.label = 'thedb'" -c "alter role obgplain set obg.mode = 'loud'" > /dev/null
```

```console runnable
$ $Q -tAc "show obg.label"
thedb
```

```console runnable
$ $P -tAc "show obg.mode"
loud
```

```console runnable
$ $P -tAc "show obg.label"
thedb
```

The first statement set a default for everyone connecting to that database, and the second a default for that role wherever it connects. The role's own session sees both: the label from the database and the mode from the role.

```console runnable
$ $Q -c "select coalesce(d.datname, '-') as database, coalesce(r.rolname, '-') as role, setconfig from pg_db_role_setting s left join pg_database d on d.oid = s.setdatabase left join pg_authid r on r.oid = s.setrole order by 1, 2"
 database |   role   |     setconfig     
----------+----------+-------------------
 -        | obgplain | {obg.mode=loud}
 postgres | -        | {obg.label=thedb}
(2 rows)
```

Both rows live in one catalogue, which is shared across the cluster, with the database and the role as the two keys. A row with no role is the database's default for everybody, a row with no database is the role's default everywhere, and a row with both is that role in that database. The settings themselves are a text array of name and value pairs, which is why a custom setting works here with no extra support: the server stores the string and applies it when the session starts, exactly as it would from the file.

```console runnable
$ $Q -q -c "alter database postgres reset obg.label" -c "alter role obgplain reset obg.mode" > /dev/null
```

```console runnable
$ $Q -tAc "show obg.label"
```

Reset takes the entry out of the array, and the row goes when its array is empty.

```console runnable
$ $Q -c "set obg.label = 'abc'" -c "set obg.mode = 'loud'" -c "reset obg.label" -c "show obg.label" -c "reset all" -c "show obg.mode"
SET
SET
RESET
 obg.label 
-----------
 
(1 row)

RESET
 obg.mode 
----------
 normal
(1 row)
```

In a session, `RESET` puts one setting back to what it would have been and `RESET ALL` does it for everything, including ours. There is nothing special about a module's settings here either: they are rows in the same table as the server's own, and every statement that works on a setting works on them.

## A validator module

The second half of this lesson is a different interface with the same shape. A cluster can be configured to let a client authenticate with an OAuth 2.0 bearer token, and the decision about whether a token is acceptable is not in the server. The server does the protocol and hands the token to a module.

```console runnable
$ grep -c "" obv.c
63
```

```console runnable
$ grep -c "" $H/libpq/oauth.h
101
```

A hundred and one lines, and the first of them is the setting that names the libraries that may be used.

```console runnable
$ sed -n '21,32p' $H/libpq/oauth.h
typedef struct ValidatorModuleState
{
	/* Holds the server's PG_VERSION_NUM. Reserved for future extensibility. */
	int			sversion;

	/*
	 * Private data pointer for use by a validator module. This can be used to
	 * store state for the module that will be passed to each of its
	 * callbacks.
	 */
	void	   *private_data;
} ValidatorModuleState;
```

The state structure, which is the same idea as the archive module's: a version number and a void pointer the module owns, handed to every callback.

```console runnable
$ sed -n '34,52p' $H/libpq/oauth.h
typedef struct ValidatorModuleResult
{
	/*
	 * Should be set to true if the token carries sufficient permissions for
	 * the bearer to connect.
	 */
	bool		authorized;

	/*
	 * If the token authenticates the user, this should be set to a palloc'd
	 * string containing the SYSTEM_USER to use for HBA mapping. Consider
	 * setting this even if result->authorized is false so that DBAs may use
	 * the logs to match end users to token failures.
	 *
	 * This is required if the module is not configured for ident mapping
	 * delegation. See the validator module documentation for details.
	 */
	char	   *authn_id;
} ValidatorModuleResult;
```

The result structure is the answer. One boolean, which is the whole of the authorization decision, and one string, which is the name the server will treat as the authenticated identity. The comments are worth reading twice. The identity is what goes through the ident map, so a validator that sets it is naming a user; and the comment asks for it to be set even when the answer is no, so that a log line can say who was refused.

```console runnable
$ sed -n '62,65p' $H/libpq/oauth.h
typedef void (*ValidatorStartupCB) (ValidatorModuleState *state);
typedef void (*ValidatorShutdownCB) (ValidatorModuleState *state);
typedef bool (*ValidatorValidateCB) (const ValidatorModuleState *state,
									 const char *token, const char *role,
```

```console runnable
$ sed -n '71,91p' $H/libpq/oauth.h
 * versions, this is reserved for emergency use within a stable release line.
 * May it never need to change.
 */
#define PG_OAUTH_VALIDATOR_MAGIC 0x20250220

typedef struct OAuthValidatorCallbacks
{
	uint32		magic;			/* must be set to PG_OAUTH_VALIDATOR_MAGIC */

	ValidatorStartupCB startup_cb;
	ValidatorShutdownCB shutdown_cb;
	ValidatorValidateCB validate_cb;
} OAuthValidatorCallbacks;

/*
 * Type of the shared library symbol _PG_oauth_validator_module_init which is
 * required for all validator modules.  This function will be invoked during
 * module loading.
 */
typedef const OAuthValidatorCallbacks *(*OAuthValidatorModuleInit) (void);
extern PGDLLEXPORT const OAuthValidatorCallbacks *_PG_oauth_validator_module_init(void);
```

Three callbacks, one of them required, and a magic number in the structure beside them. The magic is not the module magic block, which is still needed: this one is for the interface itself, so that a validator built against one minor version is not loaded by a server that changed the structure. One exported symbol, with a name the server looks up, exactly as with an archive module.

Our validator implements all three and authorizes nobody.

```console runnable
$ grep -n "PG_OAUTH_VALIDATOR_MAGIC\|startup_cb\|shutdown_cb\|validate_cb\|_PG_oauth_validator_module_init" obv.c
22:	PG_OAUTH_VALIDATOR_MAGIC,
24:	.startup_cb = obv_startup,
25:	.shutdown_cb = obv_shutdown,
26:	.validate_cb = obv_validate,
30:_PG_oauth_validator_module_init(void)
```

```console runnable
$ sed -n '54,63p' obv.c
obv_validate(const ValidatorModuleState *state, const char *token,
			 const char *role, ValidatorModuleResult *result)
{
	ereport(LOG, (errmsg("obv: asked about a token for role %s", role)));

	result->authn_id = NULL;
	result->authorized = false;

	return true;
}
```

The one required callback. It returns true, which does not mean the token is good: it means the module reached an answer. The answer is in the structure, and this one says no. A false return is for a module that could not decide at all, which the server treats as a failure of the module rather than a refusal of the connection.

What this module does not do is the part that matters in a real one. There is nothing here that verifies a signature, asks the issuer about the token, checks that the audience is this cluster, checks the scope the hba line asked for, or checks that the token has not expired. Every one of those is the module's job, and a validator that skips any of them is an open door, because by the time the callback runs the server has already decided that whatever the module says goes.

This is also the one module in the lesson we cannot build on this machine.

```console runnable
$ gcc -I $H -c obv.c 2>&1 | tail -3
   24 | #include <gssapi/gssapi.h>
      |          ^~~~~~~~~~~~~~~~~
compilation terminated.
```

The header reaches into the structure that describes a connection, and that structure pulls in the GSSAPI headers, which are not installed here. A validator is therefore built against the full set of server headers, which is a fair warning about where this interface sits: it is part of authentication, not an add on beside it.

## The setting and the hba file

The library side of this is one setting.

```console runnable
$ $Q -c "select name, setting, context, vartype, short_desc from pg_settings where name like '%oauth%'"
           name            | setting | context | vartype |                               short_desc                               
---------------------------+---------+---------+---------+------------------------------------------------------------------------
 oauth_validator_libraries |         | sighup  | string  | Lists libraries that may be called to validate OAuth v2 bearer tokens.
(1 row)
```

Reloadable, a string, and a list: the plural in the name is the point, because a cluster may permit several validators and an hba line may then say which one it wants. An empty value means no validator may be loaded, which is the default.

```console runnable
$ S="psql -w -X -h /home/learner/lab/gc/sock -p 5491 -d postgres"
```

```console runnable
$ $S -c "select line_number, type, database, user_name, address, auth_method from pg_hba_file_rules order by line_number"
 line_number | type  |   database    | user_name |  address  | auth_method 
-------------+-------+---------------+-----------+-----------+-------------
         117 | local | {all}         | {all}     |           | trust
         119 | host  | {all}         | {all}     | 127.0.0.1 | trust
         121 | host  | {all}         | {all}     | ::1       | trust
         124 | local | {replication} | {all}     |           | trust
         125 | host  | {replication} | {all}     | 127.0.0.1 | trust
         126 | host  | {replication} | {all}     | ::1       | trust
(6 rows)
```

That is the hba file `initdb` wrote, with everything trusted over the socket and over loopback, which is what makes this cluster convenient and would make it a bad idea anywhere else. We add a line above it for loopback connections.

```console runnable
$ cp pgd/pg_hba.conf pgd/hba-as-it-was
```

```console runnable
$ printf 'host all all 127.0.0.1/32 oauth issuer="https://127.0.0.1:9443" scope="openid"\n' > hba-oauth.txt
```

```console runnable
$ cat hba-oauth.txt pgd/hba-as-it-was > pgd/pg_hba.conf
```

```console runnable
$ $S -q -c "select pg_reload_conf()" > /dev/null
```

```console runnable
$ $S -x -c "select line_number, type, auth_method, error from pg_hba_file_rules where error is not null"
-[ RECORD 1 ]----------------------------------------------------------------------
line_number | 1
type        | 
auth_method | 
error       | oauth_validator_libraries must be set for authentication method oauth
```

The reload refused the file. The view that shows the rules shows one row with no type and no method and an error instead, and the error is the server checking the line against the setting: a line that asks for this method with no validator permitted anywhere cannot be satisfied, so the line is bad.

```console runnable
$ grep -a "oauth_validator\|not reloaded" pg.log | tail -2
LOG:  oauth_validator_libraries must be set for authentication method oauth
LOG:  /home/learner/lab/gc/pgd/pg_hba.conf was not reloaded
```

And the log says what happened to the file as a whole. Not one bad line out of seven: the file was not reloaded. The running server still has the rules it had before, which is the behaviour that saves you when a reload goes wrong, and it is worth knowing that the view reads the file on disk rather than the rules in force, so a view full of errors and a working server at the same time is exactly what a failed reload looks like.

```console runnable
$ $S -q -c "alter system set oauth_validator_libraries = 'obv'" -c "select pg_reload_conf()" > /dev/null
```

```console runnable
$ $S -c "show oauth_validator_libraries"
 oauth_validator_libraries 
---------------------------
 obv
(1 row)
```

```console runnable
$ $S -c "select count(*) as broken_lines from pg_hba_file_rules where error is not null"
 broken_lines 
--------------
            0
(1 row)
```

```console runnable
$ $S -x -c "select line_number, auth_method, options from pg_hba_file_rules where auth_method = 'oauth'"
-[ RECORD 1 ]-----------------------------------------------------------
line_number | 1
auth_method | oauth
options     | {issuer=https://127.0.0.1:9443,scope=openid,validator=obv}
```

Now the line is good, and the view fills in what it parsed: the issuer, the scope, and a validator the line never mentioned. With one library permitted, the server fills in the name for you. With two, a line that does not say which one gets an error, because the choice has to be somebody's decision rather than an accident of ordering.

A connection that the line matches can now be tried.

```console runnable
$ psql -w -X -h 127.0.0.1 -p 5491 -d postgres -c "select 1" 2>&1 | head -2
psql: error: connection to server at "127.0.0.1", port 5491 failed: server requires OAuth authentication, but oauth_issuer and oauth_client_id are not both set
```

That refusal came from the client, before anything was sent. The token has to come from somewhere, and in this flow the client is the one that talks to the issuer: it needs to know where the issuer is and what it is called there, and with neither of those configured there is nothing for it to do. The division of labour in this feature is worth stating plainly. The client gets a token from the issuer. The server passes the token to the validator and asks one question. The validator answers it. No part of the server ever contacts the issuer.

## Options on the line

The line carries more than an issuer.

```console runnable
$ printf 'host all all 127.0.0.1/32 oauth issuer="https://127.0.0.1:9443" scope="openid" validator="obv" delegate_ident_mapping=1\n' > hba-oauth.txt
```

```console runnable
$ cat hba-oauth.txt pgd/hba-as-it-was > pgd/pg_hba.conf
```

```console runnable
$ $S -q -c "select pg_reload_conf()" > /dev/null
```

```console runnable
$ $S -x -c "select line_number, auth_method, options, error from pg_hba_file_rules where auth_method = 'oauth'"
-[ RECORD 1 ]---------------------------------------------------------------------------------------
line_number | 1
auth_method | oauth
options     | {issuer=https://127.0.0.1:9443,scope=openid,validator=obv,delegate_ident_mapping=true}
error       | 
```

Two changes. The validator is named rather than filled in, which is what a cluster with more than one library does. And the delegation option is on, which moves the identity decision into the module: with it on, whatever the module puts in that string is the user, and the ident map is not consulted at all. With it off, the module's string is mapped through the ident map like any other external identity, and the module is not allowed to leave it empty.

A name that is not permitted is refused with its own message.

```console runnable
$ printf 'host all all 127.0.0.1/32 oauth issuer="https://127.0.0.1:9443" scope="openid" validator="nosuchone"\n' > hba-oauth.txt
```

```console runnable
$ cat hba-oauth.txt pgd/hba-as-it-was > pgd/pg_hba.conf
```

```console runnable
$ $S -q -c "select pg_reload_conf()" > /dev/null
```

```console runnable
$ $S -x -c "select line_number, auth_method, error from pg_hba_file_rules where error is not null"
-[ RECORD 1 ]--------------------------------------------------------------------
line_number | 1
auth_method | 
error       | validator "nosuchone" is not permitted by oauth_validator_libraries
```

So the setting is a list of what may be loaded, and the line chooses from it. An administrator who wants one module for one set of users and another for the rest puts both in the setting and names them per line; a line that asks for anything else is a configuration error rather than a connection that quietly falls through.

```console runnable
$ cp pgd/hba-as-it-was pgd/pg_hba.conf
```

```console runnable
$ $S -q -c "alter system reset oauth_validator_libraries" -c "select pg_reload_conf()" > /dev/null
```

```console runnable
$ $S -c "select count(*) as broken_lines from pg_hba_file_rules where error is not null"
 broken_lines 
--------------
            0
(1 row)
```

The file is back as it was and the setting with it, and there are no bad lines left.

## What MySQL has

A plugin or a component in the other engine can register system variables, and they appear in `SHOW VARIABLES` under its own prefix, with the component ones using a dotted name very much like ours. What it does not have is the placeholder.

```console runnable
$ mysql learner -e "show variables like 'obg%'; select 'that was the whole answer' as reading"
reading
that was the whole answer
```

```console runnable
$ mysql learner -e "set session obg_label = 'x'"
ERROR 1193 (HY000) at line 1: Unknown system variable 'obg_label'
```

Nothing matched, and setting it is an error. A variable that nobody has registered simply does not exist, so there is no equivalent of writing a setting for a module that has not been loaded yet; in a configuration file an unknown variable keeps the server from starting. That is a real difference in kind. In Postgres the dot makes the server assume a module it has never heard of; here, the list of variables is whatever is loaded right now.

Loading is also where this stops, because the library a variable would come with cannot be built on this machine.

```console runnable
$ mysql learner -e "install component 'file://component_obg'"
ERROR 1126 (HY000) at line 1: Can't open shared library '/usr/lib/mysql/plugin/component_obg.so' (errno: 11 /usr/lib/mysql/plugin/component_obg.so: cannot open shared object file: No such file or directory)
```

```console runnable
$ mysql learner -e "install plugin obg soname 'obg.so'"
ERROR 1126 (HY000) at line 1: Can't open shared library '/usr/lib/mysql/plugin/obg.so' (errno: 11 /usr/lib/mysql/plugin/obg.so: cannot open shared object file: No such file or directory)
```

Both refusals are from the loader and both name the one directory it looks in, which is the same shape as the lesson on hooks found: no path, no signature, and the file has to be in the plugin directory.

```console runnable
$ mysql learner -e "select count(*) as components from mysql.component; select count(*) as authentication_plugins from information_schema.plugins where plugin_type = 'AUTHENTICATION'"
components
0
authentication_plugins
4
```

```console runnable
$ mysql learner -e "select plugin_name, plugin_status from information_schema.plugins where plugin_type = 'AUTHENTICATION'"
plugin_name	plugin_status
sha256_password	ACTIVE
caching_sha2_password	ACTIVE
mysql_native_password	DISABLED
auth_socket	ACTIVE
```

No components loaded, and four authentication plugins, which are the nearest thing this engine has to a validator. The difference is which part is yours. A validator module answers one question about a token and the server does the rest of the protocol. An authentication plugin in this engine is the whole method, client side and server side, and the enterprise builds ship the ones that talk to an identity provider rather than giving you an interface to write one.

Checking a value, on the other hand, is something this engine does to everybody's settings.

```console runnable
$ mysql learner -e "set session max_sort_length = 2; show warnings; select @@session.max_sort_length as what_it_became"
Level	Code	Message
Warning	1292	Truncated incorrect max_sort_length value: '2'
what_it_became
4
```

A value below the minimum is not refused. It is clamped, with a warning, and the statement succeeds, which means a careless value leaves a server running with a number nobody chose. The same value in Postgres is an error and the setting keeps the value it had.

```console runnable
$ mysql learner -e "set session cte_max_recursion_depth = 10; select @@session.cte_max_recursion_depth as mine, @@global.cte_max_recursion_depth as everyone"
mine	everyone
10	1000
```

The session and global split is the same idea as a session setting over a configuration file, with a different spelling: our `SET` is their `SET SESSION`, and the statement that writes a value for the next restart is `SET PERSIST` rather than `ALTER SYSTEM`.

```console runnable
$ mysql learner -e "set session max_sort_length = 'abc'"
ERROR 1232 (42000) at line 1: Incorrect argument type to variable 'max_sort_length'
```

A value of the wrong type is an error here as well, so the type is checked even when the range is not.

## What SQLite has

The library has settings and they are called pragmas, and the list of them is compiled in.

```console runnable
$ sqlite3 gc.db "create table t (a int)" "pragma obg_label = 'x'" "pragma obg_label" "select 'nothing above this line' as reading"
nothing above this line
```

An unknown pragma is not an error. It is not a placeholder either. It is silently ignored, which is the oldest compatibility decision in this engine: a pragma that a newer version added can be written in an older one without breaking anything, and the cost is that a misspelled pragma does nothing at all and says nothing about it.

```console runnable
$ sqlite3 gc.db "select count(*) as pragmas from pragma_pragma_list"
66
```

```console runnable
$ sqlite3 gc.db "select name from pragma_pragma_list limit 4"
analysis_limit
application_id
auto_vacuum
automatic_index
```

Sixty six of them, in a table you can query, and that is the whole set. There is no interface for adding one, because a pragma is a name in a table in the library and the library is the program. A module that wants a setting in this engine does what everything else in this engine does: it takes it as an argument, or it keeps it in a table of its own.

```console runnable
$ sqlite3 gc.db "pragma cache_size" "pragma cache_size = 4000" "pragma cache_size"
-2000
4000
```

```console runnable
$ sqlite3 gc.db "pragma cache_size"
-2000
```

And the ones that are per connection are per connection all the way: the cache size set above is back to its default in the next connection, because there is no server to keep it and nothing like a configuration file to read it from. Anything an application wants set on every connection it sets on every connection.

## Clearing up

```console runnable
$ pg_ctl -D pgd -m fast stop > /dev/null
```

```console runnable
$ I=0; N=0; while [ "$N" != "9" ] && [ $I -lt 60 ]; do N=$(pgrep -c -x postgres); I=$((I+1)); sleep 0.5; done
```

```console runnable
$ pgrep -c -x postgres
9
```

```console runnable
$ sudo make uninstall 2>&1 | grep -c ""
3
```

```console runnable
$ ls -1 /usr/lib/postgresql/18/lib/ | grep -c obg
0
```

```console runnable
$ cd /home/learner/lab
```

```console runnable
$ /bin/rm -rf /home/learner/lab/gc
```

```console runnable
$ ls -1 /home/learner/lab | grep -c ""
0
```

```console runnable
$ ls -1 /dev/shm | grep -c ""
2
```

```console runnable
$ mysql learner -e "select count(*) as components from mysql.component; select count(*) as tables from information_schema.tables where table_schema = 'learner'"
components
0
tables
0
```

The cluster is gone, the library is out of the directory the server reads, the lab folder is empty, the two shared memory segments are the course cluster's own, and neither of the other two engines has anything of this lesson left in it. The course cluster was never changed: the one thing this lesson did to it was load a library into one session, which the server refused.

## What to remember

A module gets settings by calling one function per setting from its entry point. The name, the description, the address of the C variable, the default, the context, the flags and the hooks are all arguments to that one call, and after it the setting behaves like the server's own in every statement and every view.

The context is the argument to think about. A `PGC_USERSET` setting is anybody's to change in their own session, a `PGC_SUSET` one needs privilege, a `PGC_SIGHUP` one can only be changed in the file, and a `PGC_POSTMASTER` one can only be set before the server starts. A module that defines a postmaster setting cannot be loaded by a session at all: the attempt is fatal, so such a module has to be preloaded.

A setting whose module has not been loaded is a placeholder: a name with a dot, a string value, no type, no default and no row in `pg_settings`. Placeholders are what let a configuration file mention a module's settings before the module is loaded. A module that claims its prefix turns an unknown name under it into an error, which is how a typo gets found.

A check hook is a validator. It runs before the value is stored, it may refuse the value or change it, and it can set the detail, the hint and the code of the error the server raises. An assign hook runs after the value is accepted, cannot fail, and runs once at startup with the default before any client has set anything.

A unit flag is worth setting. With it, the server parses `2s` and `4MB` on the way in, shows the value with a unit on the way out, and the module's C variable holds the converted number.

The superuser flag is about reading. A setting with it is missing from `pg_settings` for a role that may not read it, and a separate check refuses an attempt to set it.

An OAuth validator module is three callbacks, of which only the one that validates is required, plus a magic number and one exported symbol the server looks up. It is named in `oauth_validator_libraries`, and an hba line that asks for this method with no permitted validator makes the whole file fail to reload.

The validator's answer is a boolean and an identity string. A true return means the module reached a decision, not that the token was good. Everything about the token is the module's business: the signature, the issuer, the audience, the scope and the expiry. The server never contacts the issuer, and the client is the part that gets the token.
```quiz
id: q-set-define
question: How does a module give itself a setting?
options:
  - text: It calls one define function per setting from its entry point, with the name, the C variable, the default, the context and the flags as arguments
    correct: true
    explain: After that call the setting is in pg_settings and behaves like the server's own, and the module reads the C variable with no lookup at all.
  - text: It writes a row into a catalogue table
    why: Nothing about a module's settings is in a catalogue. The definitions live in the module's entry point and exist only while the library is loaded.
  - text: It declares the variable with a magic name the server looks for
    why: The server finds nothing by itself. Every setting has to be defined by a call.
  - text: It parses the value out of the configuration file itself
    why: That is what a module does when it has no setting. The point of defining one is that the server does the parsing, the checking and the showing.
```
```quiz
id: q-set-placeholder
question: What is a placeholder setting?
options:
  - text: A name with a dot that no loaded module has defined, kept as a string with no type, no default and no row in pg_settings
    correct: true
    explain: It is what lets a configuration file mention a module's settings before the module is loaded. The value is applied to the real setting the moment the module defines it.
  - text: A setting whose value has not been set yet
    why: A setting with no value set has its default. A placeholder is a name the server has no definition for at all.
  - text: A setting defined with a null C variable
    why: The address of the C variable is required. A definition with nothing to write into is not possible.
  - text: A setting the server reserves for future versions
    why: Nothing is reserved. Any name with a dot in it is accepted, which is why claiming a prefix exists.
```
```quiz
id: q-set-postmaster
question: What happens when a session loads a module that defines a postmaster setting?
options:
  - text: The load is fatal and the session ends, because that context can only be defined while the server is starting
    correct: true
    explain: A postmaster setting is one whose value is fixed before anything that depends on it has run, so defining one later is meaningless. Such a module has to be preloaded.
  - text: The setting is defined with the session context instead
    why: Nothing is downgraded. The server refuses rather than quietly changing what the module asked for.
  - text: The setting is defined and simply cannot be changed
    why: The definition itself is refused, not the change.
  - text: The load works and the setting is missing from the view
    why: The load does not work. The message says exactly which kind of variable cannot be created after startup.
```
```quiz
id: q-set-check
question: What can a check hook do?
options:
  - text: Refuse the value or change it, and set the detail, the hint and the code of the error the server raises
    correct: true
    explain: It is called with the new value by pointer before anything is stored, so it can adjust it as well as reject it, and it may hand a parsed form to the assign hook through the extra pointer.
  - text: Raise an error itself with ereport
    why: It returns a boolean and sets strings for the caller. The server raises the error, which is why the location in a verbose message is in guc.c rather than in the module.
  - text: Write the value into the C variable
    why: The server does that, after the hook has agreed. A refused value never reaches the variable.
  - text: Only approve or reject, with no way to explain
    why: There are macros for the message, the detail, the hint and the code. A hook that uses none of them gets the server's own wording.
```
```quiz
id: q-set-assign
question: When does an assign hook run, and what may it not do?
options:
  - text: After the value is known to be good, including once at startup with the default, and it may not fail
    correct: true
    explain: It returns nothing, so there is nowhere to report a problem. A hook that assumes it only runs when somebody changes the setting is wrong on its first call.
  - text: Before the value is stored, and it may refuse it
    why: That is the check hook. By the time the assign hook runs the decision is made.
  - text: Only when a client changes the setting
    why: It also runs at startup with the default or whatever the file said, and at the start of every backend.
  - text: Once per transaction that changed the setting
    why: It runs per assignment, including the rollback of a setting changed inside a transaction.
```
```quiz
id: q-set-superuser
question: What does the superuser flag on a setting change?
options:
  - text: Reading it, so a role without privileges gets an error from SHOW and no row at all in pg_settings
    correct: true
    explain: The detail names pg_read_all_settings, so this is a privilege that can be granted rather than a property of being a superuser. Setting the value is refused separately, by the context.
  - text: Writing it, so only a superuser may set it
    why: That is what the context does. The flag is about who may see the value.
  - text: It hides the setting from the configuration file
    why: A different flag does that. This one is about who may read the value at run time.
  - text: It encrypts the value in the view
    why: Nothing is encrypted. The row is simply not shown to a role that may not read it.
```
```quiz
id: q-set-prefix
question: What does claiming a prefix change?
options:
  - text: An unknown name under that prefix becomes an error instead of a placeholder, in any process that has the module loaded
    correct: true
    explain: It turns a typo into a complaint rather than a value nothing will ever read. In a session without the module there is no claim, so the name is a placeholder again.
  - text: It stops other modules from defining settings under that prefix
    why: Nothing stops another module from using the same prefix. The claim is about unknown names, not about ownership.
  - text: It makes the settings visible to every session
    why: Visibility comes from the definitions, which are per process either way.
  - text: It records the prefix in a catalogue so the server remembers it
    why: Nothing is recorded. The claim lives in the process that made it and goes when the process does.
```
```quiz
id: q-set-validator
question: What does a true return from a validator's validate callback mean?
options:
  - text: That the module reached an answer, which is in the structure it filled in
    correct: true
    explain: The boolean in the result is the authorization decision and the string is the identity. A false return means the module could not decide at all, which is a failure of the module rather than a refusal of the connection.
  - text: That the token is good and the connection may proceed
    why: That is the authorized field of the result. The return value only says whether the module managed to answer.
  - text: That the token was issued by the issuer in the hba line
    why: Checking the issuer is one of the things the module has to do, and it is reported through the result like everything else.
  - text: That the server should fall back to the next hba line
    why: There is no fallback. The module's answer is the decision.
```
```quiz
id: q-set-others
question: What do the other two engines do with a setting nobody has defined?
options:
  - text: MySQL refuses the name as an unknown system variable, and SQLite silently ignores an unknown pragma
    correct: true
    explain: Neither has anything like a placeholder. The MySQL list of variables is whatever is loaded right now, and a misspelled pragma in SQLite does nothing and says nothing.
  - text: Both refuse it with an error
    why: Only one of them does. An unknown pragma is accepted and ignored, which is how a newer pragma can be written in an older version.
  - text: Both keep it for later, as Postgres does
    why: Neither keeps it. There is no mechanism in either engine for a value belonging to something not yet loaded.
  - text: MySQL ignores it and SQLite refuses it
    why: It is the other way round.
```

```task
id: p-set-module
title: "A module with settings of its own"
folder: /home/learner/lab/gc-t1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/gc-t1
  cd /home/learner/lab/gc-t1
  rm -f header.txt module.txt build.txt cluster.txt
  rm -f obg.c obv.c Makefile make.log install.log pg.log obg.so obg.o obg.bc obv.o
  if [ -d pgd ]; then pg_ctl -D pgd -m fast stop > /dev/null 2>&1; fi
  rm -rf pgd sock
  mkdir -p sock
  sudo rm -f /usr/lib/postgresql/18/lib/obg.so
  sudo rm -rf /usr/lib/postgresql/18/lib/bitcode/obg
  cat > obg.c <<'OBGC'
  /*
   * obg.c -- a module with settings of its own
   *
   * Every setting here is defined in _PG_init, which means the server knows
   * nothing about any of them until the library is loaded.
   */
  #include "postgres.h"

  #include "fmgr.h"
  #include "lib/stringinfo.h"
  #include "miscadmin.h"
  #include "utils/builtins.h"
  #include "utils/guc.h"

  PG_MODULE_MAGIC;

  /* the C variables the settings write into */
  static bool obg_enabled = false;
  static int	obg_delay_ms = 250;
  static int	obg_pool_kb = 1024;
  static char *obg_label = NULL;
  static int	obg_mode = 1;
  static char *obg_file = NULL;

  /* how many times the assign hook has run in this process */
  static int	obg_assigns = 0;

  static const struct config_enum_entry obg_mode_options[] = {
  	{"quiet", 0, false},
  	{"normal", 1, false},
  	{"loud", 2, false},
  	{NULL, 0, false}
  };

  /*
   * The validator. It runs before the value is stored, and a false return
   * turns into an error for whoever was setting the value.
   */
  static bool
  obg_check_label(char **newval, void **extra, GucSource source)
  {
  	const char *v = *newval;
  	const char *p;

  	if (v == NULL || *v == '\0')
  		return true;

  	if (strlen(v) > 8)
  	{
  		GUC_check_errdetail("A label may be at most 8 characters, and this one is %d.",
  							(int) strlen(v));
  		GUC_check_errhint("Try a shorter label.");
  		return false;
  	}

  	for (p = v; *p; p++)
  	{
  		if (*p == ' ')
  		{
  			GUC_check_errcode(ERRCODE_SYNTAX_ERROR);
  			GUC_check_errdetail("A label may not contain a space.");
  			return false;
  		}
  	}

  	return true;
  }

  /*
   * The assign hook. It runs after the value is known to be good, and it may
   * not fail, so everything that can be refused belongs in the check hook.
   */
  static void
  obg_assign_label(const char *newval, void *extra)
  {
  	obg_assigns++;

  	if (IsUnderPostmaster)
  		ereport(LOG,
  				(errmsg("obg: label is now %s",
  						(newval && *newval) ? newval : "unset")));
  }

  void
  _PG_init(void)
  {
  	DefineCustomBoolVariable("obg.enabled",
  							 "Whether the module does its work.",
  							 NULL,
  							 &obg_enabled,
  							 false,
  							 PGC_USERSET,
  							 0,
  							 NULL, NULL, NULL);

  	DefineCustomIntVariable("obg.delay",
  							"How long the module waits between passes.",
  							NULL,
  							&obg_delay_ms,
  							250,
  							0, 60000,
  							PGC_USERSET,
  							GUC_UNIT_MS,
  							NULL, NULL, NULL);

  	DefineCustomStringVariable("obg.label",
  							   "A short name the module puts in its log lines.",
  							   NULL,
  							   &obg_label,
  							   "",
  							   PGC_USERSET,
  							   0,
  							   obg_check_label,
  							   obg_assign_label,
  							   NULL);

  	DefineCustomEnumVariable("obg.mode",
  							 "How much the module says.",
  							 NULL,
  							 &obg_mode,
  							 1,
  							 obg_mode_options,
  							 PGC_USERSET,
  							 0,
  							 NULL, NULL, NULL);

  	DefineCustomIntVariable("obg.pool_size",
  							"How much memory the module reserves at startup.",
  							NULL,
  							&obg_pool_kb,
  							1024,
  							64, 65536,
  							PGC_POSTMASTER,
  							GUC_UNIT_KB,
  							NULL, NULL, NULL);

  	DefineCustomStringVariable("obg.file",
  							   "Where the module keeps its private file.",
  							   NULL,
  							   &obg_file,
  							   "",
  							   PGC_SUSET,
  							   GUC_SUPERUSER_ONLY,
  							   NULL, NULL, NULL);

  	MarkGUCPrefixReserved("obg");
  }

  /* so that a query can read the C variables rather than the settings */
  PG_FUNCTION_INFO_V1(obg_report);

  Datum
  obg_report(PG_FUNCTION_ARGS)
  {
  	StringInfoData buf;

  	initStringInfo(&buf);
  	appendStringInfo(&buf,
  					 "enabled=%s delay=%d pool=%d mode=%d label=%s assigns=%d",
  					 obg_enabled ? "true" : "false",
  					 obg_delay_ms,
  					 obg_pool_kb,
  					 obg_mode,
  					 (obg_label && *obg_label) ? obg_label : "(none)",
  					 obg_assigns);

  	PG_RETURN_TEXT_P(cstring_to_text(buf.data));
  }
  OBGC
  cat > obv.c <<'OBVC'
  /*
   * obv.c -- an OAuth validator module that refuses every token
   *
   * The interface is three callbacks and a structure. This module implements
   * all three and authorizes nobody, which is what a validator looks like
   * before anybody has written the part that checks a token.
   */
  #include "postgres.h"

  #include "fmgr.h"
  #include "libpq/oauth.h"

  PG_MODULE_MAGIC;

  static void obv_startup(ValidatorModuleState *state);
  static void obv_shutdown(ValidatorModuleState *state);
  static bool obv_validate(const ValidatorModuleState *state,
  						 const char *token, const char *role,
  						 ValidatorModuleResult *result);

  static const OAuthValidatorCallbacks obv_callbacks = {
  	PG_OAUTH_VALIDATOR_MAGIC,

  	.startup_cb = obv_startup,
  	.shutdown_cb = obv_shutdown,
  	.validate_cb = obv_validate,
  };

  const OAuthValidatorCallbacks *
  _PG_oauth_validator_module_init(void)
  {
  	return &obv_callbacks;
  }

  static void
  obv_startup(ValidatorModuleState *state)
  {
  	ereport(LOG,
  			(errmsg("obv: starting up in a server of version %d",
  					state->sversion)));
  }

  static void
  obv_shutdown(ValidatorModuleState *state)
  {
  	ereport(LOG, (errmsg("obv: shutting down")));
  }

  /*
   * The one required callback. A true return means the module reached an
   * answer; the answer itself is the authorized field.
   */
  static bool
  obv_validate(const ValidatorModuleState *state, const char *token,
  			 const char *role, ValidatorModuleResult *result)
  {
  	ereport(LOG, (errmsg("obv: asked about a token for role %s", role)));

  	result->authn_id = NULL;
  	result->authorized = false;

  	return true;
  }
  OBVC
  cat > Makefile <<'OBGMK'
  MODULES = obg

  PG_CONFIG = pg_config
  PGXS := $(shell $(PG_CONFIG) --pgxs)
  include $(PGXS)
  OBGMK
  printf "port = 5492\nunix_socket_directories = '/home/learner/lab/gc-t1/sock'\nshared_preload_libraries = 'obg'\nlogging_collector = off\nlog_line_prefix = ''\n" > pgconf.txt
goal: |
  The lab folder holds the settings module from the lesson, its makefile and a file of configuration lines for a cluster of your own. Read the header the definitions come from, read the module, build and install it, and start a server with it preloaded.

  1. `header.txt` -- the line count of guc.h, the five functions that define a setting with their line numbers, the seven contexts, how many check hooks and how many assign hooks it declares, the three flags for a superuser only setting and the two units the module uses, the two names of the function that claims a prefix, and how many macros a check hook has for explaining itself
  2. `module.txt` -- the line count of the module, how many of its lines declare something static, the table behind the enum setting, the four lines of the check hook that explain a refusal, the three lines that mention the assign counter, and the six definitions with the claim on the prefix
  3. `build.txt` -- how many commands make ran, the three files it produced, how many files the install put in place, the mode and owner of the library, and the first line a session gets when it loads the module itself
  4. `cluster.txt` -- how many settings the preloaded cluster has under the module's prefix, all of them with their unit and type and context and default and source, the two values that are shown with a unit, the raw value behind a setting given as two seconds, and the description row of the enum setting
hints:
  - 'The header is under the directory pg_config --includedir-server prints, in utils.'
  - 'A cluster of your own needs the lines in pgconf.txt appended to the one initdb wrote, and a log file.'
  - 'A module that defines a postmaster setting cannot be loaded by a session at all, which is the reading the build file ends with.'
  - 'The install and the uninstall both need privilege because the library directory belongs to root.'
solution: |
  cd /home/learner/lab/gc-t1
  rm -f header.txt module.txt build.txt cluster.txt
  H=$(pg_config --includedir-server)
  grep -c "" $H/utils/guc.h > header.txt
  grep -n "^extern void DefineCustom" $H/utils/guc.h >> header.txt
  sed -n '71,80p' $H/utils/guc.h >> header.txt
  grep -c "typedef bool (\*Guc" $H/utils/guc.h >> header.txt
  grep -c "typedef void (\*Guc" $H/utils/guc.h >> header.txt
  grep -n "GUC_SUPERUSER_ONLY\|GUC_UNIT_KB\|GUC_UNIT_MS" $H/utils/guc.h >> header.txt
  grep -n "MarkGUCPrefixReserved\|EmitWarningsOnPlaceholders" $H/utils/guc.h >> header.txt
  grep -c "define GUC_check_err" $H/utils/guc.h >> header.txt
  grep -c "" obg.c > module.txt
  grep -c "^static" obg.c >> module.txt
  sed -n '28,33p' obg.c >> module.txt
  grep -n "GUC_check_err" obg.c >> module.txt
  grep -n "obg_assigns" obg.c >> module.txt
  grep -n "DefineCustom\|MarkGUCPrefixReserved" obg.c >> module.txt
  make > make.log 2>&1
  grep -c -E "^(gcc|clang)" make.log > build.txt
  ls -1 obg.o obg.so obg.bc >> build.txt
  sudo make install > install.log 2>&1
  grep -c "install -c" install.log >> build.txt
  stat -c '%a %U:%G' /usr/lib/postgresql/18/lib/obg.so >> build.txt
  psql -w -X -d learner -c "load 'obg'" 2>&1 | head -1 >> build.txt
  initdb -D pgd -U learner --auth=trust -E UTF8 > /dev/null 2>&1
  cat pgconf.txt >> pgd/postgresql.conf
  pg_ctl -D pgd -l pg.log start > /dev/null
  Q="psql -w -X -h 127.0.0.1 -p 5492 -d postgres"
  $Q -tAc "select count(*) from pg_settings where name like 'obg.%'" > cluster.txt
  $Q -c "select name, setting, unit, vartype, context, boot_val, source from pg_settings where name like 'obg.%' order by name" >> cluster.txt
  $Q -tAc "show obg.delay" >> cluster.txt
  $Q -tAc "show obg.pool_size" >> cluster.txt
  $Q -q -c "set obg.delay = '2s'" -tAc "select setting, unit from pg_settings where name = 'obg.delay'" >> cluster.txt
  $Q -x -c "select name, short_desc, enumvals, vartype from pg_settings where name = 'obg.mode'" >> cluster.txt
  pg_ctl -D pgd -m fast stop > /dev/null
  sudo make uninstall > /dev/null 2>&1
checks:
  - name: "the header"
    run: cd /home/learner/lab/gc-t1 && test -s header.txt && cat header.txt
    expect: |
      489
      332:extern void DefineCustomBoolVariable(const char *name,
      343:extern void DefineCustomIntVariable(const char *name,
      356:extern void DefineCustomRealVariable(const char *name,
      369:extern void DefineCustomStringVariable(const char *name,
      380:extern void DefineCustomEnumVariable(const char *name,
      typedef enum
      {
      	PGC_INTERNAL,
      	PGC_POSTMASTER,
      	PGC_SIGHUP,
      	PGC_SU_BACKEND,
      	PGC_BACKEND,
      	PGC_SUSET,
      	PGC_USERSET,
      } GucContext;
      5
      5
      224:#define GUC_SUPERUSER_ONLY	   0x000400 /* show only to superusers */
      232:#define GUC_UNIT_KB			 0x01000000 /* value is in kilobytes */
      239:#define GUC_UNIT_MS			 0x10000000 /* value is in milliseconds */
      392:extern void MarkGUCPrefixReserved(const char *className);
      394:/* old name for MarkGUCPrefixReserved, for backwards compatibility: */
      395:#define EmitWarningsOnPlaceholders(className) MarkGUCPrefixReserved(className)
      3
  - name: "the module"
    run: cd /home/learner/lab/gc-t1 && test -s module.txt && cat module.txt
    expect: |
      168
      10
      static const struct config_enum_entry obg_mode_options[] = {
      	{"quiet", 0, false},
      	{"normal", 1, false},
      	{"loud", 2, false},
      	{NULL, 0, false}
      };
      50:		GUC_check_errdetail("A label may be at most 8 characters, and this one is %d.",
      52:		GUC_check_errhint("Try a shorter label.");
      60:			GUC_check_errcode(ERRCODE_SYNTAX_ERROR);
      61:			GUC_check_errdetail("A label may not contain a space.");
      26:static int	obg_assigns = 0;
      76:	obg_assigns++;
      165:					 obg_assigns);
      87:	DefineCustomBoolVariable("obg.enabled",
      96:	DefineCustomIntVariable("obg.delay",
      106:	DefineCustomStringVariable("obg.label",
      117:	DefineCustomEnumVariable("obg.mode",
      127:	DefineCustomIntVariable("obg.pool_size",
      137:	DefineCustomStringVariable("obg.file",
      146:	MarkGUCPrefixReserved("obg");
  - name: "the build"
    run: cd /home/learner/lab/gc-t1 && test -s build.txt && cat build.txt
    expect: |
      2
      obg.bc
      obg.o
      obg.so
      2
      755 root:root
      FATAL:  cannot create PGC_POSTMASTER variables after startup
  - name: "the cluster"
    run: cd /home/learner/lab/gc-t1 && test -s cluster.txt && cat cluster.txt
    expect: |
      6
           name      | setting | unit | vartype |  context   | boot_val | source  
      ---------------+---------+------+---------+------------+----------+---------
       obg.delay     | 250     | ms   | integer | user       | 250      | default
       obg.enabled   | off     |      | bool    | user       | off      | default
       obg.file      |         |      | string  | superuser  |          | default
       obg.label     |         |      | string  | user       |          | default
       obg.mode      | normal  |      | enum    | user       | normal   | default
       obg.pool_size | 1024    | kB   | integer | postmaster | 1024     | default
      (6 rows)

      250ms
      1MB
      2000|ms
      -[ RECORD 1 ]-------------------------
      name       | obg.mode
      short_desc | How much the module says.
      enumvals   | {quiet,normal,loud}
      vartype    | enum
```

```task
id: p-set-hooks
title: "The hooks, and the one that needs a restart"
folder: /home/learner/lab/gc-t2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/gc-t2
  cd /home/learner/lab/gc-t2
  rm -f refused.txt report.txt restart.txt prefix.txt
  rm -f obg.c obv.c Makefile make.log install.log pg.log obg.so obg.o obg.bc obv.o
  if [ -d pgd ]; then pg_ctl -D pgd -m fast stop > /dev/null 2>&1; fi
  rm -rf pgd sock
  mkdir -p sock
  sudo rm -f /usr/lib/postgresql/18/lib/obg.so
  sudo rm -rf /usr/lib/postgresql/18/lib/bitcode/obg
  cat > obg.c <<'OBGC'
  /*
   * obg.c -- a module with settings of its own
   *
   * Every setting here is defined in _PG_init, which means the server knows
   * nothing about any of them until the library is loaded.
   */
  #include "postgres.h"

  #include "fmgr.h"
  #include "lib/stringinfo.h"
  #include "miscadmin.h"
  #include "utils/builtins.h"
  #include "utils/guc.h"

  PG_MODULE_MAGIC;

  /* the C variables the settings write into */
  static bool obg_enabled = false;
  static int	obg_delay_ms = 250;
  static int	obg_pool_kb = 1024;
  static char *obg_label = NULL;
  static int	obg_mode = 1;
  static char *obg_file = NULL;

  /* how many times the assign hook has run in this process */
  static int	obg_assigns = 0;

  static const struct config_enum_entry obg_mode_options[] = {
  	{"quiet", 0, false},
  	{"normal", 1, false},
  	{"loud", 2, false},
  	{NULL, 0, false}
  };

  /*
   * The validator. It runs before the value is stored, and a false return
   * turns into an error for whoever was setting the value.
   */
  static bool
  obg_check_label(char **newval, void **extra, GucSource source)
  {
  	const char *v = *newval;
  	const char *p;

  	if (v == NULL || *v == '\0')
  		return true;

  	if (strlen(v) > 8)
  	{
  		GUC_check_errdetail("A label may be at most 8 characters, and this one is %d.",
  							(int) strlen(v));
  		GUC_check_errhint("Try a shorter label.");
  		return false;
  	}

  	for (p = v; *p; p++)
  	{
  		if (*p == ' ')
  		{
  			GUC_check_errcode(ERRCODE_SYNTAX_ERROR);
  			GUC_check_errdetail("A label may not contain a space.");
  			return false;
  		}
  	}

  	return true;
  }

  /*
   * The assign hook. It runs after the value is known to be good, and it may
   * not fail, so everything that can be refused belongs in the check hook.
   */
  static void
  obg_assign_label(const char *newval, void *extra)
  {
  	obg_assigns++;

  	if (IsUnderPostmaster)
  		ereport(LOG,
  				(errmsg("obg: label is now %s",
  						(newval && *newval) ? newval : "unset")));
  }

  void
  _PG_init(void)
  {
  	DefineCustomBoolVariable("obg.enabled",
  							 "Whether the module does its work.",
  							 NULL,
  							 &obg_enabled,
  							 false,
  							 PGC_USERSET,
  							 0,
  							 NULL, NULL, NULL);

  	DefineCustomIntVariable("obg.delay",
  							"How long the module waits between passes.",
  							NULL,
  							&obg_delay_ms,
  							250,
  							0, 60000,
  							PGC_USERSET,
  							GUC_UNIT_MS,
  							NULL, NULL, NULL);

  	DefineCustomStringVariable("obg.label",
  							   "A short name the module puts in its log lines.",
  							   NULL,
  							   &obg_label,
  							   "",
  							   PGC_USERSET,
  							   0,
  							   obg_check_label,
  							   obg_assign_label,
  							   NULL);

  	DefineCustomEnumVariable("obg.mode",
  							 "How much the module says.",
  							 NULL,
  							 &obg_mode,
  							 1,
  							 obg_mode_options,
  							 PGC_USERSET,
  							 0,
  							 NULL, NULL, NULL);

  	DefineCustomIntVariable("obg.pool_size",
  							"How much memory the module reserves at startup.",
  							NULL,
  							&obg_pool_kb,
  							1024,
  							64, 65536,
  							PGC_POSTMASTER,
  							GUC_UNIT_KB,
  							NULL, NULL, NULL);

  	DefineCustomStringVariable("obg.file",
  							   "Where the module keeps its private file.",
  							   NULL,
  							   &obg_file,
  							   "",
  							   PGC_SUSET,
  							   GUC_SUPERUSER_ONLY,
  							   NULL, NULL, NULL);

  	MarkGUCPrefixReserved("obg");
  }

  /* so that a query can read the C variables rather than the settings */
  PG_FUNCTION_INFO_V1(obg_report);

  Datum
  obg_report(PG_FUNCTION_ARGS)
  {
  	StringInfoData buf;

  	initStringInfo(&buf);
  	appendStringInfo(&buf,
  					 "enabled=%s delay=%d pool=%d mode=%d label=%s assigns=%d",
  					 obg_enabled ? "true" : "false",
  					 obg_delay_ms,
  					 obg_pool_kb,
  					 obg_mode,
  					 (obg_label && *obg_label) ? obg_label : "(none)",
  					 obg_assigns);

  	PG_RETURN_TEXT_P(cstring_to_text(buf.data));
  }
  OBGC
  cat > obv.c <<'OBVC'
  /*
   * obv.c -- an OAuth validator module that refuses every token
   *
   * The interface is three callbacks and a structure. This module implements
   * all three and authorizes nobody, which is what a validator looks like
   * before anybody has written the part that checks a token.
   */
  #include "postgres.h"

  #include "fmgr.h"
  #include "libpq/oauth.h"

  PG_MODULE_MAGIC;

  static void obv_startup(ValidatorModuleState *state);
  static void obv_shutdown(ValidatorModuleState *state);
  static bool obv_validate(const ValidatorModuleState *state,
  						 const char *token, const char *role,
  						 ValidatorModuleResult *result);

  static const OAuthValidatorCallbacks obv_callbacks = {
  	PG_OAUTH_VALIDATOR_MAGIC,

  	.startup_cb = obv_startup,
  	.shutdown_cb = obv_shutdown,
  	.validate_cb = obv_validate,
  };

  const OAuthValidatorCallbacks *
  _PG_oauth_validator_module_init(void)
  {
  	return &obv_callbacks;
  }

  static void
  obv_startup(ValidatorModuleState *state)
  {
  	ereport(LOG,
  			(errmsg("obv: starting up in a server of version %d",
  					state->sversion)));
  }

  static void
  obv_shutdown(ValidatorModuleState *state)
  {
  	ereport(LOG, (errmsg("obv: shutting down")));
  }

  /*
   * The one required callback. A true return means the module reached an
   * answer; the answer itself is the authorized field.
   */
  static bool
  obv_validate(const ValidatorModuleState *state, const char *token,
  			 const char *role, ValidatorModuleResult *result)
  {
  	ereport(LOG, (errmsg("obv: asked about a token for role %s", role)));

  	result->authn_id = NULL;
  	result->authorized = false;

  	return true;
  }
  OBVC
  cat > Makefile <<'OBGMK'
  MODULES = obg

  PG_CONFIG = pg_config
  PGXS := $(shell $(PG_CONFIG) --pgxs)
  include $(PGXS)
  OBGMK
  printf "port = 5493\nunix_socket_directories = '/home/learner/lab/gc-t2/sock'\nshared_preload_libraries = 'obg'\nlogging_collector = off\nlog_line_prefix = ''\n" > pgconf.txt
goal: |
  The same module and a cluster of your own again, this time for the two hooks and for the setting that cannot be changed while the server is running.

  1. `refused.txt` -- how many files the install put in place, the two refusals the check hook makes with their detail and hint, the same refusal in verbose mode with its code and location, the value it accepts, and the line the assign hook wrote to the log
  2. `report.txt` -- the module's own report of its C variables in a fresh session, the same report once four settings have been changed, how many lines the assign hook has written, and how many of the settings any session may change
  3. `restart.txt` -- the refusal a session gets for the postmaster setting, the row the view shows after the value is written to the file and the configuration reloaded, the same row after a restart, and the report that proves the C variable followed
  4. `prefix.txt` -- the refusal an unknown name under the claimed prefix gets, the same refusal in verbose mode with its code and location, what the same statement does in a session that never loaded the module, whether that value survives into another session, and how many settings the module has
hints:
  - 'A psql meta-command and a statement cannot share one -c, but two -c arguments run in the same session.'
  - 'The report function has to be created once with create function naming the library and the symbol.'
  - 'A value written with alter system needs pg_reload_conf before the view will say anything about it.'
  - 'current_setting with a second argument of true returns null instead of raising for a name nothing knows.'
solution: |
  cd /home/learner/lab/gc-t2
  rm -f refused.txt report.txt restart.txt prefix.txt
  make > make.log 2>&1
  sudo make install > install.log 2>&1
  initdb -D pgd -U learner --auth=trust -E UTF8 > /dev/null 2>&1
  cat pgconf.txt >> pgd/postgresql.conf
  pg_ctl -D pgd -l pg.log start > /dev/null
  Q="psql -w -X -h 127.0.0.1 -p 5493 -d postgres"
  grep -c "install -c" install.log > refused.txt
  $Q -c "set obg.label = 'much too long'" >> refused.txt 2>&1
  $Q -c "set obg.label = 'a b'" >> refused.txt 2>&1
  $Q -c "\set VERBOSITY verbose" -c "set obg.label = 'a b'" >> refused.txt 2>&1
  $Q -q -c "set obg.label = 'short'" -tAc "show obg.label" >> refused.txt
  grep -a "obg:" pg.log >> refused.txt
  $Q -q -c "create function obg_report() returns text as 'obg', 'obg_report' language c" > /dev/null
  $Q -tAc "select obg_report()" > report.txt
  $Q -q -c "set obg.enabled = on" -c "set obg.delay = '2s'" -c "set obg.mode = 'loud'" -c "set obg.label = 'abc'" -tAc "select obg_report()" >> report.txt
  grep -a -c "obg: label" pg.log >> report.txt
  $Q -tAc "select count(*) from pg_settings where name like 'obg.%' and context = 'user'" >> report.txt
  $Q -c "set obg.pool_size = 2048" > restart.txt 2>&1
  $Q -q -c "alter system set obg.pool_size = '4MB'" -c "select pg_reload_conf()" > /dev/null
  $Q -c "select name, setting, reset_val, pending_restart, source from pg_settings where name = 'obg.pool_size'" >> restart.txt
  pg_ctl -D pgd -l pg.log -m fast restart > /dev/null
  $Q -c "select name, setting, reset_val, pending_restart, source from pg_settings where name = 'obg.pool_size'" >> restart.txt
  $Q -tAc "select obg_report()" >> restart.txt
  $Q -c "set obg.nosuch = 1" > prefix.txt 2>&1
  $Q -c "\set VERBOSITY verbose" -c "set obg.nosuch = 1" >> prefix.txt 2>&1
  psql -w -X -d learner -q -c "set obg.nosuch = 1" -tAc "show obg.nosuch" >> prefix.txt
  psql -w -X -d learner -tAc "select current_setting('obg.nosuch', true) is null as gone_in_a_new_session" >> prefix.txt
  $Q -tAc "select count(*) from pg_settings where name like 'obg.%'" >> prefix.txt
  pg_ctl -D pgd -m fast stop > /dev/null
  sudo make uninstall > /dev/null 2>&1
checks:
  - name: "refused"
    run: cd /home/learner/lab/gc-t2 && test -s refused.txt && cat refused.txt
    expect: |
      2
      ERROR:  invalid value for parameter "obg.label": "much too long"
      DETAIL:  A label may be at most 8 characters, and this one is 13.
      HINT:  Try a shorter label.
      ERROR:  invalid value for parameter "obg.label": "a b"
      DETAIL:  A label may not contain a space.
      ERROR:  42601: invalid value for parameter "obg.label": "a b"
      DETAIL:  A label may not contain a space.
      LOCATION:  call_string_check_hook, guc.c:6936
      short
      LOG:  obg: label is now short
  - name: "the report"
    run: cd /home/learner/lab/gc-t2 && test -s report.txt && cat report.txt
    expect: |
      enabled=false delay=250 pool=1024 mode=1 label=(none) assigns=1
      enabled=true delay=2000 pool=1024 mode=2 label=abc assigns=2
      2
      4
  - name: "the restart"
    run: cd /home/learner/lab/gc-t2 && test -s restart.txt && cat restart.txt
    expect: |
      ERROR:  parameter "obg.pool_size" cannot be changed without restarting the server
           name      | setting | reset_val | pending_restart | source  
      ---------------+---------+-----------+-----------------+---------
       obg.pool_size | 1024    | 1024      | t               | default
      (1 row)

           name      | setting | reset_val | pending_restart |       source       
      ---------------+---------+-----------+-----------------+--------------------
       obg.pool_size | 4096    | 4096      | f               | configuration file
      (1 row)

      enabled=false delay=250 pool=4096 mode=1 label=(none) assigns=1
  - name: "the prefix"
    run: cd /home/learner/lab/gc-t2 && test -s prefix.txt && cat prefix.txt
    expect: |
      ERROR:  invalid configuration parameter name "obg.nosuch"
      DETAIL:  "obg" is a reserved prefix.
      ERROR:  42602: invalid configuration parameter name "obg.nosuch"
      DETAIL:  "obg" is a reserved prefix.
      LOCATION:  assignable_custom_variable_name, guc.c:1151
      1
      t
      6
```

```task
id: p-set-validator
title: "Privilege, defaults, and a validator"
folder: /home/learner/lab/gc-t3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/gc-t3
  cd /home/learner/lab/gc-t3
  rm -f plain.txt defaults.txt validator.txt others.txt
  rm -f obg.c obv.c Makefile make.log install.log pg.log obg.so obg.o obg.bc obv.o
  if [ -d pgd ]; then pg_ctl -D pgd -m fast stop > /dev/null 2>&1; fi
  rm -rf pgd sock
  mkdir -p sock
  sudo rm -f /usr/lib/postgresql/18/lib/obg.so
  sudo rm -rf /usr/lib/postgresql/18/lib/bitcode/obg
  rm -f gc.db gc.db-wal gc.db-shm
  cat > obg.c <<'OBGC'
  /*
   * obg.c -- a module with settings of its own
   *
   * Every setting here is defined in _PG_init, which means the server knows
   * nothing about any of them until the library is loaded.
   */
  #include "postgres.h"

  #include "fmgr.h"
  #include "lib/stringinfo.h"
  #include "miscadmin.h"
  #include "utils/builtins.h"
  #include "utils/guc.h"

  PG_MODULE_MAGIC;

  /* the C variables the settings write into */
  static bool obg_enabled = false;
  static int	obg_delay_ms = 250;
  static int	obg_pool_kb = 1024;
  static char *obg_label = NULL;
  static int	obg_mode = 1;
  static char *obg_file = NULL;

  /* how many times the assign hook has run in this process */
  static int	obg_assigns = 0;

  static const struct config_enum_entry obg_mode_options[] = {
  	{"quiet", 0, false},
  	{"normal", 1, false},
  	{"loud", 2, false},
  	{NULL, 0, false}
  };

  /*
   * The validator. It runs before the value is stored, and a false return
   * turns into an error for whoever was setting the value.
   */
  static bool
  obg_check_label(char **newval, void **extra, GucSource source)
  {
  	const char *v = *newval;
  	const char *p;

  	if (v == NULL || *v == '\0')
  		return true;

  	if (strlen(v) > 8)
  	{
  		GUC_check_errdetail("A label may be at most 8 characters, and this one is %d.",
  							(int) strlen(v));
  		GUC_check_errhint("Try a shorter label.");
  		return false;
  	}

  	for (p = v; *p; p++)
  	{
  		if (*p == ' ')
  		{
  			GUC_check_errcode(ERRCODE_SYNTAX_ERROR);
  			GUC_check_errdetail("A label may not contain a space.");
  			return false;
  		}
  	}

  	return true;
  }

  /*
   * The assign hook. It runs after the value is known to be good, and it may
   * not fail, so everything that can be refused belongs in the check hook.
   */
  static void
  obg_assign_label(const char *newval, void *extra)
  {
  	obg_assigns++;

  	if (IsUnderPostmaster)
  		ereport(LOG,
  				(errmsg("obg: label is now %s",
  						(newval && *newval) ? newval : "unset")));
  }

  void
  _PG_init(void)
  {
  	DefineCustomBoolVariable("obg.enabled",
  							 "Whether the module does its work.",
  							 NULL,
  							 &obg_enabled,
  							 false,
  							 PGC_USERSET,
  							 0,
  							 NULL, NULL, NULL);

  	DefineCustomIntVariable("obg.delay",
  							"How long the module waits between passes.",
  							NULL,
  							&obg_delay_ms,
  							250,
  							0, 60000,
  							PGC_USERSET,
  							GUC_UNIT_MS,
  							NULL, NULL, NULL);

  	DefineCustomStringVariable("obg.label",
  							   "A short name the module puts in its log lines.",
  							   NULL,
  							   &obg_label,
  							   "",
  							   PGC_USERSET,
  							   0,
  							   obg_check_label,
  							   obg_assign_label,
  							   NULL);

  	DefineCustomEnumVariable("obg.mode",
  							 "How much the module says.",
  							 NULL,
  							 &obg_mode,
  							 1,
  							 obg_mode_options,
  							 PGC_USERSET,
  							 0,
  							 NULL, NULL, NULL);

  	DefineCustomIntVariable("obg.pool_size",
  							"How much memory the module reserves at startup.",
  							NULL,
  							&obg_pool_kb,
  							1024,
  							64, 65536,
  							PGC_POSTMASTER,
  							GUC_UNIT_KB,
  							NULL, NULL, NULL);

  	DefineCustomStringVariable("obg.file",
  							   "Where the module keeps its private file.",
  							   NULL,
  							   &obg_file,
  							   "",
  							   PGC_SUSET,
  							   GUC_SUPERUSER_ONLY,
  							   NULL, NULL, NULL);

  	MarkGUCPrefixReserved("obg");
  }

  /* so that a query can read the C variables rather than the settings */
  PG_FUNCTION_INFO_V1(obg_report);

  Datum
  obg_report(PG_FUNCTION_ARGS)
  {
  	StringInfoData buf;

  	initStringInfo(&buf);
  	appendStringInfo(&buf,
  					 "enabled=%s delay=%d pool=%d mode=%d label=%s assigns=%d",
  					 obg_enabled ? "true" : "false",
  					 obg_delay_ms,
  					 obg_pool_kb,
  					 obg_mode,
  					 (obg_label && *obg_label) ? obg_label : "(none)",
  					 obg_assigns);

  	PG_RETURN_TEXT_P(cstring_to_text(buf.data));
  }
  OBGC
  cat > obv.c <<'OBVC'
  /*
   * obv.c -- an OAuth validator module that refuses every token
   *
   * The interface is three callbacks and a structure. This module implements
   * all three and authorizes nobody, which is what a validator looks like
   * before anybody has written the part that checks a token.
   */
  #include "postgres.h"

  #include "fmgr.h"
  #include "libpq/oauth.h"

  PG_MODULE_MAGIC;

  static void obv_startup(ValidatorModuleState *state);
  static void obv_shutdown(ValidatorModuleState *state);
  static bool obv_validate(const ValidatorModuleState *state,
  						 const char *token, const char *role,
  						 ValidatorModuleResult *result);

  static const OAuthValidatorCallbacks obv_callbacks = {
  	PG_OAUTH_VALIDATOR_MAGIC,

  	.startup_cb = obv_startup,
  	.shutdown_cb = obv_shutdown,
  	.validate_cb = obv_validate,
  };

  const OAuthValidatorCallbacks *
  _PG_oauth_validator_module_init(void)
  {
  	return &obv_callbacks;
  }

  static void
  obv_startup(ValidatorModuleState *state)
  {
  	ereport(LOG,
  			(errmsg("obv: starting up in a server of version %d",
  					state->sversion)));
  }

  static void
  obv_shutdown(ValidatorModuleState *state)
  {
  	ereport(LOG, (errmsg("obv: shutting down")));
  }

  /*
   * The one required callback. A true return means the module reached an
   * answer; the answer itself is the authorized field.
   */
  static bool
  obv_validate(const ValidatorModuleState *state, const char *token,
  			 const char *role, ValidatorModuleResult *result)
  {
  	ereport(LOG, (errmsg("obv: asked about a token for role %s", role)));

  	result->authn_id = NULL;
  	result->authorized = false;

  	return true;
  }
  OBVC
  cat > Makefile <<'OBGMK'
  MODULES = obg

  PG_CONFIG = pg_config
  PGXS := $(shell $(PG_CONFIG) --pgxs)
  include $(PGXS)
  OBGMK
  printf "port = 5494\nunix_socket_directories = '/home/learner/lab/gc-t3/sock'\nshared_preload_libraries = 'obg'\nlogging_collector = off\nlog_line_prefix = ''\n" > pgconf.txt
goal: |
  The module one last time, for who may read and change a setting and where a default can come from, then the validator interface and the hba lines that ask for it, and then the other two engines.

  1. `plain.txt` -- what a role that is not a superuser sees for the ordinary setting, the refusal it gets for the one with the superuser flag with the detail naming the role that would be allowed, how many rows the view has for that setting for them, the refusal setting it gives, the value they set for themselves, and how many rows the view has for it for you
  2. `defaults.txt` -- the label after a default is set for the database, the mode and the label the other role sees, both rows of the catalogue that keeps them with the database and the role named, how many rows are left once both are reset, and what the label is after a reset all
  3. `validator.txt` -- the line counts of the validator and of its header, the two fields of the result structure, the three callback types, the magic number and the one exported symbol, the three callbacks our module fills in, the last line of the compiler's complaint, the setting that names a validator library, the error an hba line gets with no validator permitted, what the log says happened to the file, the options the line gets once one is permitted, the refusal a client gets for that line, the error a validator that is not permitted gets, and how many bad lines are left at the end
  4. `others.txt` -- the MySQL refusals for an unknown variable and for a component that is not there, the component and authentication plugin counts, a value below the minimum with the warning and what it became, a value of the wrong type, the SQLite answer to an unknown pragma, how many pragmas there are, the cache size set and read back and read again on a new connection, and the two counts that prove nothing of this is left
hints:
  - 'A role with login and no privileges is enough, and trust authentication means no password is needed.'
  - 'The hba file is in the data directory, so keep a copy of the one initdb wrote and build each version from it.'
  - 'An oauth line in the hba file stops a connection over loopback, so do the reloads over the socket.'
  - 'The compiler fails on the header rather than on the module, so the last line of its output is the one to keep.'
solution: |
  cd /home/learner/lab/gc-t3
  rm -f plain.txt defaults.txt validator.txt others.txt
  make > make.log 2>&1
  sudo make install > install.log 2>&1
  initdb -D pgd -U learner --auth=trust -E UTF8 > /dev/null 2>&1
  cat pgconf.txt >> pgd/postgresql.conf
  pg_ctl -D pgd -l pg.log start > /dev/null
  Q="psql -w -X -h 127.0.0.1 -p 5494 -d postgres"
  P="psql -w -X -h 127.0.0.1 -p 5494 -U obgplain -d postgres"
  S="psql -w -X -h /home/learner/lab/gc-t3/sock -p 5494 -d postgres"
  H=$(pg_config --includedir-server)
  $Q -q -c "create role obgplain login" > /dev/null
  $P -tAc "show obg.enabled" > plain.txt
  $P -c "show obg.file" >> plain.txt 2>&1
  $P -tAc "select count(*) from pg_settings where name = 'obg.file'" >> plain.txt
  $P -c "set obg.file = '/var/tmp/x'" >> plain.txt 2>&1
  $P -q -c "set obg.enabled = on" -tAc "show obg.enabled" >> plain.txt
  $Q -tAc "select count(*) from pg_settings where name = 'obg.file'" >> plain.txt
  $Q -q -c "alter database postgres set obg.label = 'thedb'" -c "alter role obgplain set obg.mode = 'loud'" > /dev/null
  $Q -tAc "show obg.label" > defaults.txt
  $P -tAc "show obg.mode" >> defaults.txt
  $P -tAc "show obg.label" >> defaults.txt
  $Q -c "select coalesce(d.datname, '-') as database, coalesce(r.rolname, '-') as role, setconfig from pg_db_role_setting s left join pg_database d on d.oid = s.setdatabase left join pg_authid r on r.oid = s.setrole order by 1, 2" >> defaults.txt
  $Q -q -c "alter database postgres reset obg.label" -c "alter role obgplain reset obg.mode" > /dev/null
  $Q -tAc "select count(*) from pg_db_role_setting" >> defaults.txt
  $Q -q -c "set obg.label = 'abc'" -c "reset all" -tAc "select coalesce(nullif(current_setting('obg.label'), ''), 'unset')" >> defaults.txt
  grep -c "" obv.c > validator.txt
  grep -c "" $H/libpq/oauth.h >> validator.txt
  grep -n "authorized;\|authn_id;" $H/libpq/oauth.h >> validator.txt
  grep -n "typedef void (\*Validator\|typedef bool (\*Validator" $H/libpq/oauth.h >> validator.txt
  grep -n "define PG_OAUTH_VALIDATOR_MAGIC\|_PG_oauth_validator_module_init(void);" $H/libpq/oauth.h >> validator.txt
  grep -n "startup_cb\|shutdown_cb\|validate_cb" obv.c >> validator.txt
  gcc -I $H -c obv.c 2>&1 | tail -1 >> validator.txt
  $Q -c "select name, setting, context, vartype from pg_settings where name like '%oauth%'" >> validator.txt
  cp pgd/pg_hba.conf pgd/hba-as-it-was
  printf 'host all all 127.0.0.1/32 oauth issuer="https://127.0.0.1:9443" scope="openid"\n' > hba-oauth.txt
  cat hba-oauth.txt pgd/hba-as-it-was > pgd/pg_hba.conf
  $S -q -c "select pg_reload_conf()" > /dev/null
  $S -tAc "select error from pg_hba_file_rules where error is not null" >> validator.txt
  grep -a "not reloaded" pg.log | tail -1 >> validator.txt
  $S -q -c "alter system set oauth_validator_libraries = 'obv'" -c "select pg_reload_conf()" > /dev/null
  $S -tAc "select options from pg_hba_file_rules where auth_method = 'oauth'" >> validator.txt
  psql -w -X -h 127.0.0.1 -p 5494 -d postgres -c "select 1" 2>&1 | head -1 >> validator.txt
  printf 'host all all 127.0.0.1/32 oauth issuer="https://127.0.0.1:9443" scope="openid" validator="nosuchone"\n' > hba-oauth.txt
  cat hba-oauth.txt pgd/hba-as-it-was > pgd/pg_hba.conf
  $S -q -c "select pg_reload_conf()" > /dev/null
  $S -tAc "select error from pg_hba_file_rules where error is not null" >> validator.txt
  cp pgd/hba-as-it-was pgd/pg_hba.conf
  $S -q -c "alter system reset oauth_validator_libraries" -c "select pg_reload_conf()" > /dev/null
  $S -tAc "select count(*) from pg_hba_file_rules where error is not null" >> validator.txt
  mysql learner -e "set session obg_label = 'x'" > others.txt 2>&1
  mysql learner -e "install component 'file://component_obg'" >> others.txt 2>&1
  mysql learner -e "select count(*) as components from mysql.component; select count(*) as authentication_plugins from information_schema.plugins where plugin_type = 'AUTHENTICATION'" >> others.txt
  mysql learner -e "set session max_sort_length = 2; show warnings; select @@session.max_sort_length as what_it_became" >> others.txt
  mysql learner -e "set session max_sort_length = 'abc'" >> others.txt 2>&1
  sqlite3 gc.db "create table t (a int)" "pragma obg_label = 'x'" "pragma obg_label" "select 'nothing above this line' as reading" >> others.txt
  sqlite3 gc.db "select count(*) as pragmas from pragma_pragma_list" >> others.txt
  sqlite3 gc.db "pragma cache_size = 4000" "pragma cache_size" >> others.txt
  sqlite3 gc.db "pragma cache_size" >> others.txt
  pg_ctl -D pgd -m fast stop > /dev/null
  I=0; N=0; while [ "$N" != "9" ] && [ $I -lt 60 ]; do N=$(pgrep -c -x postgres); I=$((I+1)); sleep 0.5; done
  pgrep -c -x postgres >> others.txt
  ls -1 /dev/shm | grep -c "" >> others.txt
  sudo make uninstall > /dev/null 2>&1
checks:
  - name: "a plain role"
    run: cd /home/learner/lab/gc-t3 && test -s plain.txt && cat plain.txt
    expect: |
      off
      ERROR:  permission denied to examine "obg.file"
      DETAIL:  Only roles with privileges of the "pg_read_all_settings" role may examine this parameter.
      0
      ERROR:  permission denied to set parameter "obg.file"
      on
      1
  - name: "the defaults"
    run: cd /home/learner/lab/gc-t3 && test -s defaults.txt && cat defaults.txt
    expect: |
      thedb
      loud
      thedb
       database |   role   |     setconfig     
      ----------+----------+-------------------
       -        | obgplain | {obg.mode=loud}
       postgres | -        | {obg.label=thedb}
      (2 rows)

      0
      unset
  - name: "the validator"
    run: cd /home/learner/lab/gc-t3 && test -s validator.txt && cat validator.txt
    expect: |
      63
      101
      40:	bool		authorized;
      51:	char	   *authn_id;
      62:typedef void (*ValidatorStartupCB) (ValidatorModuleState *state);
      63:typedef void (*ValidatorShutdownCB) (ValidatorModuleState *state);
      64:typedef bool (*ValidatorValidateCB) (const ValidatorModuleState *state,
      74:#define PG_OAUTH_VALIDATOR_MAGIC 0x20250220
      91:extern PGDLLEXPORT const OAuthValidatorCallbacks *_PG_oauth_validator_module_init(void);
      24:	.startup_cb = obv_startup,
      25:	.shutdown_cb = obv_shutdown,
      26:	.validate_cb = obv_validate,
      compilation terminated.
                 name            | setting | context | vartype 
      ---------------------------+---------+---------+---------
       oauth_validator_libraries |         | sighup  | string
      (1 row)

      oauth_validator_libraries must be set for authentication method oauth
      LOG:  /home/learner/lab/gc-t3/pgd/pg_hba.conf was not reloaded
      {issuer=https://127.0.0.1:9443,scope=openid,validator=obv}
      psql: error: connection to server at "127.0.0.1", port 5494 failed: server requires OAuth authentication, but oauth_issuer and oauth_client_id are not both set
      validator "nosuchone" is not permitted by oauth_validator_libraries
      0
  - name: "the other engines"
    run: cd /home/learner/lab/gc-t3 && test -s others.txt && cat others.txt
    expect: |
      ERROR 1193 (HY000) at line 1: Unknown system variable 'obg_label'
      ERROR 1126 (HY000) at line 1: Can't open shared library '/usr/lib/mysql/plugin/component_obg.so' (errno: 11 /usr/lib/mysql/plugin/component_obg.so: cannot open shared object file: No such file or directory)
      components
      0
      authentication_plugins
      4
      Level	Code	Message
      Warning	1292	Truncated incorrect max_sort_length value: '2'
      what_it_became
      4
      ERROR 1232 (42000) at line 1: Incorrect argument type to variable 'max_sort_length'
      nothing above this line
      66
      4000
      -2000
      9
      2
```
