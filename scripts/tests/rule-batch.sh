#!/usr/bin/env bash
# Exercise the release format and every on-disk directory-switch state.
set -eu
repo=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
sed -n '/^resolve_rules_dir() {/,/^}/p' "$repo/fancyss/scripts/ss_rule_update.sh" |
	sed 's|path=/koolshare/ss/rules|path="$PWD/linked-rules"|' >resolve
sed -n '/^recover_rules() {/,/^case "\$#:\$1:\$2" in/{ /^case "\$#:\$1:\$2" in/!p; }' \
	"$repo/fancyss/scripts/ss_rule_update.sh" >functions
cat >check <<'SH'
. "$1/fancyss/scripts/ss_listeners.sh"
. ./functions
. ./resolve
mkdir storage
ln -s storage/missing linked-rules
[ "$(resolve_rules_dir)" = "$PWD/storage/missing" ] || exit 1
rules="$PWD/rules"
old=$rules.batch-old
next=$rules.batch-next
manifest=rules.json.js
work="$PWD/work"
mkdir "$work" "$rules"
update_log() { echo "$*" >&2; }
dbus() { echo 0; }
echo original >"$rules/probe"

# No commit, missing live directory, and switch before commit: keep old data.
mkdir "$next"; echo partial >"$next/probe"
recover_rules && [ "$(cat "$rules/probe")" = original ] && [ ! -d "$next" ] || exit 1
mv "$rules" "$old"; mkdir "$next"; echo candidate >"$next/probe"
recover_rules && [ "$(cat "$rules/probe")" = original ] || exit 1
mv "$rules" "$old"; mkdir "$rules"; echo candidate >"$rules/probe"
recover_rules && [ "$(cat "$rules/probe")" = original ] || exit 1
# Once committed, the leftover disposable slot cannot overwrite the new files.
mv "$rules" "$next"; mkdir "$rules"; echo committed >"$rules/probe"
recover_rules && [ "$(cat "$rules/probe")" = committed ] && [ ! -d "$next" ] || exit 1

cp -a "$1/rules_ng/." "$rules"
cp -a "$rules/." baseline
jq '.adslist.date="new fixture date"' "$rules/$manifest" >online
update_proxy=0
URL_MAIN=https://fixture.invalid
update_fetch() {
	case "$1" in */rules.json.js) cp online "$2" ;; *) cp "$1" "$2" ;; esac
}
# All existing bodies match, including IPv4 hosts without an explicit mask
# and the one-line black_list.txt with no trailing newline. Change metadata.
run_rules update && recover_rules && [ "$(jq -r .adslist.date "$rules/$manifest")" = "new fixture date" ] || exit 1
cmp "$rules/udplist.txt" baseline/udplist.txt || exit 1

# Fail the final rename after live -> old. The actual worker's EXIT handler
# must restore the previous directory and release staging, ready for a retry.
jq '.adslist.date="another date"' "$rules/$manifest" >online
cp "$rules/$manifest" expected
mv() {
	if [ "$1" = "$next" ] && [ "$2" = "$rules" ] && [ -e fail-once ]; then
		rm fail-once; return 1
	fi
	command mv "$@"
}
touch fail-once
rule_worker update && exit 1
cmp expected "$rules/$manifest" && [ ! -e "$next" ] && [ ! -e "$old" ] || exit 1
rule_worker update && [ "$(jq -r .adslist.date "$rules/$manifest")" = "another date" ] || exit 1
SH
if command -v busybox >/dev/null; then busybox ash check "$repo"; else sh check "$repo"; fi
echo 'Rule batch recovery and retry passed.'
