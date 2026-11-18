---
id: sort-merge-join
title: "Sort-merge join"
summary: "A join asks for records from two datasets that share a key, and the obvious way to do it -- look each one up as you go -- dies at batch scale because every lookup is a random seek or a remote round trip. The sort-merge join refuses to look anything up. It sorts both sides by the join key and then walks them together in a single linear pass, so it streams both inputs and never has to hold either one whole in memory. This lesson builds it out of Unix sort and join, shows why the inputs must be sorted first, and explains why sorting both sides is the right move precisely when both sides are too big to fit in memory."
minutes: 32
objectives:
  - "Explain why a per-record lookup join is catastrophic at batch scale and what replaces it"
  - "Build a sort-merge join from Unix sort and join and read the single linear merge pass"
  - "Show why both inputs must be sorted on the join key and what join does when they are not"
  - "Map the one-machine pipeline onto a reduce-side join: tag, shuffle, secondary sort, merge"
  - "Say when sort-merge wins -- both sides large, bounded memory, streaming -- and what it costs"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Batch Processing (Chapter 10)"
    url: https://dataintensive.net/
  - title: "MapReduce: Simplified Data Processing on Large Clusters (Dean and Ghemawat, 2004)"
    url: https://research.google.com/archive/mapreduce.html
resources:
  - title: "GNU coreutils: join"
    url: https://www.gnu.org/software/coreutils/manual/html_node/join-invocation.html
    kind: reference
    note: "The Unix join command does a sort-merge join on one machine and requires both inputs sorted on the join field."
---

A join is a question about two datasets at once: for every record on one side, find the records on
the other side that share a key, and put them together. Attach each user's profile to each of their
events. Attach each order's line items. Attach each page view to the article it hit. The question is
everywhere, and the naive answer is a trap.

The naive answer is to walk one dataset and, for each record, go and fetch the matching record from
the other side -- a lookup. On a single small table that is fine. At batch scale it is a disaster,
and for a reason worth being precise about. If the other side lives in a database, every record is a
remote round trip, and a billion records is a billion round trips over a network that adds a
millisecond or more to each one; the job that should take minutes takes a week, and it hammers the
production database it is querying into the ground while it does. If the other side lives on disk,
every lookup is a random seek, and a disk that streams a gigabyte a second can do only a few hundred
random seeks a second. Either way the cost is dominated by *going to find* each matching record one
at a time.

The sort-merge join throws the whole idea of looking things up away. It brings both datasets to the
same place, sorts each of them by the join key, and then walks the two sorted streams forward
together like a zipper. Because both are in key order, the matching records for a key are adjacent in
both streams at the same moment, so the merge finds them with no seeking and no lookups -- just two
read heads moving forward and never backward. That is the entire idea, and it turns a job dominated
by random access into one dominated by a sequential scan, which is the only access pattern that goes
fast at scale.

## The two sides and the key

Give yourself two small datasets that share a key. One side is user profiles, keyed by user id; the
other is events, also keyed by user id. In real life each is terabytes; here each is a handful of
lines so you can see every record, and nothing about the method changes with size.

```console runnable
$ mkdir -p ~/lab/joins/smj && cd ~/lab/joins/smj
$ cat > users.csv <<'CSV'
3,Cy
1,Ada
4,Dot
2,Bri
CSV
$ cat > events.csv <<'CSV'
1,login
3,search
1,logout
2,login
4,purchase
3,login
CSV
$ cat users.csv events.csv
3,Cy
1,Ada
4,Dot
2,Bri
1,login
3,search
1,logout
2,login
4,purchase
3,login
```

Both files are deliberately out of order, because that is how data arrives: events land in the order
they happened, not in the order of the key you want to join on. The join you want pairs each event
with the name of the user who caused it, matching on the first field.

## Sort first, then merge

The Unix `join` command *is* a sort-merge join running on one machine, and it is blunt about its one
requirement: both inputs must already be sorted on the join field. So the job is two steps. Sort each
side by the key:

```console runnable
$ cd ~/lab/joins/smj
$ sort -t, -k1,1 users.csv > users_sorted.csv
$ sort -t, -k1,1 events.csv > events_sorted.csv
$ cat users_sorted.csv
1,Ada
2,Bri
3,Cy
4,Dot
```

