---
id: error-budgets
title: "Error budgets"
summary: "An SLO of 99.9% is not only a promise to be good, it is permission to be bad the other 0.1% of the time. That permission is the error budget, and it is the most useful idea in the whole module. This lesson turns an SLO into a concrete budget -- allowed bad events and allowed minutes of downtime over a window -- builds the table of nines so you can feel how fast the budget shrinks as the target tightens, and spends the budget against two incidents to watch it deplete and then go negative. The budget is a shared currency between shipping features and keeping the lights on, and the policy that governs it is what stops reliability and velocity from being a fight."
minutes: 28
objectives:
  - "Turn an SLO into an error budget: the allowed fraction, the allowed bad events, and the allowed downtime over a window"
  - "Build the table of nines and explain why each added nine cuts the budget by roughly ten"
  - "Spend a budget against incidents and compute consumed, remaining and the point it goes negative"
  - "Explain the error budget as a shared currency that aligns feature velocity with reliability, and the freeze policy it implies"
  - "Say why a 100% target leaves zero budget and makes shipping impossible"
sources:
  - title: "Site Reliability Engineering -- Embracing Risk"
    url: https://sre.google/sre-book/embracing-risk/
  - title: "The Site Reliability Workbook -- Implementing SLOs"
    url: https://sre.google/workbook/implementing-slos/
resources:
  - title: "Site Reliability Engineering -- Service Level Objectives"
    url: https://sre.google/sre-book/service-level-objectives/
    kind: reference
  - title: "Error Budget Policies (The Site Reliability Workbook, Appendix)"
    url: https://sre.google/workbook/error-budget-policy/
    kind: guide
    note: "A worked example of what an organisation agrees to do when the budget is spent."
---

The last lesson ended on a deliberately provocative claim: do not aim for 100%, and the gap below it
is a thing you spend. This lesson is about that gap. It has a name -- the **error budget** -- and once
you see a reliability target as a budget rather than a wish, most of the arguments about whether to
ship a risky change or slow down and shore things up answer themselves.

Start from the SLO. If the objective is that 99.9% of valid events are good, then by simple
arithmetic you are *permitted* to let 0.1% of them be bad:

```
error budget = 1 - SLO
```

That 0.1% is not a failure you are apologising for. It is a resource you have been granted, to spend on
the things that make a service good but risk making it briefly worse: deploys, migrations, experiments,
load tests, dependency upgrades, the occasional bold refactor. A service that never spends its error
budget is not admirably reliable, it is *too conservative* -- it is buying reliability the users cannot
feel at the cost of changes they would have valued.

## From a percentage to a number you can spend

A fraction is abstract. Make it concrete by multiplying it by the thing you are counting. Over a
30-day window there are a fixed number of minutes, and a fixed number of requests, and the budget is a
slice of each.

```console runnable
$ mkdir -p ~/lab/slo/budget && cd ~/lab/slo/budget
$ awk 'BEGIN{slo=99.9; win_min=30*24*60; frac=(100-slo)/100; printf "budget fraction = %.4f\n", frac; printf "window = %d min\n", win_min; printf "allowed downtime = %.1f min\n", win_min*frac}'
budget fraction = 0.0010
window = 43200 min
allowed downtime = 43.2 min
```

Forty-three minutes. That is the whole permission a 99.9% service has to be fully down across a month,
and it has to cover every deploy blip, every dependency outage, every bad config push, added together.
If you also know your request volume, the budget is a count of bad requests you can absorb -- which is
the number that matters when the failure is not total downtime but a slice of requests erroring:

```console runnable
$ awk 'BEGIN{reqs=1000000; frac=0.001; printf "allowed bad requests = %d of %d\n", reqs*frac, reqs}'
allowed bad requests = 1000 of 1000000
```

A thousand failed requests out of a million. Spend them wisely.

## The table of nines

The reason "just add a nine" is such an expensive request becomes visceral when you put the budgets
side by side. Each nine divides the allowed downtime by ten:

```console runnable
$ awk 'BEGIN{win=30*24*60; split("99 99.9 99.99 99.999",a," "); for(i=1;i<=4;i++){frac=(100-a[i])/100; printf "%-8s  %8.3f min/month  (%.0f sec)\n", a[i]"%", win*frac, win*frac*60}}'
99%        432.000 min/month  (25920 sec)
99.9%       43.200 min/month  (2592 sec)
99.99%       4.320 min/month  (259 sec)
99.999%      0.432 min/month  (26 sec)
```

