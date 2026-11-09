---
id: background-workers
title: "Background workers"
summary: "Register a worker from the postmaster and from a function call, connect it to a database, and watch the postmaster start it, restart it and let it go."
minutes: 50
objectives:
  - "Register a background worker at postmaster start and at run time."
  - "Connect a worker to a database and run SQL in it."
  - "Say what decides whether an exited worker comes back."
  - "Read a worker in pg_stat_activity and count the slots it uses."
---

The three lessons before this one all ran our C inside somebody else's process. A hook ran in the backend that was executing a statement, SPI ran SQL on the transaction that backend already had open, and a memory context belonged to the query that called us. Every one of them needed a client to start something before our code could do anything at all.

A background worker is the other case. It is a process of its own, started by the postmaster, with no client on the other end and no statement to serve. Our C is the whole of it: the process starts in our function, and when our function returns the process is over. Everything the server does on its own schedule is one of these. Autovacuum is three of them, the logical replication launcher is one, a parallel query starts several for the duration of one plan, and the modules from [[the-supplied-modules]] that collect statistics in the background are modules exactly like the one in this lesson.

The lab is a module of ours with four workers in it and a PostgreSQL cluster of our own, because a worker registered at postmaster start needs a library in `shared_preload_libraries` and a restart, and because every reading here comes out of the server log. Beside it, the course MySQL server and a SQLite file.

## What a worker is

Everything a worker needs is declared in one header, and it is a short one.

```console runnable
$ S=$(pg_config --includedir-server); grep -c '' $S/postmaster/bgworker.h
164
```

```console runnable
$ S=$(pg_config --includedir-server); grep -n "define BGWORKER_\|define BGW_" $S/postmaster/bgworker.h
42:#define BGWORKER_H
53:#define BGWORKER_SHMEM_ACCESS						0x0001
60:#define BGWORKER_BACKEND_DATABASE_CONNECTION		0x0002
68:#define BGWORKER_CLASS_PARALLEL					0x0010
84:#define BGW_DEFAULT_RESTART_INTERVAL	60
85:#define BGW_NEVER_RESTART				-1
86:#define BGW_MAXLEN						96
87:#define BGW_EXTRALEN					128
156:#define BGWORKER_BYPASS_ALLOWCONN 0x0001
157:#define BGWORKER_BYPASS_ROLELOGINCHECK 0x0002
```

The flags come first. Shared memory access is what every worker wants, because without it the process cannot attach to the server's shared memory at all. The database connection flag is the one that turns a worker into something that can run SQL, and it implies the first. The parallel class is the server's own, for the workers a parallel plan starts. The two restart constants are the interesting pair: sixty seconds is what you get if you say nothing, and minus one means never. The two length limits are the sizes of the fixed character arrays in the structure, and the last two flags are for a worker that needs to connect to a database that is not accepting connections or as a role that may not log in.

```console runnable
$ S=$(pg_config --includedir-server); sed -n '/^typedef struct BackgroundWorker$/,/} BackgroundWorker;/p' $S/postmaster/bgworker.h
typedef struct BackgroundWorker
{
	char		bgw_name[BGW_MAXLEN];
	char		bgw_type[BGW_MAXLEN];
	int			bgw_flags;
	BgWorkerStartTime bgw_start_time;
	int			bgw_restart_time;	/* in seconds, or BGW_NEVER_RESTART */
	char		bgw_library_name[MAXPGPATH];
	char		bgw_function_name[BGW_MAXLEN];
	Datum		bgw_main_arg;
	char		bgw_extra[BGW_EXTRALEN];
	pid_t		bgw_notify_pid; /* SIGUSR1 this backend on start/stop */
} BackgroundWorker;
```

The structure is the whole interface. There is no registration function with twenty arguments and no manifest file: you fill in a structure and hand it over. Two names rather than one, because the type is what everything else groups workers by while the name is what one worker calls itself. The library name and the function name are a path through the file system and a symbol in it, which means the postmaster starts a worker by opening a library and looking up a name, exactly as it does for a C function called from SQL. One argument, a `Datum`, which in practice is an integer or an index into something in shared memory. A hundred and twenty eight bytes of extra, which is a string the registering backend may leave for the worker. And a pid to signal, which is how the function that starts a worker finds out that it has started.

```console runnable
$ S=$(pg_config --includedir-server); grep -n "BgWorkerStart_\|BGWH_" $S/postmaster/bgworker.h | head -9
79:	BgWorkerStart_PostmasterStart,
80:	BgWorkerStart_ConsistentState,
81:	BgWorkerStart_RecoveryFinished,
105:	BGWH_STARTED,				/* worker is running */
106:	BGWH_NOT_YET_STARTED,		/* worker hasn't been started yet */
107:	BGWH_STOPPED,				/* worker has exited */
108:	BGWH_POSTMASTER_DIED,		/* postmaster died; worker status unclear */
```

The start time is the only thing in the structure that is about the server rather than about the worker. The postmaster start value is for a worker that must be running before recovery has finished, which means before the database is in a state anything can be read from, so a worker that wants to connect may not ask for it. Consistent state is for a worker that reads on a standby. Recovery finished is what an ordinary worker wants and what every worker in this lesson asks for. The four handle statuses below them are the answers the registering backend can get while it waits.

```console runnable
$ S=$(pg_config --includedir-server); grep -o "extern [A-Za-z ]*\**\(Register[A-Za-z]*\|Wait[A-Za-z]*\|Get[A-Za-z]*\|Terminate[A-Za-z]*\|BackgroundWorker[A-Za-z]*\)" $S/postmaster/bgworker.h | sed 's/extern //' | sort -u
BgwHandleStatus GetBackgroundWorkerPid
BgwHandleStatus WaitForBackgroundWorkerStartup
PGDLLIMPORT BackgroundWorker
bool RegisterDynamicBackgroundWorker
const char *GetBackgroundWorkerTypeByPid
void BackgroundWorkerBlockSignals
void BackgroundWorkerInitializeConnection
void BackgroundWorkerInitializeConnectionByOid
void BackgroundWorkerUnblockSignals
void RegisterBackgroundWorker
void TerminateBackgroundWorker
```

Eleven functions, and the division between them is the whole shape of the feature. One registers a worker and may only be called while the postmaster is loading its preload libraries. One registers a worker at run time, from a backend, and hands back a handle. Three ask about a worker through that handle or a pid. One asks the postmaster to stop one. Two initialize the connection, by name or by OID, and are called by the worker itself once it is running. Two block and unblock signals, which a worker has to do before it does anything else. And the exported variable is the structure the postmaster filled in for this worker, which is how a worker reads its own name and extra.

## The module

The lab is a directory of its own with two files in it.

```console runnable
$ cd /home/learner/lab/bgw
```

```console runnable
$ ls -1
Makefile
obw.c
```

```console runnable
$ grep -c '' obw.c
307
```

```console runnable
$ grep -n "^obw_\|^_PG_init" obw.c | tr '\n' ' '; echo
32:obw_run(const char *sql) 52:obw_ticker(Datum main_arg) 94:obw_once(Datum main_arg) 118:obw_sleeper(Datum main_arg) 155:obw_start_at(const char *fn, const char *type, const char *name, int32 arg, 192:obw_start(const char *fn, const char *type, const char *name, int32 arg) 198:obw_start_restarting(const char *fn, const char *type, const char *name, 207:obw_launch(PG_FUNCTION_ARGS) 220:obw_crasher(Datum main_arg) 261:obw_launch_crasher(PG_FUNCTION_ARGS) 270:obw_launch_sleeper(PG_FUNCTION_ARGS) 283:_PG_init(void) 
```

Four entry points for the postmaster and three functions for SQL, in three hundred and seven lines. The order matters less than the grouping: everything above the first `PG_FUNCTION_INFO_V1` is code the postmaster calls, and everything below it is code a client calls.

The registration is where to start, because it is the part with a rule attached.

```console runnable
$ sed -n '278,307p' obw.c
/*
 * The only place a worker may be registered for postmaster start. This runs
 * in the postmaster, before any connection exists.
 */
void
_PG_init(void)
{
	BackgroundWorker worker;

	if (!process_shared_preload_libraries_in_progress)
	{
		ereport(LOG, (errmsg("obw: loaded into a session, no worker registered")));
		return;
	}

	memset(&worker, 0, sizeof(worker));
	worker.bgw_flags = BGWORKER_SHMEM_ACCESS |
		BGWORKER_BACKEND_DATABASE_CONNECTION;
	worker.bgw_start_time = BgWorkerStart_RecoveryFinished;
	worker.bgw_restart_time = 5;
	snprintf(worker.bgw_library_name, MAXPGPATH, "obw");
	snprintf(worker.bgw_function_name, BGW_MAXLEN, "obw_ticker");
	snprintf(worker.bgw_name, BGW_MAXLEN, "obw ticker, every two seconds");
	snprintf(worker.bgw_type, BGW_MAXLEN, "obw ticker");
	worker.bgw_main_arg = Int32GetDatum(42);

	RegisterBackgroundWorker(&worker);

	ereport(LOG, (errmsg("obw: one worker registered from the postmaster")));
}
```

The guard on the first line is the rule. That variable is true only while the postmaster is loading the libraries named in `shared_preload_libraries`, and `RegisterBackgroundWorker` is only legal there. Called anywhere else it does not quietly fail, it ends the process, so a module that might also be loaded into a session has to check. Everything after the guard is the structure from the header filled in by hand: the two flags, the start time, a restart interval of five seconds, the library and the function, the two names, and an argument of forty two to prove that the argument arrives. There is no notify pid, because there is no backend to notify: the postmaster is reading this file before any connection exists.

The worker itself is an ordinary C function with a `Datum` argument and no return value.

```console runnable
$ sed -n '47,88p' obw.c
/*
 * The worker registered at postmaster start. It writes one row every two
 * seconds until it is asked to stop.
 */
void
obw_ticker(Datum main_arg)
{
	int32		arg = DatumGetInt32(main_arg);

	pqsignal(SIGHUP, SignalHandlerForConfigReload);
	pqsignal(SIGTERM, SignalHandlerForShutdownRequest);
	BackgroundWorkerUnblockSignals();

	ereport(LOG, (errmsg("obw: ticker started, argument %d", arg)));

	BackgroundWorkerInitializeConnection("postgres", NULL, 0);

	obw_run("create table if not exists obw_ticks "
			"(id bigserial, who text, pid int, at timestamptz default now())");

	while (!ShutdownRequestPending)
	{
		(void) WaitLatch(MyLatch,
						 WL_LATCH_SET | WL_TIMEOUT | WL_EXIT_ON_PM_DEATH,
						 OBW_NAPTIME,
						 PG_WAIT_EXTENSION);
		ResetLatch(MyLatch);

		if (ConfigReloadPending)
		{
			ConfigReloadPending = false;
			ProcessConfigFile(PGC_SIGHUP);
			ereport(LOG, (errmsg("obw: ticker reread its settings")));
		}

		obw_run("insert into obw_ticks (who, pid) "
				"values ('ticker', pg_backend_pid())");
	}

	ereport(LOG, (errmsg("obw: ticker shutting down")));
	proc_exit(0);
}
```

The first two lines are the ones you cannot leave out. A worker starts with every signal blocked, which is what makes the window between `fork` and the worker's own setup safe, and until it unblocks them nothing can interrupt it, including a shutdown. The two handlers installed before that are the server's own, from one of its headers: one sets a flag when the configuration is reloaded, the other sets a flag when the process is asked to stop. Neither does the work in the handler, because a signal handler may not; they set a variable, and the loop below reads it.

Then the connection. One line, a database name and a role name, and after it this process is attached to a database and may run SQL. The name being `postgres` rather than `learner` is a decision the worker makes for itself: there is no client to say which database, so the module either hard codes one, reads one from a setting of its own, or takes an OID out of its extra.

The loop is the shape every ticker has. Wait on the latch with a timeout, reset the latch, act on whatever flags are set, do the work, go round. The timeout is what makes it a ticker; the latch is what makes it responsive, because a shutdown request or a reload sets the latch and the wait returns at once instead of two seconds later. The exit flag is in the condition rather than inside the body, and the last two lines are the ordinary end of a worker: a line in the log and `proc_exit` with a status of zero. That zero is read by the postmaster, and the next section but three is about what it means.

The one thing a worker cannot do the way a backend does is run a statement, because there is no statement. It has to make the transaction itself.

```console runnable
$ sed -n '27,45p' obw.c
/*
 * One statement, in a transaction of its own, the way a worker has to do it:
 * a worker has no outer transaction and no snapshot until it makes them.
 */
static void
obw_run(const char *sql)
{
	StartTransactionCommand();
	SPI_connect();
	PushActiveSnapshot(GetTransactionSnapshot());
	pgstat_report_activity(STATE_RUNNING, sql);

	(void) SPI_execute(sql, false, 0);

	SPI_finish();
	PopActiveSnapshot();
	CommitTransactionCommand();
	pgstat_report_activity(STATE_IDLE, NULL);
}
```

Six lines around one SPI call. Start a transaction, connect SPI, push a snapshot, run the statement, finish, pop, commit. A backend does the first three before our code is ever reached, which is why the SPI lesson needed none of them. The activity report in the middle is not required and is why the worker shows the statement it is running in `pg_stat_activity` rather than nothing at all.

The second worker is the one that does a job and leaves.

```console runnable
$ sed -n '90,112p' obw.c
/*
 * A worker registered at run time that does one job and leaves.
 */
void
obw_once(Datum main_arg)
{
	int32		arg = DatumGetInt32(main_arg);
	char	   *sql;

	pqsignal(SIGTERM, SignalHandlerForShutdownRequest);
	BackgroundWorkerUnblockSignals();

	ereport(LOG, (errmsg("obw: one job worker started, argument %d", arg)));

	BackgroundWorkerInitializeConnection("postgres", NULL, 0);

	sql = psprintf("insert into obw_ticks (who, pid) "
				   "values ('one job %d', pg_backend_pid())", arg);
	obw_run(sql);

	ereport(LOG, (errmsg("obw: one job worker finished")));
	proc_exit(0);
}
```

