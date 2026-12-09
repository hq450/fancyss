#!/usr/bin/env bash
set -euo pipefail

CURR_PATH="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RULE_FILE="${CURR_PATH}/rules.json.js"

now_ts() { TZ=CST-8 date +'%Y-%m-%d %H:%M'; }

file_mtime_ts() {
	local f="$1"
	local epoch
	epoch="$(stat -c %Y "$f" 2>/dev/null || stat -f %m "$f")"
	TZ=CST-8 date -d "@${epoch}" +'%Y-%m-%d %H:%M'
}

die() { echo "error: $*" >&2; exit 1; }

require_cmd() {
	local c
	for c in "$@"; do
		command -v "$c" >/dev/null 2>&1 || die "$c is required"
	done
}

curl_common_args() {
	# keep progress in terminal (stderr), keep body on stdout/file
	# shellcheck disable=SC2034
	CURL_ARGS=(-4 -fSL --connect-timeout 10 --max-time 300 --retry 3 --retry-delay 1 --retry-connrefused)
	if [ "${NO_PROGRESS:-0}" = "1" ]; then
		CURL_ARGS+=(-sS)
	else
		CURL_ARGS+=(--progress-bar)
	fi
}

reject_bad_download() {
	local file="$1"
	local label="${2:-$file}"
	[ -s "$file" ] || die "downloaded empty file: $label"
	if [ "$(LC_ALL=C tr -cd '\0' < "$file" | wc -c)" -gt 0 ]; then
		die "downloaded binary/corrupt payload: $label"
	fi
	if head -n 20 "$file" | grep -Eiq '<!doctype[[:space:]]+html|<html[[:space:]>]|<head[[:space:]>]|<title>|404:[[:space:]]*not[[:space:]]+found|502[[:space:]]+bad[[:space:]]+gateway|503[[:space:]]+service|access[[:space:]]+denied|rate[[:space:]]+limit|cf-error-details'; then
		die "downloaded HTML/error page instead of rule data: $label"
	fi
}

check_count_guard() {
	local label="$1"
	local new_count="$2"
	local min_floor="$3"
	local old_count="${4:-0}"
	[[ "$new_count" =~ ^[0-9]+$ ]] || die "invalid count for $label: $new_count"
	if [ "$new_count" -lt "$min_floor" ]; then
		die "$label count too low: $new_count < min $min_floor"
	fi
	if [ "${ALLOW_LARGE_DROP:-0}" != "1" ] && [[ "$old_count" =~ ^[0-9]+$ ]] && [ "$old_count" -ge 50 ]; then
		if [ $((new_count * 100)) -lt $((old_count * 60)) ]; then
			die "$label count dropped sharply: $old_count -> $new_count (>40% drop; set ALLOW_LARGE_DROP=1 to override)"
		fi
	fi
}

