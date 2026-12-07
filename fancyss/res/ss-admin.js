// Read views use WS frames. Only the same-origin firmware API can approve a
// socket challenge. Never authorize an operation supplied by the peer.
function fssAdminSocket() {
	var wire = new WebSocket("ws://" + window.location.hostname + ":803/");
	var socket = {readyState: 0};
	var active = "", nonce = "", granted = false, timer = null, auth = null;
	var repeat = {"shunt":6000, "history-foreign":2000, "history-china":2000, "test-live":1000};
	function cancel() {
		clearTimeout(timer);
		if (auth) { var pending = auth; auth = null; pending.abort(); }
	}
	socket.close = function() { socket.readyState = 2; cancel(); wire.close(); };
	function failed() {
		if (socket.readyState >= 2) return;
		socket.close();
		if (socket.onerror) socket.onerror();
	}
	socket.send = function(view) {
		if (socket.readyState !== 1) throw new Error("WebSocket closed");
		clearTimeout(timer);
		if (active === view) return;
		if (active) throw new Error("WebSocket busy");
		active = view; nonce = ""; granted = false; wire.send(view);
	};
	wire.onopen = function(e) { socket.readyState = 1; if (socket.onopen) socket.onopen(e); };
	wire.onclose = function(e) { socket.readyState = 3; cancel(); if (socket.onclose) socket.onclose(e); };
	wire.onerror = failed;
	wire.onmessage = function(e) {
		if (socket.readyState !== 1 || !active) return;
		var message = String(e.data);
		if (!granted) {
			var m = /^FSS-AUTH ([0-9a-f]{32})$/.exec(message);
			if (!m || nonce) { failed(); return; }
			nonce = m[1];
			var id = 1 + Math.floor(Math.random() * 99999999);
			auth = $.ajax({type:"POST", contentType:"application/json", url:"/_api/", cache:false, dataType:"json", timeout:7000,
				data:JSON.stringify({id:id, method:"ss_admin.sh", params:[["grant",nonce].concat(active.split(" ")).join(",")], fields:{}})});
			auth.done(function(reply) {
				auth = null;
				if (socket.readyState !== 1) return;
				if (!reply || String(reply.result) !== String(id)) { fssAdminSessionHint(); failed(); return; }
				granted = true; wire.send("confirm " + nonce);
			}).fail(function() { auth = null; if (socket.readyState === 1) fssAdminSessionHint(); failed(); });
			return;
		}
		if (message === "FSS-END " + nonce) {
			var view = active;
			active = ""; nonce = ""; granted = false;
			var delay = repeat[view] || (view.indexOf("test-node ") === 0 ? 1000 : 0);
			if (delay) timer = setTimeout(function() {
				if (socket.readyState === 1) socket.send(view);
			}, delay);
		} else if (message === "FSS-DENIED") {
			failed();
		} else if (socket.onmessage) {
			socket.onmessage(e);
		}
	};
	return socket;
}

function fssAdminRequest(id, params, success, failure) {
	for (var i=0; i<params.length; i++) {
		if (typeof params[i] !== "string" || !/^[A-Za-z0-9._+/=-]+$/.test(params[i]) || /[\r\n]/.test(params[i])) { failure(); return; }
	}
	return $.ajax({type:"POST", contentType:"application/json", url:"/_api/", cache:false, dataType:"json",
		data:JSON.stringify({id:id, method:"ss_admin.sh", params:[params.join(",")], fields:{}}),
		success:function(reply) {
			if (!reply || reply.result == null || reply.result === "FSS_DENIED") { failure(); return; }
			success(reply);
		}, error:failure});
}

// Commit settings only after the action and its arguments have been checked.
// Small settings fit in one RPC. Large ones are staged in private tmpfs.
function fssAdminControl(id, operation, fields, success, onError) {
	function failed(reason) {
		var message = reason === "FSS_JQ_UNAVAILABLE" ? "缺少可运行的 jq，请在软件中心覆盖安装当前平台的 fancyss 后重试。" : "";
		if (typeof onError === "function" && onError(message) === true) return;
		if (typeof layer !== "undefined") layer.msg(message || "操作未确认，请检查管理会话、参数和任务状态。");
	}
	var payload;
	try {
		payload = fields && Object.keys(fields).length ? base64_encode_utf8(JSON.stringify(fields)) : "";
	} catch (e) { failed(); return; }
	function accepted(reply) {
		if (String(reply.result) === String(id) || reply.result === "busy") success(reply);
		else failed(reply.result);
	}
	if (!payload) return fssAdminRequest(id, ["run"].concat(operation), accepted, failed);
	var size = 512, count = Math.ceil(payload.length / size);
	if (count === 1) return fssAdminRequest(id, ["apply",payload].concat(operation), accepted, failed);
	return fssAdminRequest(100 + Math.floor(Math.random()*99999900), ["begin",String(count)].concat(operation), function(reply) {
		var token = String(reply.result), i = 0;
		if (!/^[a-f0-9]{32}$/.test(token)) { failed(); return; }
		function next() {
			if (i === count) {
				fssAdminRequest(id, ["commit",token].concat(operation), accepted, failed);
				return;
			}
			var partId = 1 + Math.floor(Math.random()*99999999);
			var part = payload.slice(i*size,(i+1)*size);
			fssAdminRequest(partId, ["part", token, String(i), part], function(r) {
				if (String(r.result) !== String(partId)) { failed(); return; }
				i++; next();
			}, failed);
		}
		next();
	}, failed);
}

