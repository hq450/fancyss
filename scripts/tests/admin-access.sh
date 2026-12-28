#!/usr/bin/env bash
# Check the fixed admission rules and private-field validation without router state.
set -eu
root=$(cd "$(dirname "$0")/../.." && pwd)
. "$root/fancyss/scripts/ss_admin_policy.sh"
accept() { "$@" || { echo "unexpected rejection: $1" >&2; exit 1; }; }
reject() { if "$@"; then echo "unexpected admission: $1" >&2; exit 1; fi; }

accept fss_admin_view_allowed shunt-node-refs 42
accept fss_admin_view_allowed shunt-preset-refs custom_preset_1
reject fss_admin_view_allowed shunt-node-refs 0
reject fss_admin_view_allowed shunt-preset-refs ../outside
accept fss_admin_control_allowed shunt-delete 42 stable_42
reject fss_admin_control_allowed shunt-delete 42
reject fss_admin_control_allowed shunt-delete 42 "a b"
reject fss_admin_control_allowed shunt-delete 42 token extra

for view in shunt-host shunt-monitor wan-dns wan-dns-slots rule-summary ping status status-native status-cache process shunt smartdns-cache chinadns-cache log-plugin log-subscribe log-runtime-status log-xray log-chinadns log-smartdns-audit log-smartdns-error test-cache test-backup test-live; do
    accept fss_admin_view_allowed "$view"
    reject fss_admin_view_allowed "$view" extra
done
for removed_view in history-foreign-file history-china-file history-foreign history-china; do
    reject fss_admin_view_allowed "$removed_view"
done
for view in apply-result apply-log apply-stream; do
    accept fss_admin_view_allowed "$view" 12345678
    reject fss_admin_view_allowed "$view" ../1
    reject fss_admin_view_allowed "$view" 123456789
    reject fss_admin_view_allowed "$view" 1 extra
done
for dns_idx in 1 2 3 4 5 6; do
    accept fss_admin_view_allowed log-dns "$dns_idx"
done
for bad_dns in '' 0 7 ../etc '1 2' abc; do
    reject fss_admin_view_allowed log-dns "$bad_dns"
done
reject fss_admin_control_allowed restart extra
for action in start restart stop status-settings test-auto test-warm node-direct-refresh test-start test-stop test-close test-clear; do
    accept fss_admin_control_allowed "$action"
    reject fss_admin_view_allowed "$action"
    reject fss_admin_control_allowed "$action" extra
done
for id in 1 13 237; do
    accept fss_admin_view_allowed test-node "$id"
    accept fss_admin_control_allowed test-single "$id"
done
for id in '' 0 001 12345678901 abc '1 2'; do
    reject fss_admin_view_allowed test-node "$id"
    reject fss_admin_control_allowed test-single "$id"
done
accept fss_admin_control_allowed subscribe 3 airport_1
accept fss_admin_control_allowed subscribe 5 0123456789abcdef0123456789abcdef
reject fss_admin_control_allowed subscribe 5 short
reject fss_admin_control_allowed subscribe 0 extra
reject fss_admin_control_allowed subscribe 3 'wrong/path'
accept fss_admin_control_allowed ack-heartbeat
reject fss_admin_control_allowed ack-heartbeat extra
reject fss_admin_view_allowed ack-heartbeat
accept fss_admin_control_allowed runtime-log-enable xray info 10
accept fss_admin_control_allowed runtime-log-enable xray warning 30
reject fss_admin_control_allowed runtime-log-enable xray debug 10
reject fss_admin_control_allowed runtime-log-enable xray info 99
accept fss_admin_control_allowed runtime-log-enable chinadns 10
reject fss_admin_control_allowed runtime-log-enable chinadns 20
accept fss_admin_control_allowed runtime-log-disable xray
accept fss_admin_control_allowed runtime-log-disable chinadns
reject fss_admin_control_allowed runtime-log-disable smartdns
accept fss_admin_control_allowed runtime-log-clear smartdns-audit
reject fss_admin_control_allowed runtime-log-clear plugin
reject fss_admin_control_allowed unknown-operation

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
# Exercise the actual jq filter. The stand-in native writer records just the
# request it would receive, and must be untouched on every validation failure.
. "$root/fancyss/scripts/ss_jq.sh"
. "$root/fancyss/scripts/ss_admin_fields.sh"
rpc_id=91372
curl() {
    local source
    for source in "$@"; do
        if [[ $source == @* ]]; then
            cp "${source#@}" "$tmp/written"
            jq -c '{result:(.id|tostring)}' "$tmp/written"
            return
        fi
    done
    return 1
}
printf '%s' '{"ss_basic_enable":"1","ss_basic_mode":"2"}' >"$tmp/fields"
accept fss_admin_fields_commit "$tmp" start ''
jq -e '.method=="dummy_script.sh" and .fields.ss_basic_enable=="1"' "$tmp/written" >/dev/null
for bad in '{"outside":"value"}' '{"ss_basic_enable":"0"}' '{"ss_basic_mode":[]}' '[]' '{} {}'; do
    rm -f "$tmp/written"
    printf '%s' "$bad" >"$tmp/fields"
    reject fss_admin_fields_commit "$tmp" start ''
    test ! -e "$tmp/written"
