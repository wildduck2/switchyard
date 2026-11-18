---
id: a-versioned-service-in-rust
title: "A versioned service in Rust"
summary: "The previous lesson named the discipline that makes forward compatibility cheap: an old reader must preserve the fields it does not understand. This lesson makes it executable. You build a small Rust profile service that speaks two schema versions at once -- a v1 client that knows only id and name, and a v2 client that also knows email -- and keep both working through a rolling upgrade. The trick is a record type that is an open map rather than a fixed struct: unknown fields ride along untouched, so a v1 write never erases the email a v2 client set, and a v1 read simply never sees it. You run the exact scenario from the dataflow lesson and prove both clients survive it."
minutes: 36
objectives:
  - "Represent a record as an open map so unknown fields survive a decode-encode round trip"
  - "Serve a v1 client (id, name) and a v2 client (id, name, email) from one store at the same time"
  - "Make a v1 write preserve a field only the v2 client knows, instead of erasing it"
  - "Make a v1 read project onto the fields it understands, so a new field never breaks an old client"
  - "Prove with a test that the rolling-upgrade scenario keeps both clients working"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Encoding and Evolution (Chapter 5)"
    url: https://dataintensive.net/
resources:
  - title: "Google -- API design: compatibility and versioning"
    url: https://cloud.google.com/apis/design/compatibility
    kind: guide
  - title: "Rust std -- BTreeMap"
    url: https://doc.rust-lang.org/std/collections/struct.BTreeMap.html
    kind: reference
sandbox: { profile: linux, addons: [docker, docker-tools, netsim, rust], nodes: 1 }
---

The dataflow lesson ended on a rule: during a rolling upgrade, old code and new code read and write the
same records, and the only way old code can be safe is to **preserve the fields it does not
understand**. That lesson showed the rule failing and holding in a three-line Python script. This
lesson builds a real version of it -- a service that serves two schema versions of a profile record at
once and keeps both clients working across the exact moment the previous lesson traced: a v2 client
sets a field, a v1 client that predates it edits the record, and we check that nothing was lost.

The whole design turns on one decision about how a record is represented. The instinct is to write a
struct with a field per column -- `id`, `name`, `email` -- and that instinct is exactly what breaks
forward compatibility, because a struct can only hold the fields its version knows about. The moment a
v1 program decodes a record into a two-field struct, the third field is gone; re-encoding the struct
cannot bring back what the struct never held. So we do not use a fixed struct for the record on the
wire. We use an **open map**: a record is a set of key-value fields, and decoding keeps *all* of them,
known or not. A version's knowledge lives in which fields it reads and writes, not in the shape of the
record type.

```mermaid
flowchart TB
  W["Wire bytes:<br/>id=7;name=Ada;email=ada@x"] -->|decode| R["Record = open map<br/>{id, name, email}"]
  R -->|"v1 code: read id, name"| V1["v1 sees id, name<br/>(email stays in the map)"]
  R -->|"v1 code: set name, encode"| WB["Wire bytes back:<br/>id=7;name=Ada L.;email=ada@x"]
  WB -.->|email preserved| W
```

## The record: an open map

The wire format here is deliberately boring -- semicolon-separated `key=value` pairs, so you can read
it with your eyes and so the lesson is about the evolution rules and not about a parser. (A real service
uses JSON or a schema-based binary format; the rules are identical.) The record type wraps a sorted map
so the encoding is deterministic, and its whole job is to keep every field it was given:

