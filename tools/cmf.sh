#!/bin/bash
# `cmf`: put the newest CMF Map patch from Downloads on GitHub. GitHub then builds it, and AltStore on the phone
# offers it as an update (Sources: the CMF Map source). Set up once (Terminal):
#   echo "alias cmf='bash ~/Downloads/CMFR/tools/cmf.sh'" >> ~/.zshrc && source ~/.zshrc
set -uo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
PATCH=$(ls -t "$HOME"/Downloads/*.patch 2>/dev/null | head -1)
if [ -z "$PATCH" ]; then
  echo "No .patch in Downloads."
  exit 1
fi
cd "$REPO" || exit 1
git am --abort >/dev/null 2>&1
git pull --ff-only --quiet >/dev/null 2>&1
echo "Applying $(basename "$PATCH")…"
if ! git am --quiet "$PATCH"; then
  git am --abort >/dev/null 2>&1
  echo "That patch doesn't fit this copy of CMFR (nothing changed). Send it to Claude with this message."
  exit 1
fi
if ! git push --quiet; then
  echo "Applied here, but the push failed (internet, or GitHub sign-in). Run: cd $REPO && git push"
  exit 1
fi
# done with it: out of the way, so the next `cmf` takes the next one
mkdir -p "$HOME/Downloads/CMFR patches applied"
mv "$PATCH" "$HOME/Downloads/CMFR patches applied/"
echo "Pushed: $(git log -1 --format=%s)"
echo "GitHub is building it (about 10 minutes); then open AltStore on the phone and tap Update."
open "https://github.com/$(git remote get-url origin | sed -E 's#.*github.com[:/]##; s#\.git$##')/actions" >/dev/null 2>&1
