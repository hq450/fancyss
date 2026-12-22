#!/usr/bin/env bash
# Build trimmed Xray-core (Option B / Lite) for fancyss (arm64, armv7, armv5).
#
# Option B (Lite) keeps 100% of client proxy protocols & transports:
#   - Outbounds: VLESS (XTLS/Vision/REALITY), VMess, Trojan, Shadowsocks (incl. 2022),
#                Hysteria2 (Salamander), WireGuard (userspace netstack), MASQUE,
#                SOCKS, HTTP, Freedom, Blackhole, DNS.
#   - Transports: TCP/RAW, UDP, WebSocket, HTTPUpgrade, gRPC, XHTTP (splithttp),
#                 XDRIVE (S3/WebDAV/etc.), mKCP, Hysteria2, TLS, REALITY, FinalMask.
#   - Built-in app/dns & proxy/dns, geodata, stats, observatory/burstObservatory
#     (+ strict-order failover & exact "=" selector), commander/API (ado/rmo/lso/
#     adrules/rmrules/lsrules/statsquery/stats/observatoryservice).
#
# Trimmed (unused on fancyss routers):
#   - Kernel TUN & vishvananda/netlink (proxy/tun inbound & linux kernel-tun)
#   - Embedded Lua engine (gopher-lua / gopher-luar / common/lua & script hooks)
#   - UPnP / NAT-PMP port mapping (libp2p/go-nat, goupnp, ssdp, nat-pmp)
#   - TOML / YAML config loaders (JSON kept)
#   - Server-only inbounds (vless/inbound, vmess/inbound)
#   - Unused apps (reverse, metrics, fakedns, log/command, loopback)
#   - Unused CLI & API subcommands (base64, convert, tls, uuid, x25519, wg, etc.)

set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
base_dir="${DIR}/.build_xray"
mkdir -p "${base_dir}"

GO_VERSION="${GO_VERSION:-1.27.3}"
APPLY_LATEST="${APPLY_LATEST:-0}"
SKIP_FETCH="${SKIP_FETCH:-0}"
KEEP_WORK="${KEEP_WORK:-0}"

BUILD_REF="tag" # tag | main
BUILD_TAG="${BUILD_TAG:-}"
case "${1-}" in
	--main|main)
		BUILD_REF="main"
		shift
		;;
	v*|676eaf6*)
		BUILD_TAG="$1"
		shift
		;;
	--help|-h)
		cat <<-EOF
		Usage:
		  $(basename "$0")            # build latest tag (lite build)
		  $(basename "$0") v26.11.9   # build specified tag (lite build)
		  $(basename "$0") --main     # build latest commit of main (lite build)

		Environment variables:
		  APPLY_LATEST=1   Update latest_2.txt (or latest_2_main.txt) after build (default: 0)
		  SKIP_FETCH=1     Skip git fetch/pull when local repo already has the target ref
		  GO_VERSION=...   Go toolchain version under .build_xray/ (default: ${GO_VERSION})
		EOF
		exit 0
		;;
esac

echo "-----------------------------------------------------------------"
echo "Building Xray-core Option B (Lite)"

# Prepare Go toolchain under .build_xray/
GO_TARBALL="${base_dir}/go${GO_VERSION}.linux-amd64.tar.gz"
if [ ! -x "${base_dir}/go/bin/go" ] || ! "${base_dir}/go/bin/go" version 2>/dev/null | grep -q "go${GO_VERSION} "; then
	rm -rf "${base_dir}/go"
	[ ! -f "${GO_TARBALL}" ] && \
		wget "https://dl.google.com/go/go${GO_VERSION}.linux-amd64.tar.gz" -O "${GO_TARBALL}"
	tar -C "${base_dir}" -xzf "${GO_TARBALL}"
fi

export PATH="${base_dir}/go/bin:${PATH}"
go version

echo "-----------------------------------------------------------------"

# Ensure Xray-core git cache exists
if [ ! -d "${base_dir}/Xray-core/.git" ]; then
	echo "Clone XTLS/Xray-core repo..."
	git clone https://github.com/XTLS/Xray-core.git "${base_dir}/Xray-core"
fi

if [ "${SKIP_FETCH}" != "1" ]; then
	git -C "${base_dir}/Xray-core" fetch --prune origin || true
	git -C "${base_dir}/Xray-core" fetch --tags origin || true
fi

if [ "${BUILD_REF}" = "tag" ]; then
	if [ -n "${BUILD_TAG}" ]; then
		VERSIONTAG="${BUILD_TAG}"
	else
		VERSIONTAG="$(git -C "${base_dir}/Xray-core" tag -l 'v*' --sort=-v:refname | head -n 1)"
		[ -z "${VERSIONTAG}" ] && VERSIONTAG="$(git -C "${base_dir}/Xray-core" describe --abbrev=0 --tags)"
	fi
	TARGET_REF="${VERSIONTAG}"
else
	TARGET_REF="origin/main"
	if ! git -C "${base_dir}/Xray-core" rev-parse --verify "${TARGET_REF}" >/dev/null 2>&1; then
		TARGET_REF="main"
	fi
	VERSIONTAG="$(git -C "${base_dir}/Xray-core" tag -l 'v*' --sort=-v:refname | head -n 1)"
	[ -z "${VERSIONTAG}" ] && VERSIONTAG="v0.0.0"
fi

COMMITHASH="$(git -C "${base_dir}/Xray-core" rev-parse --short=7 "${TARGET_REF}")"
OUTDIR="${VERSIONTAG}-${COMMITHASH}-lite"

echo "Build ref   : ${BUILD_REF} (${TARGET_REF})"
echo "Version tag : ${VERSIONTAG}"
echo "Commit hash : ${COMMITHASH}"
echo "Output dir  : ${OUTDIR}"

WORK_DIR="$(mktemp -d /tmp/xray-build-lite.XXXXXX)"
cleanup() {
	if [ "${KEEP_WORK}" != "1" ]; then
		rm -rf "${WORK_DIR}"
	else
		echo "Keeping work dir: ${WORK_DIR}"
	fi
}
trap cleanup EXIT

mkdir -p "${WORK_DIR}/src" "${WORK_DIR}/out"
git -C "${base_dir}/Xray-core" archive "${TARGET_REF}" | tar -x -C "${WORK_DIR}/src"

echo "Applying Option B (Lite) trim patches..."
python3 - "${WORK_DIR}/src" <<'PY'
import os
import re
import shutil
import sys

root = sys.argv[1]

def rpath(*parts):
    return os.path.join(root, *parts)

def read_text(rel):
    with open(rpath(rel), "r", encoding="utf-8") as f:
        return f.read()

def write_text(rel, content):
    p = rpath(rel)
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with open(p, "w", encoding="utf-8") as f:
        f.write(content)

def remove_path(rel):
    p = rpath(rel)
    if os.path.isdir(p):
        shutil.rmtree(p)
    elif os.path.exists(p):
        os.remove(p)

def must_replace(rel, old, new):
    s = read_text(rel)
    if old not in s:
        raise RuntimeError("Pattern not found in %s:\n%s" % (rel, old))
    write_text(rel, s.replace(old, new, 1))

