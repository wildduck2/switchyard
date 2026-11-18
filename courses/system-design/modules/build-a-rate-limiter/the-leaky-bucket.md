---
id: the-leaky-bucket
title: "The leaky bucket"
summary: "The leaky bucket is the token bucket's mirror image. Instead of tokens accruing to be spent, requests pour into a bucket that drains at a constant rate, and a request is admitted only if the bucket has room. Modelled as a queue, it does something the token bucket does not: it smooths the output to a perfectly steady rate no matter how bursty the input, by making excess requests wait rather than passing them straight through. This lesson builds a leaky bucket in Rust against the same logical clock, then puts both limiters side by side to make the real difference exact -- not which requests they admit, which is nearly identical, but what each one lets reach the server behind it."
minutes: 30
objectives:
  - "Describe the leaky bucket as requests draining at a constant rate from a fixed-capacity bucket"
  - "Implement a leaky bucket in Rust against a logical clock, draining in whole departures and not banking idle time"
  - "Show that admission in the leaky bucket mirrors the token bucket: both cap a burst at the bucket size"
  - "Name the real difference: the leaky bucket smooths the output to a constant rate, the token bucket forwards the burst"
  - "Choose between them by what the downstream fears: a spike it cannot absorb, or a request forced to wait"
sources:
  - title: "Release It! 2nd ed -- Stability Patterns"
    url: https://pragprog.com/titles/mnee2/release-it-second-edition/
  - title: "Leaky bucket"
    url: https://en.wikipedia.org/wiki/Leaky_bucket
resources:
  - title: "Token bucket"
    url: https://en.wikipedia.org/wiki/Token_bucket
    kind: reference
    note: "The dual algorithm from the previous lesson; the two are often described as the same mechanism viewed from opposite ends."
---

The token bucket thinks about what you are allowed to spend. The leaky bucket thinks about what the
server is willing to drain. Picture a bucket with a small hole in the bottom: requests pour in from
the top, water leaks out of the hole at a fixed rate, and the bucket has a fixed capacity. A request
is admitted if there is room in the bucket for it; if the bucket is already full to the brim, the
request overflows and is dropped. The leak rate is the steady rate at which work is handled, and the
capacity is how much can be waiting at once.

That is the token bucket stood on its head. In the token bucket, tokens accumulate up to a cap and a
request spends one. In the leaky bucket, requests accumulate up to a cap and the drain removes one at
a time. The two are so close that textbooks often say they are the same algorithm seen from opposite
ends, and for the question "is this request allowed right now" they behave almost identically: both
let a burst up to the bucket size through, and both then settle to a steady rate. If that were the
whole story there would be no reason to have both.

The reason to have both is what they do to the stream of requests that comes out the other side -- the
stream the server actually has to serve. That is where they differ, and it is the thing this lesson
exists to make exact.

```mermaid
flowchart TB
  IN["bursty requests<br/>pour in"] --> B[("bucket<br/>capacity C")]
  B -->|overflow when full| DROP["dropped"]
  B -->|leaks at a<br/>constant rate r| OUT["steady output<br/>to the server"]
```

## A bucket that drains

We model the leaky bucket as a queue with a fixed capacity that drains at a constant rate. The
bucket holds a count of requests waiting -- its **depth**. Requests leave at one every `interval`
seconds, where the interval is the reciprocal of the rate you configure. A new request is admitted if
the depth is below the capacity, in which case it joins the bucket; otherwise it overflows and is
refused.

As with the token bucket, we drive it from a logical clock so the behaviour is exact in a test. The
drain is computed lazily: each time a request arrives, we work out how many whole departures have
happened since we last looked -- the elapsed time divided by the interval, rounded down -- and subtract
that many from the depth, flooring at zero. Rounding *down* to whole departures matters: a departure
either has happened or has not, and we must not credit a fractional one, or the long-run drain rate
would drift above what we promised.

