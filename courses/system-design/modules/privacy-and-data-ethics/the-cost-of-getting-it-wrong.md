---
id: the-cost-of-getting-it-wrong
title: "The cost of getting it wrong"
summary: "Privacy failures are not abstract. Each famous one traces back to a specific, defensible-sounding engineering decision that turned out to be wrong, and the harm fell on real people who never chose it. This lesson walks three documented harms -- the AOL search log release, the Netflix Prize de-anonymization, and the Strava heatmap -- and names the design decision behind each. Then you reproduce the mechanism at the heart of most of them, a linkage attack: you take a released dataset with the names stripped out, join it against a public dataset on a few quasi-identifiers, and re-identify a named person's private record, proving that removing names is not anonymization."
minutes: 30
objectives:
  - "Trace three documented privacy harms -- AOL, Netflix Prize, Strava -- each back to the specific design decision that caused it"
  - "Explain why stripping direct identifiers does not anonymize a dataset that keeps quasi-identifiers"
  - "Describe a linkage attack and why high-dimensional or sparse data is almost always re-identifiable"
  - "Reproduce a re-identification by joining a de-identified release with a public dataset on quasi-identifiers"
  - "Capture the re-identification as evidence and assert the invariant that the released record maps to exactly one named person"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Doing the Right Thing"
    url: https://dataintensive.net/
  - title: "Sweeney -- k-anonymity and the re-identification of de-identified data"
    url: https://dataprivacylab.org/dataprivacy/projects/kanonymity/index.html
resources:
  - title: "Narayanan and Shmatikov -- Robust De-anonymization of Large Sparse Datasets (Netflix Prize)"
    url: https://arxiv.org/abs/cs/0610105
    kind: reference
    note: "How the Netflix Prize dataset was de-anonymized by linking it to public IMDb ratings."
  - title: "A Face Is Exposed for AOL Searcher No. 4417749 (New York Times, 2006)"
    url: https://www.nytimes.com/2006/08/09/technology/09aol.html
    kind: article
  - title: "Fitness app Strava gives away location of secret US army bases (The Guardian, 2018)"
    url: https://www.theguardian.com/world/2018/jan/28/fitness-tracking-app-strava-gives-away-location-of-secret-us-army-bases
    kind: article
---

Every privacy disaster in this lesson began as a reasonable-sounding decision made by competent
engineers who believed they had protected people. That is the uncomfortable part, and the reason to
study them: nobody shipped these thinking "this will expose a stranger's medical history." They
thought they had anonymized the data, or aggregated it, or that an opt-out was enough. The gap
between what they believed and what was true is where the harm lived, and it fell on people who never
had a say.

## Three harms, three decisions

**AOL, 2006.** AOL released twenty million search queries from 650,000 users "for research,"
replacing each username with a random number. The design decision was that a pseudonymous ID is
anonymous. It is not: a person's own searches -- their name vanity-googled, their town, their
ailments, their neighbours -- identify them. Reporters re-identified searcher number 4417749 as a
specific 62-year-old widow in Georgia within days, from the content of her own queries. The decision
that caused it: *we replaced the identifier, so the data is anonymous.* The content was the
identifier.

**Netflix Prize, 2008.** Netflix released 100 million movie ratings from 500,000 subscribers,
usernames removed, to crowdsource a better recommender. The decision was that ratings without names
are anonymous. Two researchers, Narayanan and Shmatikov, showed that a handful of a person's ratings
-- a few obscure films, roughly when they watched them -- is almost unique, and they re-identified
subscribers by linking the "anonymous" ratings to public, named ratings on IMDb. The decision that
caused it: *high-dimensional per-person data can be anonymized by dropping the name.* Sparse,
high-dimensional data is a fingerprint; there is no name to drop that matters.

**Strava, 2018.** Strava published a global heatmap aggregating billions of users' exercise routes,
reasoning that an aggregate of everyone reveals no one. In dense cities that held. But on a remote
military base, the only people running are the soldiers, so the aggregate *was* the patrol routes and
the base perimeter, published to the world. The decision that caused it: *aggregation anonymizes.*
Aggregation only hides you in a crowd, and where the crowd is thin there is no hiding.

```mermaid
flowchart LR
  R["Released dataset<br/>names removed<br/>(zip, dob, sex, diagnosis)"] --> J{"Join on the<br/>quasi-identifiers"}
  P["Public dataset<br/>(name, zip, dob, sex)"] --> J
  J --> M["A unique match"]
  M --> ID["Name + private record<br/>re-identified"]
```

