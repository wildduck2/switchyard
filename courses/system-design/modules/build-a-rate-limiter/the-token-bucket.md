---
id: the-token-bucket
title: "The token bucket"
summary: "A rate limiter is the piece that says no before a dependency gets hurt, and the token bucket is the algorithm almost everyone reaches for, because it allows a short burst and then holds a steady long-run rate at the same time. This lesson builds a token bucket in Rust against a logical clock so the behaviour is exact and repeatable: tokens accrue up to a capacity, each request spends one, and an empty bucket refuses. You prove the two properties that make it useful -- a burst up to the capacity passes at once, and after that the bucket admits requests only as fast as it refills -- and see why the capacity and the refill rate are two separate knobs for two separate things."
minutes: 32
objectives:
  - "Say what a rate limiter protects and why a fixed cap per window is the crude version of it"
  - "Explain the token bucket as tokens accruing to a capacity and each request spending one"
  - "Implement a token bucket in Rust against a logical clock so refill is exact and testable"
  - "Prove the two properties: a burst up to the capacity passes at once, then the rate settles to the refill rate"
  - "Separate the two knobs: capacity sets the burst you tolerate, refill rate sets the sustained rate"
sources:
  - title: "Release It! 2nd ed -- Stability Patterns"
    url: https://pragprog.com/titles/mnee2/release-it-second-edition/
  - title: "Token bucket"
    url: https://en.wikipedia.org/wiki/Token_bucket
resources:
  - title: "Scaling your API with rate limiters (Stripe)"
    url: https://stripe.com/blog/rate-limiters
    kind: article
    note: "A production account of token-bucket limiters, why bursts are allowed on purpose, and where the knobs are set."
  - title: "Site Reliability Engineering -- Handling Overload"
    url: https://sre.google/sre-book/handling-overload/
    kind: book
    note: "Why a server must shed load before it falls over, which is the job a rate limiter does at the edge."
---

Every service has a rate it can serve and a rate at which it falls over, and the second number is
usually not much bigger than the first. A rate limiter is the piece that stands at the door and
refuses the requests that would push past the safe rate, so that the service stays up for the
requests it can actually serve. It is the politest form of load shedding: instead of letting every
caller in and collapsing under all of them, you let in as many as you can handle and tell the rest,
clearly and cheaply, to come back later.

The crudest limiter is a counter per fixed window: allow a hundred requests a minute, reset the
count on the minute. It is one line and it is genuinely used, and it has a flaw you can see the
moment you draw it. A caller who sends a hundred requests in the last second of one minute and a
hundred more in the first second of the next has sent two hundred requests in two seconds and broken
no rule, because the window boundary reset the count between them. The fixed window counts requests;
it does not pace them. What you usually want is not a cap on a calendar minute but a cap on the
*rate*, measured as a smooth thing rather than a sawtooth that resets on a boundary.

The token bucket is the algorithm that gives you that, and it is the one you will meet most often --
in API gateways, in cloud SDKs, in the Linux kernel's traffic shaper. It is worth building once by
hand, because once you have, every limiter you ever configure stops being a mystery of two numbers
and becomes two knobs you understand.

## Tokens in a bucket

Picture a bucket that holds tokens. It has a **capacity** -- the most tokens it can ever hold -- and
it is **refilled** at a steady rate, say one token every hundred milliseconds. Every request that
arrives must take one token out of the bucket to proceed. If there is a token, the request takes it
and is allowed. If the bucket is empty, there is nothing to take, and the request is refused.

```mermaid
flowchart LR
  F["refill<br/>r tokens/sec"] --> B[("bucket<br/>holds up to C tokens")]
  R["request arrives"] --> Q{token<br/>available?}
  B -. take one .-> Q
  Q -->|yes| A["allow<br/>(spend a token)"]
  Q -->|no| D["refuse<br/>(bucket empty)"]
```

Two things fall out of that picture, and they are the whole reason the token bucket is popular. The
first is that a quiet period lets tokens accumulate, up to the capacity, so a caller who has been
idle can spend them all at once. That is a **burst**: if the bucket holds twenty tokens and a client
sends twenty requests in the same instant, all twenty are allowed, because the tokens were there
waiting. Bursts are not a bug here; they are the point. Real traffic is bursty -- a page load fires a
dozen API calls at once -- and a limiter that forbade every burst would reject normal use.