Identical in shape to the ticker up to the connection, and then no loop: one statement built from the argument, a line in the log, and out. That is the whole of what most dynamic workers are, and the argument is the only thing distinguishing this run of it from the next.

The third worker exists to hold a slot and nothing else.

```console runnable
$ sed -n '114,148p' obw.c
/*
 * A worker that holds its slot for a while and writes nothing.
 */
void
obw_sleeper(Datum main_arg)
{
	int32		seconds = DatumGetInt32(main_arg);
	TimestampTz deadline;

	pqsignal(SIGTERM, SignalHandlerForShutdownRequest);
	BackgroundWorkerUnblockSignals();

	ereport(LOG, (errmsg("obw: sleeper started for %d seconds", seconds)));

	BackgroundWorkerInitializeConnection("postgres", NULL, 0);

	deadline = GetCurrentTimestamp() + seconds * USECS_PER_SEC;

	while (!ShutdownRequestPending)
	{
		long		left = (long) ((deadline - GetCurrentTimestamp()) / 1000);

		if (left <= 0)
			break;

		ResetLatch(MyLatch);
		(void) WaitLatch(MyLatch,
						 WL_LATCH_SET | WL_TIMEOUT | WL_EXIT_ON_PM_DEATH,
						 left,
						 PG_WAIT_EXTENSION);
	}

	ereport(LOG, (errmsg("obw: sleeper finished")));
	proc_exit(0);
}
```

Also a loop, but a loop with a deadline rather than a flag, which is worth seeing once. A wait on a latch is not a sleep: the latch may already be set, and the wait returns immediately when it is, so a worker that wants to wait for a known length of time has to compute what is left of its deadline and go round. This one writes nothing and connects only so that it can be seen in `pg_stat_activity`.

Registering a worker at run time is the other half of the interface, and it belongs in an ordinary SQL callable function.

```console runnable
$ sed -n '150,202p' obw.c
/*
 * Registering a worker at run time, from an ordinary function call. The
 * function waits until the postmaster has started it and reports the pid.
 */
static int32
obw_start_at(const char *fn, const char *type, const char *name, int32 arg,
			 int restart)
{
	BackgroundWorker worker;
	BackgroundWorkerHandle *handle;
	BgwHandleStatus status;
	pid_t		pid;

	memset(&worker, 0, sizeof(worker));
	worker.bgw_flags = BGWORKER_SHMEM_ACCESS |
		BGWORKER_BACKEND_DATABASE_CONNECTION;
	worker.bgw_start_time = BgWorkerStart_RecoveryFinished;
	worker.bgw_restart_time = restart;
	snprintf(worker.bgw_library_name, MAXPGPATH, "obw");
	snprintf(worker.bgw_function_name, BGW_MAXLEN, "%s", fn);
	snprintf(worker.bgw_name, BGW_MAXLEN, "%s", name);
	snprintf(worker.bgw_type, BGW_MAXLEN, "%s", type);
	worker.bgw_main_arg = Int32GetDatum(arg);
	worker.bgw_notify_pid = MyProcPid;

	if (!RegisterDynamicBackgroundWorker(&worker, &handle))
		ereport(ERROR,
				(errcode(ERRCODE_INSUFFICIENT_RESOURCES),
				 errmsg("obw: no slot for another worker"),
				 errhint("Consider increasing max_worker_processes.")));

	status = WaitForBackgroundWorkerStartup(handle, &pid);

	if (status != BGWH_STARTED)
		ereport(ERROR,
				(errmsg("obw: the worker did not start, status %d",
						(int) status)));

	return (int32) pid;
}

static int32
obw_start(const char *fn, const char *type, const char *name, int32 arg)
{
	return obw_start_at(fn, type, name, arg, BGW_NEVER_RESTART);
}

static int32
obw_start_restarting(const char *fn, const char *type, const char *name,
					 int32 arg)
{
	return obw_start_at(fn, type, name, arg, 5);
}
```

The structure is filled in the same way with two differences. The notify pid is this backend, which is what makes the wait below possible. And the registration is the dynamic one, which returns a boolean rather than nothing, because the postmaster has a fixed number of slots and this is where you find out that they are all taken. Our refusal when it returns false is an ordinary error with a hint; the server's own modules do the same.

The wait after it is the part people leave out. Registration only puts the worker in a slot; the postmaster starts it when it next looks, which is in a moment but not now. The wait turns that into a pid, or a status saying the worker stopped before it started. The two wrappers at the bottom differ in one argument: never restart, or restart after five seconds.

The last worker is there to be restarted.

```console runnable
$ sed -n '215,256p' obw.c
/*
 * A worker that fails. It counts its own runs in the table, fails on the
 * first one, and gives up on the second.
 */
void
obw_crasher(Datum main_arg)
{
	int64		runs;
	bool		isnull;

	pqsignal(SIGTERM, SignalHandlerForShutdownRequest);
	BackgroundWorkerUnblockSignals();

	BackgroundWorkerInitializeConnection("postgres", NULL, 0);

	StartTransactionCommand();
	SPI_connect();
	PushActiveSnapshot(GetTransactionSnapshot());

	(void) SPI_execute("insert into obw_ticks (who, pid) "
					   "values ('crasher', pg_backend_pid())", false, 0);
	/* not read only: a read only execute cannot see the row just written */
	(void) SPI_execute("select count(*) from obw_ticks where who = 'crasher'",
					   false, 0);
	runs = DatumGetInt64(SPI_getbinval(SPI_tuptable->vals[0],
									   SPI_tuptable->tupdesc, 1, &isnull));

	SPI_finish();
	PopActiveSnapshot();
	CommitTransactionCommand();

	ereport(LOG, (errmsg("obw: crasher started, run %ld", (long) runs)));

	if (runs < 2)
	{
		ereport(LOG, (errmsg("obw: crasher is about to fail")));
		proc_exit(1);
	}

	ereport(LOG, (errmsg("obw: crasher is giving up")));
	proc_exit(0);
}
```

It counts its own runs by reading the table it just wrote to, which is why the count is not read only: a read only execute runs on the calling query's snapshot, and from the SPI lesson that snapshot cannot see a row the same transaction wrote a line earlier. On the first run the count is one and the worker exits with a status of one, which is a crash as far as the postmaster is concerned. On the second the count is two and it exits with zero.

## Building and installing it

The makefile is the one from the hooks lesson, with no extension parts and no scripts, because there is nothing here to create an extension of.

```console runnable
$ cat Makefile
MODULES = obw
PG_CONFIG = pg_config
PGXS := $(shell $(PG_CONFIG) --pgxs)
include $(PGXS)
```

```console runnable
$ make > make.log 2>&1; grep -c '' make.log; cut -c1-46 make.log
3
gcc -Wall -Wmissing-prototypes -Wpointer-arith
gcc -Wall -Wmissing-prototypes -Wpointer-arith
/usr/bin/clang-21 -Wno-ignored-attributes -fno
```

Three commands, one library and one bitcode file. The install has to be a privileged one for the same reason it did two lessons ago: a worker names its library in `bgw_library_name`, the postmaster resolves that against the library directory, and that directory belongs to root.

```console runnable
$ sudo make install 2>&1 | grep -E "install -c" | sed -E "s/ -c -m ([0-9]+) / mode \1 /"
/usr/bin/install mode 755  obw.so '/usr/lib/postgresql/18/lib/'
/usr/bin/install mode 644 obw.bc '/usr/lib/postgresql/18/lib/bitcode'/obw/./
```

```console runnable
$ stat -c "%a %U:%G %n" /usr/lib/postgresql/18/lib/obw.so
755 root:root /usr/lib/postgresql/18/lib/obw.so
```

## A cluster of our own

The library is installed, but the course cluster is not ours to restart and its log is not ours to read, so the rest of this lesson happens on a cluster of our own. Initializing one is one command.

```console runnable
$ initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1; grep -c '' initdb.log
23
```

```console runnable
$ grep -n "Success\|pg_ctl" initdb.log
20:Success. You can now start the database server using:
22:    pg_ctl -D pgd -l logfile start
```

Six settings appended to its configuration file: a port of its own, a socket directory we can write to, our library in the preload setting, four worker processes, and a log with no prefix so that the lines in this lesson are the lines the server wrote.

```console runnable
$ mkdir -p sock; printf "port = 5451\nunix_socket_directories = '/home/learner/lab/bgw/sock'\nshared_preload_libraries = 'obw'\nmax_worker_processes = 4\nlogging_collector = off\nlog_line_prefix = ''\n" >> pgd/postgresql.conf; tail -6 pgd/postgresql.conf
port = 5451
unix_socket_directories = '/home/learner/lab/bgw/sock'
shared_preload_libraries = 'obw'
max_worker_processes = 4
logging_collector = off
log_line_prefix = ''
```

Four is a deliberately small number. It is one of the settings from [[configuration]], the total for the cluster rather than a number per module, and the next section but four is about what happens when it runs out.

```console runnable
$ pg_ctl -D pgd -l pg.log start
waiting for server to start.... done
server started
```

## The worker at startup

Eight lines in the log, and two of them are ours.

```console runnable
$ grep -a -c '' pg.log
8
```

```console runnable
$ grep -a "obw:" pg.log
LOG:  obw: one worker registered from the postmaster
LOG:  obw: ticker started, argument 42
```

The first is the registration, written by the entry point while the postmaster was reading the preload libraries, before any database existed to connect to. The second is the worker itself, in a process that did not exist when the first line was written. Between them the postmaster finished starting, reached the point where recovery was over, looked at its list of registered workers, forked one, and called `obw_ticker` in it with the argument from the structure.

```console runnable
$ Q="psql -w -X -h 127.0.0.1 -p 5451 -d postgres"; $Q -tAc "select 1 as the_cluster_answers"
1
```

```console runnable
$ $Q -c "show shared_preload_libraries" -c "show max_worker_processes" -c "show port"
 shared_preload_libraries 
--------------------------
 obw
(1 row)

 max_worker_processes 
----------------------
 4
(1 row)

 port 
------
 5451
(1 row)
```

## What a worker looks like from SQL

A worker with a database connection is in the activity view like anything else.

```console runnable
$ $Q -c "select backend_type, state, wait_event_type, wait_event from pg_stat_activity where backend_type like 'obw%'"
 backend_type | state | wait_event_type | wait_event 
--------------+-------+-----------------+------------
 obw ticker   | idle  | Extension       | Extension
(1 row)
```

The type column is `bgw_type` from the structure, which is why it says what it says. The wait event is the one the worker passed to `WaitLatch`, and the extension name is all the server can say about a wait inside somebody's module, which is the honest answer. The state is idle because the worker is not in a transaction at that moment.

Three of the processes in this cluster come out of the same machinery.

```console runnable
$ $Q -c "select backend_type from pg_stat_activity where backend_type in ('obw ticker', 'logical replication launcher', 'autovacuum launcher') order by backend_type"
         backend_type         
------------------------------
 autovacuum launcher
 logical replication launcher
 obw ticker
(3 rows)
```

The autovacuum launcher is not a background worker in the sense of this lesson, but the logical replication launcher is: it is registered by the server's own code the way ours is registered by ours, and it holds one of the four slots. That is the arithmetic that matters later. Four worker processes, one for the launcher, one for our ticker, two left.

## What it writes

The ticker creates its table on its first pass and then writes a row every two seconds. How many rows there are depends on how long the cluster has been up, so the reading is that there are some, waited for rather than slept for.

```console runnable
$ N=0; I=0; while [ "$N" = "0" ] && [ $I -lt 60 ]; do N=$($Q -tAc "select count(*) from obw_ticks"); I=$((I+1)); sleep 0.5; done; echo "the table has rows: $([ "$N" != "0" ] && echo yes || echo no)"
the table has rows: yes
```

```console runnable
$ $Q -c "\d obw_ticks"
                                     Table "public.obw_ticks"
 Column |           Type           | Collation | Nullable |                Default                
--------+--------------------------+-----------+----------+---------------------------------------
 id     | bigint                   |           | not null | nextval('obw_ticks_id_seq'::regclass)
 who    | text                     |           |          | 
 pid    | integer                  |           |          | 
 at     | timestamp with time zone |           |          | now()
```

```console runnable
$ $Q -c "select who, (pid > 0) as has_a_pid, (at < now()) as written_already from obw_ticks order by id limit 1"
  who   | has_a_pid | written_already 
--------+-----------+-----------------
 ticker | t         | t
(1 row)
```

```console runnable
$ $Q -tAc "select count(distinct pid) as pids_that_have_written from obw_ticks"
1
```

One pid, because one process has been doing the writing. The row says what the worker says about itself, and the table is an ordinary table in an ordinary database: a worker's connection is a connection, and what it writes is visible to everybody.

```console runnable
$ $Q -c "select backend_type, state, left(query, 24) as the_start_of_the_query from pg_stat_activity where backend_type = 'obw ticker'"
 backend_type | state |  the_start_of_the_query  
--------------+-------+--------------------------
 obw ticker   | idle  | insert into obw_ticks (w
(1 row)
```

That is the activity report from `obw_run`, which is why there is a statement here at all. Without it the query column would be empty and a worker that spends its life inside SPI would look idle while it was working.

## One job and gone

The three launch functions are ordinary C functions, created the way every C function in this module has been.

```console runnable
$ $Q -q -c "create function obw_launch(int) returns int as 'obw', 'obw_launch' language c strict" -c "create function obw_launch_sleeper(int) returns int as 'obw', 'obw_launch_sleeper' language c strict" -c "create function obw_launch_crasher() returns int as 'obw', 'obw_launch_crasher' language c"
```

```console runnable
$ $Q -tAc "select proname, prokind from pg_proc where probin = 'obw' order by proname"
obw_launch|f
obw_launch_crasher|f
obw_launch_sleeper|f
```