done
printf '%s' '{"ss_base64_links":"fixture"}' >"$tmp/fields"
accept fss_admin_fields_commit "$tmp" subscribe 4
reject fss_admin_fields_commit "$tmp" subscribe 3
printf '%s' '{"ss_basic_lt_web_time":"30","ss_basic_furl":"https://example.test/204"}' >"$tmp/fields"
accept fss_admin_control_allowed test-settings 3
reject fss_admin_control_allowed test-settings 4
accept fss_admin_fields_commit "$tmp" test-settings 3
printf '%s' '{"ss_basic_lt_web_time":"tomorrow"}' >"$tmp/fields"
reject fss_admin_fields_commit "$tmp" test-settings 0
printf '%s' '{"ss_basic_enable":"1"}' >"$tmp/fields"
reject fss_admin_fields_commit "$tmp" test-settings 0
printf '%s' '{"ss_basic_status_bg":"1","ss_basic_interval":"3","ss_basic_status_furl":"http://www.google.com/generate_204","ss_basic_status_curl":"http://connectivitycheck.platform.hicloud.com/generate_204"}' >"$tmp/fields"
accept fss_admin_fields_commit "$tmp" status-settings ''
printf '%s' '{"ss_basic_status_bg":"2"}' >"$tmp/fields"
reject fss_admin_fields_commit "$tmp" status-settings ''
printf '%s' '{"ss_basic_interval":"9"}' >"$tmp/fields"
reject fss_admin_fields_commit "$tmp" status-settings ''
printf '%s' '{"ss_basic_enable":"1"}' >"$tmp/fields"
reject fss_admin_fields_commit "$tmp" status-settings ''
accept fss_admin_view_allowed lan-clients
accept fss_admin_view_allowed lan-clients-refresh
accept fss_admin_view_allowed process-lite
accept fss_admin_view_allowed process-net
accept fss_admin_view_allowed process-probe
accept fss_admin_view_allowed log-vnode
accept fss_admin_control_allowed runtime-vnode-log-mode 1
accept fss_admin_control_allowed runtime-log-clear vnode
accept fss_admin_view_allowed update-check
accept fss_admin_view_allowed update-check-refresh
accept fss_admin_control_allowed update-settings
printf '%s' '{"ss_basic_update_channel":"all","ss_basic_update_proxy":"1","ss_basic_update_mirror":"custom","ss_basic_update_custom_mirror":"https://proxy.example.com/{url}"}' >"$tmp/fields"
accept fss_admin_fields_commit "$tmp" update-settings ''
printf '%s' '{"ss_basic_update_channel":"beta"}' >"$tmp/fields"
reject fss_admin_fields_commit "$tmp" update-settings ''
printf '%s' '{"ss_basic_update_mirror":"evil"}' >"$tmp/fields"
reject fss_admin_fields_commit "$tmp" update-settings ''
printf '%s' '{"ss_basic_update_custom_mirror":"http://insecure.example.com/"}' >"$tmp/fields"
reject fss_admin_fields_commit "$tmp" update-settings ''
printf '%s' '{"ss_basic_update_custom_mirror":"https://bad.example.com/;id"}' >"$tmp/fields"
reject fss_admin_fields_commit "$tmp" update-settings ''
printf '%s' '{"ss_basic_enable":"1"}' >"$tmp/fields"
reject fss_admin_fields_commit "$tmp" update-settings ''
fss_admin_touch_form "$tmp"
accept fss_admin_form_live "$tmp"
echo 0 >"$tmp/time"
reject fss_admin_form_live "$tmp"
# The browser expresses a full refresh with an empty selection. A previous
# legacy selection must only affect callers using the old dispatch contract.
source <(sed -n '/^sub_requested_profile() {/,/^}/p' "$root/fancyss/scripts/ss_node_subscribe.sh")
dbus() { test "$1:$2" = "get:ss_subscribe_profile_selected" && printf '%s' previous; }
SUB_PROFILE_TMP_SYNC_ID_KEY=ss_subscribe_profile_selected
SUB_SELECTED_PROFILE_ID=""
SUB_RPC_PROFILE_EXPLICIT=1
test -z "$(sub_requested_profile)"
SUB_SELECTED_PROFILE_ID=current
test "$(sub_requested_profile)" = current
SUB_SELECTED_PROFILE_ID=""
SUB_RPC_PROFILE_EXPLICIT=0
test "$(sub_requested_profile)" = previous
# Verify WS session binding, IP mismatch, logout revocation and TTL expiry.
ws_sess_dir="$tmp/ws-sess"
mkdir -m 700 "$ws_sess_dir"
if [ "$(id -u)" = 0 ]; then
    fss_ws_session_root="$ws_sess_dir"
    mock_login_ip="192.168.7.237"
    mock_autologout="10"
    nvram() {
        case "$1:$2" in
        get:login_ip_str) printf '%s\n' "$mock_login_ip" ;;
        get:http_autologout) printf '%s\n' "$mock_autologout" ;;
        esac
    }
    sess_a=$(printf 'a%.0s' $(seq 1 64))
    sess_b=$(printf 'b%.0s' $(seq 1 64))
    accept fss_ws_session_issue "$sess_a" "192.168.7.237"
    accept fss_ws_session_valid "$sess_a" "192.168.7.237"
    reject fss_ws_session_valid "$sess_a" "192.168.7.99"
    # New login revokes prior token on ASUSWRT.
    accept fss_ws_session_issue "$sess_b" "192.168.7.237"
    reject fss_ws_session_valid "$sess_a" "192.168.7.237"
    accept fss_ws_session_valid "$sess_b" "192.168.7.237"
    # Logout clears login_ip_str -> immediate revocation.
    mock_login_ip=""
    reject fss_ws_session_valid "$sess_b" "192.168.7.237"
    # Expired TTL -> rejected.
    mock_login_ip="192.168.7.237"
    printf '192.168.7.237 1\n' >"$ws_sess_dir/sess-$sess_b"
    reject fss_ws_session_valid "$sess_b" "192.168.7.237"
    unset -f nvram
fi
echo 'management operation and field admission checks passed'
