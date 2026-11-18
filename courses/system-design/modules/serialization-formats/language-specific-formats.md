---
id: language-specific-formats
title: "Language-specific formats"
summary: "Every language ships a one-line way to turn an in-memory object into bytes and back -- Java's Serializable, Ruby's Marshal, .NET's BinaryFormatter, Python's pickle. It is wonderfully convenient and almost always the wrong choice the moment the bytes leave the process that wrote them. This lesson shows the three traps built-in serialization walks you into: the bytes are readable only by the same language's runtime, decoding them runs arbitrary code so a hostile payload is remote code execution, and the format tracks your classes so closely that an ordinary refactor stops old data from loading. You spring all three with Python's pickle and read why a format for one process is not a format for a wire."
minutes: 30
objectives:
  - Explain what a language's built-in serialization does and why it is so tempting to reach for
  - "Show the three traps: language lock-in, code execution on decode, and breakage across versions"
  - Prove that unpickling untrusted bytes executes code chosen by whoever wrote the bytes
  - Show that an ordinary class rename or move stops old serialized data from loading at all
  - Say when built-in serialization is acceptable and what to use the instant data crosses a boundary
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Encoding and Evolution (Chapter 5)"
    url: https://dataintensive.net/
resources:
  - title: "Python pickle -- object serialization (and its security warning)"
    url: https://docs.python.org/3/library/pickle.html
    kind: reference
  - title: "CWE-502: Deserialization of Untrusted Data"
    url: https://cwe.mitre.org/data/definitions/502.html
    kind: reference
---

Your program holds objects in memory: a struct of fields, pointing at other structs, pointing at
lists and maps. That graph lives in the process's address space as pointers and machine words, and it
means nothing the moment the process ends. To keep it -- to write it to disk, or to send it to another
process -- you have to turn it into a self-contained sequence of bytes, and to use it again you have to
turn those bytes back into a graph of objects. The first direction is called **encoding**,
serialization or marshalling; the second is **decoding**, parsing or unmarshalling. The whole of this
part of the course is about the choice of what those bytes look like, and it starts with the choice
almost every language makes for you, for free, in one line.

Java has `java.io.Serializable`. Ruby has `Marshal`. Python has `pickle`. .NET had `BinaryFormatter`.
Each one lets you take any object and get bytes, and take those bytes and get the object back, with no
schema to write and nothing to think about. It feels like the problem solved. It is the single most
common serialization mistake in the field, and the reason is worth understanding exactly, because the
convenience is real and the cost is hidden until the day it is expensive.

## The one line that does it

Pickle is two functions. `dumps` turns an object into bytes, `loads` turns the bytes back:

```console runnable
$ mkdir -p ~/lab/serialize/lang && cd ~/lab/serialize/lang
$ python3 - <<'PY'
import pickle
order = {"id": 42, "items": ["book", "pen"], "paid": True}
blob = pickle.dumps(order)
print("bytes:", len(blob))
print("roundtrip:", pickle.loads(blob) == order)
PY
bytes: 56
roundtrip: True
```

No schema, no field list, no mapping code. It handles the nested list and the boolean and the whole
dictionary without being told anything about them. For a cache on disk that your own process writes
and reads back minutes later, this is genuinely the right tool, and nobody should feel bad reaching
for it there. The trouble begins the instant the bytes outlive the exact program that made them, and
there are three ways that happens.

```mermaid
flowchart TB
  O["In-memory object graph"] -->|pickle.dumps| B["Opaque bytes<br/>carrying class names + code hooks"]
  B -->|same program, same classes| G["Object back -- fine"]
  B -->|another language's runtime| L["Cannot decode at all"]
  B -->|untrusted source| X["Decoding runs the sender's code"]
  B -->|after a refactor / new version| V["Class gone -- load fails"]
```

## Trap one: the bytes only speak one language

Look at what pickle actually wrote. It is not a neutral description of the data; it is a little program
for Python's unpickling machine, and it names the Python types and modules it expects to find:

```console runnable
$ cd ~/lab/serialize/lang
$ python3 - <<'PY'
import pickle
class Order:
    def __init__(self, qty): self.qty = qty
blob = pickle.dumps(Order(3))
open("order.pkl", "wb").write(blob)
print("protocol byte:", blob[1])
print("names a module:", b"__main__" in blob)
print("names a class:", b"Order" in blob)
PY
protocol byte: 5
names a module: True
names a class: True
```

