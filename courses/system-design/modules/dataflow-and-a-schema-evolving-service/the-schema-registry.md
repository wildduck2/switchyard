---
id: the-schema-registry
title: "The schema registry"
summary: "The versioned service trusted every developer to follow the compatibility rules by hand, which is a bug waiting for a busy afternoon. A schema registry turns the rules into a gate: schemas for a subject are registered in order, and a proposed new version is checked against the last one before it is accepted, so an incompatible change is rejected before it can ship rather than discovered after a consumer trips over it. In this lesson you build a small registry in Rust that enforces the BACKWARD rule -- adding an optional field or removing a field is fine, adding a required field or changing a field's type is not -- and watch it accept a safe evolution and reject a dangerous one. This is the shift-left move: fail the change at registration, not in production."
minutes: 34
objectives:
  - "Explain what a schema registry is and why checking compatibility at registration beats catching a break in production"
  - "State the BACKWARD rule: add optional fields or remove fields freely, never add a required field or change a type"
  - "Implement a compatibility check over two schemas that returns a reason when it rejects"
  - "Register a version history per subject and refuse a version that breaks the rule, leaving the history unchanged"
  - "Contrast BACKWARD, FORWARD and FULL and say which the producer or the consumer side wants"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Encoding and Evolution (Chapter 5)"
    url: https://dataintensive.net/
  - title: "Confluent -- Schema Evolution and Compatibility"
    url: https://docs.confluent.io/platform/current/schema-registry/fundamentals/schema-evolution.html
    kind: reference
resources:
  - title: "Confluent Schema Registry -- overview"
    url: https://docs.confluent.io/platform/current/schema-registry/index.html
    kind: reference
sandbox: { profile: linux, addons: [docker, docker-tools, netsim, rust], nodes: 1 }
---

The last two lessons left a gap on purpose. The dataflow lesson named the rule that keeps old and new
code compatible; the versioned service followed that rule in its handlers. But nothing *checked* that
the rule was followed. A developer who writes a `put_v1` that rebuilds the record from scratch, or who
makes a new field required, has broken compatibility, and the only thing standing between that mistake
and production was a careful code review. On a busy afternoon the review misses it, the change ships, and
a consumer somewhere starts failing on data it cannot read. The break is real the instant the new code
runs; you just find out later, from the wrong end.

A **schema registry** closes that gap by making compatibility a gate instead of a guideline. It is a
small service that stores the history of schemas for each **subject** -- a topic, a table, a message
type -- in the order they were registered. When someone proposes a new schema, the registry checks it
against the currently registered schema under a declared **compatibility rule**, and if the change would
break that rule it *rejects the registration*. The incompatible schema never becomes a version, so the
code that would have produced incompatible data never ships. This is the whole idea in one word:
shift-left. Move the failure from runtime, where it is a page at 3am and a consumer in a crash loop, to
registration time, where it is a red build and a one-line error a developer reads before lunch.

```mermaid
sequenceDiagram
  participant Dev as Developer / CI
  participant Reg as Schema registry
  participant Hist as Version history
  Dev->>Reg: register(subject, proposed schema)
  Reg->>Hist: fetch latest registered schema
  Reg->>Reg: check(latest, proposed, rule)
  alt compatible
    Reg->>Hist: append as next version
    Reg-->>Dev: OK, version N+1
  else incompatible
    Reg-->>Dev: REJECTED + reason
    Note over Hist: history unchanged;<br/>the bad schema never ships
  end
```

## The BACKWARD rule

A compatibility rule is a precise answer to the question "which changes are safe?", and the safe set
depends on which direction you must protect. The most common rule, and the default in Confluent's
registry, is **BACKWARD**: a consumer using the *new* schema must be able to read data written with the
*old* schema. New reader, old data -- the backward-compatibility direction from the dataflow lesson. Work
out what that demands field by field and the rule falls out:

