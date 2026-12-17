#!/usr/bin/env bash
# Host regression for the packaged CLI and the two pure router import functions.
set -euo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
version=$(cat "$repo/tool/sub-tool/VERSION")
tool=${SUB_TOOL:-"$repo/binaries/sub-tool/sub-tool-v$version-linux-x86_64"}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin"
ln -s "$tool" "$tmp/bin/sub-tool"
export PATH="$tmp/bin:$PATH"
cd "$tmp"
# Avoid sourcing the updater's router bootstrap or opening its DBus socket.
sed -n '/^SUB_XRAY_DEFAULTS=/p; /^pick_sub_tool(){/,/^}/p; /^sub_parse_xdrive_json() (/ ,/^)/p; /^sub_filter_xdrive_links()(/ ,/^)/p' \
    "$repo/fancyss/scripts/ss_node_subscribe.sh" > parsers.sh
source ./parsers.sh
echo_date() { echo "$@"; }
SUB_MODE=2
export LC_ALL=C

good='vless://u@host.invalid:443?type=xhttp&extra=%7B%22n%22%3A9223372036854775807%7D&fm=%7B%22udp%22%3A%5B%5D%7D#test'
partial='vless://@host.invalid:443?encryption=none&t%79pe=%58drive#private-remark'
complete='VLESS://private-id@[2001:db8::1]:443?TYPE=XDRIVE&encryption=private-key&xdriveSettings=private-store&mux=1'
printf '\r\n# comment\r\n%s\r\n%s\r\n%s\r\n' "$partial" "$complete" "$good" > input
sub_filter_xdrive_links input filtered shell-notices > shell-log
"$tool" parse-uri-lines --format fancyss --input input --output nodes --summary-output summary --log-level summary --log-output parser-log 2> cli-notices
cmp cli-notices shell-notices
grep -q '第 3 行.*UUID encryption xdriveSettings mux' cli-notices
grep -q '第 4 行.*无法无损导入' cli-notices
test "$(grep -c XDRIVE parser-log)" = 2
if grep -q 'private-' cli-notices parser-log; then exit 1; fi
test "$(wc -l < nodes)" = 1
jq -e '.invalid_lines == 1 and .ignored_lines == 2 and .kept_nodes == 1' summary >/dev/null
jq -e '.xray_network == "xhttp" and .xray_xhttp_extra == "{\"n\":9223372036854775807}" and .xray_fm == "{\"udp\":[]}"' nodes >/dev/null
for format in normalized fancyss; do
    printf '%s' "$complete" | base64 > only
    echo sentinel > existing
    if "$tool" parse-uri-lines --format "$format" --input only --output existing 2> cli-notices; then exit 1; fi
    test "$(cat existing)" = sentinel
    grep -q '第 1 行.*无法无损导入' cli-notices
done

cat > doc <<'JSON'
{"remarks":"fixture","outbounds":[{"protocol":"vless","settings":{"vnext":[{"address":"test.invalid","port":443,"users":[{"id":"user","encryption":"private-key"}]}]},"streamSettings":{"network":"xdrive","xdriveSettings":{"service":"local","remoteFolder":"private-store"}},"mux":{"enabled":true}}],"wide":9223372036854775807}
JSON
SUB_XRAY_DEFAULTS='{"xray_alterid":"0","xray_encryption":"none","xray_network":"tcp","xray_headtype_tcp":"none","xray_headtype_kcp":"none","xray_headtype_quic":"none","xray_grpc_mode":"gun","xray_xhttp_mode":"auto","xray_network_security":"none"}'
for security in absent null '""' '"none"' '"tls"'; do
    if [[ $security == absent ]]; then
        cp doc accepted
    else
        sed "s/\"network\":\"xdrive\"/\"network\":\"xdrive\",\"security\":$security/" doc > accepted
    fi
    sub_parse_xdrive_json accepted nodes group
    jq -e '.type == "4" and .xray_use_json == "1" and ._b64_mode == "raw"' nodes >/dev/null
    jq -e --argjson defaults "$SUB_XRAY_DEFAULTS" 'contains($defaults)' nodes >/dev/null
    stored=$(jq -r '.xray_json' nodes)
    test "$stored" = "$(cat accepted)"
done
for security in '"reality"' '"private-unsupported"' false 0 '[]' '{}'; do
    sed "s/\"network\":\"xdrive\"/\"network\":\"xdrive\",\"security\":$security/" doc > invalid
    { echo '['; cat doc; echo ','; cat invalid; echo ']'; } > mixed
    cp nodes previous
    if sub_parse_xdrive_json mixed nodes group > notice; then exit 1; fi
    grep -q '第 2 个.*传输安全' notice
    if grep -q 'private-' notice; then exit 1; fi
    cmp previous nodes
done
echo 'XDRIVE URI diagnostics, ordinary URI fields, JSON security and atomic import passed'