Read down that column slowly. Two nines gives you seven hours a month to play with. Three nines gives
you forty-three minutes. Four nines gives you four minutes -- you cannot do a careful rolling deploy of
a large fleet inside four minutes of total budget, which is why four-nines services have to make deploys
themselves essentially risk-free rather than spend budget on them. Five nines gives you twenty-six
seconds a month, which is less time than a single process takes to restart. Each nine is not a little
more reliable; it is a tenfold cut in your freedom to change anything.

```mermaid
flowchart LR
  A["99%<br/>432 min"] -->|add a nine| B["99.9%<br/>43 min"]
  B -->|add a nine| C["99.99%<br/>4.3 min"]
  C -->|add a nine| D["99.999%<br/>26 sec"]
  D -->|add a nine| E["100%<br/>0 -- cannot ship"]
```

And the end of that road is the point from the last lesson, now with a mechanism behind it: 100%
reliability means a budget of exactly zero, which means no deploy, no experiment, no tolerated
dependency failure is ever allowed. A zero budget does not make you maximally reliable; it makes you
unable to improve, which over any real timescale makes you *less* reliable, because the world changes
underneath a service that cannot change with it.

## Spending the budget

Watch the budget work across a month. Start with the 99.9% service: 43.2 minutes of downtime budget.
A deploy goes wrong and the service is hard-down for 20 minutes before rollback. Spend it:

```console runnable
$ awk 'BEGIN{budget=43.2; spent=20; rem=budget-spent; printf "consumed = %.1f%% of budget\n", 100*spent/budget; printf "remaining = %.1f min\n", rem; print (rem>0)?"status: budget remains, keep shipping":"status: budget exhausted, freeze"}'
consumed = 46.3% of budget
remaining = 23.2 min
status: budget remains, keep shipping
```

Nearly half the month's budget gone in one incident, but 23 minutes remain, so the service is still in
the black. The team keeps shipping -- that is the whole point of having a budget rather than a vague
sense of unease: the number says you have room, so you use it.

Then, two weeks later, a dependency outage takes the service down for another 30 minutes. Cumulative
spend is now 50 minutes against a 43.2-minute budget:

```console runnable
$ awk 'BEGIN{budget=43.2; spent=20+30; rem=budget-spent; printf "consumed = %.1f%% of budget\n", 100*spent/budget; printf "remaining = %.1f min\n", rem; print (rem>0)?"status: budget remains, keep shipping":"status: budget EXHAUSTED, freeze risky changes"}'
consumed = 115.7% of budget
remaining = -6.8 min
status: budget EXHAUSTED, freeze risky changes
```

The budget is negative. The SLO is missed for the window. Now the budget earns its keep as a *policy
trigger*, not just a dashboard: the agreement is that when the budget is exhausted, risky changes stop
and the team's effort shifts to reliability until the window rolls over and the budget refills, or
until enough reliability work has been done to buy some back.

```mermaid
stateDiagram-v2
  [*] --> Healthy
  Healthy --> Spending: incident / deploy<br/>consumes budget
  Spending --> Healthy: budget remains,<br/>keep shipping
  Spending --> Exhausted: cumulative spend<br/>exceeds budget
  Exhausted --> Frozen: policy: stop risky<br/>changes, fix reliability
  Frozen --> Healthy: window rolls over,<br/>budget refills
```

## The budget is a currency, and that is the real point

Everything above is arithmetic. The reason error budgets changed how reliability is run is political,
not mathematical. In most organisations the team shipping features and the team keeping the service up
are in a permanent tug of war: the first wants to move faster, the second wants to freeze everything.
Each side thinks the other is reckless or obstructionist, and the argument has no resolution because
the two are measuring different things and neither can prove the other wrong.

The error budget ends the argument by giving both sides the same number. While the budget is healthy,
velocity wins by default: ship, experiment, take the risk, because the data says there is room. When
the budget is spent, reliability wins by default: freeze, stabilise, pay down the risk, because the
data says there is none. Nobody has to win the argument because the budget already decided, and it
decided from the users' actual experience rather than from either team's instincts. The reliability
team stops being the department of no, and the feature team stops treating every slowdown as a power
grab, because both are now arguing with a meter instead of with each other.

