---
id: finding-boundaries
title: "Finding boundaries"
summary: "The obvious way to split a system is by its nouns -- a Customer service, an Order service, a Product service -- and it is almost always wrong. A boundary drawn around a noun cuts straight through the features, because a feature is a verb and a verb touches several nouns at once. The boundary you actually want runs along the seams of change: put the things that change together on the same side, and the things that change for different reasons on opposite sides. This lesson makes that measurable. You take a change log that maps each feature to the components it touched, compute how often two components change together, and show that the tidy noun-based split puts the two most tightly linked components on opposite sides of the line, turning every pricing change into a cross-service change."
minutes: 30
objectives:
  - "Explain why decomposing a system around nouns (entities) produces high coupling, and why features cut across noun boundaries"
  - "State the cohesion rule for boundaries: gather what changes together, separate what changes for different reasons"
  - "Relate service boundaries to bounded contexts and to Conway's law"
  - "Measure co-change from a change log and read it as evidence for or against a proposed boundary"
  - "Show that a noun-based split can place the highest co-change pair across the boundary, and say what that costs"
sources:
  - title: "Building Microservices, 2nd ed (Sam Newman) -- Defining service boundaries"
    url: https://www.oreilly.com/library/view/building-microservices-2nd/9781492034018/
  - title: "Software Architecture: The Hard Parts -- Architectural decomposition"
    url: https://www.oreilly.com/library/view/software-architecture-the/9781492086888/
resources:
  - title: "Martin Fowler -- BoundedContext"
    url: https://martinfowler.com/bliki/BoundedContext.html
    kind: article
    note: "A bounded context is a boundary drawn around one coherent model, which is where a service boundary usually belongs."
  - title: "Melvin Conway -- How Do Committees Invent?"
    url: https://www.melconway.com/Home/Committees_Paper.html
    kind: reference
    note: "The original statement of Conway's law: a system's structure mirrors the communication structure of the team that built it."
---

Ask someone to split a system into services and watch what they reach for first: the nouns. A
`Customer` service, an `Order` service, a `Product` service, a `Payment` service. It feels right
because the nouns are the things you can name, and a diagram of boxes-named-after-tables looks like
an architecture. It is the single most common way to get decomposition wrong, and it is worth
understanding exactly why before you draw a line anywhere.

The problem is that features are not nouns. A feature is a verb -- *apply a loyalty discount at
checkout*, *add express shipping*, *charge tax by region* -- and a verb reaches across several nouns
at once. "Apply a loyalty discount" touches pricing, the cart, and checkout in one breath. If each of
those lives in a different service, that one feature is now a coordinated change across three
codebases, three deploys, three on-call teams, and a network contract between them that has to be
versioned and rolled out in order. You have taken a change that was a single function call and turned
it into a distributed project. Do that for every feature and you have built a **distributed
monolith**: all the operational cost of microservices and none of the independence that was supposed
to pay for it.

## Draw the line along the seams of change

The rule that actually works is about *change*, not about data. Gather together the things that
change together, and separate the things that change for different reasons. It is the single
responsibility principle pointed at services instead of classes: a boundary is well placed when a
typical feature lands entirely on one side of it, and badly placed when a typical feature straddles
it. The question to ask of any proposed boundary is not "do these belong to the same noun?" but "when
a reason-to-change arrives, does it stay on one side?"

This is the same idea the domain-driven design people call a **bounded context**: a boundary drawn
around one coherent model, inside which a word like "order" means exactly one thing. The checkout
context and the warehouse context both have an "order", but they mean different things by it -- one is
a basket with a payment, the other is a pick list -- and the seam between those two meanings is a far
better place for a service boundary than the seam between the `orders` table and the `customers`
table. Boundaries follow meaning and change, not storage.

```mermaid
flowchart TB
  subgraph noun["Noun split -- a feature straddles the line"]
    direction LR
    F1["feature:<br/>loyalty discount"] --> P1[pricing]
    F1 --> C1[checkout]
    P1 -.->|owned by| PS[Pricing service]
    C1 -.->|owned by| OS[Orders service]
  end
  subgraph cap["Capability split -- the feature lands on one side"]
    direction LR
    F2["feature:<br/>loyalty discount"] --> X[Checkout capability]
    X --> P2[pricing]
    X --> C2[checkout]
  end
```

There is a second force pushing on every boundary, and ignoring it wastes the whole exercise:
**Conway's law**. A system's structure comes to mirror the communication structure of the
organization that builds it. If pricing and checkout are owned by two teams who book a meeting to
agree a change, the code will grow a hard, slow boundary between them whether or not one belongs
there. The corollary -- the *inverse Conway maneuver* -- is that if you want a boundary in the
software, you usually have to put the boundary in the org chart first. Boundaries you draw on a
whiteboard and do not staff will not hold.

## Make the seam measurable

