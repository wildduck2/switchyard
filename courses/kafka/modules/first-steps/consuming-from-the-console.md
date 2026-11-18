---
id: consuming-from-the-console
title: Consuming from the console
summary: "kafka-console-consumer.sh prints a topic's records. It starts at the end unless told --from-beginning, runs until stopped unless bounded with --max-messages or --timeout-ms, prints only values unless the formatter is asked for keys, partitions, offsets, timestamps and headers, and can read one partition from one offset."
minutes: 40
objectives:
  - Read a topic with `kafka-console-consumer.sh`, from the end and with `--from-beginning`
  - Bound every run with `--max-messages` and `--timeout-ms`, and read the lines it writes to stderr
  - Print keys, partitions, offsets, timestamps and headers with `--formatter-property`
  - Read one partition from one offset with `--partition` and `--offset`
  - Say why `--from-beginning` does nothing for a group that has already committed
sources:
  - title: "Quickstart"
    url: https://kafka.apache.org/44/getting-started/quickstart/
  - title: "Design: the consumer"
    url: https://kafka.apache.org/44/design/design/
  - title: "ConsoleConsumerOptions.java (the options of kafka-console-consumer.sh)"
    url: https://raw.githubusercontent.com/apache/kafka/trunk/tools/src/main/java/org/apache/kafka/tools/consumer/ConsoleConsumerOptions.java
  - title: "ConsoleConsumer.java"
    url: https://raw.githubusercontent.com/apache/kafka/trunk/tools/src/main/java/org/apache/kafka/tools/consumer/ConsoleConsumer.java
  - title: "DefaultMessageFormatter.java (what each print property prints)"
    url: https://raw.githubusercontent.com/apache/kafka/trunk/tools/src/main/java/org/apache/kafka/tools/consumer/DefaultMessageFormatter.java
---

## A topic to read

This lesson reads `readings`, a topic of three partitions with six keyed records, each with a `unit` header. Create it:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic readings --partitions 3
Created topic readings.

$ printf 'unit:c|s1:20.5\nunit:c|s2:19.0\nunit:c|s3:22.1\nunit:f|s1:69.1\nunit:c|s2:19.4\nunit:c|s3:22.0\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic readings --reader-property parse.headers=true --reader-property headers.delimiter='|' --reader-property parse.key=true --reader-property key.separator=:
```

Each line is a header, a sensor id as the key, and a reading as the value, in the format the last lesson took apart.

## Every consumer here is bounded

A consumer's job is to keep reading: run as the quickstart shows, `kafka-console-consumer.sh` waits for new records until Ctrl-C. In this course every consumer is bounded by one or both of:

- **`--max-messages N`**: exit after N records.
- **`--timeout-ms N`**: exit when no record has arrived for N milliseconds.

## From the end, by default

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic readings --timeout-ms 5000
The consumer rebalance protocol (KIP-848) is production-ready! Set group.protocol=consumer to try it out. See https://kafka.apache.org/documentation/#consumer_rebalance_protocol
[2026-11-14 15:07:44,538] ERROR Error processing message, terminating consumer process:  (org.apache.kafka.tools.consumer.ConsoleConsumer)
org.apache.kafka.common.errors.TimeoutException
Processed a total of 0 messages
```

It printed no records. A new consumer starts at the **end** of each partition, the offset the next record will get, and only shows records written after it started. Nothing was written in those five seconds, so `--timeout-ms` ended it.

Every line above came on **stderr**, none on stdout:

- **The KIP-848 notice**, `The consumer rebalance protocol (KIP-848) is production-ready!`: a notice, not an error. The console consumer joins a consumer group, and by default it still uses the older, classic group protocol; `group.protocol=consumer` would switch it to the new one. [[rebalancing]] explains both. Every console consumer in this course prints it first.
- **`ERROR Error processing message, terminating consumer process`**, then **`org.apache.kafka.common.errors.TimeoutException`** on a line of its own, with no stack trace: how the tool reports that `--timeout-ms` ran out. It looks alarming but is the normal end of a bounded run, and the tool still exits with status 0.
- **`Processed a total of 0 messages`**: the count, printed on every exit.

Since the records go to stdout and all of this to stderr, `2>/dev/null` leaves only the records, and a pipe or a file gets only the records.