```rust
use std::collections::BTreeMap;

/// A record is an open map of fields. Unknown fields are kept like any other,
/// which is what makes a round trip through old code lossless.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Record {
    fields: BTreeMap<String, String>,
}

impl Record {
    pub fn new() -> Record {
        Record { fields: BTreeMap::new() }
    }

    /// Parse the wire format `k=v;k=v` into a record, keeping every field --
    /// including ones this version has never heard of.
    pub fn decode(wire: &str) -> Record {
        let mut fields = BTreeMap::new();
        for pair in wire.split(';') {
            if pair.is_empty() {
                continue;
            }
            if let Some((k, v)) = pair.split_once('=') {
                fields.insert(k.to_string(), v.to_string());
            }
        }
        Record { fields }
    }

    /// Serialize back to `k=v;k=v`, in sorted-key order so it is deterministic.
    pub fn encode(&self) -> String {
        self.fields
            .iter()
            .map(|(k, v)| format!("{k}={v}"))
            .collect::<Vec<_>>()
            .join(";")
    }

    pub fn get(&self, key: &str) -> Option<&str> {
        self.fields.get(key).map(|s| s.as_str())
    }

    pub fn set(&mut self, key: &str, value: &str) {
        self.fields.insert(key.to_string(), value.to_string());
    }

    /// A projection onto a set of known fields: the view an older client sees,
    /// with any field it does not understand left out of the reply.
    pub fn project(&self, keys: &[&str]) -> Record {
        let mut fields = BTreeMap::new();
        for &k in keys {
            if let Some(v) = self.fields.get(k) {
                fields.insert(k.to_string(), v.to_string());
            }
        }
        Record { fields }
    }
}
```

`decode` keeps every pair, so a v1 program that decodes `id=7;name=Ada;email=ada@x` gets a record that
still holds `email` even though v1 has no concept of it. `project` is the other half: it builds the view
a given version is allowed to see, dropping fields outside the list. Preserve on the way through, project
on the way out -- those two methods are the entire forward-compatibility story.

## The service: two versions, one store

The service holds records by id and exposes a pair of handlers per version. The v2 handlers read and
write `email`; the v1 handlers do not mention it at all. The one subtle handler is `put_v1`: a v1 client
sends only `id` and `name`, but if a record already exists we must keep whatever else is in it.

```rust
/// A profile store that serves a v1 client (id, name) and a v2 client
/// (id, name, email) from the same records at the same time.
#[derive(Default)]
pub struct ProfileService {
    store: BTreeMap<u64, Record>,
}

impl ProfileService {
    pub fn new() -> ProfileService {
        ProfileService { store: BTreeMap::new() }
    }

    /// A v1 client writes id and name. Crucially it must NOT erase a field it
    /// does not know about (email), so it edits the existing record in place.
    pub fn put_v1(&mut self, id: u64, name: &str) {
        let mut rec = self.store.get(&id).cloned().unwrap_or_default();
        rec.set("id", &id.to_string());
        rec.set("name", name);
        self.store.insert(id, rec);
    }

    /// A v2 client writes id, name and email.
    pub fn put_v2(&mut self, id: u64, name: &str, email: &str) {
        let mut rec = self.store.get(&id).cloned().unwrap_or_default();
        rec.set("id", &id.to_string());
        rec.set("name", name);
        rec.set("email", email);
        self.store.insert(id, rec);
    }

    /// The reply a v1 client gets: only the fields it understands.
    pub fn get_v1(&self, id: u64) -> Option<String> {
        self.store.get(&id).map(|r| r.project(&["id", "name"]).encode())
    }

    /// The reply a v2 client gets: the full record, email included.
    pub fn get_v2(&self, id: u64) -> Option<String> {
        self.store.get(&id).map(|r| r.project(&["id", "name", "email"]).encode())
    }
}
```

`put_v1` reads the existing record, changes only the two fields it owns, and writes the whole thing
back. That is the read-modify-write from the last lesson, done the safe way: the `email` a v2 client set
is already in the cloned record and goes back untouched. `get_v1` runs the request through `project` so a
v1 client never receives a field it cannot interpret, which keeps an old client working even as the
stored records grow new fields. Together they let a server one version ahead of a client, or one version
behind, keep talking.

## Run the rolling upgrade

Scaffold the crate with a tiny `main` that replays the dataflow scenario, then build and run it. The
program creates a profile through the v2 client, renames it through the v1 client, and reads it back
through both.