- **Adding an optional field** (one with a default) is fine. Old data has no value for it, and the new
  reader fills the default -- no problem.
- **Removing a field** is fine. Old data still has it, but the new reader simply ignores a field it no
  longer cares about.
- **Adding a required field** (no default) is *not* fine. Old data has no value for it and there is no
  default to fall back on, so the new reader cannot construct a complete record. This is the classic
  break.
- **Changing a field's type** is *not* fine. Old data holds the old type; a new reader expecting the new
  type misreads or rejects it.

```mermaid
flowchart TB
  C["Proposed change vs. the last schema"] --> A{"Added field?"}
  A -->|"optional (has default)"| OK1["allowed"]
  A -->|"required (no default)"| NO1["rejected: old data has no value"]
  C --> R{"Removed field?"}
  R -->|yes| OK2["allowed: new reader ignores it"]
  C --> T{"Field type changed?"}
  T -->|yes| NO2["rejected: old data holds the old type"]
```

Notice the asymmetry that trips people up: under BACKWARD you may *remove* a field but not *add a
required* one. That is the opposite of what intuition suggests, and it is correct, because BACKWARD only
protects the new reader against old data -- it says nothing about an old reader meeting new data. The
mirror rule, FORWARD, protects that other direction and flips which changes are safe; we build BACKWARD
here and come back to the others at the end.

## Build the registry

Model a schema as a set of named fields, each with a type and a flag for whether it is required (a
required field has no default; an optional field does). A builder makes schemas readable to write:

```rust
use std::collections::BTreeMap;

#[derive(Clone, Debug, PartialEq)]
pub struct Field {
    pub ty: String,
    pub required: bool, // required = no default; optional = has a default
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Schema {
    pub fields: BTreeMap<String, Field>,
}

impl Schema {
    pub fn new() -> Schema {
        Schema { fields: BTreeMap::new() }
    }

    /// Add a field and return self, so schemas read as a chain of .field(...).
    pub fn field(mut self, name: &str, ty: &str, required: bool) -> Schema {
        self.fields.insert(name.to_string(), Field { ty: ty.to_string(), required });
        self
    }
}
```

The compatibility check is the heart of the lesson, and it is a direct transcription of the two
rejection rules above. It takes the old and new schemas and returns `Ok(())` if the change is backward
compatible, or `Err(reason)` naming exactly why it is not -- because a registry that rejects without a
reason is a registry nobody can use:

```rust
/// Can a reader using `new` read data written with `old`? (BACKWARD)
pub fn backward_compatible(old: &Schema, new: &Schema) -> Result<(), String> {
    for (name, nf) in &new.fields {
        // A required field added in `new` has no value in old data.
        if !old.fields.contains_key(name) && nf.required {
            return Err(format!(
                "added required field '{name}' with no default: old data has no value for it"
            ));
        }
        // A field in both must not change type.
        if let Some(of) = old.fields.get(name) {
            if of.ty != nf.ty {
                return Err(format!(
                    "field '{name}' changed type from {} to {}", of.ty, nf.ty
                ));
            }
        }
    }
    // Removing a field is backward compatible, so a field in `old` but not in
    // `new` needs no check at all.
    Ok(())
}
```

The registry itself stores a version history per subject and refuses to append a version that fails the
check. The first schema for a subject is always accepted -- there is nothing to be compatible with yet --
and every later one is checked against the latest before it is stored:

```rust
#[derive(Default)]
pub struct Registry {
    subjects: BTreeMap<String, Vec<Schema>>,
}

impl Registry {
    pub fn new() -> Registry {
        Registry { subjects: BTreeMap::new() }
    }

    /// Register `schema` under `subject`. The first version is always accepted;
    /// a later one must be BACKWARD compatible with the latest registered
    /// version. On success returns the new version number; on failure the
    /// history is left untouched.
    pub fn register(&mut self, subject: &str, schema: Schema) -> Result<u32, String> {
        if let Some(history) = self.subjects.get(subject) {
            if let Some(latest) = history.last() {
                backward_compatible(latest, &schema)?;
            }
        }
        let history = self.subjects.entry(subject.to_string()).or_default();
        history.push(schema);
        Ok(history.len() as u32)
    }

    /// The latest version number registered for a subject, or None.
    pub fn latest_version(&self, subject: &str) -> Option<u32> {
        self.subjects.get(subject).map(|h| h.len() as u32)
    }
}
```