```console runnable
$ $Q -tAc "select obw_launch(7) > 0 as a_pid_came_back"
t
```

The pid came back, which means the postmaster started the process and the wait saw it running. By the time the function returned the worker had already done its work.

```console runnable
$ $Q -tAc "select count(*) as rows_the_one_job_worker_wrote from obw_ticks where who = 'one job 7'"
1
```

```console runnable
$ grep -a "one job" pg.log
LOG:  obw: one job worker started, argument 7
LOG:  obw: one job worker finished
```

```console runnable
$ $Q -tAc "select count(*) as one_job_workers_now from pg_stat_activity where backend_type = 'obw once'"
0
```

Nothing left in the activity view, because the process is gone. A dynamic worker registered to never restart and exiting with a status of zero leaves no trace except what it wrote.

## The slots

Two slots are free, so two sleepers start.

```console runnable
$ $Q -tAc "select obw_launch_sleeper(12) > 0 as the_first_sleeper"
t
```

```console runnable
$ $Q -tAc "select obw_launch_sleeper(12) > 0 as the_second_sleeper"
t
```

The third is refused.

```console runnable
$ $Q -c "select obw_launch_sleeper(12)" 2>&1 | head -3
ERROR:  obw: no slot for another worker
HINT:  Consider increasing max_worker_processes.
```

```console runnable
$ $Q -c "select backend_type, count(*) from pg_stat_activity where backend_type like 'obw%' group by backend_type order by backend_type"
 backend_type | count 
--------------+-------
 obw sleeper  |     2
 obw ticker   |     1
(2 rows)
```

That is our own error from the C, raised because the dynamic registration returned false. The postmaster has a fixed array of worker slots sized by `max_worker_processes` at startup, and there is no waiting list: a registration either gets a slot or does not.

```console runnable
$ grep -a -c "no slot for another worker" pg.log
1
```

```console runnable
$ grep -a "STATEMENT:  select obw_launch_sleeper" pg.log
STATEMENT:  select obw_launch_sleeper(12)
```

The statement is in the log beside the error because an error in a backend is logged with the statement that caused it, and this is the kind of failure a module has to expect rather than prevent. A module that starts workers on demand has to decide what to do when there is no slot, and raising an error with a hint naming the setting is the least surprising answer.

Twelve seconds later the sleepers are gone and the slots are free again.

```console runnable
$ N=1; I=0; while [ "$N" != "0" ] && [ $I -lt 80 ]; do N=$($Q -tAc "select count(*) from pg_stat_activity where backend_type = 'obw sleeper'"); I=$((I+1)); sleep 0.5; done; echo "sleepers left: $N"
sleepers left: 0
```

```console runnable
$ $Q -tAc "select obw_launch(8) > 0 as a_slot_again"
t
```

## Rereading the settings

The ticker installed a handler for the reload signal and acts on the flag in its loop. Reloading the configuration reaches it the way it reaches every other process in the cluster.

```console runnable
$ $Q -tAc "select pg_reload_conf() as reloaded"
t
```

```console runnable
$ S=0; I=0; while [ "$S" != "1" ] && [ $I -lt 40 ]; do S=$(grep -a -c "reread its settings" pg.log); I=$((I+1)); sleep 0.5; done; echo "lines saying the ticker reread its settings: $S"
lines saying the ticker reread its settings: 1
```

The line is in the log within one tick of the reload. A worker that reads settings has to do this itself, because nothing reloads them on its behalf: the flag is set by the handler, and the call to reread the file is the worker's. A worker that never calls it keeps the values it started with until it is restarted.

## A worker that fails

The crasher is registered with a restart interval of five seconds instead of never.

```console runnable
$ $Q -tAc "select obw_launch_crasher() > 0 as the_crasher_started"
t
```

```console runnable
$ S=0; I=0; while [ "$S" != "1" ] && [ $I -lt 80 ]; do S=$(grep -a -c "giving up" pg.log); I=$((I+1)); sleep 0.5; done; echo "lines saying it gave up: $S"
lines saying it gave up: 1
```

```console runnable
$ grep -a "crasher" pg.log | sed -E "s/\(PID [0-9]+\)/(PID <the pid>)/"
LOG:  obw: crasher started, run 1
LOG:  obw: crasher is about to fail
LOG:  background worker "obw crasher" (PID <the pid>) exited with exit code 1
LOG:  obw: crasher started, run 2
LOG:  obw: crasher is giving up
```

```console runnable
$ grep -a -c "exited with exit code 1" pg.log
1
```

Two exits with a status of one, two restarts, and then one exit with a status of zero and it is over. The postmaster's own line is the one to read: a worker that exits with any status other than zero has crashed as far as the postmaster is concerned, and a crashed worker with a restart interval is started again after that interval. A worker that exits with zero has finished, and is not started again whatever its restart interval says.

That is the whole rule, and it is the one surprise in this feature. The restart interval is not a schedule. It is what happens after a failure.

```console runnable
$ $Q -tAc "select count(*) as crashers_now from pg_stat_activity where backend_type = 'obw crasher'"
0
```

```console runnable
$ $Q -tAc "select count(*) as rows_the_crasher_wrote from obw_ticks where who = 'crasher'"
2
```

Three rows, one per run, which is also what made the worker stop: it read its own history out of the database and decided. A real worker that must give up after so many failures does exactly this, because there is nowhere else to keep a count across restarts. The process it ran in last time is gone.

## Asking it to stop

A worker with a database connection has a pid in the activity view, and the function that terminates a backend works on it.

```console runnable
$ P=$($Q -tAc "select pid from pg_stat_activity where backend_type = 'obw ticker'"); $Q -tAc "select pg_terminate_backend($P) as asked_the_ticker_to_stop"
t
```

```console runnable
$ S=0; I=0; while [ "$S" != "1" ] && [ $I -lt 40 ]; do S=$(grep -a -c "ticker shutting down" pg.log); I=$((I+1)); sleep 0.5; done; echo "lines saying the ticker shut down: $S"
lines saying the ticker shut down: 1
```

The signal reached the handler, the handler set the flag, the loop saw it on its next pass, and the worker logged its line and exited with a status of zero. Which, by the rule in the section before, means the postmaster will not bring it back.

```console runnable
$ sleep 8; $Q -tAc "select count(*) as tickers_now from pg_stat_activity where backend_type = 'obw ticker'"
0
```

```console runnable
$ grep -a -c "ticker started" pg.log
1
```

Eight seconds is longer than the five second restart interval in the structure, and there is still no ticker and still only one line in the log saying one ever started. The interval did not apply, because this was not a failure.

## Getting it back

The worker is registered in the postmaster's list, not in a catalogue, and the list is built while the preload libraries are read. So the way to get it back is to restart the cluster.

```console runnable
$ pg_ctl -D pgd -l pg.log -m fast restart > /dev/null
```

```console runnable
$ N=0; I=0; while [ "$N" = "0" ] && [ $I -lt 60 ]; do N=$($Q -tAc "select count(*) from pg_stat_activity where backend_type = 'obw ticker'"); I=$((I+1)); sleep 0.5; done; echo "tickers after a restart: $N"
tickers after a restart: 1
```

```console runnable
$ grep -a -c "ticker started" pg.log
2
```

```console runnable
$ N=1; I=0; while [ "$N" != "2" ] && [ $I -lt 60 ]; do N=$($Q -tAc "select count(distinct pid) from obw_ticks where who = 'ticker'"); I=$((I+1)); sleep 0.5; done; echo "pids that have written as the ticker: $N"
pids that have written as the ticker: 2
```

Two lines saying a ticker started, and two pids in the table. The second process is a different process with the same name doing the same job, and it created no table because the table was already there, which is why that statement in the C says if not exists.

## What a session cannot do

The library is in `shared_preload_libraries`, so every backend in this cluster already has it. Loading it again does nothing at all.

```console runnable
$ $Q -c "load 'obw'"
LOAD
```

```console runnable
$ grep -a -c "loaded into a session, no worker registered" pg.log
0
```

No line from the entry point, because the entry point did not run: the library is already in the process, and a module is opened once per process, which is the rule from the hooks lesson. To see the other branch of that guard the library has to be absent from the preload setting, which means a configuration change and a restart.

```console runnable
$ sed -i "s/^shared_preload_libraries/#shared_preload_libraries/" pgd/postgresql.conf; grep -n "shared_preload_libraries" pgd/postgresql.conf | tail -1
892:#shared_preload_libraries = 'obw'
```

```console runnable
$ pg_ctl -D pgd -l pg.log -m fast restart > /dev/null; $Q -c "show shared_preload_libraries"
 shared_preload_libraries 
--------------------------
 
(1 row)
```

```console runnable
$ $Q -tAc "select count(*) as tickers_without_the_preload from pg_stat_activity where backend_type = 'obw ticker'"
0
```

No preload, no ticker. Now a session can load the library itself.

```console runnable
$ $Q -c "load 'obw'"
LOAD
```

```console runnable
$ grep -a -c "loaded into a session, no worker registered" pg.log
1
```

```console runnable
$ $Q -tAc "select count(*) as tickers_after_the_load from pg_stat_activity where backend_type = 'obw ticker'"
0
```

That is the guard. The entry point ran, found that it was not being loaded by the postmaster, wrote its line and returned without registering anything, and the cluster has no ticker. There is nothing a session can do about that: the registration function is only legal while the postmaster is reading its preload libraries, and calling it from a backend ends the backend.

The dynamic half is a different matter and needs no preload at all.

```console runnable
$ $Q -tAc "select obw_launch(9) > 0 as a_dynamic_worker_with_no_preload"
t
```

```console runnable
$ $Q -tAc "select count(*) as rows_from_the_last_job from obw_ticks where who = 'one job 9'"
1
```

A function that registers a worker at run time works in any session that can reach the library, because the postmaster resolves the library and the symbol when it starts the process. The worker process opens the library too, which means the entry point runs there as well and takes the same branch of the guard, which is worth knowing when you write one: whatever an entry point does, it does it in every process that opens the module, workers included. That is the division to carry out of this lesson: a worker that must exist for the life of the cluster has to be registered from the postmaster, and a worker that exists because something asked for it does not.

## The whole log

```console runnable
$ pg_ctl -D pgd -m fast stop
waiting for server to shut down.... done
server stopped
```

```console runnable
$ grep -a "obw:" pg.log | sed -E "s/run [0-9]+/run <the run>/" | sort | uniq -c | sed -E "s/^ +//" | sort -k2
1 ERROR:  obw: no slot for another worker
1 LOG:  obw: crasher is about to fail
1 LOG:  obw: crasher is giving up
2 LOG:  obw: crasher started, run <the run>
3 LOG:  obw: loaded into a session, no worker registered
3 LOG:  obw: one job worker finished
1 LOG:  obw: one job worker started, argument 7
1 LOG:  obw: one job worker started, argument 8
1 LOG:  obw: one job worker started, argument 9
2 LOG:  obw: one worker registered from the postmaster
2 LOG:  obw: sleeper finished
2 LOG:  obw: sleeper started for 12 seconds
1 LOG:  obw: ticker reread its settings
2 LOG:  obw: ticker shutting down
2 LOG:  obw: ticker started, argument 42
```

Every line this module wrote, grouped. Two registrations and two tickers because the cluster was restarted, two sleepers, three one job workers with their arguments, one reload, two crasher runs with one failure and one giving up, two shutdowns, and the one error. The three lines from the guard are one per process that opened the library without being the postmaster: the session that loaded it by hand, the session that called the launch function, and the worker process itself, which opens the same library to find its own entry point. The error is the only line of the set that a client ever saw.

## What MySQL has

There is nothing in MySQL that corresponds to writing a worker, for the same reason there was nothing corresponding to SPI: there is no interface that would let your code run inside the server on its own. What it has instead is the scheduler, which is the server running SQL on a timetable with no library and no C anywhere in it.

```console runnable
$ mysql learner -e "show variables like 'event_scheduler'"
Variable_name	Value
event_scheduler	ON
```

```console runnable
$ mysql learner -e "create table obw_t (a int); create event obw_e on schedule every 1 second do insert into obw_t values (1)"
```

```console runnable
$ mysql learner -e "select event_name, event_type, interval_value, interval_field, status, on_completion from information_schema.events where event_schema = 'learner'"
EVENT_NAME	EVENT_TYPE	INTERVAL_VALUE	INTERVAL_FIELD	STATUS	ON_COMPLETION
obw_e	RECURRING	1	SECOND	ENABLED	NOT PRESERVE
```

A recurring event with an interval, a status, and a completion policy, all of it in a catalogue table, all of it created by one statement. The scheduler is a thread in the server that wakes up, finds the events that are due, and runs their bodies.

```console runnable
$ N=0; I=0; while [ "$N" = "0" ] && [ $I -lt 40 ]; do N=$(mysql learner -N -e "select count(*) from obw_t"); I=$((I+1)); sleep 0.5; done; echo "the event has written: $([ "$N" != "0" ] && echo yes || echo no)"
the event has written: yes
```

```console runnable
$ mysql learner -e "select (last_executed is not null) as it_has_run, (last_executed <= now()) as not_in_the_future from information_schema.events where event_schema = 'learner'"
it_has_run	not_in_the_future
1	1
```

```console runnable
$ mysql learner -e "alter event obw_e disable; select status from information_schema.events where event_schema = 'learner'"
STATUS
DISABLED
```

So the shape of the difference is clear enough. Where our ticker is a process running C that decides for itself when to run SQL, an event is SQL the server decides when to run. Disabling one is a statement rather than a signal, there is no equivalent of a worker that fails and is restarted because an event that fails is simply logged, and there is nothing to register from a library because there is no library. What the two have in common is the one thing that matters most often in practice: both are work the database does with no client connected.

## What SQLite has

SQLite has no background anything, because there is no process to put it in. The library runs in your program, on your thread, and the only concurrency it has of its own is the one it can be given.

