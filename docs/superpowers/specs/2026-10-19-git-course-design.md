# Git and CI/CD: complete coverage of Git

## 1. The course

`courses/git-and-ci` teaches Git completely and then the delivery pipeline that carries its
commits: 35 modules and 244 lessons, 30 modules and 209 lessons of Git in the `Git` part, five
modules and 35 lessons in the `CI/CD` part, the capstone last, six to eight lessons a module and
one exam per module. It runs on one `linux` node with the `git` add-on, as the `learner` user. The
module and lesson list in `courses/git-and-ci/course.yaml` is the single source of truth; this
document says what the list is answerable to.

## 2. What "complete" means

Two claims, each checkable against a table below.

1. **Pro Git, second edition.** Every one of its 101 numbered sections and 13 chapter and appendix
   headings is taught by at least one lesson (§8). The section list was verified against the
   published table of contents at git-scm.com/book/en/v2 on 2026-10-19: 101 sections, 10 chapters
   and 3 appendices, and the table's numbers and titles are that set exactly.
2. **Every command Git ships.** All 172 entries `git help -a` prints in the course's node have
   either a lesson or an explicit exclusion with its reason (§9): 151 commands and 19 manual
   topics from Git itself, and the two the `git` add-on adds under *External commands*,
   `filter-repo` and `lfs`. 155 entries are mapped; 17 are excluded. The list was read out of the
   node on 2026-10-19 — Git 2.53.0 on Ubuntu 26.04.1 — and every row names the group Git itself
   prints it under.

Completeness is a claim about sources, not about options: every section and every command has a
disposition, and no lesson is a tour of one command's flags. The reverse claim is the lessons' own
to make — each lesson cites in its `sources` the pages it was built on, as the Rust and Docker
courses do, so provenance is checkable lesson by lesson once they are written.

## 3. Sources

| Source | Use |
| --- | --- |
| Pro Git, 2nd edition (git-scm.com/book/en/v2) | The spine. Every section maps to a lesson. |
| The Git reference (git-scm.com/docs) | The exact behavior, flags and configuration a lesson shows, and the `git help -a` inventory. |
| GitHub Actions documentation | The `CI/CD` part's workflows, triggers, runners, caches, secrets and environments. |
| act (github.com/nektos/act) | How workflow runs become real inside a sandbox with no GitHub. |

Git 2.53 is the version the command inventory was taken from. Lessons are written against the Git
the node actually has, which comes from Ubuntu's package, and the first authoring session confirms
that version in the sandbox before any output is captured.

## 4. Out of scope, and why

The 18 excluded commands are listed one by one in §9. They fall into six groups:

- **The Tcl/Tk programs** — `gitk`, `gui`, `citool`. There is no X server, and the learner's
  browser reaches the node's editor, not arbitrary ports. The concepts are taught in
  `environments-and-editors` with VS Code, which the sandbox does have.
- **Legacy bridges** — `svn`, `p4`, `cvsimport`, `cvsexportcommit`, `cvsserver`, `archimport`. Each
  needs its own foreign server. `migration-and-history-repair` teaches migration with `fast-import`
  and `fast-export` against prepared histories instead.
- **`gitweb` and `instaweb`** — serving the legacy browser UI needs a web stack the course has no
  other use for, and a page in the node is not reachable from the learner's browser. Smart HTTP is
  taught for real, with `git http-backend` behind a small local adapter and `curl` as the client.
- **Discouraged or deprecated interfaces** — `filter-branch`, whose own manual page tells you not
  to use it (the lesson reads that warning and does the rewrite with `git filter-repo`),
  `whatchanged`, and `pack-redundant`.
- **Git's private helpers** — `sh-i18n`, `sh-setup`: implementation support for Git's own scripts,
  not an interface to teach.
- **What needs an account** — `imap-send`, the one way of sending patches that wants a mail
  account of its own; `send-email` is taught against a local sink instead. The credential-helper
  protocol itself is taught in full, and this build ships only the helpers that need nothing:
  `credential`, `credential-cache` and `credential-store`.

Beyond commands: operating real GitHub or GitLab organizations, SSO, hosted runner fleets,
production signing infrastructure, live SVN or Perforce migration, implementing pack, protocol or
reftable internals, and building applications on each embedding library all belong to follow-up
courses. They need accounts, production infrastructure or a different subject.

## 5. The sandbox

One node, `learner` with passwordless `sudo`, VS Code in the browser, and an outbound network that
works: in the node on 2026-10-19, `getent hosts github.com` resolved and `curl https://github.com/`
answered 200. What that gives and costs:

- **Git, python3, less, vim, the man pages** are in the base image, so `git daemon`, `bundle`,
  `worktree`, `bisect`, `rerere`, `notes`, `replace`, `sparse-checkout`, `maintenance`, `fsck`,
  `gc` and the whole plumbing set need nothing installed.
- **The `git` add-on** brings what Ubuntu packages away from Git: GnuPG, Git LFS, git-filter-repo,
  git-email and `patch`, plus Dulwich for Appendix B. Its `reset` clears Git's identity, aliases,
  signing key, credential helper and LFS filters, which live outside `~/lab` and so survive the
  base's reset.