filter_valid_domains() {
	awk '
	{
		line = $0
		gsub(/\r/, "", line)
		sub(/#.*/, "", line)
		gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
		line = tolower(line)
		if (line == "") next
		if (line ~ /^([0-9]{1,3}\.){3}[0-9]{1,3}$/) next
		if (line ~ /^[a-z0-9-]+(\.[a-z0-9._-]+)*$/ && !seen[line]++) print line
	}'
}

curl_download() {
	local url="$1"
	local out="$2"
	local label="${3:-}"
	# shellcheck disable=SC2154
	if [ -n "$label" ]; then
		printf '==> %s\n' "$label" >&2
	fi
	curl "${CURL_ARGS[@]}" -o "$out" "$url"
	reject_bad_download "$out" "${label:-$url}"
}

curl_stdout() {
	local url="$1"
	local label="${2:-}"
	# shellcheck disable=SC2154
	if [ -n "$label" ]; then
		printf '==> %s\n' "$label" >&2
	fi
	curl "${CURL_ARGS[@]}" "$url"
}

md5_file() { md5sum "$1" | awk '{print $1}'; }
line_count() { awk 'END{print NR}' "$1"; }

gzip_deterministic() {
	local src="$1"
	local dest="$2"
	# -n: omit original name+timestamp for deterministic output
	gzip -n -9 -c "$src" >"$dest"
}

json_get() {
	local jq_expr="$1"
	jq -r "${jq_expr} // empty" "$RULE_FILE"
}

json_set_rule() {
	# Updates: .KEY.name/date/md5/count (+ optional count_ip)
	local key="$1"
	local name="$2"
	local date="$3"
	local md5="$4"
	local count="$5"
	local count_ip="${6:-}"

	if [ -n "$count_ip" ]; then
		jq --arg name "$name" --arg date "$date" --arg md5 "$md5" --arg count "$count" --arg count_ip "$count_ip" \
			".$key |= (.name=\$name | .date=\$date | .md5=\$md5 | .count=\$count | .count_ip=\$count_ip)" \
			"$RULE_FILE" | sponge "$RULE_FILE"
	else
		jq --arg name "$name" --arg date "$date" --arg md5 "$md5" --arg count "$count" \
			".$key |= (.name=\$name | .date=\$date | .md5=\$md5 | .count=\$count)" \
			"$RULE_FILE" | sponge "$RULE_FILE"
	fi
}

update_local_txt_rule() {
	# For local-maintained lists: only bump json when file content changed.
	local key="$1"
	local filename="$2"

	local path="${CURR_PATH}/${filename}"
	[ -f "$path" ] || : >"$path"

	local md5_new
	md5_new="$(md5_file "$path")"
	local md5_old
	md5_old="$(json_get ".$key.md5")"
	local count_new
	count_new="$(line_count "$path")"
	local count_old
	count_old="$(json_get ".$key.count")"
	local date_old
	date_old="$(json_get ".$key.date")"

	if [ -n "$md5_old" ] && [ "$md5_old" = "$md5_new" ]; then
		# keep date stable when content unchanged; but fix missing/wrong count/md5/name
		if [ "$count_old" != "$count_new" ] || [ -z "$date_old" ]; then
			local date_fix="$date_old"
			[ -n "$date_fix" ] || date_fix="$(file_mtime_ts "$path")"
			json_set_rule "$key" "$filename" "$date_fix" "$md5_new" "$count_new"
		fi
		return 0
	fi

	local date
	date="$(file_mtime_ts "$path")"
	json_set_rule "$key" "$filename" "$date" "$md5_new" "$count_new"
}

update_generated_txt_rule() {
	local key="$1"
	local filename="$2"
	local tmp_txt="$3"
	local extra_count_ip="${4:-}"

	local out="${CURR_PATH}/${filename}"
	local md5_new
	md5_new="$(md5_file "$tmp_txt")"

	local md5_old_file
	md5_old_file="$(md5sum "$out" 2>/dev/null | awk '{print $1}' || true)"
	if [ -n "$md5_old_file" ] && [ "$md5_old_file" = "$md5_new" ]; then
		# content unchanged: don't bump date, but ensure json has correct md5/count
		rm -f "$tmp_txt" || true
		chmod 0644 "$out" 2>/dev/null || true
		local date_old
		date_old="$(json_get ".$key.date")"
		local md5_old_json
		md5_old_json="$(json_get ".$key.md5")"
		local count_old
		count_old="$(json_get ".$key.count")"
		local count_new
		count_new="$(line_count "$out")"
		if [ -z "$date_old" ] || [ "$md5_old_json" != "$md5_new" ] || [ "$count_old" != "$count_new" ]; then
			local date_fix="$date_old"
			[ -n "$date_fix" ] || date_fix="$(file_mtime_ts "$out")"
			json_set_rule "$key" "$filename" "$date_fix" "$md5_new" "$count_new" "$extra_count_ip"
		fi
		return 0
	fi

	mv -f "$tmp_txt" "$out"
	chmod 0644 "$out" 2>/dev/null || true

	local date
	date="$(now_ts)"
	local count
	count="$(line_count "$out")"
	json_set_rule "$key" "$filename" "$date" "$md5_new" "$count" "$extra_count_ip"
}

update_generated_gz_rule() {
	# md5 stored for gz file; count stored for original text lines
	local key="$1"
	local gz_filename="$2"
	local tmp_txt="$3"

	local tmp_gz
	tmp_gz="$(mktemp)"
	gzip_deterministic "$tmp_txt" "$tmp_gz"
	gzip -t "$tmp_gz" || die "generated corrupt gzip for $gz_filename"

	local md5_new
	md5_new="$(md5_file "$tmp_gz")"
	local md5_old
	md5_old="$(json_get ".$key.md5")"

	if [ -n "$md5_old" ] && [ "$md5_old" = "$md5_new" ] && [ -f "${CURR_PATH}/${gz_filename}" ]; then
		rm -f "$tmp_gz"
		chmod 0644 "${CURR_PATH}/${gz_filename}" 2>/dev/null || true
		return 0
	fi

	mv -f "$tmp_gz" "${CURR_PATH}/${gz_filename}"
	chmod 0644 "${CURR_PATH}/${gz_filename}" 2>/dev/null || true
	local date
	date="$(now_ts)"
	local count
	count="$(line_count "$tmp_txt")"
	json_set_rule "$key" "$gz_filename" "$date" "$md5_new" "$count"
}

update_gfwlist() {
	local tmpdir="$1"
	local raw1="${tmpdir}/gfwlist_b64.txt"
	local list1="${tmpdir}/gfwlist_1.txt"
	local list2="${tmpdir}/gfwlist_2.txt"
	local merged="${tmpdir}/gfwlist_merged.txt"

	curl_download "https://raw.githubusercontent.com/Loukky/gfwlist-by-loukky/master/gfwlist.txt" "$raw1" "download gfwlist (Loukky)"
	python3 - "$raw1" >"$list1" <<'PY'
import base64, re, sys

raw = open(sys.argv[1], "rb").read()
try:
    decoded = base64.b64decode(raw)
    text = decoded.decode("utf-8", "ignore")
    if not text.lstrip().startswith("[AutoProxy"):
        text = raw.decode("utf-8", "ignore")
except Exception:
    text = raw.decode("utf-8", "ignore")

comment_re = re.compile(r"^\!|\[|^@@|^\d+\.\d+\.\d+\.\d+")
domain_re = re.compile(r"([\w\-\_]+\.[\w\.\-\_]+)[\/\*]*")
seen = set()
for line in text.splitlines():
    if comment_re.search(line):
        continue
    m = domain_re.search(line)
    if not m:
        continue
    seen.add(m.group(1))
for d in sorted(seen):
    sys.stdout.write(d + "\n")
PY

	curl_download "https://raw.githubusercontent.com/pexcn/daily/gh-pages/gfwlist/gfwlist.txt" "$list2" "download gfwlist extra (pexcn)"

	check_count_guard "gfwlist(Loukky)" "$(line_count "$list1")" 1000 0
	check_count_guard "gfwlist(pexcn)" "$(line_count "$list2")" 1000 0

	cat "$list1" "$list2" \
		| filter_valid_domains \
		| sort -u >"$merged"

	# asus asd detect these domains
	sed -i '/hasi\./d' "$merged"
	sed -i '/v2ex/d' "$merged"
	sed -i '/apple\.com/d' "$merged"
	sed -i '/m-team/d' "$merged"
	sed -i '/windowsupdate/d' "$merged"

	check_count_guard "gfwlist" "$(line_count "$merged")" 3000 "$(json_get '.gfwlist.count')"
	update_generated_gz_rule "gfwlist" "gfwlist.gz" "$merged"
	rm -f "${CURR_PATH}/gfwlist.txt" || true
}

update_chnlist_and_related() {
	local tmpdir="$1"
	local chn_conf="${tmpdir}/chnlist.conf"
	local apple_conf="${tmpdir}/apple.china.conf"
	local google_conf="${tmpdir}/google.china.conf"
	local chn_txt="${tmpdir}/chnlist.txt"
	local apple_txt="${tmpdir}/apple_china.txt"
	local google_txt="${tmpdir}/google_china.txt"

	curl_download "https://raw.githubusercontent.com/felixonmars/dnsmasq-china-list/master/accelerated-domains.china.conf" "$chn_conf" "download chnlist (accelerated-domains)"
	curl_download "https://raw.githubusercontent.com/felixonmars/dnsmasq-china-list/master/apple.china.conf" "$apple_conf" "download apple china domains"
	curl_download "https://raw.githubusercontent.com/felixonmars/dnsmasq-china-list/master/google.china.conf" "$google_conf" "download google china domains"

	grep -q '^server=/' "$chn_conf" || die "accelerated-domains.china.conf missing server=/ entries"
	grep -q '^server=/' "$apple_conf" || die "apple.china.conf missing server=/ entries"
	grep -q '^server=/' "$google_conf" || die "google.china.conf missing server=/ entries"

	cat "$chn_conf" "$apple_conf" "$google_conf" \
		| sed '/^#/d' \
		| sed 's/server=\/\.//g' \
		| sed 's/server=\///g' \
		| sed -r 's/\/\S{1,30}//g' \
		| filter_valid_domains \
		| sort -u >"$chn_txt"
	check_count_guard "chnlist" "$(line_count "$chn_txt")" 50000 "$(json_get '.chnlist.count')"
	update_generated_gz_rule "chnlist" "chnlist.gz" "$chn_txt"
	rm -f "${CURR_PATH}/chnlist.txt" || true

	cat "$apple_conf" \
		| sed '/^#/d' \
		| sed 's/server=\/\.//g' \
		| sed 's/server=\///g' \
		| sed -r 's/\/\S{1,30}//g' \
		| filter_valid_domains \
		| sort -u >"$apple_txt"
	check_count_guard "apple_china" "$(line_count "$apple_txt")" 50 "$(json_get '.apple_china.count')"
	update_generated_txt_rule "apple_china" "apple_china.txt" "$apple_txt"

	cat "$google_conf" \
		| sed '/^#/d' \
		| sed 's/server=\/\.//g' \
		| sed 's/server=\///g' \
		| sed -r 's/\/\S{1,30}//g' \
		| filter_valid_domains \
		| sort -u >"$google_txt"
	check_count_guard "google_china" "$(line_count "$google_txt")" 30 "$(json_get '.google_china.count')"
	update_generated_txt_rule "google_china" "google_china.txt" "$google_txt"
}

update_cdn_test() {
	local tmpdir="$1"
	local raw="${tmpdir}/cdn_test_raw.txt"
	local tmp="${tmpdir}/cdn_test.txt"
	curl_download "https://raw.githubusercontent.com/felixonmars/dnsmasq-china-list/master/cdn-testlist.txt" "$raw" "download cdn test list"
	filter_valid_domains <"$raw" | sort -u >"$tmp"
	check_count_guard "cdn_test" "$(line_count "$tmp")" 30 "$(json_get '.cdn_test.count')"
	update_generated_txt_rule "cdn_test" "cdn_test.txt" "$tmp"
}

count_ipv4_total() {
	awk -F "/" '{if ($2 == "") $2 = 32;sum += 2^(32-$2)};END {printf "%.0f\n", sum}'
}

ensure_apnic_delegated() {
	local tmpdir="$1"
	local apnic_raw="${tmpdir}/delegated-apnic-latest"
	if [ ! -s "$apnic_raw" ]; then
		curl_download "https://ftp.apnic.net/stats/apnic/delegated-apnic-latest" "$apnic_raw" "download apnic delegated"
		grep -q '^apnic|CN|ipv4|' "$apnic_raw" || die "apnic delegated missing CN ipv4 records"
		grep -q '^apnic|CN|ipv6|' "$apnic_raw" || die "apnic delegated missing CN ipv6 records"
	fi
	printf '%s\n' "$apnic_raw"
}

update_chnroute() {
	local tmpdir="$1"
	local misakaio="${tmpdir}/misakaio.txt"
	local apnic="${tmpdir}/apnic.txt"
	local mon17="${tmpdir}/17mon.txt"
	local ipip="${tmpdir}/ipip.txt"
	local maxmind="${tmpdir}/maxmind.txt"
	local merged="${tmpdir}/chnroute.txt"
	local apnic_raw
	apnic_raw="$(ensure_apnic_delegated "$tmpdir")"

	curl_download "https://raw.githubusercontent.com/misakaio/chnroutes2/master/chnroutes.txt" "$misakaio" "download chnroute source (misakaio)"
	sed -i '/^#/d;/^$/d' "$misakaio"
	check_count_guard "chnroute(misakaio)" "$(line_count "$misakaio")" 500 0

	awk -F'|' '$2=="CN" && $3=="ipv4" { printf("%s/%d\n", $4, 32-log($5)/log(2)) }' "$apnic_raw" >"$apnic"
	check_count_guard "chnroute(apnic)" "$(line_count "$apnic")" 1000 0

	curl_download "https://raw.githubusercontent.com/17mon/china_ip_list/refs/heads/master/china_ip_list.txt" "$mon17" "download chnroute source (17mon)"
	sed -i '/^#/d;/^$/d' "$mon17"
	check_count_guard "chnroute(17mon)" "$(line_count "$mon17")" 500 0

	curl_download "https://raw.githubusercontent.com/firehol/blocklist-ipsets/refs/heads/master/ipip_country/ipip_country_cn.netset" "$ipip" "download chnroute source (firehol ipip)"
	curl_download "https://raw.githubusercontent.com/firehol/blocklist-ipsets/refs/heads/master/geolite2_country/country_cn.netset" "$maxmind" "download chnroute source (firehol maxmind)"

	# keep only valid ipv4 routes (CIDR or single IP), avoid accidental matches from non-data content
	sed -i '/^#/d;/^$/d' "$ipip" "$maxmind"
	check_count_guard "chnroute(ipip)" "$(line_count "$ipip")" 500 0
	check_count_guard "chnroute(maxmind)" "$(line_count "$maxmind")" 500 0

	cat "$misakaio" "$apnic" "$mon17" "$ipip" "$maxmind" \
		| awk -F/ '
			/^([0-9]{1,3}\.){3}[0-9]{1,3}(\/[0-9]{1,2})?$/ {
				n = split($1, o, ".")
				if (n != 4 || o[1]+0>255 || o[2]+0>255 || o[3]+0>255 || o[4]+0>255) next
				if (NF == 2 && ($2+0 < 0 || $2+0 > 32)) next
				print $0
			}' \
		| iprange >"$merged"

	check_count_guard "chnroute" "$(line_count "$merged")" 2000 "$(json_get '.chnroute.count')"
	local ip_count
	ip_count="$(count_ipv4_total <"$merged")"
	check_count_guard "chnroute_ips" "$ip_count" 100000000 "$(json_get '.chnroute.count_ip')"
	update_generated_txt_rule "chnroute" "chnroute.txt" "$merged" "$ip_count"
}

update_chnroute6() {
	local tmpdir="$1"
	local tmp="${tmpdir}/chnroute6.txt"
	local apnic_raw
	apnic_raw="$(ensure_apnic_delegated "$tmpdir")"
	awk -F'|' '$2=="CN" && $3=="ipv6" { printf("%s/%s\n", $4, $5) }' "$apnic_raw" \
		| grep -E '^[0-9a-fA-F:]+/[0-9]{1,3}$' \
		| sort -u >"$tmp"
	check_count_guard "chnroute6" "$(line_count "$tmp")" 500 "$(json_get '.chnroute6.count')"
	update_generated_txt_rule "chnroute6" "chnroute6.txt" "$tmp"
}

update_adslist() {
	local tmpdir="$1"
	local tmp_txt="${tmpdir}/adslist.txt"
	local raw="${tmpdir}/ads_domains.txt"

	curl_download "https://anti-ad.net/domains.txt" "$raw" "download adslist (anti-ad)"
	filter_valid_domains <"$raw" | sort -u >"$tmp_txt"
	check_count_guard "adslist" "$(line_count "$tmp_txt")" 20000 "$(json_get '.adslist.count')"
	update_generated_gz_rule "adslist" "adslist.gz" "$tmp_txt"
}

verify_rules_ng_integrity() {
	jq -e . "$RULE_FILE" >/dev/null 2>&1 || die "invalid json after update: $RULE_FILE"
	local key name md5 actual
	for key in gfwlist chnlist adslist chnroute chnroute6 apple_china google_china cdn_test udplist rotlist white_list black_list block_list; do
		name="$(json_get ".$key.name")"
		md5="$(json_get ".$key.md5")"
		[ -n "$name" ] && [ -f "${CURR_PATH}/${name}" ] || die "missing rule file for $key: $name"
		actual="$(md5_file "${CURR_PATH}/${name}")"
		[ "$actual" = "$md5" ] || die "md5 mismatch for $name: actual=$actual json=$md5"
		case "$name" in
		*.gz) gzip -t "${CURR_PATH}/${name}" || die "corrupt gzip file: $name" ;;
		esac
	done
}

