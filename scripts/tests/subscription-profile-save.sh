#!/usr/bin/env bash
# Run the real profile RPC against a disposable key store with controlled jq paths.
set -eu
repo=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
ks=$tmp/ks
mkdir -p "$ks/scripts" "$ks/bin" "$tmp/db" "$tmp/tools" "$tmp/log"
real_jq=$(command -v jq)
for cmd in awk base64 cat date grep rm sed tr which; do ln -s "$(command -v "$cmd")" "$tmp/tools/$cmd"; done
for part in ss_log ss_jq ss_subscribe_profile ss_subscribe_profile_lib; do
	sed -e "s@/koolshare@$ks@g" -e "s@/tmp/upload@$tmp/log@g" "$repo/fancyss/scripts/$part.sh" >"$ks/scripts/$part.sh"
done
cat >"$ks/scripts/base.sh" <<'SH'
dbus() {
	case $1 in
	get) [[ -f "$STORE/$2" ]] && cat "$STORE/$2" ;;
	set) if [[ ${2%%=*} == ss_subprof_ids && -e "$STORE/fail-index" ]]; then
			: >"$STORE/index-failed"
			return 1
		fi
		printf '%s' "${2#*=}" >"$STORE/${2%%=*}" ;;
	remove) rm -f "$STORE/$2" ;;
	esac
}
base64_decode() { base64 -d; }
http_response() { printf '%s\n' "$*" >>"$REPLIES"; }
SH
export STORE=$tmp/db REPLIES=$tmp/replies KSROOT=$ks
rpc() {
	printf '%s' "$1" | base64 -w0 >"$STORE/ss_subscribe_profile_payload"
	PATH="$tmp/tools" /bin/bash "$ks/scripts/ss_subscribe_profile.sh" 417 save
}
profile='{"id":"sample","name":"before","url":"https://example.invalid/sub","schedule":{"enabled":false}}'
edited=${profile/before/after}
ln -s "$real_jq" "$ks/bin/jq"
rpc "$profile"
[[ $(tail -1 "$REPLIES") == 417 && $(cat "$STORE/ss_subprof_ids") == sample ]]
cp "$STORE/ss_subprof_sample" "$tmp/original"
ln -sfn "$tmp/removed-firmware-jq" "$ks/bin/jq"
if rpc "$edited"; then exit 1; fi
[[ $(tail -1 "$REPLIES") == FSS_PROFILE_JQ_UNAVAILABLE && ! -e "$STORE/ss_subscribe_profile_payload" ]]
cmp "$tmp/original" "$STORE/ss_subprof_sample"
if rpc "${profile/sample/new}"; then exit 1; fi
[[ ! -e "$STORE/ss_subprof_new" && $(cat "$STORE/ss_subprof_ids") == sample ]]
ln -s "$real_jq" "$tmp/tools/jq"
rpc "$edited"
[[ $(tail -1 "$REPLIES") == 417 && $(base64 -d <"$STORE/ss_subprof_sample" | jq -r .name) == after ]]
if rpc '{}'; then exit 1; fi
[[ $(tail -1 "$REPLIES") == FSS_PROFILE_FAILED && $(wc -l <"$REPLIES") == 5 ]]
touch "$STORE/fail-index"
new_profile='{"id":"another","name":"new","url":"https://example.invalid/different"}'
if rpc "$new_profile"; then exit 1; fi
[[ $(tail -1 "$REPLIES") == FSS_PROFILE_FAILED && ! -e "$STORE/ss_subprof_another" ]]
[[ -e "$STORE/index-failed" && ! -e "$STORE/ss_subprof_another_state" && $(cat "$STORE/ss_subprof_ids") == sample ]]
echo 'Subscription profile dependency errors, explicit replies and retry passed'

# Firmware puts worker error codes in result. Keep other RPCs' original timeout.
node - "$repo/webs/src/runtime/host.js" <<'JS'
const assert = require("assert");
const fs = require("fs");
const vm = require("vm");
const src = fs.readFileSync(process.argv[2], "utf8");
function extract(name) {
	const m = src.match(new RegExp(`(?:export\\s+)?function ${name}\\([^)]*\\)\\s*\\{[\\s\\S]*?\\n\\}`, "m"));
	if (!m) throw new Error("Missing " + name);
	return m[0].replace(/^export\s+/, "");
}
let request, response;
const $ = { ajax(options) { request = options; } };
const ctx = { jq: () => $ };
vm.runInNewContext([extract("call_script_api"), extract("call_subscription_profile_api")].join("\n"), ctx);
const callback = (...args) => { response = args; };
ctx.call_subscription_profile_api("save", {}, callback);
assert(request.timeout > 0 && request.timeout <= 30000);
request.success({result:"FSS_PROFILE_JQ_UNAVAILABLE"});
assert.deepStrictEqual(response, [false, null, "FSS_PROFILE_JQ_UNAVAILABLE"]);
request.error({}, "timeout");
assert.deepStrictEqual(response, [false, null, "timeout"]);
request.success({result:JSON.parse(request.data).id});
assert.deepStrictEqual(response, [true, null, null]);
ctx.call_script_api("sslinks_login.sh", ["status"], {}, callback);
assert.strictEqual(request.timeout, undefined);
JS
