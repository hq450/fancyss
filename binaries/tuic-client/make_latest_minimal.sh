#!/usr/bin/env bash
set -euo pipefail

# Build fancyss TUIC client (Minimal / Option C):
#   Everything in make_latest_lite.sh (Option B), PLUS stripping features unused by fancyss:
#     - Removes Quiche / BoringSSL backend (keeps Quinn + rustls + aws-lc-rs w/ ECH & PQ TLS)
#     - Removes clap CLI parser (replaced by minimal -c/--config/-V/--version/-h/--help parser)
#     - Removes figment + toml + serde_yaml + figment-json5 + json5 (uses pure serde_json;
#       preserves 100% of legacy {"relay":{...}} and 2.x native JSON config compatibility)
#     - Removes chrono + time + tracing-subscriber ansi/local-time/tracing-log bloat
#     - Removes upstream_proxy (SOCKS5 proxy chain) and tcp_forward/udp_forward (drops wind-base)
#     - Enables panic = "abort", debug = 0, force-unwind-tables=no, fat LTO, opt-level = "z"
#     - Cross-compiles static musl binaries for arm64 & armv7 and packs with UPX

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "${SCRIPT_DIR}"

export PATH="${HOME}/.cargo/bin:${PATH}"
UPX5="${UPX5:-upx-5.0.2}"
UPX4="${UPX4:-upx-4.2.4}"
REPO_URL="${REPO_URL:-https://github.com/Itsusinn/tuic.git}"
API_URL="${API_URL:-https://api.github.com/repos/Itsusinn/tuic/releases/latest}"
TAG="${TAG:-}"
APPLY_LATEST="${APPLY_LATEST:-0}"
KEEP_WORK="${KEEP_WORK:-0}"

find_zig() {
	if [ -n "${ZIG_BIN:-}" ] && [ -x "${ZIG_BIN}" ]; then
		echo "${ZIG_BIN}"
		return 0
	fi
	if command -v zig >/dev/null 2>&1; then
		command -v zig
		return 0
	fi
	local p
	p="$(find "${HOME}/.local/zig" /tmp/zig -maxdepth 3 -type f -name zig 2>/dev/null | sort -V | tail -n 1 || true)"
	if [ -n "${p}" ] && [ -x "${p}" ]; then
		echo "${p}"
		return 0
	fi
	echo "error: zig (>= 0.13) not found; install zig or set ZIG_BIN" >&2
	exit 127
}

require_cmd() {
	if ! command -v "$1" >/dev/null 2>&1; then
		echo "error: missing command: $1" >&2
		exit 127
	fi
}

require_cmd git
require_cmd cargo
require_cmd rustc
require_cmd rustup
require_cmd cmake
require_cmd python3
require_cmd md5sum
require_cmd "${UPX5}"
require_cmd "${UPX4}"
ZIG_BIN="$(find_zig)"

if [ -z "${TAG}" ]; then
	echo "fetching latest tuic release tag ..."
	TAG="$(curl -fsSL --retry 3 --retry-delay 1 "${API_URL}" | python3 -c 'import json,sys; print(json.load(sys.stdin)["tag_name"])')"
fi
[ -n "${TAG}" ] || { echo "error: empty TAG" >&2; exit 1; }

VER="${TAG#v}"
OUT_DIR="${OUT_DIR:-v${VER}-minimal}"
WORK_DIR="${WORK_DIR:-/tmp/tuic-build-minimal-${VER}}"

echo "=== TUIC Minimal (Option C) build ==="
echo "Tag:     ${TAG}"
echo "Rustc:   $(rustc --version)"
echo "Zig CC:  ${ZIG_BIN} ($("${ZIG_BIN}" version))"
echo "Out dir: ${SCRIPT_DIR}/${OUT_DIR}"

rustup target add aarch64-unknown-linux-musl armv7-unknown-linux-musleabi >/dev/null

rm -rf "${WORK_DIR}"
mkdir -p "${WORK_DIR}/wrappers"
git clone --depth 1 --branch "${TAG}" "${REPO_URL}" "${WORK_DIR}/src"

cat > "${WORK_DIR}/wrappers/cc-aarch64" <<EOF
#!/usr/bin/env bash
args=()
skip=0
for a in "\$@"; do
	if [ "\$skip" = "1" ]; then skip=0; continue; fi
	case "\$a" in
		--target=*) continue ;;
		-target|--target) skip=1; continue ;;
		-Wl,--fix-cortex-a53-843419) continue ;;
		*) args+=("\$a") ;;
	esac
