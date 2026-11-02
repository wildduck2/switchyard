---
id: archive-modules
title: "Archive modules"
summary: "Write an archive module in C, install it as archive_library, and watch the archiver call its four callbacks."
minutes: 50
objectives:
  - "Name the four callbacks an archive module may define and say which one is required."
  - "Say what a true and a false return from each callback mean to the archiver."
  - "Install a module as archive_library and change it with a reload."
  - "Read the archiver's own statistics and log lines when archiving works and when it fails."
---

A cluster with `archive_mode` on does not archive anything itself. It marks a write ahead log segment as ready and leaves it, and a separate process, the archiver, takes it from there. What the archiver does with a ready segment is not built into the server: it either runs a shell command you wrote, or it calls into a shared library you wrote. The module on [[durability-and-recovery]] set the settings and the module on [[backup-and-restore]] used the result; this lesson writes the library.

The shape is the one the lesson on hooks met, with the same magic block and the same build, but the way in is different. A hooks module writes its pointers into variables the server already reads. An archive module exports one function, the server looks it up by name, and that function hands back a structure of four function pointers. Nothing else in the module is reachable from SQL, and nothing in it runs in a backend. All four callbacks run in the archiver process, which has no client, no database connection and no transaction, which rules out everything the lesson on SPI did.

The lab is one module of ours and a PostgreSQL cluster of our own, because `archive_mode` can only be changed at postmaster start and because every reading here comes out of the server log. Beside it are the course MySQL server and a SQLite file for the last two sections.

```console runnable
$ cd /home/learner/lab/arc
```

## The interface

Two headers describe archiving. The first is the one a module includes.

```console runnable
$ H=$(pg_config --includedir-server)
```

```console runnable
$ grep -c "" $H/archive/archive_module.h
67
```

Sixty seven lines, and the first of them is the setting itself, exported so that a module can read the value it was loaded under.

```console runnable
$ sed -n '15,28p' $H/archive/archive_module.h
/*
 * The value of the archive_library GUC.
 */
extern PGDLLIMPORT char *XLogArchiveLibrary;

typedef struct ArchiveModuleState
{
	/*
	 * Private data pointer for use by an archive module.  This can be used to
	 * store state for the module that will be passed to each of its
	 * callbacks.
	 */
	void	   *private_data;
} ArchiveModuleState;
```

The state structure is the whole of what the server keeps for a module. One void pointer, which the module sets to whatever it likes, and which comes back in every later callback. That is how a module keeps a counter or a directory name without a global variable: the archiver holds one of these structures and passes it in.

```console runnable
$ sed -n '29,49p' $H/archive/archive_module.h

/*
 * Archive module callbacks
 *
 * These callback functions should be defined by archive libraries and returned
 * via _PG_archive_module_init().  ArchiveFileCB is the only required callback.
 * For more information about the purpose of each callback, refer to the
 * archive modules documentation.
 */
typedef void (*ArchiveStartupCB) (ArchiveModuleState *state);
typedef bool (*ArchiveCheckConfiguredCB) (ArchiveModuleState *state);
typedef bool (*ArchiveFileCB) (ArchiveModuleState *state, const char *file, const char *path);
typedef void (*ArchiveShutdownCB) (ArchiveModuleState *state);

typedef struct ArchiveModuleCallbacks
{
	ArchiveStartupCB startup_cb;
	ArchiveCheckConfiguredCB check_configured_cb;
	ArchiveFileCB archive_file_cb;
	ArchiveShutdownCB shutdown_cb;
} ArchiveModuleCallbacks;
```

Four callbacks, and the comment says which of them you may leave out. Only the third is required. The first runs once when the library is loaded, the second before every attempt, the third once per file, and the fourth when the archiver stops or the library is replaced. The two that return a boolean return it for different reasons, which the rest of the lesson is mostly about.

```console runnable
$ sed -n '51,67p' $H/archive/archive_module.h
/*
 * Type of the shared library symbol _PG_archive_module_init that is looked
 * up when loading an archive library.
 */
typedef const ArchiveModuleCallbacks *(*ArchiveModuleInit) (void);

extern PGDLLEXPORT const ArchiveModuleCallbacks *_PG_archive_module_init(void);

/* Support for messages reported from archive module callbacks. */

extern PGDLLIMPORT char *arch_module_check_errdetail_string;

#define arch_module_check_errdetail \
	pre_format_elog_string(errno, TEXTDOMAIN), \
	arch_module_check_errdetail_string = format_elog_string

#endif							/* _ARCHIVE_MODULE_H */
```

One exported symbol, with a name the server builds in. There is no registration call and no catalogue row: the archiver loads the library named by the setting, looks up this symbol, calls it, and keeps the structure it returns. The macro under it is for the second callback, and gives a module a way to put a detail line beside the server's own complaint that archiving is not working.

The second header is shorter and exists to say where the shell form lives.

```console runnable
$ grep -c "" $H/archive/shell_archive.h
24
```

```console runnable
$ sed -n '15,25p' $H/archive/shell_archive.h
#include "archive/archive_module.h"

/*
 * Since the logic for archiving via a shell command is in the core server
 * and does not need to be loaded via a shared library, it has a special
 * initialization function.
 */
extern const ArchiveModuleCallbacks *shell_archive_init(void);

#endif							/* _SHELL_ARCHIVE_H */
```

The shell command is an archive module too. Its callbacks are compiled into the server rather than loaded from a library, so it has an initialization function of its own instead of a symbol looked up by name. Both forms go down the same path after that, which is why the two settings cannot both be set.

One more header is worth a line, because it says what a file name may look like.

```console runnable
$ grep -n "XFN_CHARS" $H/postmaster/pgarch.h
20: * MIN_XFN_CHARS and MAX_XFN_CHARS in length, consisting only of characters
21: * appearing in VALID_XFN_CHARS.  The status files in archive_status have
25:#define MIN_XFN_CHARS	16
26:#define MAX_XFN_CHARS	40
27:#define VALID_XFN_CHARS "0123456789ABCDEF.history.backup.partial"
```

A segment name is sixteen to forty characters out of that set. The archiver does not pass you anything else, and the status files in the status directory are those names with a suffix.

## The module

```console runnable
$ grep -c "" oba.c
174
```

A hundred and seventy four lines, most of them the copy.

```console runnable
$ sed -n '1,16p' oba.c
#include "postgres.h"

#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

#include "archive/archive_module.h"
#include "fmgr.h"
#include "miscadmin.h"
#include "storage/fd.h"

PG_MODULE_MAGIC;

/*
 * What this module keeps between calls. One of these is allocated in the
 * startup callback and handed back to every other callback.
```

The includes are the ones a module that touches files needs: three from the C library, the archive header, the magic block from the extension lesson, the header that declares the data directory, and the one that declares the server's own fsync wrapper.

```console runnable
$ sed -n '18,23p' oba.c
typedef struct ObaState
{
	char		directory[MAXPGPATH];
	int64		archived;
	int64		refused;
} ObaState;
```

Our state is a directory, a count of files archived and a count of times we said we were not ready. A real module would take the directory from a setting of its own, which is the next lesson; this one derives it from the data directory so that the lab needs no setting at all.

```console runnable
$ sed -n '25,45p' oba.c
static void oba_startup(ArchiveModuleState *state);
static bool oba_check_configured(ArchiveModuleState *state);
static bool oba_archive_file(ArchiveModuleState *state,
							 const char *file, const char *path);
static void oba_shutdown(ArchiveModuleState *state);

static const ArchiveModuleCallbacks oba_callbacks = {
	.startup_cb = oba_startup,
	.check_configured_cb = oba_check_configured,
	.archive_file_cb = oba_archive_file,
	.shutdown_cb = oba_shutdown,
};

/*
 * The one symbol the server looks up in an archive library.
 */
const ArchiveModuleCallbacks *
_PG_archive_module_init(void)
{
	return &oba_callbacks;
}
```

The four prototypes, the structure that names them with designated initializers, and the exported function that returns a pointer to it. That is the entire interface. The structure is `static const`, which is right: the server reads it and nothing writes it.

```console runnable
$ sed -n '47,62p' oba.c
/*
 * Called once, in the archiver process, after the library is loaded.
 * A real module would take its directory from a setting of its own; this
 * one derives it from the data directory so that the lab needs no setting.
 */
static void
oba_startup(ArchiveModuleState *state)
{
	ObaState   *oba = palloc0(sizeof(ObaState));

	snprintf(oba->directory, MAXPGPATH, "%s/../oba_archive", DataDir);
	state->private_data = oba;

	ereport(LOG,
			(errmsg("oba: started, archiving to %s", oba->directory)));
}
```

The startup callback allocates the state and fills it in. Two things about it are worth saying. The allocation uses the server's allocator, so it belongs to a memory context in the archiver process and is freed when that context goes, which for this one means when the process exits. And the log line is written by the archiver, which means it lands in the server log with no client anywhere to see it, exactly like a background worker's lines.

```console runnable
$ sed -n '64,81p' oba.c
/*
 * Called before each attempt. False means not ready, and the archiver waits
 * rather than treating it as a failure.
 */
static bool
oba_check_configured(ArchiveModuleState *state)
{
	ObaState   *oba = (ObaState *) state->private_data;
	struct stat st;

	if (stat(oba->directory, &st) == 0 && S_ISDIR(st.st_mode))
		return true;

	oba->refused++;
	arch_module_check_errdetail("The directory %s does not exist.",
								oba->directory);
	return false;
}
```

The check callback is the one people skip and then wish they had not. It is called before each round of work, and a false return is not a failure: the archiver waits and asks again. That is the difference between a module that is not ready yet, because the directory it writes to has not been mounted, and a module that tried and could not, which is the next callback's business. The detail macro from the header lets us say which it was.