"Changes together" sounds soft, but it leaves a hard trace: your version history. Every feature in
the log touched some set of components, and if two components keep showing up in the same commits,
they change together, and a boundary between them will hurt. This is **co-change analysis**, and it
turns a boundary argument from taste into evidence. For a pair of components, count the features that
touched both. A high count means the two are coupled in practice, whatever the diagram says; a low
count means a boundary between them would rarely be crossed.

The useful move is to take a *proposed* boundary and score it: sum the co-change across the line
(the ripple you are signing up for) against the co-change within each side (the cohesion you are
keeping). A good boundary has little traffic across it and a lot within each side. A noun split often
fails this test badly, and the rest of the lesson is you proving that on a real log rather than
taking my word for it.

```console runnable
$ mkdir -p ~/lab/boundaries && cd ~/lab/boundaries
$ cat > changelog.txt <<'EOF'
loyalty-discount: pricing checkout cart
tax-by-region: pricing checkout
promo-code: pricing checkout cart
tiered-pricing: pricing checkout
seasonal-sale: pricing catalog
product-reviews: catalog
gift-wrapping: cart checkout shipping
address-validation: checkout shipping
express-shipping: shipping checkout
order-confirmation-email: checkout notifications
EOF
$ wc -l changelog.txt
10 changelog.txt
```

Each line is one feature and the components it touched. Co-change for a pair is just the number of
lines that mention both. Count the pair a noun split would separate -- `pricing` (in a Pricing
service) against `checkout` (in an Orders service):

```console runnable
$ cd ~/lab/boundaries
$ grep -c 'pricing.*checkout\|checkout.*pricing' changelog.txt
4
```

Now count a pair the same noun split keeps together inside the Pricing service -- `pricing` against
`catalog`:

```console runnable
$ cd ~/lab/boundaries
$ grep -c 'pricing.*catalog\|catalog.*pricing' changelog.txt
1
```

The pair the boundary *cuts* changes together far more often than the pair it *keeps*. That is the
noun trap in one number: the Pricing-service / Orders-service line, which looks so clean on a
diagram, runs straight through the tightest coupling in the system, so almost every pricing feature
becomes a two-service change, while the catalog that shares the Pricing service rarely moves with it
at all. The capability-based cut -- a Checkout service that owns pricing-at-checkout and the checkout
flow together -- keeps the hot pair on one side and leaves a thin, rarely-crossed seam behind.

## When you cannot know the seams yet

Co-change needs history, and a brand-new system has none. That is the honest case for starting with a
**monolith** (or a very small number of coarse services) and letting the seams reveal themselves
before you cement them. A boundary is expensive to move once it is a network call between two teams'
deploy pipelines; a boundary inside a single codebase is a refactor. Draw the cheap boundaries first,
watch where the changes actually fall for a few months, and promote a seam to a service only once the
evidence says it is a real one. The worst outcome is not a monolith that needs splitting later -- it
is a fleet of services split along the wrong lines that nobody can afford to redraw.

```quiz
id: fb-noun-trap
question: "Why does splitting a system into a Customer service, an Order service and a Product service tend to produce high coupling?"
options:
  - text: "Features are verbs that touch several of those nouns at once, so a single feature becomes a coordinated change across multiple services -- a distributed monolith"
    correct: true
  - text: "Noun-based services always share a database, which is the real source of the coupling"
    correct: false
  - text: "Nouns change more often than verbs, so entity services are rewritten constantly"
    correct: false
  - text: "There is no problem; a service per entity is the standard and recommended decomposition"
    correct: false
explain: "A boundary drawn around a noun cuts across the features, because a feature like 'apply a loyalty discount at checkout' reaches into pricing, the cart and checkout together. If those are separate services, that one feature needs coordinated changes, ordered deploys and a versioned contract across all of them. You pay the full operational cost of distribution and lose the independence it was meant to buy."
```

```quiz
id: fb-cohesion-rule
question: "What is the rule for where a service boundary belongs?"
options:
  - text: "Gather together the things that change together, and separate the things that change for different reasons"
    correct: true
  - text: "Put each database table behind its own service so ownership is unambiguous"
    correct: false
  - text: "Split wherever the system is slowest, so each service can scale independently"
    correct: false
  - text: "Give every team exactly one service, regardless of what it contains"
    correct: false
explain: "A boundary is well placed when a typical feature lands entirely on one side of it. That is the single responsibility principle aimed at services: keep what changes for the same reason together (high cohesion) and separate what changes for different reasons (low coupling across the line). Tables, speed and team count are inputs to that judgment, not the rule itself."
```