That is why the budget has to be agreed *in advance*, as a written policy -- what happens at 50% spent,
what happens at 100%, who can approve an exception, how the freeze lifts. Deciding the consequences
mid-incident, when one side is angry and the other is exhausted, is exactly when the number stops being
trusted. The policy is the contract that makes the currency worth anything.

```quiz
id: eb-definition
question: "A service has an SLO of 99.95%. What is its error budget over a 30-day window, in minutes of allowed downtime?"
options:
  - text: "About 21.6 minutes: the budget fraction is 1 - 0.9995 = 0.0005, times 43200 minutes in the window"
    correct: true
  - text: "About 43.2 minutes, the same as any three- or four-nines service"
    correct: false
  - text: "Zero, because 99.95% rounds to 100% for budgeting purposes"
    correct: false
  - text: "About 216 minutes: the budget is 0.5% of the window"
    correct: false
explain: "The error budget is one minus the SLO, as a fraction, multiplied by the window. 1 - 0.9995 = 0.0005, and 0.0005 times 43200 minutes is 21.6 minutes. It sits exactly halfway between the 99.9% budget (43.2 min) and the 99.99% budget (4.32 min) on the table of nines, which is what you would expect for a target halfway between them in nines."
```

```quiz
id: eb-table-of-nines
question: "Why does adding one nine to an availability target -- say from 99.9% to 99.99% -- cut the error budget by roughly a factor of ten?"
options:
  - text: "The budget is 1 minus the target, and each added nine makes the '1 minus' quantity ten times smaller, so the allowed downtime drops from tens of minutes to minutes to seconds"
    correct: true
  - text: "The budget scales with the square of the number of nines, so the drop is actually closer to a factor of a hundred"
    correct: false
  - text: "Adding a nine doubles the window length, which halves the budget per unit time"
    correct: false
  - text: "It does not; the budget stays roughly constant and only the measurement precision changes"
    correct: false
explain: "99.9% leaves a budget fraction of 0.001; 99.99% leaves 0.0001; 99.999% leaves 0.00001. Each nine makes the complement ten times smaller, so over a fixed window the allowed downtime falls by ten each time: 43 minutes, then 4 minutes, then 26 seconds. That tenfold cut in freedom to change anything is why each nine costs roughly an order of magnitude more effort and why four- and five-nines services must make change itself nearly free rather than spend budget on it."
```

```quiz
id: eb-exhausted
question: "A 99.9% service (43.2 min monthly budget) has already spent 50 minutes of downtime this window. Under a standard error budget policy, what happens next?"
options:
  - text: "The budget is negative and the SLO is missed, so risky changes are frozen and effort shifts to reliability until the window rolls over or enough is paid back"
    correct: true
  - text: "Nothing changes until the window ends; the budget is only reported retrospectively"
    correct: false
  - text: "The window immediately resets and the budget refills, because you cannot spend more than you have"
    correct: false
  - text: "The service must be taken down until the next window to stop accruing more errors"
    correct: false
explain: "The point of the budget is that exhausting it triggers a pre-agreed policy, not a debate. Spending 50 minutes against a 43.2-minute budget puts you over by nearly 7 minutes, the SLO is missed, and the agreement is that risky changes stop and the team invests in reliability until the rolling window refills the budget or reliability work buys some back. Taking the service down would spend yet more budget; the window does not reset early just because you overspent."
```

```quiz
id: eb-currency
question: "What problem does framing reliability as an error budget actually solve inside an organisation?"
options:
  - text: "It gives the feature team and the reliability team one shared number, so velocity wins by default while the budget is healthy and reliability wins by default when it is spent -- ending the tug of war with data instead of opinions"
    correct: true
  - text: "It eliminates outages, because a team with a budget never ships anything risky"
    correct: false
  - text: "It replaces the SLA, so the organisation no longer needs a contract with customers"
    correct: false
  - text: "It lets the reliability team veto any deploy at any time, which is why developers dislike it"
    correct: false
explain: "The budget's real value is political. Without it, the people shipping features and the people keeping the service up are in a permanent, unresolvable argument because they measure different things. The budget gives both the same number, derived from the users' experience: healthy budget means ship, spent budget means stabilise, and neither side has to win the argument because the meter already decided. It does not eliminate outages or replace the SLA, and it is the opposite of an arbitrary veto -- it is a rule agreed in advance."
```

## Practice