```console runnable
$ sed -n '83,108p' oba.c
/*
 * Called once per file. True means the file is durably stored and the server
 * may recycle it. False means try again later.
 */
static bool
oba_archive_file(ArchiveModuleState *state, const char *file, const char *path)
{
	ObaState   *oba = (ObaState *) state->private_data;
	char		dest[MAXPGPATH];
	char		temp[MAXPGPATH];
	char		buf[8192];
	int			src_fd;
	int			dst_fd;
	ssize_t		got;

	snprintf(dest, MAXPGPATH, "%s/%s", oba->directory, file);
	snprintf(temp, MAXPGPATH, "%s/%s.oba_tmp", oba->directory, file);

	src_fd = open(path, O_RDONLY | PG_BINARY);
	if (src_fd < 0)
	{
		ereport(WARNING,
				(errcode_for_file_access(),
				 errmsg("oba: could not read %s", path)));
		return false;
	}
```

The file callback gets two strings: the name of the segment, and the path to read it from. The name is what the copy should be called at the far end; the path is inside the data directory and is not ours to move or delete.

```console runnable
$ sed -n '110,133p' oba.c
	dst_fd = open(temp, O_WRONLY | O_CREAT | O_TRUNC | PG_BINARY, 0600);
	if (dst_fd < 0)
	{
		ereport(WARNING,
				(errcode_for_file_access(),
				 errmsg("oba: could not write %s", temp)));
		close(src_fd);
		return false;
	}

	while ((got = read(src_fd, buf, sizeof(buf))) > 0)
	{
		if (write(dst_fd, buf, got) != got)
		{
			ereport(WARNING,
					(errcode_for_file_access(),
					 errmsg("oba: short write to %s", temp)));
			close(src_fd);
			close(dst_fd);
			return false;
		}
	}

	close(src_fd);
```

The copy writes to a temporary name first.

```console runnable
$ sed -n '135,158p' oba.c
	if (pg_fsync(dst_fd) != 0 || close(dst_fd) != 0)
	{
		ereport(WARNING,
				(errcode_for_file_access(),
				 errmsg("oba: could not flush %s", temp)));
		return false;
	}

	if (rename(temp, dest) != 0)
	{
		ereport(WARNING,
				(errcode_for_file_access(),
				 errmsg("oba: could not rename %s", temp)));
		return false;
	}

	oba->archived++;

	ereport(LOG,
			(errmsg("oba: archived %s, %lld so far this archiver",
					file, (long long) oba->archived)));

	return true;
}
```

And this is the contract. A true return tells the server the file is durably stored and the segment may be recycled, so the flush has to happen before the return, and the rename has to happen after the flush. Returning true on a file that is only in the kernel's page cache is how an archive ends up with a hole in it after a power failure. Every failure path reports a warning and returns false, which leaves the segment ready and the attempt to be made again.

```console runnable
$ sed -n '160,174p' oba.c
/*
 * Called when the archiver is shutting down or the library is replaced.
 */
static void
oba_shutdown(ArchiveModuleState *state)
{
	ObaState   *oba = (ObaState *) state->private_data;

	ereport(LOG,
			(errmsg("oba: shutting down after %lld files and %lld refusals",
					(long long) oba->archived, (long long) oba->refused)));

	pfree(oba);
	state->private_data = NULL;
}
```

The shutdown callback is called when the archiver exits and when the library is replaced, and this is where a module flushes whatever it was holding. Ours only reports, which makes the counters readable later.

```console runnable
$ cat Makefile
MODULES = oba
PG_CONFIG = pg_config
PGXS := $(shell $(PG_CONFIG) --pgxs)
include $(PGXS)
```

The makefile is the one from the extension lesson with the extension parts taken out, the same as the hooks lesson used: a module and no script, because there is nothing to create an extension row for.

## Building and installing it

```console runnable
$ make > make.log 2>&1
```

```console runnable
$ grep -c "" make.log
3
```

```console runnable
$ grep -c "^gcc" make.log
2
```

```console runnable
$ grep -i -c "warning" make.log
0
```

Three commands, two of them the compile and the link, and no warnings. The third is the bitcode file.

```console runnable
$ ls -1 oba.bc oba.o oba.so
oba.bc
oba.o
oba.so
```

```console runnable
$ sudo make install > install.log 2>&1
```

```console runnable
$ grep "install -c" install.log
/usr/bin/install -c -m 755  oba.so '/usr/lib/postgresql/18/lib/'
/usr/bin/install -c -m 644 oba.bc '/usr/lib/postgresql/18/lib/bitcode'/oba/./
```

The install puts the library where the server looks and the bitcode beside it. It needs privilege for the same reason the extension lesson's did: the directory belongs to root.

```console runnable
$ stat -c '%a %U:%G %n' /usr/lib/postgresql/18/lib/oba.so
755 root:root /usr/lib/postgresql/18/lib/oba.so
```

## A cluster of our own

The course cluster is not ours to restart, and `archive_mode` cannot be changed any other way. So the lesson runs a cluster of its own.

```console runnable
$ initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
```

```console runnable
$ grep -n "Success" initdb.log
20:Success. You can now start the database server using:
```

```console runnable
$ printf "port = 5481\nunix_socket_directories = '/home/learner/lab/arc/sock'\narchive_mode = on\narchive_library = 'oba'\narchive_timeout = 0\nlogging_collector = off\nlog_line_prefix = ''\n" >> pgd/postgresql.conf
```

```console runnable
$ tail -7 pgd/postgresql.conf
port = 5481
unix_socket_directories = '/home/learner/lab/arc/sock'
archive_mode = on
archive_library = 'oba'
archive_timeout = 0
logging_collector = off
log_line_prefix = ''
```

Seven lines, and four of them matter. Archiving is on. The library is ours, named without a path and without the file extension, exactly as the lesson on hooks named a preloaded module. The timeout is zero, which means the server will not close a segment on a timer, so every switch in this lesson is one we asked for. And the log goes to a file of ours with no prefix, so the lines below are the lines the server wrote.

```console runnable
$ pg_ctl -D pgd -l pg.log start > /dev/null
```

```console runnable
$ Q="psql -w -X -h 127.0.0.1 -p 5481 -d postgres"
```

```console runnable
$ $Q -c "show archive_mode" -c "show archive_library" -c "show archive_timeout" -c "show wal_level"
 archive_mode 
--------------
 on
(1 row)

 archive_library 
-----------------
 oba
(1 row)

 archive_timeout 
-----------------
 0
(1 row)

 wal_level 
-----------
 replica
(1 row)
```

```console runnable
$ $Q -c "select name, setting, context from pg_settings where name in ('archive_mode', 'archive_library', 'archive_command', 'archive_timeout') order by name"
      name       | setting |  context   
-----------------+---------+------------
 archive_command |         | sighup
 archive_library | oba     | sighup
 archive_mode    | on      | postmaster
 archive_timeout | 0       | sighup
(4 rows)
```

The contexts are the whole operational story. Archiving itself is a postmaster setting, so turning it on or off costs a restart. The library, the command and the timeout are reload settings, so the thing that does the archiving can be changed while the server runs. That asymmetry is deliberate: you are allowed to fix a broken archive without a restart.

```console runnable
$ grep -a "oba:" pg.log
LOG:  oba: started, archiving to /home/learner/lab/arc/pgd/../oba_archive
```

The startup callback has already run, before any client connected, and the directory it worked out is a sibling of the data directory.

```console runnable
$ $Q -c "select backend_type, wait_event_type, wait_event from pg_stat_activity where backend_type = 'archiver'"
 backend_type | wait_event_type |  wait_event  
--------------+-----------------+--------------
 archiver     | Activity        | ArchiverMain
(1 row)
```

There is the process. One archiver per cluster, waiting on its own activity event, with no database and no transaction. Everything from here on happens in it.

## Not configured yet

The directory does not exist. Let us make a segment ready anyway.

```console runnable
$ $Q -q -c "create table t (a int)" -c "insert into t select generate_series(1, 2000)"
```

```console runnable
$ $Q -q -tAc "select pg_switch_wal() is not null as switched"
t
```

```console runnable
$ I=0; N=0; while [ "$N" = "0" ] && [ $I -lt 120 ]; do N=$(grep -a -c "not configured" pg.log); I=$((I+1)); sleep 0.5; done
```

```console runnable
$ ls -1 pgd/pg_wal/archive_status
000000010000000000000001.ready
```

The segment is ready. The server has done its part and will not touch it again until somebody says it is archived.

```console runnable
$ grep -a "not configured" pg.log
WARNING:  "archive_mode" enabled, yet archiving is not configured
```

```console runnable
$ grep -a "DETAIL" pg.log
DETAIL:  The directory /home/learner/lab/arc/pgd/../oba_archive does not exist.
```

The warning is the server's. The detail is ours, from the macro in the header, and that pairing is why the macro exists: the server can only say that archiving is not working, and the module is the only thing that knows why.

```console runnable
$ $Q -c "select archived_count, failed_count, last_archived_wal is null as nothing_yet from pg_stat_archiver"
 archived_count | failed_count | nothing_yet 
----------------+--------------+-------------
              0 |            0 | t
(1 row)
```

Nothing archived, nothing failed. A module that is not ready does not count as a failure anywhere.

## Archiving

```console runnable
$ mkdir oba_archive
```

```console runnable
$ $Q -q -c "insert into t select generate_series(1, 2000)" -tAc "select pg_switch_wal() is not null as switched"
t
```

```console runnable
$ I=0; N=0; while [ "$N" != "2" ] && [ $I -lt 120 ]; do N=$($Q -tAc "select archived_count from pg_stat_archiver"); I=$((I+1)); sleep 0.5; done
```

The directory exists and a second segment is ready. A switch wakes the archiver, which is worth knowing: with nothing to wake it the archiver rescans every sixty seconds, so a fix to a broken archive can take a minute to take effect.

```console runnable
$ ls -1 oba_archive
000000010000000000000001
000000010000000000000002
```

```console runnable
$ ls -1 pgd/pg_wal/archive_status | grep -c "ready"
0
```

Both segments, including the one that was ready before the directory existed, and no ready file left.

```console runnable
$ grep -a "oba: archived" pg.log
LOG:  oba: archived 000000010000000000000001, 1 so far this archiver
LOG:  oba: archived 000000010000000000000002, 2 so far this archiver
```

