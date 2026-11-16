---
id: alerting-on-slos
title: "Alerting on SLOs"
summary: "Most alerting is noise: a threshold on a raw metric fires at 3am for a blip that fixed itself, trains everyone to ignore the pager, and still misses the slow bleed that quietly burns a month's budget. The fix is to alert on the rate you are spending the error budget -- the burn rate -- because that is the one quantity that is directly proportional to user harm and to how long you have before the SLO is missed. This lesson derives the burn rate, builds the multi-window multi-burn-rate alerts from the SRE workbook so a fast outage pages and a slow regression files a ticket, and runs three scenarios through the policy to watch it page on a real outage, stay silent on a healthy service, and catch a slow regression a static threshold would have paged on at the wrong severity."
minutes: 32
objectives:
  - "Define the error budget burn rate and show a burn rate of 1 exactly exhausts the budget over the SLO window"
  - "Derive the burn-rate threshold for 'consume X% of the budget in H hours' and build the canonical page and ticket thresholds"
  - "Explain why a multi-window multi-burn-rate alert is both responsive and precise, and resets quickly"
  - "Classify scenarios into page, ticket or silence, and show burn-rate alerting catch a slow regression at the right severity"
  - "Say why alerting on raw error rate or a static threshold is both too noisy and too blind"
sources:
  - title: "The Site Reliability Workbook -- Alerting on SLOs"
    url: https://sre.google/workbook/alerting-on-slos/
  - title: "Site Reliability Engineering -- Monitoring Distributed Systems"
    url: https://sre.google/sre-book/monitoring-distributed-systems/
resources:
  - title: "The Site Reliability Workbook -- Implementing SLOs"
    url: https://sre.google/workbook/implementing-slos/
    kind: reference
  - title: "My Philosophy on Alerting (Rob Ewaschuk)"
    url: https://docs.google.com/document/d/199PqyG3UsyXlwieHaqbGiWVa8eMWi8zzAn0YfcApr8Q/edit
    kind: article
    note: "The memo that argued alerts should page on symptoms users feel, not on causes, and seeded the burn-rate approach."
---

You now have an SLI, an SLO, and a budget. The last question is the one that wakes you up: when should
a human be paged? Get this wrong in the loud direction and the pager fires constantly, everyone learns
to swipe it away, and a real outage dies in the noise. Get it wrong in the quiet direction and a slow
leak drains the whole month's budget while every alert stays green. Both failures are common, and both
come from alerting on the wrong quantity.

The naive approach alerts on a raw threshold: "page if the error rate exceeds 1%." Think about what
that actually does. A one-second blip to 5% fires the page and then clears itself before you have
opened the laptop -- noise. Meanwhile a steady 0.5% error rate, below the threshold, never pages at
all, even though at 0.5% against a 99.9% service you are burning budget five times faster than you can
afford and will miss the SLO well before the month is out -- a blind spot. The threshold is both too
sensitive to transients and too insensitive to slow bleeds, because error rate at an instant is simply
not the thing you care about. What you care about is the budget, and specifically how fast it is
draining.

## The burn rate

The **burn rate** is how fast you are spending the error budget, expressed as a multiple of the rate
that would exactly use it up over the SLO window. The definition falls straight out of the budget:

```
burn rate = observed error ratio / budget fraction
```

For a 99.9% SLO the budget fraction is 0.001, so an observed error ratio of 0.001 (0.1%) is a burn
rate of exactly 1. A burn rate of 1 means you are draining the budget at precisely the pace that uses
all of it, and no more, over the whole 30-day window -- sustainable, if unexciting. A burn rate of 2
means you will exhaust a 30-day budget in 15 days. A burn rate of 100 means you will exhaust it in
about seven hours.