```console runnable
$ mkdir -p ~/lab/dataflow/verservice/src && cd ~/lab/dataflow/verservice
$ cat > Cargo.toml <<'EOF'
[package]
name = "verservice"
version = "0.1.0"
edition = "2021"

[dependencies]
EOF
$ cat > src/lib.rs <<'EOF'
use std::collections::BTreeMap;

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Record {
    fields: BTreeMap<String, String>,
}

impl Record {
    pub fn new() -> Record { Record { fields: BTreeMap::new() } }

    pub fn decode(wire: &str) -> Record {
        let mut fields = BTreeMap::new();
        for pair in wire.split(';') {
            if pair.is_empty() { continue; }
            if let Some((k, v)) = pair.split_once('=') {
                fields.insert(k.to_string(), v.to_string());
            }
        }
        Record { fields }
    }

    pub fn encode(&self) -> String {
        self.fields.iter().map(|(k, v)| format!("{k}={v}")).collect::<Vec<_>>().join(";")
    }

    pub fn get(&self, key: &str) -> Option<&str> { self.fields.get(key).map(|s| s.as_str()) }
    pub fn set(&mut self, key: &str, value: &str) { self.fields.insert(key.to_string(), value.to_string()); }

    pub fn project(&self, keys: &[&str]) -> Record {
        let mut fields = BTreeMap::new();
        for &k in keys {
            if let Some(v) = self.fields.get(k) { fields.insert(k.to_string(), v.to_string()); }
        }
        Record { fields }
    }
}

#[derive(Default)]
pub struct ProfileService {
    store: BTreeMap<u64, Record>,
}

impl ProfileService {
    pub fn new() -> ProfileService { ProfileService { store: BTreeMap::new() } }

    pub fn put_v1(&mut self, id: u64, name: &str) {
        let mut rec = self.store.get(&id).cloned().unwrap_or_default();
        rec.set("id", &id.to_string());
        rec.set("name", name);
        self.store.insert(id, rec);
    }

    pub fn put_v2(&mut self, id: u64, name: &str, email: &str) {
        let mut rec = self.store.get(&id).cloned().unwrap_or_default();
        rec.set("id", &id.to_string());
        rec.set("name", name);
        rec.set("email", email);
        self.store.insert(id, rec);
    }

    pub fn get_v1(&self, id: u64) -> Option<String> {
        self.store.get(&id).map(|r| r.project(&["id", "name"]).encode())
    }

    pub fn get_v2(&self, id: u64) -> Option<String> {
        self.store.get(&id).map(|r| r.project(&["id", "name", "email"]).encode())
    }
}
EOF
$ cat > src/main.rs <<'EOF'
use verservice::ProfileService;

fn main() {
    let mut svc = ProfileService::new();

    // A v2 client creates a profile carrying the new email field.
    svc.put_v2(7, "Ada", "ada@example.com");
    println!("after v2 put:  v2 reads {:?}", svc.get_v2(7));

    // A v1 client, which has never heard of email, renames the profile.
    svc.put_v1(7, "Ada L.");
    println!("after v1 put:  v1 reads {:?}", svc.get_v1(7));
    println!("after v1 put:  v2 reads {:?}", svc.get_v2(7));

    // A v1 client creates a brand new profile with no email at all.
    svc.put_v1(8, "Linus");
    println!("v1-only record: v2 reads {:?}", svc.get_v2(8));
}
EOF
$ cargo run -q
after v2 put:  v2 reads Some("email=ada@example.com;id=7;name=Ada")
after v1 put:  v1 reads Some("id=7;name=Ada L.")
after v1 put:  v2 reads Some("email=ada@example.com;id=7;name=Ada L.")
v1-only record: v2 reads Some("id=8;name=Linus")
```

Read the output against the rule. After the v1 rename, `v2 reads` still shows `email=ada@example.com`:
the v1 client changed the name and did not touch a field it does not know about. The `v1 reads` line
shows only `id` and `name`, because the v1 reply is projected -- the old client is never handed a field
it cannot interpret. And the v1-only record for id 8 simply has no `email`; a v2 read of it gets a record
without that field, which is exactly what a missing optional field should look like. Two clients, two
schema versions, one store, nothing lost.

## Why the open map, and where the real world differs

The open map is doing the work a schema-based format does for you automatically. In Protocol Buffers an
unknown field number is retained in an "unknown fields" set and re-serialized; in Avro the reader
resolves the writer's schema against its own and ignores fields it lacks. Our `Record` is the hand-built
version of that behaviour so you can see the mechanism with nothing hidden: fields are kept by name,
decode is total, and projection -- not the struct shape -- decides what a version sees. The lesson to
carry is not the semicolon format; it is that **the record type must not be the schema**. The moment you
decode into a fixed struct per version, you have thrown away every field that struct does not name, and
no amount of care downstream gets it back.

