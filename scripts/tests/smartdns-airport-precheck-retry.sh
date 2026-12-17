#!/bin/sh
# Regression test for B9: SmartDNS airport DNS precheck failure must stage
# candidate bucket files, preserve live runtime buckets, set a retry marker,
# and retry automatically on the next webtest/refresh without needing a node edit.
set -eu

repo=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

fail() {
	printf 'FAIL: %s\n' "$1" >&2
	exit 1
}

# Locate host x86_64 node-tool binary if available
host_arch=$(uname -m)
node_tool_bin=""
if [ "${host_arch}" = "x86_64" ] && [ -r "$repo/tool/node-tool/VERSION" ]; then
	nt_ver=$(tr -d ' \r\n' < "$repo/tool/node-tool/VERSION")
	cand="$repo/binaries/node-tool/node-tool-v${nt_ver}-linux-x86_64"
	[ -x "${cand}" ] && node_tool_bin="${cand}"
fi

# Extract real production functions we need (no weakened mocks of the SUT)
sed -n '/^fss_sync_node_direct_runtime() {/,/^}/p' "$repo/fancyss/scripts/ss_node_common.sh" > "$tmp/sut.sh"
sed -n '/^fss_node_direct_cache_differs_from_runtime() {/,/^}/p' "$repo/fancyss/scripts/ss_node_common.sh" >> "$tmp/sut.sh"
sed -n '/^refresh_node_direct_domain_file() {/,/^}/p' "$repo/fancyss/ss/ssconfig.sh" >> "$tmp/sut.sh"
sed -n '/^refresh_node_direct_dns() {/,/^}/p' "$repo/fancyss/ss/ssconfig.sh" >> "$tmp/sut.sh"
sed -n '/^wt_ensure_node_direct_dns_ready() {/,/^}/p' "$repo/fancyss/scripts/ss_webtest.sh" >> "$tmp/sut.sh"
# Make wt_ensure_node_direct_dns_ready invoke the in-process refresh_node_direct_dns
sed 's|sh /koolshare/ss/ssconfig.sh refresh_node_direct_dns|refresh_node_direct_dns|g' "$tmp/sut.sh" > "$tmp/sut_wired.sh"