`-t,` makes the comma the field separator and `-k1,1` sorts on the first field only. Now merge the
two sorted streams on their shared first field:

```console runnable
$ cd ~/lab/joins/smj
$ join -t, -1 1 -2 1 users_sorted.csv events_sorted.csv
1,Ada,login
1,Ada,logout
2,Bri,login
3,Cy,login
3,Cy,search
4,Dot,purchase
```

`-1 1` and `-2 1` say the join key is field one of the first file and field one of the second. For
each key, `join` prints the key once followed by the remaining fields from both sides, so you get one
output line per matching pair: user 1 has two events, so Ada appears twice; every event found its
user, so six events produce six joined lines. And `join` did it reading each file once, front to
back, holding only the records for the key it is currently on.

That last point is the whole reason the sort exists. Because both files are in key order, `join`
knows that when the key on one side moves past the key it is looking for, there will never be another
match for that key further down -- the file is sorted, so it is done with it. It never seeks
backward, never re-reads, and never has to remember a record once its key has gone by. One linear
pass over each side, and the memory it needs is only enough to hold the records for a single key.

```mermaid
flowchart LR
  U[users: unordered] --> SU[sort by user id]
  E[events: unordered] --> SE[sort by user id]
  SU --> M[merge: walk both in key order]
  SE --> M
  M --> O[joined pairs, in key order]
```

## What happens when the sort is skipped

The requirement is not a formality. Feed `join` the original unsorted files and it does not refuse
loudly -- it does something worse, which is to trust you and quietly produce a wrong answer:

```console runnable
$ cd ~/lab/joins/smj
$ join -t, -1 1 -2 1 users.csv events.csv
join: users.csv:2: is not sorted: 1,Ada
join: events.csv:3: is not sorted: 1,logout
3,Cy,search
1,Ada,logout
4,Dot,purchase
join: input is not in sorted order
```

`join` assumes its inputs are sorted and walks them forward exactly once. When they are not, it
marches past matches it will never come back for, warns on standard error that the input is not
sorted, and emits a fraction of the real result. The lesson is not "remember to sort"; it is that the
sort is not a preprocessing nicety, it is half of the algorithm. A merge is only correct over ordered
inputs, so producing the order is the work, and the merge itself is the cheap part that falls out of
it.

## The same thing across a cluster

On one machine, `sort` and `join` do everything. Across a cluster the shape is identical, and it is
the reduce-side join from the MapReduce model. You cannot sort a terabyte on one node, so the
framework does the sort for you as the shuffle. Each mapper reads records from one of the two
datasets and emits the join key as the output key, tagging each record with which side it came from.
The shuffle gathers every record for a given key -- from both datasets -- onto the same reducer and
delivers them in key order, which is the sort. A small refinement called a secondary sort arranges
for the profile record to arrive just before its events, so the reducer holds the one profile in a
variable and attaches it to each event that follows, then forgets it when the key changes.

```mermaid
flowchart LR
  MU[map users: emit user_id, USER:name] --> SH[shuffle: group by key, sorted]
  ME[map events: emit user_id, EVENT:action] --> SH
  SH --> R1[reduce key 1: hold Ada, attach each event]
  SH --> R2[reduce key 2: hold Bri, attach each event]
  R1 --> O[joined output]
  R2 --> O
```

The Unix `sort` you ran by hand is the shuffle, done by one of the most optimized programs ever
written; across a cluster it is done by moving key-value pairs over the network and merge-sorting them
on each reducer. Same algorithm, same guarantee, same single linear merge at the end. This is why the
previous module spent so long on the shuffle: a reduce-side join is just a shuffle whose reducer
merges two tagged streams instead of folding one.

## When sort-merge is the right join

Sorting both sides is not free -- it is the cost of the whole operation, and on a cluster it is the
network-bound shuffle. So why pay it? Because of the one property nothing else gives you: a
sort-merge join streams both inputs and holds neither one whole in memory. Its memory footprint is
the records for a single key, no matter how large the two datasets are. That is exactly the situation
where the alternatives fail. The next lesson's broadcast join is faster and skips the sort entirely
-- but only when one side is small enough to fit in memory. When *both* sides are too big for memory,
you cannot build a hash table of either one, and the broadcast join is simply not available. The
sort-merge join is the one that still works, because sorting is something you can do to data far
larger than memory by spilling runs to disk and merging them.