Two honest limits of this toy. First, it has no validation: a real service would reject a request whose
required fields are missing or malformed, and that check is where backward compatibility is enforced on
the request. Second, the field discipline here is a convention the code follows, not a contract anything
checks -- nothing stops a careless `put_v1` from being written to clobber `email`, which is precisely the
bug the last lesson reproduced. The next lesson closes that gap: a schema registry that holds the schema
for each version and *rejects* an incompatible change before it can ship, so the compatibility rule is
enforced by a gate rather than trusted to a reviewer.

```quiz
id: vs-open-map
question: "Why does the service represent a record as an open map of fields rather than a struct with one field per column?"
options:
  - text: "A struct can only hold the fields its version knows, so decoding into it discards any field that version has not heard of; an open map keeps every field so a round trip is lossless"
    correct: true
  - text: "A BTreeMap is faster to serialize than a struct"
    correct: false
  - text: "Structs cannot be cloned in Rust, so they cannot be stored"
    correct: false
  - text: "An open map uses less memory than a struct with the same fields"
    correct: false
explain: "The point of the design is forward compatibility: old code must preserve fields it does not understand. A per-version struct names a fixed set of fields, so decoding a newer record into it drops everything it does not name, and re-encoding cannot restore what was never held. An open map keeps fields by name regardless of version, so decode is total and a round trip through old code loses nothing. This is the hand-built version of what Protobuf and Avro do automatically."
```

```quiz
id: vs-put-v1
question: "A v1 client calls put_v1(id, name) on a record a v2 client previously gave an email. Why does put_v1 read the existing record first instead of writing a fresh one?"
options:
  - text: "So it preserves the email it does not know about; a fresh record would contain only id and name and would erase the email on write"
    correct: true
  - text: "To check that the id exists before allowing the write"
    correct: false
  - text: "Because BTreeMap::insert fails if the key is already present"
    correct: false
  - text: "To lock the record against concurrent v2 writes"
    correct: false
explain: "put_v1 is a read-modify-write, and the safe form reads the whole existing record, changes only the two fields v1 owns, and writes it all back. A fresh record built from just id and name would have no email field, so the insert would replace the stored record and the email a v2 client set would be gone -- the exact silent data-loss bug from the dataflow lesson. Reading first keeps the unknown field in the cloned record so it rides back to the store untouched."
```

```quiz
id: vs-get-v1
question: "Why does get_v1 project the record onto id and name before returning it?"
options:
  - text: "So a v1 client is never handed a field it cannot interpret; projecting on the reply is how an old client keeps working as records grow new fields"
    correct: true
  - text: "To hide the email for privacy reasons"
    correct: false
  - text: "Because encode cannot serialize a record with more than two fields"
    correct: false
  - text: "To make the reply smaller and save bandwidth"
    correct: false
explain: "A v1 client was written before email existed and may not tolerate an unexpected field; projecting the reply onto the fields v1 knows guarantees it only ever receives id and name. This is forward compatibility on the reply, the same direction the dataflow lesson assigned to a client reading a newer server. The record in the store still holds email -- projection changes only the view, not the stored data -- so a v2 read of the same record still sees it."
```

## Practice