- **`docker-tools`** already provides OpenSSH, `act`, `actionlint` and Docker's pinned actions, so
  the `CI/CD` lessons name `[docker, docker-tools]` themselves. Lesson add-ons merge with the
  course's, so nobody installs an engine to learn to commit.
- **Every remote is local, by choice, and every check is**: a bare repository reached over
  `file://`, `ssh://` to this node, or `git://` from `git daemon`, with smart HTTP in its own
  lesson. Clones, forks, upstreams and divergent histories are separate repositories on the one
  node. The node can reach the internet, but a learner behind a proxy, on a plane, or on a node
  whose network is down finishes every lesson and passes every check, so no check may touch it.
  Where reaching a real server is the only honest way to show something — a shallow or partial
  clone of a large project, `git ls-remote` against a public repository — the lesson says that it
  is reaching out, marks the block as optional, and needs no account for it.
- **Every workflow run is `act`**, from event JSON, with local actions and the cached pinned ones.
  Scheduled runs, hosted tokens, Windows and macOS runners and concurrency across runs are taught
  from prepared evidence, never inferred from an `act` run that cannot show them.
- **A host's own features** — pull requests, reviews, organizations, protected branches, status
  checks — are taught as what they add on top of Git, with the parts that are really Git made real:
  a fork is a second bare repository, a protection rule is a `pre-receive` hook, an approval is a
  record a hook checks against an exact SHA. Every stand-in says in the lesson that it is one. No
  lesson may suggest it spoke to GitHub.

## 6. How lessons are written here

- **Git starts unconfigured in every lesson**, because the add-on's reset makes it so. A task that
  commits sets `user.name` and `user.email` in its `setup`, from the course's `shared/` scripts,
  and a lesson about configuration is therefore free to show an empty `git config --list`.
- **Fixtures live under `/home/learner/lab/<module>/<lesson>`**, built by `setup` from a script in
  `shared/`, so a lesson never depends on the one before it.
- **Checks assert invariants**, not counts or sizes that drift with sandbox state, and they wait
  for readiness instead of sleeping.
- **Real output only.** Every `console runnable` block holds output captured from the node.
- **Figures are Excalidraw scenes** in `courses/git-and-ci/figures/`, referenced by `figure` fences
  and exported by `bun run figures:generate`.

## 7. Modules

`courses/git-and-ci/course.yaml`. The `Git` part runs from first commit through everyday work,
history, branching and merging, remotes, hosting, patches, configuration, attributes, hooks,
signing, submodules, sparse and partial clones, monorepo work, internals, plumbing, reference
storage, packs, maintenance, protocols, bundles, migration, automation, editors and embedding; the
`CI/CD` part runs from what CI is through GitHub Actions, testing, delivery and the capstone.

Two deliberate repetitions: `advanced-git` and `git-internals` keep the draft's practical first
pass at rebasing, bisect, worktrees, submodules, hooks, large repositories, objects, refs and
packfiles, and the later modules return to those topics for their storage, policy and scale. A
learner can use the tools long before the course explains how they are stored.

## 8. Pro Git coverage

Every numbered section and every chapter and appendix heading, against the module and lesson that
teaches it. `A1` is Appendix A, `A2` Appendix B, `A3` Appendix C, the book's own numbering. A row
means the section's subject is taught and checked under the adaptations in §5; it does not claim
the course reproduces a hosting product's interface. The section list was verified against the
published table of contents on 2026-10-19.

