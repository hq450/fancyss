#!/bin/sh
# Run the startup guard and real rules_ng2 updater in a private filesystem.
# With a package root argument, use its platform-specific geotool.
set -eu
if [ "$#" = 1 ]; then
    src=$(cd "$1" && pwd)
    geotool=$src/bin/geotool
else
    repo=$(cd "$(dirname "$0")/../.." && pwd)
    src=$repo/fancyss
    geotool="$repo/binaries/geotool/geotool-v$(cat "$repo/tool/geotool/VERSION")-linux-x86_64"
fi
umask 077
tmp=${TMPDIR:-/tmp}/fss-rules-test.$$
mkdir "$tmp"
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
mkdir -p ks/ss/rules ks/scripts ks/bin storage remote
ln -s "$geotool" ks/bin/geotool
cp -a "$src/ss/rules_ng2" storage/live
ln -s ../../storage/live ks/ss/rules_ng2
cp -a storage/live/. remote/
sed -n '/^# Recover an interrupted/,/^unset FSS_RULE_APPLY/p' "$src/ss/ssconfig.sh" |
    sed "s#/koolshare/#$tmp/ks/#g" >startup
sed -e "s#/koolshare/#$tmp/ks/#g" -e "s#/var/lock/#$tmp/#g" -e "s#/tmp/fancyss-rules#$tmp/fancyss-rules#g" \
    "$src/scripts/ss_rule_update.sh" >ks/scripts/ss_rule_update.sh
: >ks/scripts/ss_cron.sh
cat >ks/scripts/base.sh <<'SH'
dbus() { echo 0; }
sync() { :; }
mv() {
    if [ "$1" = "$next" ] && [ "$2" = "$rules" ] && [ -f fail-once ]; then
        rm fail-once
        return 1
    fi
    "$(which mv)" "$@"
}
SH
cat >ks/scripts/ss_update_common.sh <<'SH'
update_log() { echo "$*" >&2; }
fss_socks_listener() { return 1; }
update_fetch() { cp "remote/${1#"$URL_MAIN"/}" "$2"; }
SH
runner=sh
if type busybox >/dev/null 2>&1; then runner="busybox ash"; fi
startup() { $runner startup "$@"; }
update() { $runner ks/scripts/ss_rule_update.sh "$@"; }
live=storage/live
old=$live.batch-old
next=$live.batch-next
manifest=meta/rule_counts.json
echo original >"$live/probe"

# A legacy rules/ directory always exists. The symlink target can be absent
# between renames, or still be the uncommitted candidate after the second.
for action in start restart apply start_nat failover; do
    mv "$live" "$old"
    mkdir "$next"
    startup "$action"
    [ "$(cat "$live/probe")" = original ]
    [ ! -e "$next" ]
    [ ! -e "$old" ]
    mv "$live" "$old"
    mkdir "$live"
    echo candidate >"$live/probe"
    (export FSS_RULE_APPLY=1; startup "$action")
    [ "$(cat "$live/probe")" = candidate ]
    [ -d "$old" ]
    startup "$action"
    [ "$(cat "$live/probe")" = original ]
    [ ! -e "$old" ]
done
mkdir "$next"
startup apply
[ ! -e "$next" ]
[ -L ks/ss/rules_ng2 ]
rm ks/ss/rules_ng2
mv "$live" ks/ss/rules_ng2.batch-old
startup restart
mv ks/ss/rules_ng2 "$live"
ln -s ../../storage/live ks/ss/rules_ng2

# Never promote an unverified next slot when both original and backup are absent.
mv "$live" storage/saved
mkdir "$next"
if startup start; then exit 1; fi
[ ! -e "$live" ]
mv storage/saved "$live"
startup start

# Metadata-only update, a damaged download, then a failed directory swap and retry.
jq '.date="first fixture"' "$live/$manifest" >"remote/$manifest"
update update
cmp "$live/$manifest" "remote/$manifest"
cp "$live/$manifest" expected
cp "$live/dat/geoip.dat" original-ip
echo broken >remote/dat/geoip.dat
if update force; then exit 1; fi
cmp "$live/dat/geoip.dat" original-ip
cmp "$live/$manifest" expected
cp original-ip remote/dat/geoip.dat
jq '.date="second fixture"' expected >"remote/$manifest"
touch fail-once
if update update; then exit 1; fi
cmp "$live/$manifest" expected
[ ! -e "$next" ]
[ ! -e "$old" ]
[ ! -e fail-once ]
update update
cmp "$live/$manifest" "remote/$manifest"
[ "$(cat "$live/probe")" = original ]
echo 'Rule directory recovery, geodata checks and retry passed'
