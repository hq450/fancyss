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
	function failed() {
		if (typeof onError === "function") onError();
		if (typeof layer !== "undefined") layer.msg("操作未确认，请检查管理会话、参数和任务状态。");
	}
	var payload;
	try {
		payload = fields && Object.keys(fields).length ? base64_encode_utf8(JSON.stringify(fields)) : "";
	} catch (e) { failed(); return; }
	function accepted(reply) {
		if (String(reply.result) === String(id) || reply.result === "busy") success(reply);
		else failed();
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
				fssAdminSessionHint();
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
