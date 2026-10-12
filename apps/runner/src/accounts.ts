/**
 * Accounts: whom a node runs a command as. A profile that names a user runs the learner's
 * terminal, checks and setup steps as that user, in /home/<user>; root runs the rest, and the
 * terminal the dock's switch opens as root. A profile without one runs everything as root.
 */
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