function fssAdminRead(view, opts) {
	var id = 100 + Math.floor(Math.random()*99999900);
	return $.ajax({type:"POST",contentType:"application/json",url:"/_api/",cache:false,dataType:"json",timeout:opts.timeout,
		data:JSON.stringify({id:id,method:"ss_admin.sh",params:[["read"].concat(view.split(" ")).join(",")],fields:{}}),
		success:function(reply) {
			if (!reply || typeof reply.result !== "string" || reply.result.indexOf("FSS-DATA ") !== 0) {
				if (!opts.silentAuth) fssAdminSessionHint();
				if (opts.error) opts.error(null, "denied");
				return;
			}
			if (opts.success) opts.success(base64_decode_utf8(reply.result.slice(9)));
		}, error:opts.error, complete:opts.complete});
}
function fssAdminFile(opts) {
	var path = opts.url.split("?")[0];
	var views = {"/_temp/ss_log.txt":"log-plugin","/_temp/ss_subscribe_log.txt":"log-subscribe",
		"/_temp/ssf_status.txt":"history-foreign-file","/_temp/ssc_status.txt":"history-china-file",
		"/_temp/webtest.txt":"test-cache","/_temp/webtest_bakcup.txt":"test-backup",
		"/_temp/ss_status.txt":"status-cache"};
	var view = views[path], match = /^\/_temp\/ss_import_([a-f0-9]{32})\.log$/.exec(path);
	if (match) view = "log-import " + match[1];
	return view ? fssAdminRead(view, opts) : $.ajax(opts);
}

var fssAdminLastHint = 0;
function fssAdminSessionHint() {
	if (Date.now()-fssAdminLastHint < 10000) return;
	fssAdminLastHint = Date.now();
	if (typeof layer !== "undefined") layer.msg("管理请求未获授权，请确认已登录。");
}