```console runnable
$ awk 'BEGIN{slo=99.9; bf=(100-slo)/100; split("0.0005 0.001 0.002 0.01 0.10",v," "); for(i=1;i<=5;i++){er=v[i]; printf "error %.4f  -> burn %6.1f  -> budget gone in %7.1f h\n", er, er/bf, 720/(er/bf)}}'
error 0.0005  -> burn    0.5  -> budget gone in  1440.0 h
error 0.0010  -> burn    1.0  -> budget gone in   720.0 h
error 0.0020  -> burn    2.0  -> budget gone in   360.0 h
error 0.0100  -> burn   10.0  -> budget gone in    72.0 h
error 0.1000  -> burn  100.0  -> budget gone in     7.2 h
```

That last column is the whole reason burn rate is the right thing to alert on: it is directly "how
long until I am out of budget," which is exactly how urgent the problem is. A 0.5% error rate that a
1% static threshold ignored turns out to drain the budget in 1440 hours -- faster than the 720-hour
window, so it *will* miss the SLO, just slowly. Burn rate sees it; the threshold did not.

## Turning a burn rate into an alert

A burn rate alone is not an alert; you need a threshold and a window. The clean way to choose both is
to decide how much of the budget you are willing to let a single alert-worth of trouble consume before
someone looks. "I will tolerate spending 2% of the month's budget in one hour" is a sentence a team can
reason about, and it converts to a burn-rate threshold directly:

```
burn threshold = (budget fraction to spend) / (window length / SLO window length)
```

Over a 30-day (720-hour) window, "2% of the budget in 1 hour" is a burn rate of `0.02 x 720 / 1 =
14.4`. The workbook's canonical three alerts come straight out of this, trading severity against
window length:

```console runnable
$ awk 'BEGIN{win=720; printf "%-18s burn >= %5.1f  %s\n", "2% in 1h", 0.02*win/1, "PAGE (fast burn)"; printf "%-18s burn >= %5.1f  %s\n", "5% in 6h", 0.05*win/6, "PAGE (slower burn)"; printf "%-18s burn >= %5.1f  %s\n", "10% in 3d (72h)", 0.10*win/72, "TICKET (slow burn)"}'
2% in 1h           burn >=  14.4  PAGE (fast burn)
5% in 6h           burn >=   6.0  PAGE (slower burn)
10% in 3d (72h)    burn >=   1.0  TICKET (slow burn)
```

Read those as a ladder. A burn of 14.4 is a fire -- at that rate you lose 2% of the month in an hour,
so a human needs to look *now*: page. A burn of 6 is slower but still serious -- 5% in six hours -- and
also pages, which catches a sustained degradation that never spikes high enough to trip the 14.4 rule.
A burn of 1 over three days is not an emergency, but it is still eating the budget faster than the
window can refill it, so it files a ticket for someone to pick up in business hours rather than
shattering anyone's sleep.

## Why two windows, not one

There is a subtlety that the single-window version of these alerts gets wrong, and it is worth the
extra machinery. If you page on "burn >= 14.4 over the last hour," a brief, genuine spike -- say
30 seconds at 50% errors -- can keep the one-hour average above 14.4 for a while, pointlessly, long
after the incident is over, because the hour-long window remembers the spike. And the reverse: a
one-hour window is slow to *fire*, because a sudden total outage takes time to drag the hour-long
average up to the threshold.

The fix is the **multi-window** alert: require a long window *and* a short window to both be over the
threshold. The long window (1 hour) gives precision -- it ignores a two-second blip that the short
window alone would page on. The short window (5 minutes) gives both speed and a fast reset -- it
crosses the threshold quickly when an outage starts, and drops back below it quickly when the outage
ends, so the page clears promptly instead of lingering on stale data.

```mermaid
flowchart TB
  M[Measure error ratio<br/>per window] --> B[burn = ratio / 0.001]
  B --> F{burn >= 14.4<br/>on 1h AND 5m?}
  F -->|yes| P1[PAGE: fast burn]
  F -->|no| S{burn >= 6<br/>on 6h AND 30m?}
  S -->|yes| P2[PAGE: slow burn]
  S -->|no| T{burn >= 1<br/>on 3d AND 6h?}
  T -->|yes| TK[TICKET: budget bleed]
  T -->|no| OK[No alert]
```