The second is that the burst cannot go on forever. Once the accumulated tokens are spent, the bucket
is empty, and from then on a request can only proceed as fast as the bucket refills -- one every
hundred milliseconds, in the example, which is ten a second. So the token bucket gives you a short
burst up to the capacity and a steady rate forever after, and those are controlled by two separate
numbers: the **capacity** sets how big a burst you will tolerate, and the **refill rate** sets the
sustained rate you will allow. Change one without the other and you have changed exactly one thing.

## Build it against a clock you control

The naive way to write a token bucket is to read the wall clock inside it and refill by however much
real time has passed. That works in production and is miserable to test, because a test that depends
on real elapsed time either sleeps (slow and flaky) or races the scheduler. So we build the bucket to
take the current time as an argument -- a logical clock, in seconds as an `f64` -- and the caller
decides what "now" is. In production "now" is the system clock; in a test it is whatever number makes
the property clear. The algorithm is identical either way.

The refill is the one subtle part. We do not run a timer that adds a token every interval; we compute
the tokens lazily. Each time a request arrives, we look at how much time has passed since we last
touched the bucket, add that many tokens' worth (elapsed seconds times the refill rate), cap the
result at the capacity so idle time cannot overfill it, and record the new time. Then we check for a
token.

```rust
/// A token-bucket rate limiter driven by a logical clock.
///
/// `now` is supplied by the caller as seconds (an f64), so the bucket is exact
/// and repeatable in tests. Tokens accrue at `refill_per_sec` up to `capacity`;
/// each allowed request spends one.
pub struct TokenBucket {
    capacity: f64,
    refill_per_sec: f64,
    tokens: f64,
    last: f64, // the logical time we last refilled at
}

impl TokenBucket {
    /// A bucket that starts full, so the first burst is allowed immediately.
    pub fn new(capacity: f64, refill_per_sec: f64) -> TokenBucket {
        assert!(capacity > 0.0, "capacity must be positive");
        assert!(refill_per_sec > 0.0, "refill rate must be positive");
        TokenBucket { capacity, refill_per_sec, tokens: capacity, last: 0.0 }
    }

    /// Add the tokens that have accrued since `last`, capped at capacity.
    fn refill(&mut self, now: f64) {
        let elapsed = now - self.last;
        if elapsed > 0.0 {
            self.tokens = (self.tokens + elapsed * self.refill_per_sec).min(self.capacity);
            self.last = now;
        }
    }

    /// Try to take one token at time `now`. Returns true if the request is allowed.
    pub fn try_acquire(&mut self, now: f64) -> bool {
        self.refill(now);
        if self.tokens >= 1.0 {
            self.tokens -= 1.0;
            true
        } else {
            false
        }
    }

    /// How many whole tokens are in the bucket right now (for inspection).
    pub fn tokens(&self) -> f64 {
        self.tokens
    }
}
```

Three decisions are worth naming. Tokens are an `f64`, not an integer, because the refill is
continuous: after half an interval the bucket holds half a token, which is not yet spendable but is
real and must not be rounded away, or a bucket refilling slower than one token per call would never
fill at all. The `min(self.capacity)` is the cap that makes idle time harmless -- a bucket left alone
for an hour refills to its capacity and no further, so you can never save up an hour of quiet and
spend it in one flood. And `refill` only moves `last` forward when time has actually passed, so two
requests at the same instant share one refill and the second simply sees the token the first did not
take.

## See the two properties

Scaffold the crate and write the three tests that pin the behaviour down. Each uses a logical clock,
so there is no sleeping and no flakiness: the time is just a number we pass in.