```console runnable
$ $Q -c "select archived_count, failed_count, last_archived_wal from pg_stat_archiver"
 archived_count | failed_count |    last_archived_wal     
----------------+--------------+--------------------------
              2 |            0 | 000000010000000000000002
(1 row)
```

The module's own counter and the server's agree, and the view names the last segment archived. That view is the one to watch in production, and the only one that reports the archiver rather than a backend.

## When a file cannot be written

Take the write permission away from the directory and make another segment ready.

```console runnable
$ chmod 500 oba_archive
```

```console runnable
$ $Q -q -c "insert into t select generate_series(1, 2000)" -tAc "select pg_switch_wal() is not null as switched"
t
```

```console runnable
$ I=0; N=0; while [ "$N" = "0" ] && [ $I -lt 120 ]; do N=$(grep -a -c "failed too many times" pg.log); I=$((I+1)); sleep 0.5; done
```

```console runnable
$ grep -a -c "oba: could not write" pg.log
3
```

```console runnable
$ grep -a "failed too many times" pg.log
WARNING:  archiving write-ahead log file "000000010000000000000003" failed too many times, will try again later
```

Three attempts, and then the server stopped trying for a while. The number is fixed in the server: three failures on one file and the archiver gives up on that round, logs that line and waits. Our three warnings are the ones from the callback, one per attempt, each with the temporary name it could not open.

```console runnable
$ $Q -c "select archived_count, failed_count, last_failed_wal from pg_stat_archiver"
 archived_count | failed_count |     last_failed_wal      
----------------+--------------+--------------------------
              2 |            3 | 000000010000000000000003
(1 row)
```

Every attempt is counted, so three attempts on one file is three failures, and the view remembers which file. A monitor that watches this column is the standard way to find out that an archive has stopped, because nothing else complains: the cluster carries on perfectly well while its archive falls behind.

```console runnable
$ chmod 700 oba_archive
```

```console runnable
$ $Q -q -c "insert into t select generate_series(1, 2000)" -tAc "select pg_switch_wal() is not null as switched"
t
```

```console runnable
$ I=0; N=0; while [ "$N" != "4" ] && [ $I -lt 120 ]; do N=$($Q -tAc "select archived_count from pg_stat_archiver"); I=$((I+1)); sleep 0.5; done
```

```console runnable
$ ls -1 oba_archive | grep -c ""
4
```

```console runnable
$ grep -a -c "oba: archived" pg.log
4
```

```console runnable
$ $Q -c "select archived_count, failed_count from pg_stat_archiver"
 archived_count | failed_count 
----------------+--------------
              4 |            3
(1 row)
```

The segment that failed is archived, the one that woke the archiver after it, and the failure count stays where it was. A failed attempt is history; it is not a state the archiver has to be dug out of.

## Changing the library

The library is a reload setting, so a module can be replaced in a running cluster. The server ships one of these, from the set in the module on [[the-supplied-modules]], so there is something to replace ours with.

```console runnable
$ mkdir basic_archive
```

```console runnable
$ $Q -q -c "alter system set archive_library = 'basic_archive'" -c "alter system set basic_archive.archive_directory = '/home/learner/lab/arc/basic_archive'" -c "select pg_reload_conf()" > /dev/null
```

```console runnable
$ I=0; N=0; while [ "$N" = "0" ] && [ $I -lt 120 ]; do N=$(grep -a -c "restarting archiver" pg.log); I=$((I+1)); sleep 0.5; done
```

```console runnable
$ grep -a "restarting archiver\|oba: shutting down" pg.log
LOG:  restarting archiver process because value of "archive_library" was changed
LOG:  oba: shutting down after 4 files and 1 refusals
```

Both lines are worth reading. The server says why it is restarting the archiver, and our shutdown callback ran first, reporting four files and the one refusal from the section where the directory was missing. There is no way to unload a library, which the hooks lesson said: so the archiver calls the old module's shutdown callback, exits, and the postmaster starts a new archiver that loads the new library.

```console runnable
$ $Q -c "show archive_library" -c "show basic_archive.archive_directory"
 archive_library 
-----------------
 basic_archive
(1 row)

   basic_archive.archive_directory   
-------------------------------------
 /home/learner/lab/arc/basic_archive
(1 row)
```

The supplied module takes its directory from a setting of its own, under its own name, which is what the next lesson is about.

```console runnable
$ $Q -q -c "insert into t select generate_series(1, 2000)" -tAc "select pg_switch_wal() is not null as switched"
t
```

```console runnable
$ I=0; N=0; while [ "$N" != "5" ] && [ $I -lt 120 ]; do N=$($Q -tAc "select archived_count from pg_stat_archiver"); I=$((I+1)); sleep 0.5; done
```

```console runnable
$ ls -1 basic_archive
000000010000000000000005
```

```console runnable
$ ls -1 oba_archive | grep -c ""
4
```

```console runnable
$ $Q -c "select archived_count, failed_count from pg_stat_archiver"
 archived_count | failed_count 
----------------+--------------
              5 |            3
(1 row)
```

The new segment went to the supplied module's directory, ours has not grown, and the counter in the view kept counting through the change, because it belongs to the cluster rather than to the module.

## A library that is not there

```console runnable
$ $Q -q -c "alter system set archive_library = 'nosucharchiver'" -c "select pg_reload_conf()" > /dev/null
```

```console runnable
$ I=0; N=0; while [ "$N" = "0" ] && [ $I -lt 120 ]; do N=$(grep -a -c "could not access file" pg.log); I=$((I+1)); sleep 0.5; done
```

```console runnable
$ grep -a "could not access file" pg.log
FATAL:  could not access file "nosucharchiver": No such file or directory
```

The archiver restarted as before, failed to load the library, and died. That is a fatal error in the archiver, not in the server: no backend saw anything and no client was disconnected.

```console runnable
$ $Q -q -c "insert into t select generate_series(1, 2000)" -tAc "select pg_switch_wal() is not null as switched"
t
```

```console runnable
$ I=0; while [ $I -lt 8 ]; do I=$((I+1)); sleep 0.5; done
```

```console runnable
$ ls -1 pgd/pg_wal/archive_status | grep -c "ready"
1
```

```console runnable
$ $Q -c "select archived_count, failed_count from pg_stat_archiver"
 archived_count | failed_count 
----------------+--------------
              5 |            3
(1 row)
```

Segments pile up as ready files and nothing is archived. This is the failure that matters most, because it is silent from the outside: every client works, every commit succeeds, and the only sign is that count and the log. The archiver is restarted by the postmaster, but not more often than once every ten seconds, so it fails over and over at that rate until somebody fixes the setting.

## The shell command

The other way to archive is the setting that was there before modules existed.

```console runnable
$ mkdir shellarc
```

```console runnable
$ $Q -q -c "alter system set archive_library = ''" -c "alter system set archive_command = 'cp %p /home/learner/lab/arc/shellarc/%f'" -c "select pg_reload_conf()" > /dev/null
```

```console runnable
$ I=0; N=0; while [ "$N" != "6" ] && [ $I -lt 240 ]; do N=$($Q -tAc "select archived_count from pg_stat_archiver"); I=$((I+1)); sleep 0.5; done
```

```console runnable
$ ls -1 shellarc
000000010000000000000006
```

```console runnable
$ $Q -c "show archive_library" -c "show archive_command"
 archive_library 
-----------------
 
(1 row)

             archive_command             
-----------------------------------------
 cp %p /home/learner/lab/arc/shellarc/%f
(1 row)
```

With the library setting empty the shell form takes over, and the backlog drains: the segment that was waiting is copied by the command. The two placeholders are the only interface it has, the path to read and the name to write, and everything else about correctness, the flush and the rename and the refusal to overwrite, is left to whatever you put in the string. That is the argument for a module in one sentence.

They are not alternatives you can leave both set.

```console runnable
$ $Q -q -c "alter system set archive_library = 'oba'" -c "select pg_reload_conf()" > /dev/null
```

```console runnable
$ I=0; N=0; while [ "$N" = "0" ] && [ $I -lt 120 ]; do N=$(grep -a -c "both" pg.log); I=$((I+1)); sleep 0.5; done
```

```console runnable
$ grep -a "both\|Only one of" pg.log
FATAL:  both "archive_command" and "archive_library" set
DETAIL:  Only one of "archive_command", "archive_library" may be set.
```

```console runnable
$ $Q -q -c "insert into t select generate_series(1, 2000)" -tAc "select pg_switch_wal() is not null as switched"
t
```

```console runnable
$ I=0; while [ $I -lt 8 ]; do I=$((I+1)); sleep 0.5; done
```

```console runnable
$ ls -1 pgd/pg_wal/archive_status | grep -c "ready"
1
```

```console runnable
$ $Q -c "select archived_count, failed_count from pg_stat_archiver"
 archived_count | failed_count 
----------------+--------------
              6 |            3
(1 row)
```

The archiver refuses to start at all, with a detail line saying why, and archiving stops dead. A setting that is read at every reload and can kill the process that reads it is worth testing somewhere other than production.

## Back to the module

```console runnable
$ $Q -q -c "alter system reset archive_command" -c "select pg_reload_conf()" > /dev/null
```

```console runnable
$ I=0; N=0; while [ "$N" != "7" ] && [ $I -lt 240 ]; do N=$($Q -tAc "select archived_count from pg_stat_archiver"); I=$((I+1)); sleep 0.5; done
```

```console runnable
$ ls -1 oba_archive | grep -c ""
5
```

```console runnable
$ grep -a -c "oba: started" pg.log
2
```

```console runnable
$ $Q -c "select archived_count, failed_count from pg_stat_archiver"
 archived_count | failed_count 
----------------+--------------
              7 |            3
(1 row)
```

Clearing the command leaves one way to archive and the archiver comes back, loads our library for the second time in this cluster's life, and drains the backlog. It is not instant: the postmaster will not start an archiver more than once every ten seconds, and the one it starts has to read the corrected setting, so half a minute between the fix and the first archived file is normal. That is the wait the loop above is for.

## What MySQL has

