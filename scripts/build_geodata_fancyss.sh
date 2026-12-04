#!/bin/sh
set -eu

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname "$0")" && pwd)"
REPO_ROOT="$(dirname "${SCRIPT_DIR}")"
RULES_ROOT="${FSS_GEODATA_ROOT:-${REPO_ROOT}/rules_ng2}"
PKG_DIR="${REPO_ROOT}/fancyss/ss/rules_ng2/dat"
GO_BIN="$("${SCRIPT_DIR}/ensure_local_go.sh")"
case "${1:-all}" in
all) families="site ip" ;;
site|ip) families="$1" ;;
*) echo "usage: $0 [site|ip]" >&2; exit 1 ;;
esac

mkdir -p "${RULES_ROOT}/dat"
work="$(mktemp -d "${RULES_ROOT}/dat/.build.XXXXXX")"
trap 'rm -rf "${work}"' EXIT
cd "${SCRIPT_DIR}/geodata"
for family in ${families}; do
	"${GO_BIN}" run -mod=readonly . "${family}" "${RULES_ROOT}/${family}" "${work}/geo${family}.dat"
done
for family in ${families}; do
	file="geo${family}.dat"
	mv -f "${work}/${file}" "${RULES_ROOT}/dat/${file}"
	if [ -z "${FSS_GEODATA_ROOT:-}" ]; then
		mkdir -p "${PKG_DIR}"
		cp -f "${RULES_ROOT}/dat/${file}" "${PKG_DIR}/${file}"
	fi
done