```task
id: xvs-two-versions
title: "Keep both clients working"
goal: |
  The crate at `/home/learner/lab/dataflow/verservice-task` is the versioned profile service. The
  `Record` type (decode, encode, get, set, project) is complete, and so are `put_v2` and `get_v2`. Two
  methods are stubbed with `todo!()`: `put_v1` and `get_v1`.

  Implement both so the service serves a v1 client and a v2 client at the same time:

  - `put_v1(id, name)` writes id and name but must NOT erase a field it does not know about. Read the
    existing record (if any), set id and name on it, and write the whole record back, so an email a v2
    client set earlier survives.
  - `get_v1(id)` returns the record projected onto the fields v1 understands -- `id` and `name` only --
    encoded, or `None` if there is no such record. A v1 client must never be handed the email field.

  When you are done, `cargo test` must pass, including the test that creates a profile through v2,
  renames it through v1, and checks the email survived while the v1 view never shows it.
folder: /home/learner/lab/dataflow/verservice-task
setup: |
  if [ ! -e /home/learner/lab/dataflow/verservice-task/Cargo.toml ]; then
    mkdir -p /home/learner/lab/dataflow/verservice-task/src
    cd /home/learner/lab/dataflow/verservice-task
    printf '[package]\nname = "verservice"\nversion = "0.1.0"\nedition = "2021"\n\n[dependencies]\n' > Cargo.toml
    cat > src/lib.rs <<'RS'
  use std::collections::BTreeMap;

  #[derive(Clone, Debug, Default, PartialEq)]
  pub struct Record {
      fields: BTreeMap<String, String>,
  }

  impl Record {
      pub fn new() -> Record { Record { fields: BTreeMap::new() } }

      pub fn decode(wire: &str) -> Record {
          let mut fields = BTreeMap::new();
          for pair in wire.split(';') {
              if pair.is_empty() { continue; }
              if let Some((k, v)) = pair.split_once('=') {
                  fields.insert(k.to_string(), v.to_string());
              }
          }
          Record { fields }
      }

      pub fn encode(&self) -> String {
          self.fields.iter().map(|(k, v)| format!("{k}={v}")).collect::<Vec<_>>().join(";")
      }

      pub fn get(&self, key: &str) -> Option<&str> { self.fields.get(key).map(|s| s.as_str()) }
      pub fn set(&mut self, key: &str, value: &str) { self.fields.insert(key.to_string(), value.to_string()); }

      pub fn project(&self, keys: &[&str]) -> Record {
          let mut fields = BTreeMap::new();
          for &k in keys {
              if let Some(v) = self.fields.get(k) { fields.insert(k.to_string(), v.to_string()); }
          }
          Record { fields }
      }
  }

  #[derive(Default)]
  pub struct ProfileService {
      store: BTreeMap<u64, Record>,
  }

  impl ProfileService {
      pub fn new() -> ProfileService { ProfileService { store: BTreeMap::new() } }

      pub fn put_v1(&mut self, id: u64, name: &str) {
          todo!("read the existing record, set id and name, write it ALL back so email survives")
      }

      pub fn put_v2(&mut self, id: u64, name: &str, email: &str) {
          let mut rec = self.store.get(&id).cloned().unwrap_or_default();
          rec.set("id", &id.to_string());
          rec.set("name", name);
          rec.set("email", email);
          self.store.insert(id, rec);
      }

      pub fn get_v1(&self, id: u64) -> Option<String> {
          todo!("return the record projected onto id and name, encoded")
      }

      pub fn get_v2(&self, id: u64) -> Option<String> {
          self.store.get(&id).map(|r| r.project(&["id", "name", "email"]).encode())
      }
  }
  RS
  fi
hints:
  - "put_v1 mirrors put_v2 but sets only id and name: let mut rec = self.store.get(&id).cloned().unwrap_or_default(); then rec.set(...) twice, then self.store.insert(id, rec)."
  - "self.store.get(&id).cloned().unwrap_or_default() gives you the existing record or an empty one, so the email already in it rides back untouched."
  - "get_v1 is get_v2 with a shorter field list: .map(|r| r.project(&[\"id\", \"name\"]).encode())."
checks:
  - name: "both clients coexist and a v1 write preserves the v2 email"
    run: |
      sy-test /home/learner/lab/dataflow/verservice-task <<'RS'
      use verservice::ProfileService;

      #[test]
      fn v1_put_preserves_email() {
          let mut svc = ProfileService::new();
          svc.put_v2(1, "Ada", "ada@x.com");
          svc.put_v1(1, "Ada L.");                 // v1 rename must not erase email
          let v2 = svc.get_v2(1).unwrap();
          assert!(v2.contains("name=Ada L."), "v1 rename should apply: {v2}");
          assert!(v2.contains("email=ada@x.com"), "email must survive a v1 put: {v2}");
      }

      #[test]
      fn v1_view_drops_unknown_field() {
          let mut svc = ProfileService::new();
          svc.put_v2(1, "Ada", "ada@x.com");
          let v1 = svc.get_v1(1).unwrap();
          assert!(v1.contains("name=Ada"), "v1 view keeps name: {v1}");
          assert!(!v1.contains("email"), "v1 reply must not carry email: {v1}");
      }

      #[test]
      fn both_clients_coexist() {
          let mut svc = ProfileService::new();
          svc.put_v1(2, "Linus");                  // v1-only record, no email
          svc.put_v2(3, "Grace", "g@x.com");
          assert_eq!(svc.get_v1(2), Some("id=2;name=Linus".to_string()));
          assert!(svc.get_v2(3).unwrap().contains("email=g@x.com"));
          assert!(!svc.get_v2(2).unwrap().contains("email"), "v1-only record has no email");
          assert_eq!(svc.get_v1(99), None);        // no such record
      }
      RS
    expect: ok
    timeout: 180
  - name: "the stubs are implemented with projection, not a fresh struct"
    run: |
      cd /home/learner/lab/dataflow/verservice-task
      if grep -q 'todo!' src/lib.rs; then echo STILL_STUBBED
      elif grep -q 'project(&\["id", "name"\])' src/lib.rs; then echo WIRED
      else echo NO_PROJECT; fi
    expect: WIRED
solution: |
  cd /home/learner/lab/dataflow/verservice-task
  python3 - <<'PY'
  import re
  src = open("src/lib.rs").read()
  src = src.replace(
      '    pub fn put_v1(&mut self, id: u64, name: &str) {\n'
      '        todo!("read the existing record, set id and name, write it ALL back so email survives")\n'
      '    }',
      '    pub fn put_v1(&mut self, id: u64, name: &str) {\n'
      '        let mut rec = self.store.get(&id).cloned().unwrap_or_default();\n'
      '        rec.set("id", &id.to_string());\n'
      '        rec.set("name", name);\n'
      '        self.store.insert(id, rec);\n'
      '    }')
  src = src.replace(
      '    pub fn get_v1(&self, id: u64) -> Option<String> {\n'
      '        todo!("return the record projected onto id and name, encoded")\n'
      '    }',
      '    pub fn get_v1(&self, id: u64) -> Option<String> {\n'
      '        self.store.get(&id).map(|r| r.project(&["id", "name"]).encode())\n'
      '    }')
  open("src/lib.rs", "w").write(src)
  PY
  cargo test -q
```