| Pro Git chapter / section | Module ID | Lesson ID |
| --- | --- | --- |
| 1 — Getting Started | `getting-started` | `what-version-control-is` |
| 1.1 — About Version Control | `getting-started` | `what-version-control-is` |
| 1.2 — A Short History of Git | `getting-started` | `git-history-and-design` |
| 1.3 — What is Git? | `getting-started` | `git-history-and-design` |
| 1.4 — The Command Line | `getting-started` | `command-line-and-paths` |
| 1.5 — Installing Git | `getting-started` | `installing-and-getting-help` |
| 1.6 — First-Time Git Setup | `getting-started` | `setting-up-git` |
| 1.7 — Getting Help | `getting-started` | `installing-and-getting-help` |
| 1.8 — Summary | `getting-started` | `a-first-repository` |
| 2 — Git Basics | `everyday-git` | `staging-and-committing` |
| 2.1 — Getting a Git Repository | `getting-started` | `a-first-repository` |
| 2.2 — Recording Changes to the Repository | `everyday-git` | `staging-and-committing` |
| 2.3 — Viewing the Commit History | `everyday-git` | `reading-history` |
| 2.4 — Undoing Things | `everyday-git` | `undoing-changes` |
| 2.5 — Working with Remotes | `remotes-and-collaboration` | `remotes` |
| 2.6 — Tagging | `branches-and-merging` | `cherry-pick-and-tags` |
| 2.7 — Git Aliases | `configuration-and-credentials` | `aliases-and-shell-extensions` |
| 2.8 — Summary | `getting-started` | `the-three-areas` |
| 3 — Git Branching | `branches-and-merging` | `branches` |
| 3.1 — Branches in a Nutshell | `branches-and-merging` | `branches` |
| 3.2 — Basic Branching and Merging | `branches-and-merging` | `merging` |
| 3.3 — Branch Management | `branches-and-merging` | `branch-management` |
| 3.4 — Branching Workflows | `remotes-and-collaboration` | `team-workflows` |
| 3.5 — Remote Branches | `remotes-and-collaboration` | `upstreams-and-remote-lifecycle` |
| 3.6 — Rebasing | `branches-and-merging` | `rebasing` |
| 3.7 — Summary | `branches-and-merging` | `merge-conflicts` |
| 4 — Git on the Server | `hosting-and-transports` | `bare-repositories-and-permissions` |
| 4.1 — The Protocols | `protocols-and-negotiation` | `packet-lines-and-capabilities` |
| 4.2 — Getting Git on a Server | `hosting-and-transports` | `bare-repositories-and-permissions` |
| 4.3 — Generating Your SSH Public Key | `hosting-and-transports` | `ssh-keys-and-host-identity` |
| 4.4 — Setting Up the Server | `hosting-and-transports` | `restricted-ssh-service` |
| 4.5 — Git Daemon | `hosting-and-transports` | `git-daemon-on-loopback` |
| 4.6 — Smart HTTP | `hosting-and-transports` | `smart-http-on-loopback` |
| 4.7 — GitWeb | `hosting-and-transports` | `web-frontends-and-hosted-options` |
| 4.8 — GitLab | `hosting-and-transports` | `web-frontends-and-hosted-options` |
| 4.9 — Third Party Hosted Options | `hosting-and-transports` | `web-frontends-and-hosted-options` |
| 4.10 — Summary | `hosting-and-transports` | `server-backup-and-rejection` |
| 5 — Distributed Git | `remotes-and-collaboration` | `team-workflows` |
| 5.1 — Distributed Workflows | `remotes-and-collaboration` | `team-workflows` |
| 5.2 — Contributing to a Project | `hosted-project-workflows` | `fork-and-contribution-cycle` |
| 5.3 — Maintaining a Project | `hosted-project-workflows` | `maintainer-review-and-merge` |
| 5.4 — Summary | `email-and-patches` | `requesting-and-integrating-pulls` |
| 6 — GitHub | `remotes-and-collaboration` | `pull-requests` |
| 6.1 — Account Setup and Configuration | `hosted-project-workflows` | `hosted-identity-and-account-security` |
| 6.2 — Contributing to a Project | `hosted-project-workflows` | `fork-and-contribution-cycle` |
| 6.3 — Maintaining a Project | `hosted-project-workflows` | `maintainer-review-and-merge` |
| 6.4 — Managing an organization | `hosted-project-workflows` | `organization-teams-and-permissions` |
| 6.5 — Scripting GitHub | `hosted-project-workflows` | `hosting-api-and-webhook-fixtures` |
| 6.6 — Summary | `hosted-project-workflows` | `protected-branches-and-review-status` |
| 7 — Git Tools | `advanced-git` | `interactive-rebase` |
| 7.1 — Revision Selection | `inspecting-history` | `revision-selection` |
| 7.2 — Interactive Staging | `everyday-git` | `staging-and-committing` |
| 7.3 — Stashing and Cleaning | `everyday-git` | `cleaning-with-preview` |
| 7.4 — Signing Your Work | `signing-and-releases` | `gpg-signing` |
| 7.5 — Searching | `inspecting-history` | `following-code-through-time` |
| 7.6 — Rewriting History | `advanced-git` | `interactive-rebase` |
| 7.7 — Reset Demystified | `undo-and-recovery` | `reset-demystified` |
| 7.8 — Advanced Merging | `merge-engine` | `ort-and-strategy-options` |
| 7.9 — Rerere | `merge-engine` | `rerere-resolutions` |
| 7.10 — Debugging with Git | `debugging-and-automation` | `bisect-run-and-exit-codes` |
| 7.11 — Submodules | `submodules-and-vendoring` | `submodule-update-policies` |
| 7.12 — Bundling | `bundles-and-backups` | `full-and-incremental-bundles` |
| 7.13 — Replace | `migration-and-history-repair` | `replace-objects-and-grafts` |
| 7.14 — Credential Storage | `configuration-and-credentials` | `credential-cache-and-store` |
| 7.15 — Summary | `advanced-git` | `reviewing-a-revised-series` |
| 8 — Customizing Git | `configuration-and-credentials` | `configuration-precedence` |
| 8.1 — Git Configuration | `configuration-and-credentials` | `configuration-precedence` |
| 8.2 — Git Attributes | `attributes-and-portability` | `attribute-resolution` |
| 8.3 — Git Hooks | `hooks-and-policy` | `hook-discovery-and-execution` |
| 8.4 — An Example Git-Enforced Policy | `hooks-and-policy` | `enforced-policy-lab` |
| 8.5 — Summary | `hooks-and-policy` | `enforced-policy-lab` |
| 9 — Git and Other Systems | `migration-and-history-repair` | `foreign-systems-and-migration-plans` |
| 9.1 — Git as a Client | `migration-and-history-repair` | `foreign-systems-and-migration-plans` |
| 9.2 — Migrating to Git | `migration-and-history-repair` | `importing-authors-branches-and-tags` |
| 9.3 — Summary | `migration-and-history-repair` | `fast-import-and-export` |
| 10 — Git Internals | `git-internals` | `objects` |
| 10.1 — Plumbing and Porcelain | `debugging-and-automation` | `command-reference-audit` |
| 10.2 — Git Objects | `git-internals` | `objects` |
| 10.3 — Git References | `git-internals` | `refs-and-the-reflog` |
| 10.4 — Packfiles | `packs-and-performance` | `pack-format-and-deltas` |
| 10.5 — The Refspec | `remotes-and-collaboration` | `fetch-refspecs-and-pruning` |
| 10.6 — Transfer Protocols | `protocols-and-negotiation` | `fetch-pack-and-send-pack` |
| 10.7 — Maintenance and Data Recovery | `maintenance-and-integrity` | `integrity-and-retention-drill` |
| 10.8 — Environment Variables | `configuration-and-credentials` | `environment-and-discovery` |
| 10.9 — Summary | `git-internals` | `reachability-and-object-walks` |
| A1 — Appendix A: Git in Other Environments | `environments-and-editors` | `editor-integration-boundaries` |
| A1.1 — Graphical Interfaces | `environments-and-editors` | `graphical-interfaces-and-portability` |
| A1.2 — Git in Visual Studio | `environments-and-editors` | `visual-studio-and-vscode` |
| A1.3 — Git in VS Code | `environments-and-editors` | `visual-studio-and-vscode` |
| A1.4 — Git in IntelliJ / PyCharm / WebStorm / PhpStorm / RubyMine | `environments-and-editors` | `jetbrains-and-sublime` |
| A1.5 — Git in Sublime Text | `environments-and-editors` | `jetbrains-and-sublime` |
| A1.6 — Git in Bash | `environments-and-editors` | `bash-completion-and-prompts` |
| A1.7 — Git in Zsh | `environments-and-editors` | `zsh-completion-and-prompts` |
| A1.8 — Git in PowerShell | `environments-and-editors` | `powershell-and-posh-git` |
| A1.9 — Summary | `environments-and-editors` | `editor-integration-boundaries` |
| A2 — Appendix B: Embedding Git in your Applications | `embedding-git` | `embedding-contract-lab` |
| A2.1 — Command-line Git | `embedding-git` | `command-line-git-from-code` |
| A2.2 — Libgit2 | `embedding-git` | `git-libraries-compared` |
| A2.3 — JGit | `embedding-git` | `git-libraries-compared` |
| A2.4 — go-git | `embedding-git` | `git-libraries-compared` |
| A2.5 — Dulwich | `embedding-git` | `dulwich-integration` |
| A3 — Appendix C: Git Commands | `debugging-and-automation` | `command-reference-audit` |
| A3.1 — Setup and Config | `configuration-and-credentials` | `configuration-precedence` |
| A3.2 — Getting and Creating Projects | `hosting-and-transports` | `bare-repositories-and-permissions` |
| A3.3 — Basic Snapshotting | `everyday-git` | `staging-and-committing` |
| A3.4 — Branching and Merging | `branches-and-merging` | `merging` |
| A3.5 — Sharing and Updating Projects | `remotes-and-collaboration` | `push-refspecs-and-atomicity` |
| A3.6 — Inspection and Comparison | `inspecting-history` | `diffs-for-review` |
| A3.7 — Debugging | `debugging-and-automation` | `bisect-run-and-exit-codes` |
| A3.8 — Patching | `email-and-patches` | `applying-plain-patches` |
| A3.9 — Email | `email-and-patches` | `sending-to-a-local-mail-sink` |
| A3.10 — External Systems | `migration-and-history-repair` | `foreign-systems-and-migration-plans` |
| A3.11 — Administration | `maintenance-and-integrity` | `integrity-and-retention-drill` |
| A3.12 — Plumbing Commands | `index-and-tree-plumbing` | `plumbing-diff-pipeline` |

