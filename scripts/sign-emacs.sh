#!/bin/sh
# Sign Emacs.app with this config's stable local identity.
#
# macOS privacy grants (Full Disk Access, Files and Folders, Automation) are keyed to
# the app's *code signature*.  The emacs-plus bundle is ad-hoc signed with no team id,
# so its designated requirement is a cdhash -- a hash of that one binary.  Every
# `brew upgrade emacs-plus@30' therefore produces a new hash and silently orphans the
# grants.  Signing with a fixed local certificate gives the requirement
#
#   identifier "org.gnu.Emacs" and certificate leaf = H"bd24..."
#
# which does not change when the binary does: re-run this after each upgrade and the
# existing Full Disk Access entry keeps applying.
#
# Usage: scripts/sign-emacs.sh
#        APP=/path/to/Emacs.app IDENTITY="other identity" scripts/sign-emacs.sh
set -e
cd "$(dirname "$0")/.."

IDENTITY=${IDENTITY:-Emacs Local Signing}
APP=${APP:-$(/opt/homebrew/bin/brew --prefix emacs-plus@30)/Emacs.app}

if ! security find-identity -v -p codesigning | grep -q "$IDENTITY"; then
  echo "no \"$IDENTITY\" code-signing identity in the login keychain;" >&2
  echo "see FORK.org, 'macOS permissions (TCC)', to recreate ~/.emacs.d/.signing/" >&2
  exit 1
fi

# The keg's Emacs.app is reached through /opt/homebrew/opt; sign the resolved bundle.
APP=$(cd "$APP" && pwd -P)
codesign --force --deep --sign "$IDENTITY" "$APP"
codesign --verify --deep --strict "$APP"
codesign -d -r- "$APP" 2>&1 | grep 'designated =>'