```console runnable
$ sqlite3 /var/tmp/bgw.db "create table t (a int)" "pragma threads" "pragma threads = 4" "pragma threads"
0
4
4
```

Four threads for sorting and index building on this connection, set and read back. The number is a limit, not a pool, and it is per connection.

```console runnable
$ sqlite3 /var/tmp/bgw.db "pragma threads" "pragma wal_autocheckpoint"
0
1000
```

Back to none, because the setting belongs to the connection and the connection is new. The checkpoint figure beside it is the nearest thing in this engine to work that happens on its own: a write ahead log is checkpointed when it passes that many pages, by whichever connection happens to be writing at the time. Which is the pattern throughout: anything that would be a background job in a server is, here, something your own thread does on its way past.

## Clearing up

```console runnable
$ sudo make uninstall 2>&1 | grep -c ""
3
```

```console runnable
$ make clean 2>&1 | tr '\n' ' ' | tr -s ' '; echo
rm -f obw.so obw.o \ obw.bc 
```

```console runnable
$ rm -rf pgd sock pg.log initdb.log make.log
```

```console runnable
$ mysql learner -e "drop event obw_e; drop table obw_t"
```

```console runnable
$ rm -f /var/tmp/bgw.db
```

```console runnable
$ ls -1 /usr/lib/postgresql/18/lib/obw.so /home/learner/lab/bgw/pgd 2>&1 | tail -2
ls: cannot access '/usr/lib/postgresql/18/lib/obw.so': No such file or directory
ls: cannot access '/home/learner/lab/bgw/pgd': No such file or directory
```

```console runnable
$ mysql learner -e "select count(*) as mysql_events from information_schema.events where event_schema = 'learner'"
mysql_events
0
```

```console runnable
$ pgrep -c -x postgres
9
```

```console runnable
$ ls -1 /dev/shm | grep -c ''
2
```

```console runnable
$ ls -1 | tr '\n' ' '; echo
Makefile obw.c 
```


No library in the directory the server reads, no cluster, no event in the other engine, and the course cluster is as it was: nine processes, two shared memory segments, and nothing in it that this lesson touched. The two files we started with are the two files left.

## What to remember

A background worker is a process the postmaster starts, running a function in a library of yours, with no client and no statement. There are two ways to register one and the difference between them is the whole feature: from the postmaster while it reads its preload libraries, which needs a restart and lasts for the life of the cluster, or from a backend at run time, which needs a free slot and lasts as long as the worker does.

A worker starts with its signals blocked and no transaction. Unblocking them is the first thing it does, installing handlers for the shutdown and reload signals is the second, and connecting to a database is the third. After that it has to make its own transaction and snapshot around every statement, because there is no outer statement to inherit them from.

The restart interval is not a schedule. A worker that exits with a status of zero has finished and is never restarted; a worker that exits with anything else has crashed and is restarted after the interval. A worker you terminate exits cleanly, so it does not come back, and the way to get a statically registered worker back is to restart the cluster.

`max_worker_processes` is a fixed number of slots for the whole cluster, shared with the server's own workers and with parallel query. A dynamic registration either gets one or fails, and your module has to decide what to say when it fails.

The other two engines have nothing shaped like this. MySQL has an event scheduler, which is SQL on a timetable with no code of yours in the server at all, and SQLite has no background process of any kind because the library is your program.
```quiz
id: q-bgw-what
question: What is a background worker?
options:
  - text: A process the postmaster starts, running a function from a library of yours, with no client and no statement
    correct: true
    explain: The process starts in your function and ends when it returns. Autovacuum, the logical replication launcher and parallel query workers are all of this kind.
  - text: A thread inside a backend that runs while the backend waits
    why: The server has no threads. A worker is a separate process with its own memory and its own connection.
  - text: A connection the server opens to itself
    why: A worker may connect to a database, but it is forked by the postmaster rather than connected over the network, and it has no client.
  - text: A statement the server runs on a timetable
    why: That is what an event is in the other engine. A worker is code, and it decides for itself when to run anything.
```
```quiz
id: q-bgw-register
question: Where may a worker be registered so that it exists for the life of the cluster?
options:
  - text: In the entry point, while the postmaster is loading the libraries named in shared_preload_libraries
    correct: true
    explain: That is the only place RegisterBackgroundWorker is legal, which is why such a worker needs the library in the preload setting and a restart.
  - text: In any session, with a function call
    why: A function call can register a dynamic worker, but a dynamic worker lasts as long as the worker does. The static registration is refused outside the postmaster.
  - text: With a row in a catalogue table
    why: There is no catalogue of workers. The postmaster keeps its list in memory, built while it reads the preload libraries.
  - text: In a setting that names the function to run
    why: There is no such setting. The function name is one field of a structure your C fills in.
```
```quiz
id: q-bgw-signals
question: What are the first things a worker does before any other work?
options:
  - text: Install handlers for the shutdown and reload signals, then unblock signals
    correct: true
    explain: A worker starts with every signal blocked. Until it unblocks them nothing can interrupt it, including a request to shut down, and the handlers have to be in place before that happens.
  - text: Connect to a database
    why: The connection comes after the signals. A worker that connects with signals still blocked cannot be asked to stop while it does it.
  - text: Start a transaction
    why: A transaction is needed around each statement, but not before the signals are set up.
  - text: Nothing in particular, because the postmaster has already done it
    why: The postmaster blocks the signals and leaves the rest to the worker. A worker that never unblocks them cannot be shut down.
```
```quiz
id: q-bgw-transaction
question: Why does a worker have to call StartTransactionCommand and push a snapshot around a statement when a C function called from SQL does not?
options:
  - text: Because a worker has no outer statement, so there is no transaction or snapshot to inherit
    correct: true
    explain: A backend opens the transaction and takes the snapshot before our code is reached. A worker is reached first, so it makes them itself.
  - text: Because SPI refuses to run without an explicit transaction
    why: SPI is happy inside the caller's transaction. The point is that a worker has no caller.
  - text: Because a worker runs as a different role
    why: The role is chosen at connection time and has nothing to do with transactions.
  - text: Because a worker cannot see committed data otherwise
    why: It would see nothing at all, because without a snapshot there is no view of the database to read from.
```
```quiz
id: q-bgw-restart
question: What does bgw_restart_time control?
options:
  - text: How long the postmaster waits before starting the worker again after it exits with a status other than zero
    correct: true
    explain: It is what happens after a failure, not a schedule. A worker that exits with zero has finished and is never restarted whatever the interval says.
  - text: How often the worker is started, as a timetable
    why: Nothing in the structure is a timetable. A worker that wants to do something every two seconds writes the loop itself.
  - text: How long the worker may run before the postmaster stops it
    why: There is no time limit on a worker. It runs until it returns or is asked to stop.
  - text: How long the registering backend waits for the worker to start
    why: That wait is a separate call, and it has no timeout of its own in the structure.
```
```quiz
id: q-bgw-terminate
question: A worker is terminated with pg_terminate_backend and its restart interval is five seconds. What happens?
options:
  - text: It shuts down cleanly and is not started again
    correct: true
    explain: The signal sets the shutdown flag, the loop sees it, and the worker exits with a status of zero. A clean exit means finished, so the interval does not apply.
  - text: It is started again five seconds later
    why: That is what happens after a crash. A terminated worker that handles the signal exits with zero, which the postmaster reads as finished.
  - text: It keeps running, because a worker cannot be terminated that way
    why: The function works on any process with a pid in the activity view, and a worker with a database connection has one.
  - text: The postmaster restarts the whole cluster
    why: A clean exit is not a crash. Nothing else in the cluster notices.
```
```quiz
id: q-bgw-slots
question: What does max_worker_processes count?
options:
  - text: Every background worker slot in the cluster, including the server's own workers and parallel query
    correct: true
    explain: It is one fixed array sized at startup. The logical replication launcher holds one of them before any module registers anything.
  - text: Workers per module
    why: There is no per module limit. One module can fill every slot.
  - text: Workers per database
    why: The slots are a property of the cluster, not of a database. A worker chooses its database after it starts.
  - text: Parallel workers only
    why: Parallel query takes its workers from this number, but so does everything else, which is why max_parallel_workers is a separate and smaller setting.
```
```quiz
id: q-bgw-dynamic
question: What does a function that registers a worker at run time have to do that the postmaster registration does not?
options:
  - text: Check whether a slot was free, and wait for the worker to start
    correct: true
    explain: The dynamic registration returns false when every slot is taken, and it only puts the worker in a slot, so the function waits on the handle to turn it into a running process.
  - text: Load the library first
    why: The postmaster resolves the library and the symbol when it starts the worker. The registering backend needs neither.
  - text: Create the worker's database
    why: The worker chooses a database for itself after it starts, and the database has to exist already in both cases.
  - text: Set bgw_restart_time to never
    why: A dynamic worker may have any restart interval. What it must set is the pid to notify, so that the wait can work.
```
```quiz
id: q-bgw-mysql
question: What does MySQL have in place of a background worker?
options:
  - text: The event scheduler, which runs SQL bodies on a timetable with no code of yours in the server
    correct: true
    explain: An event is a row in a catalogue with an interval and a status. The scheduler is a thread in the server that runs the bodies that are due.
  - text: A plugin interface for worker processes
    why: Its plugin interfaces are a fixed set, and none of them is a process of your own. There is no equivalent of registering a worker.
  - text: Nothing at all
    why: It has the event scheduler, which covers the common case of work with no client connected.
  - text: Procedures called by a trigger on a clock table
    why: There is no clock table and no such trigger. The scheduler is a feature of the server.
```