run_suite() {
	mode="$1" # "shell" or "node-tool"
	case_dir="$tmp/case_${mode}"
	live_dir="$case_dir/live"
	conf_dir="$case_dir/conf"
	mkdir -p "$live_dir" "$conf_dir"

	(
		. "$repo/fancyss/scripts/ss_base_dns.sh"
		. "$tmp/sut_wired.sh"

		FSS_AIRPORT_SPECIAL_INDEX_FILE="$conf_dir/airport_special.list"
		FSS_NODE_DIRECT_CACHE_FILE="$case_dir/node_direct_domains.txt"
		FSS_NODE_AIRPORT_DOMAIN_CACHE_FILE="$case_dir/node_airport_domains.txt"
		FSS_NODE_DIRECT_RUNTIME_DIR="$live_dir"
		FSS_NODE_DIRECT_RUNTIME_FILE="$live_dir/ss_node_domains.txt"
		FSS_NODE_DIRECT_RUNTIME_OTHER_FILE="$live_dir/ss_node_domains_other.txt"
		FSS_NODE_DIRECT_RUNTIME_AIRPORT_FILE="$live_dir/ss_node_domains_airport.txt"
		FSS_NODE_DIRECT_RUNTIME_AIRPORT_DNS_FILE="$live_dir/ss_node_domains_airport_dns.txt"
		FSS_NODE_DIRECT_RETRY_FILE="$case_dir/.pending"

		ss_basic_enable=1
		ss_basic_dns_plan=2
		ssconf_basic_node=1

		PRECHECK_FAIL=0
		START_FAIL=0
		PRECHECK_CALLS=0
		STOP_CALLS=0
		START_CALLS=0
		LAST_PREPARED=""
		SEEN_TARGETS=""

		dbus() {
			case "$1:$2" in
			get:ss_basic_enable) printf '%s\n' "${ss_basic_enable}" ;;
			get:ss_basic_dns_plan) printf '%s\n' "${ss_basic_dns_plan}" ;;
			*) : ;;
			esac
		}
		fss_require_base_dns() { return 0; }
		fss_require_dns_smartdns() { return 0; }
		fss_refresh_node_direct_cache() { return 0; }
		fss_get_node_catalog_ts() { printf '100\n'; }
		fss_get_current_node_airport_identity() { printf 'alpha\n'; }
		fss_airport_special_conf_path() { printf '%s/%s.conf\n' "$conf_dir" "$1"; }
		fss_is_domain_name() {
			case "$1" in
			*.example.test) printf '%s\n' "$1" ;;
			*) return 1 ;;
			esac
		}
		if [ "${mode}" = "node-tool" ]; then
			fss_detect_storage_schema() { printf '2\n'; }
			fss_pick_node_tool() { printf '%s\n' "${node_tool_bin}"; }
			fss_node_tool_supports_command() { return 0; }
		else
			fss_detect_storage_schema() { printf '1\n'; }
			fss_pick_node_tool() { return 1; }
		fi

		smartdns_prepare_airport_servers() {
			# Write counters to files since called in command substitution $(...)
			c=$(cat "$case_dir/precheck_calls" 2>/dev/null || echo 0)
			echo $((c + 1)) > "$case_dir/precheck_calls"
			# Verify precheck reads the STAGED targets file (not live_dir)
			tf=$(fss_airport_special_runtime_targets_file)
			printf '%s\n' "$tf" > "$case_dir/last_targets_file"
			[ -s "$tf" ] || return 1
			cat "$tf" > "$case_dir/last_targets_content"
			if [ "$(cat "$case_dir/precheck_fail")" = "1" ]; then
				return 1
			fi
			printf 'server-https https://dns-a.example.test/dns-query -group airport_alpha -exclude-default-group -host-ip 192.0.2.1\n'
			return 0
		}
		stop_dns_process() { STOP_CALLS=$((STOP_CALLS + 1)); }
		restart_dnsmasq() { :; }
		start_dns_x() {
			START_CALLS=$((START_CALLS + 1))
			LAST_PREPARED="$1"
			[ "${START_FAIL}" = "1" ] && return 1
			return 0
		}

		echo 0 > "$case_dir/precheck_calls"
		echo 0 > "$case_dir/precheck_fail"

		# 1. Seed initial working state: old.example.test (alpha) + local.example.test (local)
		printf 'alpha\n' > "$FSS_AIRPORT_SPECIAL_INDEX_FILE"
		cat > "$conf_dir/alpha.conf" <<'EOF'