# 1. main/distro/all/all.go: keep app/dns, proxy/dns, proxy/http, wireguard, masque, observatory (+ burst)
all_go = read_text("main/distro/all/all.go")
drop_imports = [
    '"github.com/xtls/xray-core/app/log/command"',
    '"github.com/xtls/xray-core/app/dns/fakedns"',
    '"github.com/xtls/xray-core/app/metrics"',
    '"github.com/xtls/xray-core/app/reverse"',
    '"github.com/xtls/xray-core/proxy/loopback"',
    '"github.com/xtls/xray-core/proxy/vless/inbound"',
    '"github.com/xtls/xray-core/proxy/vmess/inbound"',
    '"github.com/xtls/xray-core/main/toml"',
    '"github.com/xtls/xray-core/main/yaml"',
]
lines = all_go.splitlines(True)
new_lines = []
removed_count = 0
for ln in lines:
    if any(imp in ln for imp in drop_imports):
        removed_count += 1
        continue
    new_lines.append(ln)
    if '"github.com/xtls/xray-core/app/observatory"' in ln:
        new_lines.append('\t_ "github.com/xtls/xray-core/app/observatory/burst"\n')
if removed_count != len(drop_imports):
    raise RuntimeError("Expected %d drops in all.go, got %d" % (len(drop_imports), removed_count))
write_text("main/distro/all/all.go", "".join(new_lines))

# 2. infra/conf/api.go: keep handlerservice, statsservice, routingservice, observatoryservice
write_text("infra/conf/api.go", """package conf

import (
\t"strings"

\t"github.com/xtls/xray-core/app/commander"
\tobservatoryservice "github.com/xtls/xray-core/app/observatory/command"
\thandlerservice "github.com/xtls/xray-core/app/proxyman/command"
\trouterservice "github.com/xtls/xray-core/app/router/command"
\tstatsservice "github.com/xtls/xray-core/app/stats/command"
\t"github.com/xtls/xray-core/common/errors"
\t"github.com/xtls/xray-core/common/serial"
)

type APIConfig struct {
\tTag      string   `json:"tag"`
\tListen   string   `json:"listen"`
\tServices []string `json:"services"`
}

func (c *APIConfig) Build() (*commander.Config, error) {
\tif c.Tag == "" {
\t\treturn nil, errors.New("API tag can't be empty.")
\t}

\tservices := make([]*serial.TypedMessage, 0, 16)
\tfor _, s := range c.Services {
\t\tswitch strings.ToLower(s) {
\t\tcase "reflectionservice":
\t\t\tservices = append(services, serial.ToTypedMessage(&commander.ReflectionConfig{}))
\t\tcase "handlerservice":
\t\t\tservices = append(services, serial.ToTypedMessage(&handlerservice.Config{}))
\t\tcase "statsservice":
\t\t\tservices = append(services, serial.ToTypedMessage(&statsservice.Config{}))
\t\tcase "routingservice":
\t\t\tservices = append(services, serial.ToTypedMessage(&routerservice.Config{}))
\t\tcase "observatoryservice":
\t\t\tservices = append(services, serial.ToTypedMessage(&observatoryservice.Config{}))
\t\t}
\t}

\treturn &commander.Config{
\t\tTag:     c.Tag,
\t\tListen:  c.Listen,
\t\tService: services,
\t}, nil
}
""")

# 3. infra/conf stubs for removed apps/inbounds
write_text("infra/conf/fakedns.go", """package conf

import (
\t"github.com/xtls/xray-core/common/errors"
\t"google.golang.org/protobuf/proto"
)

type FakeDNSPoolElementConfig struct {
\tIPPool  string `json:"ipPool"`
\tLRUSize int64  `json:"poolSize"`
}

type FakeDNSConfig struct {
\tpool  *FakeDNSPoolElementConfig
\tpools []*FakeDNSPoolElementConfig
}

func (f *FakeDNSConfig) MarshalJSON() ([]byte, error) {
\treturn nil, errors.New("FakeDNS is disabled in this build")
}

func (f *FakeDNSConfig) UnmarshalJSON(data []byte) error {
\treturn errors.New("FakeDNS is disabled in this build")
}

func (f *FakeDNSConfig) Build() (proto.Message, error) {
\treturn nil, errors.New("FakeDNS is disabled in this build")
}

type FakeDNSPostProcessingStage struct{}

func (FakeDNSPostProcessingStage) Process(config *Config) error {
\treturn nil
}
""")

write_text("infra/conf/reverse.go", """package conf

import (
\t"github.com/xtls/xray-core/common/errors"
\t"google.golang.org/protobuf/proto"
)

type BridgeConfig struct {
\tTag    string `json:"tag"`
\tDomain string `json:"domain"`
}

type PortalConfig struct {
\tTag    string `json:"tag"`
\tDomain string `json:"domain"`
}

type ReverseConfig struct {
\tBridges []BridgeConfig `json:"bridges"`
\tPortals []PortalConfig `json:"portals"`
}

func (c *ReverseConfig) Build() (proto.Message, error) {
\treturn nil, errors.New("reverse proxy is disabled in this build")
}
""")

write_text("infra/conf/metrics.go", """package conf

import (
\t"github.com/xtls/xray-core/common/errors"
\t"google.golang.org/protobuf/proto"
)

type MetricsConfig struct {
\tTag    string `json:"tag"`
\tListen string `json:"listen"`
}

func (c *MetricsConfig) Build() (proto.Message, error) {
\treturn nil, errors.New("metrics is disabled in this build")
}
""")

# 3b. Native Node Group enhancements:
#     - Exact outbound selector syntax ("=tag") preventing prefix collision (proxy1 vs proxy14)
#     - Native strict-order "failover" balancing strategy (picks first alive in selector order)
#     - BurstObservatory real timestamps, 2-strike consecutive-fail liveness & ProbeNow RPC
must_replace(
    "app/proxyman/outbound/outbound.go",
    """\tfor tag := range m.taggedHandler {
\t\tfor _, selector := range selectors {
\t\t\tif strings.HasPrefix(tag, selector) {
\t\t\t\ttags = append(tags, tag)
\t\t\t\tbreak
\t\t\t}
\t\t}
\t}""",
    """\tfor tag := range m.taggedHandler {
\t\tfor _, selector := range selectors {
\t\t\tif strings.HasPrefix(selector, "=") {
\t\t\t\tif tag == selector[1:] {
\t\t\t\t\ttags = append(tags, tag)
\t\t\t\t\tbreak
\t\t\t\t}
\t\t\t} else if strings.HasPrefix(tag, selector) {
\t\t\t\ttags = append(tags, tag)
\t\t\t\tbreak
\t\t\t}
\t\t}
\t}""",
)

must_replace(
    "infra/conf/router_strategy.go",
    """\tstrategyRoundRobin string = "roundrobin"
\tstrategyLeastLoad  string = "leastload"
)

var strategyConfigLoader = NewJSONConfigLoader(ConfigCreatorCache{
\tstrategyRandom:     func() interface{} { return new(strategyEmptyConfig) },
\tstrategyLeastPing:  func() interface{} { return new(strategyEmptyConfig) },
\tstrategyRoundRobin: func() interface{} { return new(strategyEmptyConfig) },
\tstrategyLeastLoad:  func() interface{} { return new(strategyLeastLoadConfig) },
}, "type", "settings")""",
    """\tstrategyRoundRobin string = "roundrobin"
\tstrategyLeastLoad  string = "leastload"
\tstrategyFailover   string = "failover"
)

var strategyConfigLoader = NewJSONConfigLoader(ConfigCreatorCache{
\tstrategyRandom:     func() interface{} { return new(strategyEmptyConfig) },
\tstrategyLeastPing:  func() interface{} { return new(strategyEmptyConfig) },
\tstrategyRoundRobin: func() interface{} { return new(strategyEmptyConfig) },
\tstrategyLeastLoad:  func() interface{} { return new(strategyLeastLoadConfig) },
\tstrategyFailover:   func() interface{} { return new(strategyEmptyConfig) },
}, "type", "settings")""",
)

