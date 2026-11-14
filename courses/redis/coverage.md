# What of Redis this course covers

Every command Redis Open Source 8.10.3 lists in `COMMAND DOCS`, and every page of the Redis
documentation, goes to the lesson that teaches it, or says why the course leaves it out. A row
ending in `*` answers for every page under it. `bun tools/coverage.ts check <module>` lists what a
module's lessons never mention, and `commands` and `pages` refuse a command or a page with no row.

## Commands

| Command | Group | Since | Lesson or exclusion |
| --- | --- | --- | --- |
| `_FT.CONFIG` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.CONFIG GET` | module | 1.0.0 | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.CONFIG HELP` | module | 1.0.0 | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.CONFIG SET` | module | 1.0.0 | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG _FT.AGGREGATE` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG _FT.HYBRID` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG _FT.PROFILE` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG _FT.SEARCH` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG BG_SCAN_CONTROLLER` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG CLEAR_PENDING_TOPOLOGY` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG COORD_THREADS` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG DELETE_LOCAL_COORD_CURSORS` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG DELETE_LOCAL_CURSORS` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG DISK_FLUSH` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG DISK_IO_CONTROL` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG DOCIDTOID` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG DOCINFO` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG DUMP_DELETED_IDS` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG DUMP_GEOMIDX` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG DUMP_HNSW` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG DUMP_INVIDX` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG DUMP_NUMIDX` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG DUMP_NUMIDXTREE` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG DUMP_PHONETIC_HASH` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG DUMP_PREFIX_TRIE` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG DUMP_SCHEMA` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG DUMP_SUFFIX_TRIE` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG DUMP_TAGIDX` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG DUMP_TERMS` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG FT.AGGREGATE` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG FT.HYBRID` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG FT.PROFILE` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG FT.SEARCH` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG GC_CLEAN_NUMERIC` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG GC_CONTINUE_SCHEDULE` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG GC_FORCEBGINVOKE` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG GC_FORCEINVOKE` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG GC_STOP_SCHEDULE` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG GC_WAIT_FOR_JOBS` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG GET_HIDE_USER_DATA_FROM_LOGS` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG GET_MAX_DOC_ID` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG GIT_SHA` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG HELP` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG IDTODOCID` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG INDEXER_SLEEP_BEFORE_YIELD_MICROS` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG INDEXES` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG INFO` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG INFO_TAGIDX` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG INVIDX_SUMMARY` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG NUMIDX_SUMMARY` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG PAUSE_TOPOLOGY_UPDATER` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG QUERY_CONTROLLER` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG REGISTER_TEST_SCORERS` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG RESUME_TOPOLOGY_UPDATER` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG SET_MAX_INDEXES` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG SET_MONITOR_EXPIRATION` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG SHARD_CONNECTION_STATES` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG SPEC_INVIDXES_INFO` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG TTL` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG TTL_EXPIRE` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG TTL_PAUSE` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG VECSIM_INFO` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG VECSIM_MOCK_TIMEOUT` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG WORKERS` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `_FT.DEBUG YIELDS_COUNTER` | module |  | out of scope: an internal command the query engine's coordinator sends to itself |
| `ACL` | server | 6.0.0 | `security-and-acls/acl-users` |
| `ACL CAT` | server | 6.0.0 | `security-and-acls/acl-rules-and-selectors` |
| `ACL DELUSER` | server | 6.0.0 | `security-and-acls/acl-users` |
| `ACL DRYRUN` | server | 7.0.0 | `security-and-acls/acl-rules-and-selectors` |
| `ACL GENPASS` | server | 6.0.0 | `security-and-acls/acl-rules-and-selectors` |
| `ACL GETUSER` | server | 6.0.0 | `security-and-acls/acl-users` |
| `ACL HELP` | server | 6.0.0 | `what-redis-is/reading-a-command-page` |
| `ACL LIST` | server | 6.0.0 | `security-and-acls/acl-users` |
| `ACL LOAD` | server | 6.0.0 | `security-and-acls/acl-log-and-files` |
| `ACL LOG` | server | 6.0.0 | `security-and-acls/acl-log-and-files` |
| `ACL SAVE` | server | 6.0.0 | `security-and-acls/acl-log-and-files` |
| `ACL SETUSER` | server | 6.0.0 | `security-and-acls/acl-users` |
| `ACL USERS` | server | 6.0.0 | `security-and-acls/acl-users` |
| `ACL WHOAMI` | server | 6.0.0 | `security-and-acls/acl-users` |
| `APPEND` | string | 2.0.0 | `strings/ranges-and-lcs` |
| `ARCOUNT` | array | 8.8.0 | `arrays/reading-arrays` |
| `ARDEL` | array | 8.8.0 | `arrays/writing-arrays` |
| `ARDELRANGE` | array | 8.8.0 | `arrays/writing-arrays` |
| `ARGET` | array | 8.8.0 | `arrays/reading-arrays` |
| `ARGETRANGE` | array | 8.8.0 | `arrays/reading-arrays` |
| `ARGREP` | array | 8.8.0 | `arrays/reading-arrays` |
| `ARINFO` | array | 8.8.0 | `arrays/array-internals` |
| `ARINSERT` | array | 8.8.0 | `arrays/writing-arrays` |
| `ARLASTITEMS` | array | 8.8.0 | `arrays/reading-arrays` |
| `ARLEN` | array | 8.8.0 | `arrays/reading-arrays` |
| `ARMGET` | array | 8.8.0 | `arrays/reading-arrays` |
| `ARMSET` | array | 8.8.0 | `arrays/writing-arrays` |
| `ARNEXT` | array | 8.8.0 | `arrays/reading-arrays` |
| `AROP` | array | 8.8.0 | `arrays/writing-arrays` |
| `ARRING` | array | 8.8.0 | `arrays/writing-arrays` |
| `ARSCAN` | array | 8.8.0 | `arrays/reading-arrays` |
| `ARSEEK` | array | 8.8.0 | `arrays/reading-arrays` |
| `ARSET` | array | 8.8.0 | `arrays/writing-arrays` |
| `ASKING` | cluster | 3.0.0 | `redirects-and-clients/moved-and-ask` |
| `AUTH` | connection | 1.0.0 | `resp-protocol/resp3` |
| `BACKUP` | server | 8.10.0 | `persistence-strategy/backups-and-restores` |
| `BACKUP ABORT` | server | 8.10.0 | `persistence-strategy/backups-and-restores` |
| `BACKUP CLEANUP` | server | 8.10.0 | `persistence-strategy/backups-and-restores` |
| `BACKUP HELP` | server | 8.10.0 | `what-redis-is/reading-a-command-page` |
| `BACKUP LIST` | server | 8.10.0 | `persistence-strategy/backups-and-restores` |
| `BACKUP SEAL` | server | 8.10.0 | `persistence-strategy/backups-and-restores` |
| `BACKUP START` | server | 8.10.0 | `persistence-strategy/backups-and-restores` |
| `BACKUP STATUS` | server | 8.10.0 | `persistence-strategy/backups-and-restores` |
| `BF.ADD` | module | 1.0.0 | `probabilistic/bloom-filters` |
| `BF.CARD` | module | 2.4.4 | `probabilistic/bloom-filters` |
| `BF.DEBUG` | module | 1.0.0 | `probabilistic/bloom-filters` |
| `BF.EXISTS` | module | 1.0.0 | `probabilistic/bloom-filters` |
| `BF.INFO` | module | 1.0.0 | `probabilistic/bloom-filters` |
| `BF.INSERT` | module | 1.0.0 | `probabilistic/bloom-filters` |
| `BF.LOADCHUNK` | module | 1.0.0 | `probabilistic/bloom-filters` |
| `BF.MADD` | module | 1.0.0 | `probabilistic/bloom-filters` |
| `BF.MEXISTS` | module | 1.0.0 | `probabilistic/bloom-filters` |
| `BF.RESERVE` | module | 1.0.0 | `probabilistic/bloom-filters` |
| `BF.SCANDUMP` | module | 1.0.0 | `probabilistic/bloom-filters` |
| `BGREWRITEAOF` | server | 1.0.0 | `aof/rewrites-and-the-manifest` |
| `BGSAVE` | server | 1.0.0 | `rdb/snapshots` |
| `BITCOUNT` | bitmap | 2.6.0 | `bitmaps-and-bitfields/counting-and-searching-bits` |
| `BITFIELD` | bitmap | 3.2.0 | `bitmaps-and-bitfields/bitfields` |
| `BITFIELD_RO` | bitmap | 6.0.0 | `bitmaps-and-bitfields/bitfields` |
| `BITOP` | bitmap | 2.6.0 | `bitmaps-and-bitfields/bitop` |
| `BITPOS` | bitmap | 2.8.7 | `bitmaps-and-bitfields/counting-and-searching-bits` |
| `BLMOVE` | list | 6.2.0 | `lists/blocking-pops` |
| `BLMOVEM` | list | 8.10.0 | `lists/blocking-pops` |
| `BLMPOP` | list | 7.0.0 | `lists/blocking-pops` |
| `BLPOP` | list | 2.0.0 | `lists/blocking-pops` |
| `BRPOP` | list | 2.0.0 | `lists/blocking-pops` |
| `BRPOPLPUSH` | list | 2.2.0 | `lists/blocking-pops` |
| `BZMPOP` | sorted-set | 7.0.0 | `sorted-sets/popping` |
| `BZPOPMAX` | sorted-set | 5.0.0 | `sorted-sets/popping` |
| `BZPOPMIN` | sorted-set | 5.0.0 | `sorted-sets/popping` |
| `CF.ADD` | module | 1.0.0 | `probabilistic/cuckoo-filters` |
| `CF.ADDNX` | module | 1.0.0 | `probabilistic/cuckoo-filters` |
| `CF.COMPACT` | module |  | `probabilistic/cuckoo-filters` |
| `CF.COUNT` | module | 1.0.0 | `probabilistic/cuckoo-filters` |
| `CF.DEBUG` | module | 1.0.0 | `probabilistic/bloom-filters` |
| `CF.DEL` | module | 1.0.0 | `probabilistic/cuckoo-filters` |
| `CF.EXISTS` | module | 1.0.0 | `probabilistic/cuckoo-filters` |
| `CF.INFO` | module | 1.0.0 | `probabilistic/cuckoo-filters` |
| `CF.INSERT` | module | 1.0.0 | `probabilistic/cuckoo-filters` |
| `CF.INSERTNX` | module | 1.0.0 | `probabilistic/cuckoo-filters` |
| `CF.LOADCHUNK` | module | 1.0.0 | `probabilistic/cuckoo-filters` |
| `CF.MEXISTS` | module | 1.0.0 | `probabilistic/cuckoo-filters` |
| `CF.RESERVE` | module | 1.0.0 | `probabilistic/cuckoo-filters` |
| `CF.SCANDUMP` | module | 1.0.0 | `probabilistic/cuckoo-filters` |
| `CLIENT` | connection | 2.4.0 | `resp-protocol/client-commands` |
| `CLIENT CACHING` | connection | 6.0.0 | `client-side-caching/tracking` |
| `CLIENT GETNAME` | connection | 2.6.9 | `resp-protocol/client-commands` |
| `CLIENT GETREDIR` | connection | 6.0.0 | `client-side-caching/tracking` |
| `CLIENT HELP` | connection | 5.0.0 | `what-redis-is/reading-a-command-page` |
| `CLIENT ID` | connection | 5.0.0 | `resp-protocol/client-commands` |
| `CLIENT INFO` | connection | 6.2.0 | `resp-protocol/client-commands` |
| `CLIENT KILL` | connection | 2.4.0 | `resp-protocol/client-commands` |
| `CLIENT LIST` | connection | 2.4.0 | `resp-protocol/client-commands` |
| `CLIENT NO-EVICT` | connection | 7.0.0 | `resp-protocol/client-commands` |
| `CLIENT NO-TOUCH` | connection | 7.2.0 | `resp-protocol/client-commands` |
| `CLIENT PAUSE` | connection | 3.0.0 | `resp-protocol/client-commands` |
| `CLIENT REPLY` | connection | 3.2.0 | `resp-protocol/client-commands` |
| `CLIENT SETINFO` | connection | 7.2.0 | `resp-protocol/client-commands` |
| `CLIENT SETNAME` | connection | 2.6.9 | `resp-protocol/client-commands` |
| `CLIENT TRACKING` | connection | 6.0.0 | `client-side-caching/tracking` |
| `CLIENT TRACKINGINFO` | connection | 6.2.0 | `client-side-caching/tracking` |
| `CLIENT UNBLOCK` | connection | 5.0.0 | `resp-protocol/client-commands` |
| `CLIENT UNPAUSE` | connection | 6.2.0 | `resp-protocol/client-commands` |
| `CLUSTER` | cluster | 3.0.0 | `creating-a-cluster/the-cluster-bus` |
| `CLUSTER ADDSLOTS` | cluster | 3.0.0 | `creating-a-cluster/cluster-commands` |
| `CLUSTER ADDSLOTSRANGE` | cluster | 7.0.0 | `creating-a-cluster/cluster-commands` |
| `CLUSTER BUMPEPOCH` | cluster | 3.0.0 | `creating-a-cluster/cluster-commands` |
| `CLUSTER COUNT-FAILURE-REPORTS` | cluster | 3.0.0 | `cluster-failures-and-limits/cluster-failover` |
| `CLUSTER COUNTKEYSINSLOT` | cluster | 3.0.0 | `hash-slots/slots-and-hash-tags` |
| `CLUSTER DELSLOTS` | cluster | 3.0.0 | `creating-a-cluster/cluster-commands` |
| `CLUSTER DELSLOTSRANGE` | cluster | 7.0.0 | `creating-a-cluster/cluster-commands` |
| `CLUSTER FAILOVER` | cluster | 3.0.0 | `cluster-failures-and-limits/cluster-failover` |
| `CLUSTER FLUSHSLOTS` | cluster | 3.0.0 | `creating-a-cluster/cluster-commands` |
| `CLUSTER FORGET` | cluster | 3.0.0 | `creating-a-cluster/cluster-commands` |
| `CLUSTER GETKEYSINSLOT` | cluster | 3.0.0 | `hash-slots/slots-and-hash-tags` |
| `CLUSTER HELP` | cluster | 5.0.0 | `what-redis-is/reading-a-command-page` |
| `CLUSTER INFO` | cluster | 3.0.0 | `creating-a-cluster/the-cluster-bus` |
| `CLUSTER KEYSLOT` | cluster | 3.0.0 | `hash-slots/slots-and-hash-tags` |
| `CLUSTER LINKS` | cluster | 7.0.0 | `creating-a-cluster/the-cluster-bus` |
| `CLUSTER MEET` | cluster | 3.0.0 | `creating-a-cluster/cluster-commands` |
| `CLUSTER MIGRATION` | cluster | 8.4.0 | `resharding/atomic-slot-migration` |
| `CLUSTER MYID` | cluster | 3.0.0 | `creating-a-cluster/the-cluster-bus` |
| `CLUSTER MYSHARDID` | cluster | 7.2.0 | `creating-a-cluster/the-cluster-bus` |
| `CLUSTER NODES` | cluster | 3.0.0 | `creating-a-cluster/the-cluster-bus` |
| `CLUSTER REPLICAS` | cluster | 5.0.0 | `creating-a-cluster/the-cluster-bus` |
| `CLUSTER REPLICATE` | cluster | 3.0.0 | `cluster-failures-and-limits/cluster-failover` |
| `CLUSTER RESET` | cluster | 3.0.0 | `creating-a-cluster/cluster-commands` |
| `CLUSTER SAVECONFIG` | cluster | 3.0.0 | `creating-a-cluster/cluster-commands` |
| `CLUSTER SET-CONFIG-EPOCH` | cluster | 3.0.0 | `creating-a-cluster/cluster-commands` |
| `CLUSTER SETSLOT` | cluster | 3.0.0 | `resharding/resharding-and-rebalancing` |
| `CLUSTER SHARDS` | cluster | 7.0.0 | `creating-a-cluster/the-cluster-bus` |
| `CLUSTER SLAVES` | cluster | 3.0.0 | `creating-a-cluster/the-cluster-bus` |
| `CLUSTER SLOT-STATS` | cluster | 8.2.0 | `creating-a-cluster/the-cluster-bus` |
| `CLUSTER SLOTS` | cluster | 3.0.0 | `creating-a-cluster/the-cluster-bus` |
| `CLUSTER SYNCSLOTS` | cluster | 8.4.0 | `resharding/atomic-slot-migration` |
| `CMS.INCRBY` | module | 2.0.0 | `probabilistic/count-min-sketch` |
| `CMS.INFO` | module | 2.0.0 | `probabilistic/count-min-sketch` |
| `CMS.INITBYDIM` | module | 2.0.0 | `probabilistic/count-min-sketch` |
| `CMS.INITBYPROB` | module | 2.0.0 | `probabilistic/count-min-sketch` |
| `CMS.MERGE` | module | 2.0.0 | `probabilistic/count-min-sketch` |
| `CMS.QUERY` | module | 2.0.0 | `probabilistic/count-min-sketch` |
| `COMMAND` | server | 2.8.13 | `observability/command-introspection` |
| `COMMAND COUNT` | server | 2.8.13 | `observability/command-introspection` |
| `COMMAND DOCS` | server | 7.0.0 | `observability/command-introspection` |
| `COMMAND GETKEYS` | server | 2.8.13 | `observability/command-introspection` |
| `COMMAND GETKEYSANDFLAGS` | server | 7.0.0 | `observability/command-introspection` |
| `COMMAND HELP` | server | 5.0.0 | `what-redis-is/reading-a-command-page` |
| `COMMAND INFO` | server | 2.8.13 | `observability/command-introspection` |
| `COMMAND LIST` | server | 7.0.0 | `observability/command-introspection` |
| `CONFIG` | server | 2.0.0 | `configuration/config-commands` |
| `CONFIG GET` | server | 2.0.0 | `configuration/config-commands` |
| `CONFIG HELP` | server | 5.0.0 | `what-redis-is/reading-a-command-page` |
| `CONFIG RESETSTAT` | server | 2.0.0 | `configuration/config-commands` |
| `CONFIG REWRITE` | server | 2.8.0 | `configuration/config-commands` |
| `CONFIG SET` | server | 2.0.0 | `configuration/config-commands` |
| `COPY` | generic | 6.2.0 | `keys-and-the-keyspace/key-commands` |
| `DBSIZE` | server | 1.0.0 | `keys-and-the-keyspace/key-commands` |
| `DEBUG` | server | 1.0.0 | `debugging-and-incidents/crash-reports-and-debug` |
| `DECR` | string | 1.0.0 | `strings/counters` |
| `DECRBY` | string | 1.0.0 | `strings/counters` |
| `DEL` | generic | 1.0.0 | `keys-and-the-keyspace/key-commands` |
| `DELEX` | string | 8.4.0 | `strings/getting-and-setting` |
| `DIGEST` | string | 8.4.0 | `strings/getting-and-setting` |
| `DISCARD` | transactions | 2.0.0 | `transactions/multi-and-exec` |
| `DUMP` | generic | 2.6.0 | `keys-and-the-keyspace/dump-restore-and-migrate` |
| `ECHO` | connection | 1.0.0 | `what-redis-is/the-data-model` |
| `EVAL` | scripting | 2.6.0 | `lua-scripting/eval` |
| `EVAL_RO` | scripting | 7.0.0 | `lua-scripting/eval` |
| `EVALSHA` | scripting | 2.6.0 | `lua-scripting/eval` |
| `EVALSHA_RO` | scripting | 7.0.0 | `lua-scripting/eval` |
| `EXEC` | transactions | 1.2.0 | `transactions/multi-and-exec` |
| `EXISTS` | generic | 1.0.0 | `keys-and-the-keyspace/key-commands` |
| `EXPIRE` | generic | 1.0.0 | `expiry/setting-expiry` |
| `EXPIREAT` | generic | 1.2.0 | `expiry/setting-expiry` |
| `EXPIRETIME` | generic | 7.0.0 | `expiry/reading-ttls` |
| `FAILOVER` | server | 6.2.0 | `rolling-upgrades/upgrading-a-replicated-set` |
| `FCALL` | scripting | 7.0.0 | `functions/calling-functions` |
| `FCALL_RO` | scripting | 7.0.0 | `functions/calling-functions` |
| `FLUSHALL` | server | 1.0.0 | `keys-and-the-keyspace/databases` |
| `FLUSHDB` | server | 1.0.0 | `keys-and-the-keyspace/databases` |
| `FT._ALIASADDIFNX` | module | 1.0.0 | out of scope: a query-engine command for internal replication of index changes |
| `FT._ALIASDELIFX` | module | 1.0.0 | out of scope: a query-engine command for internal replication of index changes |
| `FT._ALTERIFNX` | module | 1.0.0 | out of scope: a query-engine command for internal replication of index changes |
| `FT._CREATEIFNX` | module | 1.0.0 | out of scope: a query-engine command for internal replication of index changes |
| `FT._DROPIFX` | module |  | out of scope: a query-engine command for internal replication of index changes |
| `FT._DROPINDEXIFX` | module | 2.0.0 | out of scope: a query-engine command for internal replication of index changes |
| `FT._LIST` | module | 2.0.0 | out of scope: a query-engine command for internal replication of index changes |
| `FT.ADD` | module |  | `search-indexes/managing-indexes` |
| `FT.AGGREGATE` | module | 1.1.0 | `aggregations/aggregate-pipelines` |
| `FT.ALIASADD` | module | 1.0.0 | `search-indexes/managing-indexes` |
| `FT.ALIASDEL` | module | 1.0.0 | `search-indexes/managing-indexes` |
| `FT.ALIASLIST` | module | 8.10.0 | `search-indexes/managing-indexes` |
| `FT.ALIASUPDATE` | module | 1.0.0 | `search-indexes/managing-indexes` |
| `FT.ALTER` | module | 1.0.0 | `search-indexes/managing-indexes` |
| `FT.CONFIG` | module |  | `search-features/engine-configuration` |
| `FT.CONFIG GET` | module | 1.0.0 | `search-features/engine-configuration` |
| `FT.CONFIG HELP` | module | 1.0.0 | `what-redis-is/reading-a-command-page` |
| `FT.CONFIG SET` | module | 1.0.0 | `search-features/engine-configuration` |
| `FT.CREATE` | module | 1.0.0 | `search-indexes/creating-an-index` |
| `FT.CURSOR` | module |  | `aggregations/cursors` |
| `FT.CURSOR DEL` | module | 1.1.0 | `aggregations/cursors` |
| `FT.CURSOR GC` | module |  | `aggregations/cursors` |
| `FT.CURSOR READ` | module | 1.1.0 | `aggregations/cursors` |
| `FT.DEL` | module |  | `search-indexes/managing-indexes` |
| `FT.DICTADD` | module | 1.4.0 | `search-features/spelling` |
| `FT.DICTDEL` | module | 1.4.0 | `search-features/spelling` |
| `FT.DICTDUMP` | module | 1.4.0 | `search-features/spelling` |
| `FT.DROP` | module |  | `search-indexes/managing-indexes` |
| `FT.DROPINDEX` | module | 2.0.0 | `search-indexes/managing-indexes` |
| `FT.EXPLAIN` | module | 1.0.0 | `search-queries/explain-and-profile` |
| `FT.EXPLAINCLI` | module | 1.0.0 | `search-queries/explain-and-profile` |
| `FT.GET` | module |  | `search-indexes/managing-indexes` |
| `FT.HYBRID` | module | 8.4.0 | `search-features/hybrid-search` |
| `FT.INFO` | module | 1.0.0 | `search-indexes/managing-indexes` |
| `FT.MGET` | module |  | `search-indexes/managing-indexes` |
| `FT.PROFILE` | module | 2.2.0 | `search-queries/explain-and-profile` |
| `FT.SAFEADD` | module |  | `search-indexes/managing-indexes` |
| `FT.SEARCH` | module | 1.0.0 | `search-queries/search-options` |
| `FT.SPELLCHECK` | module | 1.4.0 | `search-features/spelling` |
| `FT.SUGADD` | module | 1.0.0 | `search-features/autocomplete` |
| `FT.SUGDEL` | module | 1.0.0 | `search-features/autocomplete` |
| `FT.SUGGET` | module | 1.0.0 | `search-features/autocomplete` |
| `FT.SUGLEN` | module | 1.0.0 | `search-features/autocomplete` |
| `FT.SYNADD` | module |  | `search-features/synonyms` |
| `FT.SYNDUMP` | module | 1.2.0 | `search-features/synonyms` |
| `FT.SYNUPDATE` | module | 1.2.0 | `search-features/synonyms` |
| `FT.TAGVALS` | module | 1.0.0 | `search-indexes/field-types` |
| `FUNCTION` | scripting | 7.0.0 | `functions/loading-libraries` |
| `FUNCTION DELETE` | scripting | 7.0.0 | `functions/managing-functions` |
| `FUNCTION DUMP` | scripting | 7.0.0 | `functions/managing-functions` |
| `FUNCTION FLUSH` | scripting | 7.0.0 | `functions/managing-functions` |
| `FUNCTION HELP` | scripting | 7.0.0 | `what-redis-is/reading-a-command-page` |
| `FUNCTION KILL` | scripting | 7.0.0 | `functions/managing-functions` |
| `FUNCTION LIST` | scripting | 7.0.0 | `functions/managing-functions` |
| `FUNCTION LOAD` | scripting | 7.0.0 | `functions/loading-libraries` |
| `FUNCTION RESTORE` | scripting | 7.0.0 | `functions/managing-functions` |
| `FUNCTION STATS` | scripting | 7.0.0 | `functions/managing-functions` |
| `GEOADD` | geo | 3.2.0 | `geospatial/adding-places` |
| `GEODIST` | geo | 3.2.0 | `geospatial/distances-and-positions` |
| `GEOHASH` | geo | 3.2.0 | `geospatial/distances-and-positions` |
| `GEOPOS` | geo | 3.2.0 | `geospatial/distances-and-positions` |
| `GEORADIUS` | geo | 3.2.0 | `geospatial/geosearch` |
| `GEORADIUS_RO` | geo | 3.2.10 | `geospatial/geosearch` |
| `GEORADIUSBYMEMBER` | geo | 3.2.0 | `geospatial/geosearch` |
| `GEORADIUSBYMEMBER_RO` | geo | 3.2.10 | `geospatial/geosearch` |
| `GEOSEARCH` | geo | 6.2.0 | `geospatial/geosearch` |
| `GEOSEARCHSTORE` | geo | 6.2.0 | `geospatial/geosearch` |
| `GET` | string | 1.0.0 | `strings/getting-and-setting` |
| `GETBIT` | bitmap | 2.2.0 | `bitmaps-and-bitfields/bits` |
| `GETDEL` | string | 6.2.0 | `strings/getting-and-setting` |
| `GETEX` | string | 6.2.0 | `strings/set-options` |
| `GETRANGE` | string | 2.4.0 | `strings/ranges-and-lcs` |
| `GETSET` | string | 1.0.0 | `strings/getting-and-setting` |
| `HDEL` | hash | 2.0.0 | `hashes/fields` |
| `HELLO` | connection | 6.0.0 | `resp-protocol/resp3` |
| `HEXISTS` | hash | 2.0.0 | `hashes/fields` |
| `HEXPIRE` | hash | 7.4.0 | `hashes/field-expiry` |
| `HEXPIREAT` | hash | 7.4.0 | `hashes/field-expiry` |
| `HEXPIRETIME` | hash | 7.4.0 | `hashes/field-expiry` |
| `HGET` | hash | 2.0.0 | `hashes/fields` |
| `HGETALL` | hash | 2.0.0 | `hashes/fields` |
| `HGETDEL` | hash | 8.0.0 | `hashes/field-expiry` |
| `HGETEX` | hash | 8.0.0 | `hashes/field-expiry` |
| `HIMPORT` | hash | 8.10.0 | `hashes/hash-encodings` |
| `HIMPORT DISCARD` | hash | 8.10.0 | `hashes/hash-encodings` |
| `HIMPORT DISCARDALL` | hash | 8.10.0 | `hashes/hash-encodings` |
| `HIMPORT PREPARE` | hash | 8.10.0 | `hashes/hash-encodings` |
| `HIMPORT SET` | hash | 8.10.0 | `hashes/hash-encodings` |
| `HINCRBY` | hash | 2.0.0 | `hashes/fields` |
| `HINCRBYFLOAT` | hash | 2.6.0 | `hashes/fields` |
| `HKEYS` | hash | 2.0.0 | `hashes/fields` |
| `HLEN` | hash | 2.0.0 | `hashes/fields` |
| `HMGET` | hash | 2.0.0 | `hashes/fields` |
| `HMSET` | hash | 2.0.0 | `hashes/fields` |
| `HOTKEYS` | server | 8.6.0 | `observability/monitor-and-stats` |
| `HOTKEYS GET` | server | 8.6.0 | `observability/monitor-and-stats` |
| `HOTKEYS HELP` | server | 8.6.1 | `what-redis-is/reading-a-command-page` |
| `HOTKEYS RESET` | server | 8.6.0 | `observability/monitor-and-stats` |
| `HOTKEYS START` | server | 8.6.0 | `observability/monitor-and-stats` |
| `HOTKEYS STOP` | server | 8.6.0 | `observability/monitor-and-stats` |
| `HPERSIST` | hash | 7.4.0 | `hashes/field-expiry` |
| `HPEXPIRE` | hash | 7.4.0 | `hashes/field-expiry` |
| `HPEXPIREAT` | hash | 7.4.0 | `hashes/field-expiry` |
| `HPEXPIRETIME` | hash | 7.4.0 | `hashes/field-expiry` |
| `HPTTL` | hash | 7.4.0 | `hashes/field-expiry` |
| `HRANDFIELD` | hash | 6.2.0 | `hashes/scanning-hashes` |
| `HSCAN` | hash | 2.8.0 | `hashes/scanning-hashes` |
| `HSET` | hash | 2.0.0 | `hashes/fields` |
| `HSETEX` | hash | 8.0.0 | `hashes/field-expiry` |
| `HSETNX` | hash | 2.0.0 | `hashes/fields` |
| `HSTRLEN` | hash | 3.2.0 | `hashes/fields` |
| `HTTL` | hash | 7.4.0 | `hashes/field-expiry` |
| `HVALS` | hash | 2.0.0 | `hashes/fields` |
| `INCR` | string | 1.0.0 | `strings/counters` |
| `INCRBY` | string | 1.0.0 | `strings/counters` |
| `INCRBYFLOAT` | string | 2.6.0 | `strings/counters` |
| `INCREX` | string | 8.8.0 | `strings/counters` |
| `INFO` | server | 1.0.0 | `installing-and-running/info-and-config-get` |
| `JSON.ARRAPPEND` | module | 1.0.0 | `json-in-depth/arrays-in-json` |
| `JSON.ARRINDEX` | module | 1.0.0 | `json-in-depth/arrays-in-json` |
| `JSON.ARRINSERT` | module | 1.0.0 | `json-in-depth/arrays-in-json` |
| `JSON.ARRLEN` | module | 1.0.0 | `json-in-depth/arrays-in-json` |
| `JSON.ARRPOP` | module | 1.0.0 | `json-in-depth/arrays-in-json` |
| `JSON.ARRTRIM` | module | 1.0.0 | `json-in-depth/arrays-in-json` |
| `JSON.CLEAR` | module | 2.0.0 | `json/json-types-and-memory` |
| `JSON.DEBUG` | module | 1.0.0 | `json/json-types-and-memory` |
| `JSON.DEL` | module | 1.0.0 | `json/reading-and-writing` |
| `JSON.FORGET` | module | 1.0.0 | `json/reading-and-writing` |
| `JSON.GET` | module | 1.0.0 | `json/reading-and-writing` |
| `JSON.MERGE` | module | 2.6.0 | `json/reading-and-writing` |
| `JSON.MGET` | module | 1.0.0 | `json/reading-and-writing` |
| `JSON.MSET` | module | 2.6.0 | `json/reading-and-writing` |
| `JSON.NUMINCRBY` | module | 1.0.0 | `json-in-depth/numbers-and-strings` |
| `JSON.NUMMULTBY` | module | 1.0.0 | `json-in-depth/numbers-and-strings` |
| `JSON.NUMPOWBY` | module | 1.0.0 | `json-in-depth/numbers-and-strings` |
| `JSON.OBJKEYS` | module | 1.0.0 | `json-in-depth/objects` |
| `JSON.OBJLEN` | module | 1.0.0 | `json-in-depth/objects` |
| `JSON.RESP` | module | 1.0.0 | `json/json-types-and-memory` |
| `JSON.SET` | module | 1.0.0 | `json/reading-and-writing` |
| `JSON.STRAPPEND` | module | 1.0.0 | `json-in-depth/numbers-and-strings` |
| `JSON.STRLEN` | module | 1.0.0 | `json-in-depth/numbers-and-strings` |
| `JSON.TOGGLE` | module | 2.0.0 | `json/json-types-and-memory` |
| `JSON.TYPE` | module | 1.0.0 | `json/json-types-and-memory` |
| `KEYS` | generic | 1.0.0 | `keys-and-the-keyspace/scan` |
| `LASTSAVE` | server | 1.0.0 | `rdb/snapshots` |
| `LATENCY` | server | 2.8.13 | `observability/slowlog-and-latency` |
| `LATENCY DOCTOR` | server | 2.8.13 | `observability/slowlog-and-latency` |
| `LATENCY GRAPH` | server | 2.8.13 | `observability/slowlog-and-latency` |
| `LATENCY HELP` | server | 2.8.13 | `what-redis-is/reading-a-command-page` |
| `LATENCY HISTOGRAM` | server | 7.0.0 | `observability/slowlog-and-latency` |
| `LATENCY HISTORY` | server | 2.8.13 | `observability/slowlog-and-latency` |
| `LATENCY LATEST` | server | 2.8.13 | `observability/slowlog-and-latency` |
| `LATENCY RESET` | server | 2.8.13 | `observability/slowlog-and-latency` |
| `LCS` | string | 7.0.0 | `strings/ranges-and-lcs` |
| `LINDEX` | list | 1.0.0 | `lists/ranges-and-positions` |
| `LINSERT` | list | 2.2.0 | `lists/ranges-and-positions` |
| `LLEN` | list | 1.0.0 | `lists/pushing-and-popping` |
| `LMOVE` | list | 6.2.0 | `lists/moving-between-lists` |
| `LMOVEM` | list | 8.10.0 | `lists/moving-between-lists` |
| `LMPOP` | list | 7.0.0 | `lists/moving-between-lists` |
| `LOLWUT` | server | 5.0.0 | `what-redis-is/reading-a-command-page` |
| `LPOP` | list | 1.0.0 | `lists/pushing-and-popping` |
| `LPOS` | list | 6.0.6 | `lists/ranges-and-positions` |
| `LPUSH` | list | 1.0.0 | `lists/pushing-and-popping` |
| `LPUSHX` | list | 2.2.0 | `lists/pushing-and-popping` |
| `LRANGE` | list | 1.0.0 | `lists/ranges-and-positions` |
| `LREM` | list | 1.0.0 | `lists/ranges-and-positions` |
| `LSET` | list | 1.0.0 | `lists/ranges-and-positions` |
| `LTRIM` | list | 1.0.0 | `lists/ranges-and-positions` |
| `MEMORY` | server | 4.0.0 | `memory/memory-usage` |
| `MEMORY DOCTOR` | server | 4.0.0 | `memory/memory-stats-and-doctor` |
| `MEMORY HELP` | server | 4.0.0 | `what-redis-is/reading-a-command-page` |
| `MEMORY MALLOC-STATS` | server | 4.0.0 | `memory/memory-stats-and-doctor` |
| `MEMORY PURGE` | server | 4.0.0 | `memory/memory-stats-and-doctor` |
| `MEMORY STATS` | server | 4.0.0 | `memory/memory-stats-and-doctor` |
| `MEMORY USAGE` | server | 4.0.0 | `memory/memory-usage` |
| `MGET` | string | 1.0.0 | `strings/multi-key-strings` |
| `MIGRATE` | generic | 2.6.0 | `keys-and-the-keyspace/dump-restore-and-migrate` |
| `MODULE` | server | 4.0.0 | `configuration/modules` |
| `MODULE HELP` | server | 5.0.0 | `what-redis-is/reading-a-command-page` |
| `MODULE LIST` | server | 4.0.0 | `configuration/modules` |
| `MODULE LOAD` | server | 4.0.0 | `configuration/modules` |
| `MODULE LOADEX` | server | 7.0.0 | `configuration/modules` |
| `MODULE UNLOAD` | server | 4.0.0 | `configuration/modules` |
| `MONITOR` | server | 1.0.0 | `observability/monitor-and-stats` |
| `MOVE` | generic | 1.0.0 | `keys-and-the-keyspace/dump-restore-and-migrate` |
| `MSET` | string | 1.0.1 | `strings/multi-key-strings` |
| `MSETEX` | string | 8.4.0 | `strings/multi-key-strings` |
| `MSETNX` | string | 1.0.1 | `strings/multi-key-strings` |
| `MULTI` | transactions | 1.2.0 | `transactions/multi-and-exec` |
| `OBJECT` | generic | 2.2.3 | `keys-and-the-keyspace/key-commands` |
| `OBJECT ENCODING` | generic | 2.2.3 | `keys-and-the-keyspace/key-commands` |
| `OBJECT FREQ` | generic | 4.0.0 | `keys-and-the-keyspace/key-commands` |
| `OBJECT HELP` | generic | 6.2.0 | `what-redis-is/reading-a-command-page` |
| `OBJECT IDLETIME` | generic | 2.2.3 | `keys-and-the-keyspace/key-commands` |
| `OBJECT REFCOUNT` | generic | 2.2.3 | `keys-and-the-keyspace/key-commands` |
| `PERSIST` | generic | 2.2.0 | `expiry/setting-expiry` |
| `PEXPIRE` | generic | 2.6.0 | `expiry/setting-expiry` |
| `PEXPIREAT` | generic | 2.6.0 | `expiry/setting-expiry` |
| `PEXPIRETIME` | generic | 7.0.0 | `expiry/reading-ttls` |
| `PFADD` | hyperloglog | 2.8.9 | `hyperloglog/counting-uniques` |
| `PFCOUNT` | hyperloglog | 2.8.9 | `hyperloglog/counting-uniques` |
| `PFDEBUG` | hyperloglog | 2.8.9 | `hyperloglog/accuracy-and-representation` |
| `PFMERGE` | hyperloglog | 2.8.9 | `hyperloglog/merging` |
| `PFSELFTEST` | hyperloglog | 2.8.9 | `hyperloglog/accuracy-and-representation` |
| `PING` | connection | 1.0.0 | `what-redis-is/the-data-model` |
| `PSETEX` | string | 2.6.0 | `strings/getting-and-setting` |
| `PSUBSCRIBE` | pubsub | 2.0.0 | `pub-sub/patterns` |
| `PSYNC` | server | 2.8.0 | `replication/full-and-partial-sync` |
| `PTTL` | generic | 2.6.0 | `expiry/reading-ttls` |
| `PUBLISH` | pubsub | 2.0.0 | `pub-sub/channels` |
| `PUBSUB` | pubsub | 2.8.0 | `pub-sub/channels` |
| `PUBSUB CHANNELS` | pubsub | 2.8.0 | `pub-sub/channels` |
| `PUBSUB HELP` | pubsub | 6.2.0 | `what-redis-is/reading-a-command-page` |
| `PUBSUB NUMPAT` | pubsub | 2.8.0 | `pub-sub/patterns` |
| `PUBSUB NUMSUB` | pubsub | 2.8.0 | `pub-sub/channels` |
| `PUBSUB SHARDCHANNELS` | pubsub | 7.0.0 | `pub-sub/sharded-pub-sub` |
| `PUBSUB SHARDNUMSUB` | pubsub | 7.0.0 | `pub-sub/sharded-pub-sub` |
| `PUNSUBSCRIBE` | pubsub | 2.0.0 | `pub-sub/patterns` |
| `QUIT` | connection | 1.0.0 | `resp-protocol/client-commands` |
| `RANDOMKEY` | generic | 1.0.0 | `keys-and-the-keyspace/key-commands` |
| `READONLY` | cluster | 3.0.0 | `redirects-and-clients/cluster-clients` |
| `READWRITE` | cluster | 3.0.0 | `redirects-and-clients/cluster-clients` |
| `RENAME` | generic | 1.0.0 | `keys-and-the-keyspace/key-commands` |
| `RENAMENX` | generic | 1.0.0 | `keys-and-the-keyspace/key-commands` |
| `REPLCONF` | server | 3.0.0 | `replication/full-and-partial-sync` |
| `REPLICAOF` | server | 5.0.0 | `replication/replicaof` |
| `RESET` | connection | 6.2.0 | `resp-protocol/client-commands` |
| `RESTORE` | generic | 2.6.0 | `keys-and-the-keyspace/dump-restore-and-migrate` |
| `RESTORE-ASKING` | server | 3.0.0 | `redirects-and-clients/moved-and-ask` |
| `ROLE` | server | 2.8.12 | `replication/replicaof` |
| `RPOP` | list | 1.0.0 | `lists/pushing-and-popping` |
| `RPOPLPUSH` | list | 1.2.0 | `lists/moving-between-lists` |
| `RPUSH` | list | 1.0.0 | `lists/pushing-and-popping` |
| `RPUSHX` | list | 2.2.0 | `lists/pushing-and-popping` |
| `SADD` | set | 1.0.0 | `sets/members` |
| `SAVE` | server | 1.0.0 | `rdb/snapshots` |
| `SCAN` | generic | 2.8.0 | `keys-and-the-keyspace/scan` |
| `SCARD` | set | 1.0.0 | `sets/members` |
| `SCRIPT` | scripting | 2.6.0 | `lua-scripting/the-script-cache` |
| `SCRIPT DEBUG` | scripting | 3.2.0 | `lua-scripting/the-lua-api` |
| `SCRIPT EXISTS` | scripting | 2.6.0 | `lua-scripting/the-script-cache` |
| `SCRIPT FLUSH` | scripting | 2.6.0 | `lua-scripting/the-script-cache` |
| `SCRIPT HELP` | scripting | 5.0.0 | `what-redis-is/reading-a-command-page` |
| `SCRIPT KILL` | scripting | 2.6.0 | `lua-scripting/killing-scripts` |
| `SCRIPT LOAD` | scripting | 2.6.0 | `lua-scripting/the-script-cache` |
| `SDIFF` | set | 1.0.0 | `sets/set-algebra` |
| `SDIFFCARD` | set | 8.10.0 | `sets/set-algebra` |
| `SDIFFSTORE` | set | 1.0.0 | `sets/set-algebra` |
| `SEARCH.CLUSTERINFO` | module |  | out of scope: an internal command for the modules in a cluster, sent between shards |
| `SEARCH.CLUSTERREFRESH` | module |  | out of scope: an internal command for the modules in a cluster, sent between shards |
| `SEARCH.CLUSTERSET` | module |  | out of scope: an internal command for the modules in a cluster, sent between shards |
| `SELECT` | connection | 1.0.0 | `keys-and-the-keyspace/databases` |
| `SET` | string | 1.0.0 | `strings/getting-and-setting` |
| `SETBIT` | bitmap | 2.2.0 | `bitmaps-and-bitfields/bits` |
| `SETEX` | string | 2.0.0 | `strings/getting-and-setting` |
| `SETNX` | string | 1.0.0 | `strings/getting-and-setting` |
| `SETRANGE` | string | 2.2.0 | `strings/ranges-and-lcs` |
| `SHUTDOWN` | server | 1.0.0 | `installing-and-running/shutting-down` |
| `SINTER` | set | 1.0.0 | `sets/set-algebra` |
| `SINTERCARD` | set | 7.0.0 | `sets/set-algebra` |
| `SINTERSTORE` | set | 1.0.0 | `sets/set-algebra` |
| `SISMEMBER` | set | 1.0.0 | `sets/members` |
| `SLAVEOF` | server | 1.0.0 | `replication/replicaof` |
| `SLOWLOG` | server | 2.2.12 | `observability/slowlog-and-latency` |
| `SLOWLOG GET` | server | 2.2.12 | `observability/slowlog-and-latency` |
| `SLOWLOG HELP` | server | 6.2.0 | `what-redis-is/reading-a-command-page` |
| `SLOWLOG LEN` | server | 2.2.12 | `observability/slowlog-and-latency` |
| `SLOWLOG RESET` | server | 2.2.12 | `observability/slowlog-and-latency` |
| `SMEMBERS` | set | 1.0.0 | `sets/members` |
| `SMISMEMBER` | set | 6.2.0 | `sets/members` |
| `SMOVE` | set | 1.0.0 | `sets/members` |
| `SORT` | generic | 1.0.0 | `keys-and-the-keyspace/sort` |
| `SORT_RO` | generic | 7.0.0 | `keys-and-the-keyspace/sort` |
| `SPOP` | set | 1.0.0 | `sets/random-members` |
| `SPUBLISH` | pubsub | 7.0.0 | `pub-sub/sharded-pub-sub` |
| `SRANDMEMBER` | set | 1.0.0 | `sets/random-members` |
| `SREM` | set | 1.0.0 | `sets/members` |
| `SSCAN` | set | 2.8.0 | `sets/random-members` |
| `SSUBSCRIBE` | pubsub | 7.0.0 | `pub-sub/sharded-pub-sub` |
| `STRLEN` | string | 2.2.0 | `strings/getting-and-setting` |
| `SUBSCRIBE` | pubsub | 2.0.0 | `pub-sub/channels` |
| `SUBSTR` | string | 1.0.0 | `strings/ranges-and-lcs` |
| `SUNION` | set | 1.0.0 | `sets/set-algebra` |
| `SUNIONCARD` | set | 8.10.0 | `sets/set-algebra` |
| `SUNIONSTORE` | set | 1.0.0 | `sets/set-algebra` |
| `SUNSUBSCRIBE` | pubsub | 7.0.0 | `pub-sub/sharded-pub-sub` |
| `SWAPDB` | server | 4.0.0 | `keys-and-the-keyspace/databases` |
| `SYNC` | server | 1.0.0 | `replication/full-and-partial-sync` |
| `TDIGEST.ADD` | module | 2.4.0 | `probabilistic/t-digest` |
| `TDIGEST.BYRANK` | module | 2.4.0 | `probabilistic/t-digest` |
| `TDIGEST.BYREVRANK` | module | 2.4.0 | `probabilistic/t-digest` |
| `TDIGEST.CDF` | module | 2.4.0 | `probabilistic/t-digest` |
| `TDIGEST.CREATE` | module | 2.4.0 | `probabilistic/t-digest` |
| `TDIGEST.INFO` | module | 2.4.0 | `probabilistic/t-digest` |
| `TDIGEST.MAX` | module | 2.4.0 | `probabilistic/t-digest` |
| `TDIGEST.MERGE` | module | 2.4.0 | `probabilistic/t-digest` |
| `TDIGEST.MIN` | module | 2.4.0 | `probabilistic/t-digest` |
| `TDIGEST.QUANTILE` | module | 2.4.0 | `probabilistic/t-digest` |
| `TDIGEST.RANK` | module | 2.4.0 | `probabilistic/t-digest` |
| `TDIGEST.RESET` | module | 2.4.0 | `probabilistic/t-digest` |
| `TDIGEST.REVRANK` | module | 2.4.0 | `probabilistic/t-digest` |
| `TDIGEST.TRIMMED_MEAN` | module | 2.4.0 | `probabilistic/t-digest` |
| `TIME` | server | 2.6.0 | `what-redis-is/the-data-model` |
| `TIMESERIES.CLUSTERSET` | module |  | out of scope: an internal command for the modules in a cluster, sent between shards |
| `TIMESERIES.REFRESHCLUSTER` | module |  | out of scope: an internal command for the modules in a cluster, sent between shards |
| `TOPK.ADD` | module | 2.0.0 | `probabilistic/top-k` |
| `TOPK.COUNT` | module | 2.0.0 | `probabilistic/top-k` |
| `TOPK.INCRBY` | module | 2.0.0 | `probabilistic/top-k` |
| `TOPK.INFO` | module | 2.0.0 | `probabilistic/top-k` |
| `TOPK.LIST` | module | 2.0.0 | `probabilistic/top-k` |
| `TOPK.QUERY` | module | 2.0.0 | `probabilistic/top-k` |
| `TOPK.RESERVE` | module | 2.0.0 | `probabilistic/top-k` |
| `TOUCH` | generic | 3.2.1 | `keys-and-the-keyspace/key-commands` |
| `TRIMSLOTS` | server | 8.4.0 | `resharding/atomic-slot-migration` |
| `TS.ADD` | module | 1.0.0 | `time-series/adding-samples` |
| `TS.ALTER` | module | 1.0.0 | `time-series/creating-series` |
| `TS.CREATE` | module | 1.0.0 | `time-series/creating-series` |
| `TS.CREATERULE` | module | 1.0.0 | `time-series/compaction-rules` |
| `TS.DECRBY` | module | 1.0.0 | `time-series/adding-samples` |
| `TS.DEL` | module | 1.6.0 | `time-series/creating-series` |
| `TS.DELETERULE` | module | 1.0.0 | `time-series/compaction-rules` |
| `TS.GET` | module | 1.0.0 | `time-series/adding-samples` |
| `TS.INCRBY` | module | 1.0.0 | `time-series/adding-samples` |
| `TS.INFO` | module | 1.0.0 | `time-series/creating-series` |
| `TS.MADD` | module | 1.0.0 | `time-series/adding-samples` |
| `TS.MGET` | module | 1.0.0 | `time-series/multi-series-queries` |
| `TS.MRANGE` | module | 1.0.0 | `time-series/multi-series-queries` |
| `TS.MREVRANGE` | module | 1.4.0 | `time-series/multi-series-queries` |
| `TS.NRANGE` | module | 8.10.0 | `time-series/querying-ranges` |
| `TS.NREVRANGE` | module | 8.10.0 | `time-series/querying-ranges` |
| `TS.QUERYINDEX` | module | 1.0.0 | `time-series/multi-series-queries` |
| `TS.QUERYLABELS` | module | 8.10.0 | `time-series/multi-series-queries` |
| `TS.RANGE` | module | 1.0.0 | `time-series/querying-ranges` |
| `TS.READ` | module | 8.10.0 | `time-series/querying-ranges` |
| `TS.REVRANGE` | module | 1.4.0 | `time-series/querying-ranges` |
| `TTL` | generic | 1.0.0 | `expiry/reading-ttls` |
| `TYPE` | generic | 1.0.0 | `keys-and-the-keyspace/key-commands` |
| `UNLINK` | generic | 4.0.0 | `lazy-freeing-and-big-keys/unlink-and-lazy-free` |
| `UNSUBSCRIBE` | pubsub | 2.0.0 | `pub-sub/channels` |
| `UNWATCH` | transactions | 2.2.0 | `transactions/watch` |
| `VADD` | module | 8.0.0 | `vector-sets/adding-vectors` |
| `VCARD` | module | 8.0.0 | `vector-sets/inspecting-vector-sets` |
| `VDIM` | module | 8.0.0 | `vector-sets/inspecting-vector-sets` |
| `VEMB` | module | 8.0.0 | `vector-sets/inspecting-vector-sets` |
| `VGETATTR` | module | 8.0.0 | `vector-sets/vector-set-attributes` |
| `VINFO` | module | 8.0.0 | `vector-sets/inspecting-vector-sets` |
| `VISMEMBER` | module | 8.2.0 | `vector-sets/inspecting-vector-sets` |
| `VLINKS` | module | 8.0.0 | `vector-sets/inspecting-vector-sets` |
| `VRANDMEMBER` | module | 8.0.0 | `vector-sets/inspecting-vector-sets` |
| `VRANGE` | module | 8.4.0 | `vector-sets/inspecting-vector-sets` |
| `VREM` | module | 8.0.0 | `vector-sets/inspecting-vector-sets` |
| `VSETATTR` | module | 8.0.0 | `vector-sets/vector-set-attributes` |
| `VSIM` | module | 8.0.0 | `vector-sets/similarity` |
| `WAIT` | generic | 3.0.0 | `replication-guarantees/wait-and-waitaof` |
| `WAITAOF` | generic | 7.2.0 | `replication-guarantees/wait-and-waitaof` |
| `WATCH` | transactions | 2.2.0 | `transactions/watch` |
| `XACK` | stream | 5.0.0 | `consumer-groups/pending-and-acks` |
| `XACKDEL` | stream | 8.2.0 | `stream-retention/deletion-policies` |
| `XADD` | stream | 5.0.0 | `streams/adding-entries` |
| `XAUTOCLAIM` | stream | 6.2.0 | `consumer-groups/claiming` |
| `XCFGSET` | stream | 8.6.0 | `streams/adding-entries` |
| `XCLAIM` | stream | 5.0.0 | `consumer-groups/claiming` |
| `XDEL` | stream | 5.0.0 | `stream-retention/deleting-entries` |
| `XDELEX` | stream | 8.2.0 | `stream-retention/deletion-policies` |
| `XGROUP` | stream | 5.0.0 | `consumer-groups/creating-groups` |
| `XGROUP CREATE` | stream | 5.0.0 | `consumer-groups/creating-groups` |
| `XGROUP CREATECONSUMER` | stream | 6.2.0 | `consumer-groups/creating-groups` |
| `XGROUP DELCONSUMER` | stream | 5.0.0 | `consumer-groups/creating-groups` |
| `XGROUP DESTROY` | stream | 5.0.0 | `consumer-groups/creating-groups` |
| `XGROUP HELP` | stream | 5.0.0 | `what-redis-is/reading-a-command-page` |
| `XGROUP SETID` | stream | 5.0.0 | `consumer-groups/creating-groups` |
| `XIDMPRECORD` | stream | 8.6.2 | `streams/adding-entries` |
| `XINFO` | stream | 5.0.0 | `consumer-groups/inspecting-streams` |
| `XINFO CONSUMERS` | stream | 5.0.0 | `consumer-groups/inspecting-streams` |
| `XINFO GROUPS` | stream | 5.0.0 | `consumer-groups/inspecting-streams` |
| `XINFO HELP` | stream | 5.0.0 | `what-redis-is/reading-a-command-page` |
| `XINFO STREAM` | stream | 5.0.0 | `consumer-groups/inspecting-streams` |
| `XLEN` | stream | 5.0.0 | `streams/adding-entries` |
| `XNACK` | stream | 8.8.0 | `consumer-groups/pending-and-acks` |
| `XPENDING` | stream | 5.0.0 | `consumer-groups/pending-and-acks` |
| `XRANGE` | stream | 5.0.0 | `streams/reading-ranges` |
| `XREAD` | stream | 5.0.0 | `streams/reading-new-entries` |
| `XREADGROUP` | stream | 5.0.0 | `consumer-groups/reading-as-a-group` |
| `XREVRANGE` | stream | 5.0.0 | `streams/reading-ranges` |
| `XSETID` | stream | 5.0.0 | `stream-retention/trimming` |
| `XTRIM` | stream | 5.0.0 | `stream-retention/trimming` |
| `ZADD` | sorted-set | 1.2.0 | `sorted-sets/scores-and-ranks` |
| `ZCARD` | sorted-set | 1.2.0 | `sorted-sets/scores-and-ranks` |
| `ZCOUNT` | sorted-set | 2.0.0 | `sorted-sets/scores-and-ranks` |
| `ZDIFF` | sorted-set | 6.2.0 | `sorted-sets/combining-sorted-sets` |
| `ZDIFFSTORE` | sorted-set | 6.2.0 | `sorted-sets/combining-sorted-sets` |
| `ZINCRBY` | sorted-set | 1.2.0 | `sorted-sets/scores-and-ranks` |
| `ZINTER` | sorted-set | 6.2.0 | `sorted-sets/combining-sorted-sets` |
| `ZINTERCARD` | sorted-set | 7.0.0 | `sorted-sets/combining-sorted-sets` |
| `ZINTERSTORE` | sorted-set | 2.0.0 | `sorted-sets/combining-sorted-sets` |
| `ZLEXCOUNT` | sorted-set | 2.8.9 | `sorted-sets/lex-ranges` |
| `ZMPOP` | sorted-set | 7.0.0 | `sorted-sets/popping` |
| `ZMSCORE` | sorted-set | 6.2.0 | `sorted-sets/scores-and-ranks` |
| `ZPOPMAX` | sorted-set | 5.0.0 | `sorted-sets/popping` |
| `ZPOPMIN` | sorted-set | 5.0.0 | `sorted-sets/popping` |
| `ZRANDMEMBER` | sorted-set | 6.2.0 | `sorted-sets/range-queries` |
| `ZRANGE` | sorted-set | 1.2.0 | `sorted-sets/range-queries` |
| `ZRANGEBYLEX` | sorted-set | 2.8.9 | `sorted-sets/lex-ranges` |
| `ZRANGEBYSCORE` | sorted-set | 1.0.5 | `sorted-sets/range-queries` |
| `ZRANGESTORE` | sorted-set | 6.2.0 | `sorted-sets/range-queries` |
| `ZRANK` | sorted-set | 2.0.0 | `sorted-sets/scores-and-ranks` |
| `ZREM` | sorted-set | 1.2.0 | `sorted-sets/scores-and-ranks` |
| `ZREMRANGEBYLEX` | sorted-set | 2.8.9 | `sorted-sets/lex-ranges` |
| `ZREMRANGEBYRANK` | sorted-set | 2.0.0 | `sorted-sets/range-queries` |
| `ZREMRANGEBYSCORE` | sorted-set | 1.2.0 | `sorted-sets/range-queries` |
| `ZREVRANGE` | sorted-set | 1.2.0 | `sorted-sets/range-queries` |
| `ZREVRANGEBYLEX` | sorted-set | 2.8.9 | `sorted-sets/lex-ranges` |
| `ZREVRANGEBYSCORE` | sorted-set | 2.2.0 | `sorted-sets/range-queries` |
| `ZREVRANK` | sorted-set | 2.0.0 | `sorted-sets/scores-and-ranks` |
| `ZSCAN` | sorted-set | 2.8.0 | `sorted-sets/range-queries` |
| `ZSCORE` | sorted-set | 1.2.0 | `sorted-sets/scores-and-ranks` |
| `ZUNION` | sorted-set | 6.2.0 | `sorted-sets/combining-sorted-sets` |
| `ZUNIONSTORE` | sorted-set | 2.0.0 | `sorted-sets/combining-sorted-sets` |

## Docs pages

| Page | Lesson or exclusion |
| --- | --- |
| `/` | out of scope: the site's front page |
| `/ai-agent-resources/*` | out of scope: resources for AI coding agents, not documentation of the server |
| `/apis/*` | out of scope: the REST APIs of the paid products |
| `/categories/*` | out of scope: the site's category index pages |
| `/commands/*` | out of scope: one page per command, covered command by command in the table above |
| `/develop/` | `what-redis-is/what-redis-is` |
| `/develop/ai/` | `vector-search/vector-fields` |
| `/develop/ai/agent-builder/*` | out of scope: a code generator for agents on Redis Cloud |
| `/develop/ai/ai-videos/` | out of scope: a list of videos, notebooks and integrations elsewhere |
| `/develop/ai/context-engine/*` | out of scope: a paid product |
| `/develop/ai/ecosystem-integrations/` | out of scope: a list of videos, notebooks and integrations elsewhere |
| `/develop/ai/featureform/*` | out of scope: a paid product |
| `/develop/ai/langcache/*` | out of scope: LangCache, a paid service; search-applications builds the open-source semantic cache it sells |
| `/develop/ai/notebook-collection/` | out of scope: a list of videos, notebooks and integrations elsewhere |
| `/develop/ai/redisvl/*` | out of scope: RedisVL, a Python library; search-applications names it |
| `/develop/ai/search-and-query/` | `search-indexes/creating-an-index` |
| `/develop/ai/search-and-query/administration/` | `search-indexes/creating-an-index` |
| `/develop/ai/search-and-query/administration/configuration/` | `search-features/engine-configuration` |
| `/develop/ai/search-and-query/administration/design/` | `search-indexes/creating-an-index` |
| `/develop/ai/search-and-query/administration/extensions/` | `search-features/engine-configuration` |
| `/develop/ai/search-and-query/administration/gc/` | `search-indexes/managing-indexes` |
| `/develop/ai/search-and-query/administration/indexing/` | `search-indexes/managing-indexes` |
| `/develop/ai/search-and-query/administration/overview/` | `search-indexes/creating-an-index` |
| `/develop/ai/search-and-query/advanced-concepts/` | `search-queries/query-syntax` |
| `/develop/ai/search-and-query/advanced-concepts/aggregations-syntax/` | `aggregations/aggregate-pipelines` |
| `/develop/ai/search-and-query/advanced-concepts/aggregations/` | `aggregations/aggregate-pipelines` |
| `/develop/ai/search-and-query/advanced-concepts/autocomplete/` | `search-features/autocomplete` |
| `/develop/ai/search-and-query/advanced-concepts/chinese/` | `search-queries/query-syntax` |
| `/develop/ai/search-and-query/advanced-concepts/dialects/` | `search-queries/query-syntax` |
| `/develop/ai/search-and-query/advanced-concepts/escaping/` | `search-queries/query-syntax` |
| `/develop/ai/search-and-query/advanced-concepts/expiration/` | `search-indexes/managing-indexes` |
| `/develop/ai/search-and-query/advanced-concepts/geo/` | `search-queries/query-syntax` |
| `/develop/ai/search-and-query/advanced-concepts/highlight/` | `search-queries/search-options` |
| `/develop/ai/search-and-query/advanced-concepts/phonetic_matching/` | `search-queries/scoring-and-stemming` |
| `/develop/ai/search-and-query/advanced-concepts/query_attributes/` | `search-queries/query-syntax` |
| `/develop/ai/search-and-query/advanced-concepts/query_syntax/` | `search-queries/query-syntax` |
| `/develop/ai/search-and-query/advanced-concepts/scoring/` | `search-queries/scoring-and-stemming` |
| `/develop/ai/search-and-query/advanced-concepts/sorting/` | `search-queries/search-options` |
| `/develop/ai/search-and-query/advanced-concepts/spellcheck/` | `search-features/spelling` |
| `/develop/ai/search-and-query/advanced-concepts/stemming/` | `search-queries/scoring-and-stemming` |
| `/develop/ai/search-and-query/advanced-concepts/stopwords/` | `search-queries/scoring-and-stemming` |
| `/develop/ai/search-and-query/advanced-concepts/synonyms/` | `search-features/synonyms` |
| `/develop/ai/search-and-query/advanced-concepts/tags/` | `search-indexes/field-types` |
| `/develop/ai/search-and-query/advanced-concepts/transactions/` | `search-indexes/managing-indexes` |
| `/develop/ai/search-and-query/best-practices/` | `search-queries/explain-and-profile` |
| `/develop/ai/search-and-query/best-practices/dev-to-prod-best-practices/` | `search-queries/explain-and-profile` |
| `/develop/ai/search-and-query/best-practices/index-mgmt-best-practices/` | `search-indexes/managing-indexes` |
| `/develop/ai/search-and-query/best-practices/scalable-query-best-practices/` | `search-queries/explain-and-profile` |
| `/develop/ai/search-and-query/deprecated/` | `search-indexes/managing-indexes` |
| `/develop/ai/search-and-query/deprecated/development/` | `search-indexes/managing-indexes` |
| `/develop/ai/search-and-query/deprecated/payloads/` | `search-indexes/managing-indexes` |
| `/develop/ai/search-and-query/indexing/` | `search-indexes/creating-an-index` |
| `/develop/ai/search-and-query/indexing/field-and-type-options/` | `search-indexes/field-types` |
| `/develop/ai/search-and-query/indexing/geoindex/` | `search-indexes/field-types` |
| `/develop/ai/search-and-query/indexing/interactive-demo/` | `search-indexes/creating-an-index` |
| `/develop/ai/search-and-query/indexing/schema-definition/` | `search-indexes/creating-an-index` |
| `/develop/ai/search-and-query/query/` | `search-queries/query-syntax` |
| `/develop/ai/search-and-query/query/aggregation/` | `aggregations/aggregate-pipelines` |
| `/develop/ai/search-and-query/query/combined/` | `search-queries/query-syntax` |
| `/develop/ai/search-and-query/query/exact-match/` | `search-queries/query-syntax` |
| `/develop/ai/search-and-query/query/full-text/` | `search-queries/query-syntax` |
| `/develop/ai/search-and-query/query/geo-spatial/` | `search-queries/query-syntax` |
| `/develop/ai/search-and-query/query/interactive-demo/` | `search-queries/query-syntax` |
| `/develop/ai/search-and-query/query/range/` | `search-queries/query-syntax` |
| `/develop/ai/search-and-query/query/vector-search/` | `vector-search/knn-queries` |
| `/develop/ai/search-and-query/vectors/` | `vector-search/knn-queries` |
| `/develop/ai/search-and-query/vectors/svs-compression/` | `vector-search/tuning-hnsw` |
| `/develop/ai/when-to-choose-redis/` | `vector-search/vector-fields` |
| `/develop/clients/` | `node-redis/connecting` |
| `/develop/clients/client-side-caching/` | `client-side-caching/tracking` |
| `/develop/clients/connection-urls/` | `node-redis/connecting` |
| `/develop/clients/dotnet/*` | `other-clients/go-and-dotnet` |
| `/develop/clients/error-handling/` | `node-redis/errors-and-reconnects` |
| `/develop/clients/failover/` | `node-redis/errors-and-reconnects` |
| `/develop/clients/go/*` | `other-clients/go-and-dotnet` |
| `/develop/clients/hiredis/*` | `other-clients/more-clients` |
| `/develop/clients/ioredis/*` | `node-redis/connecting` |
| `/develop/clients/jedis/*` | `other-clients/java-clients` |
| `/develop/clients/lettuce/*` | `other-clients/java-clients` |
| `/develop/clients/nodejs/*` | `node-redis/connecting` |
| `/develop/clients/observability/` | `node-redis/errors-and-reconnects` |
| `/develop/clients/om-clients/` | `other-clients/more-clients` |
| `/develop/clients/patterns/*` | `node-redis/errors-and-reconnects` |
| `/develop/clients/php/*` | `other-clients/more-clients` |
| `/develop/clients/pools-and-muxing/` | `node-redis/connecting` |
| `/develop/clients/redis-py/*` | `other-clients/python-clients` |
| `/develop/clients/redis-vl/*` | `other-clients/python-clients` |
| `/develop/clients/ruby/*` | `other-clients/more-clients` |
| `/develop/clients/rust/*` | `other-clients/more-clients` |
| `/develop/clients/sch/` | `other-clients/more-clients` |
| `/develop/clients/version-support/` | `other-clients/more-clients` |
| `/develop/data-types/` | `what-redis-is/the-data-model` |
| `/develop/data-types/arrays/` | `arrays/the-array-type` |
| `/develop/data-types/compare-data-types/` | `what-redis-is/the-data-model` |
| `/develop/data-types/geospatial/` | `geospatial/adding-places` |
| `/develop/data-types/hashes/` | `hashes/fields` |
| `/develop/data-types/json/` | `json/documents-and-paths` |
| `/develop/data-types/json/developer/` | `json/documents-and-paths` |
| `/develop/data-types/json/indexing_json/` | `search-indexes/indexing-json` |
| `/develop/data-types/json/path/` | `json/documents-and-paths` |
| `/develop/data-types/json/performance/` | `json/json-types-and-memory` |
| `/develop/data-types/json/ram/` | `json/json-types-and-memory` |
| `/develop/data-types/json/resp3/` | `json/json-types-and-memory` |
| `/develop/data-types/json/use_cases/` | `json/documents-and-paths` |
| `/develop/data-types/lists/` | `lists/pushing-and-popping` |
| `/develop/data-types/probabilistic/` | `probabilistic/bloom-filters` |
| `/develop/data-types/probabilistic/bloom-filter/` | `probabilistic/bloom-filters` |
| `/develop/data-types/probabilistic/configuration/` | `probabilistic/bloom-filters` |
| `/develop/data-types/probabilistic/count-min-sketch/` | `probabilistic/count-min-sketch` |
| `/develop/data-types/probabilistic/cuckoo-filter/` | `probabilistic/cuckoo-filters` |
| `/develop/data-types/probabilistic/hyperloglogs/` | `hyperloglog/counting-uniques` |
| `/develop/data-types/probabilistic/t-digest/` | `probabilistic/t-digest` |
| `/develop/data-types/probabilistic/top-k/` | `probabilistic/top-k` |
| `/develop/data-types/sets/` | `sets/members` |
| `/develop/data-types/sorted-sets/` | `sorted-sets/scores-and-ranks` |
| `/develop/data-types/streams/` | `streams/adding-entries` |
| `/develop/data-types/streams/idempotency/` | `streams/adding-entries` |
| `/develop/data-types/strings/` | `strings/getting-and-setting` |
| `/develop/data-types/strings/bitfields/` | `bitmaps-and-bitfields/bitfields` |
| `/develop/data-types/strings/bitmaps/` | `bitmaps-and-bitfields/bits` |
| `/develop/data-types/timeseries/` | `time-series/creating-series` |
| `/develop/data-types/timeseries/configuration/` | `time-series/creating-series` |
| `/develop/data-types/timeseries/out-of-order_performance_considerations/` | `time-series/adding-samples` |
| `/develop/data-types/timeseries/use_cases/` | `time-series/creating-series` |
| `/develop/data-types/vector-sets/` | `vector-sets/adding-vectors` |
| `/develop/data-types/vector-sets/filtered-search/` | `vector-sets/vector-set-attributes` |
| `/develop/data-types/vector-sets/memory/` | `vector-sets/inspecting-vector-sets` |
| `/develop/data-types/vector-sets/performance/` | `vector-sets/inspecting-vector-sets` |
| `/develop/data-types/vector-sets/scalability/` | `vector-sets/inspecting-vector-sets` |
| `/develop/data-types/vector-sets/troubleshooting/` | `vector-sets/inspecting-vector-sets` |
| `/develop/get-started/` | `what-redis-is/what-redis-is` |
| `/develop/get-started/data-store/` | `what-redis-is/the-data-model` |
| `/develop/get-started/faq/` | `what-redis-is/what-redis-is` |
| `/develop/get-started/rag/` | `search-applications/rag-retrieval` |
| `/develop/get-started/redis-in-ai/` | `vector-search/vector-fields` |
| `/develop/get-started/search-tutorial/` | `search-indexes/creating-an-index` |
| `/develop/get-started/search-tutorial/aggregation/` | `aggregations/aggregate-pipelines` |
| `/develop/get-started/search-tutorial/data-modeling/` | `search-indexes/creating-an-index` |
| `/develop/get-started/search-tutorial/indexing/` | `search-indexes/creating-an-index` |
| `/develop/get-started/search-tutorial/search/` | `search-queries/query-syntax` |
| `/develop/get-started/search-tutorial/vector-search/` | `vector-search/knn-queries` |
| `/develop/programmability/` | `lua-scripting/eval` |
| `/develop/programmability/eval-intro/` | `lua-scripting/eval` |
| `/develop/programmability/functions-intro/` | `functions/loading-libraries` |
| `/develop/programmability/lua-api/` | `lua-scripting/the-lua-api` |
| `/develop/programmability/lua-debugging/` | `lua-scripting/the-lua-api` |
| `/develop/pubsub/` | `pub-sub/channels` |
| `/develop/pubsub/keyspace-notifications/` | `keyspace-notifications/enabling-notifications` |
| `/develop/pubsub/subkeyspace-notifications/` | `keyspace-notifications/hash-field-events` |
| `/develop/reference/` | `what-redis-is/reading-a-command-page` |
| `/develop/reference/client-side-caching/` | `client-side-caching/tracking` |
| `/develop/reference/clients/` | `resp-protocol/client-commands` |
| `/develop/reference/command-arguments/` | `what-redis-is/reading-a-command-page` |
| `/develop/reference/command-tips/` | `what-redis-is/reading-a-command-page` |
| `/develop/reference/errors/*` | `debugging-and-incidents/common-failures` |
| `/develop/reference/eviction/` | `eviction/eviction-policies` |
| `/develop/reference/gopher/` | `resp-protocol/talking-with-nc` |
| `/develop/reference/key-specs/` | `what-redis-is/reading-a-command-page` |
| `/develop/reference/modules/` | `configuration/modules` |
| `/develop/reference/modules/modules-api-ref/` | `configuration/modules` |
| `/develop/reference/modules/modules-blocking-ops/` | `configuration/modules` |
| `/develop/reference/modules/modules-native-types/` | `configuration/modules` |
| `/develop/reference/protocol-spec/` | `resp-protocol/resp2` |
| `/develop/reference/sentinel-clients/` | `sentinel/sentinel-clients` |
| `/develop/setup/` | out of scope: a guide to setting up an AI coding agent against Redis Cloud |
| `/develop/setup/build-with-an-agent/` | out of scope: a guide to setting up an AI coding agent against Redis Cloud |
| `/develop/tools/` | `redis-cli/one-shot-and-interactive` |
| `/develop/tools/cli/` | `redis-cli/one-shot-and-interactive` |
| `/develop/tools/insight/*` | `the-wider-redis/redis-insight` |
| `/develop/tools/redis-for-vscode/*` | `the-wider-redis/redis-insight` |
| `/develop/use-cases/` | `caching-and-sessions/cache-aside` |
| `/develop/use-cases/cache-aside/*` | `caching-and-sessions/cache-aside` |
| `/develop/use-cases/feature-store/*` | `realtime-analytics/counters-and-uniques` |
| `/develop/use-cases/job-queue/*` | `queues-and-jobs/list-queues` |
| `/develop/use-cases/leaderboard/*` | `leaderboards/ranking` |
| `/develop/use-cases/memory-layer/*` | `search-applications/rag-retrieval` |
| `/develop/use-cases/prefetch-cache/*` | `caching-and-sessions/write-through` |
| `/develop/use-cases/pub-sub/*` | `pub-sub/delivery-guarantees` |
| `/develop/use-cases/rate-limiter/*` | `rate-limiters/fixed-window` |
| `/develop/use-cases/recommendation-engine/*` | `search-applications/rag-retrieval` |
| `/develop/use-cases/semantic-cache/*` | `search-applications/a-semantic-cache` |
| `/develop/use-cases/session-store/*` | `caching-and-sessions/sessions` |
| `/develop/use-cases/streaming/*` | `queues-and-jobs/stream-jobs` |
| `/develop/use-cases/time-series-dashboard/*` | `realtime-analytics/a-dashboard` |
| `/develop/using-commands/` | `what-redis-is/reading-a-command-page` |
| `/develop/using-commands/keyspace/` | `keys-and-the-keyspace/naming-keys` |
| `/develop/using-commands/multi-key-operations/` | `hash-slots/slots-and-hash-tags` |
| `/develop/using-commands/pipelining/` | `pipelining/round-trips` |
| `/develop/using-commands/transactions/` | `transactions/multi-and-exec` |
| `/develop/whats-new/` | `what-redis-is/redis-open-source-8` |
| `/develop/whats-new/6-2/` | `what-redis-is/redis-open-source-8` |
| `/develop/whats-new/7-2/` | `what-redis-is/redis-open-source-8` |
| `/develop/whats-new/7-4/` | `what-redis-is/redis-open-source-8` |
| `/develop/whats-new/8-0/` | `what-redis-is/redis-open-source-8` |
| `/develop/whats-new/8-10/` | `what-redis-is/redis-open-source-8` |
| `/develop/whats-new/8-2/` | `what-redis-is/redis-open-source-8` |
| `/develop/whats-new/8-4/` | `what-redis-is/redis-open-source-8` |
| `/develop/whats-new/8-6/` | `what-redis-is/redis-open-source-8` |
| `/develop/whats-new/8-8/` | `what-redis-is/redis-open-source-8` |
| `/develop/whats-new/redis-feature-sets/` | `what-redis-is/what-redis-is` |
| `/embeds/*` | out of scope: page fragments the site embeds in other pages |
| `/get-started/` | out of scope: the site's front page for getting started, which links to /develop/get-started/ |
| `/glossary/*` | out of scope: the glossary; terms are defined where each lesson uses them |
| `/integrate/*` | out of scope: integrations with other products and frameworks |
| `/operate/` | out of scope: the operate section's index page, which links to the pages below it |
| `/operate/featureform/*` | out of scope: a paid product |
| `/operate/iris/*` | out of scope: a paid product |
| `/operate/kubernetes/*` | out of scope: Redis Enterprise for Kubernetes, a paid product |
| `/operate/oss_and_stack/` | `installing-and-running/the-packages` |
| `/operate/oss_and_stack/install/*` | `installing-and-running/the-packages` |
| `/operate/oss_and_stack/install/upgrade/*` | `rolling-upgrades/upgrading-a-replicated-set` |
| `/operate/oss_and_stack/management/` | `installing-and-running/the-packages` |
| `/operate/oss_and_stack/management/admin/` | `configuration/settings-that-matter` |
| `/operate/oss_and_stack/management/config/` | `installing-and-running/redis-conf` |
| `/operate/oss_and_stack/management/debugging/` | `debugging-and-incidents/crash-reports-and-debug` |
| `/operate/oss_and_stack/management/optimization/` | `performance/redis-benchmark` |
| `/operate/oss_and_stack/management/optimization/benchmarks/` | `performance/redis-benchmark` |
| `/operate/oss_and_stack/management/optimization/cpu-profiling/` | `performance/the-cost-of-commands` |
| `/operate/oss_and_stack/management/optimization/latency-monitor/` | `observability/slowlog-and-latency` |
| `/operate/oss_and_stack/management/optimization/latency/` | `event-loop-and-threads/blocking-the-server` |
| `/operate/oss_and_stack/management/optimization/memory-optimization/` | `memory/fragmentation-and-defrag` |
| `/operate/oss_and_stack/management/persistence/` | `persistence-strategy/choosing` |
| `/operate/oss_and_stack/management/replication/` | `replication/replicaof` |
| `/operate/oss_and_stack/management/scaling/` | `creating-a-cluster/cluster-create` |
| `/operate/oss_and_stack/management/security/` | `security-and-acls/passwords` |
| `/operate/oss_and_stack/management/security/acl/` | `security-and-acls/acl-users` |
| `/operate/oss_and_stack/management/security/encryption/` | `security-and-acls/tls` |
| `/operate/oss_and_stack/management/sentinel/` | `sentinel/setting-up-sentinel` |
| `/operate/oss_and_stack/management/troubleshooting/` | `debugging-and-incidents/common-failures` |
| `/operate/oss_and_stack/reference/` | `event-loop-and-threads/the-event-loop` |
| `/operate/oss_and_stack/reference/arm/` | `installing-and-running/the-packages` |
| `/operate/oss_and_stack/reference/cluster-spec/` | `creating-a-cluster/the-cluster-bus` |
| `/operate/oss_and_stack/reference/internals/` | `event-loop-and-threads/the-event-loop` |
| `/operate/oss_and_stack/reference/internals/internals-rediseventlib/` | `event-loop-and-threads/the-event-loop` |
| `/operate/oss_and_stack/reference/internals/internals-sds/` | `strings/string-encodings` |
| `/operate/oss_and_stack/reference/internals/internals-vm/` | `what-redis-is/what-redis-is` |
| `/operate/oss_and_stack/reference/internals/rdd/` | `what-redis-is/redis-open-source-8` |
| `/operate/oss_and_stack/reference/signals/` | `installing-and-running/shutting-down` |
| `/operate/oss_and_stack/stack-with-enterprise/*` | out of scope: the modules as Redis Software ships them, and release notes; lessons cite the notes where a version matters |
| `/operate/radar/*` | out of scope: a paid product |
| `/operate/rc/*` | out of scope: Redis Cloud, a paid product; the-wider-redis says what it adds |
| `/operate/rdi/*` | out of scope: Redis Data Integration, a paid product |
| `/operate/redisinsight/*` | `the-wider-redis/redis-insight` |
| `/operate/rs/*` | out of scope: Redis Software, a paid product; the-wider-redis says what it adds |
| `/tags/*` | out of scope: the site's tag index pages |
