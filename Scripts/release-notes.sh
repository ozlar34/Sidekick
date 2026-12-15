#!/bin/zsh
# Print the CHANGELOG.md section of one version, for a GitHub Release body.
#
#   Scripts/release-notes.sh <version>        e.g. Scripts/release-notes.sh 1.5.2 (a leading v is allowed)
#
# The section is everything under "## [<version>]" up to the next "## [" heading
# or the link list at the end of the file. Exits 1 when the section is missing or empty.

set -e

VERSION="${1#v}"
if [ -z "$VERSION" ]; then
    echo "usage: Scripts/release-notes.sh <version>" >&2
    exit 1
fi

CHANGELOG="$(dirname "$0")/../CHANGELOG.md"
if [ ! -f "$CHANGELOG" ]; then
    echo "error: CHANGELOG.md not found" >&2
    exit 1
fi

NOTES="$(awk -v heading="## [$VERSION]" '
    index($0, heading) == 1 && (length($0) == length(heading) || substr($0, length(heading) + 1, 1) == " ") { found = 1; next }
    found && (/^## \[/ || /^\[[^]]*\]: /) { exit }
    found { print }
' "$CHANGELOG")"

# Drop blank lines at the start and end; fail when nothing else is left.
NOTES="$(print -r -- "$NOTES" | awk 'NF { started = 1 } started' | awk '{ lines[NR] = $0 } NF { last = NR } END { for (i = 1; i <= last; i++) print lines[i] }')"

if [ -z "$NOTES" ]; then
    echo "error: CHANGELOG.md has no section \"## [$VERSION]\", or it is empty. Add the release notes for $VERSION before tagging." >&2
    exit 1
fi

print -r -- "$NOTES"