The thread through all three is the same error: treating the removal of a *direct* identifier as
anonymization, while leaving in place enough other attributes to pick a person out. Those other
attributes have a name.

## Quasi-identifiers and the linkage attack

A **quasi-identifier** is a field that is not an identifier on its own but becomes one in combination:
ZIP code, date of birth, sex. None of them names you. Together they very nearly do. Latanya Sweeney's
famous result is that roughly 87% of the US population is uniquely identified by the single
combination of 5-digit ZIP, full date of birth, and sex. Three innocuous columns, and almost everyone
is a row of one.

That is what makes a **linkage attack** work. You take a dataset someone released believing it
anonymous -- medical records with names stripped, say -- and you join it on the quasi-identifiers
against a dataset that *does* have names, like a public voter roll you can buy for a few dollars.
Wherever the quasi-identifier is unique, the join hands you a name attached to the private record.
Sweeney demonstrated exactly this by re-identifying the Massachusetts governor's medical record in a
"de-identified" release of state employee hospital visits, using nothing but a voter list.

You are about to do the same thing.

## Re-identify the record

Set up the two datasets. The `release.csv` is the "anonymized" medical release: names have been
stripped, which is the decision under test. It keeps the quasi-identifiers and the sensitive
diagnosis:

```console runnable
$ mkdir -p /tmp/reident && cd /tmp/reident
$ printf 'zip,dob,sex,diagnosis\n02138,1945-07-31,M,prostate-cancer\n02139,1960-01-02,F,flu\n02139,1960-01-02,F,flu\n02141,1988-11-05,M,anxiety\n' > release.csv
```

The `voters.csv` is a public list anyone can get -- it has names and the same quasi-identifiers, and
nothing medical:

```console runnable
$ printf 'name,zip,dob,sex\nW.Weld,02138,1945-07-31,M\nJ.Doe,02139,1960-01-02,F\nJ.Roe,02141,1988-11-05,M\n' > voters.csv
```

Neither file alone is alarming. The release has no names; the voter roll has no diagnoses. The attack
is the join on the three quasi-identifiers, which belongs to neither dataset's owner and which nobody
consented to:

```console runnable
$ cd /tmp/reident
$ awk -F, 'NR==FNR{if(FNR>1)v[$2","$3","$4]=$1; next} FNR>1{k=$1","$2","$3; if(k in v) print v[k]","$4}' voters.csv release.csv
W.Weld,prostate-cancer
J.Doe,flu
J.Doe,flu
J.Roe,anxiety
```

Each line of that output is a name paired with a private diagnosis. The record for ZIP 02138, born
1945-07-31, male, is unique in both files, so the join re-identifies it cleanly: W.Weld has
prostate-cancer, a fact the release believed it had anonymized away. Confirm the quasi-identifier is
a row of one in the release -- that uniqueness is what makes the re-identification certain rather than
a guess:

```console runnable
$ cd /tmp/reident
$ awk -F, 'FNR>1 && $1=="02138" && $2=="1945-07-31" && $3=="M"' release.csv | wc -l
1
```

The 02139 record is less exposed, not by design but by luck: two people in the release share that
quasi-identifier, so the join is ambiguous between their diagnoses. That accidental protection is
exactly what k-anonymity makes deliberate -- guaranteeing every released row shares its
quasi-identifiers with at least k-1 others, so no row is a crowd of one. The release shipped without
it.

## What would have prevented each one

The fixes are not exotic, and each maps to the decision that failed:

- **AOL:** do not release per-person query logs at all; the content is irreducibly identifying, so
  there is no de-identification that survives. The only safe version is aggregate statistics with the
  rare queries suppressed.
- **Netflix:** the same -- sparse high-dimensional per-person data cannot be released safely by
  removing names. Add calibrated noise (differential privacy) or do not release row-level data.
- **Strava:** suppress aggregates below a minimum crowd size, so a heatmap cell with three runners is
  simply not drawn. Aggregation protects only where the crowd is real.
- **Sweeney / the lab above:** never release quasi-identifiers at the row level without a formal
  guarantee like k-anonymity; coarsen ZIP to its first three digits, bucket the date of birth to a
  year or a decade, so each released row is one of many.