The bytes contain the literal string `__main__` and the literal string `Order`, because decoding them
means "find the class `Order` in module `__main__` and rebuild an instance of it." A Go service, a Rust
service, a Node service -- none of them has a Python `Order` class or a Python unpickling machine, so
to them these bytes are noise. Built-in serialization is, by construction, married to one language's
object model. The whole reason you distribute a system is usually that different parts are written in
different languages, or will be one day; a format that forbids that is a format you have ruled out
before you started.

Even inside one language it is fragile, which is the next two traps.

## Trap two: decoding is code execution

Here is the trap that turns a convenience into a vulnerability. Decoding a pickle does not just copy
data into fields; it is allowed to *call functions* to reconstruct the object, and the bytes get to
choose which functions. That is how pickle rebuilds things that are not plain data -- but it means a
hostile pickle can name any callable it likes. Watch a payload that, when loaded, runs a shell command
nobody asked for:

```console runnable
$ cd ~/lab/serialize/lang
$ rm -f pwned.txt
$ python3 - <<'PY'
import os, pickle
class Evil:
    def __reduce__(self):
        # __reduce__ tells pickle how to rebuild me: "call os.system with this string"
        return (os.system, ("echo attacker-controlled-code > pwned.txt",))
payload = pickle.dumps(Evil())
# The victim does not have the Evil class and never cooperates -- it just loads bytes:
del Evil
pickle.loads(payload)
PY
$ cat pwned.txt
attacker-controlled-code
```

The file `pwned.txt` exists because loading the bytes executed a command the *sender* chose. The loader
did nothing wrong in its own eyes -- it called `pickle.loads` on some bytes, the same call you use for
your own cache. This is not a pickle bug; it is the documented behaviour, and every built-in serializer
of this kind has the same shape. Java's `ObjectInputStream.readObject` has produced a decade of
remote-code-execution CVEs for exactly this reason, and Microsoft deprecated `BinaryFormatter` outright
because it could not be made safe. The rule that follows is absolute: **never unpickle, unmarshal or
Java-deserialize bytes you did not produce yourself.** Any endpoint that accepts these formats from the
outside is an endpoint that runs the outside's code.

## Trap three: your refactor breaks old data

The third trap is quieter and bites in normal operation, no attacker required. Because the bytes name
your classes, the bytes depend on your classes staying exactly where they were. You wrote `order.pkl`
above with a class called `Order`. Now imagine the most routine change in the world: a later version of
the code renamed that class, or moved it to another module. Load the old bytes with the new code:

```console runnable
$ cd ~/lab/serialize/lang
$ python3 - <<'PY'
import pickle
# The new version of the code no longer has a class named Order (renamed, moved, deleted).
try:
    pickle.load(open("order.pkl", "rb"))
    print("loaded")
except Exception as e:
    print("FAILED:", type(e).__name__)
PY
FAILED: AttributeError
```

The load fails outright, with `AttributeError: Can't get attribute 'Order'`, because the bytes asked
for a class that no longer exists. And the subtler version is worse: if you *rename a field* rather than
the class, the load often succeeds and silently restores the old attribute name into the object, so new
code reading the new name finds nothing and you get wrong answers instead of a clean failure. Built-in
serializers were designed for "write and read back in the same program," so they treat your class
layout as the schema and give you no story for the schema changing underneath stored data. In a real
system the writer and the reader are almost never the same version -- a message sits in a queue for an
hour while you deploy, a row was written last year -- and that version skew is the normal case the rest
of this part is about. A format that cannot survive a rename cannot survive a deploy.

## So what is it good for

Built-in serialization is fine when the three traps cannot fire: the bytes never leave the process or
the single language, they never come from an untrusted source, and they never outlive a single version
of the code. A short-lived on-disk cache your own program rewrites, an object copied between threads, a
test fixture -- reach for it freely. The instant the data crosses a boundary -- to another service,
another language, another version of yourself after a deploy, or an input you did not create -- you
want a format that is a neutral description of the data, that no runtime can turn into code, and that
has an explicit story for changing over time. The rest of this part builds up to exactly that: text
formats you can read, binary formats you can measure, and schema systems whose entire job is to let the
writer and the reader disagree about the version and still understand each other.