done
exec "${ZIG_BIN}" cc -target aarch64-linux-musl "\${args[@]}"
EOF
cat > "${WORK_DIR}/wrappers/cxx-aarch64" <<EOF
#!/usr/bin/env bash
args=()
skip=0
for a in "\$@"; do
	if [ "\$skip" = "1" ]; then skip=0; continue; fi
	case "\$a" in
		--target=*) continue ;;
		-target|--target) skip=1; continue ;;
		-Wl,--fix-cortex-a53-843419) continue ;;
		*) args+=("\$a") ;;
	esac
done
exec "${ZIG_BIN}" c++ -target aarch64-linux-musl "\${args[@]}"
EOF
cat > "${WORK_DIR}/wrappers/cc-armv7" <<EOF
#!/usr/bin/env bash
args=()
skip=0
for a in "\$@"; do
	if [ "\$skip" = "1" ]; then skip=0; continue; fi
	case "\$a" in
		--target=*) continue ;;
		-target|--target) skip=1; continue ;;
		-Wl,--fix-cortex-a53-843419) continue ;;
		*) args+=("\$a") ;;
	esac
done
exec "${ZIG_BIN}" cc -target arm-linux-musleabi -mcpu=generic+v7a "\${args[@]}"
EOF
cat > "${WORK_DIR}/wrappers/cxx-armv7" <<EOF
#!/usr/bin/env bash
args=()
skip=0
for a in "\$@"; do
	if [ "\$skip" = "1" ]; then skip=0; continue; fi
	case "\$a" in
		--target=*) continue ;;
		-target|--target) skip=1; continue ;;
		-Wl,--fix-cortex-a53-843419) continue ;;
		*) args+=("\$a") ;;
	esac
done
exec "${ZIG_BIN}" c++ -target arm-linux-musleabi -mcpu=generic+v7a "\${args[@]}"
EOF
cat > "${WORK_DIR}/wrappers/ar-zig" <<EOF
#!/usr/bin/env bash
exec "${ZIG_BIN}" ar "\$@"
EOF
cat > "${WORK_DIR}/wrappers/ranlib-zig" <<EOF
#!/usr/bin/env bash
exec "${ZIG_BIN}" ranlib "\$@"
EOF
chmod +x "${WORK_DIR}/wrappers/"*

# Apply Option C (Minimal) patches
python3 - "${WORK_DIR}/src" <<'PY'
import pathlib, re, sys

root = pathlib.Path(sys.argv[1])

# 1. Root Cargo.toml: panic = "abort", debug = 0
root_toml = root / "Cargo.toml"
text = root_toml.read_text(encoding="utf-8")
text = re.sub(r'(?m)^debug\s*=\s*.*$', 'debug = 0', text)
if 'panic = "abort"' not in text:
    text = text.replace('[profile.release]\n', '[profile.release]\npanic = "abort"\n', 1)
root_toml.write_text(text, encoding="utf-8")

# 2. crates/tuic-client/Cargo.toml: strip quiche, wind-base, clap, figment/toml/yaml/json5, chrono/time, unused deps
client_toml = root / "crates/tuic-client/Cargo.toml"
ct = client_toml.read_text(encoding="utf-8")
ct = ct.replace(
    'jemallocator = ["tikv-jemallocator"]',
    'jemallocator = ["tikv-jemallocator"]\nquiche = ["wind-tuic/quiche"]',
)
# Drop heavy unused dependencies (keep async-trait proc-macro = 0 runtime bytes)
for pat in [
    r'(?m)^wind-base\s*=.*\n',
    r'(?m)^clap\s*=.*\n',
    r'(?m)^json5\s*=.*\n',
    r'(?m)^toml\s*=.*\n',
    r'(?m)^figment\s*=.*\n',
    r'(?m)^figment-json5\s*=.*\n',
    r'(?m)^quinn-congestions\s*=.*\n',
    r'(?m)^time\s*=.*\n',
    r'(?m)^chrono\s*=.*\n',
]:
    ct = re.sub(pat, '', ct)
ct = re.sub(
    r'(?m)^tracing-subscriber\s*=.*$',
    'tracing-subscriber = { version = "0.3", default-features = false, features = ["std", "fmt"] }',
    ct,
)
ct = ct.replace(
    'serde = { version = "1", default-features = false, features = ["derive", "std"] }',
    'serde = { version = "1", default-features = false, features = ["derive", "std"] }\nserde_json = { version = "1", default-features = false, features = ["std"] }',
)
ct = re.sub(
    r"(?ms)^# BoringSSL does not support LoongArch64\.\n\[target\.'cfg\(not\(target_arch = \"loongarch64\"\)\)'\.dependencies\]\nwind-tuic\s*=\s*\{[^\n]+\}\n?",
    "",
    ct,
)
client_toml.write_text(ct, encoding="utf-8")

