#!/usr/bin/env bash
set -euo pipefail

repo=$(cd "$(dirname "$0")/../.." && pwd)
source <(sed -n '/^get_model(){/,/^}/p' "$repo/fancyss/install.sh")
nvram() {
    case "$1:$2" in
        get:odmpid) printf '%s\n' "$odm" ;;
        get:productid) printf '%s\n' "$product" ;;
        *) return 1 ;;
    esac
}
check() {
    local odm=$1 product=$2
    get_model
    [[ "$MODEL" == "$3" ]]
}
for name in TUF_6500 TUF-BE6500 TUF_BE6500; do
    check "$name" OTHER TUF_6500
    check '' "$name" TUF_6500
done
check ZenWiFi_BD4 TUF-BE6500 ZenWiFi_BD4
check '' TUF-BE6500_PRO TUF-BE6500_PRO