## --from-beginning

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic readings --from-beginning --max-messages 6 --timeout-ms 10000 2>/dev/null
22.1
22.0
20.5
19.0
69.1
19.4
```

`--from-beginning` starts at the earliest offset of each partition, and `--max-messages 6` exits after six records. Only the values are printed.

Look at the order. It is not the order the lines were written: `22.1` and `22.0`, the third and sixth lines, came first. Each partition is read in order, but the consumer reads the partitions side by side and prints whatever each fetch returns, so the records of one partition can come before, after or between those of another, and the next run may differ. Both `s1` readings, `20.5` and then `69.1`, come in the order they were written, since one key always goes to one partition. That is the whole of Kafka's ordering guarantee: in order within a partition, no promise across partitions.

Reading the records did not remove them. Run it again and the same six come back, as the quickstart says, to confirm events are durable.

## Printing more than the value

The consumer hands each record to a **formatter**, and `--formatter-property` configures it. All the `print.` properties are off by default except `print.value`:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic readings --from-beginning --max-messages 6 --timeout-ms 10000 --formatter-property print.timestamp=true --formatter-property print.partition=true --formatter-property print.offset=true --formatter-property print.headers=true --formatter-property print.key=true 2>/dev/null
CreateTime:1794668857814	Partition:2	Offset:0	unit:c	s3	22.1
CreateTime:1794668857814	Partition:2	Offset:1	unit:c	s3	22.0
CreateTime:1794668857805	Partition:0	Offset:0	unit:c	s1	20.5
CreateTime:1794668857813	Partition:0	Offset:1	unit:c	s2	19.0
CreateTime:1794668857814	Partition:0	Offset:2	unit:f	s1	69.1
CreateTime:1794668857814	Partition:0	Offset:3	unit:c	s2	19.4
```

The fields always come in this order, separated by tabs:

- **`CreateTime:1794668857814`** (`print.timestamp`): the timestamp's type and value in Unix milliseconds. `CreateTime` means the producer set it when it made the record. A topic with `message.timestamp.type=LogAppendTime` shows `LogAppendTime`, the broker's time of writing.
- **`Partition:2`** (`print.partition`): the partition the record is in.
- **`Offset:0`** (`print.offset`): its offset in that partition. Each partition counts from 0 on its own, so there are two offset 0s, one in partition 2 and one in partition 0.
- **`unit:c`** (`print.headers`): the headers as `name:value`, joined by `,`. A record without headers prints `NO_HEADERS`.
- **`s3`** (`print.key`): the key. A null key prints `null`.
- **`22.1`**: the value, which `print.value=false` would hide.

Now you can see what the plain output hid: the keys, which partition each record lives in, and why the order looked shuffled. `s3` went to partition 2, and `s1` and `s2` both to partition 0, each in its write order; partition 1 got nothing. Three keys over three partitions need not land one per partition: the hash decides, and two keys can share a partition while another stays empty. The `CreateTime` values are a few milliseconds apart, since the six lines were sent at once; yours differ.

`print.epoch` also exists and prints the partition leader epoch the record was written in; [[replication-and-isr]] explains epochs. Other formatter properties set the separators: `key.separator` between fields (a tab by default), `line.separator` after each record, `headers.separator` between headers, and `null.literal` for what a null prints as. The formatter prints the raw bytes of keys and values unless told a deserializer with `--key-deserializer` or `--value-deserializer`, which matters when a producer wrote numbers or Avro rather than text ([[serialization-and-schemas]]).

## One partition, one offset