So the rule is plain. If one side is small, broadcast it and hash-join (next lesson). If both sides
are large, sort-merge is the join that fits in memory you do not have, and the sort you pay for is the
price of never doing a random lookup. Everything else about making joins fast at scale -- avoiding
the per-record round trip, turning random access into sequential access, letting the framework retry
a reducer because its input is a deterministic function of the shuffle -- follows from that one
choice.

```quiz
id: smj-why-not-lookup
question: "Why is a per-record lookup join (walk one dataset, fetch each match from the other side as you go) a disaster at batch scale?"
options:
  - text: "Every record becomes a random seek on disk or a remote round trip, and billions of them are dominated by the cost of going to find each match one at a time -- it also hammers the system being queried"
    correct: true
  - text: "It produces the wrong answer, because lookups can miss records that arrive late"
    correct: false
  - text: "It uses too much memory, since every match must be cached"
    correct: false
  - text: "It cannot express an outer join, only an inner join"
    correct: false
explain: "The lookup is correct; it is just ruinously slow and destructive at scale. Each of a billion lookups is either a random seek -- and a disk that streams a gigabyte a second manages only a few hundred random seeks a second -- or a remote round trip that adds a millisecond and loads the production database you are querying. The cost is dominated by the act of going to find each match individually. Sort-merge replaces all of that with a sequential scan over sorted data, which is the access pattern that actually goes fast."
```

```quiz
id: smj-sort-is-half
question: "The Unix join command requires both inputs to be sorted on the join field. What is the real reason, and what does join do with unsorted input?"
options:
  - text: "The sort is half the algorithm: a merge is only correct over ordered inputs. Given unsorted input, join walks each file once, warns, and quietly emits a partial, wrong result"
    correct: true
  - text: "The sort is a performance hint; join still returns the full correct result on unsorted input, just more slowly"
    correct: false
  - text: "join refuses to run on unsorted input and exits with an error before producing anything"
    correct: false
  - text: "The sort is only needed for outer joins; inner joins work on unsorted input"
    correct: false
explain: "join makes a single forward pass over each file and relies on key order to know when it is done with a key -- once the key moves past, a sorted file guarantees there are no more matches below. On unsorted input that guarantee is false, so join marches past matches it never returns for, prints a not-sorted warning on standard error, and emits a fraction of the real join. Sorting is not preprocessing; producing the order is the work, and the merge is the cheap part that falls out of it."
```

```quiz
id: smj-memory
question: "A sort-merge join holds how much data in memory while it merges, and why does that matter?"
options:
  - text: "Only the records for the single key it is currently on, because both sides are in key order -- which is why it still works when both datasets are far larger than memory"
    correct: true
  - text: "The entire smaller of the two datasets, loaded into a hash table before the merge begins"
    correct: false
  - text: "Both datasets in full, which is why it needs machines with a lot of RAM"
    correct: false
  - text: "Nothing at all; the merge runs entirely on disk with no memory"
    correct: false
explain: "Because both inputs arrive in key order, the merge needs only the records for the key it is currently matching; when the key advances it forgets everything behind it and never seeks back. That bounded footprint is the point. A broadcast hash join needs one whole side resident in memory, so it is unavailable when both sides are too big. Sort-merge streams both and spills the sort to disk, so it is the join that works on data larger than memory -- which is exactly when you reach for it."
```

```quiz
id: smj-reduce-side
question: "How does the one-machine pipeline (sort both sides, then merge) map onto a reduce-side join across a cluster?"
options:
  - text: "Mappers emit the join key tagged with which dataset the record came from; the shuffle groups and sorts every record for a key onto one reducer (that is the sort), and the reducer merges the two tagged streams"
    correct: true
  - text: "Each mapper performs the whole join locally on its split, and the reducer concatenates the results"
    correct: false
  - text: "The reducer sorts the data; the mappers only read the input splits unchanged"
    correct: false
  - text: "There is no reducer; a sort-merge join is always a map-side operation"
    correct: false
explain: "The shuffle is the distributed sort. Each mapper emits records keyed by the join key and tagged with their source dataset; the shuffle gathers every record for a key -- from both datasets -- onto the same reducer in key order. A secondary sort delivers the profile record before its events so the reducer holds the one profile and attaches it to each event, then drops it when the key changes. The Unix sort you ran by hand is exactly this shuffle, and the reducer's merge is the same single linear pass."
```