# 3. crates/tuic-client/src/main.rs: lean main without clap / chrono / time
(root / "crates/tuic-client/src/main.rs").write_text('''use std::{process, str::FromStr};

#[cfg(feature = "jemallocator")]
use tikv_jemallocator::Jemalloc;
use tracing::level_filters::LevelFilter;
use tracing_subscriber::{layer::SubscriberExt, util::SubscriberInitExt};
use tuic_client::config::{Cli, Config, EnvState};

#[cfg(feature = "jemallocator")]
#[global_allocator]
static GLOBAL: Jemalloc = Jemalloc;

const LOG_TARGETS: [&str; 6] = ["tuic_client", "wind_tuic", "tuic_out", "udp", "wind_core", "wind_quic"];

#[tokio::main]
async fn main() -> eyre::Result<()> {
	#[cfg(feature = "aws-lc-rs")]
	{
		_ = rustls::crypto::aws_lc_rs::default_provider().install_default();
	}

	let cli = Cli::parse_args();
	let env_state = EnvState::from_system();

	let cfg = match Config::parse(cli, env_state) {
		Ok(cfg) => cfg,
		Err(err) => {
			eprintln!("Error: {err}");
			process::exit(1);
		}
	};
	let level = tracing::Level::from_str(&cfg.log_level)?;
	let filter = tracing_subscriber::filter::Targets::new()
		.with_targets(LOG_TARGETS.map(|target| (target, level)))
		.with_default(LevelFilter::INFO);
	tracing_subscriber::registry()
		.with(filter)
		.with(
			tracing_subscriber::fmt::layer()
				.with_target(true)
				.without_time()
				.with_ansi(false),
		)
		.try_init()?;
	let guard = tuic_client::run(cfg).await?;
	tracing::info!("TUIC client SOCKS5 server listening on {}", guard.socks5_addr);
	wind_core::shutdown_signal().await;
	tracing::info!("Received shutdown signal, shutting down.");
	guard.shutdown().await;
	Ok(())
}
''', encoding="utf-8")

# 4. crates/tuic-client/src/lib.rs: drop tunnel & upstream_proxy modules
lib_rs = root / "crates/tuic-client/src/lib.rs"
lr = lib_rs.read_text(encoding="utf-8")
lr = lr.replace("pub mod tunnel;\n", "")
lr = lr.replace("mod upstream_proxy;\n", "")
lib_rs.write_text(lr, encoding="utf-8")

