#!/bin/sh
# Authenticated HTTP actions carry prospective fields as data, outside the
# software centre's eager top-level "fields" writer. Validate before committing.
fss_admin_fields_root=/var/run/fancyss-admin
fss_admin_private_root() {
	umask 077
	mkdir -p "$1" && [ ! -L "$1" ] &&
		[ "$(ls -nd "$1" | awk '{print $1 ":" $3}')" = drwx------:0 ]
}
fss_admin_new_form() {
	local token
	fss_admin_private_root "$fss_admin_fields_root" || return 1
	token=$(fss_admin_random)
	fss_admin_token "$token" && mkdir "$fss_admin_fields_root/$token" || return 1
	echo "$token"
}
fss_admin_part_ok() {
	[ -n "$1" ] && [ "${#1}" -le 512 ] || return 1
	case "$1" in *[!A-Za-z0-9+/=]*) return 1 ;; esac
}
fss_admin_fields_commit() {
	local dir="$1" op="$2" action="$3" inner jq_bin
	jq_bin=$(fss_pick_jq_bin) || return 1
	inner=$((80000000+$$%10000000))
	[ "$inner" != "$rpc_id" ] || inner=$((inner+1))
	# Keep values on the pipe and in private tmpfs. The existing native writer
	# preserves the storage semantics for legacy fields and schema2 blobs.
	"$jq_bin" -ces --arg op "$op" --arg action "$action" --argjson id "$inner" '
		def valid_key:
			if $op == "test-settings" then
				IN("ss_basic_furl","ss_basic_curl","ss_basic_lt_web_time","ss_basic_lt_cru_opts","ss_basic_lt_cru_time")
			elif $op == "status-settings" then
				IN("ss_basic_status_bg","ss_basic_interval","ss_basic_status_furl","ss_basic_status_curl")
			elif $op == "update-settings" then
				IN("ss_basic_update_channel","ss_basic_update_proxy","ss_basic_update_mirror","ss_basic_update_custom_mirror")
			elif $op == "smartdns-cache-save" then
				IN("ss_basic_smrt_cache_cfg","ss_basic_smrt_nocache")
			elif $op == "smartdns-custom-save" then
				IN("ss_basic_smrt_custom_chn","ss_basic_smrt_custom_gfw")
			elif $op == "smartdns-dns-apply" then
				IN("ss_basic_smrt_chn_dns","ss_basic_smrt_gfw_dns","ss_basic_smrt_custom_chn","ss_basic_smrt_custom_gfw")
			elif $op == "chinadns-cache-save" then
				IN("ss_basic_chng_cache_cfg","ss_basic_chng_nocache")
			elif $op == "router-proxy-save" then
				IN("ss_basic_router_domains")
			elif $op == "sniff-exclude-save" then
				IN("ss_basic_sniff_exclude")
			elif $op == "subscribe" and $action == "4" then . == "ss_base64_links"
			elif $op == "subscribe" and ($action == "2" or $action == "3") then
				test("^(ss_online_links|ssr_subscribe_mode|ss_basic_(online_links_proxy|sub_ai|sub_node_log|sub_keep_info_node|online_ua|node_update(_day|_hr)?|include|exclude|hy2_(up_speed|dl_speed|tfo_switch|cg_opt)))\\z")
			elif $op == "subscribe" then false
			else test("^(ss_|ssconf_|ssr_|fss_)[a-zA-Z0-9_]+\\z") end;
		select(length==1) | .[0] | select(type=="object")
		| select(all(to_entries[]; (.key|valid_key) and (.value|type=="string" or type=="number" or type=="boolean")))
		| select((has("ss_basic_enable")|not) or .ss_basic_enable==(if $op=="stop" then "0" else "1" end))
		| select($op!="test-settings" or all(to_entries[];
			if .key=="ss_basic_furl" or .key=="ss_basic_curl" then (.value|test("^https?://[^[:space:]]+\\z") or .=="")
			else (.value|tostring|test("^[0-9]+\\z")) end))
		| select($op!="status-settings" or all(to_entries[];
			if .key=="ss_basic_status_bg" then (.value|tostring|test("^[01]\\z"))
			elif .key=="ss_basic_interval" then (.value|tostring|test("^[1-5]\\z"))
			else (.value|type=="string") and ((.value|test("^https?://[^[:space:]]+\\z")) or .value=="") end))
		| select($op!="update-settings" or all(to_entries[];
			if .key=="ss_basic_update_channel" then (.value|type=="string") and (.value|IN("stable","all"))
			elif .key=="ss_basic_update_proxy" then (.value|tostring|test("^[01]\\z"))
			elif .key=="ss_basic_update_mirror" then (.value|type=="string") and (.value|IN("auto","github","ghfast","ghproxy","custom"))
			else (.value|type=="string") and (.value=="" or ((.value|length)<=256 and (.value|test("^https://[A-Za-z0-9._~:/?#@!%+,=-]+(\\{url\\}[A-Za-z0-9._~:/?#@!%+,=-]*)?\\z")))) end))
		| select(($op!="smartdns-cache-save" and $op!="chinadns-cache-save" and $op!="router-proxy-save" and $op!="sniff-exclude-save") or all(to_entries[];
			(.value|type=="string") and (.value|test("^[A-Za-z0-9+/=]*\\z"))))
		| select(($op!="smartdns-custom-save" and $op!="smartdns-dns-apply") or all(to_entries[];
			(.value|type=="string") and (.value|test("^(j1:[A-Za-z0-9+/=]+)?\\z"))))
		| {id:$id,method:"dummy_script.sh",params:[],fields:.}
	' "$dir/fields" >"$dir/native.json" || return 1
	# A stale page cannot use the generic settings endpoint as a second
	# writer once the verified v2 store owns routing.
	if [ -e /koolshare/configs/fancyss/shunt-ledger/archive.json ] ||
		[ -e /koolshare/configs/fancyss/shunt-ledger/txn.json ]; then
		"$jq_bin" -e '.fields|keys|all(test("^(ss_acl_|ss_basic_shunt_)")|not)' "$dir/native.json" >/dev/null || return 1
	fi
	local reply
	reply=$(curl -fsS --noproxy '*' --max-time 30 -H 'Content-Type: application/json' --data-binary "@$dir/native.json" http://127.0.0.1:3030/_api/) || return 1
	printf '%s' "$reply" | "$jq_bin" -e --arg id "$inner" '(.result|tostring)==$id' >/dev/null
}

# Expire abandoned large forms five minutes after their last accepted chunk.
fss_admin_touch_form() {
	cut -d. -f1 /proc/uptime >"$1/time.$$" && mv -f "$1/time.$$" "$1/time"
}
fss_admin_form_live() {
	local now last
	now=$(cut -d. -f1 /proc/uptime) && read -r last <"$1/time" || return 1
	fss_admin_uint "$last" && [ "$((now-last))" -ge 0 ] && [ "$((now-last))" -lt 300 ]
}

# Dedicated transport. Never concatenate profile fragments into DBus fields.
fss_profile_part() {
	local data="$1" size="$2"
	[ "${#data}" = "$size" ] && [ "$size" -le 2048 ] || return 1
	case "$data" in ''|*[!A-Za-z0-9+/=]*) return 1 ;; esac
	printf '%s' "$data"
}