```task
id: p-bgw-worker
title: "A worker of your own"
folder: /home/learner/lab/bgw-t1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/bgw-t1
  cd /home/learner/lab/bgw-t1
  rm -f header.txt module.txt cluster.txt writing.txt
  rm -f obw.c Makefile make.log install.log initdb.log pg.log obw.so obw.o obw.bc
  if [ -d pgd ]; then pg_ctl -D pgd -m fast stop > /dev/null 2>&1; fi
  rm -rf pgd sock
  sudo rm -f /usr/lib/postgresql/18/lib/obw.so
  sudo rm -rf /usr/lib/postgresql/18/lib/bitcode/obw
  cat > obw.c <<'OBWC'
  #include "postgres.h"

  #include "access/xact.h"
  #include "executor/spi.h"
  #include "fmgr.h"
  #include "miscadmin.h"
  #include "pgstat.h"
  #include "postmaster/bgworker.h"
  #include "postmaster/interrupt.h"
  #include "storage/ipc.h"
  #include "storage/latch.h"
  #include "utils/builtins.h"
  #include "utils/guc.h"
  #include "utils/snapmgr.h"
  #include "utils/timestamp.h"
  #include "utils/wait_event.h"

  PG_MODULE_MAGIC;

  PGDLLEXPORT void obw_ticker(Datum main_arg);
  PGDLLEXPORT void obw_once(Datum main_arg);
  PGDLLEXPORT void obw_sleeper(Datum main_arg);
  PGDLLEXPORT void obw_crasher(Datum main_arg);

  #define OBW_NAPTIME 2000L

  /*
   * One statement, in a transaction of its own, the way a worker has to do it:
   * a worker has no outer transaction and no snapshot until it makes them.
   */
  static void
  obw_run(const char *sql)
  {
  	StartTransactionCommand();
  	SPI_connect();
  	PushActiveSnapshot(GetTransactionSnapshot());
  	pgstat_report_activity(STATE_RUNNING, sql);

  	(void) SPI_execute(sql, false, 0);

  	SPI_finish();
  	PopActiveSnapshot();
  	CommitTransactionCommand();
  	pgstat_report_activity(STATE_IDLE, NULL);
  }

  /*
   * The worker registered at postmaster start. It writes one row every two
   * seconds until it is asked to stop.
   */
  void
  obw_ticker(Datum main_arg)
  {
  	int32		arg = DatumGetInt32(main_arg);

  	pqsignal(SIGHUP, SignalHandlerForConfigReload);
  	pqsignal(SIGTERM, SignalHandlerForShutdownRequest);
  	BackgroundWorkerUnblockSignals();

  	ereport(LOG, (errmsg("obw: ticker started, argument %d", arg)));

  	BackgroundWorkerInitializeConnection("postgres", NULL, 0);

  	obw_run("create table if not exists obw_ticks "
  			"(id bigserial, who text, pid int, at timestamptz default now())");

  	while (!ShutdownRequestPending)
  	{
  		(void) WaitLatch(MyLatch,
  						 WL_LATCH_SET | WL_TIMEOUT | WL_EXIT_ON_PM_DEATH,
  						 OBW_NAPTIME,
  						 PG_WAIT_EXTENSION);
  		ResetLatch(MyLatch);

  		if (ConfigReloadPending)
  		{
  			ConfigReloadPending = false;
  			ProcessConfigFile(PGC_SIGHUP);
  			ereport(LOG, (errmsg("obw: ticker reread its settings")));
  		}

  		obw_run("insert into obw_ticks (who, pid) "
  				"values ('ticker', pg_backend_pid())");
  	}

  	ereport(LOG, (errmsg("obw: ticker shutting down")));
  	proc_exit(0);
  }

  /*
   * A worker registered at run time that does one job and leaves.
   */
  void
  obw_once(Datum main_arg)
  {
  	int32		arg = DatumGetInt32(main_arg);
  	char	   *sql;

  	pqsignal(SIGTERM, SignalHandlerForShutdownRequest);
  	BackgroundWorkerUnblockSignals();

  	ereport(LOG, (errmsg("obw: one job worker started, argument %d", arg)));

  	BackgroundWorkerInitializeConnection("postgres", NULL, 0);

  	sql = psprintf("insert into obw_ticks (who, pid) "
  				   "values ('one job %d', pg_backend_pid())", arg);
  	obw_run(sql);

  	ereport(LOG, (errmsg("obw: one job worker finished")));
  	proc_exit(0);
  }

  /*
   * A worker that holds its slot for a while and writes nothing.
   */
  void
  obw_sleeper(Datum main_arg)
  {
  	int32		seconds = DatumGetInt32(main_arg);
  	TimestampTz deadline;

  	pqsignal(SIGTERM, SignalHandlerForShutdownRequest);
  	BackgroundWorkerUnblockSignals();

  	ereport(LOG, (errmsg("obw: sleeper started for %d seconds", seconds)));

  	BackgroundWorkerInitializeConnection("postgres", NULL, 0);

  	deadline = GetCurrentTimestamp() + seconds * USECS_PER_SEC;

  	while (!ShutdownRequestPending)
  	{
  		long		left = (long) ((deadline - GetCurrentTimestamp()) / 1000);

  		if (left <= 0)
  			break;

  		ResetLatch(MyLatch);
  		(void) WaitLatch(MyLatch,
  						 WL_LATCH_SET | WL_TIMEOUT | WL_EXIT_ON_PM_DEATH,
  						 left,
  						 PG_WAIT_EXTENSION);
  	}

  	ereport(LOG, (errmsg("obw: sleeper finished")));
  	proc_exit(0);
  }

  /*
   * Registering a worker at run time, from an ordinary function call. The
   * function waits until the postmaster has started it and reports the pid.
   */
  static int32
  obw_start_at(const char *fn, const char *type, const char *name, int32 arg,
  			 int restart)
  {
  	BackgroundWorker worker;
  	BackgroundWorkerHandle *handle;
  	BgwHandleStatus status;
  	pid_t		pid;

  	memset(&worker, 0, sizeof(worker));
  	worker.bgw_flags = BGWORKER_SHMEM_ACCESS |
  		BGWORKER_BACKEND_DATABASE_CONNECTION;
  	worker.bgw_start_time = BgWorkerStart_RecoveryFinished;
  	worker.bgw_restart_time = restart;
  	snprintf(worker.bgw_library_name, MAXPGPATH, "obw");
  	snprintf(worker.bgw_function_name, BGW_MAXLEN, "%s", fn);
  	snprintf(worker.bgw_name, BGW_MAXLEN, "%s", name);
  	snprintf(worker.bgw_type, BGW_MAXLEN, "%s", type);
  	worker.bgw_main_arg = Int32GetDatum(arg);
  	worker.bgw_notify_pid = MyProcPid;

  	if (!RegisterDynamicBackgroundWorker(&worker, &handle))
  		ereport(ERROR,
  				(errcode(ERRCODE_INSUFFICIENT_RESOURCES),
  				 errmsg("obw: no slot for another worker"),
  				 errhint("Consider increasing max_worker_processes.")));

  	status = WaitForBackgroundWorkerStartup(handle, &pid);

  	if (status != BGWH_STARTED)
  		ereport(ERROR,
  				(errmsg("obw: the worker did not start, status %d",
  						(int) status)));

  	return (int32) pid;
  }

  static int32
  obw_start(const char *fn, const char *type, const char *name, int32 arg)
  {
  	return obw_start_at(fn, type, name, arg, BGW_NEVER_RESTART);
  }

  static int32
  obw_start_restarting(const char *fn, const char *type, const char *name,
  					 int32 arg)
  {
  	return obw_start_at(fn, type, name, arg, 5);
  }

  PG_FUNCTION_INFO_V1(obw_launch);

  Datum
  obw_launch(PG_FUNCTION_ARGS)
  {
  	int32		arg = PG_GETARG_INT32(0);

  	PG_RETURN_INT32(obw_start("obw_once", "obw once",
  							  "obw one job", arg));
  }

  /*
   * A worker that fails. It counts its own runs in the table, fails on the
   * first one, and gives up on the second.
   */
  void
  obw_crasher(Datum main_arg)
  {
  	int64		runs;
  	bool		isnull;

  	pqsignal(SIGTERM, SignalHandlerForShutdownRequest);
  	BackgroundWorkerUnblockSignals();

  	BackgroundWorkerInitializeConnection("postgres", NULL, 0);

  	StartTransactionCommand();
  	SPI_connect();
  	PushActiveSnapshot(GetTransactionSnapshot());

  	(void) SPI_execute("insert into obw_ticks (who, pid) "
  					   "values ('crasher', pg_backend_pid())", false, 0);
  	/* not read only: a read only execute cannot see the row just written */
  	(void) SPI_execute("select count(*) from obw_ticks where who = 'crasher'",
  					   false, 0);
  	runs = DatumGetInt64(SPI_getbinval(SPI_tuptable->vals[0],
  									   SPI_tuptable->tupdesc, 1, &isnull));

  	SPI_finish();
  	PopActiveSnapshot();
  	CommitTransactionCommand();

  	ereport(LOG, (errmsg("obw: crasher started, run %ld", (long) runs)));

  	if (runs < 2)
  	{
  		ereport(LOG, (errmsg("obw: crasher is about to fail")));
  		proc_exit(1);
  	}

  	ereport(LOG, (errmsg("obw: crasher is giving up")));
  	proc_exit(0);
  }

  PG_FUNCTION_INFO_V1(obw_launch_crasher);

  Datum
  obw_launch_crasher(PG_FUNCTION_ARGS)
  {
  	PG_RETURN_INT32(obw_start_restarting("obw_crasher", "obw crasher",
  										 "obw crasher", 0));
  }

  PG_FUNCTION_INFO_V1(obw_launch_sleeper);

  Datum
  obw_launch_sleeper(PG_FUNCTION_ARGS)
  {
  	int32		seconds = PG_GETARG_INT32(0);

  	PG_RETURN_INT32(obw_start("obw_sleeper", "obw sleeper",
  							  "obw sleeper", seconds));
  }

  /*
   * The only place a worker may be registered for postmaster start. This runs
   * in the postmaster, before any connection exists.
   */
  void
  _PG_init(void)
  {
  	BackgroundWorker worker;

  	if (!process_shared_preload_libraries_in_progress)
  	{
  		ereport(LOG, (errmsg("obw: loaded into a session, no worker registered")));
  		return;
  	}

  	memset(&worker, 0, sizeof(worker));
  	worker.bgw_flags = BGWORKER_SHMEM_ACCESS |
  		BGWORKER_BACKEND_DATABASE_CONNECTION;
  	worker.bgw_start_time = BgWorkerStart_RecoveryFinished;
  	worker.bgw_restart_time = 5;
  	snprintf(worker.bgw_library_name, MAXPGPATH, "obw");
  	snprintf(worker.bgw_function_name, BGW_MAXLEN, "obw_ticker");
  	snprintf(worker.bgw_name, BGW_MAXLEN, "obw ticker, every two seconds");
  	snprintf(worker.bgw_type, BGW_MAXLEN, "obw ticker");
  	worker.bgw_main_arg = Int32GetDatum(42);

  	RegisterBackgroundWorker(&worker);

  	ereport(LOG, (errmsg("obw: one worker registered from the postmaster")));
  }
  OBWC
  cat > Makefile <<'OBWMK'
  MODULES = obw
  PG_CONFIG = pg_config
  PGXS := $(shell $(PG_CONFIG) --pgxs)
  include $(PGXS)
  OBWMK
goal: |
  The lab folder holds the module from the lesson and its makefile. Read the header the feature is declared in, build and install the library, start a cluster of your own with the module preloaded, and watch the worker it registers.

  1. `header.txt` -- the line count of bgworker.h, every flag and constant it defines with its line number, the worker structure, the three start times, and how many lines declare something
  2. `module.txt` -- the line counts of the source and the makefile, the first line of every function in the module, the whole of the entry point, how many commands make ran, the install lines, and the mode and owner of the library
  3. `cluster.txt` -- the preload setting and the worker limit and the port of your cluster, how many lines are in its log, the two lines the module wrote, the worker in the activity view with its state and wait event, and the three processes of that kind the cluster has
  4. `writing.txt` -- that the worker's table has rows, the columns of that table, its first row with the pid and the time as booleans, how many pids have written to it, the worker's state and the start of the statement it last ran, and what pg_ctl says once the cluster is stopped
hints:
  - 'The header is under the directory pg_config --includedir-server prints, in postmaster.'
  - 'A cluster of your own needs a port, a socket directory you can write to, the module in shared_preload_libraries, and a log file.'
  - 'How many rows the worker has written depends on how long the cluster has been up, so wait for the first one rather than sleeping.'
  - 'The worker shows up in pg_stat_activity with the type the module gave it, and the statement it ran comes from its own activity report.'
solution: |
  cd /home/learner/lab/bgw-t1
  rm -f header.txt module.txt cluster.txt writing.txt
  H=$(pg_config --includedir-server)/postmaster/bgworker.h
  grep -c '' $H > header.txt
  grep -n "define BGWORKER_\|define BGW_" $H >> header.txt
  sed -n '/^typedef struct BackgroundWorker$/,/} BackgroundWorker;/p' $H >> header.txt
  grep -n "BgWorkerStart_" $H >> header.txt
  grep -c "^extern" $H >> header.txt
  grep -c '' obw.c Makefile > module.txt
  grep -n "^obw_\|^_PG_init" obw.c | tr '\n' ' ' >> module.txt
  echo >> module.txt
  sed -n '278,307p' obw.c >> module.txt
  make > make.log 2>&1
  grep -c '' make.log >> module.txt
  sudo make install 2>&1 | grep -E "install -c" | sed -E "s/ -c -m ([0-9]+) / mode \1 /" >> module.txt
  stat -c "%a %U:%G %n" /usr/lib/postgresql/18/lib/obw.so >> module.txt
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  mkdir -p sock
  printf "port = 5461\nunix_socket_directories = '/home/learner/lab/bgw-t1/sock'\nshared_preload_libraries = 'obw'\nmax_worker_processes = 4\nlogging_collector = off\nlog_line_prefix = ''\n" >> pgd/postgresql.conf
  pg_ctl -D pgd -l pg.log start > /dev/null
  Q="psql -w -X -h 127.0.0.1 -p 5461 -d postgres"
  $Q -tAc "show shared_preload_libraries" -tAc "show max_worker_processes" -tAc "show port" > cluster.txt
  grep -a -c '' pg.log >> cluster.txt
  grep -a "obw:" pg.log >> cluster.txt
  $Q -c "select backend_type, state, wait_event_type, wait_event from pg_stat_activity where backend_type like 'obw%'" >> cluster.txt
  $Q -c "select backend_type from pg_stat_activity where backend_type in ('obw ticker', 'logical replication launcher', 'autovacuum launcher') order by backend_type" >> cluster.txt
  N=0; I=0; while [ "$N" = "0" ] && [ $I -lt 60 ]; do N=$($Q -tAc "select count(*) from obw_ticks"); I=$((I+1)); sleep 0.5; done
  echo "the table has rows: $([ "$N" != "0" ] && echo yes || echo no)" > writing.txt
  $Q -c "\d obw_ticks" >> writing.txt
  $Q -c "select who, (pid > 0) as has_a_pid, (at < now()) as written_already from obw_ticks order by id limit 1" >> writing.txt
  $Q -tAc "select count(distinct pid) as pids_that_have_written from obw_ticks" >> writing.txt
  $Q -c "select backend_type, state, left(query, 24) as the_start_of_the_query from pg_stat_activity where backend_type = 'obw ticker'" >> writing.txt
  pg_ctl -D pgd -m fast stop > /dev/null
  pg_ctl -D pgd status 2>&1 | head -1 >> writing.txt
  sudo make uninstall > /dev/null 2>&1
checks:
  - name: "the header"
    run: cd /home/learner/lab/bgw-t1 && test -s header.txt && cat header.txt
    expect: |
      164
      42:#define BGWORKER_H
      53:#define BGWORKER_SHMEM_ACCESS						0x0001
      60:#define BGWORKER_BACKEND_DATABASE_CONNECTION		0x0002
      68:#define BGWORKER_CLASS_PARALLEL					0x0010
      84:#define BGW_DEFAULT_RESTART_INTERVAL	60
      85:#define BGW_NEVER_RESTART				-1
      86:#define BGW_MAXLEN						96
      87:#define BGW_EXTRALEN					128
      156:#define BGWORKER_BYPASS_ALLOWCONN 0x0001
      157:#define BGWORKER_BYPASS_ROLELOGINCHECK 0x0002
      typedef struct BackgroundWorker
      {
      	char		bgw_name[BGW_MAXLEN];
      	char		bgw_type[BGW_MAXLEN];
      	int			bgw_flags;
      	BgWorkerStartTime bgw_start_time;
      	int			bgw_restart_time;	/* in seconds, or BGW_NEVER_RESTART */
      	char		bgw_library_name[MAXPGPATH];
      	char		bgw_function_name[BGW_MAXLEN];
      	Datum		bgw_main_arg;
      	char		bgw_extra[BGW_EXTRALEN];
      	pid_t		bgw_notify_pid; /* SIGUSR1 this backend on start/stop */
      } BackgroundWorker;
      79:	BgWorkerStart_PostmasterStart,
      80:	BgWorkerStart_ConsistentState,
      81:	BgWorkerStart_RecoveryFinished,
      12
  - name: "the module"
    run: cd /home/learner/lab/bgw-t1 && test -s module.txt && cat module.txt
    expect: |
      obw.c:307
      Makefile:4
      32:obw_run(const char *sql) 52:obw_ticker(Datum main_arg) 94:obw_once(Datum main_arg) 118:obw_sleeper(Datum main_arg) 155:obw_start_at(const char *fn, const char *type, const char *name, int32 arg, 192:obw_start(const char *fn, const char *type, const char *name, int32 arg) 198:obw_start_restarting(const char *fn, const char *type, const char *name, 207:obw_launch(PG_FUNCTION_ARGS) 220:obw_crasher(Datum main_arg) 261:obw_launch_crasher(PG_FUNCTION_ARGS) 270:obw_launch_sleeper(PG_FUNCTION_ARGS) 283:_PG_init(void) 
      /*
       * The only place a worker may be registered for postmaster start. This runs
       * in the postmaster, before any connection exists.
       */
      void
      _PG_init(void)
      {
      	BackgroundWorker worker;

      	if (!process_shared_preload_libraries_in_progress)
      	{
      		ereport(LOG, (errmsg("obw: loaded into a session, no worker registered")));
      		return;
      	}

      	memset(&worker, 0, sizeof(worker));
      	worker.bgw_flags = BGWORKER_SHMEM_ACCESS |
      		BGWORKER_BACKEND_DATABASE_CONNECTION;
      	worker.bgw_start_time = BgWorkerStart_RecoveryFinished;
      	worker.bgw_restart_time = 5;
      	snprintf(worker.bgw_library_name, MAXPGPATH, "obw");
      	snprintf(worker.bgw_function_name, BGW_MAXLEN, "obw_ticker");
      	snprintf(worker.bgw_name, BGW_MAXLEN, "obw ticker, every two seconds");
      	snprintf(worker.bgw_type, BGW_MAXLEN, "obw ticker");
      	worker.bgw_main_arg = Int32GetDatum(42);

      	RegisterBackgroundWorker(&worker);

      	ereport(LOG, (errmsg("obw: one worker registered from the postmaster")));
      }
      3
      /usr/bin/install mode 755  obw.so '/usr/lib/postgresql/18/lib/'
      /usr/bin/install mode 644 obw.bc '/usr/lib/postgresql/18/lib/bitcode'/obw/./
      755 root:root /usr/lib/postgresql/18/lib/obw.so
  - name: "the cluster"
    run: cd /home/learner/lab/bgw-t1 && test -s cluster.txt && cat cluster.txt
    expect: |
      obw
      4
      5461
      8
      LOG:  obw: one worker registered from the postmaster
      LOG:  obw: ticker started, argument 42
       backend_type | state | wait_event_type | wait_event 
      --------------+-------+-----------------+------------
       obw ticker   | idle  | Extension       | Extension
      (1 row)

               backend_type         
      ------------------------------
       autovacuum launcher
       logical replication launcher
       obw ticker
      (3 rows)
  - name: "what it writes"
    run: cd /home/learner/lab/bgw-t1 && test -s writing.txt && cat writing.txt
    expect: |
      the table has rows: yes
                                           Table "public.obw_ticks"
       Column |           Type           | Collation | Nullable |                Default                
      --------+--------------------------+-----------+----------+---------------------------------------
       id     | bigint                   |           | not null | nextval('obw_ticks_id_seq'::regclass)
       who    | text                     |           |          | 
       pid    | integer                  |           |          | 
       at     | timestamp with time zone |           |          | now()

        who   | has_a_pid | written_already 
      --------+-----------+-----------------
       ticker | t         | t
      (1 row)

      1
       backend_type | state |  the_start_of_the_query  
      --------------+-------+--------------------------
       obw ticker   | idle  | insert into obw_ticks (w
      (1 row)

      pg_ctl: no server running
```