The one subtlety is the order of operations in `register`: it runs the compatibility check *before* it
touches the history, so a rejected schema leaves the version history exactly as it was. The `?` returns
the `Err` straight to the caller, and the `push` never runs. A registry that half-registered a bad schema
would be worse than none.

## Watch it accept and reject

Scaffold the crate with a `main` that registers a safe evolution and then two dangerous ones, and run it.

```console runnable
$ mkdir -p ~/lab/dataflow/schemareg/src && cd ~/lab/dataflow/schemareg
$ cat > Cargo.toml <<'EOF'
[package]
name = "schemareg"
version = "0.1.0"
edition = "2021"

[dependencies]
EOF
$ cat > src/lib.rs <<'EOF'
use std::collections::BTreeMap;

#[derive(Clone, Debug, PartialEq)]
pub struct Field {
    pub ty: String,
    pub required: bool,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Schema {
    pub fields: BTreeMap<String, Field>,
}

impl Schema {
    pub fn new() -> Schema { Schema { fields: BTreeMap::new() } }
    pub fn field(mut self, name: &str, ty: &str, required: bool) -> Schema {
        self.fields.insert(name.to_string(), Field { ty: ty.to_string(), required });
        self
    }
}

pub fn backward_compatible(old: &Schema, new: &Schema) -> Result<(), String> {
    for (name, nf) in &new.fields {
        if !old.fields.contains_key(name) && nf.required {
            return Err(format!("added required field '{name}' with no default: old data has no value for it"));
        }
        if let Some(of) = old.fields.get(name) {
            if of.ty != nf.ty {
                return Err(format!("field '{name}' changed type from {} to {}", of.ty, nf.ty));
            }
        }
    }
    Ok(())
}

#[derive(Default)]
pub struct Registry {
    subjects: BTreeMap<String, Vec<Schema>>,
}

impl Registry {
    pub fn new() -> Registry { Registry { subjects: BTreeMap::new() } }

    pub fn register(&mut self, subject: &str, schema: Schema) -> Result<u32, String> {
        if let Some(history) = self.subjects.get(subject) {
            if let Some(latest) = history.last() {
                backward_compatible(latest, &schema)?;
            }
        }
        let history = self.subjects.entry(subject.to_string()).or_default();
        history.push(schema);
        Ok(history.len() as u32)
    }

    pub fn latest_version(&self, subject: &str) -> Option<u32> {
        self.subjects.get(subject).map(|h| h.len() as u32)
    }
}
EOF
$ cat > src/main.rs <<'EOF'
use schemareg::{Registry, Schema};

fn main() {
    let mut reg = Registry::new();

    // v1: id and name, both required.
    let v1 = Schema::new().field("id", "int", true).field("name", "string", true);
    println!("v1:                       {:?}", reg.register("profile", v1));

    // v2: add email as OPTIONAL (has a default) -> backward compatible.
    let v2 = Schema::new()
        .field("id", "int", true)
        .field("name", "string", true)
        .field("email", "string", false);
    println!("v2 add optional email:    {:?}", reg.register("profile", v2));

    // A required new field -> rejected.
    let bad_required = Schema::new()
        .field("id", "int", true)
        .field("name", "string", true)
        .field("email", "string", false)
        .field("phone", "string", true);
    println!("add required phone:       {:?}", reg.register("profile", bad_required));

    // A type change -> rejected.
    let bad_type = Schema::new()
        .field("id", "int", true)
        .field("name", "int", true)
        .field("email", "string", false);
    println!("retype name to int:       {:?}", reg.register("profile", bad_type));

    println!("latest accepted version:  {:?}", reg.latest_version("profile"));
}
EOF
$ cargo run -q
v1:                       Ok(1)
v2 add optional email:    Ok(2)
add required phone:       Err("added required field 'phone' with no default: old data has no value for it")
retype name to int:       Err("field 'name' changed type from string to int")
latest accepted version:  Some(2)
```