update_all() {
	require_cmd curl jq sponge gzip md5sum awk sed sort iprange python3 stat
	curl_common_args
	[ -f "$RULE_FILE" ] || echo '{}' >"$RULE_FILE"
	jq -e . "$RULE_FILE" >/dev/null 2>&1 || die "invalid json: $RULE_FILE"

	RULES_TMPDIR="$(mktemp -d)"
	trap 'rm -rf "${RULES_TMPDIR:-}"' EXIT

	update_gfwlist "$RULES_TMPDIR"
	update_chnlist_and_related "$RULES_TMPDIR"
	update_adslist "$RULES_TMPDIR"
	update_chnroute "$RULES_TMPDIR"
	update_chnroute6 "$RULES_TMPDIR"
	update_cdn_test "$RULES_TMPDIR"

	# local-maintained lists
	update_local_txt_rule "udplist" "udplist.txt"
	update_local_txt_rule "rotlist" "rotlist.txt"
	update_local_txt_rule "white_list" "white_list.txt"
	update_local_txt_rule "black_list" "black_list.txt"
	update_local_txt_rule "block_list" "block_list.txt"
	verify_rules_ng_integrity
}

clean_generated() {
	rm -f \
		"${CURR_PATH}/gfwlist.gz" \
		"${CURR_PATH}/chnlist.gz" \
		"${CURR_PATH}/adslist.gz" \
		"${CURR_PATH}/chnroute.txt" \
		"${CURR_PATH}/chnroute6.txt" \
		"${CURR_PATH}/apple_china.txt" \
		"${CURR_PATH}/google_china.txt" \
		"${CURR_PATH}/cdn_test.txt"
}

case "${1:-update}" in
	update)
		update_all
		;;
	clean)
		clean_generated
		;;
	*)
		die "usage: $0 [update|clean] (set NO_PROGRESS=1 to hide curl progress)"
		;;
esac