airport_label=Alpha
preferred_dns_plan=smartdns
https://dns-a.example.test/dns-query
EOF
		printf 'alpha\told.example.test\nlocal\tlocal.example.test\n' > "$FSS_NODE_AIRPORT_DOMAIN_CACHE_FILE"
		printf 'local.example.test\nold.example.test\n' > "$FSS_NODE_DIRECT_CACHE_FILE"

		wt_ensure_node_direct_dns_ready || fail "[$mode] initial sync failed"
		[ "$(cat "$case_dir/precheck_calls")" = "1" ] || fail "[$mode] expected 1 initial precheck"
		[ "${START_CALLS}" = "1" ] || fail "[$mode] expected 1 initial start_dns_x"
		[ ! -f "$FSS_NODE_DIRECT_RETRY_FILE" ] || fail "[$mode] retry file should not exist after success"
		grep -qx 'old.example.test' "$live_dir/ss_node_domains_airport.txt" || fail "[$mode] initial airport bucket missing old.example.test"
		grep -qx 'old.example.test' "$live_dir/ss_node_domains_airport_alpha.txt" || fail "[$mode] initial alpha bucket missing old.example.test"
		grep -qx 'local.example.test' "$live_dir/ss_node_domains.txt" || fail "[$mode] initial runtime missing local.example.test"
		# targets.tsv must point to live_dir, not stage_dir
		if grep -q '\.fss_nd_stage' "$live_dir/ss_node_domains_airport_targets.tsv"; then
			fail "[$mode] live targets.tsv leaked stage dir path"
		fi
		grep -q "${live_dir}/ss_node_domains_airport_alpha.txt" "$live_dir/ss_node_domains_airport_targets.tsv" || \
			fail "[$mode] live targets.tsv missing rewritten live domain path"
		if fss_node_direct_cache_differs_from_runtime; then
			fail "[$mode] cache should match runtime right after initial sync"
		fi

		# 2. Change node domain old.example.test -> new.example.test and fail upstream precheck
		printf 'alpha\tnew.example.test\nlocal\tlocal.example.test\n' > "$FSS_NODE_AIRPORT_DOMAIN_CACHE_FILE"
		printf 'local.example.test\nnew.example.test\n' > "$FSS_NODE_DIRECT_CACHE_FILE"
		echo 1 > "$case_dir/precheck_fail"

		rc=0
		wt_ensure_node_direct_dns_ready || rc=$?
		[ "$rc" -ne 0 ] || fail "[$mode] expected wt_ensure_node_direct_dns_ready to fail when precheck fails"
		[ "$(cat "$case_dir/precheck_calls")" = "2" ] || fail "[$mode] expected precheck call #2"
		# Precheck must have inspected a staged targets file, NOT live_dir/ss_node_domains_airport_targets.tsv
		case "$(cat "$case_dir/last_targets_file")" in
		*"/.fss_nd_stage."*) : ;;
		*) fail "[$mode] precheck did not run against staged dir: $(cat "$case_dir/last_targets_file")" ;;
		esac
		# Old resolver must NOT have been stopped/restarted
		[ "${STOP_CALLS}" = "1" ] || fail "[$mode] failed precheck stopped working resolver (STOP_CALLS=${STOP_CALLS})"
		[ "${START_CALLS}" = "1" ] || fail "[$mode] failed precheck called start_dns_x"
		# Live published bucket files MUST remain old.example.test (untouched!)
		grep -qx 'old.example.test' "$live_dir/ss_node_domains_airport.txt" || fail "[$mode] live airport bucket was polluted on precheck failure"
		grep -qx 'old.example.test' "$live_dir/ss_node_domains_airport_alpha.txt" || fail "[$mode] live alpha bucket was polluted on precheck failure"
		if grep -q 'new.example.test' "$live_dir/ss_node_domains_airport.txt"; then
			fail "[$mode] live airport bucket prematurely contains new.example.test"
		fi
		# Retry marker must exist and diff check must still report differs (0)
		[ -f "$FSS_NODE_DIRECT_RETRY_FILE" ] || fail "[$mode] retry marker not created on precheck failure"
		fss_node_direct_cache_differs_from_runtime || fail "[$mode] cache diff check falsely reported no change after precheck failure"
		# No leftover stage dir
		for leftover in "$live_dir"/.fss_nd_stage.*; do
			[ ! -e "$leftover" ] || fail "[$mode] leftover stage dir: $leftover"
		done

		# 3. Upstream recovers; call wt_ensure_node_direct_dns_ready WITHOUT touching any node!
		echo 0 > "$case_dir/precheck_fail"
		wt_ensure_node_direct_dns_ready || fail "[$mode] recovery retry failed"
		[ "$(cat "$case_dir/precheck_calls")" = "3" ] || fail "[$mode] expected recovery precheck call #3, got $(cat "$case_dir/precheck_calls")"
		[ "${STOP_CALLS}" = "2" ] || fail "[$mode] expected resolver restart on recovery"
		[ "${START_CALLS}" = "2" ] || fail "[$mode] expected start_dns_x on recovery"
		[ ! -f "$FSS_NODE_DIRECT_RETRY_FILE" ] || fail "[$mode] retry marker was not cleared after recovery"
		grep -qx 'new.example.test' "$live_dir/ss_node_domains_airport.txt" || fail "[$mode] live airport bucket not updated after recovery"
		grep -qx 'new.example.test' "$live_dir/ss_node_domains_airport_alpha.txt" || fail "[$mode] live alpha bucket not updated after recovery"
		if grep -q 'old.example.test' "$live_dir/ss_node_domains_airport.txt"; then
			fail "[$mode] stale old.example.test remained after recovery"
		fi
		if grep -q '\.fss_nd_stage' "$live_dir/ss_node_domains_airport_targets.tsv"; then
			fail "[$mode] recovered targets.tsv leaked stage dir path"
		fi
		if fss_node_direct_cache_differs_from_runtime; then
			fail "[$mode] cache should match runtime after recovery"
		fi

		# 4. Subsequent call must be a no-op (no redundant precheck or restart)
		wt_ensure_node_direct_dns_ready || fail "[$mode] no-op call failed"
		[ "$(cat "$case_dir/precheck_calls")" = "3" ] || fail "[$mode] redundant precheck on unchanged state"
		[ "${START_CALLS}" = "2" ] || fail "[$mode] redundant restart on unchanged state"

		# 5. Case B: Same node domains, only airport DNS conf changed + precheck fails -> retry marker forces retry
		cat > "$conf_dir/alpha.conf" <<'EOF'
