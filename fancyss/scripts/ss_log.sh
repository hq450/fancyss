#!/bin/sh
# BusyBox ash expands aliases when reading function definitions. Remove the
# software center's echo_date alias before reading any fancyss log callers.
unalias echo_date 2>/dev/null || :
echo_date() {
	printf '【%s】: %s\n' "$(TZ=UTC-8 date '+%Y%m%d %H:%M:%S')" "$*"
}