must_replace(
    "infra/conf/router.go",
    "\tcase strategyRandom, strategyLeastLoad, strategyLeastPing, strategyRoundRobin:",
    "\tcase strategyRandom, strategyLeastLoad, strategyLeastPing, strategyRoundRobin, strategyFailover:",
)

write_text("app/router/strategy_failover.go", """package router

import (
\t"context"
\t"strings"

\t"github.com/xtls/xray-core/app/observatory"
\t"github.com/xtls/xray-core/common"
\t"github.com/xtls/xray-core/core"
\t"github.com/xtls/xray-core/features/extension"
)

// FailoverStrategy selects the first alive outbound strictly following OrderedSelectors priority.
type FailoverStrategy struct {
\tOrderedSelectors []string
\tFallbackTag      string

\tctx         context.Context
\tobservatory extension.Observatory
}

func (s *FailoverStrategy) InjectContext(ctx context.Context) {
\ts.ctx = ctx
\tcommon.Must(core.RequireFeatures(s.ctx, func(obs extension.Observatory) error {
\t\ts.observatory = obs
\t\treturn nil
\t}))
}

func (s *FailoverStrategy) GetPrincipleTarget(candidates []string) []string {
\tpick := s.PickOutbound(candidates)
\tif pick == "" {
\t\tif s.FallbackTag != "" {
\t\t\treturn []string{s.FallbackTag}
\t\t}
\t\treturn nil
\t}
\treturn []string{pick}
}

func (s *FailoverStrategy) PickOutbound(candidates []string) string {
\tif len(candidates) == 0 {
\t\treturn ""
\t}
\tstatusMap := make(map[string]*observatory.OutboundStatus)
\tif s.observatory != nil {
\t\tif report, err := s.observatory.GetObservation(s.ctx); err == nil {
\t\t\tif res, ok := report.(*observatory.ObservationResult); ok {
\t\t\t\tfor _, st := range res.Status {
\t\t\t\t\tstatusMap[st.OutboundTag] = st
\t\t\t\t}
\t\t\t}
\t\t}
\t}
\tisAlive := func(tag string) bool {
\t\tif st, found := statusMap[tag]; found {
\t\t\treturn st.Alive
\t\t}
\t\t// Before first probe completes, treat candidate as alive to prevent boot blackhole.
\t\treturn true
\t}
\tcandSet := make(map[string]bool, len(candidates))
\tfor _, c := range candidates {
\t\tcandSet[c] = true
\t}
\tfor _, sel := range s.OrderedSelectors {
\t\tif strings.HasPrefix(sel, "=") {
\t\t\texact := sel[1:]
\t\t\tif candSet[exact] && isAlive(exact) {
\t\t\t\treturn exact
\t\t\t}
\t\t} else {
\t\t\tfor _, c := range candidates {
\t\t\t\tif strings.HasPrefix(c, sel) && isAlive(c) {
\t\t\t\t\treturn c
\t\t\t\t}
\t\t\t}
\t\t}
\t}
\treturn ""
}
""")

must_replace(
    "app/router/config.go",
    """\tcase "leastping":
\t\treturn &Balancer{
\t\t\tselectors:   br.OutboundSelector,
\t\t\tstrategy:    &LeastPingStrategy{},
\t\t\tfallbackTag: br.FallbackTag,
\t\t\tohm:         ohm,
\t\t}, nil""",
    """\tcase "failover":
\t\treturn &Balancer{
\t\t\tselectors:   br.OutboundSelector,
\t\t\tstrategy:    &FailoverStrategy{OrderedSelectors: br.OutboundSelector, FallbackTag: br.FallbackTag},
\t\t\tfallbackTag: br.FallbackTag,
\t\t\tohm:         ohm,
\t\t}, nil
\tcase "leastping":
\t\treturn &Balancer{
\t\t\tselectors:   br.OutboundSelector,
\t\t\tstrategy:    &LeastPingStrategy{},
\t\t\tfallbackTag: br.FallbackTag,
\t\t\tohm:         ohm,
\t\t}, nil""",
)