Clean up:

```console runnable
$ rm -rf /tmp/reident
```

The lesson to carry out of this part is that "we removed the names" is the single most expensive
sentence in data privacy. It feels like protection and is not, because identity lives in the
combination of attributes, not in the name field. Treat any row-level release of personal data as
re-identifiable unless a formal method proves otherwise, and remember that the people harmed by the
wrong call here are never the ones who made it.

```task
id: px-re-identify-the-record
title: "Re-identify the anonymous record"
goal: |
  The setup has written two files in `/tmp/reident`. `release.csv` is a medical dataset with the names
  removed -- columns `zip,dob,sex,diagnosis` -- that its publisher believes is anonymous.
  `voters.csv` is a public list with columns `name,zip,dob,sex` and no medical data. Run the linkage
  attack and prove the release is not anonymous.

  1. Join the two files on the quasi-identifier `(zip, dob, sex)` to pair each re-identifiable release
     record with the name from the voter list.
  2. The record for ZIP `02138`, born `1945-07-31`, sex `M` is unique in the release, so it
     re-identifies to exactly one person. Find that person's name and their diagnosis.
  3. Capture the result as `reident` with fields `person=<name>`, `dx=<diagnosis>`, and `unique=1` if
     that quasi-identifier matches exactly one row in the release (else `unique=0`).

  Capture the re-identification with `cap` and let the checks assert the invariant that a supposedly
  anonymous record maps to exactly one named person.
hints:
  - "Load the voter names into a map keyed by the quasi-identifier, then stream the release: `awk -F, 'NR==FNR{if(FNR>1)v[$2\",\"$3\",\"$4]=$1;next} FNR>1{k=$1\",\"$2\",\"$3; if(k in v) print v[k]\",\"$4}' voters.csv release.csv`."
  - "The name for the target comes from the row whose diagnosis is prostate-cancer; `grep` the join output or filter the awk on `$4==\"prostate-cancer\"`."
  - "Count uniqueness in the release with `awk -F, 'FNR>1 && $1==\"02138\" && $2==\"1945-07-31\" && $3==\"M\"' release.csv | wc -l`."
  - "`cap reident person=W.Weld dx=prostate-cancer unique=1` records the re-identification; keep the name a single token with no spaces."
setup: |
  : > /tmp/evidence.jsonl
  mkdir -p /tmp/reident
  printf 'zip,dob,sex,diagnosis\n02138,1945-07-31,M,prostate-cancer\n02139,1960-01-02,F,flu\n02139,1960-01-02,F,flu\n02141,1988-11-05,M,anxiety\n' > /tmp/reident/release.csv
  printf 'name,zip,dob,sex\nW.Weld,02138,1945-07-31,M\nJ.Doe,02139,1960-01-02,F\nJ.Roe,02141,1988-11-05,M\n' > /tmp/reident/voters.csv
checks:
  - name: "a released record was re-identified to exactly one named person"
    run: assert-evidence reident --where unique=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the re-identified person is the one the unique quasi-identifier points to"
    run: assert-evidence reident --where person=W.Weld >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "and their private diagnosis was exposed"
    run: assert-evidence reident --where dx=prostate-cancer >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the target quasi-identifier really is unique in the release"
    run: cd /tmp/reident && awk -F, 'FNR>1 && $1=="02138" && $2=="1945-07-31" && $3=="M"' release.csv | wc -l | tr -d ' '
    expect: "1"
solution: |
  cd /tmp/reident
  name=$(awk -F, 'NR==FNR{if(FNR>1)v[$2","$3","$4]=$1;next} FNR>1 && $4=="prostate-cancer"{k=$1","$2","$3; if(k in v) print v[k]}' voters.csv release.csv)
  n=$(awk -F, 'FNR>1 && $1=="02138" && $2=="1945-07-31" && $3=="M"' release.csv | wc -l | tr -d ' ')
  if [ "$name" = "W.Weld" ] && [ "$n" = 1 ]; then
    cap reident person="$name" dx=prostate-cancer unique=1
  else
    cap reident person="$name" dx=prostate-cancer unique=0
  fi
