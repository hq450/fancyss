#!/bin/sh

set -eu
export LC_ALL=C

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname "$0")" && pwd)"
REPO_ROOT="$(CDPATH= cd -- "${SCRIPT_DIR}/.." && pwd)"
SOURCE_ROOT="${REPO_ROOT}/rules_ng2"
TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/fss_geodata_assets.XXXXXX")"
RULES_ROOT="${TMP_DIR}/rules_ng2"
SITE_DIR="${RULES_ROOT}/site"
IP_DIR="${RULES_ROOT}/ip"
META_DIR="${RULES_ROOT}/meta"
ASSETS_JSON="${META_DIR}/assets.json"
PRESETS_JSON="${META_DIR}/presets.json"
COUNTS_JSON="${META_DIR}/rule_counts.json"
PKG_RULES_ROOT="${REPO_ROOT}/fancyss/ss/rules_ng2"
MANIFEST_FILE="${REPO_ROOT}/fancyss/res/shunt_manifest.json.js"
DO_FETCH=1

cleanup() {
	rm -rf "${TMP_DIR}"
}
trap cleanup EXIT INT TERM

need_cmd() {
	command -v "$1" >/dev/null 2>&1 || {
		echo "missing dependency: $1" >&2
		exit 1
	}
}

usage() {
	cat <<-'EOF'
	usage: scripts/update_geodata_assets.sh [--no-fetch]

	  --no-fetch   do not pull remote/local generated sources again; only
	               regenerate manifest and package assets from existing site/ip sources.
	EOF
}

while [ "$#" -gt 0 ]
do
	case "$1" in
	--no-fetch)
		DO_FETCH=0
		;;
	-h|--help)
		usage
		exit 0
		;;
	*)
		echo "unknown argument: $1" >&2
		usage >&2
		exit 1
		;;
	esac
	shift
done

need_cmd jq
need_cmd awk
need_cmd sort
need_cmd curl

cp -a "${SOURCE_ROOT}" "${RULES_ROOT}"

reject_bad_download() {
	local file="$1"
	local label="${2:-$file}"
	if [ ! -s "$file" ]; then
		echo "downloaded empty file: ${label}" >&2
		return 1
	fi
	if [ "$(LC_ALL=C tr -cd '\0' < "$file" | wc -c)" -gt 0 ]; then
		echo "downloaded binary/corrupt payload: ${label}" >&2
		return 1
	fi
	if head -n 20 "$file" | grep -Eiq '<!doctype[[:space:]]+html|<html[[:space:]>]|<head[[:space:]>]|<title>|404:[[:space:]]*not[[:space:]]+found|502[[:space:]]+bad[[:space:]]+gateway|503[[:space:]]+service|access[[:space:]]+denied|rate[[:space:]]+limit|cf-error-details'; then
		echo "downloaded HTML/error page instead of rule data: ${label}" >&2
		return 1
	fi
}

fetch_url() {
	curl -fsSL --connect-timeout 20 --max-time 180 --retry 3 --retry-delay 2 --retry-connrefused -o "$2" "$1" || return 1
	reject_bad_download "$2" "$1"
}

check_category_guard() {
	local family="$1"
	local id="$2"
	local new_file="$3"
	local old_file="${SOURCE_ROOT}/${family}/${id}.txt"
	local new_count old_count min_floor=1

	new_count="$(awk 'END{print NR+0}' "$new_file")"
	case "${family}:${id}" in
	site:cn) min_floor=50000 ;;
	site:gfw) min_floor=3000 ;;
	site:proxy) min_floor=5000 ;;
	site:block-list) min_floor=100 ;;
	site:apple-cn) min_floor=50 ;;
	site:google-cn) min_floor=30 ;;
	site:cdn-test) min_floor=30 ;;
	site:rotlist) min_floor=10 ;;
	ip:cn) min_floor=2500 ;;
	esac

	if [ "${new_count}" -lt "${min_floor}" ]; then
		echo "category ${family}/${id} count too low: ${new_count} < min ${min_floor}" >&2
		return 1
	fi

	if [ "${ALLOW_LARGE_DROP:-0}" != "1" ] && [ -s "${old_file}" ]; then
		old_count="$(awk 'END{print NR+0}' "$old_file")"
		if [ "${old_count}" -ge 20 ] && [ $((new_count * 100)) -lt $((old_count * 60)) ]; then
			echo "category ${family}/${id} dropped sharply: ${old_count} -> ${new_count} (>40% drop; set ALLOW_LARGE_DROP=1 to override)" >&2
			return 1
		fi
	fi
}