# Patch burstobserver.go: populate LastSeenTime/LastTryTime, 2-strike consecutive-failure liveness, and ProbeAll()
# Patch ping.go & healthping.go: webtest-tool-equivalent warm keep-alive probe (1 warmup + 2 measured min RTT) & atomic CheckFresh()
must_replace(
    "app/observatory/burst/ping.go",
    """type pingClient struct {
\tdestination string
\thttpClient  *http.Client
}

func newPingClient(ctx context.Context, dispatcher routing.Dispatcher, destination string, timeout time.Duration, handler string) *pingClient {
\treturn &pingClient{
\t\tdestination: destination,
\t\thttpClient:  newHTTPClient(ctx, dispatcher, handler, timeout),
\t}
}

func newDirectPingClient(destination string, timeout time.Duration) *pingClient {
\treturn &pingClient{
\t\tdestination: destination,
\t\thttpClient:  &http.Client{Timeout: timeout},
\t}
}

func newHTTPClient(ctxv context.Context, dispatcher routing.Dispatcher, handler string, timeout time.Duration) *http.Client {
\ttr := &http.Transport{
\t\tDisableKeepAlives: true,
\t\tDialContext: func(ctx context.Context, network, addr string) (net.Conn, error) {
\t\t\tdest, err := net.ParseDestination(network + ":" + addr)
\t\t\tif err != nil {
\t\t\t\treturn nil, err
\t\t\t}
\t\t\treturn tagged.Dialer(ctxv, dispatcher, dest, handler)
\t\t},
\t}
\treturn &http.Client{
\t\tTransport: tr,
\t\tTimeout:   timeout,
\t\t// don't follow redirect
\t\tCheckRedirect: func(req *http.Request, via []*http.Request) error {
\t\t\treturn http.ErrUseLastResponse
\t\t},
\t}
}

// MeasureDelay returns the delay time of the request to dest
func (s *pingClient) MeasureDelay(httpMethod string) (time.Duration, error) {
\tif s.httpClient == nil {
\t\tpanic("pingClient not initialized")
\t}

\treq, err := http.NewRequest(httpMethod, s.destination, nil)
\tif err != nil {
\t\treturn rttFailed, err
\t}
\tutils.TryDefaultHeadersWith(req.Header, "nav")

\tstart := time.Now()
\tresp, err := s.httpClient.Do(req)
\tif err != nil {
\t\treturn rttFailed, err
\t}
\tif httpMethod == http.MethodGet {
\t\t_, err = io.Copy(io.Discard, resp.Body)
\t\tif err != nil {
\t\t\treturn rttFailed, err
\t\t}
\t}
\tresp.Body.Close()

\treturn time.Since(start), nil
}""",
    """type pingClient struct {
\tctx         context.Context
\tdispatcher  routing.Dispatcher
\thandler     string
\ttimeout     time.Duration
\tdestination string
\thttpClient  *http.Client
}

func newPingClient(ctx context.Context, dispatcher routing.Dispatcher, destination string, timeout time.Duration, handler string) *pingClient {
\treturn &pingClient{
\t\tctx:         ctx,
\t\tdispatcher:  dispatcher,
\t\thandler:     handler,
\t\ttimeout:     timeout,
\t\tdestination: destination,
\t\thttpClient:  newHTTPClient(ctx, dispatcher, handler, timeout),
\t}
}

func newDirectPingClient(destination string, timeout time.Duration) *pingClient {
\treturn &pingClient{
\t\tdestination: destination,
\t\ttimeout:     timeout,
\t\thttpClient:  &http.Client{Timeout: timeout},
\t}
}

func newHTTPClient(ctxv context.Context, dispatcher routing.Dispatcher, handler string, timeout time.Duration) *http.Client {
\ttr := &http.Transport{
\t\tDisableKeepAlives: true,
\t\tDialContext: func(ctx context.Context, network, addr string) (net.Conn, error) {
\t\t\tdest, err := net.ParseDestination(network + ":" + addr)
\t\t\tif err != nil {
\t\t\t\treturn nil, err
\t\t\t}
\t\t\treturn tagged.Dialer(ctxv, dispatcher, dest, handler)
\t\t},
\t}
\treturn &http.Client{
\t\tTransport: tr,
\t\tTimeout:   timeout,
\t\t// don't follow redirect
\t\tCheckRedirect: func(req *http.Request, via []*http.Request) error {
\t\t\treturn http.ErrUseLastResponse
\t\t},
\t}
}

func (s *pingClient) newWarmClient() (*http.Client, *http.Transport) {
\tctxv := s.ctx
\tif ctxv == nil {
\t\tctxv = context.Background()
\t}
\ttr := &http.Transport{
\t\tDisableKeepAlives:   false,
\t\tMaxIdleConns:        1,
\t\tMaxIdleConnsPerHost: 1,
\t\tIdleConnTimeout:     5 * time.Second,
\t\tDialContext: func(ctx context.Context, network, addr string) (net.Conn, error) {
\t\t\tdest, err := net.ParseDestination(network + ":" + addr)
\t\t\tif err != nil {
\t\t\t\treturn nil, err
\t\t\t}
\t\t\treturn tagged.Dialer(ctxv, s.dispatcher, dest, s.handler)
\t\t},
\t}
\tcli := &http.Client{
\t\tTransport: tr,
\t\tTimeout:   s.timeout,
\t\tCheckRedirect: func(req *http.Request, via []*http.Request) error {
\t\t\treturn http.ErrUseLastResponse
\t\t},
\t}
\treturn cli, tr
}

// MeasureDelay uses an ephemeral keep-alive connection (1 warmup discarded + 2 warm
// attempts taking min RTT, matching webtest-tool) for proxy outbounds, closing idle
// connections immediately upon return. Direct connectivity checks stay single-shot.
func (s *pingClient) MeasureDelay(httpMethod string) (time.Duration, error) {
\tif s.dispatcher == nil {
\t\tif s.httpClient == nil {
\t\t\tpanic("pingClient not initialized")
\t\t}
\t\treq, err := http.NewRequest(httpMethod, s.destination, nil)
\t\tif err != nil {
\t\t\treturn rttFailed, err
\t\t}
\t\tutils.TryDefaultHeadersWith(req.Header, "nav")

\t\tstart := time.Now()
\t\tresp, err := s.httpClient.Do(req)
\t\tif err != nil {
\t\t\treturn rttFailed, err
\t\t}
\t\tif httpMethod == http.MethodGet {
\t\t\t_, err = io.Copy(io.Discard, resp.Body)
\t\t\tif err != nil {
\t\t\t\tresp.Body.Close()
\t\t\t\treturn rttFailed, err
\t\t\t}
\t\t}
\t\tresp.Body.Close()
\t\treturn time.Since(start), nil
\t}

\tcli, tr := s.newWarmClient()
\tdefer tr.CloseIdleConnections()

\treqCtx := s.ctx
\tif reqCtx == nil {
\t\treqCtx = context.Background()
\t}

\t// Stage 1: Warmup cold connection (failure still fails fast for failover accuracy).
\twarmReq, err := http.NewRequestWithContext(reqCtx, httpMethod, s.destination, nil)
\tif err != nil {
\t\treturn rttFailed, err
\t}
\tutils.TryDefaultHeadersWith(warmReq.Header, "nav")
\twarmStart := time.Now()
\twarmResp, err := cli.Do(warmReq)
\tif err != nil {
\t\treturn rttFailed, err
\t}
\t_, copyErr := io.Copy(io.Discard, warmResp.Body)
\twarmResp.Body.Close()
\twarmFallback := time.Since(warmStart)
\tif copyErr != nil {
\t\treturn rttFailed, copyErr
\t}
\tif warmResp.Close {
\t\treturn warmFallback, nil
\t}

\t// Stage 2: 2 warm attempts on the kept-alive connection, taking minimum RTT.
\tconst warmAttempts = 2
\tvar best time.Duration
\tfor i := 0; i < warmAttempts; i++ {
\t\treq, err := http.NewRequestWithContext(reqCtx, httpMethod, s.destination, nil)
\t\tif err != nil {
\t\t\tbreak
\t\t}
\t\tutils.TryDefaultHeadersWith(req.Header, "nav")
\t\tif i == warmAttempts-1 {
\t\t\treq.Close = true
\t\t}
\t\tstart := time.Now()
\t\tresp, err := cli.Do(req)
\t\tif err != nil {
\t\t\tbreak
\t\t}
\t\t_, cErr := io.Copy(io.Discard, resp.Body)
\t\tresp.Body.Close()
\t\telapsed := time.Since(start)
\t\tif cErr == nil && elapsed > 0 && (best == 0 || elapsed < best) {
\t\t\tbest = elapsed
\t\t}
\t\tif resp.Close {
\t\t\tbreak
\t\t}
\t}
\tif best > 0 {
\t\treturn best, nil
\t}
\treturn warmFallback, nil
}""",
)

must_replace(
    "app/observatory/burst/healthping.go",
    """// Check implements the HealthChecker
func (h *HealthPing) Check(tags []string) error {
\tif len(tags) == 0 {
\t\treturn nil
\t}
\terrors.LogInfo(h.ctx, "perform one-time health check for tags ", tags)
\th.doCheck(h.ctx, tags, 0, 1)
\treturn nil
}""",
    """// Check implements the HealthChecker
func (h *HealthPing) Check(tags []string) error {
\tif len(tags) == 0 {
\t\treturn nil
\t}
\terrors.LogInfo(h.ctx, "perform one-time health check for tags ", tags)
\th.doCheck(h.ctx, tags, 0, 1)
\treturn nil
}

// CheckFresh runs an immediate parallel probe for all tags and atomically replaces
// each tag's window with the fresh sample so manual re-probing never shows stale averages.
func (h *HealthPing) CheckFresh(tags []string) error {
\tif len(tags) == 0 {
\t\treturn nil
\t}
\terrors.LogInfo(h.ctx, "perform fresh one-time health check for tags ", tags)
\tch := make(chan *rtt, len(tags))
\tfor _, tag := range tags {
\t\thandler := tag
\t\tclient := newPingClient(
\t\t\th.ctx,
\t\t\th.dispatcher,
\t\t\th.Settings.Destination,
\t\t\th.Settings.Timeout,
\t\t\thandler,
\t\t)
\t\tgo func() {
\t\t\terrors.LogDebug(h.ctx, "fresh checking ", handler)
\t\t\tdelay, err := client.MeasureDelay(h.Settings.HttpMethod)
\t\t\tif err == nil {
\t\t\t\tch <- &rtt{handler: handler, value: delay}
\t\t\t\treturn
\t\t\t}
\t\t\tif !h.checkConnectivity() {
\t\t\t\terrors.LogWarning(h.ctx, "network is down")
\t\t\t\tch <- &rtt{handler: handler, value: 0}
\t\t\t\treturn
\t\t\t}
\t\t\terrors.LogWarning(h.ctx, fmt.Sprintf(
\t\t\t\t"error ping %s with %s: %s",
\t\t\t\th.Settings.Destination,
\t\t\t\thandler,
\t\t\t\terr,
\t\t\t))
\t\t\tch <- &rtt{handler: handler, value: rttFailed}
\t\t}()
\t}
\tfor i := 0; i < len(tags); i++ {
\t\tselect {
\t\tcase r := <-ch:
\t\t\tif r.value > 0 {
\t\t\t\th.ResetAndPutResult(r.handler, r.value)
\t\t\t}
\t\tcase <-h.ctx.Done():
\t\t\treturn nil
\t\t}
\t}
\treturn nil
}

// ResetAndPutResult atomically replaces a tag's sample window with a single fresh measurement.
func (h *HealthPing) ResetAndPutResult(tag string, rtt time.Duration) {
\th.access.Lock()
\tdefer h.access.Unlock()
\tif h.Results == nil {
\t\th.Results = make(map[string]*HealthPingRTTS)
\t}
\tvalidity := h.Settings.Interval * time.Duration(h.Settings.SamplingCount) * 2
\tr := NewHealthPingResult(h.Settings.SamplingCount, validity)
\tr.Put(rtt)
\th.Results[tag] = r
}""",
)