Read the output top to bottom. v1 is accepted as version 1 with nothing to check. v2 adds `email` as an
optional field and is accepted as version 2. The required `phone` is rejected with a reason, and so is
the attempt to retype `name` -- and the final line shows the latest version is still 2, because neither
rejected schema was stored. The registry let the safe evolution through and stopped the two dangerous
ones at the door, which is exactly the job.

## BACKWARD, FORWARD and FULL

BACKWARD is one rule in a family, and which one you want depends on the order you upgrade and which side
reads which data. The three you meet most:

- **BACKWARD** -- new reader can read old data. Protects consumers, so you upgrade **consumers first**,
  then producers. Safe changes: add optional fields, remove fields.
- **FORWARD** -- old reader can read new data. Protects against new data reaching a not-yet-upgraded
  reader, so you upgrade **producers first**. Safe changes are the mirror image: add fields (old reader
  ignores them), remove optional fields.
- **FULL** -- both at once. Only changes that are both backward and forward compatible pass, which in
  practice means adding and removing optional fields and nothing else. It is the strictest and the
  safest, and the right default for a message topic many independent teams read and write.

```mermaid
flowchart LR
  B["BACKWARD<br/>new reads old"] -->|upgrade consumers first| BU["add optional / remove"]
  F["FORWARD<br/>old reads new"] -->|upgrade producers first| FU["add / remove optional"]
  FL["FULL = BACKWARD and FORWARD"] --> FLU["add/remove optional only"]
```

The registry you built enforces BACKWARD; adding FORWARD is the same shape with the old and new schemas'
roles swapped, and FULL is simply requiring both checks to pass. The deeper point is that a registry does
not invent compatibility -- it mechanically enforces a rule you chose, and choosing the rule is an
engineering decision about deploy order that you make once per subject and then never have to remember
again, because the gate remembers it for you.

```quiz
id: sr-why-registry
question: "What does a schema registry give you that a careful code review of each schema change does not?"
options:
  - text: "It mechanically rejects an incompatible change at registration time, so the break is a failed registration before the code ships rather than a consumer failing in production later"
    correct: true
  - text: "It makes schema changes unnecessary by versioning the data automatically"
    correct: false
  - text: "It converts old data into the new schema so consumers never see old formats"
    correct: false
  - text: "It encrypts the schema so only authorised services can read it"
    correct: false
explain: "A review is a human remembering a rule on a busy afternoon; a registry is the rule enforced every time, automatically, with a reason when it says no. The value is shifting the failure left: an incompatible change becomes a red registration a developer sees immediately, instead of correct-looking code that ships and breaks a consumer at runtime, far from the change that caused it. The registry does not migrate or hide old data -- consumers still read multiple versions -- it just refuses to let an incompatible version exist."
```

```quiz
id: sr-backward-rule
question: "Under the BACKWARD rule, which change is rejected?"
options:
  - text: "Adding a new required field with no default, because old data has no value for it and the new reader cannot fill one"
    correct: true
  - text: "Removing a field, because old consumers still expect it"
    correct: false
  - text: "Adding a new optional field with a default"
    correct: false
  - text: "Renaming the subject"
    correct: false
explain: "BACKWARD means a reader on the new schema must read data written with the old schema. A new required field has no value in old data and no default to fall back on, so the new reader cannot build a complete record -- that is the break. Adding an optional field is fine (the default covers old data) and removing a field is fine (the new reader ignores it). The asymmetry -- remove freely, but never add a required field -- is the part people get backwards, and it follows directly from protecting the new reader against old data."
```

