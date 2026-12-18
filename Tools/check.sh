#!/usr/bin/env bash
# Syntax-check every Lua file in the addon, and confirm the .toc lists them
# all. Run from anywhere:  Tools/check.sh
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
fail=0

echo "== luac syntax =="
while IFS= read -r f; do
	if out=$(luac5.1 -p "$f" 2>&1); then
		printf '  ok   %s\n' "$f"
	else
		printf '  FAIL %s\n    %s\n' "$f" "$out"
		fail=1
	fi
done < <(find . -name '*.lua' -not -path './.git/*' | sort)

echo
echo "== .toc covers every file =="
toc="Hearthbeat.toc"
for f in $(find . -name '*.lua' -not -path './.git/*' -not -path './Tools/*' -not -path './Tests/*' | sed 's|^\./||' | sort); do
	win=${f//\//\\}
	if grep -qiF "$win" "$toc"; then
		printf '  ok   %s\n' "$win"
	else
		printf '  MISSING from toc: %s\n' "$win"
		fail=1
	fi
done

echo
echo "== files listed in .toc that do not exist =="
while IFS= read -r line; do
	[ -z "$line" ] && continue
	case "$line" in \#*) continue ;; esac
	unix=${line//\\//}
	unix=$(printf '%s' "$unix" | tr -d '\r')
	if [ ! -f "$unix" ]; then
		printf '  MISSING file: %s\n' "$line"
		fail=1
	fi
done < <(grep -i '\.lua' "$toc")

echo
echo "== tests =="
for t in Tests/*.lua; do
	case "$t" in */mock_wow.lua) continue ;; esac
	printf '  %s: ' "$t"
	if out=$(lua5.1 "$t" 2>&1); then
		printf '%s\n' "$(printf '%s' "$out" | tail -1)"
	else
		printf 'FAILED\n%s\n' "$out"
		fail=1
	fi
done

echo
if command -v luacheck >/dev/null 2>&1; then
	echo "== luacheck =="
	luacheck . || fail=1
else
	echo "== luacheck not installed (optional): luarocks --local install luacheck =="
fi

echo
[ "$fail" -eq 0 ] && echo "ALL CHECKS PASSED" || echo "CHECKS FAILED"
exit "$fail"