burst_obs = read_text("app/observatory/burst/burstobserver.go")
must_replace(
    "app/observatory/burst/burstobserver.go",
    '\t"sync"\n',
    '\t"sync"\n\t"time"\n',
)
must_replace(
    "app/observatory/burst/burstobserver.go",
    """func (o *Observer) Check(tag []string) {
\to.hp.Check(tag)
}

func (o *Observer) createResult() []*observatory.OutboundStatus {
\tvar result []*observatory.OutboundStatus
\to.hp.access.Lock()
\tdefer o.hp.access.Unlock()
\tfor name, value := range o.hp.Results {
\t\tstatus := observatory.OutboundStatus{
\t\t\tAlive:           value.getStatistics().All != value.getStatistics().Fail,
\t\t\tDelay:           value.getStatistics().Average.Milliseconds(),
\t\t\tLastErrorReason: "",
\t\t\tOutboundTag:     name,
\t\t\tLastSeenTime:    0,
\t\t\tLastTryTime:     0,
\t\t\tHealthPing: &observatory.HealthPingMeasurementResult{
\t\t\t\tAll:       int64(value.getStatistics().All),
\t\t\t\tFail:      int64(value.getStatistics().Fail),
\t\t\t\tDeviation: int64(value.getStatistics().Deviation),
\t\t\t\tAverage:   int64(value.getStatistics().Average),
\t\t\t\tMax:       int64(value.getStatistics().Max),
\t\t\t\tMin:       int64(value.getStatistics().Min),
\t\t\t},
\t\t}
\t\tresult = append(result, &status)
\t}
\treturn result
}""",
    """func (o *Observer) Check(tag []string) {
\to.hp.Check(tag)
}

func (o *Observer) ProbeAll() error {
\tif o.config == nil || len(o.config.SubjectSelector) == 0 {
\t\treturn nil
\t}
\ths, ok := o.ohm.(outbound.HandlerSelector)
\tif !ok {
\t\treturn errors.New("outbound.Manager is not a HandlerSelector")
\t}
\ttags := hs.Select(o.config.SubjectSelector)
\to.hp.CheckFresh(tags)
\treturn nil
}

func (o *Observer) createResult() []*observatory.OutboundStatus {
\tvar result []*observatory.OutboundStatus
\to.hp.access.Lock()
\tdefer o.hp.access.Unlock()
\tnow := time.Now()
\tfor name, value := range o.hp.Results {
\t\tst := value.getStatistics()
\t\tvar lastTry, lastSeen int64
\t\ttrailingFails := 0
\t\tcountingFails := true
\t\tif len(value.rtts) > 0 && value.idx >= 0 {
\t\t\tfor step := 0; step < value.cap; step++ {
\t\t\t\tpos := (value.idx - step + value.cap*2) % value.cap
\t\t\t\tr := value.rtts[pos]
\t\t\t\tif r == nil || r.value == rttUntested || now.Sub(r.time) > value.validity {
\t\t\t\t\tcontinue
\t\t\t\t}
\t\t\t\tts := r.time.Unix()
\t\t\t\tif lastTry == 0 || ts > lastTry {
\t\t\t\t\tlastTry = ts
\t\t\t\t}
\t\t\t\tif r.value == rttFailed {
\t\t\t\t\tif countingFails {
\t\t\t\t\t\ttrailingFails++
\t\t\t\t\t}
\t\t\t\t} else {
\t\t\t\t\tcountingFails = false
\t\t\t\t\tif lastSeen == 0 || ts > lastSeen {
\t\t\t\t\t\tlastSeen = ts
\t\t\t\t\t}
\t\t\t\t}
\t\t\t}
\t\t}
\t\talive := st.All > 0 && st.All != st.Fail && trailingFails < 2
\t\tif value.cap <= 1 && trailingFails >= 1 {
\t\t\talive = false
\t\t}
\t\tstatus := observatory.OutboundStatus{
\t\t\tAlive:           alive,
\t\t\tDelay:           st.Average.Milliseconds(),
\t\t\tLastErrorReason: "",
\t\t\tOutboundTag:     name,
\t\t\tLastSeenTime:    lastSeen,
\t\t\tLastTryTime:     lastTry,
\t\t\tHealthPing: &observatory.HealthPingMeasurementResult{
\t\t\t\tAll:       int64(st.All),
\t\t\t\tFail:      int64(st.Fail),
\t\t\t\tDeviation: int64(st.Deviation),
\t\t\t\tAverage:   int64(st.Average),
\t\t\t\tMax:       int64(st.Max),
\t\t\t\tMin:       int64(st.Min),
\t\t\t},
\t\t}
\t\tresult = append(result, &status)
\t}
\treturn result
}""",
)

# Patch ObservatoryService: nil-safe GetOutboundStatus + additive ProbeNow RPC
must_replace(
    "app/observatory/command/command.go",
    """func (s *service) GetOutboundStatus(ctx context.Context, request *GetOutboundStatusRequest) (*GetOutboundStatusResponse, error) {
\tresp, err := s.observatory.GetObservation(ctx)
\tif err != nil {
\t\treturn nil, err
\t}
\tretdata := resp.(*observatory.ObservationResult)
\treturn &GetOutboundStatusResponse{
\t\tStatus: retdata,
\t}, nil
}""",
    """func (s *service) GetOutboundStatus(ctx context.Context, request *GetOutboundStatusRequest) (*GetOutboundStatusResponse, error) {
\tif s.observatory == nil {
\t\treturn &GetOutboundStatusResponse{Status: &observatory.ObservationResult{}}, nil
\t}
\tresp, err := s.observatory.GetObservation(ctx)
\tif err != nil {
\t\treturn nil, err
\t}
\tretdata := resp.(*observatory.ObservationResult)
\treturn &GetOutboundStatusResponse{
\t\tStatus: retdata,
\t}, nil
}

func (s *service) ProbeNow(ctx context.Context, request *GetOutboundStatusRequest) (*GetOutboundStatusResponse, error) {
\tif s.observatory != nil {
\t\tif prober, ok := s.observatory.(interface{ ProbeAll() error }); ok {
\t\t\t_ = prober.ProbeAll()
\t\t}
\t}
\treturn s.GetOutboundStatus(ctx, request)
}""",
)