Each severity gets its own long and short window: the 14.4 page pairs a 1-hour long window with a
5-minute short one, the 6.0 page pairs 6 hours with 30 minutes, and the ticket pairs 3 days with
6 hours. The pattern is always the same -- the long window decides whether the problem is real, the
short window decides whether it is still happening.

## Running the policy

Put three realities through the ladder. First, a sudden outage: a bad deploy sends the error ratio to
10% and it stays there. Over both the 1-hour and the 5-minute windows the ratio is 0.10, a burn rate of
100, far past 14.4 on both windows:

```console runnable
$ awk 'BEGIN{bf=0.001; er=0.10; burn=er/bf; printf "burn=%.1f -> page=%s\n", burn, (burn>=14.4)?"true":"false"}'
burn=100.0 -> page=true
```

Second, a healthy service ticking along at 0.05% errors. Burn rate 0.5, under every threshold on the
ladder -- no page, no ticket, silence, which is exactly what a healthy service should produce:

```console runnable
$ awk 'BEGIN{bf=0.001; er=0.0005; burn=er/bf; printf "burn=%.1f -> page=%s ticket=%s\n", burn, (burn>=14.4)?"true":"false", (burn>=1)?"true":"false"}'
burn=0.5 -> page=false ticket=false
```

Third, the one that matters: a slow regression. A dependency upgrade quietly raised the error ratio to
0.12% and left it there. That is only just above the 0.1% budget line, so burn rate is 1.2 -- nowhere
near the 14.4 page threshold, so nobody gets woken up, but over the 3-day window it is above 1, so it
files a ticket:

```console runnable
$ awk 'BEGIN{bf=0.001; er=0.0012; burn=er/bf; printf "burn=%.1f -> page=%s ticket=%s\n", burn, (burn>=14.4)?"true":"false", (burn>=1)?"true":"false"}'
burn=1.2 -> page=false ticket=true
```

Compare that to the static threshold. "Page if error rate > 0.1%" would have fired a *page* for this
0.12% regression -- a 3am wake-up for something that is not an emergency and could wait until morning.
"Page if error rate > 1%" would have ignored it entirely and let it bleed the budget for days. The
burn-rate ladder does the thing both static thresholds got wrong: it recognises the regression as real
(it is above burn 1) and routes it to the right severity (a ticket, not a page), because it is
measuring the budget impact, not the raw rate.

```quiz
id: as-burn-definition
question: "A service has a 99.9% SLO. Its measured error ratio over the last hour is 0.4%. What is the burn rate, and what does it mean?"
options:
  - text: "Burn rate 4: the error ratio 0.004 divided by the budget fraction 0.001, meaning it is draining the 30-day budget four times faster than sustainable, exhausting it in about 7.5 days"
    correct: true
  - text: "Burn rate 0.4, because the burn rate is just the error percentage"
    correct: false
  - text: "Burn rate 0.004, the raw error ratio, which is below 1 so there is nothing to worry about"
    correct: false
  - text: "Burn rate 400, because you multiply the error ratio by the window in hours"
    correct: false
explain: "Burn rate is the observed error ratio divided by the budget fraction (1 minus the SLO). Here 0.004 / 0.001 = 4. A burn rate of 1 would consume the whole budget over the 30-day window exactly; a burn rate of 4 consumes it four times as fast, in roughly 720/4 = 180 hours, about 7.5 days. The burn rate is the quantity proportional to user harm and to how long you have, which is why you alert on it rather than on the raw error rate."
```

```quiz
id: as-threshold-derivation
question: "Over a 30-day (720-hour) window, you want an alert for 'we are on track to burn 5% of the budget in 6 hours.' What burn-rate threshold is that?"
options:
  - text: "6.0: the fraction 0.05 times the ratio of the SLO window to the alert window, 720/6, which is 0.05 x 120"
    correct: true
  - text: "0.05, the budget fraction itself, because the window cancels out"
    correct: false
  - text: "36.0: 5% times 720 divided by 1 hour"
    correct: false
  - text: "0.5, because 5% of the budget is half of the 10% ticket threshold"
    correct: false
explain: "The threshold is (budget fraction to spend) divided by (alert window / SLO window): 0.05 / (6/720) = 0.05 x 120 = 6.0. This is the workbook's slower page: a sustained degradation that burns 5% of the month in six hours. It pairs a 6-hour long window with a 30-minute short window and catches problems that never spike high enough to trip the 14.4 rule but are clearly eating the budget."
```