# 5. crates/tuic-client/src/plugin.rs: disable quiche, upstream_proxy, and tcp/udp forwarders
plugin_rs = root / "crates/tuic-client/src/plugin.rs"
pr = plugin_rs.read_text(encoding="utf-8")
pr = pr.replace('cfg(not(target_arch = "loongarch64"))', 'cfg(feature = "quiche")')
pr = pr.replace('cfg(target_arch = "loongarch64")', 'cfg(not(feature = "quiche"))')
pr = pr.replace(
    "use wind_base::{LazyOutbound, tunnel::TunnelTcpInbound};",
    '''struct LazyOutbound {
	cell: tokio::sync::OnceCell<Arc<dyn Outbound>>,
	init: tokio::sync::Mutex<Option<std::pin::Pin<Box<dyn std::future::Future<Output = eyre::Result<Arc<dyn Outbound>>> + Send>>>>,
}

impl LazyOutbound {
	fn new(fut: std::pin::Pin<Box<dyn std::future::Future<Output = eyre::Result<Arc<dyn Outbound>>> + Send>>) -> Self {
		Self {
			cell: tokio::sync::OnceCell::new(),
			init: tokio::sync::Mutex::new(Some(fut)),
		}
	}
	async fn get(&self) -> eyre::Result<&Arc<dyn Outbound>> {
		self.cell
			.get_or_try_init(|| async {
				let fut = self.init.lock().await.take().ok_or_else(|| eyre::eyre!("lazy outbound already consumed"))?;
				fut.await
			})
			.await
	}
}

#[async_trait::async_trait]
impl Outbound for LazyOutbound {
	async fn handle_tcp(
		&self,
		ctx: wind_core::FlowContext,
		stream: Box<dyn wind_core::tcp::AbstractTcpStream + 'static>,
	) -> eyre::Result<()> {
		self.get().await?.handle_tcp(ctx, stream).await
	}
	async fn handle_udp(
		&self,
		ctx: wind_core::FlowContext,
		stream: wind_core::udp::UdpStream,
	) -> eyre::Result<()> {
		self.get().await?.handle_udp(ctx, stream).await
	}
}''',
)
pr = pr.replace(
    "\tconfig::{BackendMode, Relay, TcpForward, UdpForward},\n\ttls::{TlsConfigError, build_client_config},\n\ttunnel::TunnelUdpInbound,\n\tupstream_proxy::ProxyChain,",
    "\tconfig::{BackendMode, Relay, TcpForward, UdpForward},\n\ttls::{TlsConfigError, build_client_config},",
)
# Replace RelayPath with Direct-only implementation
relay_path_re = re.compile(r'/// A prepared route owns the resources needed throughout the handshake\.\nenum RelayPath \{.*?\n\}\n\nimpl RelayPath \{.*?\n\}\n', re.S)
new_relay_path = '''/// A prepared route owns the resources needed throughout the handshake.
enum RelayPath {
	Direct { ctx: Arc<AppContext>, peer: SocketAddr },
}

impl RelayPath {
	async fn prepare(ctx: Arc<AppContext>, relay: &Relay) -> eyre::Result<Self> {
		if relay.proxy.is_some() {
			eyre::bail!("upstream proxy is disabled in minimal build");
		}
		Ok(Self::Direct {
			ctx,
			peer: resolve_peer(relay).await?,
		})
	}

	fn peer(&self) -> SocketAddr {
		match self {
			Self::Direct { peer, .. } => *peer,
		}
	}

	async fn connect<F: Future<Output = eyre::Result<ConnectedRelay>>>(
		self,
		_timeout: Duration,
		dial: impl FnOnce(Arc<AppContext>, Option<UdpSocketFactory>) -> F,
	) -> eyre::Result<Arc<dyn Outbound>> {
		let connected = match &self {
			Self::Direct { ctx, .. } => dial(ctx.clone(), None).await?,
		};
		connected.start_poll().await
	}
}
'''
pr, n1 = relay_path_re.subn(new_relay_path, pr, count=1)
assert n1 == 1, "failed to patch RelayPath in plugin.rs"

# Replace BoundForwarders with minimal stub
fwd_re = re.compile(r'/// Holds every forwarding socket across relay setup\..*?struct BoundForwarders \{.*?\n\}\n\nimpl BoundForwarders \{.*?\n\}\n', re.S)
new_fwd = '''struct BoundForwarders;

impl BoundForwarders {
	fn bind(tcp: Vec<TcpForward>, udp: Vec<UdpForward>, _ctx: &AppContext) -> eyre::Result<Self> {
		if !tcp.is_empty() || !udp.is_empty() {
			eyre::bail!("tcp_forward / udp_forward is disabled in minimal build");
		}
		Ok(Self)
	}

	fn register(self, app: App<ClientRouter>) -> App<ClientRouter> {
		app
	}
}
'''
pr, n2 = fwd_re.subn(new_fwd, pr, count=1)
assert n2 == 1, "failed to patch BoundForwarders in plugin.rs"
plugin_rs.write_text(pr, encoding="utf-8")

# 6. crates/tuic-client/src/config.rs: replace clap + figment/toml/yaml/json5 with minimal CLI + serde_json
cfg_rs = root / "crates/tuic-client/src/config.rs"
cr = cfg_rs.read_text(encoding="utf-8")

# Strip unit tests section (which depends on toml)
test_idx = cr.find("\n#[cfg(test)]\nmod tests")
if test_idx != -1:
    cr = cr[:test_idx] + "\n"

cr = cr.replace("use clap::Parser;\n", "")
cr = re.sub(
    r'use figment::\{\n\tFigment,\n\tproviders::\{Format, Serialized, Toml, Yaml\},\n\};\nuse figment_json5::Json5;\n',
    'use serde_json::{Map as JsonMap, Value as JsonValue};\n',
    cr,
)