must_replace(
    "app/observatory/command/command_grpc.pb.go",
    """\tMethods: []grpc.MethodDesc{
\t\t{
\t\t\tMethodName: "GetOutboundStatus",
\t\t\tHandler:    _ObservatoryService_GetOutboundStatus_Handler,
\t\t},
\t},""",
    """\tMethods: []grpc.MethodDesc{
\t\t{
\t\t\tMethodName: "GetOutboundStatus",
\t\t\tHandler:    _ObservatoryService_GetOutboundStatus_Handler,
\t\t},
\t\t{
\t\t\tMethodName: "ProbeNow",
\t\t\tHandler: func(srv interface{}, ctx context.Context, dec func(interface{}) error, interceptor grpc.UnaryServerInterceptor) (interface{}, error) {
\t\t\t\tin := new(GetOutboundStatusRequest)
\t\t\t\tif err := dec(in); err != nil {
\t\t\t\t\treturn nil, err
\t\t\t\t}
\t\t\t\tprober, ok := srv.(interface {
\t\t\t\t\tProbeNow(context.Context, *GetOutboundStatusRequest) (*GetOutboundStatusResponse, error)
\t\t\t\t})
\t\t\t\tif !ok {
\t\t\t\t\treturn srv.(ObservatoryServiceServer).GetOutboundStatus(ctx, in)
\t\t\t\t}
\t\t\t\treturn prober.ProbeNow(ctx, in)
\t\t\t},
\t\t},
\t},""",
)

write_text("infra/conf/loopback.go", """package conf

import (
\t"github.com/xtls/xray-core/common/errors"
\t"google.golang.org/protobuf/proto"
)

type LoopbackConfig struct {
\tInboundTag string          `json:"inboundTag"`
\tSniffing   *SniffingConfig `json:"sniffing"`
}

func (l LoopbackConfig) Build() (proto.Message, error) {
\treturn nil, errors.New("loopback outbound is disabled in this build")
}
""")

write_text("infra/conf/tun.go", """package conf

import (
\t"github.com/xtls/xray-core/common/errors"
\t"google.golang.org/protobuf/proto"
)

type TunConfig struct{}

func (v *TunConfig) Build() (proto.Message, error) {
\treturn nil, errors.New("tun inbound is disabled in this build")
}
""")

def prune_unused_imports(import_block, body, always_drop=()):
    kept = []
    for ln in import_block.splitlines():
        s = ln.strip()
        if not s or s.startswith("//"):
            continue
        if any(d in s for d in always_drop):
            continue
        parts = s.split()
        if len(parts) == 2:
            alias = parts[0]
            if alias == "_":
                kept.append(ln)
                continue
        else:
            alias = parts[0].strip('"').split("/")[-1]
        if re.search(r"\b" + re.escape(alias) + r"\.", body):
            kept.append(ln)
    return kept

# 4. infra/conf/vless.go & vmess.go: strip inbound Build() + inbound import, keep outbound intact
vless_src = read_text("infra/conf/vless.go")
marker_vless = "type VLessReverseConfig struct {"
idx = vless_src.find(marker_vless)
if idx < 0:
    raise RuntimeError("Could not find VLessReverseConfig in infra/conf/vless.go")
vless_head = vless_src[:idx]
vless_tail = vless_src[idx:]
m_imp = re.search(r"import\s*\((.*?)\)", vless_head, re.S)
if not m_imp:
    raise RuntimeError("Could not find import block in infra/conf/vless.go")
vless_stub = (
    "type VLessInboundConfig struct{}\n\n"
    + "func (c *VLessInboundConfig) Build() (proto.Message, error) {\n"
    + '\treturn nil, errors.New("VLESS inbound is disabled in this build")\n'
    + "}\n\n"
)
vless_body = vless_stub + vless_tail
kept_imports = prune_unused_imports(
    m_imp.group(1),
    vless_body,
    always_drop=('"github.com/xtls/xray-core/proxy/vless/inbound"',),
)
vless_new = "package conf\n\nimport (\n" + "\n".join(kept_imports) + "\n)\n\n" + vless_body
write_text("infra/conf/vless.go", vless_new)

vmess_src = read_text("infra/conf/vmess.go")
marker_vmess = "type VMessDefaultConfig struct {"
marker_vmess_out = "type VMessOutboundTarget struct {"
i1 = vmess_src.find(marker_vmess)
i2 = vmess_src.find(marker_vmess_out)
if i1 < 0 or i2 < 0:
    raise RuntimeError("Could not find VMess markers in infra/conf/vmess.go")
m_vimp = re.search(r"import\s*\((.*?)\)", vmess_src[:i1], re.S)
if not m_vimp:
    raise RuntimeError("Could not find import block in infra/conf/vmess.go")
vmess_between = vmess_src[m_vimp.end():i1]
vmess_stub = (
    "type VMessInboundConfig struct{}\n\n"
    + "func (c *VMessInboundConfig) Build() (proto.Message, error) {\n"
    + '\treturn nil, errors.New("VMess inbound is disabled in this build")\n'
    + "}\n\n"
)
vmess_body = vmess_between.lstrip("\n") + vmess_stub + vmess_src[i2:]
vmess_imports = prune_unused_imports(
    m_vimp.group(1),
    vmess_body,
    always_drop=('"github.com/xtls/xray-core/proxy/vmess/inbound"',),
)
vmess_new = "package conf\n\nimport (\n" + "\n".join(vmess_imports) + "\n)\n\n" + vmess_body
write_text("infra/conf/vmess.go", vmess_new)

# 5. infra/conf/xray.go: remove proxy/vless/inbound import and case *inbound.Config in validateXDrive
xray_go = read_text("infra/conf/xray.go")
old_imp = '\t"github.com/xtls/xray-core/proxy/vless/inbound"\n'
if old_imp not in xray_go:
    raise RuntimeError("proxy/vless/inbound import not found in infra/conf/xray.go")
xray_go = xray_go.replace(old_imp, "", 1)
# Remove case *inbound.Config: ... up to default:
xray_go, n_sub = re.subn(
    r"\tcase \*inbound\.Config:.*?(?=\tdefault:)",
    "",
    xray_go,
    count=1,
    flags=re.S,
)
if n_sub != 1:
    raise RuntimeError("case *inbound.Config not found in infra/conf/xray.go")
write_text("infra/conf/xray.go", xray_go)

# 6. Drop vishvananda/netlink via tun_default.go for both proxy/tun and proxy/wireguard
remove_path("proxy/tun/tun_linux.go")
must_replace(
    "proxy/tun/tun_default.go",
    "//go:build !linux && !windows && !android && !darwin && !freebsd",
    "//go:build !windows && !android && !darwin && !freebsd",
)
remove_path("proxy/wireguard/tun_linux.go")
must_replace(
    "proxy/wireguard/tun_default.go",
    "//go:build !linux\n",
    "",
)

# 7. Strip embedded Lua engine (gopher-lua / gopher-luar)
for fn in os.listdir(rpath("common/lua")):
    if fn.endswith(".go"):
        remove_path(os.path.join("common/lua", fn))
