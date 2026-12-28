#!/bin/sh
# The caller holds the form/runtime/hot locks, binds a private store
# and supplies txn_host_{restore,verify,publish,finish}. No web path input.
txn_store() {
	"$txn_tool" shunt-journal --output-dir "$txn_dir" --stdin
}

txn_read() {
	jq -cn --arg op "$1" --arg side "${2:-}" --arg id "${txn_id:-}" \
		'{op:$op,requestId:$id,side:$side}' | txn_store
}

txn_action() {
	# Some firmware shells exec an external printf. Keep the generation on
	# stdin even when a single argument would exceed the kernel limit.
	# The final sentinel also preserves the producer's status without pipefail.
	{ txn_read "$1" "${2:-}" && printf '\ntrue\n'; } |
		jq -ces 'select(length==2 and .[1]==true and (.[0]|type=="object") and .[0].status!="conflict") | .[0]'
}

txn_proven() {
	local operation="$1" result
	result=$(jq -c --arg op "$operation" --arg id "$txn_id" \
		'{op:$op,requestId:$id,verified:.}' "$txn_work/proof" | txn_store) || return 1
	printf '%s\n' "$result" | jq -ce 'select(.status!="conflict")'
}

txn_mark() {
	jq -cn --arg id "$txn_id" --arg stage "$1" '{op:"mark",requestId:$id,phase:$stage}' |
		txn_store | jq -e --arg stage "$1" '.ok and .stage==$stage' >/dev/null || return 1
}

txn_backup() {
	local result
	result=$(jq -ce --arg id "$txn_id" '{op:"begin",requestId:$id,confirmation,tier,steps,policy}' "$1" |
		txn_store) || return 1
	if ! printf '%s\n' "$result" | jq -e '.stage=="prepared"' >/dev/null; then
		printf '%s\n' "$result" >"$txn_work/result" || return 1
		return 2
	fi
}

txn_verify() {
	local side="$1" mode="${2:-full}" generation_key="" active_slot="" FSS_VERIFY_KEY=""
	# Never reuse a previous attempt's verification report.
	: >"$txn_work/proof" || return 1
	generation_key=$(txn_read state | jq -er --arg s "$side" 'if $s=="candidate" then .saved.key else .applied.key end') || return 1
	if [ -s /tmp/fancyss-host/active ]; then
		read -r active_slot </tmp/fancyss-host/active 2>/dev/null || active_slot=""
	fi
	if [ -n "$active_slot" ] && [ -s "/tmp/fancyss-host/$active_slot/snapshot.key" ] &&
		[ "$(cat "/tmp/fancyss-host/$active_slot/snapshot.key" 2>/dev/null)" = "$generation_key" ] &&
		[ -f "$txn_dir/state.json" ]; then
		FSS_VERIFY_KEY="$generation_key" txn_host_verify "$txn_dir/state.json" "$mode" || return 1
	else
		txn_action load "$side" >"$txn_work/expected" || return 1
		FSS_VERIFY_KEY="$generation_key" txn_host_verify "$txn_work/expected" "$mode" || return 1
	fi
	jq -cn --arg key "$generation_key" '{key:$key,pid:true,listeners:true,rules:true,sets:true,dns:true,exit:true,slots:true,files:true}' >"$txn_work/proof"
}

txn_finish() {
	if [ -n "${bridge_reply:-}" ] && [ -s "$tier_work/timing" ]; then
		cp "$tier_work/timing" "$txn_work/bridge.timing" || :
	fi
	# Never discard the old service material before the terminal receipt.
	txn_host_finish && txn_action clear >"$txn_work/result"
}

txn_problem() {
	txn_action error >"$txn_work/result" || return 3
	return 3
}

txn_recover() {
	local pending committed answer
	pending=$(txn_read pending) || return 3
	txn_id=$(printf '%s\n' "$pending" | jq -er '.pending.request.requestId') || return 3
	committed=$(printf '%s\n' "$pending"|jq -r '.committed')
	answer=$(txn_read status) || return 3
	if printf '%s\n' "$answer"|jq -e '.done and .status!="failed_rollback_error"' >/dev/null; then
		# Only cleanup was interrupted. Do not apply the draft a second time.
		txn_verify applied || { txn_host_restore && txn_verify applied; } || return 3
		txn_finish || return 3
		return 0
	fi
	if [ "$committed" = true ]; then
		# A verified generation won the head rename. Complete it, never
		# report failure solely because the success acknowledgement was lost.
		txn_verify applied || { txn_host_restore && txn_verify applied; } || { txn_problem; return 3; }
		txn_proven ack >/dev/null || return 3
	else
		# The immutable applied generation is still authoritative. This
		# path never takes its inputs from the mutable candidate directory.
		txn_host_restore && txn_verify applied || { txn_problem; return 3; }
		txn_proven rollback >/dev/null || return 3
	fi
	txn_finish || return 3
}