```quiz
id: fb-cochange
question: "On the change log in this lesson, pricing and checkout co-change four times while pricing and catalog co-change once. A noun split puts pricing and catalog in a Pricing service and checkout in an Orders service. What does the measurement tell you about that split?"
options:
  - text: "It is a bad cut: the boundary runs through the highest co-change pair (pricing/checkout), so most pricing features become two-service changes, while the pair it keeps together (pricing/catalog) rarely changes together"
    correct: true
  - text: "It is a good cut: pricing and catalog both concern money, so keeping them together is correct regardless of co-change"
    correct: false
  - text: "The measurement is irrelevant; co-change cannot tell you anything about boundaries"
    correct: false
  - text: "It is a good cut because checkout is isolated in its own service"
    correct: false
explain: "Co-change is evidence that two components are coupled in practice. Here the boundary separates the pair that moves together most often and keeps together a pair that barely moves together, so the clean-looking diagram maximizes cross-boundary ripple. The capability cut -- a Checkout service owning pricing-at-checkout and the checkout flow -- keeps the hot pair on one side and leaves a thin seam."
```

```quiz
id: fb-conway
question: "What does Conway's law add to a decomposition decision?"
options:
  - text: "The software's structure comes to mirror the team communication structure, so a boundary you want in the code usually has to exist in the org chart first"
    correct: true
  - text: "Teams should be reorganized after the architecture is finalized, never before"
    correct: false
  - text: "It proves that any decomposition works as long as the teams are large enough"
    correct: false
  - text: "It is about network latency between services, not about teams"
    correct: false
explain: "Conway observed that a system ends up shaped like the communication paths of the organization that built it. If two components are owned by two teams who meet to coordinate changes, a hard boundary grows between them whether or not one belongs there. The inverse Conway maneuver uses this on purpose: put the boundary in the org first, and the software will grow it. Boundaries you draw but do not staff do not hold."
```

## Practice

```task
id: xb-score-a-boundary
title: "Score a proposed boundary with co-change"
goal: |
  Work in `/home/learner/lab/boundaries/score`. The setup has written `changelog.txt`, where each
  line is one feature and the components it touched.

  A team proposes a noun-based split: a Pricing service owning `pricing` and `catalog`, and an Orders
  service owning `cart`, `checkout` and `shipping`. You will measure whether the seam between
  `pricing` and `checkout` -- which this split separates -- is a good place to cut.

  Write three files:

  1. `cut.txt`: one line, the number of features that touched both `pricing` and `checkout` (the
     co-change across the proposed boundary).
  2. `kept.txt`: one line, the number of features that touched both `pricing` and `catalog` (a pair
     the split keeps together in the Pricing service).
  3. `verdict.txt`: one line, exactly `bad-cut` if the across-boundary count is greater than the
     kept-together count, or `good-cut` otherwise.

  Count a pair by the number of changelog lines that mention both component names.
folder: /home/learner/lab/boundaries/score
setup: |
  mkdir -p /home/learner/lab/boundaries/score
  rm -f /home/learner/lab/boundaries/score/*.txt
  cat > /home/learner/lab/boundaries/score/changelog.txt <<'EOF'
  loyalty-discount: pricing checkout cart
  tax-by-region: pricing checkout
  promo-code: pricing checkout cart
  tiered-pricing: pricing checkout
  seasonal-sale: pricing catalog
  product-reviews: catalog
  gift-wrapping: cart checkout shipping
  address-validation: checkout shipping
  express-shipping: shipping checkout
  order-confirmation-email: checkout notifications
  EOF
hints:
  - "A pair co-changes on a line if the line contains both names; grep -c with an alternation that matches either order counts those lines."
  - "pricing and checkout: grep -c 'pricing.*checkout\\|checkout.*pricing' changelog.txt"
  - "For the verdict, compare the two counts with a shell test and echo the right word."
checks:
  - name: "The across-boundary pair co-changes four times"
    run: cd /home/learner/lab/boundaries/score && test -s cut.txt && cat cut.txt
    expect: "4"
  - name: "The kept-together pair co-changes once"
    run: cd /home/learner/lab/boundaries/score && test -s kept.txt && cat kept.txt
    expect: "1"
  - name: "The verdict calls it a bad cut"
    run: cd /home/learner/lab/boundaries/score && test -s verdict.txt && cat verdict.txt
    expect: "bad-cut"
solution: |
  cd /home/learner/lab/boundaries/score
  grep -c 'pricing.*checkout\|checkout.*pricing' changelog.txt > cut.txt
  grep -c 'pricing.*catalog\|catalog.*pricing' changelog.txt > kept.txt
  CUT=$(cat cut.txt); KEPT=$(cat kept.txt)
  if [ "$CUT" -gt "$KEPT" ]; then echo bad-cut > verdict.txt; else echo good-cut > verdict.txt; fi
```

The measurement does not make the decision for you -- a rarely-crossed seam can still be worth a
service for an independent-scaling or team-ownership reason the log cannot see. But it stops you from
drawing the one boundary the history is screaming against, and that alone is worth the five minutes
it takes. The next lesson puts two services on either side of a seam and watches a change ripple
across it in real time.