```console runnable
$ mkdir -p ~/lab/tokenbucket-demo/src && cd ~/lab/tokenbucket-demo
$ cat > Cargo.toml <<'EOF'
[package]
name = "ratelimit"
version = "0.1.0"
edition = "2021"

[dependencies]
EOF
$ cat > src/lib.rs <<'EOF'
pub struct TokenBucket {
    capacity: f64,
    refill_per_sec: f64,
    tokens: f64,
    last: f64,
}

impl TokenBucket {
    pub fn new(capacity: f64, refill_per_sec: f64) -> TokenBucket {
        assert!(capacity > 0.0, "capacity must be positive");
        assert!(refill_per_sec > 0.0, "refill rate must be positive");
        TokenBucket { capacity, refill_per_sec, tokens: capacity, last: 0.0 }
    }
    fn refill(&mut self, now: f64) {
        let elapsed = now - self.last;
        if elapsed > 0.0 {
            self.tokens = (self.tokens + elapsed * self.refill_per_sec).min(self.capacity);
            self.last = now;
        }
    }
    pub fn try_acquire(&mut self, now: f64) -> bool {
        self.refill(now);
        if self.tokens >= 1.0 { self.tokens -= 1.0; true } else { false }
    }
    pub fn tokens(&self) -> f64 { self.tokens }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn allows_a_burst_up_to_capacity() {
        let mut tb = TokenBucket::new(5.0, 1.0); // holds 5, refills 1/s, starts full
        let mut allowed = 0;
        for _ in 0..8 { if tb.try_acquire(0.0) { allowed += 1; } }
        assert_eq!(allowed, 5); // all 8 arrive at t=0; the burst is capped at capacity
    }

    #[test]
    fn then_settles_to_the_refill_rate() {
        let mut tb = TokenBucket::new(5.0, 1.0);
        for _ in 0..5 { assert!(tb.try_acquire(0.0)); } // drain the bucket
        assert!(!tb.try_acquire(0.0));                   // empty now
        assert!(tb.try_acquire(1.0));                    // one token back after 1s
        assert!(!tb.try_acquire(1.0));                   // and exactly one
    }

    #[test]
    fn idle_time_never_overfills() {
        let mut tb = TokenBucket::new(5.0, 1.0);
        for _ in 0..5 { tb.try_acquire(0.0); }           // empty at t=0
        let mut allowed = 0;
        for _ in 0..20 { if tb.try_acquire(100.0) { allowed += 1; } } // 100 idle seconds
        assert_eq!(allowed, 5); // refilled only to capacity, not to 100
    }
}
EOF
$ cargo test -q

running 3 tests
...
test result: ok. 3 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s


running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s
```

The first test is the burst: eight requests all land at time zero, and exactly five -- the capacity
-- are allowed, because that is all the tokens the bucket had. The second is the settle: after
draining the bucket, a request at the same instant is refused, and one second later exactly one token
has returned, so exactly one more request passes. The third is the cap: a hundred idle seconds refill
the bucket to five tokens and no more, so the long quiet buys you one capacity's worth of burst, never
a hundred seconds' worth. Those three are the whole character of a token bucket.

```mermaid
stateDiagram-v2
  [*] --> HasTokens
  HasTokens --> HasTokens: request / spend a token
  HasTokens --> Empty: last token spent
  Empty --> Empty: request / refuse
  Empty --> HasTokens: enough time passes / refill
```

## Two knobs, two jobs

The mistake people make configuring a token bucket is treating it as one dial for "how strict." It is
two, and they do different jobs. The refill rate is the sustained throughput you are willing to grant
-- the number that should match what the service downstream can actually handle, because that is the
rate requests will flow at once any burst is spent. The capacity is how much slack you give a caller
who has been quiet: a large capacity forgives bursty-but-polite clients and lets a page that fires
twenty calls at once through, while a capacity of one forbids every burst and forces requests to
arrive one refill-interval apart, which is a different algorithm with a different feel (and is, more
or less, the leaky bucket the next lesson builds).

Set the refill rate from measurement -- the safe sustained rate of the thing you are protecting -- and
set the capacity from how bursty you want to allow real clients to be. They trade against each other
only at the edges: a huge capacity with a tiny refill rate lets a caller dump a flood and then go
silent, which protects your *average* load but not the instantaneous spike, so if the spike itself is
what hurts the downstream, the capacity is the number you lower. Getting those two straight is most of
what configuring any real limiter comes down to.

