#!/bin/sh
# B24. The caller holds the form/runtime/hot locks, binds a private store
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
	txn_boundary "$1"
}

# Empty in production. The private regression harness instruments its own
# staged copy at exactly these durable boundaries.
txn_boundary() { :; }

txn_backup() {
	local result
	result=$(jq -ce --arg id "$txn_id" '{op:"begin",requestId:$id,confirmation,tier,steps,policy}' "$1" |
		txn_store) || return 1
	if ! printf '%s\n' "$result" | jq -e '.stage=="prepared"' >/dev/null; then
		printf '%s\n' "$result" >"$txn_work/result" || return 1
		return 2
	fi
	txn_boundary prepared
}

txn_verify() {
	local side="$1" mode="${2:-full}" generation_key
	# Never reuse a previous attempt's verification report.
	: >"$txn_work/proof" || return 1
	txn_action load "$side" >"$txn_work/expected" || return 1
	generation_key=$(txn_read state | jq -er --arg s "$side" 'if $s=="candidate" then .saved.key else .applied.key end') || return 1
	txn_host_verify "$txn_work/expected" "$mode" || return 1
	jq -cn --arg key "$generation_key" '{key:$key,pid:true,listeners:true,rules:true,sets:true,dns:true,exit:true,slots:true,files:true}' >"$txn_work/proof"
}

txn_finish() {
	if [ -n "${bridge_reply:-}" ] && [ -s "$tier_work/timing" ]; then
		cp "$tier_work/timing" "$txn_work/bridge.timing" || :
	fi
	# Never discard the old service material before the terminal receipt.
	txn_host_finish && txn_boundary cleanup && txn_action clear >"$txn_work/result"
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

txn_execute() {
	local plan="$1" rc=0
	hot_backup --v2 "$plan" || rc=$?
	case "$rc" in
	2) return 0 ;; # existing receipt, noop or stale request
	0) ;;
	*) return 1 ;;
	esac
	if ! tier_run "$plan" || ! txn_host_publish || ! txn_mark published || ! txn_verify candidate ||
		! jq -c --arg id "$txn_id" '{op:"mark",phase:"verified",requestId:$id,verified:.}' "$txn_work/proof" |
			txn_store | jq -e '.ok and .stage=="verified"' >/dev/null; then
		hot_rollback --v2
		return $?
	fi
	txn_boundary verified || return 3
	# Once commit starts, an I/O failure may mean the reply alone was
	# lost. Re-enter recovery and decide by the re-read head in that case.
	txn_proven commit >/dev/null || { txn_recover; return $?; }
	txn_boundary committed || return 3
	txn_proven ack >/dev/null || return 3
	txn_boundary receipt || return 3
	txn_finish || return 3
}