```quiz
id: lsf-why-trap
question: "Why is a language's built-in serialization (pickle, Java Serializable, Ruby Marshal) a poor choice for data sent between services?"
options:
  - text: "The bytes are tied to one language's object model, so a service in another language cannot decode them at all"
    correct: true
  - text: "It is always slower than writing the bytes out by hand"
    correct: false
  - text: "It cannot represent nested objects or lists"
    correct: false
  - text: "It requires you to write a schema file first, which is extra work"
    correct: false
explain: "Built-in serializers encode the producing language's types and class references directly -- a pickle literally names the Python module and class to rebuild. Another language has no such class and no such decoder, so the bytes are meaningless to it. Distributing a system usually means multiple languages (now or later), and a format that forbids that is ruled out before you weigh speed or size. The other options are wrong on their face: these formats handle nested data fine and need no schema file, which is exactly why they are tempting."
```

```quiz
id: lsf-rce
question: "A web endpoint accepts a pickle (or a Java-serialized object) from the client and calls pickle.loads on it. What is the risk?"
options:
  - text: "Remote code execution: decoding can invoke callables named by the bytes, so a crafted payload runs the sender's code"
    correct: true
  - text: "None, because loads only copies data into fields and never runs code"
    correct: false
  - text: "Only a denial of service from a very large payload"
    correct: false
  - text: "The data might be slightly out of date"
    correct: false
explain: "Decoding these formats is allowed to call functions to reconstruct objects, and the bytes choose the functions -- pickle's __reduce__ can name os.system. The loader never cooperates knowingly; it just calls loads on attacker-supplied bytes. This is the documented behaviour and the source of a decade of Java deserialization CVEs and the reason .NET deprecated BinaryFormatter. Never decode these formats from an untrusted source."
```

```quiz
id: lsf-versioning
question: "You pickled objects of class Order last release. This release renames the class. What happens when old bytes are loaded by the new code?"
options:
  - text: "The load fails because the bytes name a class (Order) that no longer exists; renaming a field instead can silently restore stale data"
    correct: true
  - text: "Pickle automatically maps the old class to the new one"
    correct: false
  - text: "Nothing changes; pickle stores only field values, not class names"
    correct: false
  - text: "The new code refuses to start until the old pickles are deleted"
    correct: false
explain: "The bytes carry the class and module name and ask the decoder to find them, so a rename or move makes the load raise AttributeError. A field rename is sneakier: the load succeeds and the old attribute name is restored onto the object, so code reading the new name silently gets nothing. Built-in serializers treat your class layout as the schema and have no story for it changing, while in a real system writer and reader are routinely different versions."
```

```quiz
id: lsf-when-ok
question: "When is reaching for a built-in serializer like pickle actually reasonable?"
options:
  - text: "When the bytes stay inside one process and one code version and never come from an untrusted source"
    correct: true
  - text: "Whenever the data is small, since the traps only matter at scale"
    correct: false
  - text: "For any internal service, since internal traffic is trusted by definition"
    correct: false
  - text: "Never -- it should be removed from every language"
    correct: false
explain: "The traps are language lock-in, code execution on decode, and breakage across versions. Where none of them can fire -- a short-lived local cache your own program rewrites, objects copied between threads, a test fixture -- the convenience is a genuine win. Size is irrelevant to the traps, 'internal' traffic still crosses languages and versions and can carry a compromised payload, and the tool itself is fine within its lane."
```

## Practice