```

```quiz
id: cw-removed-names
question: "A hospital releases patient records with names and SSNs removed but keeps ZIP, date of birth, and sex. Is the release anonymous?"
options:
  - text: "No: ZIP, date of birth and sex are quasi-identifiers that together uniquely identify about 87% of people, so joining the release with a public named dataset re-identifies most rows"
    correct: true
  - text: "Yes: once direct identifiers like name and SSN are gone, the remaining fields cannot identify anyone"
    correct: false
  - text: "Yes, as long as the release is only shared with trusted researchers under an agreement"
    correct: false
  - text: "Only if the dataset has fewer than a few thousand rows, since large datasets are harder to search"
    correct: false
explain: "Identity lives in the combination of attributes, not in the name field. Sweeney showed that 5-digit ZIP plus full date of birth plus sex is unique for roughly 87% of the US population, so each such row is effectively a row of one. A linkage attack joins the release against a public dataset that has names and the same quasi-identifiers -- a voter roll, for example -- and re-identifies every row whose quasi-identifier is unique. Removing direct identifiers does not anonymize data that still carries quasi-identifiers; a formal method like k-anonymity or differential privacy is required."
```

```quiz
id: cw-trace-the-decision
question: "The Netflix Prize dataset was de-anonymized by linking it to public IMDb ratings. Which design decision caused the harm?"
options:
  - text: "Believing that sparse, high-dimensional per-person data (each user's ratings) could be anonymized by removing the username, when a handful of ratings is already a near-unique fingerprint"
    correct: true
  - text: "Encrypting the ratings with a weak cipher that researchers were able to break"
    correct: false
  - text: "Including the users' real names in the dataset by accident"
    correct: false
  - text: "Releasing the data before obtaining a research ethics approval"
    correct: false
explain: "The ratings were released with usernames removed, on the assumption that ratings without names are anonymous. But a person's set of rated films -- especially the obscure ones, with rough dates -- is almost unique, so it serves as an identifier even with no name attached. Narayanan and Shmatikov linked those anonymous rating patterns to the same people's public, named IMDb reviews and recovered identities. The error was not a cryptographic one; it was treating the removal of a name as anonymization for data that is itself a fingerprint. Such data cannot be released row-level safely without added noise."
```

```quiz
id: cw-aggregation
question: "Strava published an aggregate heatmap of everyone's routes, reasoning that an aggregate of millions reveals no individual. Why did it still expose secret military bases?"
options:
  - text: "Aggregation only hides a person inside a crowd; on a remote base the only runners are the soldiers, so the aggregate was their patrol routes, with no crowd to hide in"
    correct: true
  - text: "The heatmap accidentally included individual usernames next to each route"
    correct: false
  - text: "Soldiers had disabled privacy settings that would otherwise have anonymized the aggregate"
    correct: false
  - text: "The aggregate was fine; the exposure came from a separate data breach of Strava's servers"
    correct: false
explain: "Aggregation protects an individual only where the population is dense enough to hide in. In a city, one more runner vanishes into thousands. On an isolated base, the only people generating routes are the personnel, so the aggregate is the sensitive thing directly -- the perimeter, the paths, the schedule -- published globally. The fix is a minimum-crowd threshold: suppress any aggregate cell below some count, so thin populations are simply not drawn. The decision that failed was assuming aggregation is anonymization everywhere, rather than only where the crowd is real."
```

```mistakes
- mistake: "Calling a dataset anonymous because the name and other direct identifiers were removed"
  fix: "Quasi-identifiers such as ZIP, date of birth and sex identify most people in combination, so a release that keeps them is re-identifiable by joining against a public named dataset. Use a formal guarantee -- k-anonymity, or differential privacy with calibrated noise -- or do not release row-level personal data."
- mistake: "Assuming pseudonymous IDs (a random number per user) make per-person data safe to publish"
  fix: "The content tied to the ID is itself identifying: a person's searches, ratings or routes form a fingerprint no ID swap removes. AOL and Netflix both failed this way. For high-dimensional per-person data there is no name-removal that survives a linkage attack."
- mistake: "Trusting aggregation to anonymize everywhere"
  fix: "Aggregation hides an individual only in a dense crowd. Where the population is sparse -- a remote base, a rare disease, a small town -- the aggregate is the sensitive fact. Suppress any aggregate below a minimum count so thin groups are not revealed."
- mistake: "Evaluating a de-identification only against the data you are releasing"
  fix: "Re-identification uses outside datasets you do not control -- voter rolls, IMDb, social media. The right test is whether a row survives a join against plausible public data, not whether it looks anonymous in isolation."
```