`--partition N` reads only partition N, and `--offset` says where to start in it: a number, `earliest` or `latest` (the default):

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic readings --partition 1 --offset 1 --max-messages 1 --timeout-ms 10000 --formatter-property print.offset=true --formatter-property print.key=true 2>/dev/null

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic readings --partition 2 --offset earliest --timeout-ms 5000 2>/dev/null
22.1
22.0
```

The first printed nothing. Partition 1 is the empty one, so there is no record at offset 1 to read; asking for a record that does not exist is not an error, the consumer simply waits for one, and `--timeout-ms 10000` ended the wait. This is why every read here is bounded: `--max-messages 1` alone would have waited for ever. The second read partition 2 from its start, both `s3` records, and stopped five seconds after the last one. This is how you look at one record you know the address of: a partition and an offset name it exactly, as the first task below does.

With `--partition` the consumer is **assigned** that partition directly and joins no group. The tool checks the combinations:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic readings --offset 1 --max-messages 1 --timeout-ms 10000
The partition is required when offset is specified.
Option                                   Description                            
------                                   -----------                            
--bootstrap-server <String: server to    REQUIRED: The server(s) to connect to. 
  connect to>                                                                   
--command-config <String: config file>   Consumer config properties file. Note  
                                           that [command-property] takes        
                                           precedence over this config.         
--command-property <String:              Consumer config properties in the form 
  consumer_prop>                           key=value.                           
--consumer-property <String:             (DEPRECATED) Consumer config           
  consumer_prop>                           properties in the form key=value.    
                                           This option will be removed in a     
                                           future version. Use --command-       
                                           property instead.                    
--consumer.config <String: config file>  (DEPRECATED) Consumer config           
                                           properties file. Note that [command- 
                                           property] takes precedence over this 
                                           config. This option will be removed  
                                           in a future version. Use --command-  
                                           config instead.                      
--enable-systest-events                  Log lifecycle events of the consumer   
                                           in addition to logging consumed      
                                           messages. (This is specific for      
                                           system tests.)                       
--formatter <String: class>              The name of a class to use for         
                                           formatting kafka messages for        
                                           display. (default: org.apache.kafka. 
                                           tools.consumer.                      
                                           DefaultMessageFormatter)             
--formatter-config <String: config       Config properties file to initialize   
  file>                                    the message formatter. Note that     
                                           [formatter-property] takes           
                                           precedence over this config.         
--formatter-property <String: prop>      The properties to initialize the       
                                           message formatter. Default           
                                           properties include:                  
                                          print.timestamp=true|false            
                                          print.key=true|false                  
                                          print.offset=true|false               
                                          print.epoch=true|false                
                                          print.partition=true|false            
                                          print.headers=true|false              
                                          print.value=true|false                
                                          key.separator=<key.separator>         
                                          line.separator=<line.separator>       
                                          headers.separator=<headers.separator> 
                                          null.literal=<null.literal>           
                                          key.deserializer=<key.deserializer>   
                                          value.deserializer=<value.            
                                           deserializer>                        
                                          header.deserializer=<header.          
                                           deserializer>                        
                                         Users can also pass in customized      
                                           properties for their formatter; more 
                                           specifically, users can pass in      
                                           properties keyed with 'key.          
                                           deserializer.', 'value.              
                                           deserializer.' and 'headers.         
                                           deserializer.' prefixes to configure 
                                           their deserializers.                 
--from-beginning                         If the consumer does not already have  
                                           an established offset to consume     
                                           from, start with the earliest        
                                           message present in the log rather    
                                           than the latest message.             
--group <String: consumer group id>      The consumer group id of the consumer. 
--help                                   Print usage information.               
--include <String: Java regex (String)>  Regular expression specifying list of  
                                           topics to include for consumption.   
--isolation-level <String>               Set to read_committed in order to      
                                           filter out transactional messages    
                                           which are not committed. Set to      
                                           read_uncommitted to read all         
                                           messages. (default: read_uncommitted)
--key-deserializer <String:              The name of the class to use for       
  deserializer for keys>                   deserializing keys.                  
--max-messages <Integer: num_messages>   The maximum number of messages to      
                                           consume before exiting. If not set,  
                                           consumption is continual.            
--offset <String: consume offset>        The offset to consume from (a non-     
                                           negative number), or 'earliest'      
                                           which means from beginning, or       
                                           'latest' which means from end        
                                           (default: latest)                    
--partition <Integer: partition>         The partition to consume from.         
                                           Consumption starts from the end of   
                                           the partition unless '--offset' is   
                                           specified.                           
--property <String: prop>                (DEPRECATED) The properties to         
                                           initialize the message formatter.    
                                           Default properties include:          
                                          print.timestamp=true|false            
                                          print.key=true|false                  
                                          print.offset=true|false               
                                          print.epoch=true|false                
                                          print.partition=true|false            
                                          print.headers=true|false              
                                          print.value=true|false                
                                          key.separator=<key.separator>         
                                          line.separator=<line.separator>       
                                          headers.separator=<headers.separator> 
                                          null.literal=<null.literal>           
                                          key.deserializer=<key.deserializer>   
                                          value.deserializer=<value.            
                                           deserializer>                        
                                          header.deserializer=<header.          
                                           deserializer>                        
                                         Users can also pass in customized      
                                           properties for their formatter; more 
                                           specifically, users can pass in      
                                           properties keyed with 'key.          
                                           deserializer.', 'value.              
                                           deserializer.' and 'headers.         
                                           deserializer.' prefixes to configure 
                                           their deserializers.                 
                                         This option will be removed in a       
                                           future version. Use --formatter-     
                                           property instead.                    
--skip-message-on-error                  If there is an error when processing a 
                                           message, skip it instead of halt.    
--timeout-ms <Long: timeout_ms>          If specified, exit if no message is    
                                           available for consumption for the    
                                           specified interval.                  
--topic <String: topic>                  The topic to consume from.             
--value-deserializer <String:            The name of the class to use for       
  deserializer for values>                 deserializing values.                
--version                                Display Kafka version.                 

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic readings --partition 1 --offset 1 --from-beginning --max-messages 1 --timeout-ms 10000
Options from-beginning and offset cannot be specified together.
Option                                   Description                            
------                                   -----------                            
--bootstrap-server <String: server to    REQUIRED: The server(s) to connect to. 
  connect to>                                                                   
--command-config <String: config file>   Consumer config properties file. Note  
                                           that [command-property] takes        
                                           precedence over this config.         
--command-property <String:              Consumer config properties in the form 
  consumer_prop>                           key=value.                           
--consumer-property <String:             (DEPRECATED) Consumer config           
  consumer_prop>                           properties in the form key=value.    
                                           This option will be removed in a     
                                           future version. Use --command-       
                                           property instead.                    
--consumer.config <String: config file>  (DEPRECATED) Consumer config           
                                           properties file. Note that [command- 
                                           property] takes precedence over this 
                                           config. This option will be removed  
                                           in a future version. Use --command-  
                                           config instead.                      
--enable-systest-events                  Log lifecycle events of the consumer   
                                           in addition to logging consumed      
                                           messages. (This is specific for      
                                           system tests.)                       
--formatter <String: class>              The name of a class to use for         
                                           formatting kafka messages for        
                                           display. (default: org.apache.kafka. 
                                           tools.consumer.                      
                                           DefaultMessageFormatter)             
--formatter-config <String: config       Config properties file to initialize   
  file>                                    the message formatter. Note that     
                                           [formatter-property] takes           
                                           precedence over this config.         
--formatter-property <String: prop>      The properties to initialize the       
                                           message formatter. Default           
                                           properties include:                  
                                          print.timestamp=true|false            
                                          print.key=true|false                  
                                          print.offset=true|false               
                                          print.epoch=true|false                
                                          print.partition=true|false            
                                          print.headers=true|false              
                                          print.value=true|false                
                                          key.separator=<key.separator>         
                                          line.separator=<line.separator>       
                                          headers.separator=<headers.separator> 
                                          null.literal=<null.literal>           
                                          key.deserializer=<key.deserializer>   
                                          value.deserializer=<value.            
                                           deserializer>                        
                                          header.deserializer=<header.          
                                           deserializer>                        
                                         Users can also pass in customized      
                                           properties for their formatter; more 
                                           specifically, users can pass in      
                                           properties keyed with 'key.          
                                           deserializer.', 'value.              
                                           deserializer.' and 'headers.         
                                           deserializer.' prefixes to configure 
                                           their deserializers.                 
--from-beginning                         If the consumer does not already have  
                                           an established offset to consume     
                                           from, start with the earliest        
                                           message present in the log rather    
                                           than the latest message.             
--group <String: consumer group id>      The consumer group id of the consumer. 
--help                                   Print usage information.               
--include <String: Java regex (String)>  Regular expression specifying list of  
                                           topics to include for consumption.   
--isolation-level <String>               Set to read_committed in order to      
                                           filter out transactional messages    
                                           which are not committed. Set to      
                                           read_uncommitted to read all         
                                           messages. (default: read_uncommitted)
--key-deserializer <String:              The name of the class to use for       
  deserializer for keys>                   deserializing keys.                  
--max-messages <Integer: num_messages>   The maximum number of messages to      
                                           consume before exiting. If not set,  
                                           consumption is continual.            
--offset <String: consume offset>        The offset to consume from (a non-     
                                           negative number), or 'earliest'      
                                           which means from beginning, or       
                                           'latest' which means from end        
                                           (default: latest)                    
--partition <Integer: partition>         The partition to consume from.         
                                           Consumption starts from the end of   
                                           the partition unless '--offset' is   
                                           specified.                           
--property <String: prop>                (DEPRECATED) The properties to         
                                           initialize the message formatter.    
                                           Default properties include:          
                                          print.timestamp=true|false            
                                          print.key=true|false                  
                                          print.offset=true|false               
                                          print.epoch=true|false                
                                          print.partition=true|false            
                                          print.headers=true|false              
                                          print.value=true|false                
                                          key.separator=<key.separator>         
                                          line.separator=<line.separator>       
                                          headers.separator=<headers.separator> 
                                          null.literal=<null.literal>           
                                          key.deserializer=<key.deserializer>   
                                          value.deserializer=<value.            
                                           deserializer>                        
                                          header.deserializer=<header.          
                                           deserializer>                        
                                         Users can also pass in customized      
                                           properties for their formatter; more 
                                           specifically, users can pass in      
                                           properties keyed with 'key.          
                                           deserializer.', 'value.              
                                           deserializer.' and 'headers.         
                                           deserializer.' prefixes to configure 
                                           their deserializers.                 
                                         This option will be removed in a       
                                           future version. Use --formatter-     
                                           property instead.                    
--skip-message-on-error                  If there is an error when processing a 
                                           message, skip it instead of halt.    
--timeout-ms <Long: timeout_ms>          If specified, exit if no message is    
                                           available for consumption for the    
                                           specified interval.                  
--topic <String: topic>                  The topic to consume from.             
--value-deserializer <String:            The name of the class to use for       
  deserializer for values>                 deserializing values.                
--version                                Display Kafka version.                 
```