## 9. Command coverage

Every entry `git help -a` prints in the course's node, 172 of them: 151 commands and 19 manual
topics in the ten groups Git prints them under, and the two Git lists as external because the
`git` add-on put them in `PATH`. Each row carries that group and either the lesson that teaches
the entry or its exclusion with the reason. The lesson that owns a command teaches it; other
lessons use it.

| Entry | Printed group | Lesson ID or explicit exclusion |
| --- | --- | --- |
| `add` | Main Porcelain Commands | `staging-and-committing` (everyday-git) |
| `am` | Main Porcelain Commands | `mailbox-application-and-recovery` (email-and-patches) |
| `archive` | Main Porcelain Commands | `archive-attributes-and-provenance` (attributes-and-portability) |
| `backfill` | Main Porcelain Commands | `lazy-fetch-and-backfill` (sparse-and-partial) |
| `bisect` | Main Porcelain Commands | `bisect-run-and-exit-codes` (debugging-and-automation) |
| `branch` | Main Porcelain Commands | `branches` (branches-and-merging) |
| `bundle` | Main Porcelain Commands | `full-and-incremental-bundles` (bundles-and-backups) |
| `checkout` | Main Porcelain Commands | `selective-restore-and-checkout` (undo-and-recovery) |
| `cherry-pick` | Main Porcelain Commands | `cherry-pick-and-tags` (branches-and-merging) |
| `citool` | Main Porcelain Commands | out of scope: Interactive desktop/Tcl-Tk applications are outside the Linux web-editor contract; GUI concepts and equivalent Git operations are assessed in environments-and-editors. |
| `clean` | Main Porcelain Commands | `cleaning-with-preview` (everyday-git) |
| `clone` | Main Porcelain Commands | `bare-repositories-and-permissions` (hosting-and-transports) |
| `commit` | Main Porcelain Commands | `staging-and-committing` (everyday-git) |
| `describe` | Main Porcelain Commands | `release-tags-and-description` (signing-and-releases) |
| `diff` | Main Porcelain Commands | `diffs-for-review` (inspecting-history) |
| `fetch` | Main Porcelain Commands | `fetch-refspecs-and-pruning` (remotes-and-collaboration) |
| `format-patch` | Main Porcelain Commands | `formatting-a-series` (email-and-patches) |
| `gc` | Main Porcelain Commands | `garbage-collection-and-pruning` (maintenance-and-integrity) |
| `gitk` | Main Porcelain Commands | out of scope: Interactive desktop/Tcl-Tk applications are outside the Linux web-editor contract; GUI concepts and equivalent Git operations are assessed in environments-and-editors. |
| `grep` | Main Porcelain Commands | `searching-snapshots` (inspecting-history) |
| `gui` | Main Porcelain Commands | out of scope: Interactive desktop/Tcl-Tk applications are outside the Linux web-editor contract; GUI concepts and equivalent Git operations are assessed in environments-and-editors. |
| `init` | Main Porcelain Commands | `bare-repositories-and-permissions` (hosting-and-transports) |
| `log` | Main Porcelain Commands | `reading-history` (everyday-git) |
| `maintenance` | Main Porcelain Commands | `maintenance-tasks-and-scheduling` (maintenance-and-integrity) |
| `merge` | Main Porcelain Commands | `ort-and-strategy-options` (merge-engine) |
| `mv` | Main Porcelain Commands | `moving-and-removing-files` (everyday-git) |
| `notes` | Main Porcelain Commands | `notes-and-rewrite-propagation` (signing-and-releases) |
| `pull` | Main Porcelain Commands | `remotes` (remotes-and-collaboration) |
| `push` | Main Porcelain Commands | `push-refspecs-and-atomicity` (remotes-and-collaboration) |
| `range-diff` | Main Porcelain Commands | `reviewing-a-revised-series` (advanced-git) |
| `rebase` | Main Porcelain Commands | `interactive-rebase` (advanced-git) |
| `reset` | Main Porcelain Commands | `reset-demystified` (undo-and-recovery) |
| `restore` | Main Porcelain Commands | `selective-restore-and-checkout` (undo-and-recovery) |
| `revert` | Main Porcelain Commands | `undoing-published-changes` (undo-and-recovery) |
| `rm` | Main Porcelain Commands | `moving-and-removing-files` (everyday-git) |
| `scalar` | Main Porcelain Commands | `scalar-enlistments` (monorepo-operations) |
| `shortlog` | Main Porcelain Commands | `mailmap-and-contributors` (inspecting-history) |
| `show` | Main Porcelain Commands | `reading-history` (everyday-git) |
| `sparse-checkout` | Main Porcelain Commands | `sparse-checkout-cone` (sparse-and-partial) |
| `stash` | Main Porcelain Commands | `stashing` (everyday-git) |
| `status` | Main Porcelain Commands | `robust-machine-output` (debugging-and-automation) |
| `submodule` | Main Porcelain Commands | `submodule-update-policies` (submodules-and-vendoring) |
| `switch` | Main Porcelain Commands | `branches` (branches-and-merging) |
| `tag` | Main Porcelain Commands | `cherry-pick-and-tags` (branches-and-merging) |
| `worktree` | Main Porcelain Commands | `worktree-lifecycle-and-repair` (monorepo-operations) |
| `config` | Ancillary Commands / Manipulators | `configuration-precedence` (configuration-and-credentials) |
| `fast-export` | Ancillary Commands / Manipulators | `fast-import-and-export` (migration-and-history-repair) |
| `fast-import` | Ancillary Commands / Manipulators | `fast-import-and-export` (migration-and-history-repair) |
| `filter-branch` | Ancillary Commands / Manipulators | out of scope: Discouraged because of documented history-rewrite correctness and performance hazards; its warning is studied and equivalent rewrites use filter-repo. |
| `mergetool` | Ancillary Commands / Manipulators | `merge-conflicts` (branches-and-merging) |
| `pack-refs` | Ancillary Commands / Manipulators | `packed-refs-and-optimization` (refs-and-storage) |
| `prune` | Ancillary Commands / Manipulators | `garbage-collection-and-pruning` (maintenance-and-integrity) |
| `reflog` | Ancillary Commands / Manipulators | `refs-and-the-reflog` (git-internals) |
| `refs` | Ancillary Commands / Manipulators | `reftable-migration-and-verification` (refs-and-storage) |
| `remote` | Ancillary Commands / Manipulators | `remotes` (remotes-and-collaboration) |
| `repack` | Ancillary Commands / Manipulators | `repacking-and-cruft-packs` (packs-and-performance) |
| `replace` | Ancillary Commands / Manipulators | `replace-objects-and-grafts` (migration-and-history-repair) |
| `annotate` | Ancillary Commands / Interrogators | `blame-and-last-modified` (inspecting-history) |
| `blame` | Ancillary Commands / Interrogators | `blame-and-last-modified` (inspecting-history) |
| `bugreport` | Ancillary Commands / Interrogators | `repository-diagnostics` (maintenance-and-integrity) |
| `count-objects` | Ancillary Commands / Interrogators | `packfiles-and-gc` (git-internals) |
| `diagnose` | Ancillary Commands / Interrogators | `repository-diagnostics` (maintenance-and-integrity) |
| `difftool` | Ancillary Commands / Interrogators | `diffs-for-review` (inspecting-history) |
| `fsck` | Ancillary Commands / Interrogators | `fsck-and-quarantine` (maintenance-and-integrity) |
| `gitweb` | Ancillary Commands / Interrogators | out of scope: Running the legacy GitWeb browser stack is unnecessary for this sandbox; hosting responsibilities and supplied UI captures are assessed, with actual Git HTTP served locally. |
| `help` | Ancillary Commands / Interrogators | `installing-and-getting-help` (getting-started) |
| `instaweb` | Ancillary Commands / Interrogators | out of scope: Running the legacy GitWeb browser stack is unnecessary for this sandbox; hosting responsibilities and supplied UI captures are assessed, with actual Git HTTP served locally. |
| `merge-tree` | Ancillary Commands / Interrogators | `previewing-merges` (merge-engine) |
| `rerere` | Ancillary Commands / Interrogators | `rerere-resolutions` (merge-engine) |
| `show-branch` | Ancillary Commands / Interrogators | `branch-management` (branches-and-merging) |
| `verify-commit` | Ancillary Commands / Interrogators | `verifying-trust-and-revocation` (signing-and-releases) |
| `verify-tag` | Ancillary Commands / Interrogators | `verifying-trust-and-revocation` (signing-and-releases) |
| `version` | Ancillary Commands / Interrogators | `installing-and-getting-help` (getting-started) |
| `whatchanged` | Ancillary Commands / Interrogators | out of scope: Deprecated history interface; the course uses log with raw or patch output and diff-tree for the same inspection tasks. |
| `archimport` | Interacting with Others | out of scope: GNU Arch migration requires an obsolete source-system stack; preserved import fixtures and fast-import teach the transferable migration checks. |
| `cvsexportcommit` | Interacting with Others | out of scope: Live CVS export, import and server interoperability require a separate legacy-SCM environment; migration fixtures cover the concepts. |
| `cvsimport` | Interacting with Others | out of scope: Live CVS export, import and server interoperability require a separate legacy-SCM environment; migration fixtures cover the concepts. |
| `cvsserver` | Interacting with Others | out of scope: Live CVS export, import and server interoperability require a separate legacy-SCM environment; migration fixtures cover the concepts. |
| `imap-send` | Interacting with Others | out of scope: IMAP folder delivery needs a mail-account service outside the course; the complete patch email cycle uses a loopback SMTP sink instead. |
| `p4` | Interacting with Others | out of scope: Live Perforce and Subversion bridges require their own servers, clients and bidirectional operational policy; Git-as-client comparisons and converted fixtures remain covered. |
| `quiltimport` | Interacting with Others | `quilt-and-series-review` (email-and-patches) |
| `request-pull` | Interacting with Others | `requesting-and-integrating-pulls` (email-and-patches) |
| `send-email` | Interacting with Others | `sending-to-a-local-mail-sink` (email-and-patches) |
| `svn` | Interacting with Others | out of scope: Live Perforce and Subversion bridges require their own servers, clients and bidirectional operational policy; Git-as-client comparisons and converted fixtures remain covered. |
| `apply` | Low-level Commands / Manipulators | `applying-plain-patches` (email-and-patches) |
| `checkout-index` | Low-level Commands / Manipulators | `exporting-index-and-blobs` (index-and-tree-plumbing) |
| `commit-graph` | Low-level Commands / Manipulators | `commit-graphs-and-bloom-filters` (packs-and-performance) |
| `commit-tree` | Low-level Commands / Manipulators | `commits-and-tag-objects` (index-and-tree-plumbing) |
| `hash-object` | Low-level Commands / Manipulators | `objects` (git-internals) |
| `index-pack` | Low-level Commands / Manipulators | `creating-and-indexing-packs` (packs-and-performance) |
| `merge-file` | Low-level Commands / Manipulators | `three-way-index-merging` (index-and-tree-plumbing) |
| `merge-index` | Low-level Commands / Manipulators | `three-way-index-merging` (index-and-tree-plumbing) |
| `mktag` | Low-level Commands / Manipulators | `commits-and-tag-objects` (index-and-tree-plumbing) |
| `mktree` | Low-level Commands / Manipulators | `trees-from-index-and-input` (index-and-tree-plumbing) |
| `multi-pack-index` | Low-level Commands / Manipulators | `multi-pack-index-and-bitmaps` (packs-and-performance) |
| `pack-objects` | Low-level Commands / Manipulators | `creating-and-indexing-packs` (packs-and-performance) |
| `prune-packed` | Low-level Commands / Manipulators | `unpacking-and-pruning-duplicates` (packs-and-performance) |
| `read-tree` | Low-level Commands / Manipulators | `constructing-an-index` (index-and-tree-plumbing) |
| `replay` | Low-level Commands / Manipulators | `replaying-without-worktrees` (rewriting-history) |
| `symbolic-ref` | Low-level Commands / Manipulators | `symbolic-and-pseudorefs` (refs-and-storage) |
| `unpack-objects` | Low-level Commands / Manipulators | `unpacking-and-pruning-duplicates` (packs-and-performance) |
| `update-index` | Low-level Commands / Manipulators | `constructing-an-index` (index-and-tree-plumbing) |
| `update-ref` | Low-level Commands / Manipulators | `atomic-reference-transactions` (refs-and-storage) |
| `write-tree` | Low-level Commands / Manipulators | `trees-from-index-and-input` (index-and-tree-plumbing) |
| `cat-file` | Low-level Commands / Interrogators | `objects` (git-internals) |
| `cherry` | Low-level Commands / Interrogators | `reviewing-a-revised-series` (advanced-git) |
| `diff-files` | Low-level Commands / Interrogators | `plumbing-diff-pipeline` (index-and-tree-plumbing) |
| `diff-index` | Low-level Commands / Interrogators | `plumbing-diff-pipeline` (index-and-tree-plumbing) |
| `diff-pairs` | Low-level Commands / Interrogators | `plumbing-diff-pipeline` (index-and-tree-plumbing) |
| `diff-tree` | Low-level Commands / Interrogators | `plumbing-diff-pipeline` (index-and-tree-plumbing) |
| `for-each-ref` | Low-level Commands / Interrogators | `listing-validating-and-naming-refs` (refs-and-storage) |
| `for-each-repo` | Low-level Commands / Interrogators | `many-repositories-and-targeted-builds` (monorepo-operations) |
| `get-tar-commit-id` | Low-level Commands / Interrogators | `archive-attributes-and-provenance` (attributes-and-portability) |
| `last-modified` | Low-level Commands / Interrogators | `blame-and-last-modified` (inspecting-history) |
| `ls-files` | Low-level Commands / Interrogators | `index-entries-and-stages` (index-and-tree-plumbing) |
| `ls-remote` | Low-level Commands / Interrogators | `packet-lines-and-capabilities` (protocols-and-negotiation) |
| `ls-tree` | Low-level Commands / Interrogators | `trees-from-index-and-input` (index-and-tree-plumbing) |
| `merge-base` | Low-level Commands / Interrogators | `merge-bases-and-ancestry` (merge-engine) |
| `name-rev` | Low-level Commands / Interrogators | `listing-validating-and-naming-refs` (refs-and-storage) |
| `pack-redundant` | Low-level Commands / Interrogators | out of scope: Obsolete pack-selection interface; repack and multi-pack-index provide the supported maintenance path. |
| `repo` | Low-level Commands / Interrogators | `repository-diagnostics` (maintenance-and-integrity) |
| `rev-list` | Low-level Commands / Interrogators | `reachability-and-object-walks` (git-internals) |
| `rev-parse` | Low-level Commands / Interrogators | `revision-selection` (inspecting-history) |
| `show-index` | Low-level Commands / Interrogators | `creating-and-indexing-packs` (packs-and-performance) |
| `show-ref` | Low-level Commands / Interrogators | `listing-validating-and-naming-refs` (refs-and-storage) |
| `unpack-file` | Low-level Commands / Interrogators | `exporting-index-and-blobs` (index-and-tree-plumbing) |
| `var` | Low-level Commands / Interrogators | `setting-up-git` (getting-started) |
| `verify-pack` | Low-level Commands / Interrogators | `pack-format-and-deltas` (packs-and-performance) |
| `daemon` | Low-level Commands / Syncing Repositories | `git-daemon-on-loopback` (hosting-and-transports) |
| `fetch-pack` | Low-level Commands / Syncing Repositories | `fetch-pack-and-send-pack` (protocols-and-negotiation) |
| `http-backend` | Low-level Commands / Syncing Repositories | `smart-http-on-loopback` (hosting-and-transports) |
| `send-pack` | Low-level Commands / Syncing Repositories | `fetch-pack-and-send-pack` (protocols-and-negotiation) |
| `update-server-info` | Low-level Commands / Syncing Repositories | `dumb-http-and-discovery` (hosting-and-transports) |
| `check-attr` | Low-level Commands / Internal Helpers | `attribute-resolution` (attributes-and-portability) |
| `check-ignore` | Low-level Commands / Internal Helpers | `ignoring-files` (everyday-git) |
| `check-mailmap` | Low-level Commands / Internal Helpers | `mailmap-and-contributors` (inspecting-history) |
| `check-ref-format` | Low-level Commands / Internal Helpers | `listing-validating-and-naming-refs` (refs-and-storage) |
| `column` | Low-level Commands / Internal Helpers | `command-reference-audit` (debugging-and-automation) |
| `credential` | Low-level Commands / Internal Helpers | `credential-protocol` (configuration-and-credentials) |
| `credential-cache` | Low-level Commands / Internal Helpers | `credential-cache-and-store` (configuration-and-credentials) |
| `credential-store` | Low-level Commands / Internal Helpers | `credential-cache-and-store` (configuration-and-credentials) |
| `fmt-merge-msg` | Low-level Commands / Internal Helpers | `merge-messages-and-reverts` (merge-engine) |
| `hook` | Low-level Commands / Internal Helpers | `hook-discovery-and-execution` (hooks-and-policy) |
| `interpret-trailers` | Low-level Commands / Internal Helpers | `editing-messages-and-authorship` (rewriting-history) |
| `mailinfo` | Low-level Commands / Internal Helpers | `mail-parsing-plumbing` (email-and-patches) |
| `mailsplit` | Low-level Commands / Internal Helpers | `mail-parsing-plumbing` (email-and-patches) |
| `merge-one-file` | Low-level Commands / Internal Helpers | `three-way-index-merging` (index-and-tree-plumbing) |
| `patch-id` | Low-level Commands / Internal Helpers | `reviewing-a-revised-series` (advanced-git) |
| `sh-i18n` | Low-level Commands / Internal Helpers | out of scope: Private implementation support for Git's own shell scripts, not a supported embedding API; application integration uses subprocesses or maintained libraries. |
| `sh-setup` | Low-level Commands / Internal Helpers | out of scope: Private implementation support for Git's own shell scripts, not a supported embedding API; application integration uses subprocesses or maintained libraries. |
| `stripspace` | Low-level Commands / Internal Helpers | `mail-parsing-plumbing` (email-and-patches) |
| `attributes` | User-facing repository, command and file interfaces | `attribute-resolution` (attributes-and-portability) |
| `cli` | User-facing repository, command and file interfaces | `command-line-and-paths` (getting-started) |
| `hooks` | User-facing repository, command and file interfaces | `hook-discovery-and-execution` (hooks-and-policy) |
| `ignore` | User-facing repository, command and file interfaces | `ignoring-files` (everyday-git) |
| `mailmap` | User-facing repository, command and file interfaces | `mailmap-and-contributors` (inspecting-history) |
| `modules` | User-facing repository, command and file interfaces | `submodule-layout-and-cloning` (submodules-and-vendoring) |
| `repository-layout` | User-facing repository, command and file interfaces | `repository-layout-and-discovery` (git-internals) |
| `revisions` | User-facing repository, command and file interfaces | `revision-selection` (inspecting-history) |
| `format-bundle` | Developer-facing file formats, protocols and other interfaces | `bundle-format-and-chain-validation` (bundles-and-backups) |
| `format-chunk` | Developer-facing file formats, protocols and other interfaces | `chunk-formats-and-storage-audit` (packs-and-performance) |
| `format-commit-graph` | Developer-facing file formats, protocols and other interfaces | `chunk-formats-and-storage-audit` (packs-and-performance) |
| `format-index` | Developer-facing file formats, protocols and other interfaces | `chunk-formats-and-storage-audit` (packs-and-performance) |
| `format-pack` | Developer-facing file formats, protocols and other interfaces | `chunk-formats-and-storage-audit` (packs-and-performance) |
| `format-signature` | Developer-facing file formats, protocols and other interfaces | `verifying-trust-and-revocation` (signing-and-releases) |
| `protocol-capabilities` | Developer-facing file formats, protocols and other interfaces | `packet-lines-and-capabilities` (protocols-and-negotiation) |
| `protocol-common` | Developer-facing file formats, protocols and other interfaces | `packet-lines-and-capabilities` (protocols-and-negotiation) |
| `protocol-http` | Developer-facing file formats, protocols and other interfaces | `http-protocol-and-tracing` (protocols-and-negotiation) |
| `protocol-pack` | Developer-facing file formats, protocols and other interfaces | `filters-shallows-and-pack-transfer` (protocols-and-negotiation) |
| `protocol-v2` | Developer-facing file formats, protocols and other interfaces | `protocol-v2` (protocols-and-negotiation) |
| `filter-repo` | External commands, from the `git` add-on | `extracting-and-rewriting-history` (migration-and-history-repair) |
| `lfs` | External commands, from the `git` add-on | `lfs-and-large-binary-content` (monorepo-operations) |

## 10. Open items

- **The node's Git version — settled on 2026-10-19.** `git --version` in the node says
  `git version 2.53.0`, on Ubuntu 26.04.1; `git help -a` prints 170 entries. The three subjects
  that sat near the line are all in: `git refs` (so reftable and `git refs migrate`), `scalar`,
  and the experimental interfaces `replay`, `last-modified`, `repo`, `diff-pairs` and `backfill`.
  Two notes for the lessons: `git survey` is not in this build, so nothing teaches it, and the
  version is Ubuntu's, so a lesson that turns on an experimental interface says which release
  brought it.
- **The fixtures to build before the lessons.** Seeded bare repositories and histories; a CGI
  adapter for `git http-backend` and a static HTTP server, both on loopback; an SMTP sink that
  keeps what `send-email` hands it; a local LFS transfer; event JSON and cached actions for `act`;
  and a same-node registry and deployment fixtures for the delivery module. All of them are small
  programs in the course's `shared/`, and none needs the network.
- **The `hosted-project-workflows` module** is the one most at risk of teaching a stand-in instead
  of Git. Its lessons are written last, after the modules whose checks are plain Git, so that each
  one can be cut back to the part that is really Git if the stand-in starts carrying the lesson.
