#!/usr/bin/env bash
# Build trimmed Xray-core (Option C / Minimal, KEEPING built-in app/dns) for fancyss (arm64, armv7, armv5).
#
# Option C (Minimal + DNS) keeps all fancyss-supported protocols & built-in DNS:
#   - Outbounds: VLESS (XTLS/Vision/REALITY), VMess, Trojan, Shadowsocks (incl. 2022),
#                Hysteria2 (Salamander), SOCKS, HTTP, Freedom, Blackhole, DNS.
#   - Transports: TCP/RAW, UDP, WebSocket, HTTPUpgrade, gRPC, XHTTP (splithttp),
#                 XDRIVE (S3/WebDAV/etc.), mKCP, Hysteria2, TLS, REALITY, FinalMask.
#   - Built-in app/dns & proxy/dns, geodata, stats, commander/API (ado/rmo/lso/
#     adrules/rmrules/lsrules/statsquery/stats).
#
# Trimmed (everything in Option B Lite, PLUS WireGuard & MASQUE):
#   - WireGuard proxy (proxy/wireguard + golang.zx2c4.com/wireguard)
#   - MASQUE proxy & transport (proxy/masque + transport/internet/masque)
#   - Kernel TUN & vishvananda/netlink (proxy/tun completely unreachable)
#   - Embedded Lua engine (gopher-lua / gopher-luar / common/lua & script hooks)
#   - UPnP / NAT-PMP port mapping (libp2p/go-nat, goupnp, ssdp, nat-pmp)
#   - TOML / YAML config loaders (JSON kept)
#   - Server-only inbounds (vless/inbound, vmess/inbound)
#   - Unused apps (reverse, metrics, observatory, fakedns, log/command, loopback)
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
	v*)
		BUILD_TAG="$1"
		shift
		;;
	--help|-h)
		cat <<-EOF
		Usage:
		  $(basename "$0")            # build latest tag (minimal+dns build)
		  $(basename "$0") v26.11.9   # build specified tag (minimal+dns build)
		  $(basename "$0") --main     # build latest commit of main (minimal+dns build)

		Environment variables:
		  APPLY_LATEST=1   Update latest_2.txt (or latest_2_main.txt) after build (default: 0)
		  SKIP_FETCH=1     Skip git fetch/pull when local repo already has the target ref
		  GO_VERSION=...   Go toolchain version under .build_xray/ (default: ${GO_VERSION})
		EOF
		exit 0
		;;
esac

echo "-----------------------------------------------------------------"
echo "Building Xray-core Option C (Minimal, keeping app/dns)"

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
OUTDIR="${VERSIONTAG}-${COMMITHASH}-minimal"

echo "Build ref   : ${BUILD_REF} (${TARGET_REF})"
echo "Version tag : ${VERSIONTAG}"
echo "Commit hash : ${COMMITHASH}"
echo "Output dir  : ${OUTDIR}"

WORK_DIR="$(mktemp -d /tmp/xray-build-minimal.XXXXXX)"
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

echo "Applying Option C (Minimal + DNS) trim patches..."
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