Each refusal prints one line saying what is wrong, `The partition is required when offset is specified.` and `Options from-beginning and offset cannot be specified together.`, and then the tool's whole usage text, one entry per option with its description; nothing is read. The usage text is worth one read: it lists every option this lesson uses, with the deprecated ones marked `(DEPRECATED)` and the new name to use instead.

## Groups and --from-beginning

Without `--partition`, the console consumer joins a **consumer group**. A group stores how far it has read, its committed offset per partition, in the internal topic `__consumer_offsets`. Without `--group`, the tool makes up a fresh group named `console-consumer-` and a number for each run, and turns off committing, so every run starts as a stranger. With `--group` you choose the name, and it commits:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic readings --group dashboard --from-beginning --timeout-ms 10000 2>/dev/null | wc -l
6

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic readings --group dashboard --from-beginning --timeout-ms 10000 2>/dev/null | wc -l
0
```

The first run read all six and the group `dashboard` committed its position. The second run, with the same `--from-beginning`, read nothing. `--from-beginning` only applies, in the words of the usage text, "if the consumer does not already have an established offset to consume from": it sets where a group with no committed offset starts (the consumer setting `auto.offset.reset=earliest`). A group that has committed carries on from its commit. That is how a real consumer survives a restart without reading everything again, and [[consumer-groups]] is about it.

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --list
__consumer_offsets
readings
```

