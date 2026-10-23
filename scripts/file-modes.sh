#!/bin/sh
# Puts every tracked file back to the mode the index records.
#
# A file-sync tool watching this checkout (Syncthing, Dropbox, a mounted share) can hand every file
# back with the executable bit set. Two things go wrong when it does: `git status` fills with a
# thousand "mode change 100644 => 100755" entries and buries the real work, and the profile tests
# fail, because the sandbox image's modes are read off the disk (apps/runner/src/profiles.ts) and
# `etc/profile.d/switchyard.sh` is asserted to be 644. This touches no file's contents.
set -eu
cd "$(git rev-parse --show-toplevel)"
git -c core.quotePath=false ls-files -s | while read -r mode _ _ path; do
  case "$mode" in
    100755) chmod 755 "$path" ;;
    100644) chmod 644 "$path" ;;
  esac
done
left=$(git diff --summary | grep -c '^ mode change' || true)
echo "tracked file modes match the index again (mode changes left: $left)"