cli_re = re.compile(r'/// Command-line arguments for tuic-client\.\n#\[derive\(Parser, Debug\)\].*?pub struct Cli \{.*?\n\}\n', re.S)
new_cli = '''/// Command-line arguments for tuic-client.
#[derive(Debug, Default)]
pub struct Cli {
	pub config: Option<PathBuf>,
}

impl Cli {
	pub fn parse_args() -> Self {
		let mut args = std::env::args().skip(1);
		let mut config = None;
		while let Some(arg) = args.next() {
			match arg.as_str() {
				"-c" | "--config" => {
					let Some(p) = args.next() else {
						eprintln!("Error: missing path after {arg}");
						std::process::exit(2);
					};
					config = Some(PathBuf::from(p));
				}
				"-V" | "-v" | "--version" => {
					println!("tuic-client {}", env!("CARGO_PKG_VERSION"));
					std::process::exit(0);
				}
				"-h" | "--help" => {
					println!("tuic-client {} (fancyss minimal)\\nUsage: tuic-client -c <config.json>", env!("CARGO_PKG_VERSION"));
					std::process::exit(0);
				}
				other if other.starts_with("--config=") => {
					config = Some(PathBuf::from(&other["--config=".len()..]));
				}
				other => {
					eprintln!("Error: unknown argument: {other}");
					std::process::exit(2);
				}
			}
		}
		Self { config }
	}
}
'''
cr, n3 = cli_re.subn(new_cli, cr, count=1)
assert n3 == 1, "failed to patch Cli in config.rs"

deser_re = re.compile(r"impl<'de> Deserialize<'de> for Config \{.*?\n\}\n", re.S)
new_deser = '''impl<'de> Deserialize<'de> for Config {
	fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
		let mut values = JsonMap::<String, JsonValue>::deserialize(deserializer)?;
		migrate_relay(&mut values).map_err(D::Error::custom)?;
		let config = serde_json::from_value::<ConfigFile>(JsonValue::Object(values))
			.map(Config::from)
			.map_err(D::Error::custom)?;
		config.validate().map_err(D::Error::custom)?;
		Ok(config)
	}
}
'''
cr, n4 = deser_re.subn(new_deser, cr, count=1)
assert n4 == 1, "failed to patch Deserialize for Config"

parse_re = re.compile(r'\tpub fn parse\(cli: Cli, env_state: EnvState\) -> eyre::Result<Self> \{.*?\n\t\}\n\}\n\n#\[derive\(Debug, Clone, Copy, PartialEq\)\]\nenum ConfigFormat \{.*?\n\}\n', re.S)
new_parse = '''\tpub fn parse(cli: Cli, _env_state: EnvState) -> eyre::Result<Self> {
		let path = cli.config.ok_or(ConfigError::NoConfig)?;
		if !path.exists() {
			bail!(ConfigError::ConfigNotFound(path));
		}
		let content = std::fs::read_to_string(&path).map_err(ConfigError::Io)?;
		let config: Config = serde_json::from_str(&content).map_err(ConfigError::Json)?;
		Ok(config)
	}
}
'''
cr, n5 = parse_re.subn(new_parse, cr, count=1)
assert n5 == 1, "failed to patch Config::parse"

migrate_re = re.compile(r'fn migrate_relay\(values: &mut figment::value::Dict\) -> eyre::Result<\(\)> \{.*?\n\}\n', re.S)
new_migrate = '''fn migrate_relay(values: &mut JsonMap<String, JsonValue>) -> eyre::Result<()> {
	let Some(legacy) = values.remove("relay") else {
		return Ok(());
	};
	let JsonValue::Object(legacy) = legacy else {
		bail!("relay must be a table");
	};
	let _: Relay = serde_json::from_value(JsonValue::Object(legacy.clone()))?;
	let selected_mode: Option<String> = values
		.get("backend")
		.and_then(JsonValue::as_object)
		.and_then(|backend| backend.get("mode"))
		.and_then(JsonValue::as_str)
		.map(str::to_owned);
	let quiche_selected = selected_mode.as_deref() == Some("quiche");
	for (key, value) in legacy {
		let to_quiche = quiche_selected && matches!(key.as_str(), "congestion_control" | "send_window" | "receive_window");
		let path: &[&str] = if to_quiche {
			if key == "congestion_control" {
				&["backend", "quiche", "congestion_control"]
			} else {
				&["backend", "quiche"]
			}
		} else {
			match key.as_str() {
				"prefer-post-quantum" | "prefer_post_quantum" => &["tls"],
				"certificates" | "alpn" | "disable_sni" | "sni" | "disable_native_certs" | "skip_cert_verify" => &["tls"],
				"congestion_control" => &["backend", "quinn", "congestion_control"],
				"send_window" | "receive_window" | "initial_mtu" | "min_mtu" | "gso" | "pmtu" => &["backend", "quinn"],
				_ => &[],
			}
		};
		let mut target = &mut *values;
		for section in path {
			let entry = target
				.entry((*section).to_owned())
				.or_insert_with(|| JsonValue::Object(JsonMap::new()));
			let JsonValue::Object(dict) = entry else {
				bail!("{section} must be a table");
			};
			target = dict;
		}
		if matches!(key.as_str(), "prefer-post-quantum" | "prefer_post_quantum")
			&& (target.contains_key("prefer-post-quantum") || target.contains_key("prefer_post_quantum"))
		{
			continue;
		}
		let key = if key == "congestion_control" {
			"controller".to_owned()
		} else {
			key
		};
		match target.entry(key) {
			serde_json::map::Entry::Vacant(entry) => {
				entry.insert(value);
			}
			serde_json::map::Entry::Occupied(mut entry) => {
				if let (JsonValue::Object(modern), JsonValue::Object(legacy)) = (entry.get_mut(), value) {
					for (k, v) in legacy {
						modern.entry(k).or_insert(v);
					}
				}
			}
		}
	}
	Ok(())
}
'''
cr, n6 = migrate_re.subn(new_migrate, cr, count=1)
assert n6 == 1, "failed to patch migrate_relay"