```quiz
id: sr-register-order
question: "Why does register() run the compatibility check before it appends to the history, rather than after?"
options:
  - text: "So a rejected schema leaves the version history exactly as it was; checking after would store the bad schema before discovering it is incompatible"
    correct: true
  - text: "Because appending first would be slower"
    correct: false
  - text: "Because the check needs the schema to already be in the history to compare against itself"
    correct: false
  - text: "It makes no difference; the order is arbitrary"
    correct: false
explain: "The check compares the proposed schema against the current latest, then the ? operator returns the Err straight to the caller if it fails, so the push never runs and the history is untouched. If the code appended first and checked after, a rejected schema would already be the latest version, corrupting the history and poisoning the next compatibility check. A registry that half-registers a bad schema is worse than no registry, so the order is a correctness requirement, not a style choice."
```

```quiz
id: sr-full
question: "A Kafka topic is read and written by many independent teams who deploy in no fixed order. Which compatibility rule fits best, and why?"
options:
  - text: "FULL, because it requires every change to be both backward and forward compatible, so neither producers nor consumers need to upgrade in a particular order"
    correct: true
  - text: "BACKWARD, because it is the registry default"
    correct: false
  - text: "FORWARD, because producers are more important than consumers"
    correct: false
  - text: "No rule, because independent teams cannot coordinate on compatibility"
    correct: false
explain: "BACKWARD assumes you upgrade consumers first and FORWARD assumes producers first; both require a known deploy order you do not have when many teams move independently. FULL demands both directions at once -- in practice, adding and removing only optional fields -- so any producer and any consumer on any two adjacent versions can interoperate regardless of who deployed when. It is the strictest rule and the right default precisely when coordination is impossible, which is the normal state of a widely shared topic."
```

## Practice