verify_geodata_artifacts() {
	local geotool_bin=""
	geotool_bin="$(pick_host_geotool 2>/dev/null || true)"
	[ -s "${RULES_ROOT}/dat/geosite.dat" ] || { echo "missing compiled geosite.dat" >&2; return 1; }
	[ -s "${RULES_ROOT}/dat/geoip.dat" ] || { echo "missing compiled geoip.dat" >&2; return 1; }
	jq -e . "${COUNTS_JSON}" >/dev/null 2>&1 || { echo "invalid rule_counts.json" >&2; return 1; }

	local gs_actual gs_meta gi_actual gi_meta
	gs_actual="$(md5sum "${RULES_ROOT}/dat/geosite.dat" | awk '{print $1}')"
	gi_actual="$(md5sum "${RULES_ROOT}/dat/geoip.dat" | awk '{print $1}')"
	gs_meta="$(jq -r '.dat["geosite.dat"].md5 // empty' "${COUNTS_JSON}")"
	gi_meta="$(jq -r '.dat["geoip.dat"].md5 // empty' "${COUNTS_JSON}")"
	[ -n "${gs_meta}" ] && [ "${gs_actual}" = "${gs_meta}" ] || { echo "geosite.dat md5 mismatch: ${gs_actual} vs ${gs_meta}" >&2; return 1; }
	[ -n "${gi_meta}" ] && [ "${gi_actual}" = "${gi_meta}" ] || { echo "geoip.dat md5 mismatch: ${gi_actual} vs ${gi_meta}" >&2; return 1; }

	if [ -n "${geotool_bin}" ]; then
		"${geotool_bin}" stat -i "${RULES_ROOT}/dat/geosite.dat" -c cn,gfw,apple-cn,google-cn,block-list,rotlist,cdn-test > "${TMP_DIR}/verify_site.tsv" || {
			echo "geotool stat verification failed on geosite.dat" >&2
			return 1
		}
		for cat_name in cn gfw apple-cn google-cn block-list rotlist cdn-test; do
			got="$(awk -F'\t' -v c="$cat_name" 'tolower($1)==c{print $2}' "${TMP_DIR}/verify_site.tsv")"
			exp="$(jq -r --arg c "$cat_name" '.site[$c].total // 0' "${COUNTS_JSON}")"
			if [ "${got:-0}" -le 0 ] || [ "${got:-0}" != "${exp}" ]; then
				echo "geosite.dat verification failed for ${cat_name}: got=${got:-0} exp=${exp}" >&2
				return 1
			fi
		done
		v4_got="$("${geotool_bin}" geoip-stat -i "${RULES_ROOT}/dat/geoip.dat" -c cn --ipv4 | awk -F'\t' 'tolower($1)=="cn"{print $2}')"
		v6_got="$("${geotool_bin}" geoip-stat -i "${RULES_ROOT}/dat/geoip.dat" -c cn --ipv6 | awk -F'\t' 'tolower($1)=="cn"{print $2}')"
		v4_exp="$(jq -r '.ip.cn.ipv4 // 0' "${COUNTS_JSON}")"
		v6_exp="$(jq -r '.ip.cn.ipv6 // 0' "${COUNTS_JSON}")"
		if [ "${v4_got:-0}" -le 0 ] || [ "${v4_got:-0}" != "${v4_exp}" ] || [ "${v6_got:-0}" -le 0 ] || [ "${v6_got:-0}" != "${v6_exp}" ]; then
			echo "geoip.dat verification failed for cn: v4=${v4_got:-0}/${v4_exp} v6=${v6_got:-0}/${v6_exp}" >&2
			return 1
		fi
	fi
}