```task
id: xslo-spend-the-budget
title: "Turn an SLO into a budget and spend it"
goal: |
  Work in `/home/learner/lab/slo/budget-lab`. There is no service to run here -- this is the budget
  arithmetic that governs one. Use a 30-day window, which is `43200` minutes.

  Compute and capture, all with `awk` and `cap`:

  1. `cap budget slo999_min=<m> slo99_min=<m> slo9999_min=<m>` -- the allowed downtime in minutes for
     SLOs of 99.9%, 99% and 99.99%, each to one decimal place. (The budget fraction is `(100-slo)/100`;
     multiply by the window.)
  2. `cap spend1 remaining_min=<m> freeze=<true|false>` -- after a single 20-minute incident against
     the 99.9% budget: the remaining minutes (to one decimal) and whether the policy freezes risky
     changes (freeze is true only when remaining is at or below zero).
  3. `cap spend2 remaining_min=<m> freeze=<true|false>` -- after a second, 30-minute incident in the
     same window (so 50 minutes spent in total against the 99.9% budget): remaining and freeze.

  The 99.9% budget is 43.2 minutes, so the first incident leaves you in the black and the second puts
  you under.
folder: /home/learner/lab/slo/budget-lab
setup: |
  mkdir -p /home/learner/lab/slo/budget-lab
  cd /home/learner/lab/slo/budget-lab
  : > /tmp/evidence.jsonl
hints:
  - "Allowed downtime for an SLO: awk -v slo=99.9 'BEGIN{printf \"%.1f\", 43200*(100-slo)/100}' gives 43.2."
  - "Remaining is budget minus cumulative spend; the second incident is 20+30 = 50 minutes total, not 30."
  - "Freeze when remaining is at or below zero: awk -v r=\"$rem\" 'BEGIN{print (r<=0)?\"true\":\"false\"}'."
checks:
  - name: "The three budgets match the table of nines"
    run: assert-evidence budget --where slo999_min=43.2 >/dev/null 2>&1 && assert-evidence budget --where slo99_min=432.0 >/dev/null 2>&1 && assert-evidence budget --where slo9999_min=4.3 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "After one 20-minute incident the budget remains and nothing freezes"
    run: assert-evidence spend1 --where remaining_min=23.2 >/dev/null 2>&1 && assert-evidence spend1 --where freeze=false >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "After 50 minutes spent the budget is negative and the policy freezes"
    run: assert-evidence spend2 --where remaining_min=-6.8 >/dev/null 2>&1 && assert-evidence spend2 --where freeze=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
solution: |
  cd /home/learner/lab/slo/budget-lab
  win=43200
  b999=$(awk -v w=$win 'BEGIN{printf "%.1f", w*(100-99.9)/100}')
  b99=$(awk -v w=$win 'BEGIN{printf "%.1f", w*(100-99)/100}')
  b9999=$(awk -v w=$win 'BEGIN{printf "%.1f", w*(100-99.99)/100}')
  cap budget slo999_min="$b999" slo99_min="$b99" slo9999_min="$b9999" >/dev/null 2>&1
  rem1=$(awk -v b="$b999" 'BEGIN{printf "%.1f", b-20}')
  frz1=$(awk -v r="$rem1" 'BEGIN{print (r<=0)?"true":"false"}')
  cap spend1 remaining_min="$rem1" freeze="$frz1" >/dev/null 2>&1
  rem2=$(awk -v b="$b999" 'BEGIN{printf "%.1f", b-(20+30)}')
  frz2=$(awk -v r="$rem2" 'BEGIN{print (r<=0)?"true":"false"}')
  cap spend2 remaining_min="$rem2" freeze="$frz2" >/dev/null 2>&1
```

## What to carry away

The error budget is one minus the SLO, made concrete by multiplying it against a window: a fixed number
of allowed bad events and allowed minutes of downtime that you are free to spend on change. The table of
nines shows why each nine is a tenfold cut in that freedom, and why 100% -- a zero budget -- is not a
goal but a trap. Spending the budget across incidents shows it deplete and go negative, at which point it
stops being a dashboard and becomes a policy trigger. And the reason any of this matters is that the
budget is a shared currency: it lets a feature team and a reliability team settle the velocity-versus
stability fight with the same number, agreed in advance, drawn from the users' real experience. The next
lesson takes the *rate* at which that budget drains and turns it into the only alert worth waking up for.