cr = cr.replace(
    'Figment(#[from] figment::Error),',
    'Json(#[from] serde_json::Error),',
)
cfg_rs.write_text(cr, encoding="utf-8")
print("Applied Option C (Minimal) patches successfully.")
PY

build_target() {
	local rust_target="$1"
	local env_target="$2"
	local cc_wrap="$3"
	local cxx_wrap="$4"
	local out_name="$5"
	local upx_bin="$6"

	echo "=== Building ${rust_target} (${out_name}) ==="
	(
		cd "${WORK_DIR}/src"
		export "CC_${env_target}=${cc_wrap}"
		export "CXX_${env_target}=${cxx_wrap}"
		export "AR_${env_target}=${WORK_DIR}/wrappers/ar-zig"
		export "RANLIB_${env_target}=${WORK_DIR}/wrappers/ranlib-zig"
		export "CARGO_TARGET_${env_target^^}_LINKER=${cc_wrap}"
		export RUSTFLAGS="-C target-feature=+crt-static -C link-self-contained=no -C force-unwind-tables=no -C link-arg=-s"
		cargo build --release --package tuic-client --bin tuic-client --target "${rust_target}" --features aws-lc-rs
	)

	local raw_bin="${WORK_DIR}/src/target/${rust_target}/release/tuic-client"
	local raw_sz upx_sz
	raw_sz="$(stat -c %s "${raw_bin}")"
	mkdir -p "${OUT_DIR}"
	cp -f "${raw_bin}" "${OUT_DIR}/${out_name}"
	chmod +x "${OUT_DIR}/${out_name}"
	echo "packing ${out_name} with ${upx_bin} (raw: ${raw_sz} bytes) ..."
	"${upx_bin}" --lzma --ultra-brute "${OUT_DIR}/${out_name}"
	upx_sz="$(stat -c %s "${OUT_DIR}/${out_name}")"
	printf 'RESULT %s raw=%s upx=%s\n' "${out_name}" "${raw_sz}" "${upx_sz}"
}

build_target \
	"aarch64-unknown-linux-musl" \
	"aarch64_unknown_linux_musl" \
	"${WORK_DIR}/wrappers/cc-aarch64" \
	"${WORK_DIR}/wrappers/cxx-aarch64" \
	"tuic-client_arm64" \
	"${UPX5}"

build_target \
	"armv7-unknown-linux-musleabi" \
	"armv7_unknown_linux_musleabi" \
	"${WORK_DIR}/wrappers/cc-armv7" \
	"${WORK_DIR}/wrappers/cxx-armv7" \
	"tuic-client_armv7" \
	"${UPX4}"

(
	cd "${OUT_DIR}"
	md5sum tuic-client_arm64 tuic-client_armv7 > md5sum.txt
	cat md5sum.txt
)

if [ "${APPLY_LATEST}" = "1" ]; then
	printf '%s' "${OUT_DIR}" > latest.txt
	echo "Updated latest.txt -> ${OUT_DIR}"
fi

if [ "${KEEP_WORK}" != "1" ]; then
	rm -rf "${WORK_DIR}"
fi

echo "Done! Artifacts in ${SCRIPT_DIR}/${OUT_DIR}"