write_text("common/lua/stub.go", """package lua

import "github.com/xtls/xray-core/common/errors"

type Program struct{}

func Compile(script string) (*Program, error) {
\treturn nil, errors.New("Lua scripting is disabled in this build")
}
""")

for rel in [
    "common/geodata/lua.go",
    "common/log/lua.go",
    "app/dns/lua.go",
    "app/router/lua.go",
    "transport/internet/finalmask/noise/lua.go",
]:
    remove_path(rel)

write_text("app/dns/script.go", """package dns

import (
\t"github.com/xtls/xray-core/common/errors"
\t"github.com/xtls/xray-core/common/net"
\t"github.com/xtls/xray-core/features/dns"
)

type scriptEngine struct{}

func newScriptEngine(script string) (*scriptEngine, error) {
\treturn nil, errors.New("DNS Lua script is disabled in this build")
}

func (e *scriptEngine) start(server *DNS) error {
\treturn errors.New("DNS Lua script is disabled in this build")
}

func (e *scriptEngine) close() {}

func (e *scriptEngine) query(domain string, option dns.IPOption) ([]net.IP, uint32, error) {
\treturn nil, 0, errors.New("DNS Lua script is disabled in this build")
}
""")

write_text("app/router/script.go", """package router

import (
\t"github.com/xtls/xray-core/common/errors"
\t"github.com/xtls/xray-core/features/routing"
)

type scriptEngine struct{}

func newScriptEngine(script string) (*scriptEngine, error) {
\treturn nil, errors.New("routing Lua script is disabled in this build")
}

func (e *scriptEngine) start(router *Router) error {
\treturn errors.New("routing Lua script is disabled in this build")
}

func (e *scriptEngine) close() {}

func (e *scriptEngine) pickRoute(ctx routing.Context) (routing.Route, error) {
\treturn nil, errors.New("routing Lua script is disabled in this build")
}
""")

write_text("transport/internet/finalmask/noise/script.go", """package noise

import (
\t"time"

\t"github.com/xtls/xray-core/common/errors"
)

type scriptEngine struct{}

type scriptPacket struct {
\tpacket []byte
\tdelay  time.Duration
}

func (c *Config) engine() (*scriptEngine, error) {
\treturn nil, errors.New("noise Lua script is disabled in this build")
}

func (e *scriptEngine) packets(addr string, into []scriptPacket) ([]scriptPacket, error) {
\treturn nil, errors.New("noise Lua script is disabled in this build")
}
""")

# 8. Strip UPnP / NAT-PMP (libp2p/go-nat, goupnp, ssdp, nat-pmp)
write_text("transport/internet/finalmask/realm/portmap.go", """package realm

import (
\t"context"
\t"errors"
\t"net/netip"
\t"time"
)

var ErrInvalidPortMapConfig = errors.New("invalid port mapping config")

type PortMapConfig struct {
\tTimeout  time.Duration
\tLifetime time.Duration
}

type PortMapper struct {
\tinternalPort int
\tconfig       PortMapConfig
}

func NewPortMapper(ctx context.Context, internalPort int, config PortMapConfig) (*PortMapper, error) {
\treturn nil, errors.New("UPnP/NAT-PMP port mapping is disabled in this build")
}

func (m *PortMapper) Renew(ctx context.Context) (bool, error) {
\treturn false, errors.New("UPnP/NAT-PMP port mapping is disabled in this build")
}

func (m *PortMapper) ExternalAddr() netip.AddrPort {
\treturn netip.AddrPort{}
}

func (m *PortMapper) InternalPort() int {
\treturn m.internalPort
}

func (m *PortMapper) Lifetime() time.Duration {
\treturn m.config.Lifetime
}

func (m *PortMapper) GatewayType() string {
\treturn ""
}

func (m *PortMapper) Close() error {
\treturn nil
}
""")

# 9. Strip unused CLI commands (keep run, version, and api)
for rel in [
    "main/commands/all/base64",
    "main/commands/all/convert",
    "main/commands/all/lua",
    "main/commands/all/tls",
    "main/commands/all/curve25519.go",
    "main/commands/all/ed25519.go",
    "main/commands/all/mldsa65.go",
    "main/commands/all/mlkem768.go",
    "main/commands/all/uuid.go",
    "main/commands/all/vlessenc.go",
    "main/commands/all/wg.go",
    "main/commands/all/x25519.go",
]:
    remove_path(rel)

write_text("main/commands/all/commands.go", """package all

import (
\t"github.com/xtls/xray-core/main/commands/all/api"
\t"github.com/xtls/xray-core/main/commands/base"
)

func init() {
\tbase.RootCommand.Commands = append(
\t\tbase.RootCommand.Commands,
\t\tapi.CmdAPI,
\t)
}
""")

# 10. Keep only fancyss-used API subcommands
keep_api_files = {
    "api.go",
    "shared.go",
    "stats_get.go",
    "stats_query.go",
    "outbounds_add.go",
    "outbounds_remove.go",
    "outbounds_list.go",
    "rules_add.go",
    "rules_remove.go",
    "rules_list.go",
}
api_dir = rpath("main/commands/all/api")
for fn in os.listdir(api_dir):
    if fn not in keep_api_files:
        remove_path(os.path.join("main/commands/all/api", fn))

write_text("main/commands/all/api/api.go", """package api

import (
\t"github.com/xtls/xray-core/main/commands/base"
)

var CmdAPI = &base.Command{
\tUsageLine: "{{.Exec}} api",
\tShort:     "Call an API in an Xray process",
\tLong: `{{.Exec}} {{.LongName}} provides tools to manipulate Xray via its API.
`,
\tCommands: []*base.Command{
\t\tcmdGetStats,
\t\tcmdQueryStats,
\t\tcmdAddOutbounds,
\t\tcmdRemoveOutbounds,
\t\tcmdListOutbounds,
\t\tcmdAddRules,
\t\tcmdRemoveRules,
\t\tcmdListRules,
\t},
}
""")