```quiz
id: tb-why-not-fixed-window
question: "Why is a fixed counter that allows N requests per calendar minute a weaker limiter than a token bucket set to the same long-run rate?"
options:
  - text: "The fixed window resets its count on the boundary, so a caller can send N requests just before the reset and N more just after -- 2N in a short span -- while breaking no rule; the token bucket paces the rate continuously and has no boundary to exploit"
    correct: true
  - text: "The fixed window uses more memory, because it has to store every request timestamp"
    correct: false
  - text: "The fixed window cannot allow bursts at all, so it rejects normal traffic that the token bucket accepts"
    correct: false
  - text: "The fixed window and the token bucket are identical; the only difference is the name"
    correct: false
explain: "The fixed window counts requests against a calendar boundary and resets to zero when the boundary passes. That reset is the hole: the limit is per-window, not per-rate, so straddling the boundary lets a caller send up to twice the window's allowance in a span far shorter than a window. A token bucket has no boundary to reset; tokens accrue and are spent continuously, so the rate is bounded over every interval, not just over the ones that happen to align with a clock minute. The sliding-window and token-bucket algorithms exist precisely to close that boundary gap."
```

```quiz
id: tb-burst
question: "A token bucket has capacity 20 and refills at 10 tokens/second, and has been idle long enough to be full. A client sends 30 requests in the same instant. What happens?"
options:
  - text: "20 are allowed immediately -- the accumulated tokens -- and the other 10 are refused, because the bucket is empty until it refills at 10/second"
    correct: true
  - text: "All 30 are allowed, because the refill rate of 10/second covers them within three seconds"
    correct: false
  - text: "10 are allowed, matching the refill rate, and 20 are refused"
    correct: false
  - text: "All 30 are refused, because 30 exceeds both the capacity and the refill rate"
    correct: false
explain: "The bucket was full, so it held 20 tokens, and requests arriving at the same instant get no refill between them. The first 20 each spend a token and are allowed; the 21st finds the bucket empty and is refused, as are the rest, because no time has passed for a refill. The capacity is exactly the size of the burst the bucket can absorb from a standing start. After this instant, further requests are allowed at 10/second as tokens trickle back. That is the token bucket's signature: a burst up to the capacity, then the refill rate."
```

```quiz
id: tb-two-knobs
question: "You are protecting a downstream that can safely handle 50 requests/second sustained, but a single page load legitimately fires up to 15 calls at once. How do you set the token bucket?"
options:
  - text: "Refill rate 50/second to match the sustained capacity of the downstream, and capacity around 15 so a real page-load burst passes without letting a caller bank far more than one page's worth of slack"
    correct: true
  - text: "Refill rate 15/second and capacity 50, since the burst is the smaller number"
    correct: false
  - text: "Refill rate and capacity both 50, because a limiter should only ever have one effective setting"
    correct: false
  - text: "Capacity 1 and refill rate 50, so no bursts are ever allowed"
    correct: false
explain: "The refill rate is the sustained throughput you grant, so it should match what the downstream can actually take -- 50/second. The capacity is how large a one-shot burst you forgive, so it should be about the size of a legitimate burst -- around 15, the page load. A capacity of 1 would force every request a refill-interval apart and reject the normal page-load burst; a capacity far larger than 15 would let an idle caller save up a big flood and dump it, spiking the instantaneous load even though the average stays under 50. The two knobs set the sustained rate and the tolerated burst independently, which is the whole reason there are two."
```

## Practice