```rust
/// A leaky-bucket rate limiter modelled as a draining queue, driven by a
/// logical clock. Requests join the bucket if it has room and leave at a
/// constant rate of one every `interval` seconds; the output is therefore
/// smooth no matter how bursty the input.
pub struct LeakyBucket {
    capacity: u32,
    interval: f64, // seconds between departures: 1.0 / rate
    depth: u32,    // requests currently waiting in the bucket
    last: f64,     // logical time we last accounted for departures
}

impl LeakyBucket {
    pub fn new(capacity: u32, rate_per_sec: f64) -> LeakyBucket {
        assert!(capacity > 0, "capacity must be positive");
        assert!(rate_per_sec > 0.0, "rate must be positive");
        LeakyBucket { capacity, interval: 1.0 / rate_per_sec, depth: 0, last: 0.0 }
    }

    /// Remove the whole departures that have happened since `last`.
    fn drain(&mut self, now: f64) {
        let elapsed = now - self.last;
        if elapsed <= 0.0 {
            return;
        }
        let left = (elapsed / self.interval).floor() as u32; // whole departures only
        if left == 0 {
            return;
        }
        self.depth = self.depth.saturating_sub(left);
        self.last += left as f64 * self.interval; // keep the sub-interval remainder
        if self.depth == 0 {
            self.last = now; // empty bucket banks no drain credit
        }
    }

    /// Try to admit one request at time `now`. Admitted if the bucket has room.
    pub fn try_admit(&mut self, now: f64) -> bool {
        self.drain(now);
        if self.depth < self.capacity {
            self.depth += 1;
            true
        } else {
            false
        }
    }

    /// How many requests are waiting in the bucket right now.
    pub fn depth(&self) -> u32 {
        self.depth
    }
}
```

Two subtleties carry the correctness. When departures happen we advance `last` by exactly that many
whole intervals, not all the way to `now`, so the sub-interval remainder is carried forward and the
next arrival gets credit for it -- otherwise we would silently lose a fraction of the drain every call
and the bucket would drain slower than promised. But when the bucket empties, we snap `last` to `now`,
because an empty bucket must not bank drain credit: if it could, an hour of quiet would let the next
burst pour in and drain instantly, which is precisely the "save up idle time" bug the token bucket's
capacity cap prevents, in mirror image.

## The admission is nearly the same

Scaffold the crate and run both limiters on the same workload. The first test shows the admission
behaviour, which is the part that looks like the token bucket: a burst against an empty bucket is
admitted up to the capacity and the rest overflow.