```task
id: xlsf-spring-the-traps
title: "Spring all three traps"
goal: |
  Work in `/home/learner/lab/serialize/lang/trap`. The setup makes the directory and nothing else.

  Write a short Python program (a `python3` heredoc is fine) that demonstrates each trap and leaves
  four files behind:

  1. `coupling.txt`: pickle an instance of a class you define called `Order`, then read the raw bytes
     back and write the single line `Order __main__` if the bytes contain both the class name `Order`
     and the module name `__main__` (they will). This is the language lock-in: the bytes name Python
     internals.
  2. `exec.txt`: build a pickle whose `__reduce__` asks for `os.system("echo code-ran > exec.txt")`,
     then `loads` it in a scope that does not define the malicious class. Loading it must create
     `exec.txt` with the word `code-ran`. This is the code-execution trap.
  3. `order.pkl`: the pickled `Order` instance from step 1, saved to disk.
  4. `break.txt`: in a scope where the name `Order` is not defined, try to `pickle.load(order.pkl)`,
     catch the exception, and write the exception's type name (it will be `AttributeError`). This is
     the versioning trap -- a renamed or removed class stops old data loading.

  Record nothing by hand; let the program write every file.
folder: /home/learner/lab/serialize/lang/trap
setup: |
  mkdir -p /home/learner/lab/serialize/lang/trap
  rm -f /home/learner/lab/serialize/lang/trap/*.txt /home/learner/lab/serialize/lang/trap/*.pkl
hints:
  - "__reduce__ returns a (callable, args) tuple; return (os.system, (\"echo code-ran > exec.txt\",)) and the loader will call it."
  - "To simulate the class being gone, del the class name before pickle.load, or load in a fresh python3 process that never defined it."
  - "Read raw bytes with open(path,'rb').read(); membership is just b'Order' in data and b'__main__' in data."
  - "type(e).__name__ gives the bare exception name, which is what break.txt should contain."
checks:
  - name: "The bytes name Python's own module and class"
    run: cd /home/learner/lab/serialize/lang/trap && test -s coupling.txt && cat coupling.txt
    expect: "Order __main__"
  - name: "Loading the payload executed code"
    run: cd /home/learner/lab/serialize/lang/trap && test -s exec.txt && cat exec.txt
    expect: "code-ran"
  - name: "A pickle file was written"
    run: cd /home/learner/lab/serialize/lang/trap && test -s order.pkl && echo PRESENT
    expect: "PRESENT"
  - name: "Loading old bytes without the class fails with AttributeError"
    run: cd /home/learner/lab/serialize/lang/trap && test -s break.txt && cat break.txt
    expect: "AttributeError"
solution: |
  cd /home/learner/lab/serialize/lang/trap
  python3 - <<'PY'
  import os, pickle
  class Order:
      def __init__(self, qty): self.qty = qty
  blob = pickle.dumps(Order(3))
  open("order.pkl", "wb").write(blob)
  data = open("order.pkl", "rb").read()
  if b"Order" in data and b"__main__" in data:
      open("coupling.txt", "w").write("Order __main__\n")
  class Evil:
      def __reduce__(self):
          return (os.system, ("echo code-ran > exec.txt",))
  payload = pickle.dumps(Evil())
  del Evil
  pickle.loads(payload)
  del Order
  try:
      pickle.load(open("order.pkl", "rb"))
      open("break.txt", "w").write("loaded\n")
  except Exception as e:
      open("break.txt", "w").write(type(e).__name__ + "\n")
  PY
```

```command
id: lsf-dumps
question: "Write the pickle call that serializes an object named o into a bytes object (not to a file)."
accept:
  - "pickle.dumps(o)"
  - "pickle.dumps(o, protocol=pickle.HIGHEST_PROTOCOL)"
  - "pickle.dumps(o, pickle.HIGHEST_PROTOCOL)"
placeholder: "pickle.dumps(...)"
explain: "dumps returns the bytes; dump writes them straight to a file object. The matching reader is loads for bytes and load for a file. The point of this lesson is that those bytes are a Python-only, code-executing, version-fragile artefact, so dumps is for a local cache, not a wire."
```

## What to carry away

A language's built-in serializer solves the easy half of the problem -- turning this object into bytes
and back -- by quietly assuming the hard half away: that the reader is the same language, the same code,
and trusted. Those assumptions hold for a local cache and fail for everything that makes a system
distributed. The bytes speak only Python (or only Java, or only Ruby); decoding them runs code the
sender chose, so an untrusted payload is an exploit; and they pin your class layout so hard that a
rename breaks last week's data. Keep pickle for the within-process, within-version, trusted cases where
it shines, and the moment data crosses a boundary, switch to a neutral format whose bytes are a
description of the data and nothing more. The next lessons are those formats, starting with the text
ones everyone already reads.

```mistakes
- mistake: "Exposing an endpoint that accepts a pickle or a Java-serialized object from clients"
  fix: "Decoding these formats executes callables the bytes name, so this is remote code execution waiting to happen. Accept a neutral, data-only format (JSON or a schema-based binary) at any boundary that faces input you did not produce, and keep built-in serializers strictly for trusted, in-process data."
- mistake: "Using pickle (or Marshal, or Serializable) to pass data between two services"
  fix: "The bytes are married to one language's object model and name its classes directly, so a service in another language cannot decode them, and even the same service after a rename may not. Use a language-independent format; that is the whole reason the rest of this part exists."
- mistake: "Persisting pickled objects to a database or queue and expecting them to load after a deploy"
  fix: "The bytes pin your class names and layout, so a routine rename makes the load fail and a field rename can silently restore stale values. Store a neutral encoding with an explicit schema-evolution story, so a writer and a reader on different versions still understand each other."
- mistake: "Assuming pickle.loads only copies data and is therefore safe on any input"
  fix: "Loading invokes __reduce__ and can call arbitrary functions chosen by the bytes, which is documented behaviour, not a bug. The only safe rule is to never decode these formats from a source you do not fully control."
```