```task
id: xr-token-bucket
title: "Implement the token bucket"
goal: |
  The crate at `/home/learner/lab/ratelimit/token` is a token-bucket rate limiter driven by a logical
  clock. The `new` constructor (which starts the bucket full) and the `tokens` inspector are written.
  Two things are stubbed with `todo!()`: the private `refill` helper and the public `try_acquire`.

  Implement both:

  - `refill(now)` adds the tokens that have accrued since `self.last`: compute `elapsed = now -
    self.last`, and if it is positive, set `self.tokens` to `(self.tokens + elapsed *
    self.refill_per_sec)` capped at `self.capacity` with `.min(...)`, then advance `self.last` to
    `now`.
  - `try_acquire(now)` calls `refill(now)`, and if there is at least one whole token, spends one
    (`self.tokens -= 1.0`) and returns `true`; otherwise returns `false`.

  When you are done, `cargo test` must pass: a burst of 8 requests at t=0 against a capacity-5 bucket
  allows exactly 5, the drained bucket admits exactly one more token per second, and 100 idle seconds
  refill only to the capacity.
folder: /home/learner/lab/ratelimit/token
setup: |
  mkdir -p /home/learner/lab/ratelimit/token/src
  cd /home/learner/lab/ratelimit/token
  printf '[package]\nname = "ratelimit"\nversion = "0.1.0"\nedition = "2021"\n\n[dependencies]\n' > Cargo.toml
  cat > src/lib.rs <<'RS'
  pub struct TokenBucket {
      capacity: f64,
      refill_per_sec: f64,
      tokens: f64,
      last: f64,
  }

  impl TokenBucket {
      pub fn new(capacity: f64, refill_per_sec: f64) -> TokenBucket {
          assert!(capacity > 0.0, "capacity must be positive");
          assert!(refill_per_sec > 0.0, "refill rate must be positive");
          TokenBucket { capacity, refill_per_sec, tokens: capacity, last: 0.0 }
      }

      fn refill(&mut self, _now: f64) {
          todo!("add elapsed * refill_per_sec tokens, capped at capacity, and advance last")
      }

      pub fn try_acquire(&mut self, _now: f64) -> bool {
          todo!("refill, then spend one token if at least one is available")
      }

      pub fn tokens(&self) -> f64 { self.tokens }
  }
  RS
hints:
  - "refill: `let elapsed = now - self.last; if elapsed > 0.0 { self.tokens = (self.tokens + elapsed * self.refill_per_sec).min(self.capacity); self.last = now; }`."
  - "try_acquire: call `self.refill(now);` first, then `if self.tokens >= 1.0 { self.tokens -= 1.0; true } else { false }`."
  - "Keep tokens as f64 and do not round: a partial token is real and must survive to the next call."
checks:
  - name: "refill and try_acquire give the token bucket its burst-then-rate shape"
    run: |
        sy-test /home/learner/lab/ratelimit/token <<'RS'
        use ratelimit::TokenBucket;

        #[test]
        fn allows_a_burst_up_to_capacity() {
            let mut tb = TokenBucket::new(5.0, 1.0);
            let mut allowed = 0;
            for _ in 0..8 { if tb.try_acquire(0.0) { allowed += 1; } }
            assert_eq!(allowed, 5);
        }

        #[test]
        fn then_settles_to_the_refill_rate() {
            let mut tb = TokenBucket::new(5.0, 1.0);
            for _ in 0..5 { assert!(tb.try_acquire(0.0)); }
            assert!(!tb.try_acquire(0.0));
            assert!(tb.try_acquire(1.0));
            assert!(!tb.try_acquire(1.0));
        }

        #[test]
        fn idle_time_never_overfills() {
            let mut tb = TokenBucket::new(5.0, 1.0);
            for _ in 0..5 { tb.try_acquire(0.0); }
            let mut allowed = 0;
            for _ in 0..20 { if tb.try_acquire(100.0) { allowed += 1; } }
            assert_eq!(allowed, 5);
        }
        RS
    expect: ok
    timeout: 180
  - name: "the stubs are gone"
    run: |
      cd /home/learner/lab/ratelimit/token
      if grep -q 'todo!' src/lib.rs; then echo STILL_STUBBED; else echo DONE; fi
    expect: DONE
solution: |
  cd /home/learner/lab/ratelimit/token
  cat > src/lib.rs <<'RS'
  pub struct TokenBucket {
      capacity: f64,
      refill_per_sec: f64,
      tokens: f64,
      last: f64,
  }

  impl TokenBucket {
      pub fn new(capacity: f64, refill_per_sec: f64) -> TokenBucket {
          assert!(capacity > 0.0, "capacity must be positive");
          assert!(refill_per_sec > 0.0, "refill rate must be positive");
          TokenBucket { capacity, refill_per_sec, tokens: capacity, last: 0.0 }
      }

      fn refill(&mut self, now: f64) {
          let elapsed = now - self.last;
          if elapsed > 0.0 {
              self.tokens = (self.tokens + elapsed * self.refill_per_sec).min(self.capacity);
              self.last = now;
          }
      }

      pub fn try_acquire(&mut self, now: f64) -> bool {
          self.refill(now);
          if self.tokens >= 1.0 { self.tokens -= 1.0; true } else { false }
      }

      pub fn tokens(&self) -> f64 { self.tokens }
  }
  RS
  cargo test -q
```

You have the limiter the rest of the module builds on: a bucket of tokens with a capacity and a
refill rate, allowing a burst up to the one and a steady stream at the other. The next lesson builds
its close cousin, the leaky bucket, and uses it to make the shape of the two algorithms -- what each
one does to the stream of requests that reaches the server -- exact.