## Practice

```task
id: smj-join-two-sides
title: "Sort-merge join two unsorted datasets"
goal: |
  Work in `/home/learner/lab/joins/practice`. The setup has written two unsorted files:
  `users.csv` with lines `user_id,name`, and `events.csv` with lines `user_id,action`. Every event
  belongs to a user that exists in `users.csv`.

  Do a sort-merge join on `user_id` and capture the result:

  1. Sort each file by the first field into `users_sorted.csv` and `events_sorted.csv`.
  2. Join the two sorted files on the first field, so each output line is `user_id,name,action`.
  3. Sort that joined output and save it to `joined.csv`.

  Do not look anything up per record and do not join the unsorted files -- the merge is only correct
  over inputs that are already in key order.
folder: /home/learner/lab/joins/practice
setup: |
  mkdir -p /home/learner/lab/joins/practice
  rm -f /home/learner/lab/joins/practice/*.csv
  cat > /home/learner/lab/joins/practice/users.csv <<'CSV'
  30,Cy
  10,Ada
  40,Dot
  20,Bri
  CSV
  cat > /home/learner/lab/joins/practice/events.csv <<'CSV'
  10,login
  30,search
  10,logout
  20,login
  40,purchase
  30,login
  20,logout
  CSV
hints:
  - "sort -t, -k1,1 FILE sorts on the first comma-separated field, which is all join needs."
  - "join -t, -1 1 -2 1 users_sorted.csv events_sorted.csv prints user_id, then the name, then the action, one line per matching pair."
  - "Pipe the join output through sort once more before saving, so joined.csv is in a stable order for the checks."
checks:
  - name: "Every event found its user: seven joined lines"
    run: cd /home/learner/lab/joins/practice && test -s joined.csv && wc -l < joined.csv
    expect: "7"
  - name: "The joined output is sorted by key"
    run: cd /home/learner/lab/joins/practice && sort -c joined.csv && echo SORTED
    expect: "SORTED"
  - name: "User 10 (Ada) is paired with both of her events"
    run: cd /home/learner/lab/joins/practice && grep -c '^10,Ada,' joined.csv
    expect: "2"
  - name: "The purchase is attached to Dot"
    run: cd /home/learner/lab/joins/practice && grep '^40,' joined.csv
    expect: "40,Dot,purchase"
solution: |
  cd /home/learner/lab/joins/practice
  sort -t, -k1,1 users.csv > users_sorted.csv
  sort -t, -k1,1 events.csv > events_sorted.csv
  join -t, -1 1 -2 1 users_sorted.csv events_sorted.csv | sort > joined.csv
```

```command
id: smj-which-is-shuffle
question: "Across a cluster, a reduce-side sort-merge join relies on one stage to sort every record for a key onto the same reducer. What is that stage called? Write one word."
accept:
  - "shuffle"
  - "the shuffle"
explain: "The shuffle is the distributed sort. Mappers emit records keyed by the join key; the shuffle gathers every record for a key, from both datasets, onto one reducer in key order, which is exactly the sort the Unix pipeline did with sort before join. The reducer then merges the two tagged streams in a single linear pass. A reduce-side join is a shuffle whose reducer happens to merge two sources instead of folding one."
```

## What to carry away

A sort-merge join refuses to look anything up. It sorts both sides by the join key and walks them
together in one forward pass, turning a job that would be a billion random seeks or round trips into
a sequential scan. The sort is not setup; it is half the algorithm, which is why `join` produces
garbage on unsorted input. Across a cluster the sort is the shuffle and the merge is the reducer, but
the guarantee is the same: both inputs stream, neither is held whole in memory, so this is the join
that works when both datasets are far too big for memory. When one side is small, there is a faster
way that skips the sort entirely -- and that is the next lesson.