# 10b. infra/conf/serial/loader.go: drop go-toml and ghodss/yaml (gopkg.in/yaml.v2)
write_text("infra/conf/serial/loader.go", """package serial

import (
\t"bytes"
\t"encoding/json"
\t"io"

\t"github.com/xtls/xray-core/common/errors"
\t"github.com/xtls/xray-core/core"
\t"github.com/xtls/xray-core/infra/conf"
\tjson_reader "github.com/xtls/xray-core/infra/conf/json"
)

type offset struct {
\tline int
\tchar int
}

func findOffset(b []byte, o int) *offset {
\tif o >= len(b) || o < 0 {
\t\treturn nil
\t}

\tline := 1
\tchar := 0
\tfor i, x := range b {
\t\tif i == o {
\t\t\tbreak
\t\t}
\t\tif x == '\\n' {
\t\t\tline++
\t\t\tchar = 0
\t\t} else {
\t\t\tchar++
\t\t}
\t}

\treturn &offset{line: line, char: char}
}

func DecodeJSONConfig(reader io.Reader) (*conf.Config, error) {
\tjsonConfig := &conf.Config{}

\tjsonContent := bytes.NewBuffer(make([]byte, 0, 10240))
\tjsonReader := io.TeeReader(&json_reader.Reader{
\t\tReader: reader,
\t}, jsonContent)
\tdecoder := json.NewDecoder(jsonReader)

\tif err := decoder.Decode(jsonConfig); err != nil {
\t\tvar pos *offset
\t\tcause := errors.Cause(err)
\t\tswitch tErr := cause.(type) {
\t\tcase *json.SyntaxError:
\t\t\tpos = findOffset(jsonContent.Bytes(), int(tErr.Offset))
\t\tcase *json.UnmarshalTypeError:
\t\t\tpos = findOffset(jsonContent.Bytes(), int(tErr.Offset))
\t\t}
\t\tif pos != nil {
\t\t\treturn nil, errors.New("failed to read config file at line ", pos.line, " char ", pos.char).Base(err)
\t\t}
\t\treturn nil, errors.New("failed to read config file").Base(err)
\t}

\treturn jsonConfig, nil
}

func DecodeJSONConfigStrict(reader io.Reader) (*conf.Config, error) {
\tdata, err := io.ReadAll(reader)
\tif err != nil {
\t\treturn nil, errors.New("failed to read config file").Base(err)
\t}
\tjsonConfig := &conf.Config{}
\tif err := json.Unmarshal(data, jsonConfig); err != nil {
\t\treturn nil, errors.New("failed to parse remote JSON config").Base(err)
\t}
\treturn jsonConfig, nil
}

func LoadJSONConfig(reader io.Reader) (*core.Config, error) {
\tjsonConfig, err := DecodeJSONConfig(reader)
\tif err != nil {
\t\treturn nil, err
\t}

\tpbConfig, err := jsonConfig.Build()
\tif err != nil {
\t\treturn nil, errors.New("failed to parse json config").Base(err)
\t}

\treturn pbConfig, nil
}

func DecodeTOMLConfig(reader io.Reader) (*conf.Config, error) {
\treturn nil, errors.New("TOML config is disabled in this build")
}

func LoadTOMLConfig(reader io.Reader) (*core.Config, error) {
\treturn nil, errors.New("TOML config is disabled in this build")
}

func DecodeYAMLConfig(reader io.Reader) (*conf.Config, error) {
\treturn nil, errors.New("YAML config is disabled in this build")
}

func LoadYAMLConfig(reader io.Reader) (*core.Config, error) {
\treturn nil, errors.New("YAML config is disabled in this build")
}
""")

print("Option B (Lite) patches applied successfully.")
PY

build_one() {
	local arch="$1"
	local GOARM=""
	local GOARCH=""

	case "${arch}" in
		armv5)
			GOARM=5
			GOARCH=arm
			;;
		armv7)
			GOARM=7
			GOARCH=arm
			;;
		arm64)
			GOARM=""
			GOARCH=arm64
			;;
		amd64)
			GOARM=""
			GOARCH=amd64
			;;
		*)
			echo "Unknown arch: ${arch}" >&2
			exit 1
			;;
	esac

	local LDFLAGS="-s -w -buildid= -X github.com/xtls/xray-core/core.build=${COMMITHASH}"
	echo "Compile xray (lite) ${arch} GOARM=${GOARM:-} GOARCH=${GOARCH}..."
	(
		cd "${WORK_DIR}/src"
		env CGO_ENABLED=0 GOOS=linux GOARM="${GOARM}" GOARCH="${GOARCH}" \
			go build -o "${WORK_DIR}/out/xray_${arch}" -trimpath -ldflags "${LDFLAGS}" ./main
	)
}

build_one armv5
build_one armv7
build_one arm64
if [ "${BUILD_AMD64:-0}" = "1" ]; then
	build_one amd64
	if [ -n "${AMD64_OUT:-}" ]; then
		cp -f "${WORK_DIR}/out/xray_amd64" "${AMD64_OUT}"
	fi
	rm -f "${WORK_DIR}/out/xray_amd64"
fi

echo "-----------------------------------------------------------------"
echo "RAW sizes (Option B / Lite):"
ls -l "${WORK_DIR}/out/"*
RAW_ARM64="$(stat -c %s "${WORK_DIR}/out/xray_arm64")"
RAW_ARMV7="$(stat -c %s "${WORK_DIR}/out/xray_armv7")"
RAW_ARMV5="$(stat -c %s "${WORK_DIR}/out/xray_armv5")"
echo "-----------------------------------------------------------------"

# Verify forbidden packages were actually eliminated from arm64 binary
FORBIDDEN_RE='vishvananda/netlink|yuin/gopher-lua|layeh\.com/gopher-luar|pelletier/go-toml|gopkg\.in/yaml|libp2p/go-nat|huin/goupnp'
if grep -a -qE "${FORBIDDEN_RE}" "${WORK_DIR}/out/xray_arm64"; then
	echo "ERROR: Forbidden trimmed dependency still present in xray_arm64!" >&2
	strings "${WORK_DIR}/out/xray_arm64" | grep -E "${FORBIDDEN_RE}" | head -n 20 >&2 || true
	exit 1
fi
if ! grep -a -q "xray-core/app/dns" "${WORK_DIR}/out/xray_arm64"; then
	echo "ERROR: Built-in app/dns missing from xray_arm64!" >&2
	exit 1
fi
if ! grep -a -q "xray-core/app/observatory/burst" "${WORK_DIR}/out/xray_arm64"; then
	echo "ERROR: Built-in app/observatory/burst missing from xray_arm64!" >&2
	exit 1
fi
echo "Dependency audit OK: netlink, gopher-lua, toml, yaml, go-nat/goupnp eliminated; app/dns & app/observatory/burst preserved."

# Keep existing UPX policy:
# - arm64/armv7: upx-5.0.2
# - armv5:       upx-4.2.4
echo "Compressing with UPX (arm64/armv7: upx-5.0.2, armv5: upx-4.2.4)..."
upx-5.0.2 -q --lzma --ultra-brute "${WORK_DIR}/out/xray_arm64"
upx-5.0.2 -q --lzma --ultra-brute "${WORK_DIR}/out/xray_armv7"
upx-4.2.4 -q --lzma --ultra-brute "${WORK_DIR}/out/xray_armv5"

upx-5.0.2 -q -t "${WORK_DIR}/out/xray_arm64"
upx-5.0.2 -q -t "${WORK_DIR}/out/xray_armv7"
upx-4.2.4 -q -t "${WORK_DIR}/out/xray_armv5"

UPX_ARM64="$(stat -c %s "${WORK_DIR}/out/xray_arm64")"
UPX_ARMV7="$(stat -c %s "${WORK_DIR}/out/xray_armv7")"
UPX_ARMV5="$(stat -c %s "${WORK_DIR}/out/xray_armv5")"

(
	cd "${WORK_DIR}/out"
	md5sum xray_arm64 xray_armv5 xray_armv7 > md5sum.txt
	sha256sum xray_arm64 xray_armv5 xray_armv7 > sha256sum.txt
)

rm -rf "${DIR:?}/${OUTDIR}"
mv -f "${WORK_DIR}/out" "${DIR}/${OUTDIR}"

if [ "${APPLY_LATEST}" = "1" ]; then
	if [ "${BUILD_REF}" = "tag" ]; then
		echo -n "${OUTDIR}" > "${DIR}/latest_2.txt"
	else
		echo -n "${OUTDIR}" > "${DIR}/latest_2_main.txt"
	fi
fi

echo "-----------------------------------------------------------------"
echo "RESULT lite arm64 raw=${RAW_ARM64} upx=${UPX_ARM64}"
echo "RESULT lite armv7 raw=${RAW_ARMV7} upx=${UPX_ARMV7}"
echo "RESULT lite armv5 raw=${RAW_ARMV5} upx=${UPX_ARMV5}"
echo "done: ${DIR}/${OUTDIR}"
