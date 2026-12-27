#!/bin/sh
# BusyBox ash expands aliases when reading function definitions. Remove the
# software center's echo_date alias before reading any fancyss log callers.
unalias echo_date 2>/dev/null || :
if [ -n "${FSS_LOG_BIN:-}" ] && [ -x "${FSS_LOG_BIN}" ]; then
	echo_date() {
		if [ -x "${FSS_LOG_BIN}" ]; then
			"${FSS_LOG_BIN}" log "$@"
		elif [ -x /koolshare/bin/proc-tool ]; then
			/koolshare/bin/proc-tool log "$@"
		else
			printf '【%s】: %s\n' "$(TZ=UTC-8 date '+%Y%m%d %H:%M:%S')" "$*"
		fi
	}
elif [ -x /koolshare/bin/proc-tool ]; then
	echo_date() {
		if [ -x /koolshare/bin/proc-tool ]; then
			/koolshare/bin/proc-tool log "$@"
		else
			printf '【%s】: %s\n' "$(TZ=UTC-8 date '+%Y%m%d %H:%M:%S')" "$*"
		fi
	}
else
	echo_date() {
		printf '【%s】: %s\n' "$(TZ=UTC-8 date '+%Y%m%d %H:%M:%S')" "$*"
	}
fi
