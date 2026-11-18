---
id: one-box-many-nodes
title: "One box, many nodes"
summary: "This whole course runs its clusters as Docker containers on a single sandbox machine, and this lesson pins down exactly what that model is and where it bends. A node is a container: its own process table, its own hostname, its own filesystem, so from the inside it looks like a machine. What it is not is a separate computer -- every container on the box shares one Linux kernel and one disk. You run two containers, prove they are isolated where a node should be isolated, prove they share a kernel and a disk where real machines would not, and learn the one seam that follows from that: a kernel-level stunt in one container can take the whole box down."
minutes: 24
objectives:
  - Describe the course model where a cluster is N Docker containers on one sandbox node
  - Show that each container has its own process table, hostname and filesystem, so it reasons like a machine
  - Show that all containers share the host's one kernel and one disk, which a real cluster would not
  - Explain the seam this creates -- a kernel write or a full disk in one container hits every container
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Trade-offs in Data Systems Architecture (Ch. 1)"
    url: https://dataintensive.net/
resources:
  - title: "Docker overview -- what a container is"
    url: https://docs.docker.com/get-started/docker-overview/
    kind: docs
  - title: "Linux namespaces (man7)"
    url: https://man7.org/linux/man-pages/man7/namespaces.7.html
    kind: reference
    note: "The kernel feature that gives each container its own view of processes, hostname, mounts and network."
---

The previous part argued that a distributed system is a set of nodes that fail independently and
share nothing but messages. That is the thing you want to study. The problem is that owning twenty
real machines to study it on is absurd, so this course does what every systems course quietly does:
it fakes the nodes with containers and runs the whole cluster on one sandbox box. This lesson is
about being honest about that fake -- where a container behaves exactly like a node, and the two
places it does not, because both of those places will bite you later if you forget them now.

A **node**, in every other part of this course, means one Docker container. When a lesson says "start
a three-node cluster," it means start three containers. They will have names, addresses and roles,
they will talk to each other only over a network you can cut, and from the inside each one believes
it is a whole computer. That belief is not a trick played on you; it is a trick the Linux kernel
plays on the processes inside the container, and it is good enough that databases, message brokers
and consensus systems run inside containers in production without ever noticing.

## Where a container is a machine

Start two containers and do nothing with them yet:

```console runnable
$ docker run -d --name n1 alpine:3.21 tail -f /dev/null
7427dd8968d044ea2907e1f9f072cccc0f87175926876f2c992d38888a684367
$ docker run -d --name n2 alpine:3.21 tail -f /dev/null
700295f2c3d0ca37cc635a2044a0bfd7fac8a43e143caf1403e85f7b73b1e053
```

`tail -f /dev/null` is a process that does nothing forever; it just keeps the container alive so we
have something to look at. Now ask each one who it is:

```console runnable
$ docker exec n1 hostname
7427dd8968d0
$ docker exec n2 hostname
700295f2c3d0
```

Two different hostnames. Each container has its own, because the kernel gives it a private **UTS
namespace** -- its own slot for the hostname the machine calls itself. Ask each one what processes
are running and the separation goes deeper:

```console runnable
$ docker exec n1 ps -o pid,comm
PID   COMMAND
    1 tail
   13 ps
$ docker exec n2 ps -o pid,comm
PID   COMMAND
    1 tail
   13 ps
```

Inside `n1`, the `tail` process is PID 1 -- the first process, the one a real machine reserves for
init. Inside `n2`, a different `tail` is also PID 1. Neither container can see the other's processes,
or the hundreds of host processes running outside both of them. That is a private **PID namespace**:
its own process table, numbered from 1, as if nothing else on the box exists.

And they share no files. Write a fact into `n1` and `n2` has never heard of it:

```console runnable
$ docker exec n1 sh -c 'echo "only n1 knows this" > /note'
$ docker exec n2 cat /note
cat: can't open '/note': No such file or directory
```

That `cat` fails -- `/note` exists in `n1`'s filesystem and nowhere else. Each container has its own
**mount namespace**, its own root filesystem assembled from the image, so a write in one is invisible
in the other. Own hostname, own process table, own filesystem: three of the properties that make a
machine feel like a machine, and a container has all three. This is why the fake holds up. For the
purpose of "node A sends node B a message and cannot read node B's memory or disk," a container is a
faithful stand-in for a node.

```mermaid
flowchart TB
  subgraph box["One sandbox box -- one Linux kernel, one disk"]
    direction LR
    subgraph n1["container n1"]
      P1["PID 1: tail<br/>hostname n1<br/>its own / filesystem"]
    end
    subgraph n2["container n2"]
      P2["PID 1: tail<br/>hostname n2<br/>its own / filesystem"]
    end
    K["shared kernel (syscalls, scheduler, net stack)"]
    D[("shared disk /var/lib/docker")]
    P1 --- K
    P2 --- K
    P1 --- D
    P2 --- D
  end
```

## Where the fake stops: one kernel

Here is the first place a container is not a machine. A real cluster of twenty machines has twenty
kernels. Twenty copies of the scheduler, twenty page caches, twenty independent things that can panic
one at a time. Your containers have exactly one kernel between them, the host's, and every system
call every container makes is handled by that single kernel. Prove it by asking each container which
kernel it is running:

```console runnable
$ uname -r
6.12.76-linuxkit
$ docker exec n1 uname -r
6.12.76-linuxkit
$ docker exec n2 uname -r
6.12.76-linuxkit
```