```task
id: p-bgw-slots
title: "One job, and the slots"
folder: /home/learner/lab/bgw-t2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/bgw-t2
  cd /home/learner/lab/bgw-t2
  rm -f jobs.txt slots.txt reload.txt crasher.txt
  rm -f obw.c Makefile make.log install.log initdb.log pg.log obw.so obw.o obw.bc
  if [ -d pgd ]; then pg_ctl -D pgd -m fast stop > /dev/null 2>&1; fi
  rm -rf pgd sock
  sudo rm -f /usr/lib/postgresql/18/lib/obw.so
  sudo rm -rf /usr/lib/postgresql/18/lib/bitcode/obw
  cat > obw.c <<'OBWC'
  #include "postgres.h"

  #include "access/xact.h"
  #include "executor/spi.h"
  #include "fmgr.h"
  #include "miscadmin.h"
  #include "pgstat.h"
  #include "postmaster/bgworker.h"
  #include "postmaster/interrupt.h"
  #include "storage/ipc.h"
  #include "storage/latch.h"
  #include "utils/builtins.h"
  #include "utils/guc.h"
  #include "utils/snapmgr.h"
  #include "utils/timestamp.h"
  #include "utils/wait_event.h"

  PG_MODULE_MAGIC;

  PGDLLEXPORT void obw_ticker(Datum main_arg);
  PGDLLEXPORT void obw_once(Datum main_arg);
  PGDLLEXPORT void obw_sleeper(Datum main_arg);
  PGDLLEXPORT void obw_crasher(Datum main_arg);

  #define OBW_NAPTIME 2000L

  /*
   * One statement, in a transaction of its own, the way a worker has to do it:
   * a worker has no outer transaction and no snapshot until it makes them.
   */
  static void
  obw_run(const char *sql)
  {
  	StartTransactionCommand();
  	SPI_connect();
  	PushActiveSnapshot(GetTransactionSnapshot());
  	pgstat_report_activity(STATE_RUNNING, sql);

  	(void) SPI_execute(sql, false, 0);

  	SPI_finish();
  	PopActiveSnapshot();
  	CommitTransactionCommand();
  	pgstat_report_activity(STATE_IDLE, NULL);
  }

  /*
   * The worker registered at postmaster start. It writes one row every two
   * seconds until it is asked to stop.
   */
  void
  obw_ticker(Datum main_arg)
  {
  	int32		arg = DatumGetInt32(main_arg);

  	pqsignal(SIGHUP, SignalHandlerForConfigReload);
  	pqsignal(SIGTERM, SignalHandlerForShutdownRequest);
  	BackgroundWorkerUnblockSignals();

  	ereport(LOG, (errmsg("obw: ticker started, argument %d", arg)));

  	BackgroundWorkerInitializeConnection("postgres", NULL, 0);

  	obw_run("create table if not exists obw_ticks "
  			"(id bigserial, who text, pid int, at timestamptz default now())");

  	while (!ShutdownRequestPending)
  	{
  		(void) WaitLatch(MyLatch,
  						 WL_LATCH_SET | WL_TIMEOUT | WL_EXIT_ON_PM_DEATH,
  						 OBW_NAPTIME,
  						 PG_WAIT_EXTENSION);
  		ResetLatch(MyLatch);

  		if (ConfigReloadPending)
  		{
  			ConfigReloadPending = false;
  			ProcessConfigFile(PGC_SIGHUP);
  			ereport(LOG, (errmsg("obw: ticker reread its settings")));
  		}

  		obw_run("insert into obw_ticks (who, pid) "
  				"values ('ticker', pg_backend_pid())");
  	}

  	ereport(LOG, (errmsg("obw: ticker shutting down")));
  	proc_exit(0);
  }

  /*
   * A worker registered at run time that does one job and leaves.
   */
  void
  obw_once(Datum main_arg)
  {
  	int32		arg = DatumGetInt32(main_arg);
  	char	   *sql;

  	pqsignal(SIGTERM, SignalHandlerForShutdownRequest);
  	BackgroundWorkerUnblockSignals();

  	ereport(LOG, (errmsg("obw: one job worker started, argument %d", arg)));

  	BackgroundWorkerInitializeConnection("postgres", NULL, 0);

  	sql = psprintf("insert into obw_ticks (who, pid) "
  				   "values ('one job %d', pg_backend_pid())", arg);
  	obw_run(sql);

  	ereport(LOG, (errmsg("obw: one job worker finished")));
  	proc_exit(0);
  }

  /*
   * A worker that holds its slot for a while and writes nothing.
   */
  void
  obw_sleeper(Datum main_arg)
  {
  	int32		seconds = DatumGetInt32(main_arg);
  	TimestampTz deadline;

  	pqsignal(SIGTERM, SignalHandlerForShutdownRequest);
  	BackgroundWorkerUnblockSignals();

  	ereport(LOG, (errmsg("obw: sleeper started for %d seconds", seconds)));

  	BackgroundWorkerInitializeConnection("postgres", NULL, 0);

  	deadline = GetCurrentTimestamp() + seconds * USECS_PER_SEC;

  	while (!ShutdownRequestPending)
  	{
  		long		left = (long) ((deadline - GetCurrentTimestamp()) / 1000);

  		if (left <= 0)
  			break;

  		ResetLatch(MyLatch);
  		(void) WaitLatch(MyLatch,
  						 WL_LATCH_SET | WL_TIMEOUT | WL_EXIT_ON_PM_DEATH,
  						 left,
  						 PG_WAIT_EXTENSION);
  	}

  	ereport(LOG, (errmsg("obw: sleeper finished")));
  	proc_exit(0);
  }

  /*
   * Registering a worker at run time, from an ordinary function call. The
   * function waits until the postmaster has started it and reports the pid.
   */
  static int32
  obw_start_at(const char *fn, const char *type, const char *name, int32 arg,
  			 int restart)
  {
  	BackgroundWorker worker;
  	BackgroundWorkerHandle *handle;
  	BgwHandleStatus status;
  	pid_t		pid;

  	memset(&worker, 0, sizeof(worker));
  	worker.bgw_flags = BGWORKER_SHMEM_ACCESS |
  		BGWORKER_BACKEND_DATABASE_CONNECTION;
  	worker.bgw_start_time = BgWorkerStart_RecoveryFinished;
  	worker.bgw_restart_time = restart;
  	snprintf(worker.bgw_library_name, MAXPGPATH, "obw");
  	snprintf(worker.bgw_function_name, BGW_MAXLEN, "%s", fn);
  	snprintf(worker.bgw_name, BGW_MAXLEN, "%s", name);
  	snprintf(worker.bgw_type, BGW_MAXLEN, "%s", type);
  	worker.bgw_main_arg = Int32GetDatum(arg);
  	worker.bgw_notify_pid = MyProcPid;

  	if (!RegisterDynamicBackgroundWorker(&worker, &handle))
  		ereport(ERROR,
  				(errcode(ERRCODE_INSUFFICIENT_RESOURCES),
  				 errmsg("obw: no slot for another worker"),
  				 errhint("Consider increasing max_worker_processes.")));

  	status = WaitForBackgroundWorkerStartup(handle, &pid);

  	if (status != BGWH_STARTED)
  		ereport(ERROR,
  				(errmsg("obw: the worker did not start, status %d",
  						(int) status)));

  	return (int32) pid;
  }

  static int32
  obw_start(const char *fn, const char *type, const char *name, int32 arg)
  {
  	return obw_start_at(fn, type, name, arg, BGW_NEVER_RESTART);
  }

  static int32
  obw_start_restarting(const char *fn, const char *type, const char *name,
  					 int32 arg)
  {
  	return obw_start_at(fn, type, name, arg, 5);
  }

  PG_FUNCTION_INFO_V1(obw_launch);

  Datum
  obw_launch(PG_FUNCTION_ARGS)
  {
  	int32		arg = PG_GETARG_INT32(0);

  	PG_RETURN_INT32(obw_start("obw_once", "obw once",
  							  "obw one job", arg));
  }

  /*
   * A worker that fails. It counts its own runs in the table, fails on the
   * first one, and gives up on the second.
   */
  void
  obw_crasher(Datum main_arg)
  {
  	int64		runs;
  	bool		isnull;

  	pqsignal(SIGTERM, SignalHandlerForShutdownRequest);
  	BackgroundWorkerUnblockSignals();

  	BackgroundWorkerInitializeConnection("postgres", NULL, 0);

  	StartTransactionCommand();
  	SPI_connect();
  	PushActiveSnapshot(GetTransactionSnapshot());

  	(void) SPI_execute("insert into obw_ticks (who, pid) "
  					   "values ('crasher', pg_backend_pid())", false, 0);
  	/* not read only: a read only execute cannot see the row just written */
  	(void) SPI_execute("select count(*) from obw_ticks where who = 'crasher'",
  					   false, 0);
  	runs = DatumGetInt64(SPI_getbinval(SPI_tuptable->vals[0],
  									   SPI_tuptable->tupdesc, 1, &isnull));

  	SPI_finish();
  	PopActiveSnapshot();
  	CommitTransactionCommand();

  	ereport(LOG, (errmsg("obw: crasher started, run %ld", (long) runs)));

  	if (runs < 2)
  	{
  		ereport(LOG, (errmsg("obw: crasher is about to fail")));
  		proc_exit(1);
  	}

  	ereport(LOG, (errmsg("obw: crasher is giving up")));
  	proc_exit(0);
  }

  PG_FUNCTION_INFO_V1(obw_launch_crasher);

  Datum
  obw_launch_crasher(PG_FUNCTION_ARGS)
  {
  	PG_RETURN_INT32(obw_start_restarting("obw_crasher", "obw crasher",
  										 "obw crasher", 0));
  }

  PG_FUNCTION_INFO_V1(obw_launch_sleeper);

  Datum
  obw_launch_sleeper(PG_FUNCTION_ARGS)
  {
  	int32		seconds = PG_GETARG_INT32(0);

  	PG_RETURN_INT32(obw_start("obw_sleeper", "obw sleeper",
  							  "obw sleeper", seconds));
  }

  /*
   * The only place a worker may be registered for postmaster start. This runs
   * in the postmaster, before any connection exists.
   */
  void
  _PG_init(void)
  {
  	BackgroundWorker worker;

  	if (!process_shared_preload_libraries_in_progress)
  	{
  		ereport(LOG, (errmsg("obw: loaded into a session, no worker registered")));
  		return;
  	}

  	memset(&worker, 0, sizeof(worker));
  	worker.bgw_flags = BGWORKER_SHMEM_ACCESS |
  		BGWORKER_BACKEND_DATABASE_CONNECTION;
  	worker.bgw_start_time = BgWorkerStart_RecoveryFinished;
  	worker.bgw_restart_time = 5;
  	snprintf(worker.bgw_library_name, MAXPGPATH, "obw");
  	snprintf(worker.bgw_function_name, BGW_MAXLEN, "obw_ticker");
  	snprintf(worker.bgw_name, BGW_MAXLEN, "obw ticker, every two seconds");
  	snprintf(worker.bgw_type, BGW_MAXLEN, "obw ticker");
  	worker.bgw_main_arg = Int32GetDatum(42);

  	RegisterBackgroundWorker(&worker);

  	ereport(LOG, (errmsg("obw: one worker registered from the postmaster")));
  }
  OBWC
  cat > Makefile <<'OBWMK'
  MODULES = obw
  PG_CONFIG = pg_config
  PGXS := $(shell $(PG_CONFIG) --pgxs)
  include $(PGXS)
  OBWMK
goal: |
  The same module and a cluster of your own again, this time for the workers a function call starts. Run one job, fill the slots, reload the settings under a running worker, and let one fail.

  1. `jobs.txt` -- the three function rows with their kind and strictness, the three lines of the starter that register and wait, the pid that came back from one job, the row that worker wrote, the two lines it logged, and how many of them are left afterwards
  2. `slots.txt` -- two workers that hold a slot for twelve seconds, the refusal the third gets with its hint, the workers in the activity view grouped by type, the statement the log recorded beside the error, that the slots are free again, and a worker started once they are
  3. `reload.txt` -- how many lines of the module are about the reload signal, the reload itself, and the line the worker wrote when it acted on it
  4. `crasher.txt` -- a worker registered to be restarted, the lines it and the postmaster wrote with the pid masked, how many times it exited with a failure, how many are left, how many files the install put in place, how many rows it wrote, and how many are left
hints:
  - 'A worker that holds a slot can be waited for with a poll on pg_stat_activity rather than a sleep.'
  - 'Four worker processes in the cluster, and the logical replication launcher and your ticker have two of them.'
  - 'Reloading the configuration is pg_reload_conf, and the worker writes its line within one tick.'
  - 'A pid is different on every run, so mask it out of the log lines with sed before the file is written.'
solution: |
  cd /home/learner/lab/bgw-t2
  rm -f jobs.txt slots.txt reload.txt crasher.txt
  make > make.log 2>&1
  sudo make install > install.log 2>&1
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  mkdir -p sock
  printf "port = 5462\nunix_socket_directories = '/home/learner/lab/bgw-t2/sock'\nshared_preload_libraries = 'obw'\nmax_worker_processes = 4\nlogging_collector = off\nlog_line_prefix = ''\n" >> pgd/postgresql.conf
  pg_ctl -D pgd -l pg.log start > /dev/null
  Q="psql -w -X -h 127.0.0.1 -p 5462 -d postgres"
  $Q -q -c "create function obw_launch(int) returns int as 'obw', 'obw_launch' language c strict" -c "create function obw_launch_sleeper(int) returns int as 'obw', 'obw_launch_sleeper' language c strict" -c "create function obw_launch_crasher() returns int as 'obw', 'obw_launch_crasher' language c"
  $Q -tAc "select proname, prokind, proisstrict from pg_proc where probin = 'obw' order by proname" > jobs.txt
  sed -n '150,189p' obw.c | grep -n "RegisterDynamicBackgroundWorker\|WaitForBackgroundWorkerStartup\|bgw_notify_pid" >> jobs.txt
  $Q -tAc "select obw_launch(7) > 0 as a_pid_came_back" >> jobs.txt
  $Q -tAc "select count(*) as rows_the_one_job_worker_wrote from obw_ticks where who = 'one job 7'" >> jobs.txt
  grep -a "one job" pg.log >> jobs.txt
  $Q -tAc "select count(*) as one_job_workers_now from pg_stat_activity where backend_type = 'obw once'" >> jobs.txt
  $Q -tAc "select obw_launch_sleeper(12) > 0 as the_first_sleeper" > slots.txt
  $Q -tAc "select obw_launch_sleeper(12) > 0 as the_second_sleeper" >> slots.txt
  $Q -c "select obw_launch_sleeper(12)" >> slots.txt 2>&1
  $Q -c "select backend_type, count(*) from pg_stat_activity where backend_type like 'obw%' group by backend_type order by backend_type" >> slots.txt
  grep -a "STATEMENT:  select obw_launch_sleeper" pg.log >> slots.txt
  N=1; I=0; while [ "$N" != "0" ] && [ $I -lt 80 ]; do N=$($Q -tAc "select count(*) from pg_stat_activity where backend_type = 'obw sleeper'"); I=$((I+1)); sleep 0.5; done
  echo "sleepers left: $N" >> slots.txt
  $Q -tAc "select obw_launch(8) > 0 as a_slot_again" >> slots.txt
  grep -c "SignalHandlerForConfigReload\|ConfigReloadPending\|ProcessConfigFile" obw.c > reload.txt
  $Q -tAc "select pg_reload_conf() as reloaded" >> reload.txt
  S=0; I=0; while [ "$S" != "1" ] && [ $I -lt 40 ]; do S=$(grep -a -c "reread its settings" pg.log); I=$((I+1)); sleep 0.5; done
  echo "lines saying the ticker reread its settings: $S" >> reload.txt
  $Q -tAc "select obw_launch_crasher() > 0 as the_crasher_started" > crasher.txt
  S=0; I=0; while [ "$S" != "1" ] && [ $I -lt 80 ]; do S=$(grep -a -c "giving up" pg.log); I=$((I+1)); sleep 0.5; done
  echo "lines saying it gave up: $S" >> crasher.txt
  grep -a "crasher" pg.log | sed -E "s/\(PID [0-9]+\)/(PID <the pid>)/" >> crasher.txt
  grep -a -c "exited with exit code 1" pg.log >> crasher.txt
  $Q -tAc "select count(*) as crashers_now from pg_stat_activity where backend_type = 'obw crasher'" >> crasher.txt
  $Q -tAc "select count(*) as rows_the_crasher_wrote from obw_ticks where who = 'crasher'" >> crasher.txt
  grep -c "install -c" install.log >> crasher.txt
  pg_ctl -D pgd -m fast stop > /dev/null
  sudo make uninstall > /dev/null 2>&1
checks:
  - name: "the jobs"
    run: cd /home/learner/lab/bgw-t2 && test -s jobs.txt && cat jobs.txt
    expect: |
      obw_launch|f|t
      obw_launch_crasher|f|f
      obw_launch_sleeper|f|t
      24:	worker.bgw_notify_pid = MyProcPid;
      26:	if (!RegisterDynamicBackgroundWorker(&worker, &handle))
      32:	status = WaitForBackgroundWorkerStartup(handle, &pid);
      t
      1
      LOG:  obw: one job worker started, argument 7
      LOG:  obw: one job worker finished
      0
  - name: "the slots"
    run: cd /home/learner/lab/bgw-t2 && test -s slots.txt && cat slots.txt
    expect: |
      t
      t
      ERROR:  obw: no slot for another worker
      HINT:  Consider increasing max_worker_processes.
       backend_type | count 
      --------------+-------
       obw sleeper  |     2
       obw ticker   |     1
      (2 rows)

      STATEMENT:  select obw_launch_sleeper(12)
      sleepers left: 0
      t
  - name: "the reload"
    run: cd /home/learner/lab/bgw-t2 && test -s reload.txt && cat reload.txt
    expect: |
      4
      t
      lines saying the ticker reread its settings: 1
  - name: "the crasher"
    run: cd /home/learner/lab/bgw-t2 && test -s crasher.txt && cat crasher.txt
    expect: |
      t
      lines saying it gave up: 1
      LOG:  obw: crasher started, run 1
      LOG:  obw: crasher is about to fail
      LOG:  background worker "obw crasher" (PID <the pid>) exited with exit code 1
      LOG:  obw: crasher started, run 2
      LOG:  obw: crasher is giving up
      1
      0
      2
      2
```