```task
id: xsr-enforce-backward
title: "Make the registry reject a break"
goal: |
  The crate at `/home/learner/lab/dataflow/schemareg-task` is the schema registry. The `Schema` and
  `Field` types, the builder, and the `Registry` with its `register` and `latest_version` methods are
  all complete. One function is stubbed with `todo!()`: `backward_compatible`.

  Implement it so it returns `Ok(())` when `new` is BACKWARD compatible with `old`, and
  `Err(reason)` naming the problem when it is not. The two rejections:

  1. A field present in `new` but not in `old` that is `required` -> reject: old data has no value for
     it. The error message must contain the phrase `added required field`.
  2. A field present in both whose `ty` differs -> reject: old data holds the old type. The error
     message must contain the phrase `changed type`.

  Everything else is allowed -- an added optional field, and a field removed in `new` (present in `old`
  but not in `new`) both pass. When you are done, `cargo test` must pass, including the tests that
  register a safe evolution and reject the two dangerous ones.
folder: /home/learner/lab/dataflow/schemareg-task
setup: |
  if [ ! -e /home/learner/lab/dataflow/schemareg-task/Cargo.toml ]; then
    mkdir -p /home/learner/lab/dataflow/schemareg-task/src
    cd /home/learner/lab/dataflow/schemareg-task
    printf '[package]\nname = "schemareg"\nversion = "0.1.0"\nedition = "2021"\n\n[dependencies]\n' > Cargo.toml
    cat > src/lib.rs <<'RS'
  use std::collections::BTreeMap;

  #[derive(Clone, Debug, PartialEq)]
  pub struct Field {
      pub ty: String,
      pub required: bool,
  }

  #[derive(Clone, Debug, Default, PartialEq)]
  pub struct Schema {
      pub fields: BTreeMap<String, Field>,
  }

  impl Schema {
      pub fn new() -> Schema { Schema { fields: BTreeMap::new() } }
      pub fn field(mut self, name: &str, ty: &str, required: bool) -> Schema {
          self.fields.insert(name.to_string(), Field { ty: ty.to_string(), required });
          self
      }
  }

  pub fn backward_compatible(old: &Schema, new: &Schema) -> Result<(), String> {
      todo!("reject an added required field and a changed field type; allow everything else")
  }

  #[derive(Default)]
  pub struct Registry {
      subjects: BTreeMap<String, Vec<Schema>>,
  }

  impl Registry {
      pub fn new() -> Registry { Registry { subjects: BTreeMap::new() } }

      pub fn register(&mut self, subject: &str, schema: Schema) -> Result<u32, String> {
          if let Some(history) = self.subjects.get(subject) {
              if let Some(latest) = history.last() {
                  backward_compatible(latest, &schema)?;
              }
          }
          let history = self.subjects.entry(subject.to_string()).or_default();
          history.push(schema);
          Ok(history.len() as u32)
      }

      pub fn latest_version(&self, subject: &str) -> Option<u32> {
          self.subjects.get(subject).map(|h| h.len() as u32)
      }
  }
  RS
  fi
hints:
  - "Loop over new.fields with for (name, nf) in &new.fields. The two checks are inside that loop."
  - "Added required field: if !old.fields.contains_key(name) && nf.required { return Err(format!(\"added required field '{name}' ...\")); }"
  - "Type change: if let Some(of) = old.fields.get(name) { if of.ty != nf.ty { return Err(format!(\"field '{name}' changed type ...\")); } }"
  - "A removed field (in old, not in new) needs no check, so you never iterate old.fields; end with Ok(())."
checks:
  - name: "a safe evolution is accepted and the two breaks are rejected"
    run: |
      sy-test /home/learner/lab/dataflow/schemareg-task <<'RS'
      use schemareg::{Registry, Schema};

      #[test]
      fn first_and_optional_add_accepted() {
          let mut reg = Registry::new();
          let v1 = Schema::new().field("id", "int", true).field("name", "string", true);
          assert_eq!(reg.register("p", v1), Ok(1));
          let v2 = Schema::new().field("id", "int", true).field("name", "string", true).field("email", "string", false);
          assert_eq!(reg.register("p", v2), Ok(2));
      }

      #[test]
      fn added_required_field_rejected() {
          let mut reg = Registry::new();
          let v1 = Schema::new().field("id", "int", true);
          reg.register("p", v1).unwrap();
          let v2 = Schema::new().field("id", "int", true).field("phone", "string", true);
          assert!(reg.register("p", v2).is_err(), "adding a required field must be rejected");
          assert_eq!(reg.latest_version("p"), Some(1), "a rejected schema must not be stored");
      }

      #[test]
      fn type_change_rejected() {
          let mut reg = Registry::new();
          let v1 = Schema::new().field("id", "int", true).field("name", "string", true);
          reg.register("p", v1).unwrap();
          let v2 = Schema::new().field("id", "int", true).field("name", "int", true);
          assert!(reg.register("p", v2).is_err(), "changing a field's type must be rejected");
      }

      #[test]
      fn field_removal_is_backward_compatible() {
          let mut reg = Registry::new();
          let v1 = Schema::new().field("id", "int", true).field("name", "string", true);
          reg.register("p", v1).unwrap();
          let v2 = Schema::new().field("id", "int", true);
          assert_eq!(reg.register("p", v2), Ok(2), "removing a field is backward compatible");
      }
      RS
    expect: ok
    timeout: 180
  - name: "the stub is implemented with the type-change rule"
    run: |
      cd /home/learner/lab/dataflow/schemareg-task
      if grep -q 'todo!' src/lib.rs; then echo STILL_STUBBED
      elif grep -q 'changed type' src/lib.rs; then echo WIRED
      else echo NO_RULE; fi
    expect: WIRED
solution: |
  cd /home/learner/lab/dataflow/schemareg-task
  cat > src/lib.rs <<'RS'
  use std::collections::BTreeMap;

  #[derive(Clone, Debug, PartialEq)]
  pub struct Field {
      pub ty: String,
      pub required: bool,
  }

  #[derive(Clone, Debug, Default, PartialEq)]
  pub struct Schema {
      pub fields: BTreeMap<String, Field>,
  }

  impl Schema {
      pub fn new() -> Schema { Schema { fields: BTreeMap::new() } }
      pub fn field(mut self, name: &str, ty: &str, required: bool) -> Schema {
          self.fields.insert(name.to_string(), Field { ty: ty.to_string(), required });
          self
      }
  }

  pub fn backward_compatible(old: &Schema, new: &Schema) -> Result<(), String> {
      for (name, nf) in &new.fields {
          if !old.fields.contains_key(name) && nf.required {
              return Err(format!("added required field '{name}' with no default: old data has no value for it"));
          }
          if let Some(of) = old.fields.get(name) {
              if of.ty != nf.ty {
                  return Err(format!("field '{name}' changed type from {} to {}", of.ty, nf.ty));
              }
          }
      }
      Ok(())
  }

  #[derive(Default)]
  pub struct Registry {
      subjects: BTreeMap<String, Vec<Schema>>,
  }

  impl Registry {
      pub fn new() -> Registry { Registry { subjects: BTreeMap::new() } }

      pub fn register(&mut self, subject: &str, schema: Schema) -> Result<u32, String> {
          if let Some(history) = self.subjects.get(subject) {
              if let Some(latest) = history.last() {
                  backward_compatible(latest, &schema)?;
              }
          }
          let history = self.subjects.entry(subject.to_string()).or_default();
          history.push(schema);
          Ok(history.len() as u32)
      }

      pub fn latest_version(&self, subject: &str) -> Option<u32> {
          self.subjects.get(subject).map(|h| h.len() as u32)
      }
  }
  RS
  cargo test -q
```