There is no archive module interface in MySQL, and nothing in the engine that corresponds to one. What it has instead is the binary log, which is written by the server rather than handed to something else.

```console runnable
$ mysql learner -e "show variables where variable_name in ('log_bin', 'log_bin_basename', 'binlog_expire_logs_seconds', 'max_binlog_size', 'sync_binlog')"
Variable_name	Value
binlog_expire_logs_seconds	2592000
log_bin	ON
log_bin_basename	/var/lib/mysql/binlog
max_binlog_size	104857600
sync_binlog	1
```

```console runnable
$ mysql learner -e "show binary logs" | head -1
Log_name	File_size	Encrypted
```

The log is on, it is written next to the data under a name of its own, each file is capped at a hundred megabytes, every transaction is flushed, and files are kept for thirty days and then dropped by the server itself. That last setting is the real difference. Postgres hands a finished segment to you and forgets it, and what happens to it afterwards is your problem and your choice of destination. This engine keeps its own log on its own disk for its own retention period, and getting a copy somewhere else is a job for a tool outside the server, which reads the files or streams them as a replica would.

So the question this lesson answers does not arise there. There is no callback to write, because there is no point in the pipeline where the server asks anybody what to do with a finished file.

## What SQLite has

```console runnable
$ sqlite3 /var/tmp/arc3.db "pragma journal_mode = wal" "create table t (a int)" "insert into t values (1), (2), (3)" "pragma wal_autocheckpoint"
wal
1000
```

```console runnable
$ sqlite3 /var/tmp/arc3.db "pragma wal_checkpoint(truncate)"
0|0|0
```

```console runnable
$ sqlite3 /var/tmp/arc3.db ".backup /var/tmp/arc3-copy.db" "select count(*) as rows_here from t"
3
```

```console runnable
$ sqlite3 /var/tmp/arc3-copy.db "select count(*) as in_the_copy from t"
3
```

A write ahead log here is a file beside the database, and checkpointing moves its contents into the database and is done by whichever connection notices that the log has passed a thousand pages. There is no process to archive from and nothing to hand a finished file to, because the log is not a sequence of segments: it is one file that is reused.

What stands in for an archive is copying the database, and the engine has one command for it that takes a consistent copy while other connections write. That is the whole of continuous archiving in this engine: no segments, no status files, no retention, one file in and one file out.

## Clearing up

```console runnable
$ pg_ctl -D pgd -m fast stop > /dev/null
```

```console runnable
$ grep -a "oba: shutting down" pg.log | tail -1
LOG:  oba: shutting down after 2 files and 0 refusals
```

The last shutdown callback ran on the way out, with its own count, because a clean stop gives every module a chance to finish.

```console runnable
$ sudo make uninstall > /dev/null 2>&1
```

```console runnable
$ ls -1 /usr/lib/postgresql/18/lib/oba.so
ls: cannot access '/usr/lib/postgresql/18/lib/oba.so': No such file or directory
```

```console runnable
$ I=0; N=0; while [ "$N" != "9" ] && [ $I -lt 60 ]; do N=$(pgrep -c -x postgres); I=$((I+1)); sleep 0.5; done
```

```console runnable
$ pgrep -c -x postgres
9
```

```console runnable
$ ls -1 /dev/shm | grep -c ""
2
```

The library is gone from the directory the server reads, the cluster of our own is stopped, and the course cluster has its nine processes and two shared memory segments, untouched by any of this.

## What to remember

A cluster with archiving on marks a segment ready and stops there. One process, the archiver, picks it up, and what it does is either a shell command or a library you wrote.

An archive module is a shared library that exports one function. The server looks that symbol up by name and keeps the structure of callbacks it returns.

There are four callbacks and only the one that archives a file is required. The others run once at load, once before each round, and once at shutdown.

A false return from the check callback means not ready, and the archiver waits. A false return from the file callback means it tried and failed, and the segment stays ready for another attempt.

A true return from the file callback is a promise that the file is durably stored, so the flush belongs before the return and the rename after the flush.

Three failed attempts on one file end the round with a warning and a pause. Every attempt is counted in the statistics view, which is the only place an archive falling behind shows up.

The library is a reload setting, so a module can be replaced in a running cluster: the old module's shutdown callback runs, the archiver exits, and a new one loads the new library.

A library that cannot be loaded kills the archiver, over and over, while every client carries on as if nothing were wrong.

The shell command and the library are the same interface underneath, which is why setting both is refused, and why the module is the only one of the two that can promise anything about durability.
```quiz
id: q-arc-module
question: What makes a shared library an archive module?
options:
  - text: It exports a function with the name the server looks up, which returns a structure of callbacks
    correct: true
    explain: The archiver loads the library named by archive_library, looks up that one symbol, calls it, and keeps the structure it returns. There is no registration call and no catalogue row.
  - text: A row in a catalogue that names the library and the callbacks
    why: Nothing about an archive module is recorded in a catalogue. The setting names the library and the symbol name is built into the server.
  - text: A call to a registration function from the module's entry point
    why: That is how a background worker is registered. An archive module only has to return the structure from its exported function.
  - text: Writing function pointers into variables the server already reads
    why: That is how a hook is installed. An archive module hands its pointers back in a structure instead.
```
```quiz
id: q-arc-required
question: Which of the four callbacks must a module define?
options:
  - text: Only the one that archives a file
    correct: true
    explain: The header says so in a comment. The other three are optional, and a module that needs no state or no readiness check can leave them null.
  - text: All four, or the server refuses to load the library
    why: Three of them are optional. The server only insists on the one that does the work.
  - text: The startup callback and the file callback
    why: A module with no state has nothing for a startup callback to do, and the server does not require one.
  - text: The file callback and the shutdown callback
    why: The shutdown callback is optional too. A module that holds nothing has nothing to flush.
```
```quiz
id: q-arc-check
question: What does a false return from the check callback mean?
options:
  - text: Not ready, so the archiver waits and asks again without counting a failure
    correct: true
    explain: It is the way a module says that its destination is not there yet. The server reports that archiving is not configured, with whatever detail the module set, and nothing is counted as failed.
  - text: The file could not be archived, so the attempt is counted as a failure
    why: That is what a false return from the file callback means. The check callback runs before any file is attempted.
  - text: Archiving should be turned off until somebody turns it back on
    why: Nothing is turned off. The archiver keeps asking, so a destination that appears later is picked up on its own.
  - text: The archiver should exit and be restarted
    why: A false return is an ordinary answer. The archiver only exits when it cannot load its library or when the settings are contradictory.
```
```quiz
id: q-arc-true
question: What does a true return from the file callback promise?
options:
  - text: That the file is durably stored, so the server may recycle the segment
    correct: true
    explain: It is the only promise in the interface, and it is why the flush belongs before the return and the rename after the flush. A true return on a file that is only in the page cache is how an archive ends up with a hole in it.
  - text: That the file was copied somewhere, and the server will check later
    why: The server never checks. The return value is the whole of what it knows about the copy.
  - text: That the module will finish the copy before the archiver exits
    why: There is no later. The segment can be recycled as soon as the callback returns true.
  - text: That the file was copied and the original deleted
    why: The original belongs to the server, and a module must not touch it. Recycling the segment is the server's business.
```
```quiz
id: q-arc-retry
question: What happens after three failed attempts on one segment?
options:
  - text: The archiver logs that it failed too many times, stops for now, and tries again later
    correct: true
    explain: Three is fixed in the server. The round ends, the warning is written, and the segment stays ready, so the next round picks it up again.
  - text: The segment is given up on and the server recycles it
    why: A segment is never recycled until something says it is archived. Giving up on it would be losing it.
  - text: The archiver exits and the postmaster starts a new one
    why: A failed attempt is not fatal. The archiver carries on and the module is asked again.
  - text: Archiving is turned off until an administrator turns it back on
    why: Nothing is turned off. The only sign is the warning and the failure count.
```
```quiz
id: q-arc-stats
question: Where does an archive that has stopped working show up?
options:
  - text: In the archiver's statistics view, as a failure count and the name of the last segment that failed
    correct: true
    explain: Every attempt is counted there, which is why that view is the one to monitor. Nothing else complains, and the cluster works perfectly well while its archive falls behind.
  - text: As an error in the session that wrote the transaction
    why: No client is involved in archiving. A commit succeeds whether or not its segment is ever archived.
  - text: As a refusal of the next write, once enough segments are waiting
    why: Writes carry on. The log directory grows instead, which is its own kind of trouble, but no statement is refused.
  - text: In the archiver's exit status, read by the postmaster
    why: The archiver does not exit over a failed file. The counters and the log are the only record.
```
```quiz
id: q-arc-swap
question: What happens when archive_library is changed and the configuration is reloaded?
options:
  - text: The old module's shutdown callback runs, the archiver exits, and a new archiver loads the new library
    correct: true
    explain: There is no way to unload a library, so the process has to go. The server writes a line saying why it is restarting the archiver.
  - text: The new library is loaded beside the old one and both are called
    why: One module archives at a time. The setting names one library.
  - text: Nothing until the cluster is restarted
    why: The library is a reload setting. Only archive_mode needs a restart.
  - text: The archiver keeps the old library and logs a warning
    why: The change is applied. The archiver cannot swap a library inside itself, so it exits and lets a fresh process load the new one.
```
```quiz
id: q-arc-missing
question: What does a library named in archive_library that does not exist do?
options:
  - text: The archiver dies with a fatal error, segments pile up as ready files, and no client sees anything wrong
    correct: true
    explain: It is the quietest serious failure in this part of the server. Every commit succeeds, the log directory grows, and only the log and the statistics view say so.
  - text: The cluster refuses to start
    why: That is what a missing library in shared_preload_libraries does. An archive library is loaded by the archiver, long after the server is up.
  - text: The server falls back to the shell command
    why: There is no fallback. If the library cannot be loaded, nothing is archived.
  - text: Connections are refused until the setting is fixed
    why: Nothing about a backend depends on the archive library. Only the archiver loads it.
```
```quiz
id: q-arc-mysql
question: What does MySQL have in place of an archive module?
options:
  - text: The binary log, which the server writes itself and drops on its own retention period
    correct: true
    explain: There is no point in the pipeline where the server asks anybody what to do with a finished file, so there is nothing to write a callback for. Getting a copy elsewhere is a job for a tool outside the server.
  - text: An archive plugin interface with the same four callbacks
    why: There is no such plugin kind. The engine's plugin interfaces do not include anything on this path.
  - text: A shell command run per log file, like the older Postgres setting
    why: Nothing in the engine runs a command when a log file is finished. The files are simply kept for their retention period.
  - text: Nothing at all, because the engine has no write ahead log
    why: It has two logs, and the binary log is the one that records changes for replication and recovery.
```