# 1. main/distro/all/all.go: KEEP app/dns, proxy/dns, proxy/http; drop wireguard, masque, etc.
all_go = read_text("main/distro/all/all.go")
drop_imports = [
    '"github.com/xtls/xray-core/app/log/command"',
    '"github.com/xtls/xray-core/app/observatory/command"',
    '"github.com/xtls/xray-core/app/dns/fakedns"',
    '"github.com/xtls/xray-core/app/metrics"',
    '"github.com/xtls/xray-core/app/reverse"',
    '"github.com/xtls/xray-core/app/observatory"',
    '"github.com/xtls/xray-core/proxy/loopback"',
    '"github.com/xtls/xray-core/proxy/masque"',
    '"github.com/xtls/xray-core/proxy/vless/inbound"',
    '"github.com/xtls/xray-core/proxy/vmess/inbound"',
    '"github.com/xtls/xray-core/proxy/wireguard"',
    '"github.com/xtls/xray-core/transport/internet/masque"',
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
if removed_count != len(drop_imports):
    raise RuntimeError("Expected %d drops in all.go, got %d" % (len(drop_imports), removed_count))
write_text("main/distro/all/all.go", "".join(new_lines))

# 2. infra/conf/api.go: drop loggerservice and observatoryservice
write_text("infra/conf/api.go", """package conf

import (
\t"strings"

\t"github.com/xtls/xray-core/app/commander"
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
\t\t}
\t}

\treturn &commander.Config{
\t\tTag:     c.Tag,
\t\tListen:  c.Listen,
\t\tService: services,
\t}, nil
}
""")

# 3. infra/conf stubs for removed apps/inbounds/outbounds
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

write_text("infra/conf/observatory.go", """package conf

import (
\t"github.com/xtls/xray-core/common/errors"
\t"github.com/xtls/xray-core/infra/conf/cfgcommon/duration"
\t"google.golang.org/protobuf/proto"
)

type ObservatoryConfig struct {
\tSubjectSelector   []string          `json:"subjectSelector"`
\tProbeURL          string            `json:"probeURL"`
\tProbeInterval     duration.Duration `json:"probeInterval"`
\tEnableConcurrency bool              `json:"enableConcurrency"`
}

func (o *ObservatoryConfig) Build() (proto.Message, error) {
\treturn nil, errors.New("observatory is disabled in this build")
}

type BurstObservatoryConfig struct {
\tSubjectSelector []string             `json:"subjectSelector"`
\tHealthCheck     *HealthCheckSettings `json:"pingConfig,omitempty"`
}

func (b BurstObservatoryConfig) Build() (proto.Message, error) {
\treturn nil, errors.New("burstObservatory is disabled in this build")
}
""")

write_text("infra/conf/router_strategy.go", """package conf

import (
\t"google.golang.org/protobuf/proto"

\t"github.com/xtls/xray-core/app/router"
\t"github.com/xtls/xray-core/common/errors"
\t"github.com/xtls/xray-core/infra/conf/cfgcommon/duration"
)

const (
\tstrategyRandom     string = "random"
\tstrategyLeastPing  string = "leastping"
\tstrategyRoundRobin string = "roundrobin"
\tstrategyLeastLoad  string = "leastload"
)

var strategyConfigLoader = NewJSONConfigLoader(ConfigCreatorCache{
\tstrategyRandom:     func() interface{} { return new(strategyEmptyConfig) },
\tstrategyLeastPing:  func() interface{} { return new(strategyEmptyConfig) },
\tstrategyRoundRobin: func() interface{} { return new(strategyEmptyConfig) },
\tstrategyLeastLoad:  func() interface{} { return new(strategyLeastLoadConfig) },
}, "type", "settings")

type strategyEmptyConfig struct{}

func (v *strategyEmptyConfig) Build() (proto.Message, error) {
\treturn nil, nil
}

type strategyLeastLoadConfig struct {
\tCosts     []*router.StrategyWeight `json:"costs,omitempty"`
\tBaselines []duration.Duration      `json:"baselines,omitempty"`
\tExpected  int32                    `json:"expected,omitempty"`
\tMaxRTT    duration.Duration        `json:"maxRTT,omitempty"`
\tTolerance float64                  `json:"tolerance,omitempty"`
}

type HealthCheckSettings struct {
\tDestination   string            `json:"destination"`
\tConnectivity  string            `json:"connectivity"`
\tInterval      duration.Duration `json:"interval"`
\tSamplingCount int               `json:"sampling"`
\tTimeout       duration.Duration `json:"timeout"`
\tHttpMethod    string            `json:"httpMethod"`
}

func (h HealthCheckSettings) Build() (proto.Message, error) {
\treturn nil, errors.New("burstObservatory health check is disabled in this build")
}

func (v *strategyLeastLoadConfig) Build() (proto.Message, error) {
\tconfig := &router.StrategyLeastLoadConfig{}
\tconfig.Costs = v.Costs
\tconfig.Tolerance = float32(v.Tolerance)
\tif config.Tolerance < 0 {
\t\tconfig.Tolerance = 0
\t}
\tif config.Tolerance > 1 {
\t\tconfig.Tolerance = 1
\t}
\tconfig.Expected = v.Expected
\tif config.Expected < 0 {
\t\tconfig.Expected = 0
\t}
\tconfig.MaxRTT = int64(v.MaxRTT)
\tif config.MaxRTT < 0 {
\t\tconfig.MaxRTT = 0
\t}
\tconfig.Baselines = make([]int64, 0)
\tfor _, b := range v.Baselines {
\t\tif b <= 0 {
\t\t\tcontinue
\t\t}
\t\tconfig.Baselines = append(config.Baselines, int64(b))
\t}
\treturn config, nil
}
""")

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

write_text("infra/conf/wireguard.go", """package conf

import (
\t"github.com/xtls/xray-core/common/errors"
\t"google.golang.org/protobuf/proto"
)

type WireGuardConfig struct {
\tIsClient bool `json:""`
}

func (c *WireGuardConfig) Build() (proto.Message, error) {
\treturn nil, errors.New("WireGuard is disabled in this build")
}
""")

write_text("infra/conf/masque.go", """package conf

import (
\t"github.com/xtls/xray-core/common/errors"
\t"google.golang.org/protobuf/proto"
)

type MasqueClientConfig struct{}

func (c *MasqueClientConfig) Build() (proto.Message, error) {
\treturn nil, errors.New("MASQUE is disabled in this build")
}

type MasqueServerConfig struct{}

func (c *MasqueServerConfig) Build() (proto.Message, error) {
\treturn nil, errors.New("MASQUE is disabled in this build")
}
""")

# 4. infra/conf/transport_method.go: stub MasqueConfig & drop transport/internet/masque
tm_src = read_text("infra/conf/transport_method.go")
m_tm_imp = re.search(r"import\s*\((.*?)\)", tm_src, re.S)
if not m_tm_imp:
    raise RuntimeError("Could not find import block in infra/conf/transport_method.go")
tm_body = tm_src[m_tm_imp.end():]
i_m1 = tm_body.find("type MasqueWarpConfig struct {")
i_m2 = tm_body.find("func readFileOrString(")
if i_m1 < 0 or i_m2 < 0 or i_m2 <= i_m1:
    raise RuntimeError("Could not locate MasqueConfig block in infra/conf/transport_method.go")
masque_stub = (
    "type MasqueConfig struct{}\n\n"
    + "func (c *MasqueConfig) Build() (proto.Message, error) {\n"
    + '\treturn nil, errors.New("MASQUE transport is disabled in this build")\n'
    + "}\n\n"
)
tm_body_new = tm_body[:i_m1] + masque_stub + tm_body[i_m2:]
tm_imports = prune_unused_imports(
    m_tm_imp.group(1),
    tm_body_new,
    always_drop=('"github.com/xtls/xray-core/transport/internet/masque"',),
)
write_text(
    "infra/conf/transport_method.go",
    "package conf\n\nimport (\n" + "\n".join(tm_imports) + "\n)\n" + tm_body_new,
)

# 5. infra/conf/vless.go & vmess.go: strip inbound Build() + inbound import, keep outbound intact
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
write_text("infra/conf/vless.go", "package conf\n\nimport (\n" + "\n".join(kept_imports) + "\n)\n\n" + vless_body)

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
write_text("infra/conf/vmess.go", "package conf\n\nimport (\n" + "\n".join(vmess_imports) + "\n)\n\n" + vmess_body)

# 6. infra/conf/xray.go: remove proxy/vless/inbound and proxy/masque imports & checks
xray_go = read_text("infra/conf/xray.go")
for imp in [
    '\t"github.com/xtls/xray-core/proxy/vless/inbound"\n',
    '\t"github.com/xtls/xray-core/proxy/masque"\n',
]:
    if imp not in xray_go:
        raise RuntimeError("Import not found in infra/conf/xray.go: %s" % imp.strip())
    xray_go = xray_go.replace(imp, "", 1)

xray_go, n_sub = re.subn(
    r"\tcase \*inbound\.Config:.*?(?=\tdefault:)",
    "",
    xray_go,
    count=1,
    flags=re.S,
)
if n_sub != 1:
    raise RuntimeError("case *inbound.Config not found in infra/conf/xray.go")

old_m_in = '\tif _, ok := ts.(*masque.ServerConfig); !ok && receiverSettings.StreamSettings != nil && receiverSettings.StreamSettings.ProtocolName == "masque" {\n\t\treturn nil, errors.New("the masque transport can only be used by the masque inbound")\n\t}'
new_m_in = '\tif receiverSettings.StreamSettings != nil && receiverSettings.StreamSettings.ProtocolName == "masque" {\n\t\treturn nil, errors.New("MASQUE transport is disabled in this build")\n\t}'
if old_m_in not in xray_go:
    raise RuntimeError("masque inbound check not found in infra/conf/xray.go")
xray_go = xray_go.replace(old_m_in, new_m_in, 1)

old_m_out = '\tif _, ok := ts.(*masque.ClientConfig); !ok && senderSettings.StreamSettings != nil && senderSettings.StreamSettings.ProtocolName == "masque" {\n\t\treturn nil, errors.New("the masque transport can only be used by the masque outbound")\n\t}'
new_m_out = '\tif senderSettings.StreamSettings != nil && senderSettings.StreamSettings.ProtocolName == "masque" {\n\t\treturn nil, errors.New("MASQUE transport is disabled in this build")\n\t}'
if old_m_out not in xray_go:
    raise RuntimeError("masque outbound check not found in infra/conf/xray.go")
xray_go = xray_go.replace(old_m_out, new_m_out, 1)
write_text("infra/conf/xray.go", xray_go)

# 7. Drop vishvananda/netlink via tun_default.go (belt-and-suspenders)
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

# 8. Strip embedded Lua engine (gopher-lua / gopher-luar)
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

# 9. Strip UPnP / NAT-PMP (libp2p/go-nat, goupnp, ssdp, nat-pmp)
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

# 10. Strip unused CLI commands (keep run, version, and api)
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

# 11. Keep only fancyss-used API subcommands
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

# 11b. infra/conf/serial/loader.go: drop go-toml and ghodss/yaml (gopkg.in/yaml.v2)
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

print("Option C (Minimal + DNS) patches applied successfully.")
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
		*)
			echo "Unknown arch: ${arch}" >&2
			exit 1
			;;
	esac

	local LDFLAGS="-s -w -buildid= -X github.com/xtls/xray-core/core.build=${COMMITHASH}"
	echo "Compile xray (minimal+dns) ${arch} GOARM=${GOARM:-} GOARCH=${GOARCH}..."
	(
		cd "${WORK_DIR}/src"
		env CGO_ENABLED=0 GOOS=linux GOARM="${GOARM}" GOARCH="${GOARCH}" \
			go build -o "${WORK_DIR}/out/xray_${arch}" -trimpath -ldflags "${LDFLAGS}" ./main
	)
}