pick_host_geotool() {
	local ver="" host_bin="" cand=""
	if [ "$(uname -m)" = x86_64 ]; then
		if [ -r "${REPO_ROOT}/tool/geotool/VERSION" ]; then
			ver="$(cat "${REPO_ROOT}/tool/geotool/VERSION" 2>/dev/null || true)"
			host_bin="${REPO_ROOT}/binaries/geotool/geotool-v${ver}-linux-x86_64"
			if [ -x "${host_bin}" ]; then
				printf '%s\n' "${host_bin}"
				return 0
			fi
		fi
		for cand in "${REPO_ROOT}"/binaries/geotool/geotool-v*-linux-x86_64; do
			if [ -x "${cand}" ]; then
				host_bin="${cand}"
			fi
		done
		if [ -n "${host_bin}" ] && [ -x "${host_bin}" ]; then
			printf '%s\n' "${host_bin}"
			return 0
		fi
	fi
	if [ -x "${REPO_ROOT}/tool/geotool/zig-out/bin/geotool" ]; then
		printf '%s\n' "${REPO_ROOT}/tool/geotool/zig-out/bin/geotool"
		return 0
	fi
	if command -v geotool >/dev/null 2>&1; then
		command -v geotool
		return 0
	fi
	return 1
}

tsv_to_simple_json() {
	jq -Rn '
		reduce inputs as $line ({};
			($line | split("\t")) as $parts
			| if ($parts | length) >= 2 and ($parts[0] | length) > 0
				then . + { ($parts[0] | ascii_downcase): { total: ($parts[1] | tonumber) } }
				else .
				end
		)
	'
}