`__consumer_offsets` appeared the first time a group used the broker.

## Other options

- **`--include 'regex'`** reads every topic whose name matches, in place of `--topic`.
- **`--isolation-level read_committed`** hides records of transactions that were not committed ([[transactions-and-exactly-once]]).
- **`--skip-message-on-error`** skips a record the formatter cannot print, rather than stopping.
- **`--command-property name=value`** and **`--command-config file`** pass consumer settings, such as `group.protocol=consumer`.

As with the producer, Kafka 4.2 renamed `--property` to `--formatter-property`, `--consumer-property` to `--command-property` and `--consumer.config` to `--command-config`. The old names work until 5.0 and print a deprecation notice.

```mistakes
- **Running a consumer with no bound in a script.** It never returns. Give it `--max-messages` or `--timeout-ms`.
- **Expecting records written before the consumer started without `--from-beginning`.** A new consumer starts at the end.
- **Expecting `--from-beginning` to rewind a group that has committed.** It only applies when the group has no offset.
- **Reading the interleaved output as the write order.** Order holds per partition only; print the partition to see it.
- **Taking the TimeoutException on stderr for a failure.** It is how `--timeout-ms` ends the run.
- **Combining `--group` with `--partition`.** The tool refuses: an assigned partition belongs to no group.
```

## Practice

```quiz
id: cc-default-start
question: A topic has 100 records. You start kafka-console-consumer.sh on it with no --from-beginning, --group or --partition. What does it print?
options:
  - All 100 records
  - The last record
  - text: Only records written after it started
    correct: true
  - An error, since no offset is given
explain: A new group starts at the end of each partition.
```

```quiz
id: cc-order
question: A consumer reads a three-partition topic from the beginning. In what order are the records printed?
options:
  - The exact order they were written
  - Sorted by key
  - text: In order within each partition, with the partitions interleaved
    correct: true
  - Sorted by timestamp
explain: Kafka orders records per partition, not across a topic.
```

