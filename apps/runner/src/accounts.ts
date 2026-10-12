/**
 * Accounts: whom a node runs a command as. A profile that names a user runs the learner's
 * terminal, checks and setup steps as that user, in /home/<user>; root runs the rest, and the
 * terminal the dock's switch opens as root. A profile without one runs everything as root.
 */
import path from "node:path"

import type { Profile } from "@switchyard/kit/profile"
import type { TermAs } from "@switchyard/kit/protocol"

export interface Account {
  user: string
  home: string
}

export const ROOT: Account = { user: "root", home: "/root" }

/** the profile's user, in their home; root where it names none, or where root is asked for */
export function accountOf(p: Profile, as: TermAs = "user"): Account {
  return as === "user" && p.user ? { user: p.user, home: `/home/${p.user}` } : ROOT
}

/** what a login sets for the account, which docker exec does not */
export const accountEnv = (a: Account) => [`HOME=${a.home}`, `USER=${a.user}`, `LOGNAME=${a.user}`]

/** whom a file written at `file` goes to: the account, under its home; "" elsewhere, and for root */
export function ownerOf(file: string, a: Account): string {
  if (a.user === "root") return ""
  return path.posix.normalize(file).startsWith(`${a.home}/`) ? a.user : ""
}

/**
 * What `write` runs as root: sh -c WRITE_SCRIPT sh FILE CONTENT MODE OWNER. It makes the file's
 * folder, writes the file and sets its mode; with an owner, the file, or the highest folder it
 * made with everything in it, goes to that account, so nothing it leaves in a home is root's.
 */
export const WRITE_SCRIPT = [
  'top=$1 d=$(dirname "$1")',
  'while [ ! -e "$d" ]; do top=$d d=$(dirname "$d"); done',
  'mkdir -p "$(dirname "$1")" && printf %s "$2" > "$1" && chmod "$3" "$1" || exit',
  '[ -z "$4" ] || chown -R "$4": "$top"',
].join("\n")