## What to carry away

A service that keeps old and new clients working is not a service with clever version-routing; it is a
service whose record type refuses to forget. Represent a record as an open map, decode every field
whether or not this version knows it, write the whole record back on an update, and project onto the
known fields only when you reply -- and a v1 client and a v2 client share one store with nothing lost in
either direction. The discipline is three methods and one rule: the record is not the schema. What this
service still lacks is any check that a proposed schema change is actually compatible before it reaches
production; that check is a schema registry, and it is the last lesson of this module.

```mistakes
- mistake: "Decoding a record into a fixed per-version struct"
  fix: "A struct holds only the fields its version names, so decoding drops every newer field and re-encoding cannot restore them. Decode into an open map that keeps all fields by name, and let the set of fields a version reads and writes -- not the struct shape -- define its knowledge."
- mistake: "Implementing a v1 write by constructing a fresh record from only the v1 fields"
  fix: "That erases any field a later version added, because the fresh record replaces the stored one. Read the existing record, change only the fields this version owns, and write the whole record back so unknown fields survive the update."
- mistake: "Returning the full stored record to an old client"
  fix: "An old client may not tolerate a field it has never seen. Project the reply onto the fields that client's version understands, so a growing record never breaks a client you cannot redeploy. Projection changes the view, not the stored data, so newer clients still see everything."
- mistake: "Trusting the compatibility discipline to code review instead of a gate"
  fix: "Nothing in this service stops a careless handler from clobbering an unknown field; the rule is a convention, not a contract. Put the schema for each version in a registry that rejects an incompatible change before it ships, so compatibility is enforced rather than hoped for."
```