```console runnable
$ mkdir -p ~/lab/leakybucket-demo/src && cd ~/lab/leakybucket-demo
$ cat > Cargo.toml <<'EOF'
[package]
name = "ratelimit"
version = "0.1.0"
edition = "2021"

[dependencies]
EOF
$ cat > src/lib.rs <<'EOF'
pub struct LeakyBucket {
    capacity: u32,
    interval: f64,
    depth: u32,
    last: f64,
}

impl LeakyBucket {
    pub fn new(capacity: u32, rate_per_sec: f64) -> LeakyBucket {
        assert!(capacity > 0, "capacity must be positive");
        assert!(rate_per_sec > 0.0, "rate must be positive");
        LeakyBucket { capacity, interval: 1.0 / rate_per_sec, depth: 0, last: 0.0 }
    }
    fn drain(&mut self, now: f64) {
        let elapsed = now - self.last;
        if elapsed <= 0.0 { return; }
        let left = (elapsed / self.interval).floor() as u32;
        if left == 0 { return; }
        self.depth = self.depth.saturating_sub(left);
        self.last += left as f64 * self.interval;
        if self.depth == 0 { self.last = now; }
    }
    pub fn try_admit(&mut self, now: f64) -> bool {
        self.drain(now);
        if self.depth < self.capacity { self.depth += 1; true } else { false }
    }
    pub fn depth(&self) -> u32 { self.depth }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn admits_a_burst_up_to_capacity() {
        let mut lb = LeakyBucket::new(5, 1.0); // holds 5, drains 1/s, starts empty
        let mut admitted = 0;
        for _ in 0..8 { if lb.try_admit(0.0) { admitted += 1; } }
        assert_eq!(admitted, 5);    // same cap-at-capacity shape as the token bucket
        assert_eq!(lb.depth(), 5);  // and the bucket is now full
    }

    #[test]
    fn drains_at_a_constant_rate() {
        let mut lb = LeakyBucket::new(5, 1.0);
        for _ in 0..5 { lb.try_admit(0.0); } // fill it
        assert!(lb.try_admit(2.0));          // two have leaked out by t=2, so there is room
        assert_eq!(lb.depth(), 4);           // 5 - 2 drained + 1 admitted
    }

    #[test]
    fn idle_time_is_not_banked() {
        let mut lb = LeakyBucket::new(5, 1.0);
        lb.try_admit(0.0);                   // one request, depth 1
        let mut admitted = 0;
        for _ in 0..8 { if lb.try_admit(100.0) { admitted += 1; } } // 100 idle seconds
        assert_eq!(admitted, 5);             // capacity, not more
        assert_eq!(lb.depth(), 5);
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

Set that first test against the token bucket's first test from the previous lesson and they are the
same number: eight requests at an instant, five admitted, three refused. As an admission decision --
yes or no, right now -- the leaky bucket and the token bucket are duals and give the same answer. If
all you ever look at is which requests get a `200` and which get a `429`, you cannot tell them apart,
and this is why people argue endlessly about which is "better" without resolving anything: for the
accept/reject question, there is nothing to resolve.

## The real difference is the output

The difference is downstream. The token bucket, when it admits a burst of five at once, forwards all
five to the server at once -- it gates admission and then gets out of the way, so the server sees the
same spike the client sent. The leaky bucket drains at a constant rate, so even though it *admitted*
five at once, those five leave the bucket one per interval, and the server behind it sees a smooth
one-per-second trickle, never the spike. The bucket converted a burst of input into a steady stream of
output by making the later requests wait their turn in the queue.

```mermaid
sequenceDiagram
  participant C as client (burst of 5 at t=0)
  participant TB as token bucket
  participant LB as leaky bucket
  participant S as server
  C->>TB: 5 requests at t=0
  TB->>S: all 5 forwarded at t=0 (spike)
  C->>LB: 5 requests at t=0
  LB->>S: 1 at t=0
  LB->>S: 1 at t=1
  LB->>S: 1 at t=2 ... (smooth)
```

That is the whole trade. The leaky bucket is kinder to the server -- it guarantees the output never
exceeds the leak rate, so a downstream that genuinely cannot survive a spike (a legacy system with a
hard concurrency limit, a third-party API that bills per instantaneous rate) is protected absolutely.
The price is latency: a request admitted into a full-ish bucket waits in the queue before it is served,
so the caller sees delay instead of a fast rejection. The token bucket is kinder to the caller -- an
admitted request is served at once, no queue -- but it hands the server the spike and trusts it to
cope. Choose by what the downstream fears more: an instantaneous spike it cannot absorb, which argues
for the leaky bucket's smoothing, or added latency on every request, which argues for the token
bucket's pass-through. Most API gateways choose the token bucket, because clients hate latency and
most servers can absorb a modest burst; traffic shapers and billing-sensitive edges choose the leaky
bucket, because the steady output is the thing being bought.

```quiz
id: lb-vs-tb-admission
question: "You feed the same burst of 8 requests at the same instant into a token bucket (capacity 5, refill 1/s, full) and a leaky bucket (capacity 5, drain 1/s, empty). How do their admission decisions compare?"
options:
  - text: "Identical: both admit exactly 5 and refuse 3, because for the accept-or-reject question the two algorithms are duals"
    correct: true
  - text: "The token bucket admits 5 and the leaky bucket admits 1, because the leaky bucket only lets through its drain rate"
    correct: false
  - text: "The leaky bucket admits more, because it queues requests instead of rejecting them"
    correct: false
  - text: "The token bucket admits all 8, because it allows bursts, while the leaky bucket admits 5"
    correct: false