```quiz
id: cc-stderr
question: A bounded run ends with "ERROR Error processing message ... TimeoutException". What happened?
options:
  - The broker went down
  - A record could not be printed
  - text: --timeout-ms ran out with no new record, the normal end of the run
    correct: true
  - The group failed to commit
explain: It goes to stderr, and the tool exits with status 0.
```

```quiz
id: cc-from-beginning-group
question: The group reports has committed offsets on a topic. You run the consumer with --group reports --from-beginning. Where does it start?
options:
  - At offset 0 of each partition
  - text: At the group's committed offsets
    correct: true
  - At the end of each partition
  - It refuses the combination
explain: --from-beginning only applies when the group has no committed offset.
```

```quiz
id: cc-headers
question: Which formatter property prints a record's headers, and what does it print for a record with none?
options:
  - text: print.headers=true, which prints NO_HEADERS
    correct: true
  - print.headers=true, which prints an empty field
  - print.metadata=true, which prints null
  - Headers cannot be printed by the console consumer
explain: Headers print as name:value pairs joined by commas.
```

```task
id: cc-one-record
title: Fetch one record by its address
goal: |
  The topic `sensors` has three partitions. Write the value of the record at partition 1, offset 2, and nothing else, to `~/lab/first-steps/one.txt`.
setup: |
  mkdir -p /home/learner/lab/first-steps
  rm -f /home/learner/lab/first-steps/one.txt
  kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic sensors >/dev/null 2>&1
  kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic sensors --partitions 3 >/dev/null 2>&1
  printf 'p0-a\np0-b\np0-c\n' | kcat -b localhost:9092 -P -t sensors -p 0
  printf 'p1-a\np1-b\np1-c\np1-d\n' | kcat -b localhost:9092 -P -t sensors -p 1
  printf 'p2-a\np2-b\n' | kcat -b localhost:9092 -P -t sensors -p 2
hints:
  - "`--partition 1 --offset 2 --max-messages 1`"
  - "Send stderr away with `2>/dev/null` and stdout to the file with `>`."
checks:
  - name: one.txt holds exactly the record at partition 1, offset 2
    run: cat /home/learner/lab/first-steps/one.txt
    expect: "p1-c"
solution: |
  kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic sensors --partition 1 --offset 2 --max-messages 1 --timeout-ms 10000 2>/dev/null > ~/lab/first-steps/one.txt
```

```task
id: cc-dump
title: Dump a topic with its addresses
goal: |
  Write every record of `sensors` to `~/lab/first-steps/dump.txt`, one per line, each with its partition, its offset and its value, as the console consumer's formatter prints them (`Partition:0`, a tab, `Offset:0`, a tab, the value). The consumer must stop by itself.
setup: |
  mkdir -p /home/learner/lab/first-steps
  rm -f /home/learner/lab/first-steps/dump.txt
  kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic sensors >/dev/null 2>&1
  kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic sensors --partitions 3 >/dev/null 2>&1
  printf 'p0-a\np0-b\np0-c\n' | kcat -b localhost:9092 -P -t sensors -p 0
  printf 'p1-a\np1-b\np1-c\np1-d\n' | kcat -b localhost:9092 -P -t sensors -p 1
  printf 'p2-a\np2-b\n' | kcat -b localhost:9092 -P -t sensors -p 2
hints:
  - "`--from-beginning --max-messages 9`, or `--timeout-ms 5000` if you do not know the count."
  - "`--formatter-property print.partition=true --formatter-property print.offset=true`"
checks:
  - name: dump.txt holds all nine records with partition and offset
    run: sort /home/learner/lab/first-steps/dump.txt | tr '\t' ' '
    expect: |
      Partition:0 Offset:0 p0-a
      Partition:0 Offset:1 p0-b
      Partition:0 Offset:2 p0-c
      Partition:1 Offset:0 p1-a
      Partition:1 Offset:1 p1-b
      Partition:1 Offset:2 p1-c
      Partition:1 Offset:3 p1-d
      Partition:2 Offset:0 p2-a
      Partition:2 Offset:1 p2-b
solution: |
  kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic sensors --from-beginning --max-messages 9 --timeout-ms 10000 --formatter-property print.partition=true --formatter-property print.offset=true 2>/dev/null > ~/lab/first-steps/dump.txt
```