```task
id: p-arc-module
title: "An archive module of your own"
folder: /home/learner/lab/arc-t1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/arc-t1
  cd /home/learner/lab/arc-t1
  rm -f interface.txt module.txt build.txt cluster.txt
  rm -f oba.c Makefile make.log install.log initdb.log pg.log oba.so oba.o oba.bc
  if [ -d pgd ]; then pg_ctl -D pgd -m fast stop > /dev/null 2>&1; fi
  rm -rf pgd sock oba_archive basic_archive shellarc
  mkdir -p sock
  sudo rm -f /usr/lib/postgresql/18/lib/oba.so
  sudo rm -rf /usr/lib/postgresql/18/lib/bitcode/oba
  cat > oba.c <<'OBAC'
  #include "postgres.h"

  #include <fcntl.h>
  #include <sys/stat.h>
  #include <unistd.h>

  #include "archive/archive_module.h"
  #include "fmgr.h"
  #include "miscadmin.h"
  #include "storage/fd.h"

  PG_MODULE_MAGIC;

  /*
   * What this module keeps between calls. One of these is allocated in the
   * startup callback and handed back to every other callback.
   */
  typedef struct ObaState
  {
  	char		directory[MAXPGPATH];
  	int64		archived;
  	int64		refused;
  } ObaState;

  static void oba_startup(ArchiveModuleState *state);
  static bool oba_check_configured(ArchiveModuleState *state);
  static bool oba_archive_file(ArchiveModuleState *state,
  							 const char *file, const char *path);
  static void oba_shutdown(ArchiveModuleState *state);

  static const ArchiveModuleCallbacks oba_callbacks = {
  	.startup_cb = oba_startup,
  	.check_configured_cb = oba_check_configured,
  	.archive_file_cb = oba_archive_file,
  	.shutdown_cb = oba_shutdown,
  };

  /*
   * The one symbol the server looks up in an archive library.
   */
  const ArchiveModuleCallbacks *
  _PG_archive_module_init(void)
  {
  	return &oba_callbacks;
  }

  /*
   * Called once, in the archiver process, after the library is loaded.
   * A real module would take its directory from a setting of its own; this
   * one derives it from the data directory so that the lab needs no setting.
   */
  static void
  oba_startup(ArchiveModuleState *state)
  {
  	ObaState   *oba = palloc0(sizeof(ObaState));

  	snprintf(oba->directory, MAXPGPATH, "%s/../oba_archive", DataDir);
  	state->private_data = oba;

  	ereport(LOG,
  			(errmsg("oba: started, archiving to %s", oba->directory)));
  }

  /*
   * Called before each attempt. False means not ready, and the archiver waits
   * rather than treating it as a failure.
   */
  static bool
  oba_check_configured(ArchiveModuleState *state)
  {
  	ObaState   *oba = (ObaState *) state->private_data;
  	struct stat st;

  	if (stat(oba->directory, &st) == 0 && S_ISDIR(st.st_mode))
  		return true;

  	oba->refused++;
  	arch_module_check_errdetail("The directory %s does not exist.",
  								oba->directory);
  	return false;
  }

  /*
   * Called once per file. True means the file is durably stored and the server
   * may recycle it. False means try again later.
   */
  static bool
  oba_archive_file(ArchiveModuleState *state, const char *file, const char *path)
  {
  	ObaState   *oba = (ObaState *) state->private_data;
  	char		dest[MAXPGPATH];
  	char		temp[MAXPGPATH];
  	char		buf[8192];
  	int			src_fd;
  	int			dst_fd;
  	ssize_t		got;

  	snprintf(dest, MAXPGPATH, "%s/%s", oba->directory, file);
  	snprintf(temp, MAXPGPATH, "%s/%s.oba_tmp", oba->directory, file);

  	src_fd = open(path, O_RDONLY | PG_BINARY);
  	if (src_fd < 0)
  	{
  		ereport(WARNING,
  				(errcode_for_file_access(),
  				 errmsg("oba: could not read %s", path)));
  		return false;
  	}

  	dst_fd = open(temp, O_WRONLY | O_CREAT | O_TRUNC | PG_BINARY, 0600);
  	if (dst_fd < 0)
  	{
  		ereport(WARNING,
  				(errcode_for_file_access(),
  				 errmsg("oba: could not write %s", temp)));
  		close(src_fd);
  		return false;
  	}

  	while ((got = read(src_fd, buf, sizeof(buf))) > 0)
  	{
  		if (write(dst_fd, buf, got) != got)
  		{
  			ereport(WARNING,
  					(errcode_for_file_access(),
  					 errmsg("oba: short write to %s", temp)));
  			close(src_fd);
  			close(dst_fd);
  			return false;
  		}
  	}

  	close(src_fd);

  	if (pg_fsync(dst_fd) != 0 || close(dst_fd) != 0)
  	{
  		ereport(WARNING,
  				(errcode_for_file_access(),
  				 errmsg("oba: could not flush %s", temp)));
  		return false;
  	}

  	if (rename(temp, dest) != 0)
  	{
  		ereport(WARNING,
  				(errcode_for_file_access(),
  				 errmsg("oba: could not rename %s", temp)));
  		return false;
  	}

  	oba->archived++;

  	ereport(LOG,
  			(errmsg("oba: archived %s, %lld so far this archiver",
  					file, (long long) oba->archived)));

  	return true;
  }

  /*
   * Called when the archiver is shutting down or the library is replaced.
   */
  static void
  oba_shutdown(ArchiveModuleState *state)
  {
  	ObaState   *oba = (ObaState *) state->private_data;

  	ereport(LOG,
  			(errmsg("oba: shutting down after %lld files and %lld refusals",
  					(long long) oba->archived, (long long) oba->refused)));

  	pfree(oba);
  	state->private_data = NULL;
  }
  OBAC
  cat > Makefile <<'OBAMK'
  MODULES = oba
  PG_CONFIG = pg_config
  PGXS := $(shell $(PG_CONFIG) --pgxs)
  include $(PGXS)
  OBAMK
goal: |
  The lab folder holds the archive module from the lesson and its makefile. Read the headers the interface is declared in, build and install the library, and start a cluster of your own that archives through it.

  1. `interface.txt` -- the line count of archive_module.h, the four callback types with their line numbers, the four fields of the structure, the line that exports the one symbol the server looks up, the line count of shell_archive.h with the function it declares, and the three constants that say what a segment name may look like
  2. `module.txt` -- the line count of the module, its state structure, the structure of callbacks it hands back, the first line of every callback and of the exported function, how many reports it can write, and the two lines that make a true return honest
  3. `build.txt` -- how many commands make ran, the three files it produced, how many files the install put in place, and the mode and owner of the library
  4. `cluster.txt` -- how many of the four archiving settings the server has, each of them with its value and context, the archiver in the activity view with its wait event, how many lines the module wrote to the log, and the line the startup callback wrote with the lab path masked
hints:
  - 'Both headers are under the directory pg_config --includedir-server prints, in archive, and the third one is in postmaster.'
  - 'A cluster of your own needs a port, a socket directory you can write to, archiving on, the library in archive_library, and a log file with no prefix.'
  - 'The install needs privilege because the library directory belongs to root, and the same is true of the uninstall at the end.'
  - 'The lab path is in the line the startup callback wrote, so put sed between the grep and the file.'
solution: |
  cd /home/learner/lab/arc-t1
  rm -f interface.txt module.txt build.txt cluster.txt
  H=$(pg_config --includedir-server)
  grep -c "" $H/archive/archive_module.h > interface.txt
  grep -n "^typedef .*CB) (Archive" $H/archive/archive_module.h >> interface.txt
  grep -n "_cb;" $H/archive/archive_module.h >> interface.txt
  grep -n "^extern PGDLLEXPORT" $H/archive/archive_module.h >> interface.txt
  grep -c "" $H/archive/shell_archive.h >> interface.txt
  grep -n "shell_archive_init" $H/archive/shell_archive.h >> interface.txt
  grep -n "XFN_CHARS" $H/postmaster/pgarch.h | tail -3 >> interface.txt
  grep -c "" oba.c > module.txt
  sed -n '18,23p' oba.c >> module.txt
  sed -n '31,36p' oba.c >> module.txt
  grep -n "^oba_startup\|^oba_check_configured\|^oba_archive_file\|^oba_shutdown\|^_PG_archive_module_init" oba.c >> module.txt
  grep -c "ereport" oba.c >> module.txt
  grep -n "pg_fsync\|rename(temp, dest)" oba.c >> module.txt
  make > make.log 2>&1
  grep -c "" make.log > build.txt
  ls -1 oba.bc oba.o oba.so >> build.txt
  sudo make install > install.log 2>&1
  grep -c "install -c" install.log >> build.txt
  stat -c '%a %U:%G %n' /usr/lib/postgresql/18/lib/oba.so >> build.txt
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf "port = 5482\nunix_socket_directories = '/home/learner/lab/arc-t1/sock'\narchive_mode = on\narchive_library = 'oba'\narchive_timeout = 0\nlogging_collector = off\nlog_line_prefix = ''\n" >> pgd/postgresql.conf
  pg_ctl -D pgd -l pg.log start > /dev/null
  Q="psql -w -X -h 127.0.0.1 -p 5482 -d postgres"
  $Q -tAc "select count(*) as four_settings from pg_settings where name in ('archive_mode', 'archive_library', 'archive_command', 'archive_timeout')" > cluster.txt
  $Q -c "select name, setting, context from pg_settings where name in ('archive_mode', 'archive_library', 'archive_command', 'archive_timeout') order by name" >> cluster.txt
  $Q -c "select backend_type, wait_event_type, wait_event from pg_stat_activity where backend_type = 'archiver'" >> cluster.txt
  grep -a -c "oba:" pg.log >> cluster.txt
  grep -a "oba: started" pg.log | sed -E "s|/home/learner/lab/arc-t1|<the lab>|" >> cluster.txt
  pg_ctl -D pgd -m fast stop > /dev/null
  sudo make uninstall > /dev/null 2>&1
checks:
  - name: "the interface"
    run: cd /home/learner/lab/arc-t1 && test -s interface.txt && cat interface.txt
    expect: |
      67
      38:typedef void (*ArchiveStartupCB) (ArchiveModuleState *state);
      39:typedef bool (*ArchiveCheckConfiguredCB) (ArchiveModuleState *state);
      40:typedef bool (*ArchiveFileCB) (ArchiveModuleState *state, const char *file, const char *path);
      41:typedef void (*ArchiveShutdownCB) (ArchiveModuleState *state);
      45:	ArchiveStartupCB startup_cb;
      46:	ArchiveCheckConfiguredCB check_configured_cb;
      47:	ArchiveFileCB archive_file_cb;
      48:	ArchiveShutdownCB shutdown_cb;
      57:extern PGDLLEXPORT const ArchiveModuleCallbacks *_PG_archive_module_init(void);
      24
      22:extern const ArchiveModuleCallbacks *shell_archive_init(void);
      25:#define MIN_XFN_CHARS	16
      26:#define MAX_XFN_CHARS	40
      27:#define VALID_XFN_CHARS "0123456789ABCDEF.history.backup.partial"
  - name: "the module"
    run: cd /home/learner/lab/arc-t1 && test -s module.txt && cat module.txt
    expect: |
      174
      typedef struct ObaState
      {
      	char		directory[MAXPGPATH];
      	int64		archived;
      	int64		refused;
      } ObaState;
      static const ArchiveModuleCallbacks oba_callbacks = {
      	.startup_cb = oba_startup,
      	.check_configured_cb = oba_check_configured,
      	.archive_file_cb = oba_archive_file,
      	.shutdown_cb = oba_shutdown,
      };
      42:_PG_archive_module_init(void)
      53:oba_startup(ArchiveModuleState *state)
      69:oba_check_configured(ArchiveModuleState *state)
      88:oba_archive_file(ArchiveModuleState *state, const char *file, const char *path)
      164:oba_shutdown(ArchiveModuleState *state)
      8
      135:	if (pg_fsync(dst_fd) != 0 || close(dst_fd) != 0)
      143:	if (rename(temp, dest) != 0)
  - name: "the build"
    run: cd /home/learner/lab/arc-t1 && test -s build.txt && cat build.txt
    expect: |
      3
      oba.bc
      oba.o
      oba.so
      2
      755 root:root /usr/lib/postgresql/18/lib/oba.so
  - name: "the cluster"
    run: cd /home/learner/lab/arc-t1 && test -s cluster.txt && cat cluster.txt
    expect: |
      4
            name       | setting |  context   
      -----------------+---------+------------
       archive_command |         | sighup
       archive_library | oba     | sighup
       archive_mode    | on      | postmaster
       archive_timeout | 0       | sighup
      (4 rows)

       backend_type | wait_event_type |  wait_event  
      --------------+-----------------+--------------
       archiver     | Activity        | ArchiverMain
      (1 row)

      1
      LOG:  oba: started, archiving to <the lab>/pgd/../oba_archive
```