explain: "On the admission question the two are the same mechanism viewed from opposite ends: tokens accrue to a cap and are spent, versus requests accrue to a cap and are drained. A burst against a full token bucket or an empty leaky bucket is admitted up to the bucket size and the rest are refused. That is why you cannot tell them apart by looking at which requests get a 429. The difference is not in admission at all; it is in what the admitted requests do next."
```

```quiz
id: lb-output
question: "Both buckets admit a burst of 5. What does the server behind each one actually see?"
options:
  - text: "Behind the token bucket the server sees all 5 arrive at once (the burst is forwarded); behind the leaky bucket the server sees them spread out at the drain rate, because the leaky bucket releases its contents at a constant rate"
    correct: true
  - text: "Both servers see all 5 at once; the limiter only decides admission, never timing"
    correct: false
  - text: "Both servers see a smooth trickle; that is what rate limiting means"
    correct: false
  - text: "Behind the token bucket the server sees a trickle, and behind the leaky bucket it sees the spike"
    correct: false
explain: "The token bucket gates admission and then forwards an admitted request immediately, so the server sees the same burst shape the client sent. The leaky bucket drains its queue at a constant rate, so the five admitted requests leave one per interval and the server sees a smooth stream with no spike. That smoothing is the leaky bucket's entire reason to exist, and its cost is the latency the queued requests wait out before they are served."
```

```quiz
id: lb-choose
question: "Your limiter sits in front of a third-party payment API that rejects and penalises you if your instantaneous request rate ever exceeds a fixed ceiling, even for a fraction of a second. Which algorithm fits, and why?"
options:
  - text: "The leaky bucket, because its output is guaranteed never to exceed the drain rate -- it converts any burst into a steady stream, which is exactly the absolute ceiling the payment API demands, at the cost of queuing latency"
    correct: true
  - text: "The token bucket, because allowing bursts means fewer requests are rejected overall"
    correct: false
  - text: "Either one; they produce the same output, so it makes no difference here"
    correct: false
  - text: "Neither; a rate limiter cannot bound an instantaneous rate, only an average"
    correct: false
explain: "The payment API's requirement is on the instantaneous output rate, which is precisely what the leaky bucket bounds: no matter how bursty the input, the output never leaves faster than the drain rate. The token bucket would forward an admitted burst straight through and could momentarily exceed the ceiling, triggering the penalty. You pay for the leaky bucket's guarantee with latency -- requests wait in the queue -- but when the downstream fears the spike more than it fears delay, that is the right trade, and it is the classic traffic-shaping use the leaky bucket was named for."
```

## Practice

```task
id: xr-leaky-bucket
title: "Implement the leaky bucket"
goal: |
  The crate at `/home/learner/lab/ratelimit/leaky` is a leaky-bucket rate limiter modelled as a
  draining queue, driven by a logical clock. The `new` constructor (which starts the bucket empty and
  stores the interval as `1.0 / rate_per_sec`) and the `depth` inspector are written. Two things are
  stubbed with `todo!()`: the private `drain` helper and the public `try_admit`.

  Implement both:

  - `drain(now)` removes the whole departures since `self.last`: compute `elapsed = now - self.last`,
    return early if it is not positive; compute `left = (elapsed / self.interval).floor() as u32`,
    return early if it is zero; subtract `left` from `self.depth` with `saturating_sub`; advance
    `self.last` by `left as f64 * self.interval` (not all the way to `now`); and if the depth is now
    zero, set `self.last = now` so an empty bucket banks no drain credit.
  - `try_admit(now)` calls `drain(now)`, and if `self.depth < self.capacity`, admits the request
    (`self.depth += 1`) and returns `true`; otherwise returns `false`.

  When you are done, `cargo test` must pass: a burst of 8 against a capacity-5 bucket admits exactly
  5, two departures free room by t=2, and 100 idle seconds do not let more than a capacity through.
folder: /home/learner/lab/ratelimit/leaky
setup: |
  mkdir -p /home/learner/lab/ratelimit/leaky/src
  cd /home/learner/lab/ratelimit/leaky
  printf '[package]\nname = "ratelimit"\nversion = "0.1.0"\nedition = "2021"\n\n[dependencies]\n' > Cargo.toml
  cat > src/lib.rs <<'RS'
  pub struct LeakyBucket {
      capacity: u32,
      interval: f64,
      depth: u32,
      last: f64,
  }

  impl LeakyBucket {
      pub fn new(capacity: u32, rate_per_sec: f64) -> LeakyBucket {
          assert!(capacity > 0, "capacity must be positive");
          assert!(rate_per_sec > 0.0, "rate must be positive");
          LeakyBucket { capacity, interval: 1.0 / rate_per_sec, depth: 0, last: 0.0 }
      }

      fn drain(&mut self, _now: f64) {
          todo!("remove the whole departures since last, floor depth at 0, keep the remainder")
      }

      pub fn try_admit(&mut self, _now: f64) -> bool {
          todo!("drain, then admit one request if the bucket has room")
      }

      pub fn depth(&self) -> u32 { self.depth }
  }
  RS
