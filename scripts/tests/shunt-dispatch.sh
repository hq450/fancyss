#!/usr/bin/env bash
# B23. Exercise the actual legacy form, signature grouping and v2 barrier.
set -eu
repo=$(cd "$(dirname "$0")/../.." && pwd)
dir=$(mktemp -d)
trap 'rm -r "$dir"' EXIT
cd "$dir"
mkdir -p ks/{scripts,ss} lock
sed -e "s|/koolshare|$dir/ks|g" -e "s|/var/run/fancyss-|$dir/state-|g" \
	"$repo/fancyss/scripts/ss_partial_apply.sh" >ks/scripts/ss_partial_apply.sh
. ./ks/scripts/ss_partial_apply.sh
. "$repo/fancyss/scripts/ss_shunt_dispatch.sh"
sed -n '/^start_fancyss_shunt_hot(){/,/^}/p' "$repo/fancyss/scripts/ss_config.sh" |
	sed -e "s|/koolshare|$dir/ks|g" -e "s|/var/lock|$dir/lock|g" >worker
. ./worker
echo_date() { :; }
start_fancyss() { echo full >>calls; }
dbus() {
	case "$1" in
	list) cat "$2.db" ;;
	get) sed -n "s/^$2=//p" ss.db ;;
	*) echo "unexpected DBus write" >&2; exit 1 ;;
	esac
}
cat >ss.db <<'EOF'
ss_basic_enable=1
ss_basic_mode=7
ss_basic_status=1
ss_basic_shunt_rules=old
ss_basic_rule_update_time=4
ss_basic_chng=1
ss_acl_mode_1=2
EOF
: >fss_.db
echo 'echo hot >>calls' >ks/scripts/ss_shunt_hot_reload.sh
cat >ks/ss/ssconfig.sh <<'EOF'
flock -n 9 || exit 1
echo "$1" >>calls
EOF
# The real service takes the runtime lock anew, after the API writer exits.
sed -i "1i exec 9>$dir/lock/koolss.lock" ks/ss/ssconfig.sh
save_apply_signature "$(apply_settings_signature)"
sed -i 's/rules=old/rules=new/' ss.db
start_fancyss_shunt_hot
[ "$(cat calls)" = hot ]
[ "$(saved_apply_scope "$(apply_settings_signature)")" = unchanged ]
: >calls
sed -i 's/time=4/time=5/;s/chng=1/chng=2/;s/mode_1=2/mode_1=0/;s/rules=new/rules=third/' ss.db
start_fancyss_shunt_hot
[ "$(cat calls)" = $'hot\napply' ]
[ "$(saved_apply_scope "$(apply_settings_signature)")" = acl-cron-dns ]
save_apply_signature "$(apply_settings_signature)"
: >calls
echo ss_basic_unrecognized=1 >>ss.db
start_fancyss_shunt_hot
[ "$(cat calls)" = full ]
echo '{"routing":{"rules":[{"ruleTag":"fss_default","domain":["fss_m_dummy"]}]}}' >ks/ss/xray.json
if apply_v2_active; then exit 1; fi
echo '{"routing":{"rules":[{"ruleTag":"fss_socks_in","inboundTag":["socks-in"],"outboundTag":"proxy1"},{"ruleTag":"fss_api_in","inboundTag":["api-in"],"outboundTag":"api"}]}}' >ks/ss/xray.json
apply_v2_active
echo '{"routing":{"rules":[{"ruleTag":"fss_m_2_tv_video_domain","outboundTag":"proxy2"}]}}' >ks/ss/xray.json
apply_v2_active
: >calls
start_fancyss_shunt_hot
[ "$(cat calls)" = apply ]
plan_saved_settings
[ "$scope" = advanced ]
rc=0
apply_tiered_scopes || rc=$?
[ "$rc" = 2 ]
echo 'PASS legacy hot, pending ACL/cron/DNS, unexpected core, v2 detection and missing confirmation'
# An earlier preview does not authorize a new action of the same tier.
echo '{"ok":true,"tier":1,"planId":"c","confirmation":{"planId":"c"},"actions":{"routing":true},"hasAnyDiff":true}' >preview
echo '{"operation":"apply","hot":true,"cron":0,"dns":"a"}' >old
echo '{"operation":"apply","hot":true,"cron":1,"dns":"b"}' >next
echo '{"api":true,"healthy":true}' >facts
tier_plan preview old next facts >proof
jq -e '.tier==3 and .steps==["cron","dns","routing"]' proof >/dev/null
echo '{"api":true,"healthy":true,"firewall":true}' >facts
tier_plan preview old next facts >actual
if tier_recheck proof actual; then exit 1; fi
jq '.api=false' facts >unavailable
tier_plan preview old next unavailable >actual
jq -e '.tier==4 and .steps==["cron","restart"]' actual >/dev/null
if tier_recheck proof actual; then exit 1; fi
echo 'PASS merged service scopes, stale equal-tier steps and higher interruption rejected'