```quiz
id: as-multiwindow
question: "Why do the burn-rate page alerts require both a long window (say 1 hour) and a short window (say 5 minutes) to be over the threshold, instead of just the long window?"
options:
  - text: "The long window gives precision -- it ignores brief blips -- while the short window gives speed to fire and, crucially, a fast reset so the page clears promptly once the incident ends instead of lingering on stale data"
    correct: true
  - text: "The two windows are averaged together to reduce measurement noise in the error ratio"
    correct: false
  - text: "The short window is only a backup in case the long-window metric fails to scrape"
    correct: false
  - text: "Using two windows halves the number of alerts by requiring the operator to acknowledge both"
    correct: false
explain: "A single long window is slow to fire on a sudden outage and, worse, slow to recover: after a brief spike it keeps the average above the threshold long after the incident is over, so the page lingers. Adding the short window as a required condition means the alert fires only while the problem is actually still happening and clears quickly when it stops. The long window still provides precision by refusing to page on a two-second blip. Long window: is it real; short window: is it still happening."
```

```quiz
id: as-regression
question: "A dependency upgrade raises a 99.9% service's error ratio to a steady 0.12%. How does burn-rate alerting handle it, and why is that better than a static threshold?"
options:
  - text: "Burn rate is 1.2 -- below the 14.4 page threshold so no one is woken, but above 1 over the 3-day window so it files a ticket; a static 0.1% threshold would have paged at 3am, and a 1% threshold would have missed it entirely"
    correct: true
  - text: "Burn rate is 1.2, which is above 1, so it pages immediately like any other burn over 1"
    correct: false
  - text: "Burn rate is below 1, so burn-rate alerting ignores it, which is the correct behaviour for a small regression"
    correct: false
  - text: "Burn-rate alerting cannot detect a steady low error rate; only a static threshold can"
    correct: false
explain: "At 0.12% against a 0.1% budget the burn rate is 1.2 -- a real problem, because it is eating the budget faster than the window refills it, but not an emergency. The ladder routes it to a ticket for business hours rather than a page. A static 0.1% threshold would have paged for something non-urgent (noise that trains people to ignore the pager), and a static 1% threshold would have let it bleed for days (a blind spot). Measuring budget impact rather than raw rate gets both the detection and the severity right."
```

## Practice