## What to carry away

A schema registry is the mechanical conscience the versioned service was missing. It stores the schema
history per subject and refuses to register a version that breaks the compatibility rule you chose, so an
incompatible change fails at registration -- a red build, a one-line reason -- instead of in production as
a consumer that cannot read its data. The BACKWARD rule you built is one of a family: BACKWARD protects a
new reader against old data and lets you upgrade consumers first; FORWARD protects an old reader against
new data and lets you upgrade producers first; FULL demands both and is the right default when many teams
share a subject with no agreed deploy order. The rule is a one-time engineering decision about deploy
order; the registry is what makes it stick, every change, without anyone having to remember it. That
closes the encoding-and-evolution part: you can now choose an encoding, read its bytes, evolve its schema
across versions, run a service that serves two of them at once, and stop an incompatible change before it
ever ships.

```mistakes
- mistake: "Relying on code review to catch incompatible schema changes"
  fix: "Review is a human remembering a rule under deadline; it misses the change that ships on a busy afternoon. Put the schema in a registry that checks every proposed version against the last and rejects a break at registration, so the failure is a red build with a reason, not a consumer crashing in production."
- mistake: "Assuming BACKWARD compatibility lets you add any new field"
  fix: "It lets you add an optional field with a default, not a required one. A required field has no value in old data and no default to fill, so a new reader cannot build a complete record from old data. Make new fields optional, or choose a rule that matches your deploy order."
- mistake: "Appending the new schema to the history and then checking compatibility"
  fix: "A rejected schema would already be the stored latest version, corrupting the history and the next check. Run the compatibility check first and only append on success, so a rejection leaves the history exactly as it was."
- mistake: "Picking a compatibility rule without thinking about deploy order"
  fix: "BACKWARD assumes consumers upgrade first, FORWARD assumes producers first, and FULL assumes no fixed order. Choose the rule that matches how the subject is actually deployed -- FULL for a topic many independent teams share -- because the rule encodes an assumption about upgrade order that the registry then enforces for you forever."
```