```task
id: p-arc-archiving
title: "Waiting, archiving, failing"
folder: /home/learner/lab/arc-t2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/arc-t2
  cd /home/learner/lab/arc-t2
  rm -f waiting.txt archiving.txt failing.txt recovered.txt
  rm -f oba.c Makefile make.log install.log initdb.log pg.log oba.so oba.o oba.bc
  if [ -d pgd ]; then pg_ctl -D pgd -m fast stop > /dev/null 2>&1; fi
  rm -rf pgd sock oba_archive basic_archive shellarc
  mkdir -p sock
  sudo rm -f /usr/lib/postgresql/18/lib/oba.so
  sudo rm -rf /usr/lib/postgresql/18/lib/bitcode/oba
  cat > oba.c <<'OBAC'
  #include "postgres.h"

  #include <fcntl.h>
  #include <sys/stat.h>
  #include <unistd.h>

  #include "archive/archive_module.h"
  #include "fmgr.h"
  #include "miscadmin.h"
  #include "storage/fd.h"

  PG_MODULE_MAGIC;

  /*
   * What this module keeps between calls. One of these is allocated in the
   * startup callback and handed back to every other callback.
   */
  typedef struct ObaState
  {
  	char		directory[MAXPGPATH];
  	int64		archived;
  	int64		refused;
  } ObaState;

  static void oba_startup(ArchiveModuleState *state);
  static bool oba_check_configured(ArchiveModuleState *state);
  static bool oba_archive_file(ArchiveModuleState *state,
  							 const char *file, const char *path);
  static void oba_shutdown(ArchiveModuleState *state);

  static const ArchiveModuleCallbacks oba_callbacks = {
  	.startup_cb = oba_startup,
  	.check_configured_cb = oba_check_configured,
  	.archive_file_cb = oba_archive_file,
  	.shutdown_cb = oba_shutdown,
  };

  /*
   * The one symbol the server looks up in an archive library.
   */
  const ArchiveModuleCallbacks *
  _PG_archive_module_init(void)
  {
  	return &oba_callbacks;
  }

  /*
   * Called once, in the archiver process, after the library is loaded.
   * A real module would take its directory from a setting of its own; this
   * one derives it from the data directory so that the lab needs no setting.
   */
  static void
  oba_startup(ArchiveModuleState *state)
  {
  	ObaState   *oba = palloc0(sizeof(ObaState));

  	snprintf(oba->directory, MAXPGPATH, "%s/../oba_archive", DataDir);
  	state->private_data = oba;

  	ereport(LOG,
  			(errmsg("oba: started, archiving to %s", oba->directory)));
  }

  /*
   * Called before each attempt. False means not ready, and the archiver waits
   * rather than treating it as a failure.
   */
  static bool
  oba_check_configured(ArchiveModuleState *state)
  {
  	ObaState   *oba = (ObaState *) state->private_data;
  	struct stat st;

  	if (stat(oba->directory, &st) == 0 && S_ISDIR(st.st_mode))
  		return true;

  	oba->refused++;
  	arch_module_check_errdetail("The directory %s does not exist.",
  								oba->directory);
  	return false;
  }

  /*
   * Called once per file. True means the file is durably stored and the server
   * may recycle it. False means try again later.
   */
  static bool
  oba_archive_file(ArchiveModuleState *state, const char *file, const char *path)
  {
  	ObaState   *oba = (ObaState *) state->private_data;
  	char		dest[MAXPGPATH];
  	char		temp[MAXPGPATH];
  	char		buf[8192];
  	int			src_fd;
  	int			dst_fd;
  	ssize_t		got;

  	snprintf(dest, MAXPGPATH, "%s/%s", oba->directory, file);
  	snprintf(temp, MAXPGPATH, "%s/%s.oba_tmp", oba->directory, file);

  	src_fd = open(path, O_RDONLY | PG_BINARY);
  	if (src_fd < 0)
  	{
  		ereport(WARNING,
  				(errcode_for_file_access(),
  				 errmsg("oba: could not read %s", path)));
  		return false;
  	}

  	dst_fd = open(temp, O_WRONLY | O_CREAT | O_TRUNC | PG_BINARY, 0600);
  	if (dst_fd < 0)
  	{
  		ereport(WARNING,
  				(errcode_for_file_access(),
  				 errmsg("oba: could not write %s", temp)));
  		close(src_fd);
  		return false;
  	}

  	while ((got = read(src_fd, buf, sizeof(buf))) > 0)
  	{
  		if (write(dst_fd, buf, got) != got)
  		{
  			ereport(WARNING,
  					(errcode_for_file_access(),
  					 errmsg("oba: short write to %s", temp)));
  			close(src_fd);
  			close(dst_fd);
  			return false;
  		}
  	}

  	close(src_fd);

  	if (pg_fsync(dst_fd) != 0 || close(dst_fd) != 0)
  	{
  		ereport(WARNING,
  				(errcode_for_file_access(),
  				 errmsg("oba: could not flush %s", temp)));
  		return false;
  	}

  	if (rename(temp, dest) != 0)
  	{
  		ereport(WARNING,
  				(errcode_for_file_access(),
  				 errmsg("oba: could not rename %s", temp)));
  		return false;
  	}

  	oba->archived++;

  	ereport(LOG,
  			(errmsg("oba: archived %s, %lld so far this archiver",
  					file, (long long) oba->archived)));

  	return true;
  }

  /*
   * Called when the archiver is shutting down or the library is replaced.
   */
  static void
  oba_shutdown(ArchiveModuleState *state)
  {
  	ObaState   *oba = (ObaState *) state->private_data;

  	ereport(LOG,
  			(errmsg("oba: shutting down after %lld files and %lld refusals",
  					(long long) oba->archived, (long long) oba->refused)));

  	pfree(oba);
  	state->private_data = NULL;
  }
  OBAC
  cat > Makefile <<'OBAMK'
  MODULES = oba
  PG_CONFIG = pg_config
  PGXS := $(shell $(PG_CONFIG) --pgxs)
  include $(PGXS)
  OBAMK
goal: |
  The same module and a cluster of your own again, this time for what the two callbacks that return a boolean actually do. Make a segment ready before the directory exists, make the directory, take the write permission away, and give it back.

  1. `waiting.txt` -- the status file left behind with the directory missing, the server's warning, the detail the module added with the lab path masked, and the statistics row that says nothing has been archived and nothing has failed
  2. `archiving.txt` -- the files in the archive once the directory exists, how many status files are left, the lines the module wrote, and the statistics row with the last segment archived
  3. `failing.txt` -- how many warnings the module wrote with the directory unwritable, the line the server wrote when it gave up, and the statistics row with the failure count and the segment that failed
  4. `recovered.txt` -- how many files are in the archive once the permission is back, how many lines the module wrote, the statistics row, and the line the shutdown callback wrote when the cluster stopped
hints:
  - 'A switch of the write ahead log is pg_switch_wal, and it needs something written since the last one to have anything to close.'
  - 'The archive directory is a sibling of the data directory, which is what the startup callback worked out.'
  - 'Three failures on one file end the round, so wait for the line that says so rather than for a fixed time.'
  - 'Waiting for a count to reach a number is a poll on pg_stat_archiver, not a sleep.'
solution: |
  cd /home/learner/lab/arc-t2
  rm -f waiting.txt archiving.txt failing.txt recovered.txt
  make > make.log 2>&1
  sudo make install > install.log 2>&1
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf "port = 5483\nunix_socket_directories = '/home/learner/lab/arc-t2/sock'\narchive_mode = on\narchive_library = 'oba'\narchive_timeout = 0\nlogging_collector = off\nlog_line_prefix = ''\n" >> pgd/postgresql.conf
  pg_ctl -D pgd -l pg.log start > /dev/null
  Q="psql -w -X -h 127.0.0.1 -p 5483 -d postgres"
  $Q -q -c "create table t (a int)" -c "insert into t select generate_series(1, 2000)"
  $Q -q -tAc "select pg_switch_wal() is not null as switched" > /dev/null
  I=0; N=0; while [ "$N" = "0" ] && [ $I -lt 120 ]; do N=$(grep -a -c "not configured" pg.log); I=$((I+1)); sleep 0.5; done
  ls -1 pgd/pg_wal/archive_status > waiting.txt
  grep -a "not configured" pg.log >> waiting.txt
  grep -a "DETAIL" pg.log | sed -E "s|/home/learner/lab/arc-t2|<the lab>|" >> waiting.txt
  $Q -c "select archived_count, failed_count, last_archived_wal is null as nothing_yet from pg_stat_archiver" >> waiting.txt
  mkdir oba_archive
  $Q -q -c "insert into t select generate_series(1, 2000)" -tAc "select pg_switch_wal() is not null as switched" > /dev/null
  I=0; N=0; while [ "$N" != "2" ] && [ $I -lt 120 ]; do N=$($Q -tAc "select archived_count from pg_stat_archiver"); I=$((I+1)); sleep 0.5; done
  ls -1 oba_archive > archiving.txt
  ls -1 pgd/pg_wal/archive_status | grep -c "ready" >> archiving.txt
  grep -a "oba: archived" pg.log >> archiving.txt
  $Q -c "select archived_count, failed_count, last_archived_wal from pg_stat_archiver" >> archiving.txt
  chmod 500 oba_archive
  $Q -q -c "insert into t select generate_series(1, 2000)" -tAc "select pg_switch_wal() is not null as switched" > /dev/null
  I=0; N=0; while [ "$N" = "0" ] && [ $I -lt 120 ]; do N=$(grep -a -c "failed too many times" pg.log); I=$((I+1)); sleep 0.5; done
  grep -a -c "oba: could not write" pg.log > failing.txt
  grep -a "failed too many times" pg.log >> failing.txt
  $Q -c "select archived_count, failed_count, last_failed_wal from pg_stat_archiver" >> failing.txt
  chmod 700 oba_archive
  $Q -q -c "insert into t select generate_series(1, 2000)" -tAc "select pg_switch_wal() is not null as switched" > /dev/null
  I=0; N=0; while [ "$N" != "4" ] && [ $I -lt 120 ]; do N=$($Q -tAc "select archived_count from pg_stat_archiver"); I=$((I+1)); sleep 0.5; done
  ls -1 oba_archive | grep -c "" > recovered.txt
  grep -a -c "oba: archived" pg.log >> recovered.txt
  $Q -c "select archived_count, failed_count from pg_stat_archiver" >> recovered.txt
  pg_ctl -D pgd -m fast stop > /dev/null
  grep -a "oba: shutting down" pg.log | tail -1 >> recovered.txt
  sudo make uninstall > /dev/null 2>&1
checks:
  - name: "waiting"
    run: cd /home/learner/lab/arc-t2 && test -s waiting.txt && cat waiting.txt
    expect: |
      000000010000000000000001.ready
      WARNING:  "archive_mode" enabled, yet archiving is not configured
      DETAIL:  The directory <the lab>/pgd/../oba_archive does not exist.
       archived_count | failed_count | nothing_yet 
      ----------------+--------------+-------------
                    0 |            0 | t
      (1 row)
  - name: "archiving"
    run: cd /home/learner/lab/arc-t2 && test -s archiving.txt && cat archiving.txt
    expect: |
      000000010000000000000001
      000000010000000000000002
      0
      LOG:  oba: archived 000000010000000000000001, 1 so far this archiver
      LOG:  oba: archived 000000010000000000000002, 2 so far this archiver
       archived_count | failed_count |    last_archived_wal     
      ----------------+--------------+--------------------------
                    2 |            0 | 000000010000000000000002
      (1 row)
  - name: "failing"
    run: cd /home/learner/lab/arc-t2 && test -s failing.txt && cat failing.txt
    expect: |
      3
      WARNING:  archiving write-ahead log file "000000010000000000000003" failed too many times, will try again later
       archived_count | failed_count |     last_failed_wal      
      ----------------+--------------+--------------------------
                    2 |            3 | 000000010000000000000003
      (1 row)
  - name: "recovered"
    run: cd /home/learner/lab/arc-t2 && test -s recovered.txt && cat recovered.txt
    expect: |
      4
      4
       archived_count | failed_count 
      ----------------+--------------
                    4 |            3
      (1 row)

      LOG:  oba: shutting down after 4 files and 1 refusals
```