```task
id: p-bgw-stop
title: "Stopping, starting, and the other engines"
folder: /home/learner/lab/bgw-t3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/bgw-t3
  cd /home/learner/lab/bgw-t3
  rm -f stopping.txt back.txt session.txt others.txt
  rm -f obw.c Makefile make.log install.log initdb.log pg.log obw.so obw.o obw.bc
  if [ -d pgd ]; then pg_ctl -D pgd -m fast stop > /dev/null 2>&1; fi
  rm -rf pgd sock
  sudo rm -f /usr/lib/postgresql/18/lib/obw.so
  sudo rm -rf /usr/lib/postgresql/18/lib/bitcode/obw
  mysql learner -e "drop event if exists obw_e; drop table if exists obw_t" > /dev/null 2>&1
  rm -f /var/tmp/bgw3.db
  cat > obw.c <<'OBWC'
  #include "postgres.h"

  #include "access/xact.h"
  #include "executor/spi.h"
  #include "fmgr.h"
  #include "miscadmin.h"
  #include "pgstat.h"
  #include "postmaster/bgworker.h"
  #include "postmaster/interrupt.h"
  #include "storage/ipc.h"
  #include "storage/latch.h"
  #include "utils/builtins.h"
  #include "utils/guc.h"
  #include "utils/snapmgr.h"
  #include "utils/timestamp.h"
  #include "utils/wait_event.h"

  PG_MODULE_MAGIC;

  PGDLLEXPORT void obw_ticker(Datum main_arg);
  PGDLLEXPORT void obw_once(Datum main_arg);
  PGDLLEXPORT void obw_sleeper(Datum main_arg);
  PGDLLEXPORT void obw_crasher(Datum main_arg);

  #define OBW_NAPTIME 2000L

  /*
   * One statement, in a transaction of its own, the way a worker has to do it:
   * a worker has no outer transaction and no snapshot until it makes them.
   */
  static void
  obw_run(const char *sql)
  {
  	StartTransactionCommand();
  	SPI_connect();
  	PushActiveSnapshot(GetTransactionSnapshot());
  	pgstat_report_activity(STATE_RUNNING, sql);

  	(void) SPI_execute(sql, false, 0);

  	SPI_finish();
  	PopActiveSnapshot();
  	CommitTransactionCommand();
  	pgstat_report_activity(STATE_IDLE, NULL);
  }

  /*
   * The worker registered at postmaster start. It writes one row every two
   * seconds until it is asked to stop.
   */
  void
  obw_ticker(Datum main_arg)
  {
  	int32		arg = DatumGetInt32(main_arg);

  	pqsignal(SIGHUP, SignalHandlerForConfigReload);
  	pqsignal(SIGTERM, SignalHandlerForShutdownRequest);
  	BackgroundWorkerUnblockSignals();

  	ereport(LOG, (errmsg("obw: ticker started, argument %d", arg)));

  	BackgroundWorkerInitializeConnection("postgres", NULL, 0);

  	obw_run("create table if not exists obw_ticks "
  			"(id bigserial, who text, pid int, at timestamptz default now())");

  	while (!ShutdownRequestPending)
  	{
  		(void) WaitLatch(MyLatch,
  						 WL_LATCH_SET | WL_TIMEOUT | WL_EXIT_ON_PM_DEATH,
  						 OBW_NAPTIME,
  						 PG_WAIT_EXTENSION);
  		ResetLatch(MyLatch);

  		if (ConfigReloadPending)
  		{
  			ConfigReloadPending = false;
  			ProcessConfigFile(PGC_SIGHUP);
  			ereport(LOG, (errmsg("obw: ticker reread its settings")));
  		}

  		obw_run("insert into obw_ticks (who, pid) "
  				"values ('ticker', pg_backend_pid())");
  	}

  	ereport(LOG, (errmsg("obw: ticker shutting down")));
  	proc_exit(0);
  }

  /*
   * A worker registered at run time that does one job and leaves.
   */
  void
  obw_once(Datum main_arg)
  {
  	int32		arg = DatumGetInt32(main_arg);
  	char	   *sql;

  	pqsignal(SIGTERM, SignalHandlerForShutdownRequest);
  	BackgroundWorkerUnblockSignals();

  	ereport(LOG, (errmsg("obw: one job worker started, argument %d", arg)));

  	BackgroundWorkerInitializeConnection("postgres", NULL, 0);

  	sql = psprintf("insert into obw_ticks (who, pid) "
  				   "values ('one job %d', pg_backend_pid())", arg);
  	obw_run(sql);

  	ereport(LOG, (errmsg("obw: one job worker finished")));
  	proc_exit(0);
  }

  /*
   * A worker that holds its slot for a while and writes nothing.
   */
  void
  obw_sleeper(Datum main_arg)
  {
  	int32		seconds = DatumGetInt32(main_arg);
  	TimestampTz deadline;

  	pqsignal(SIGTERM, SignalHandlerForShutdownRequest);
  	BackgroundWorkerUnblockSignals();

  	ereport(LOG, (errmsg("obw: sleeper started for %d seconds", seconds)));

  	BackgroundWorkerInitializeConnection("postgres", NULL, 0);

  	deadline = GetCurrentTimestamp() + seconds * USECS_PER_SEC;

  	while (!ShutdownRequestPending)
  	{
  		long		left = (long) ((deadline - GetCurrentTimestamp()) / 1000);

  		if (left <= 0)
  			break;

  		ResetLatch(MyLatch);
  		(void) WaitLatch(MyLatch,
  						 WL_LATCH_SET | WL_TIMEOUT | WL_EXIT_ON_PM_DEATH,
  						 left,
  						 PG_WAIT_EXTENSION);
  	}

  	ereport(LOG, (errmsg("obw: sleeper finished")));
  	proc_exit(0);
  }

  /*
   * Registering a worker at run time, from an ordinary function call. The
   * function waits until the postmaster has started it and reports the pid.
   */
  static int32
  obw_start_at(const char *fn, const char *type, const char *name, int32 arg,
  			 int restart)
  {
  	BackgroundWorker worker;
  	BackgroundWorkerHandle *handle;
  	BgwHandleStatus status;
  	pid_t		pid;

  	memset(&worker, 0, sizeof(worker));
  	worker.bgw_flags = BGWORKER_SHMEM_ACCESS |
  		BGWORKER_BACKEND_DATABASE_CONNECTION;
  	worker.bgw_start_time = BgWorkerStart_RecoveryFinished;
  	worker.bgw_restart_time = restart;
  	snprintf(worker.bgw_library_name, MAXPGPATH, "obw");
  	snprintf(worker.bgw_function_name, BGW_MAXLEN, "%s", fn);
  	snprintf(worker.bgw_name, BGW_MAXLEN, "%s", name);
  	snprintf(worker.bgw_type, BGW_MAXLEN, "%s", type);
  	worker.bgw_main_arg = Int32GetDatum(arg);
  	worker.bgw_notify_pid = MyProcPid;

  	if (!RegisterDynamicBackgroundWorker(&worker, &handle))
  		ereport(ERROR,
  				(errcode(ERRCODE_INSUFFICIENT_RESOURCES),
  				 errmsg("obw: no slot for another worker"),
  				 errhint("Consider increasing max_worker_processes.")));

  	status = WaitForBackgroundWorkerStartup(handle, &pid);

  	if (status != BGWH_STARTED)
  		ereport(ERROR,
  				(errmsg("obw: the worker did not start, status %d",
  						(int) status)));

  	return (int32) pid;
  }

  static int32
  obw_start(const char *fn, const char *type, const char *name, int32 arg)
  {
  	return obw_start_at(fn, type, name, arg, BGW_NEVER_RESTART);
  }

  static int32
  obw_start_restarting(const char *fn, const char *type, const char *name,
  					 int32 arg)
  {
  	return obw_start_at(fn, type, name, arg, 5);
  }

  PG_FUNCTION_INFO_V1(obw_launch);

  Datum
  obw_launch(PG_FUNCTION_ARGS)
  {
  	int32		arg = PG_GETARG_INT32(0);

  	PG_RETURN_INT32(obw_start("obw_once", "obw once",
  							  "obw one job", arg));
  }

  /*
   * A worker that fails. It counts its own runs in the table, fails on the
   * first one, and gives up on the second.
   */
  void
  obw_crasher(Datum main_arg)
  {
  	int64		runs;
  	bool		isnull;

  	pqsignal(SIGTERM, SignalHandlerForShutdownRequest);
  	BackgroundWorkerUnblockSignals();

  	BackgroundWorkerInitializeConnection("postgres", NULL, 0);

  	StartTransactionCommand();
  	SPI_connect();
  	PushActiveSnapshot(GetTransactionSnapshot());

  	(void) SPI_execute("insert into obw_ticks (who, pid) "
  					   "values ('crasher', pg_backend_pid())", false, 0);
  	/* not read only: a read only execute cannot see the row just written */
  	(void) SPI_execute("select count(*) from obw_ticks where who = 'crasher'",
  					   false, 0);
  	runs = DatumGetInt64(SPI_getbinval(SPI_tuptable->vals[0],
  									   SPI_tuptable->tupdesc, 1, &isnull));

  	SPI_finish();
  	PopActiveSnapshot();
  	CommitTransactionCommand();

  	ereport(LOG, (errmsg("obw: crasher started, run %ld", (long) runs)));

  	if (runs < 2)
  	{
  		ereport(LOG, (errmsg("obw: crasher is about to fail")));
  		proc_exit(1);
  	}

  	ereport(LOG, (errmsg("obw: crasher is giving up")));
  	proc_exit(0);
  }

  PG_FUNCTION_INFO_V1(obw_launch_crasher);

  Datum
  obw_launch_crasher(PG_FUNCTION_ARGS)
  {
  	PG_RETURN_INT32(obw_start_restarting("obw_crasher", "obw crasher",
  										 "obw crasher", 0));
  }

  PG_FUNCTION_INFO_V1(obw_launch_sleeper);

  Datum
  obw_launch_sleeper(PG_FUNCTION_ARGS)
  {
  	int32		seconds = PG_GETARG_INT32(0);

  	PG_RETURN_INT32(obw_start("obw_sleeper", "obw sleeper",
  							  "obw sleeper", seconds));
  }

  /*
   * The only place a worker may be registered for postmaster start. This runs
   * in the postmaster, before any connection exists.
   */
  void
  _PG_init(void)
  {
  	BackgroundWorker worker;

  	if (!process_shared_preload_libraries_in_progress)
  	{
  		ereport(LOG, (errmsg("obw: loaded into a session, no worker registered")));
  		return;
  	}

  	memset(&worker, 0, sizeof(worker));
  	worker.bgw_flags = BGWORKER_SHMEM_ACCESS |
  		BGWORKER_BACKEND_DATABASE_CONNECTION;
  	worker.bgw_start_time = BgWorkerStart_RecoveryFinished;
  	worker.bgw_restart_time = 5;
  	snprintf(worker.bgw_library_name, MAXPGPATH, "obw");
  	snprintf(worker.bgw_function_name, BGW_MAXLEN, "obw_ticker");
  	snprintf(worker.bgw_name, BGW_MAXLEN, "obw ticker, every two seconds");
  	snprintf(worker.bgw_type, BGW_MAXLEN, "obw ticker");
  	worker.bgw_main_arg = Int32GetDatum(42);

  	RegisterBackgroundWorker(&worker);

  	ereport(LOG, (errmsg("obw: one worker registered from the postmaster")));
  }
  OBWC
  cat > Makefile <<'OBWMK'
  MODULES = obw
  PG_CONFIG = pg_config
  PGXS := $(shell $(PG_CONFIG) --pgxs)
  include $(PGXS)
  OBWMK
goal: |
  The module one last time, for what stops a worker and what brings it back, and then what the other two engines have instead.

  1. `stopping.txt` -- the two lines of the module that set a restart interval, the worker in the activity view, the answer terminating it gives, the line it wrote on its way out, how many are running eight seconds later, and how many lines say one ever started
  2. `back.txt` -- how many workers there are after the cluster is restarted, how many lines say one started, how many pids have written as the ticker, and what loading the library by hand does in a cluster that already preloads it
  3. `session.txt` -- the preload setting commented out, what the server reports for it after a restart, how many workers there are, what loading the library by hand does now, how many workers that made, a worker started by a function call with no preload at all, the row it wrote, and every line the module wrote grouped
  4. `others.txt` -- the MySQL scheduler setting, an event with its interval and status, that it has run, the same event disabled, the SQLite thread limit set and read back and read again on a new connection, the checkpoint setting, and then the counts that prove nothing is left in any of the three engines
hints:
  - 'A worker that handles the shutdown signal exits cleanly, and a clean exit is not a failure.'
  - 'Eight seconds is longer than the five second restart interval in the structure, which is the point of waiting that long.'
  - 'current_setting with nullif and coalesce turns an empty setting into a word.'
  - 'The scheduler is already on, so an event with an interval of one second runs on its own and you only have to wait for it.'
solution: |
  cd /home/learner/lab/bgw-t3
  rm -f stopping.txt back.txt session.txt others.txt
  make > make.log 2>&1
  sudo make install > install.log 2>&1
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  mkdir -p sock
  printf "port = 5463\nunix_socket_directories = '/home/learner/lab/bgw-t3/sock'\nshared_preload_libraries = 'obw'\nmax_worker_processes = 4\nlogging_collector = off\nlog_line_prefix = ''\n" >> pgd/postgresql.conf
  pg_ctl -D pgd -l pg.log start > /dev/null
  Q="psql -w -X -h 127.0.0.1 -p 5463 -d postgres"
  $Q -q -c "create function obw_launch(int) returns int as 'obw', 'obw_launch' language c strict"
  N=0; I=0; while [ "$N" = "0" ] && [ $I -lt 60 ]; do N=$($Q -tAc "select count(*) from obw_ticks"); I=$((I+1)); sleep 0.5; done
  grep -n "bgw_restart_time" obw.c | tr '\n' ' ' > stopping.txt
  echo >> stopping.txt
  $Q -c "select backend_type, state, wait_event_type from pg_stat_activity where backend_type like 'obw%'" >> stopping.txt
  P=$($Q -tAc "select pid from pg_stat_activity where backend_type = 'obw ticker'")
  $Q -tAc "select pg_terminate_backend($P) as asked_the_ticker_to_stop" >> stopping.txt
  S=0; I=0; while [ "$S" != "1" ] && [ $I -lt 40 ]; do S=$(grep -a -c "ticker shutting down" pg.log); I=$((I+1)); sleep 0.5; done
  echo "lines saying the ticker shut down: $S" >> stopping.txt
  sleep 8
  $Q -tAc "select count(*) as tickers_now from pg_stat_activity where backend_type = 'obw ticker'" >> stopping.txt
  grep -a -c "ticker started" pg.log >> stopping.txt
  pg_ctl -D pgd -l pg.log -m fast restart > /dev/null
  N=0; I=0; while [ "$N" = "0" ] && [ $I -lt 60 ]; do N=$($Q -tAc "select count(*) from pg_stat_activity where backend_type = 'obw ticker'"); I=$((I+1)); sleep 0.5; done
  echo "tickers after a restart: $N" > back.txt
  grep -a -c "ticker started" pg.log >> back.txt
  N=1; I=0; while [ "$N" != "2" ] && [ $I -lt 60 ]; do N=$($Q -tAc "select count(distinct pid) from obw_ticks where who = 'ticker'"); I=$((I+1)); sleep 0.5; done
  echo "pids that have written as the ticker: $N" >> back.txt
  $Q -c "load 'obw'" >> back.txt
  grep -a -c "loaded into a session, no worker registered" pg.log >> back.txt
  sed -i "s/^shared_preload_libraries/#shared_preload_libraries/" pgd/postgresql.conf
  grep -n "shared_preload_libraries" pgd/postgresql.conf | tail -1 > session.txt
  pg_ctl -D pgd -l pg.log -m fast restart > /dev/null
  $Q -tAc "select coalesce(nullif(current_setting('shared_preload_libraries'), ''), 'nothing') as preloaded" >> session.txt
  $Q -tAc "select count(*) as tickers_without_the_preload from pg_stat_activity where backend_type = 'obw ticker'" >> session.txt
  $Q -c "load 'obw'" >> session.txt
  grep -a -c "loaded into a session, no worker registered" pg.log >> session.txt
  $Q -tAc "select count(*) as tickers_after_the_load from pg_stat_activity where backend_type = 'obw ticker'" >> session.txt
  $Q -tAc "select obw_launch(9) > 0 as a_dynamic_worker_with_no_preload" >> session.txt
  $Q -tAc "select count(*) as rows_from_the_last_job from obw_ticks where who = 'one job 9'" >> session.txt
  pg_ctl -D pgd -m fast stop > /dev/null
  grep -a "obw:" pg.log | sort | uniq -c | sed -E "s/^ +//" | sed -E "s/run [0-9]+/run <the run>/" | sort -k2 >> session.txt
  mysql learner -e "show variables like 'event_scheduler'" > others.txt
  mysql learner -e "create table obw_t (a int); create event obw_e on schedule every 1 second do insert into obw_t values (1)"
  mysql learner -e "select event_name, event_type, interval_value, interval_field, status, on_completion from information_schema.events where event_schema = 'learner'" >> others.txt
  N=0; I=0; while [ "$N" = "0" ] && [ $I -lt 40 ]; do N=$(mysql learner -N -e "select count(*) from obw_t"); I=$((I+1)); sleep 0.5; done
  echo "the event has written: $([ "$N" != "0" ] && echo yes || echo no)" >> others.txt
  mysql learner -e "select (last_executed is not null) as it_has_run from information_schema.events where event_schema = 'learner'" >> others.txt
  mysql learner -e "alter event obw_e disable; select status from information_schema.events where event_schema = 'learner'" >> others.txt
  sqlite3 /var/tmp/bgw3.db "create table t (a int)" "pragma threads" "pragma threads = 4" "pragma threads" >> others.txt
  sqlite3 /var/tmp/bgw3.db "pragma threads" "pragma wal_autocheckpoint" >> others.txt
  mysql learner -e "drop event obw_e; drop table obw_t"
  sqlite3 /var/tmp/bgw3.db "drop table t"
  mysql learner -e "select count(*) as mysql_events from information_schema.events where event_schema = 'learner'" >> others.txt
  pgrep -c -x postgres >> others.txt
  ls -1 /dev/shm | grep -c '' >> others.txt
  sudo make uninstall > /dev/null 2>&1
checks:
  - name: "stopping it"
    run: cd /home/learner/lab/bgw-t3 && test -s stopping.txt && cat stopping.txt
    expect: |
      167:	worker.bgw_restart_time = restart; 297:	worker.bgw_restart_time = 5; 
       backend_type | state | wait_event_type 
      --------------+-------+-----------------
       obw ticker   | idle  | Extension
      (1 row)

      t
      lines saying the ticker shut down: 1
      0
      1
  - name: "getting it back"
    run: cd /home/learner/lab/bgw-t3 && test -s back.txt && cat back.txt
    expect: |
      tickers after a restart: 1
      2
      pids that have written as the ticker: 2
      LOAD
      0
  - name: "what a session cannot do"
    run: cd /home/learner/lab/bgw-t3 && test -s session.txt && cat session.txt
    expect: |
      892:#shared_preload_libraries = 'obw'
      nothing
      0
      LOAD
      1
      0
      t
      1
      3 LOG:  obw: loaded into a session, no worker registered
      1 LOG:  obw: one job worker finished
      1 LOG:  obw: one job worker started, argument 9
      2 LOG:  obw: one worker registered from the postmaster
      2 LOG:  obw: ticker shutting down
      2 LOG:  obw: ticker started, argument 42
  - name: "the other engines"
    run: cd /home/learner/lab/bgw-t3 && test -s others.txt && cat others.txt
    expect: |
      Variable_name	Value
      event_scheduler	ON
      EVENT_NAME	EVENT_TYPE	INTERVAL_VALUE	INTERVAL_FIELD	STATUS	ON_COMPLETION
      obw_e	RECURRING	1	SECOND	ENABLED	NOT PRESERVE
      the event has written: yes
      it_has_run
      1
      STATUS
      DISABLED
      0
      4
      4
      0
      1000
      mysql_events
      0
      9
      2
```