airport_label=Alpha
preferred_dns_plan=smartdns
https://dns-b.example.test/dns-query
EOF
		echo 1 > "$case_dir/precheck_fail"
		rc=0
		refresh_node_direct_dns || rc=$?
		[ "$rc" -ne 0 ] || fail "[$mode] expected refresh_node_direct_dns failure on conf change"
		[ -f "$FSS_NODE_DIRECT_RETRY_FILE" ] || fail "[$mode] retry marker missing after conf-only precheck failure"
		grep -qx 'dns-a.example.test' "$live_dir/ss_node_domains_airport_dns_alpha.txt" || fail "[$mode] live airport_dns file polluted on conf-only failure"
		fss_node_direct_cache_differs_from_runtime || fail "[$mode] diff check must return 0 when retry marker is set even if domains unchanged"

		echo 0 > "$case_dir/precheck_fail"
		wt_ensure_node_direct_dns_ready || fail "[$mode] conf-only recovery failed"
		[ ! -f "$FSS_NODE_DIRECT_RETRY_FILE" ] || fail "[$mode] retry marker not cleared after conf-only recovery"
		grep -qx 'dns-b.example.test' "$live_dir/ss_node_domains_airport_dns_alpha.txt" || fail "[$mode] live airport_dns file not updated after conf-only recovery"

		# 6. Case C: start_dns_x fails after precheck -> live buckets roll back and retry marker is set
		printf 'alpha\trollback.example.test\nlocal\tlocal.example.test\n' > "$FSS_NODE_AIRPORT_DOMAIN_CACHE_FILE"
		printf 'local.example.test\nrollback.example.test\n' > "$FSS_NODE_DIRECT_CACHE_FILE"
		START_FAIL=1
		rc=0
		wt_ensure_node_direct_dns_ready || rc=$?
		[ "$rc" -ne 0 ] || fail "[$mode] expected failure when start_dns_x fails"
		[ -f "$FSS_NODE_DIRECT_RETRY_FILE" ] || fail "[$mode] retry marker not set after start_dns_x failure"
		grep -qx 'new.example.test' "$live_dir/ss_node_domains_airport.txt" || fail "[$mode] live airport bucket not rolled back after start_dns_x failure"
		if grep -q 'rollback.example.test' "$live_dir/ss_node_domains_airport.txt"; then
			fail "[$mode] unapplied rollback.example.test remained after start_dns_x failure"
		fi
		START_FAIL=0
		wt_ensure_node_direct_dns_ready || fail "[$mode] recovery after start_dns_x failure failed"
		[ ! -f "$FSS_NODE_DIRECT_RETRY_FILE" ] || fail "[$mode] retry marker not cleared after start_dns_x recovery"
		grep -qx 'rollback.example.test' "$live_dir/ss_node_domains_airport.txt" || fail "[$mode] rollback.example.test not applied after start_dns_x recovery"
	)
	printf 'PASS [%s]: B9 SmartDNS airport precheck staging & retry\n' "$mode"
}

run_suite shell
if [ -n "${node_tool_bin}" ]; then
	run_suite node-tool
else
	printf 'SKIP [node-tool]: host x86_64 node-tool binary not found\n'
fi