// The initial RPC acknowledges admission. Only the matching worker can report completion.
var fssApplyPending = false;
function fssApplySettings(action, fields, requestedTarget) {
	if (fssApplyPending) return;
	fssApplyPending = true;
	submit_flag = "1";
	var id = 1 + Math.floor(Math.random() * 99999999), toast, previousText, fullLog = false;
	var hot = E("ss_basic_shunt_hot_reload");
	var logOnly = !hot || !hot.checked;
	var labels = {checking:"正在核对配置和运行状态", shunt:"正在热更新分流规则", acl:"正在更新访问控制防火墙", cron:"正在更新定时任务", "acl-cron":"正在更新访问控制和定时任务", full:"正在启动插件", stop:"正在停止插件"};
	function target(tag) {
		if (tag === "direct") return "DIRECT（直连）";
		var match = /^proxy([0-9]+)$/.exec(tag);
		return match ? htmlEscape(String((confs[match[1]] || {}).name || ("节点 " + match[1]))) : "";
	}
	function progress(text) {
		if (previousText === text) return;
		previousText = text;
		if (toast != null) layer.close(toast);
		toast = layer.msg(text, {icon:16, time:0, shade:0.12});
	}
	function finish() {
		fssApplyPending = false;
		submit_flag = "0";
		if (toast != null) layer.close(toast);
	}
	function showLog() {
		if (fullLog) return;
		fullLog = true;
		if (toast != null) { layer.close(toast); toast = null; }
		showSSLoadingBar();
		E("log_content3").value = "正在读取本次操作日志…";
		get_realtime_log();
	}
	function finishLog(note, unchanged) {
		finish();
		var area = E("log_content3");
		if (note) area.value += "\n" + note;
		area.scrollTop = area.scrollHeight;
		E("ss_apply_restart").style.display = unchanged ? "" : "none";
		E("ok_button1").value = unchanged ? "取消" : "关闭";
		E("ok_button").style.display = "";
	}
	function readLog(phase, scope) {
		fssAdminRead("log-plugin", {timeout:6000, silentAuth:true, success:function(text) {
			var area = E("log_content3");
			var ownLog = text.indexOf("【配置请求 #" + id + "】\n") === 0;
			if (ownLog) area.value = text.replace(/^XU6J03M6$/gm, "").trim();
			else if (phase !== "running") area.value = "本次请求的日志已由其他操作更新。";
			area.scrollTop = area.scrollHeight;
			if (phase === "running") { retry(); return; }
			if (phase === "error") { finishLog(ownLog ? "应用失败，请检查上方日志。" : "本次配置应用失败。"); return; }
			if (scope === "unchanged") {
				finishLog("没有检测到配置更改，已跳过插件重启。如需重新启动服务，请点击“重启插件”。", true);
			} else {
				finishLog();
				if (scope !== "off" && ownLog) count_down_close();
			}
		}, error:retry});
	}
	function unavailable() {
		if (logOnly) { finishLog("未能确认本次应用结果，请检查插件日志和管理会话。"); return; }
		finish();
		layer.msg("暂时无法确认应用结果，请查看插件日志。", {icon:0, time:5000});
	}
	function poll() {
		fssAdminRead("apply-result " + id, {timeout:6000, silentAuth:logOnly, success:function(raw) {
			var s = raw.trim().split(/\s+/), phase = s[0], scope = s[1];
			if (phase !== "running" && phase !== "ok" && phase !== "error") { retry(); return; }
			if (logOnly) { readLog(phase, scope); return; }
			var from = target(s[4] || ""), to = target(s[5] || "");
			var switching = scope === "shunt" && from && requestedTarget && from !== requestedTarget;
			if (scope === "full" || scope === "stop") showLog();
			if (phase === "running") {
				if (!fullLog) progress(switching ? "正在切换兜底出站：" + from + " → " + requestedTarget : (labels[scope] || labels.checking));
				retry(); return;
			}
			finish();
			if (phase === "error") {
				var failure = scope === "restored" ? "应用失败，已保留原运行配置。" : scope === "restore-failed" ? "回滚未完成，请检查插件日志和运行状态。" : "应用失败，请查看插件日志确认运行状态。";
				layer.confirm(failure, {btn:["查看日志","关闭"]}, function(i){ layer.close(i); showLog(); });
				if (!fullLog) get_dbus_data();
				return;
			}
			if (fullLog) {
				if (scope === "full" && /^[1-9][0-9]*$/.test(s[2]) && /^[1-9][0-9]*$/.test(s[3])) {
					layer.msg(s[2] === s[3] ? "配置已应用，Xray PID " + s[3] + " 保持不变" : "插件已重启，Xray PID " + s[2] + " → " + s[3], {icon:1, time:3500});
				}
				return;
			}
			if (scope === "off") {
				layer.msg("配置未更改，插件已停用。", {icon:1});
				return;
			}
			if (scope === "unchanged") {
				layer.confirm("没有检测到配置更改，已跳过插件重启。<br>如需重新启动服务，请点击“重启插件”。", {title:"配置未更改", btn:["重启插件","取消"]}, function(i){
					layer.close(i); fssApplySettings("restart", {});
				});
				return;
			}
			var msg = scope === "shunt" ? (from && to && from !== to ? "兜底出站已切换：" + from + " → " + to : "分流规则已热更新") :
				({cron:"定时任务已更新", acl:"访问控制防火墙已更新", "acl-cron":"访问控制和定时任务已更新"}[scope] || "配置已应用");
			if (/^[1-9][0-9]*$/.test(s[2]) && s[2] === s[3]) msg += "<br>Xray PID " + s[3] + " 保持不变";
			layer.msg(msg, {icon:1, time:4200});
			get_dbus_data();
		}, error:retry});
	}
	var deadline = Date.now() + 240000;
	function retry() {
		if (Date.now() >= deadline) unavailable();
		else setTimeout(poll, fullLog || logOnly ? 1000 : 500);
	}
	if (logOnly) {
		showSSLoadingBar();
		E("loading_block3").textContent = "配置应用日志";
		E("loading_block2").textContent = "";
		E("ok_button").style.display = "none";
		E("ss_apply_restart").style.display = "none";
		E("log_content3").value = "正在提交配置，等待本次操作日志…";
	} else {
		progress(action === "start_shunt_hot" && requestedTarget ? "正在应用兜底出站：" + requestedTarget : labels.checking);
	}
	fssAdminControl(id, [action], fields, poll, function(message) {
		if (logOnly) { finishLog(message || "提交未获确认，请检查管理会话及插件状态。"); return true; }
		finish();
	});
}
