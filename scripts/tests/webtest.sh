#!/bin/sh
# Exercise the real dispatcher, mutex and RPC parser in a private filesystem.
# Supply a package root as $1 to check the installed shell dialect on a router.
set -eu
src=${1:-$(cd "$(dirname "$0")/../../fancyss" && pwd)}
src=$(cd "$src" && pwd)
test_dir=$(cd "$(dirname "$0")" && pwd)
umask 077
root=${TMPDIR:-/tmp}/fss-webtest-test.$$
mkdir "$root"
trap 'rm -rf "$root"' EXIT
cd "$root"
mkdir scripts upload
runner=sh
if type busybox >/dev/null 2>&1; then
    runner="busybox ash"
elif type bash >/dev/null 2>&1; then
    runner=bash
fi
for f in ss_admin ss_admin_fields ss_admin_policy ss_jq ss_webtest; do
    sed -e "s|/tmp/|$root/|g" -e "s|/koolshare/|$root/|g" \
        -e "s|/var/run/fancyss-admin|$root/forms|g" \
        -e "s/drwx------:0/drwx------:$(ls -nd . | awk '{print $3}')/" \
        -e "s|exec /bin/sh |exec $runner |" \
        -e '/^WEBTEST_ACTION=""/i . ./workers' \
        "$src/scripts/$f.sh" >"scripts/$f.sh"
done
cat >scripts/base.sh <<'SH'
dbus() {
    case "$1" in
    get) echo "${enabled:-2}" ;;
    set) echo "$2" >>writes ;;
    esac
}
http_response() { echo "$1" >response; }
SH
cp scripts/base.sh scripts/ss_base.sh
: >scripts/ss_webtest_gen.sh
echo 'fss_node_id_exists() { return 0; }' >scripts/ss_node_common.sh
cat >workers <<'SH'
ensure_latency_batch() { :; }
wt_runtime_cleanup() { echo cleanup >>events; }
clean_webtest() { echo destructive >>events; }
wt_kill_stale_batch_runners() { echo destructive >>events; }
wt_prepare_single_test_state() { :; }
single_test_node() { echo single >>events; hold; wt_single_lock_clear; }
hold() {
    n=0
    while [ ! -e release ] && [ "$n" -lt 20 ]; do sleep 1; n=$((n+1)); done
}
wt_init_reserved_ports() {
    echo "batch:$WT_PARTIAL_BATCH" >>events
    if [ "$WT_PARTIAL_BATCH" = 1 ]; then cp "$TMP2/partial_target_ids.txt" ids; fi
    hold
    WT_BATCH_FINALIZED=1
    rm -f webtest.lock webtest.pid
    exit 0
}
SH
run() { $runner scripts/ss_webtest.sh "$@"; }
await_file() {
    n=0
    until [ -e "$1" ]; do n=$((n+1)); [ "$n" -lt 8 ] || exit 1; sleep 1; done
}
release_job() {
    touch release
    n=0
    while [ -e webtest.lock ] || [ -e webtest.single.lock ]; do
        n=$((n+1)); [ "$n" -lt 8 ] || exit 1; sleep 1
    done
    rm -f release
}
# Neither a disabled cron nor a busy cron may clear results or change jobs.
echo '11>34' >upload/webtest.txt
(export enabled=0; run 2)
[ ! -e events ]
run 10 single_test 11
await_file events
run 2
[ "$(cat events)" = single ] && [ "$(cat upload/webtest.txt)" = '11>34' ] || exit 1
release_job
: >events
run 12 group_webtest '5.7-9'
await_file ids
cp upload/webtest.txt snapshot
run 2
cmp snapshot upload/webtest.txt
[ "$(cat events)" = batch:1 ]
release_job
# Multiple live contenders must result in just one winner, regardless of order.
: >events
run 2 & a=$!
run 2 & b=$!
run 13 manual_webtest & c=$!
run 14 group_webtest 9 & d=$!
await_file webtest.lock
sleep 1
release_job
wait "$a"; wait "$b"; wait "$c"; wait "$d"
[ "$(grep -c '^batch:' events)" = 1 ]
! grep -q destructive events || exit 1
# A dead owner must not permanently inhibit cron.
touch webtest.lock release
echo 99999999 >webtest.pid
run 2
[ "$(grep -c '^batch:' events)" = 2 ]
[ ! -e webtest.lock ]
echo "Webtest cron, single, group and simultaneous launches passed"

# A configuration edit with an unchanged identity still invalidates that
# ID in all three persisted results. Failed saves and other IDs survive.
sed -n '/^rebuild_nodes_identity() {/,/^}/p' "$src/scripts/ss_node_postsave.sh" >prune
sed -n '/^fss_prune_webtest_runtime_nodes() {/,/^}/p' "$src/scripts/ss_node_common.sh" >>prune
cat >>prune <<'SH'
fss_detect_storage_schema() { echo 2; }
fss_postsave_rebuild_identity_by_id() { [ "$1" = 3 ]; }
FSS_WEBTEST_RUNTIME_FILE=upload/webtest.txt
FSS_WEBTEST_RUNTIME_STREAM_FILE=upload/webtest.stream
FSS_WEBTEST_RUNTIME_BACKUP_FILE=upload/webtest_bakcup.txt
rebuild_nodes_identity 3,13
SH
printf '13>22\nstop>stop\n' >expected
for file in upload/webtest.txt upload/webtest.stream upload/webtest_bakcup.txt; do
    printf '3>10\n13>22\nstop>stop\n' >"$file"
done
$runner prune
for file in upload/webtest.txt upload/webtest.stream upload/webtest_bakcup.txt; do
    cmp expected "$file"
done
echo "Postsave pruning for unchanged identity passed"

# The same worker fixture accepts the UI-generated real RPCs on the host.
if [ -f "$test_dir/webtest.js" ] && type node >/dev/null 2>&1; then
    node "$test_dir/webtest.js" "$src" "$runner"
fi