hints:
  - "drain: floor the departures with `(elapsed / self.interval).floor() as u32` so a fractional departure is never credited."
  - "Advance last by whole intervals (`self.last += left as f64 * self.interval`), not to `now`, or you lose the sub-interval remainder every call."
  - "When depth reaches 0, snap `self.last = now`; otherwise an idle bucket banks drain credit and drains the next burst instantly."
  - "try_admit: `self.drain(now); if self.depth < self.capacity { self.depth += 1; true } else { false }`."
checks:
  - name: "drain and try_admit give the leaky bucket its cap-and-drain behaviour"
    run: |
        sy-test /home/learner/lab/ratelimit/leaky <<'RS'
        use ratelimit::LeakyBucket;

        #[test]
        fn admits_a_burst_up_to_capacity() {
            let mut lb = LeakyBucket::new(5, 1.0);
            let mut admitted = 0;
            for _ in 0..8 { if lb.try_admit(0.0) { admitted += 1; } }
            assert_eq!(admitted, 5);
            assert_eq!(lb.depth(), 5);
        }

        #[test]
        fn drains_at_a_constant_rate() {
            let mut lb = LeakyBucket::new(5, 1.0);
            for _ in 0..5 { lb.try_admit(0.0); }
            assert!(lb.try_admit(2.0));
            assert_eq!(lb.depth(), 4);
        }

        #[test]
        fn idle_time_is_not_banked() {
            let mut lb = LeakyBucket::new(5, 1.0);
            lb.try_admit(0.0);
            let mut admitted = 0;
            for _ in 0..8 { if lb.try_admit(100.0) { admitted += 1; } }
            assert_eq!(admitted, 5);
            assert_eq!(lb.depth(), 5);
        }
        RS
    expect: ok
    timeout: 180
  - name: "the stubs are gone"
    run: |
      cd /home/learner/lab/ratelimit/leaky
      if grep -q 'todo!' src/lib.rs; then echo STILL_STUBBED; else echo DONE; fi
    expect: DONE
solution: |
  cd /home/learner/lab/ratelimit/leaky
  cat > src/lib.rs <<'RS'
  pub struct LeakyBucket {
      capacity: u32,
      interval: f64,
      depth: u32,
      last: f64,
  }

  impl LeakyBucket {
      pub fn new(capacity: u32, rate_per_sec: f64) -> LeakyBucket {
          assert!(capacity > 0, "capacity must be positive");
          assert!(rate_per_sec > 0.0, "rate must be positive");
          LeakyBucket { capacity, interval: 1.0 / rate_per_sec, depth: 0, last: 0.0 }
      }

      fn drain(&mut self, now: f64) {
          let elapsed = now - self.last;
          if elapsed <= 0.0 { return; }
          let left = (elapsed / self.interval).floor() as u32;
          if left == 0 { return; }
          self.depth = self.depth.saturating_sub(left);
          self.last += left as f64 * self.interval;
          if self.depth == 0 { self.last = now; }
      }

      pub fn try_admit(&mut self, now: f64) -> bool {
          self.drain(now);
          if self.depth < self.capacity { self.depth += 1; true } else { false }
      }

      pub fn depth(&self) -> u32 { self.depth }
  }
  RS
  cargo test -q
```

You now have both limiters in Rust and, more useful than either, a clear account of what separates
them: not the admission decision, which is the same, but the output stream, which is a spike for the
token bucket and a steady drip for the leaky bucket. Both of these buckets live inside one process.
The next lesson asks the harder question: what happens to the limit when there are ten copies of your
service, each with its own bucket, and the limit is supposed to be shared across all of them.
