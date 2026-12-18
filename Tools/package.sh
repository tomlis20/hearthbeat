#!/usr/bin/env bash
# Build a CurseForge-ready release zip.
#
#   Tools/package.sh            package the committed HEAD
#   Tools/package.sh --dirty    package the working tree instead
#
# CurseForge (and WoW itself) require the archive to contain exactly ONE
# top-level folder, named after the addon, holding a .toc of the SAME name:
#
#   Hearthbeat/Hearthbeat.toc      <- correct
#   hearthbeat-0.5.2/Hearthbeat.toc  <- rejected: "Folder hearthbeat-0.5.2
#                                       needs a file named hearthbeat-0.5.2.toc"
#
# The zip FILE may be called anything; only the folder inside it matters.
set -euo pipefail

ADDON="Hearthbeat"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

DIRTY=0
[ "${1:-}" = "--dirty" ] && DIRTY=1

VERSION=$(sed -n 's/^## Version:[[:space:]]*//p' "$ADDON.toc" | tr -d '\r')
if [ -z "$VERSION" ]; then
	echo "Could not read '## Version:' from $ADDON.toc" >&2
	exit 1
fi

OUT="$ROOT/../$ADDON-$VERSION.zip"
rm -f "$OUT"

if [ "$DIRTY" -eq 1 ]; then
	# Stage the working tree into a temp index so export-ignore still applies.
	TMP=$(mktemp -d)
	trap 'rm -rf "$TMP"' EXIT
	GIT_INDEX_FILE="$TMP/index" git add -A
	TREE=$(GIT_INDEX_FILE="$TMP/index" git write-tree)
	git archive --format=zip -9 --prefix="$ADDON/" "$TREE" -o "$OUT"
else
	if ! git diff --quiet HEAD -- . || [ -n "$(git ls-files --others --exclude-standard)" ]; then
		echo "Working tree is not clean; packaging HEAD anyway." >&2
		echo "Use --dirty to package uncommitted changes." >&2
	fi
	git archive --format=zip -9 --prefix="$ADDON/" HEAD -o "$OUT"
fi

# --- verify what we just built -------------------------------------------
fail=0
entries=$(unzip -Z1 "$OUT")

tops=$(printf '%s\n' "$entries" | cut -d/ -f1 | sort -u)
if [ "$tops" != "$ADDON" ]; then
	echo "FAIL: archive must hold exactly one top-level folder named '$ADDON'" >&2
	printf '  found: %s\n' $tops >&2
	fail=1
fi

if ! printf '%s\n' "$entries" | grep -qx "$ADDON/$ADDON.toc"; then
	echo "FAIL: $ADDON/$ADDON.toc missing from the archive" >&2
	fail=1
fi

# Every Lua file the .toc loads must actually be in the zip.
while IFS= read -r line; do
	line=$(printf '%s' "$line" | tr -d '\r')
	case "$line" in '' | \#*) continue ;; esac
	unix=${line//\\//}
	if ! printf '%s\n' "$entries" | grep -qx "$ADDON/$unix"; then
		echo "FAIL: .toc lists '$line' but it is not in the archive" >&2
		fail=1
	fi
done < <(grep -i '\.lua' "$ADDON.toc")

echo
if [ "$fail" -eq 0 ]; then
	echo "Built $(cd "$(dirname "$OUT")" && pwd)/$(basename "$OUT")"
	echo "  $ADDON/$ADDON.toc, version $VERSION, $(printf '%s\n' "$entries" | grep -c '[^/]$') files"
	echo "PACKAGE OK"
else
	echo "PACKAGE FAILED" >&2
fi
exit "$fail"