build_one armv5
build_one armv7
build_one arm64

echo "-----------------------------------------------------------------"
echo "RAW sizes (Option C / Minimal + DNS):"
ls -l "${WORK_DIR}/out/"*
RAW_ARM64="$(stat -c %s "${WORK_DIR}/out/xray_arm64")"
RAW_ARMV7="$(stat -c %s "${WORK_DIR}/out/xray_armv7")"
RAW_ARMV5="$(stat -c %s "${WORK_DIR}/out/xray_armv5")"
echo "-----------------------------------------------------------------"

# Verify forbidden packages were eliminated AND app/dns was preserved!
FORBIDDEN_RE='vishvananda/netlink|yuin/gopher-lua|layeh\.com/gopher-luar|pelletier/go-toml|gopkg\.in/yaml|libp2p/go-nat|huin/goupnp|golang\.zx2c4\.com/wireguard|xray-core/proxy/wireguard|xray-core/proxy/masque|xray-core/transport/internet/masque|xray-core/proxy/tun'
if grep -a -qE "${FORBIDDEN_RE}" "${WORK_DIR}/out/xray_arm64"; then
	echo "ERROR: Forbidden trimmed dependency still present in xray_arm64!" >&2
	strings "${WORK_DIR}/out/xray_arm64" | grep -E "${FORBIDDEN_RE}" | head -n 20 >&2 || true
	exit 1
fi
if ! grep -a -q "xray-core/app/dns" "${WORK_DIR}/out/xray_arm64"; then
	echo "ERROR: Built-in app/dns missing from xray_arm64!" >&2
	exit 1
fi
echo "Dependency audit OK: wireguard, masque, tun, netlink, gopher-lua, toml, yaml, go-nat eliminated; app/dns preserved."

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
echo "RESULT minimal arm64 raw=${RAW_ARM64} upx=${UPX_ARM64}"
echo "RESULT minimal armv7 raw=${RAW_ARMV7} upx=${UPX_ARMV7}"
echo "RESULT minimal armv5 raw=${RAW_ARMV5} upx=${UPX_ARMV5}"
echo "done: ${DIR}/${OUTDIR}"