```task
id: xslo-burn-rate-ladder
title: "Classify three scenarios on the burn-rate ladder"
goal: |
  Work in `/home/learner/lab/slo/alert`. There is no service here -- you are running measured error
  ratios through the alerting policy for a 99.9% SLO, so the budget fraction is `0.001`.

  The policy ladder is: page if burn >= 14.4 (fast) or burn >= 6 (slower); otherwise file a ticket if
  burn >= 1; otherwise no alert. Compute `burn = error_ratio / 0.001` for each scenario, to one decimal
  place, and capture the classification:

  1. Sudden outage, error ratio `0.10`. Capture `cap outage rate=<b> page=<true|false>`.
  2. Healthy service, error ratio `0.0005`. Capture
     `cap healthy rate=<b> page=<true|false> ticket=<true|false>`.
  3. Slow regression, error ratio `0.0012`. Capture
     `cap regression rate=<b> page=<true|false> ticket=<true|false>`.

  The outage pages, the healthy service is silent, and the regression files a ticket without paging --
  the behaviour a static threshold cannot get right at both ends.
folder: /home/learner/lab/slo/alert
setup: |
  mkdir -p /home/learner/lab/slo/alert
  cd /home/learner/lab/slo/alert
  : > /tmp/evidence.jsonl
hints:
  - "Burn rate: awk -v er=0.10 'BEGIN{printf \"%.1f\", er/0.001}' gives 100.0."
  - "Page when burn is at or above 14.4 or at or above 6: awk -v b=\"$burn\" 'BEGIN{print (b>=14.4 || b>=6)?\"true\":\"false\"}'."
  - "Ticket when not paging and burn is at or above 1; for the healthy case burn 0.5 is below 1, so ticket is false."
checks:
  - name: "The sudden outage pages at burn 100"
    run: assert-evidence outage --where rate=100.0 >/dev/null 2>&1 && assert-evidence outage --where page=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "The healthy service at burn 0.5 is silent"
    run: assert-evidence healthy --where rate=0.5 >/dev/null 2>&1 && assert-evidence healthy --where page=false >/dev/null 2>&1 && assert-evidence healthy --where ticket=false >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "The slow regression at burn 1.2 files a ticket without paging"
    run: assert-evidence regression --where rate=1.2 >/dev/null 2>&1 && assert-evidence regression --where page=false >/dev/null 2>&1 && assert-evidence regression --where ticket=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
solution: |
  cd /home/learner/lab/slo/alert
  classify() {
    er="$1"
    burn=$(awk -v e="$er" 'BEGIN{printf "%.1f", e/0.001}')
    page=$(awk -v b="$burn" 'BEGIN{print (b>=14.4 || b>=6)?"true":"false"}')
    ticket=$(awk -v b="$burn" -v p="$page" 'BEGIN{print (p=="false" && b>=1)?"true":"false"}')
    echo "$burn $page $ticket"
  }
  set -- $(classify 0.10);    cap outage rate="$1" page="$2" >/dev/null 2>&1
  set -- $(classify 0.0005);  cap healthy rate="$1" page="$2" ticket="$3" >/dev/null 2>&1
  set -- $(classify 0.0012);  cap regression rate="$1" page="$2" ticket="$3" >/dev/null 2>&1
```

## What to carry away

Alert on the burn rate, because it is the one quantity proportional to user harm and to how long you
have before the SLO is missed, and because it is the complement of the budget you spent the last two
lessons building. A burn rate of 1 exactly exhausts the budget over the window; the canonical ladder --
page at 14.4, page at 6, ticket at 1 -- comes straight from deciding how much budget you will let a
single alert's worth of trouble consume. Pair every threshold with a long window for precision and a
short window for speed and a fast reset. The payoff is that a real outage pages immediately, a healthy
service stays silent, and a slow regression lands as a ticket rather than a 3am page or a week-long
blind spot -- the two failures that a static threshold forces you to choose between, and that burn-rate
alerting refuses to.

```mistakes
- mistake: "Paging on a static threshold like 'error rate > 1%'"
  fix: "A static threshold is too sensitive to transient blips that clear before you reach the laptop, and too blind to a steady low error rate that quietly burns the whole budget below the line. Alert on burn rate -- error ratio over budget fraction -- which is proportional to budget impact, so a brief spike and a slow bleed are judged by how much they actually cost."
- mistake: "Using a single long window for a burn-rate page"
  fix: "A one-hour window is slow to fire on a sudden outage and, worse, keeps paging after a brief spike is over because the average still remembers it. Require a short window too -- for example 5 minutes alongside the hour -- so the alert fires fast and resets fast, while the long window still refuses to page on a two-second blip."
- mistake: "Setting one burn-rate threshold and calling it done"
  fix: "One threshold cannot separate a fire from a slow bleed. Use a ladder: a high burn (14.4) pages because the budget is gone in hours, a medium burn (6) pages because a sustained degradation is serious, and a low burn (1 over days) files a ticket because it is eating the budget but is not an emergency. Severity should match budget impact."
- mistake: "Treating any burn rate above zero as something to page on"
  fix: "A burn rate up to 1 is sustainable -- it spends the budget no faster than the window refills it, which is what the budget is for. Paging on every non-zero burn recreates the noise problem. Page only when the burn is fast enough to threaten the SLO soon; let the budget be spent at its sustainable rate without waking anyone."
```
