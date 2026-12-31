#!/bin/sh
# Shared xtables listing & atomic table management helpers for ss_shunt_engine.sh.
# Old xtables has no bounded -w. Retry only listing operations and only
# when another reader/writer holds its lock. Never replay a restore.
dual_list() {
	local result rc n=0
	while :; do
		if result=$("$1" -t "$2" -nL ${3:+"$3"} 2>&1); then
			printf '%s\n' "$result"
			return 0
		else
			rc=$?
		fi
		case "$result" in
			*"xtables lock"*) [ "$n" -lt 5 ] || return "$rc" ;;
			*) return "$rc" ;;
		esac
		n=$((n+1))
		if command -v usleep >/dev/null 2>&1; then usleep 100000; else sleep 0.1 2>/dev/null || sleep 1; fi
	done
}

dual_table() {
	local file="./dual/v$family.$1" marker="./v$family.$1.intent" table="$1" prev_del="${3:-}" root="" chains_re=""
	case "$1" in guard) table=filter ;; nat|mangle|filter) ;; *) return 1 ;; esac
	case "$2" in
	check)
		if [ -n "$prev_del" ] && [ -f "$prev_del" ]; then
			if ! { sed '/^COMMIT$/d' "$prev_del" && sed '1d' "$file.add"; } | "$xt-restore" -n -t 2>/dev/null; then
				local prev_add="${prev_del%.del}.add"
				chains_re=$(awk '$1=="-N" && $2!="" {printf "%s%s", (n++?"|":""), $2}' "$prev_add" 2>/dev/null)
				[ -n "$chains_re" ] || return 1
				{
					"$xt" -t "$table" -S 2>/dev/null | awk -v tbl="$table" -v re="^-(A|N) (${chains_re})( |$)" -v jre=" -[jg] (${chains_re})( |$)" '
						$1=="-A" && ($0 ~ re || $0 ~ jre) { sub(/^-A /,"-D "); d[++nd]=$0; next }
						$1=="-N" && $0 ~ re { c[++nc]=$2 }
						END {
							print "*" tbl
							for (i=1; i<=nd; i++) print d[i]
							for (i=1; i<=nc; i++) print "-X " c[i]
						}
					'
					sed '1d' "$file.add"
				} | "$xt-restore" -n -t
			fi
		else
			"$xt-restore" -n -t <"$file.add"
		fi ;;
	add)
		[ ! -e "$marker" ] && : >"$marker" && "$xt-restore" -n <"$file.add" ;;
	del)
		[ -f "$marker" ] || return 0
		case "$1" in
		guard)
			root=$(awk '$1=="-N" && $2!="" {print $2; exit}' "$file.add" 2>/dev/null)
			[ -n "$root" ] || root="${prefix}_IN" ;;
		*) root="$prefix" ;;
		esac
		chains_re=$(awk '$1=="-N" && $2!="" {printf "%s%s", (n++?"|":""), $2}' "$file.add" 2>/dev/null)
		[ -n "$chains_re" ] || chains_re="$root"
		if dual_list "$xt" "$table" "$root" >/dev/null; then
			if ! "$xt-restore" -n <"$file.del" 2>/dev/null; then
				# Third-party plugins (e.g. Tailscale) may add FORWARD jumps to SHADOWSOCKS(6).
				"$xt" -t "$table" -S 2>/dev/null | awk -v tbl="$table" -v re="^-(A|N) (${chains_re})( |$)" -v jre=" -[jg] (${chains_re})( |$)" '
					$1=="-A" && ($0 ~ re || $0 ~ jre) { sub(/^-A /,"-D "); d[++nd]=$0; next }
					$1=="-N" && $0 ~ re { c[++nc]=$2 }
					END {
						if (nd || nc) {
							print "*" tbl
							for (i=1; i<=nd; i++) print d[i]
							for (i=1; i<=nc; i++) print "-X " c[i]
							print "COMMIT"
						}
					}
				' | "$xt-restore" -n || return 1
			fi
		fi
		# A failed dump must not be mistaken for a successful removal.
		local dump
		dump=$(dual_list "$xt" "$table") || return 1
		printf '%s\n' "$dump" | grep -Eq "(^| )(${chains_re})( |$)" && return 1
		rm "$marker" ;;
	esac
}