tsv_to_ip_json() {
	jq -n \
		--argjson total "$(cat "$1")" \
		--argjson ipv4 "$(cat "$2")" \
		--argjson ipv6 "$(cat "$3")" '
		((((($total | keys_unsorted) + ($ipv4 | keys_unsorted) + ($ipv6 | keys_unsorted)) | unique)) as $keys
		| reduce $keys[] as $key ({};
			.[$key] = {
				total: ($total[$key].total // 0),
				ipv4: ($ipv4[$key].total // 0),
				ipv6: ($ipv6[$key].total // 0)
			}
		))
	'
}

build_count_summary() {
	local geotool_bin=""
	local site_json="{}"
	local ip_json="{}"
	local summary_tmp="${TMP_DIR}/rule_counts.json"
	local source="wc"

	geotool_bin="$(pick_host_geotool 2>/dev/null || true)"
	if [ -n "${geotool_bin}" ] && [ -s "${RULES_ROOT}/dat/geosite.dat" ] && [ -s "${RULES_ROOT}/dat/geoip.dat" ]; then
		source="geotool"
		"${geotool_bin}" stat -i "${RULES_ROOT}/dat/geosite.dat" > "${TMP_DIR}/site_stats.tsv"
		"${geotool_bin}" geoip-stat -i "${RULES_ROOT}/dat/geoip.dat" > "${TMP_DIR}/ip_stats_total.tsv"
		"${geotool_bin}" geoip-stat -i "${RULES_ROOT}/dat/geoip.dat" --ipv4 > "${TMP_DIR}/ip_stats_v4.tsv"
		"${geotool_bin}" geoip-stat -i "${RULES_ROOT}/dat/geoip.dat" --ipv6 > "${TMP_DIR}/ip_stats_v6.tsv"
		site_json="$(tsv_to_simple_json < "${TMP_DIR}/site_stats.tsv")"
		tsv_to_simple_json < "${TMP_DIR}/ip_stats_total.tsv" > "${TMP_DIR}/ip_total.json"
		tsv_to_simple_json < "${TMP_DIR}/ip_stats_v4.tsv" > "${TMP_DIR}/ip_v4.json"
		tsv_to_simple_json < "${TMP_DIR}/ip_stats_v6.tsv" > "${TMP_DIR}/ip_v6.json"
		ip_json="$(tsv_to_ip_json "${TMP_DIR}/ip_total.json" "${TMP_DIR}/ip_v4.json" "${TMP_DIR}/ip_v6.json")"
	else
		find "${SITE_DIR}" -maxdepth 1 -type f -name '*.txt' | sort | while IFS= read -r file
		do
			asset_id="$(basename "${file}" .txt)"
			count="$(awk '{ sub(/#.*/, ""); if (NF) n++ } END { print n+0 }' "${file}")"
			printf '%s\t%s\n' "${asset_id}" "${count:-0}"
		done > "${TMP_DIR}/site_stats.tsv"
		find "${IP_DIR}" -maxdepth 1 -type f -name '*.txt' | sort | while IFS= read -r file
		do
			asset_id="$(basename "${file}" .txt)"
			awk -v id="${asset_id}" '
				BEGIN { total = 0; v4 = 0; v6 = 0 }
				{
					line = $0
					gsub(/\r/, "", line)
					sub(/#.*/, "", line)
					gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
					if (line == "") next
					total++
					if (line ~ /:/) v6++
					else v4++
				}
				END {
					printf "%s\t%d\t%d\t%d\n", id, total, v4, v6
				}
			' "${file}"
		done > "${TMP_DIR}/ip_stats.tsv"
		site_json="$(tsv_to_simple_json < "${TMP_DIR}/site_stats.tsv")"
		ip_json="$(jq -Rn '
			reduce inputs as $line ({};
				($line | split("\t")) as $parts
				| if ($parts | length) >= 4 and ($parts[0] | length) > 0
					then . + {
						($parts[0] | ascii_downcase): {
							total: ($parts[1] | tonumber),
							ipv4: ($parts[2] | tonumber),
							ipv6: ($parts[3] | tonumber)
						}
					}
					else .
					end
			)
		' < "${TMP_DIR}/ip_stats.tsv")"
	fi

	local chnroute_ipv4_ips="0"
	if [ -s "${IP_DIR}/cn.txt" ]; then
		chnroute_ipv4_ips="$(awk -F/ '
			/:/ || /^[[:space:]]*#/ || /^[[:space:]]*$/ { next }
			{
				prefix = (NF == 1 ? 32 : $2 + 0)
				if (prefix < 0 || prefix > 32) next
				size = 1
				for (i = prefix; i < 32; i++) size *= 2
				n += size
			}
			END { printf "%.0f", n + 0 }
		' "${IP_DIR}/cn.txt")"
	fi
	local geosite_md5="" geosite_size="0" geoip_md5="" geoip_size="0"
	if [ -s "${RULES_ROOT}/dat/geosite.dat" ]; then
		geosite_md5="$(md5sum "${RULES_ROOT}/dat/geosite.dat" | awk '{print $1}')"
		geosite_size="$(wc -c < "${RULES_ROOT}/dat/geosite.dat" | tr -d '[:space:]')"
	fi
	if [ -s "${RULES_ROOT}/dat/geoip.dat" ]; then
		geoip_md5="$(md5sum "${RULES_ROOT}/dat/geoip.dat" | awk '{print $1}')"
		geoip_size="$(wc -c < "${RULES_ROOT}/dat/geoip.dat" | tr -d '[:space:]')"
	fi
	local gen_date=""
	gen_date="$(TZ=UTC-8 date +%Y-%m-%d)"

	jq -n \
		--arg source "${source}" \
		--arg date "${gen_date}" \
		--argjson chnroute_ipv4_ips "${chnroute_ipv4_ips:-0}" \
		--arg geosite_md5 "${geosite_md5}" \
		--argjson geosite_size "${geosite_size:-0}" \
		--arg geoip_md5 "${geoip_md5}" \
		--argjson geoip_size "${geoip_size:-0}" \
		--argjson site "${site_json}" \
		--argjson ip "${ip_json}" \
		--slurpfile presets "${PRESETS_JSON}" '
		{
			generated_at: ((($ENV.SOURCE_DATE_EPOCH // "") | select(length > 0) | tonumber) // (now | floor)),
			date: $date,
			source: $source,
			dat: {
				"geosite.dat": { md5: $geosite_md5, size: $geosite_size },
				"geoip.dat": { md5: $geoip_md5, size: $geoip_size }
			},
			site: $site,
			ip: ($ip | if .cn then .cn.ipv4_ips = $chnroute_ipv4_ips else . end),
			preset: (
				reduce $presets[0][] as $preset ({};
					.[$preset.id] = {
						site_assets: ($preset.site // []),
						ip_assets: ($preset.ip // []),
						site_count: ([($preset.site // [])[] | ($site[.]?.total // 0)] | add // 0),
						ip_count: ([($preset.ip // [])[] | ($ip[.]?.total // 0)] | add // 0),
						total: (([($preset.site // [])[] | ($site[.]?.total // 0)] | add // 0) + ([($preset.ip // [])[] | ($ip[.]?.total // 0)] | add // 0))
					}
				)
			)
		}
	' > "${summary_tmp}"
	if [ -s "${COUNTS_JSON}" ] && jq -e --slurpfile old "${COUNTS_JSON}" \
		'del(.generated_at, .date) == ($old[0] | del(.generated_at, .date))' "${summary_tmp}" >/dev/null; then
		return 0
	fi
	mv -f "${summary_tmp}" "${COUNTS_JSON}"
}

normalize_site_tokens() {
	awk '
	function emit(prefix, value, key) {
		gsub(/^[[:space:]]+|[[:space:]]+$/, "", value)
		gsub(/^[*.]+/, "", value)
		if (value == "") return
		key = prefix ":" value
		if (!seen[key]++) print key
	}
	{
		line = $0
		gsub(/\r/, "", line)
		sub(/#.*/, "", line)
		gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
		if (line == "") next
		line = tolower(line)
		if (line ~ /^full:/) {
			emit("full", substr(line, 6))
		} else if (line ~ /^domain:/) {
			emit("domain", substr(line, 8))
		} else if (line ~ /^keyword:/) {
			value = substr(line, 9)
			gsub(/^[[:space:]]+|[[:space:]]+$/, "", value)
			if (value ~ /^[a-z0-9._-]+$/) emit("keyword", value)
		} else if (line ~ /^regexp:/ || line ~ /^regex:/) {
			next
		} else if (line ~ /^[a-z0-9._-]+(\.[a-z0-9._-]+)+$/) {
			emit("domain", line)
		}
	}'
}

normalize_site_domain_list_custom() {
	awk -F ',' '
	function emit(prefix, value, key) {
		gsub(/^[[:space:]]+|[[:space:]]+$/, "", value)
		gsub(/^[*.]+/, "", value)
		if (value == "") return
		key = prefix ":" value
		if (!seen[key]++) print key
	}
	BEGIN { IGNORECASE = 1 }
	/^[[:space:]]*#/ || /^[[:space:]]*$/ { next }
	{
		type = tolower($1)
		value = tolower($2)
		gsub(/\r/, "", value)
		if (type == "domain") {
			emit("full", value)
		} else if (type == "domain-suffix") {
			emit("domain", value)
		} else if (type == "domain-keyword") {
			gsub(/^[[:space:]]+|[[:space:]]+$/, "", value)
			if (value ~ /^[a-z0-9._-]+$/ && !seen["keyword:" value]++) print "keyword:" value
		} else if (type == "full") {
			emit("full", value)
		} else if (type == "keyword") {
			gsub(/^[[:space:]]+|[[:space:]]+$/, "", value)
			if (value ~ /^[a-z0-9._-]+$/ && !seen["keyword:" value]++) print "keyword:" value
		}
	}'
}

normalize_site_v2fly_dlc() {
	awk '
	function emit(prefix, value, key) {
		gsub(/^[[:space:]]+|[[:space:]]+$/, "", value)
		gsub(/^[*.]+/, "", value)
		if (value == "") return
		key = prefix ":" value
		if (!seen[key]++) print key
	}
	{
		line = $0
		gsub(/\r/, "", line)
		sub(/#.*/, "", line)
		gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
		if (line == "") next
		line = tolower(line)
		if (line ~ /^include:/ || line ~ /^regexp:/ || line ~ /^regex:/) next
		if (line ~ /(^|[[:space:]])@(telemetry|ads)([[:space:]]|$)/) next
		sub(/[[:space:]]+@.*$/, "", line)
		gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
		if (line == "") next
		if (line ~ /^full:/) {
			emit("full", substr(line, 6))
		} else if (line ~ /^domain:/) {
			emit("domain", substr(line, 8))
		} else if (line ~ /^keyword:/) {
			value = substr(line, 9)
			gsub(/^[[:space:]]+|[[:space:]]+$/, "", value)
			if (value ~ /^[a-z0-9._-]+$/ && !seen["keyword:" value]++) print "keyword:" value
		} else if (line ~ /^[a-z0-9._-]+(\.[a-z0-9._-]+)+$/) {
			emit("domain", line)
		}
	}'
}

normalize_site_666os() {
	awk '
	function emit(prefix, value, key) {
		gsub(/^[[:space:]]+|[[:space:]]+$/, "", value)
		gsub(/^[*.]+/, "", value)
		if (value == "") return
		key = prefix ":" value
		if (!seen[key]++) print key
	}
	{
		line = $0
		gsub(/\r/, "", line)
		sub(/#.*/, "", line)
		gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
		if (line == "") next
		line = tolower(line)
		if (line ~ /^regexp:/ || line ~ /^regex:/) next
		if (line ~ /^\+\./) {
			emit("domain", substr(line, 3))
		} else if (line ~ /^\./) {
			emit("domain", substr(line, 2))
		} else if (line ~ /^full:/) {
			emit("full", substr(line, 6))
		} else if (line ~ /^domain:/) {
			emit("domain", substr(line, 8))
		} else if (line ~ /^keyword:/) {
			value = substr(line, 9)
			gsub(/^[[:space:]]+|[[:space:]]+$/, "", value)
			if (value ~ /^[a-z0-9._-]+$/ && !seen["keyword:" value]++) print "keyword:" value
		} else if (line ~ /^[a-z0-9._-]+(\.[a-z0-9._-]+)+$/) {
			emit("full", line)
		}
	}'
}

normalize_site_plain_suffix() {
	awk '
	function emit(value, key) {
		gsub(/\r/, "", value)
		sub(/#.*/, "", value)
		gsub(/^[[:space:]]+|[[:space:]]+$/, "", value)
		gsub(/^[*.]+/, "", value)
		value = tolower(value)
		if (value == "") return
		if (value !~ /^[a-z0-9-]+(\.[a-z0-9._-]+)*$/) return
		key = "domain:" value
		if (!seen[key]++) print key
	}
	{ emit($0) }'
}

normalize_ip_plain() {
	awk '
	function valid_cidr(value) {
		return value ~ /^[0-9]{1,3}(\.[0-9]{1,3}){3}(\/[0-9]{1,2})?$/ || value ~ /^[0-9a-f:]+\/[0-9]{1,3}$/
	}
	{
		line = $0
		gsub(/\r/, "", line)
		sub(/#.*/, "", line)
		gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
		line = tolower(line)
		if (line == "") next
		if (line ~ /^ip-cidr:/) line = substr(line, 9)
		if (!valid_cidr(line)) next
		if (index(line, "/") == 0) line = line "/32"
		if (!seen[line]++) print line
	}'
}

emit_source() {
	family="$1"
	source_json="$2"
	type=$(printf '%s' "$source_json" | jq -r '.type')
	case "$family:$type" in
	site:remote_domain_list_custom)
		url=$(printf '%s' "$source_json" | jq -r '.url')
		fetch_url "$url" "${TMP_DIR}/source.raw" || return 1
		normalize_site_domain_list_custom < "${TMP_DIR}/source.raw"
		;;
	site:remote_666os_site|site:remote_metacubex_site)
		url=$(printf '%s' "$source_json" | jq -r '.url')
		fetch_url "$url" "${TMP_DIR}/source.raw" || return 1
		normalize_site_666os < "${TMP_DIR}/source.raw"
		;;
	site:remote_v2fly_dlc)
		url=$(printf '%s' "$source_json" | jq -r '.url')
		fetch_url "$url" "${TMP_DIR}/source.raw" || return 1
		normalize_site_v2fly_dlc < "${TMP_DIR}/source.raw"
		;;
	site:local_gzip_domain_suffix)
		path=$(printf '%s' "$source_json" | jq -r '.path')
		gzip -dc "${REPO_ROOT}/${path}" > "${TMP_DIR}/source.raw" || return 1
		normalize_site_plain_suffix < "${TMP_DIR}/source.raw"
		;;
	site:local_plain_domain_suffix)
		path=$(printf '%s' "$source_json" | jq -r '.path')
		normalize_site_plain_suffix < "${REPO_ROOT}/${path}"
		;;
	ip:remote_666os_ip|ip:remote_plain_cidr)
		url=$(printf '%s' "$source_json" | jq -r '.url')
		fetch_url "$url" "${TMP_DIR}/source.raw" || return 1
		normalize_ip_plain < "${TMP_DIR}/source.raw"
		;;
	ip:local_plain_cidr)
		path=$(printf '%s' "$source_json" | jq -r '.path')
		normalize_ip_plain < "${REPO_ROOT}/${path}"
		;;
	*)
		echo "unsupported source type: ${family}:${type}" >&2
		return 1
		;;
	esac
}

build_asset_family() {
	family="$1"
	asset_dir="${RULES_ROOT}/${family}"
	jq -c ".${family}[]" "${ASSETS_JSON}" | while IFS= read -r asset
	do
		[ -n "$asset" ] || continue
		id=$(printf '%s' "$asset" | jq -r '.id')
		mode=$(printf '%s' "$asset" | jq -r '.mode')
		out_file="${asset_dir}/${id}.txt"
		tmp_file="${TMP_DIR}/${family}.${id}.txt"
		: > "$tmp_file"
		if [ "$mode" = "manual" ]; then
			[ -f "$out_file" ] || {
				echo "manual asset missing: ${out_file}" >&2
				exit 1
			}
			continue
		elif [ "$DO_FETCH" = "1" ]; then
			printf '%s' "$asset" | jq -c '.sources[]' | while IFS= read -r source
			do
				emit_source "$family" "$source" > "${TMP_DIR}/source.normalized" || exit 1
				[ -s "${TMP_DIR}/source.normalized" ] || { echo "empty source for $family/$id: $source" >&2; exit 1; }
				cat "${TMP_DIR}/source.normalized"
			done > "$tmp_file"
		else
			[ -f "$out_file" ] || {
				echo "asset missing for --no-fetch: ${out_file}" >&2
				exit 1
			}
			cat "$out_file" > "$tmp_file"
		fi
		include_file="${TMP_DIR}/${family}.${id}.include"
		printf '%s' "$asset" | jq -r '.include[]? // empty' > "$include_file"
		if [ -s "$include_file" ]; then
			cat "$include_file" >> "$tmp_file"
		fi
		if [ "$family" = "site" ]; then
			normalize_site_tokens < "$tmp_file" | sort -u > "${tmp_file}.norm"
		else
			normalize_ip_plain < "$tmp_file" | sort -u > "${tmp_file}.norm"
		fi
		exclude_file="${TMP_DIR}/${family}.${id}.exclude"
		printf '%s' "$asset" | jq -r '.exclude[]? // empty' > "$exclude_file"
		if [ -s "$exclude_file" ]; then
			awk 'NR==FNR{ex[$0]=1; next} !($0 in ex)' "$exclude_file" "${tmp_file}.norm" > "${tmp_file}.filtered"
			mv -f "${tmp_file}.filtered" "${tmp_file}.norm"
		fi
		[ -s "${tmp_file}.norm" ] || { echo "empty category: $family/$id" >&2; exit 1; }
		check_category_guard "$family" "$id" "${tmp_file}.norm" || exit 1
		mv -f "${tmp_file}.norm" "$out_file"
	done
}

build_manifest() {
	manifest_tmp="${TMP_DIR}/shunt_manifest.json.js"
	counts_json="${COUNTS_JSON}"
	printf 'var SHUNT_PRESET_MANIFEST = [' > "$manifest_tmp"
	first=1
	jq -c 'sort_by(.order, .id)[]' "${PRESETS_JSON}" | while IFS= read -r preset
	do
		id=$(printf '%s' "$preset" | jq -r '.id')
		label_text=$(printf '%s' "$preset" | jq -r '.label')
		desc_text=$(printf '%s' "$preset" | jq -r '.description')
		direct=$(printf '%s' "$preset" | jq -r '.direct // false')
		policy=$(printf '%s' "$preset" | jq -r '.policy // "neutral"')
		count=$(jq -r --arg id "${id}" '.preset[$id].total // 0' "${counts_json}" 2>/dev/null || echo 0)
		site_count=$(jq -r --arg id "${id}" '.preset[$id].site_count // 0' "${counts_json}" 2>/dev/null || echo 0)
		ip_count=$(jq -r --arg id "${id}" '.preset[$id].ip_count // 0' "${counts_json}" 2>/dev/null || echo 0)
		file_path=""
		first_site=$(printf '%s' "$preset" | jq -r '.site[0] // empty')
		first_ip=$(printf '%s' "$preset" | jq -r '.ip[0] // empty')
		if [ -n "${first_site}" ]; then
			file_path="rules_ng2/site/${first_site}.txt"
		elif [ -n "${first_ip}" ]; then
			file_path="rules_ng2/ip/${first_ip}.txt"
		fi
		entry=$(jq -nc \
			--arg id "$id" \
			--arg lbl "$label_text" \
			--arg desc "$desc_text" \
			--arg file "${file_path}" \
			--argjson count "$count" \
			--argjson site_count "$site_count" \
			--argjson ip_count "$ip_count" \
			--argjson direct "$direct" \
			--arg policy "$policy" \
			--argjson site_assets "$(printf '%s' "$preset" | jq -c '.site // []')" \
			--argjson ip_assets "$(printf '%s' "$preset" | jq -c '.ip // []')" \
			'{"id":$id,"label":$lbl,"description":$desc,"file":$file,"count":$count,"site_count":$site_count,"ip_count":$ip_count,"direct":$direct,"policy":$policy,"site_assets":$site_assets,"ip_assets":$ip_assets}')
		if [ "$first" = "1" ]; then
			first=0
		else
			printf ',' >> "$manifest_tmp"
		fi
		printf '%s' "$entry" >> "$manifest_tmp"
	done
	printf '];
' >> "$manifest_tmp"
}

sync_package_tree() {
	rm -rf "${PKG_RULES_ROOT}"
	mkdir -p "${PKG_RULES_ROOT}/dat" "${PKG_RULES_ROOT}/meta"
	cp -f "${RULES_ROOT}/dat/geosite.dat" "${RULES_ROOT}/dat/geoip.dat" "${PKG_RULES_ROOT}/dat/"
	cp -f "${RULES_ROOT}/meta/assets.json" "${RULES_ROOT}/meta/presets.json" "${RULES_ROOT}/meta/rule_counts.json" "${PKG_RULES_ROOT}/meta/"
}

build_asset_family site
build_asset_family ip
FSS_GEODATA_ROOT="${RULES_ROOT}" "${SCRIPT_DIR}/build_geodata_fancyss.sh"
build_count_summary
verify_geodata_artifacts
build_manifest
cp -a "${RULES_ROOT}/." "${SOURCE_ROOT}/"
mkdir -p "$(dirname "${MANIFEST_FILE}")"
mv -f "${TMP_DIR}/shunt_manifest.json.js" "${MANIFEST_FILE}"
sync_package_tree

echo "updated geodata assets under rules_ng2/{site,ip,meta}"
echo "generated rule count summary: rules_ng2/meta/rule_counts.json ($(jq -r '.source' "${COUNTS_JSON}" 2>/dev/null || echo unknown))"