All three print the same string. The host and both "nodes" are running the identical kernel, because
there is only one. A container does not boot a kernel; it is a set of processes the host kernel
isolates with namespaces and limits with cgroups. The image ships a userland -- `ls`, `sh`, a libc --
but never a kernel.

This is mostly a gift. It is why you can run a dozen nodes on one modest box: a container costs a
process and some bookkeeping, not a whole virtual machine with its own kernel and RAM carved out. It
is also the first seam. Anything that is really a property of the kernel is shared, not per-node: the
clock the kernel keeps, the kernel modules that are loaded, the kernel version itself. A later part
of this course moves a container's clock to simulate skew, and it has to do that with a time-faking
library loaded into that container's processes, precisely because it cannot give one container a
different kernel clock -- there is no such thing here.

## Where the fake stops: one disk

The second seam is storage. Each container has its own filesystem *view*, as `/note` just showed, but
those views are all layers stacked on the host's one physical disk, under `/var/lib/docker`. There is
one pool of free space and every container draws from it. Ask two containers how much room is left and
they are looking at the same tank:

```console runnable
$ docker exec n1 sh -c 'df -P / | tail -1'
overlay              234492896  35727556 186780908  16% /
$ docker exec n2 sh -c 'df -P / | tail -1'
overlay              234492896  35727556 186780908  16% /
```

The filesystems are separate but the free space is one number, shared. Fill it from inside one
container and every other container -- and the host -- runs out at the same moment. On a real cluster,
one node filling its disk is one node's problem; here it is everyone's. This course's own notes warn
about exactly this: free space on the sandbox swings around because other work is sharing the same
disk, and a lab that writes a huge file can starve the box.

The sharpest version of the seam is the kernel one restated: because every container's syscalls go
through the one host kernel, a stunt that corrupts or wedges the kernel from inside a container does
not crash a node, it crashes the box and takes every other "node" with it. A real cluster physically
cannot do this to itself from one machine. So the rule this course follows, and the reason it is
careful about which labs get elevated privileges, is simple: treat the kernel and the disk as shared
infrastructure you are borrowing, not as per-node resources you own.

## Cleaning up

Every lesson that starts containers ends by removing them, so the next lesson starts from nothing:

```console runnable
$ docker rm -f n1 n2
n1
n2
```

So the model is: a node is a container, and a container is isolated exactly where a node must be
isolated -- its processes, its name, its files are its own, and it can learn about another node only
over the network. But all of them lean on one kernel and one disk underneath, which is what makes the
whole cluster fit on one box and also what makes a few specific experiments dangerous. Keep both
halves in mind. The next lesson gives these nodes a network of their own and lets them find each other
by name.

```command
id: prove-shared-kernel
question: "n1 is one of the two containers. Print the kernel release string n1 is running on, so you can compare it to the host's -- the proof that a container borrows the host kernel rather than booting its own."
accept:
  - docker exec n1 uname -r
  - docker container exec n1 uname -r
pattern: '^docker (container )?exec n1 uname -r$'
placeholder: docker exec n1 uname …
```

```quiz
id: obmn-node-is-container
question: "In this course, what does a lesson mean when it says 'start a three-node cluster'?"
options:
  - text: "Start three Docker containers on the one sandbox box; each container plays the part of a node"
    correct: true
  - text: "Provision three separate virtual machines, each with its own kernel"
    correct: false
  - text: "Start three processes inside one container"
    correct: false
  - text: "Rent three physical servers and join them to a cluster"
    correct: false
explain: "The course fakes nodes with containers so a whole cluster fits on one sandbox machine. Each container has its own process table, hostname and filesystem, so it reasons like a machine from the inside, and the nodes talk only over a network you can shape and cut. They are not separate virtual machines -- they share the host's single kernel -- and they are not three processes in one container, because that would share a process table and a filesystem, which nodes must not."
```

```quiz
id: obmn-what-is-shared
question: "Two containers act as two nodes on the sandbox box. Which pair of things do they genuinely share, as opposed to each having its own?"
options:
  - text: "The host's single Linux kernel and the host's single disk (free-space pool)"
    correct: true
  - text: "Their process tables and their root filesystems"
    correct: false
  - text: "Their hostnames and their network interfaces"
    correct: false
  - text: "Nothing at all -- containers are fully independent machines"
    correct: false
explain: "Namespaces give each container its own process table, hostname, mounts and network view, so those are not shared -- that is what makes a container feel like a machine. But a container does not boot a kernel; every syscall from every container is served by the one host kernel, which is why uname -r reads the same in both. And every container's filesystem layers live on the host's one disk under /var/lib/docker, so they draw from a single free-space pool. Kernel and disk are the shared infrastructure; everything a node should own is private."
```

```quiz
id: obmn-the-seam
question: "Why does this course treat a kernel-level experiment inside one container as dangerous in a way a real cluster would not?"
options:
  - text: "Every container's syscalls go through the one shared host kernel, so wedging or corrupting the kernel from inside a container crashes the whole box and takes every other node with it"
    correct: true
  - text: "Containers cannot make system calls at all, so any kernel operation is undefined behaviour"
    correct: false
  - text: "Each container has its own kernel, and swapping it confuses Docker's bookkeeping"
    correct: false
  - text: "The experiment would only affect that one container, which is a waste of a lesson"
    correct: false
explain: "On a real cluster of separate machines, one node abusing its kernel is one node's crash and the others are untouched. Here there is a single kernel behind all the containers, so a stunt that panics or wedges it does not take down a node, it takes down the box and every node on it at once. The same logic applies to the shared disk: one container filling it starves them all. That is why the course is careful about which labs run with elevated privileges and never moves the real kernel clock."
```