```task
id: p-arc-swap
title: "Swapping the library, and the other engines"
folder: /home/learner/lab/arc-t3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/arc-t3
  cd /home/learner/lab/arc-t3
  rm -f swapped.txt broken.txt others.txt gone.txt
  rm -f oba.c Makefile make.log install.log initdb.log pg.log oba.so oba.o oba.bc
  if [ -d pgd ]; then pg_ctl -D pgd -m fast stop > /dev/null 2>&1; fi
  rm -rf pgd sock oba_archive basic_archive shellarc
  mkdir -p sock
  sudo rm -f /usr/lib/postgresql/18/lib/oba.so
  sudo rm -rf /usr/lib/postgresql/18/lib/bitcode/oba
  rm -f /var/tmp/arc-t3.db /var/tmp/arc-t3-copy.db /var/tmp/arc-t3.db-wal /var/tmp/arc-t3.db-shm
  cat > oba.c <<'OBAC'
  #include "postgres.h"

  #include <fcntl.h>
  #include <sys/stat.h>
  #include <unistd.h>

  #include "archive/archive_module.h"
  #include "fmgr.h"
  #include "miscadmin.h"
  #include "storage/fd.h"

  PG_MODULE_MAGIC;

  /*
   * What this module keeps between calls. One of these is allocated in the
   * startup callback and handed back to every other callback.
   */
  typedef struct ObaState
  {
  	char		directory[MAXPGPATH];
  	int64		archived;
  	int64		refused;
  } ObaState;

  static void oba_startup(ArchiveModuleState *state);
  static bool oba_check_configured(ArchiveModuleState *state);
  static bool oba_archive_file(ArchiveModuleState *state,
  							 const char *file, const char *path);
  static void oba_shutdown(ArchiveModuleState *state);

  static const ArchiveModuleCallbacks oba_callbacks = {
  	.startup_cb = oba_startup,
  	.check_configured_cb = oba_check_configured,
  	.archive_file_cb = oba_archive_file,
  	.shutdown_cb = oba_shutdown,
  };

  /*
   * The one symbol the server looks up in an archive library.
   */
  const ArchiveModuleCallbacks *
  _PG_archive_module_init(void)
  {
  	return &oba_callbacks;
  }

  /*
   * Called once, in the archiver process, after the library is loaded.
   * A real module would take its directory from a setting of its own; this
   * one derives it from the data directory so that the lab needs no setting.
   */
  static void
  oba_startup(ArchiveModuleState *state)
  {
  	ObaState   *oba = palloc0(sizeof(ObaState));

  	snprintf(oba->directory, MAXPGPATH, "%s/../oba_archive", DataDir);
  	state->private_data = oba;

  	ereport(LOG,
  			(errmsg("oba: started, archiving to %s", oba->directory)));
  }

  /*
   * Called before each attempt. False means not ready, and the archiver waits
   * rather than treating it as a failure.
   */
  static bool
  oba_check_configured(ArchiveModuleState *state)
  {
  	ObaState   *oba = (ObaState *) state->private_data;
  	struct stat st;

  	if (stat(oba->directory, &st) == 0 && S_ISDIR(st.st_mode))
  		return true;

  	oba->refused++;
  	arch_module_check_errdetail("The directory %s does not exist.",
  								oba->directory);
  	return false;
  }

  /*
   * Called once per file. True means the file is durably stored and the server
   * may recycle it. False means try again later.
   */
  static bool
  oba_archive_file(ArchiveModuleState *state, const char *file, const char *path)
  {
  	ObaState   *oba = (ObaState *) state->private_data;
  	char		dest[MAXPGPATH];
  	char		temp[MAXPGPATH];
  	char		buf[8192];
  	int			src_fd;
  	int			dst_fd;
  	ssize_t		got;

  	snprintf(dest, MAXPGPATH, "%s/%s", oba->directory, file);
  	snprintf(temp, MAXPGPATH, "%s/%s.oba_tmp", oba->directory, file);

  	src_fd = open(path, O_RDONLY | PG_BINARY);
  	if (src_fd < 0)
  	{
  		ereport(WARNING,
  				(errcode_for_file_access(),
  				 errmsg("oba: could not read %s", path)));
  		return false;
  	}

  	dst_fd = open(temp, O_WRONLY | O_CREAT | O_TRUNC | PG_BINARY, 0600);
  	if (dst_fd < 0)
  	{
  		ereport(WARNING,
  				(errcode_for_file_access(),
  				 errmsg("oba: could not write %s", temp)));
  		close(src_fd);
  		return false;
  	}

  	while ((got = read(src_fd, buf, sizeof(buf))) > 0)
  	{
  		if (write(dst_fd, buf, got) != got)
  		{
  			ereport(WARNING,
  					(errcode_for_file_access(),
  					 errmsg("oba: short write to %s", temp)));
  			close(src_fd);
  			close(dst_fd);
  			return false;
  		}
  	}

  	close(src_fd);

  	if (pg_fsync(dst_fd) != 0 || close(dst_fd) != 0)
  	{
  		ereport(WARNING,
  				(errcode_for_file_access(),
  				 errmsg("oba: could not flush %s", temp)));
  		return false;
  	}

  	if (rename(temp, dest) != 0)
  	{
  		ereport(WARNING,
  				(errcode_for_file_access(),
  				 errmsg("oba: could not rename %s", temp)));
  		return false;
  	}

  	oba->archived++;

  	ereport(LOG,
  			(errmsg("oba: archived %s, %lld so far this archiver",
  					file, (long long) oba->archived)));

  	return true;
  }

  /*
   * Called when the archiver is shutting down or the library is replaced.
   */
  static void
  oba_shutdown(ArchiveModuleState *state)
  {
  	ObaState   *oba = (ObaState *) state->private_data;

  	ereport(LOG,
  			(errmsg("oba: shutting down after %lld files and %lld refusals",
  					(long long) oba->archived, (long long) oba->refused)));

  	pfree(oba);
  	state->private_data = NULL;
  }
  OBAC
  cat > Makefile <<'OBAMK'
  MODULES = oba
  PG_CONFIG = pg_config
  PGXS := $(shell $(PG_CONFIG) --pgxs)
  include $(PGXS)
  OBAMK
goal: |
  The module one last time, for what happens when the setting that names it changes under a running cluster, and then what the other two engines have instead.

  1. `swapped.txt` -- how many times the server said it was restarting the archiver, the line the shutdown callback wrote, the library and the directory the supplied module uses with the lab path masked, the file it archived, and how many files are in ours
  2. `broken.txt` -- the line the server wrote for a library that is not there, how many status files piled up, how many segments have been archived in all, the file the shell command copied once it was the only way to archive, and the two lines a cluster with both of them set writes
  3. `others.txt` -- the MySQL binary log settings and the columns its listing has, the SQLite journal mode and checkpoint setting, what a truncating checkpoint returns, and the rows in a database and in a copy of it
  4. `gone.txt` -- how many files our module archived, how many times it started, the last line it wrote, and the two counts that prove nothing of this is left on the machine
hints:
  - 'The library is a reload setting, so pg_reload_conf is enough to change it, and the server says in the log what it is doing about that.'
  - 'The supplied module takes its directory from a setting under its own name, which you can set before the library is ever loaded.'
  - 'An archiver that cannot load its library dies, so wait for the line it wrote rather than for a count that will never move.'
  - 'The SQLite command that takes a consistent copy is a dot command, and it writes nothing when it works.'
solution: |
  cd /home/learner/lab/arc-t3
  rm -f swapped.txt broken.txt others.txt gone.txt
  make > make.log 2>&1
  sudo make install > install.log 2>&1
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf "port = 5484\nunix_socket_directories = '/home/learner/lab/arc-t3/sock'\narchive_mode = on\narchive_library = 'oba'\narchive_timeout = 0\nlogging_collector = off\nlog_line_prefix = ''\n" >> pgd/postgresql.conf
  mkdir oba_archive
  pg_ctl -D pgd -l pg.log start > /dev/null
  Q="psql -w -X -h 127.0.0.1 -p 5484 -d postgres"
  $Q -q -c "create table t (a int)" -c "insert into t select generate_series(1, 2000)"
  $Q -q -tAc "select pg_switch_wal() is not null as switched" > /dev/null
  I=0; N=0; while [ "$N" != "1" ] && [ $I -lt 120 ]; do N=$($Q -tAc "select archived_count from pg_stat_archiver"); I=$((I+1)); sleep 0.5; done
  mkdir basic_archive
  $Q -q -c "alter system set archive_library = 'basic_archive'" -c "alter system set basic_archive.archive_directory = '/home/learner/lab/arc-t3/basic_archive'" -c "select pg_reload_conf()" > /dev/null
  I=0; N=0; while [ "$N" = "0" ] && [ $I -lt 120 ]; do N=$(grep -a -c "restarting archiver" pg.log); I=$((I+1)); sleep 0.5; done
  grep -a -c "restarting archiver" pg.log > swapped.txt
  grep -a "oba: shutting down" pg.log >> swapped.txt
  $Q -tAc "show archive_library" >> swapped.txt
  $Q -tAc "show basic_archive.archive_directory" | sed -E "s|/home/learner/lab/arc-t3|<the lab>|" >> swapped.txt
  $Q -q -c "insert into t select generate_series(1, 2000)" -tAc "select pg_switch_wal() is not null as switched" > /dev/null
  I=0; N=0; while [ "$N" != "2" ] && [ $I -lt 120 ]; do N=$($Q -tAc "select archived_count from pg_stat_archiver"); I=$((I+1)); sleep 0.5; done
  ls -1 basic_archive >> swapped.txt
  ls -1 oba_archive | grep -c "" >> swapped.txt
  $Q -q -c "alter system set archive_library = 'nosucharchiver'" -c "select pg_reload_conf()" > /dev/null
  I=0; N=0; while [ "$N" = "0" ] && [ $I -lt 120 ]; do N=$(grep -a -c "could not access file" pg.log); I=$((I+1)); sleep 0.5; done
  grep -a "could not access file" pg.log > broken.txt
  $Q -q -c "insert into t select generate_series(1, 2000)" -tAc "select pg_switch_wal() is not null as switched" > /dev/null
  I=0; while [ $I -lt 8 ]; do I=$((I+1)); sleep 0.5; done
  ls -1 pgd/pg_wal/archive_status | grep -c "ready" >> broken.txt
  $Q -tAc "select archived_count from pg_stat_archiver" >> broken.txt
  mkdir shellarc
  $Q -q -c "alter system set archive_library = ''" -c "alter system set archive_command = 'cp %p /home/learner/lab/arc-t3/shellarc/%f'" -c "select pg_reload_conf()" > /dev/null
  I=0; N=0; while [ "$N" != "3" ] && [ $I -lt 240 ]; do N=$($Q -tAc "select archived_count from pg_stat_archiver"); I=$((I+1)); sleep 0.5; done
  ls -1 shellarc >> broken.txt
  $Q -q -c "alter system set archive_library = 'oba'" -c "select pg_reload_conf()" > /dev/null
  I=0; N=0; while [ "$N" = "0" ] && [ $I -lt 120 ]; do N=$(grep -a -c "both" pg.log); I=$((I+1)); sleep 0.5; done
  grep -a "both\|Only one of" pg.log >> broken.txt
  mysql learner -e "show variables where variable_name in ('log_bin', 'binlog_expire_logs_seconds', 'max_binlog_size', 'sync_binlog')" > others.txt
  mysql learner -e "show binary logs" | head -1 >> others.txt
  sqlite3 /var/tmp/arc-t3.db "pragma journal_mode = wal" "create table t (a int)" "insert into t values (1), (2), (3)" "pragma wal_autocheckpoint" >> others.txt
  sqlite3 /var/tmp/arc-t3.db "pragma wal_checkpoint(truncate)" >> others.txt
  sqlite3 /var/tmp/arc-t3.db ".backup /var/tmp/arc-t3-copy.db" "select count(*) as rows_here from t" >> others.txt
  sqlite3 /var/tmp/arc-t3-copy.db "select count(*) as in_the_copy from t" >> others.txt
  $Q -q -c "alter system reset archive_command" -c "select pg_reload_conf()" > /dev/null
  I=0; N=1; while [ "$N" != "0" ] && [ $I -lt 120 ]; do N=$($Q -tAc "select length(current_setting('archive_command'))"); I=$((I+1)); sleep 0.5; done
  ls -1 oba_archive | grep -c "" > gone.txt
  grep -a -c "oba: started" pg.log >> gone.txt
  pg_ctl -D pgd -m fast stop > /dev/null
  grep -a "oba: shutting down" pg.log | tail -1 >> gone.txt
  I=0; N=0; while [ "$N" != "9" ] && [ $I -lt 60 ]; do N=$(pgrep -c -x postgres); I=$((I+1)); sleep 0.5; done
  pgrep -c -x postgres >> gone.txt
  ls -1 /dev/shm | grep -c "" >> gone.txt
  sudo make uninstall > /dev/null 2>&1
checks:
  - name: "swapped"
    run: cd /home/learner/lab/arc-t3 && test -s swapped.txt && cat swapped.txt
    expect: |
      1
      LOG:  oba: shutting down after 1 files and 0 refusals
      basic_archive
      <the lab>/basic_archive
      000000010000000000000002
      1
  - name: "broken"
    run: cd /home/learner/lab/arc-t3 && test -s broken.txt && cat broken.txt
    expect: |
      FATAL:  could not access file "nosucharchiver": No such file or directory
      1
      2
      000000010000000000000003
      FATAL:  both "archive_command" and "archive_library" set
      DETAIL:  Only one of "archive_command", "archive_library" may be set.
  - name: "the other engines"
    run: cd /home/learner/lab/arc-t3 && test -s others.txt && cat others.txt
    expect: |
      Variable_name	Value
      binlog_expire_logs_seconds	2592000
      log_bin	ON
      max_binlog_size	104857600
      sync_binlog	1
      Log_name	File_size	Encrypted
      wal
      1000
      0|0|0
      3
      3
  - name: "nothing left"
    run: cd /home/learner/lab/arc-t3 && test -s gone.txt && cat gone.txt
    expect: |
      1
      1
      LOG:  oba: shutting down after 1 files and 0 refusals
      9
      2
```
