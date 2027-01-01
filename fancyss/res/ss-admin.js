// ARM-only (legacy 386x/uClibc httpd) proxy request serializer.
// Unpatched ARM firmware proxy.c spawns detached threads calling thread-unsafe
// gethostbyname() and double-closing plain HTTP fds, crashing httpd on concurrent
// /_api/, /_temp/, /_root/, /_upload traffic. On non-ARM platforms (hnd, hnd_v8,
// qca, ipq32, ipq64, mtk), this guard is a complete no-op.
function fssIsArmHttpdGuardEnabled() {
	var arch = "";
	if (typeof window !== "undefined") {
		if (window.PKG_ARCH && window.PKG_ARCH !== "unknown") arch = window.PKG_ARCH;
		else if (window.FSS_ENV && window.FSS_ENV.pkgArch && window.FSS_ENV.pkgArch !== "unknown") arch = window.FSS_ENV.pkgArch;
		else if (window.db_ss && window.db_ss.ss_basic_pkg_arch) arch = window.db_ss.ss_basic_pkg_arch;
	}
	return String(arch).toLowerCase() === "arm";
}

function fssIsHttpdProxyUrl(rawUrl) {
	if (typeof rawUrl !== "string" || !rawUrl) return false;
	var path = rawUrl;
	if (/^https?:\/\//i.test(path)) {
		try {
			if (typeof window === "undefined" || !window.location) return false;
			var parsed = new URL(path, window.location.href);
			if (parsed.origin !== window.location.origin) return false;
			path = parsed.pathname;
		} catch (e) {
			return false;
		}
	} else if (path.indexOf("//") === 0) {
		return false;
	}
	path = path.split("?")[0].split("#")[0];
	return /^\/(?:_api\/|_temp\/|_cgi\/|_root\/|_resp\/|_result\/|_upload(?:$|\/))/.test(path);
}

var fssArmHttpdQueue = (function() {
	var highQueue = [];
	var lowQueue = [];
	var inFlight = false;
	var cooldownTimer = null;
	var lastFinishedAt = 0;
	var stats = { enqueued: 0, completed: 0, deduped: 0, aborted: 0, maxConcurrentObserved: 0, active: 0 };

	function getCooldownMs() {
		if (typeof window !== "undefined" && typeof window.__fssArmHttpdCooldownMs === "number" && window.__fssArmHttpdCooldownMs >= 0) {
			return window.__fssArmHttpdCooldownMs;
		}
		return 60;
	}

	function drain() {
		if (inFlight || cooldownTimer !== null) return;
		if (!highQueue.length && !lowQueue.length) return;
		var gap = getCooldownMs();
		if (gap > 0 && lastFinishedAt > 0) {
			var wait = gap - (Date.now() - lastFinishedAt);
			if (wait > 0) {
				cooldownTimer = setTimeout(function() {
					cooldownTimer = null;
					drain();
				}, wait);
				return;
			}
		}
		var entry = highQueue.length ? highQueue.shift() : lowQueue.shift();
		if (!entry) return;
		if (entry.cancelled) { drain(); return; }
		inFlight = true;
		entry.started = true;
		stats.active++;
		if (stats.active > stats.maxConcurrentObserved) stats.maxConcurrentObserved = stats.active;
		var finished = false;
		function done() {
			if (finished) return;
			finished = true;
			stats.active = Math.max(0, stats.active - 1);
			stats.completed++;
			lastFinishedAt = Date.now();
			inFlight = false;
			drain();
		}
		try {
			entry.run(done);
		} catch (err) {
			done();
		}
	}

	function removeEntry(list, entry) {
		var idx = list.indexOf(entry);
		if (idx !== -1) {
			list.splice(idx, 1);
			return true;
		}
		return false;
	}

	function enqueue(run, opts) {
		opts = opts || {};
		var isLow = opts.priority === "low";
		var dedupKey = isLow && opts.dedupKey ? String(opts.dedupKey) : "";
		var entry = {
			priority: isLow ? "low" : "high",
			dedupKey: dedupKey,
			started: false,
			cancelled: false,
			run: run,
			onCancel: typeof opts.onCancel === "function" ? opts.onCancel : null
		};
		if (dedupKey) {
			for (var i = lowQueue.length - 1; i >= 0; i--) {
				if (lowQueue[i].dedupKey === dedupKey) {
					var stale = lowQueue.splice(i, 1)[0];
					stale.cancelled = true;
					stats.deduped++;
					if (stale.onCancel) {
						try { stale.onCancel("dedup"); } catch (e) {}
					}
				}
			}
		}
		stats.enqueued++;
		(isLow ? lowQueue : highQueue).push(entry);
		drain();
		return {
			cancel: function(reason) {
				if (entry.started || entry.cancelled) return false;
				entry.cancelled = true;
				removeEntry(isLow ? lowQueue : highQueue, entry);
				stats.aborted++;
				if (entry.onCancel) {
					try { entry.onCancel(reason || "abort"); } catch (e) {}
				}
				return true;
			},
			isStarted: function() { return entry.started; }
		};
	}

	return {
		enqueue: enqueue,
		getStats: function() {
			return {
				enqueued: stats.enqueued,
				completed: stats.completed,
				deduped: stats.deduped,
				aborted: stats.aborted,
				maxConcurrentObserved: stats.maxConcurrentObserved,
				active: stats.active,
				queuedHigh: highQueue.length,
				queuedLow: lowQueue.length
			};
		}
	};
})();

function fssArmHttpdGate(fn, opts) {
	if (typeof fn !== "function") return null;
	if (!fssIsArmHttpdGuardEnabled()) {
		fn(function() {});
		return { cancel: function() { return false; }, isStarted: function() { return true; } };
	}
	return fssArmHttpdQueue.enqueue(fn, opts || { priority: "high" });
}

function fssInstallArmAjaxGuard(jqLib) {
	var jq = jqLib || (typeof window !== "undefined" ? (window.jQuery || window.$) : (typeof $ !== "undefined" ? $ : null));
	if (!jq || typeof jq.ajax !== "function" || jq.ajax.__fssArmGuarded) return false;
	var origAjax = jq.ajax;

	function callAjaxHook(hook, ctx, args) {
		if (!hook) return;
		if (typeof hook === "function") {
			try { hook.apply(ctx, args); } catch (e) {}
		} else if (Array.isArray(hook)) {
			for (var i = 0; i < hook.length; i++) {
				if (typeof hook[i] === "function") {
					try { hook[i].apply(ctx, args); } catch (e) {}
				}
			}
		}
	}

	function syncXhrProps(dst, src) {
		if (!dst || !src) return;
		try {
			if (src.readyState !== undefined) dst.readyState = src.readyState;
			if (src.status !== undefined) dst.status = src.status;
			if (src.statusText !== undefined) dst.statusText = src.statusText;
			if (src.responseText !== undefined) dst.responseText = src.responseText;
			if (src.responseJSON !== undefined) dst.responseJSON = src.responseJSON;
		} catch (e) {}
	}

	function classifyProxyTask(reqUrl, opts) {
		var priority = opts && opts._fssArmPriority === "low" ? "low" : "high";
		var dedupKey = opts && typeof opts._fssArmDedupKey === "string" ? opts._fssArmDedupKey : "";
		if (priority === "low" || dedupKey) return { priority: priority, dedupKey: dedupKey };
		var path = String(reqUrl || "").split("?")[0];
		if (path === "/_api/" && opts && typeof opts.data === "string" && opts.data.charAt(0) === "{") {
			try {
				var body = JSON.parse(opts.data);
				var p0 = body && body.method === "ss_admin.sh" && Array.isArray(body.params) ? String(body.params[0] || "") : "";
				if (p0 === "read,status" || p0 === "read,status-cache" || p0 === "read,shunt-monitor" ||
					p0 === "read,test-cache" || p0 === "read,test-backup" || p0 === "read,update-check" ||
					p0 === "run,test-warm" || p0 === "run,node-direct-refresh") {
					return { priority: "low", dedupKey: p0 };
				}
			} catch (e) {}
		}
		return { priority: "high", dedupKey: "" };
	}

	var guardedAjax = function(url, options) {
		if (!fssIsArmHttpdGuardEnabled()) {
			return origAjax.apply(this, arguments);
		}
		var reqOpts;
		if (typeof url === "object") {
			reqOpts = jq.extend({}, url);
		} else {
			reqOpts = jq.extend({}, options, { url: url });
		}
		if (reqOpts.async === false || !fssIsHttpdProxyUrl(reqOpts.url)) {
			return origAjax.apply(this, arguments);
		}
		var dfd = jq.Deferred();
		var realXhr = null;
		var ticket = null;
		var aborted = false;
		var ctx = reqOpts.context || reqOpts;
		var proxyXhr = dfd.promise({
			readyState: 0,
			status: 0,
			statusText: "",
			responseText: "",
			getResponseHeader: function(name) {
				return realXhr && typeof realXhr.getResponseHeader === "function" ? realXhr.getResponseHeader(name) : null;
			},
			getAllResponseHeaders: function() {
				return realXhr && typeof realXhr.getAllResponseHeaders === "function" ? realXhr.getAllResponseHeaders() : "";
			},
			abort: function(statusText) {
				if (aborted) return proxyXhr;
				aborted = true;
				if (realXhr && typeof realXhr.abort === "function") {
					realXhr.abort(statusText);
				} else if (ticket) {
					ticket.cancel(statusText || "abort");
				}
				return proxyXhr;
			}
		});

		var meta = classifyProxyTask(reqOpts.url, reqOpts);
		ticket = fssArmHttpdQueue.enqueue(function(done) {
			if (aborted) { done(); return; }
			var cleanOpts = jq.extend({}, reqOpts);
			delete cleanOpts._fssArmPriority;
			delete cleanOpts._fssArmDedupKey;
			try {
				realXhr = origAjax.call(jq, cleanOpts);
			} catch (err) {
				proxyXhr.readyState = 0;
				proxyXhr.status = 0;
				proxyXhr.statusText = "error";
				callAjaxHook(reqOpts.error, ctx, [proxyXhr, "error", err]);
				callAjaxHook(reqOpts.complete, ctx, [proxyXhr, "error"]);
				dfd.rejectWith(ctx, [proxyXhr, "error", err]);
				done();
				return;
			}
			realXhr.done(function() {
				syncXhrProps(proxyXhr, realXhr);
				dfd.resolveWith(this, arguments);
			}).fail(function() {
				syncXhrProps(proxyXhr, realXhr);
				dfd.rejectWith(this, arguments);
			}).always(function() {
				syncXhrProps(proxyXhr, realXhr);
				done();
			});
		}, {
			priority: meta.priority,
			dedupKey: meta.dedupKey,
			onCancel: function(reason) {
				aborted = true;
				proxyXhr.readyState = 0;
				proxyXhr.status = 0;
				proxyXhr.statusText = reason || "abort";
				callAjaxHook(reqOpts.error, ctx, [proxyXhr, "abort", reason || "abort"]);
				callAjaxHook(reqOpts.complete, ctx, [proxyXhr, "abort"]);
				dfd.rejectWith(ctx, [proxyXhr, "abort", reason || "abort"]);
			}
		});
		return proxyXhr;
	};
	guardedAjax.__fssArmGuarded = true;
	guardedAjax.__fssOrigAjax = origAjax;
	jq.ajax = guardedAjax;
	return true;
}

if (typeof window !== "undefined") {
	window.fssIsArmHttpdGuardEnabled = fssIsArmHttpdGuardEnabled;
	window.fssIsHttpdProxyUrl = fssIsHttpdProxyUrl;
	window.__fssArmHttpdQueue = fssArmHttpdQueue;
	window.fssArmHttpdGate = fssArmHttpdGate;
	window.fssInstallArmAjaxGuard = fssInstallArmAjaxGuard;
}
fssInstallArmAjaxGuard();

// Read views use WS frames. Only the same-origin firmware API can approve a
// socket challenge. Never authorize an operation supplied by the peer.
function fssAdminSocket() {
	var wire = new WebSocket("ws://" + window.location.hostname + ":803/");
	var socket = {readyState: 0};
	var active = "", nonce = "", granted = false, timer = null, auth = null, b64Chunks = null, b64GzChunks = null;
	var repeat = {"shunt":6000, "shunt-monitor":5000, "test-live":500};
	function cancel() {
		clearTimeout(timer);
		b64Chunks = null;
		b64GzChunks = null;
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
		active = view; nonce = ""; granted = false; b64Chunks = null; b64GzChunks = null; wire.send(view);
	};
	socket.sendRaw = function(msg) {
		if (socket.readyState !== 1 || !granted) throw new Error("WebSocket not ready");
		wire.send(msg);
	};
	function finishEnd(view) {
		if (socket.readyState !== 1) return;
		if (socket.onend) socket.onend(view);
		var delay = repeat[view] || (view.indexOf("test-node ") === 0 ? 400 : 0);
		if (delay) timer = setTimeout(function() {
			if (socket.readyState === 1) socket.send(view);
		}, delay);
	}
	wire.onopen = function(e) { socket.readyState = 1; if (socket.onopen) socket.onopen(e); };
	wire.onclose = function(e) { socket.readyState = 3; cancel(); if (socket.onclose) socket.onclose(e); };
	wire.onerror = failed;
	wire.onmessage = function(e) {
		if (socket.readyState !== 1 || !active) return;
		var message = String(e.data);
		if (!granted) {
			var okm = /^FSS-OK ([0-9a-f]{32})$/.exec(message);
			if (okm && !nonce) {
				nonce = okm[1];
				granted = true;
				return;
			}
			var m = /^FSS-AUTH ([0-9a-f]{32})$/.exec(message);
			if (!m || nonce) { failed(); return; }
			nonce = m[1];
			var id = 1 + Math.floor(Math.random() * 99999999);
			auth = $.ajax({type:"POST", contentType:"application/json", url:"/_api/", cache:false, dataType:"json", timeout:15000,
				data:JSON.stringify({id:id, method:"ss_admin.sh", params:[["grant",nonce].concat(active.split(" ")).join(",")], fields:{}})});
			auth.done(function(reply) {
				auth = null;
				if (socket.readyState !== 1) return;
				if (!reply || String(reply.result) !== String(id)) {
					if (!reply || reply.result === "FSS_DENIED") fssAdminSessionHint();
					failed();
					return;
				}
				granted = true; wire.send("confirm " + nonce);
			}).fail(function(xhr, textStatus) {
				auth = null;
				if (socket.readyState === 1 && textStatus !== "timeout" && textStatus !== "abort" && (!xhr || xhr.status !== 0)) {
					fssAdminSessionHint();
				}
				failed();
			});
			return;
		}
		if (message.indexOf("__FSS_B64__ ") === 0) {
			if (!b64Chunks) b64Chunks = [];
			b64Chunks.push(message.slice(12));
			return;
		}
		if (message.indexOf("__FSS_B64GZ__ ") === 0) {
			if (!b64GzChunks) b64GzChunks = [];
			b64GzChunks.push(message.slice(14));
			return;
		}
		if (message === "FSS-END " + nonce) {
			var view = active;
			var pendingB64 = b64Chunks;
			var pendingB64Gz = b64GzChunks;
			active = ""; nonce = ""; granted = false; b64Chunks = null; b64GzChunks = null;
			if (pendingB64Gz) {
				if (typeof DecompressionStream !== "function") { failed(); return; }
				try {
					var bin = atob(pendingB64Gz.join(""));
					var bytes = new Uint8Array(bin.length);
					for (var gi = 0; gi < bin.length; gi++) bytes[gi] = bin.charCodeAt(gi);
					var stream = new Blob([bytes]).stream().pipeThrough(new DecompressionStream("gzip"));
					new Response(stream).arrayBuffer().then(function(buf) {
						if (socket.readyState !== 1) return;
						try {
							var decoded = new TextDecoder("utf-8", { fatal: true }).decode(new Uint8Array(buf));
							if (socket.onmessage) socket.onmessage({ data: decoded });
							finishEnd(view);
						} catch (err) {
							failed();
						}
					}, failed);
				} catch (err) {
					failed();
				}
				return;
			}
			if (pendingB64 && socket.onmessage) {
				try {
					socket.onmessage({ data: base64_decode_utf8(pendingB64.join("")) });
				} catch (err) {
					failed();
					return;
				}
			}
			finishEnd(view);
		} else if (message === "FSS-DENIED") {
			failed();
		} else if (socket.onmessage) {
			socket.onmessage(e);
		}
	};
	return socket;
}

function fssAdminCanWs() {
	if (typeof is_ws_available === "function") return !!is_ws_available();
	return typeof ws_flag !== "undefined" && ws_flag == 1 && typeof WebSocket !== "undefined" &&
		typeof location !== "undefined" && location.protocol === "http:";
}

function fssAdminRequestHttp(id, params, success, failure, opts) {
	for (var i=0; i<params.length; i++) {
		if (typeof params[i] !== "string" || !/^[A-Za-z0-9._+/=-]+$/.test(params[i]) || /[\r\n]/.test(params[i])) { if (failure) failure(); return; }
	}
	var req = {type:"POST", contentType:"application/json", url:"/_api/", cache:false, dataType:"json",
		data:JSON.stringify({id:id, method:"ss_admin.sh", params:[params.join(",")], fields:{}}),
		success:function(reply) {
			if (!reply || reply.result == null || reply.result === "FSS_DENIED") { if (failure) failure(); return; }
			if (success) success(reply);
		}, error:function(xhr, textStatus) { if (failure) failure(xhr, textStatus); }};
	if (opts && typeof opts.timeout === "number" && opts.timeout > 0) req.timeout = opts.timeout;
	return $.ajax(req);
}

function fssAdminRpcWs(id, mode, wireOrOp, payloadB64, success, fallbackHttp, failure, timeoutMs) {
	var sock = null, done = false, opened = false, dispatched = false, readyNonce = "", replyText = "";
	var openTimer = null, execTimer = null;
	var handle = { abort: function() { finish("abort"); } };
	function cleanup() {
		if (openTimer != null) { clearTimeout(openTimer); openTimer = null; }
		if (execTimer != null) { clearTimeout(execTimer); execTimer = null; }
		if (sock) {
			var s = sock; sock = null;
			s.onopen = s.onmessage = s.onend = s.onerror = s.onclose = null;
			try { s.close(); } catch (e) {}
		}
	}
	function finish(kind, arg) {
		if (done) return;
		done = true;
		cleanup();
		if (kind === "ok") {
			if (success) success(arg);
		} else if (kind === "fallback") {
			if (typeof fallbackHttp === "function") fallbackHttp();
			else if (failure) failure();
		} else if (kind === "fail") {
			if (failure) failure(arg);
		}
	}
	try {
		sock = fssAdminSocket();
	} catch (e) {
		if (typeof window.__fssMarkWsUnavailable === "function") window.__fssMarkWsUnavailable();
		finish("fallback");
		return handle;
	}
	openTimer = setTimeout(function() {
		if (!opened && typeof window.__fssMarkWsUnavailable === "function") window.__fssMarkWsUnavailable();
		if (!dispatched) finish("fallback");
		else finish("fail");
	}, 2500);
	execTimer = setTimeout(function() {
		if (!dispatched) finish("fallback");
		else finish("fail", "timeout");
	}, timeoutMs || 65000);
	sock.onopen = function() {
		opened = true;
		if (openTimer != null) { clearTimeout(openTimer); openTimer = null; }
		try {
			sock.send("rpc");
		} catch (e) {
			finish("fallback");
		}
	};
	sock.onmessage = function(ev) {
		if (done) return;
		var msg = String(ev.data == null ? "" : ev.data);
		var rm = /^RPC-READY ([0-9a-f]{32})$/.exec(msg);
		if (rm && !readyNonce) {
			readyNonce = rm[1];
			try {
				if (mode === "run") {
					dispatched = true;
					sock.sendRaw("RUN " + id + " " + wireOrOp);
				} else {
					var partSize = 2048;
					var partCount = Math.ceil(payloadB64.length / partSize);
					sock.sendRaw("BEGIN " + id + " " + payloadB64.length + " " + partCount + " " + wireOrOp);
				}
			} catch (e) {
				if (!dispatched) finish("fallback");
				else finish("fail");
			}
			return;
		}
		if (mode === "begin" && /^RPC-UPLOAD [0-9a-f]{32}$/.test(msg)) {
			try {
				var pSize = 2048;
				var pCount = Math.ceil(payloadB64.length / pSize);
				for (var pi = 0; pi < pCount; pi++) {
					sock.sendRaw("PART " + pi + " " + payloadB64.slice(pi * pSize, (pi + 1) * pSize));
				}
				dispatched = true;
				sock.sendRaw("END " + readyNonce);
			} catch (e) {
				if (!dispatched) finish("fallback");
				else finish("fail");
			}
			return;
		}
		var trimmed = msg.trim();
		if (trimmed && trimmed.charAt(0) === "{") {
			replyText = trimmed;
		}
	};
	sock.onend = function() {
		if (done) return;
		if (!replyText) {
			if (!dispatched) finish("fallback");
			else finish("fail");
			return;
		}
		try {
			var reply = JSON.parse(replyText);
			if (!reply || reply.result == null || reply.result === "FSS_DENIED") {
				finish("fail");
				return;
			}
			finish("ok", reply);
		} catch (e) {
			finish("fail");
		}
	};
	sock.onerror = sock.onclose = function() {
		if (done) return;
		if (!opened && typeof window.__fssMarkWsUnavailable === "function") window.__fssMarkWsUnavailable();
		if (!dispatched) finish("fallback");
		else finish("fail");
	};
	return handle;
}

function fssAdminRequest(id, params, success, failure, opts) {
	for (var i=0; i<params.length; i++) {
		if (typeof params[i] !== "string" || !/^[A-Za-z0-9._+/=-]+$/.test(params[i]) || /[\r\n]/.test(params[i])) { if (failure) failure(); return; }
	}
	var wire = params.join(",");
	var canWsRpc = (!opts || !opts.forceHttp) && (params[0] === "run" || params[0] === "apply") && wire.length <= 1200 && fssAdminCanWs();
	if (canWsRpc) {
		return fssAdminRpcWs(id, "run", wire, "", success, function() {
			fssAdminRequestHttp(id, params, success, failure, opts);
		}, failure, (opts && opts.timeout) || 65000);
	}
	return fssAdminRequestHttp(id, params, success, failure, opts);
}

function fssAdminReadWs(view, opts) {
	opts = opts || {};
	var sock = null, done = false, opened = false, buf = [], openTimer = null, execTimer = null;
	var useGz = !!(opts.gzip && typeof DecompressionStream === "function");
	var cmd = useGz ? (view + " gz") : view;
	function cleanup() {
		if (openTimer != null) { clearTimeout(openTimer); openTimer = null; }
		if (execTimer != null) { clearTimeout(execTimer); execTimer = null; }
		if (sock) {
			var s = sock; sock = null;
			s.onopen = s.onmessage = s.onend = s.onerror = s.onclose = null;
			try { s.close(); } catch (e) {}
		}
	}
	function fail(reason) {
		if (done) return;
		done = true;
		cleanup();
		if (opts.error) opts.error(null, reason || "ws_error");
		if (opts.complete) opts.complete();
	}
	try {
		sock = fssAdminSocket();
	} catch (e) {
		if (typeof window.__fssMarkWsUnavailable === "function") window.__fssMarkWsUnavailable();
		fail("ws_init");
		return;
	}
	openTimer = setTimeout(function() {
		if (!opened && typeof window.__fssMarkWsUnavailable === "function") window.__fssMarkWsUnavailable();
		fail("ws_open_timeout");
	}, 2500);
	execTimer = setTimeout(function() { fail("timeout"); }, opts.timeout || 15000);
	sock.onopen = function() {
		opened = true;
		if (openTimer != null) { clearTimeout(openTimer); openTimer = null; }
		try { sock.send(cmd); } catch (e) { fail("ws_send"); }
	};
	sock.onmessage = function(ev) {
		if (!done) buf.push(String(ev.data == null ? "" : ev.data));
	};
	sock.onend = function() {
		if (done) return;
		done = true;
		cleanup();
		if (opts.success) opts.success(buf.join("\n"));
		if (opts.complete) opts.complete();
	};
	sock.onerror = sock.onclose = function() {
		if (!opened && typeof window.__fssMarkWsUnavailable === "function") window.__fssMarkWsUnavailable();
		fail("ws_closed");
	};
}

// WebSocket requests never enter the eager fields writer. The UI approves
// its own method, request ID and digest, never values chosen by a peer.
function fssAdminProfileGrant(nonce, phase, method, requestId, digest, client) {
	return new Promise(function(resolve, reject) {
		var id = 100 + Math.floor(Math.random() * 99999900);
		var params = ["profile-grant", nonce, phase, method, requestId, digest, client];
		var expected = "FSS-GRANT." + id + "." + phase + "." + nonce;
		function denied(xhr) {
			var isNet = xhr && xhr.status === 0;
			var reason = isNet ? "授权请求未送达，请检查连接。" : "管理会话未获授权或已过期，请重新登录。";
			var err = new Error(reason);
			if (!isNet) err._authDenied = true;
			reject(err);
		}
		var rpc = fssAdminRequestHttp(id, params, function(reply) {
			if (typeof reply.result !== "string" || reply.result !== expected ||
				(reply.id != null && String(reply.id) !== String(id))) {
				// Never log the nonce, cookie, grant, form body or response content.
				var kind = typeof reply.result;
				if (/^[0-9]+$/.test(String(reply.result))) kind = "numeric";
				else if (!reply.result) kind = "empty";
				else if (reply.result === "busy") kind = "busy";
				else if (String(reply.result).indexOf("FSS-GRANT.") === 0) kind = "mismatch";
				if (window.console) console.warn("fancyss grant", phase, method, kind);
				var err = new Error(
					reply.result === "busy"
						? "路由器管理接口正忙，未提交本次更改，请稍后重试。"
						: (reply.result === "FSS_DENIED"
							? "管理会话未获授权或已过期，请重新登录。"
							: "授权回执不匹配，已停止提交。请查询原请求或刷新后重试。")
				);
				if (reply.result === "busy" || reply.result === "FSS_DENIED") err._authDenied = true;
				reject(err);
				return;
			}
			resolve();
		}, denied);
		if (rpc && rpc.abort) {
			var deadline = setTimeout(function() { rpc.abort(); }, 15000);
			rpc.always(function() { clearTimeout(deadline); });
		}
	});
}

// HTTP /_api/ fallback for profile transactions when WS (:803) is unavailable.
function fssAdminProfileHttp(method, requestId, bodyBytes, digest, client, wantGz, stage) {
	var gzFlag = wantGz ? "1" : "0";
	var execFlag = gzFlag;
	if (method === "loadProfiles") {
		if (stage === "fast") execFlag = wantGz ? "2" : "4";
		else if (stage === "catalog") execFlag = wantGz ? "3" : "5";
	}
	function markPreAdmission(err) {
		if (err && typeof err === "object") err._preAdmission = true;
		return err;
	}
	function rpcCall(params, timeoutMs) {
		return new Promise(function(resolve, reject) {
			var id = 100 + Math.floor(Math.random() * 99999900);
			for (var i = 0; i < params.length; i++) {
				if (typeof params[i] !== "string" || !/^[A-Za-z0-9._+/=-]+$/.test(params[i]) || /[\r\n]/.test(params[i])) {
					reject(markPreAdmission(new Error("请求参数无效。")));
					return;
				}
			}
			$.ajax({
				type: "POST", contentType: "application/json", url: "/_api/", cache: false, dataType: "json",
				timeout: timeoutMs || 35000,
				data: JSON.stringify({id: id, method: "ss_admin.sh", params: [params.join(",")], fields: {}}),
				success: function(reply) {
					if (!reply || typeof reply.result !== "string" || reply.result === "FSS_DENIED") {
						var err = new Error("管理会话未获授权或已过期，请重新登录。");
						if (!reply || reply.result === "FSS_DENIED") err._preAdmission = true;
						reject(err);
						return;
					}
					resolve({id: id, result: reply.result});
				},
				error: function(xhr) {
					var reason = xhr && xhr.status === 0 ? "请求未送达，请检查连接。" : "管理接口请求失败，请检查登录状态。";
					reject(new Error(reason));
				}
			});
		});
	}
	function encodeBytes(u8) {
		var s = "";
		for (var i = 0; i < u8.length; i += 8192) {
			s += String.fromCharCode.apply(null, u8.subarray(i, Math.min(u8.length, i + 8192)));
		}
		return btoa(s);
	}
	function parseResponse(text, deadline) {
		if (text.indexOf("FSS-PROFILE-PENDING ") === 0) {
			var nonce = text.slice(20).trim();
			if (!/^[a-f0-9]{32}$/.test(nonce)) return Promise.reject(new Error("回执状态无效。"));
			if (Date.now() >= deadline) return Promise.reject(new Error("请求超时，请查询原请求结果。"));
			var poll = function(attempt) {
				return new Promise(function(resolve) { setTimeout(resolve, attempt > 0 ? 1000 : 400); }).then(function() {
					return rpcCall(["profile-poll", nonce, requestId, client, gzFlag], 35000);
				}).catch(function(err) {
					if (attempt < 3 && Date.now() < deadline && !(err && err._preAdmission)) {
						return poll(attempt + 1);
					}
					throw err;
				});
			};
			return poll(0).then(function(r) { return parseResponse(r.result, deadline); });
		}
		var m = /^(FSS-PROFILE(?:-GZ)?) ([\w-]+) ([1-9]\d{0,6}) ([a-f0-9]{64}) ([A-Za-z0-9+/=]+)$/.exec(text);
		if (!m || m[2] !== requestId) return Promise.reject(new Error("响应不完整或与本次请求不匹配。"));
		var raw = atob(m[5]);
		var bytes = new Uint8Array(raw.length);
		for (var i = 0; i < raw.length; i++) bytes[i] = raw.charCodeAt(i);
		return Promise.resolve({compressed: m[1] === "FSS-PROFILE-GZ", bytes: bytes, length: Number(m[3]), hash: m[4]});
	}
	var deadline = Date.now() + 300000;
	var fastRead = method === "loadProfiles" && bodyBytes.length <= 128 &&
		new TextDecoder("utf-8").decode(bodyBytes) === '{"requestId":"' + requestId + '","method":"loadProfiles"}';
	if (fastRead) {
		return rpcCall(["profile-http", method, requestId, digest, client, execFlag, "-"], 35000)
			.then(function(r) { return parseResponse(r.result, deadline); });
	}
	var b64 = encodeBytes(bodyBytes);
	if (b64.length <= 512) {
		return rpcCall(["profile-http", method, requestId, digest, client, execFlag, b64], 35000)
			.then(function(r) { return parseResponse(r.result, deadline); });
	}
	var partSize = 512;
	var count = Math.ceil(b64.length / partSize);
	return rpcCall(["profile-begin", String(count), method, requestId, String(bodyBytes.length), digest, client, gzFlag], 15000)
		.catch(function(err) { throw markPreAdmission(err); })
		.then(function(r) {
			var expectedPrefix = "FSS-PROFILE-BEGIN." + r.id + ".";
			if (r.result.indexOf(expectedPrefix) !== 0) throw markPreAdmission(new Error("分片传输初始化失败。"));
			var nonce = r.result.slice(expectedPrefix.length);
			if (!/^[a-f0-9]{32}$/.test(nonce)) throw markPreAdmission(new Error("分片传输令牌无效。"));
			var p = Promise.resolve();
			for (var i = 0; i < count; i++) {
				(function(idx) {
					var chunk = b64.slice(idx * partSize, (idx + 1) * partSize);
					p = p.then(function() {
						return rpcCall(["profile-part", nonce, String(idx), chunk], 15000).then(function(pr) {
							if (String(pr.result) !== String(pr.id)) throw new Error("分片传输未获确认。");
						});
					});
				})(i);
			}
			return p.catch(function(err) { throw markPreAdmission(err); }).then(function() {
				return rpcCall(["profile-commit", nonce, method, requestId, digest, client, gzFlag], 35000);
			}).then(function(cr) {
				return parseResponse(cr.result, deadline);
			});
		});
}

// Commit settings only after the action and its arguments have been checked.
// Prefers a single WebSocket RPC when available, avoiding /_api/ HTTP chunk storms,
// and falls back transparently to HTTP /_api/ (single or staged chunks).
function fssAdminControl(id, operation, fields, success, onError, opts) {
	function failed(reason) {
		var message = reason === "FSS_JQ_UNAVAILABLE"
			? "缺少可运行的 jq，请在软件中心覆盖安装当前平台的 fancyss 后重试。"
			: (typeof reason === "string" && reason.indexOf("err:") === 0 ? reason.slice(4).trim() : "");
		if (typeof onError === "function" && onError(message, reason) === true) return;
		var text = message || "操作未确认，请检查管理会话、参数和任务状态。";
		if (typeof window !== "undefined" && window.FssUi && typeof window.FssUi.msg === "function") window.FssUi.msg(text, { tone: "danger" });
	}
	var payload;
	try {
		payload = fields && Object.keys(fields).length ? base64_encode_utf8(JSON.stringify(fields)) : "";
	} catch (e) { failed(); return; }
	function accepted(reply) {
		var r = String(reply.result);
		if (r === String(id) || r === "busy" || r.indexOf("ok:") === 0) success(reply);
		else failed(reply.result);
	}
	if (!payload) return fssAdminRequest(id, ["run"].concat(operation), accepted, failed, opts);
	var size = 512, count = Math.ceil(payload.length / size);
	if (count === 1) return fssAdminRequest(id, ["apply",payload].concat(operation), accepted, failed, opts);
	function httpChunkedFallback() {
		return fssAdminRequestHttp(100 + Math.floor(Math.random()*99999900), ["begin",String(count)].concat(operation), function(reply) {
			var token = String(reply.result), i = 0;
			if (!/^[a-f0-9]{32}$/.test(token)) { failed(); return; }
			function next() {
				if (i === count) {
					fssAdminRequestHttp(id, ["commit",token].concat(operation), accepted, failed, opts);
					return;
				}
				var partId = 1 + Math.floor(Math.random()*99999999);
				var part = payload.slice(i*size,(i+1)*size);
				fssAdminRequestHttp(partId, ["part", token, String(i), part], function(r) {
					if (String(r.result) !== String(partId)) { failed(); return; }
					i++; next();
				}, failed, opts);
			}
			next();
		}, failed, opts);
	}
	if ((!opts || !opts.forceHttp) && payload.length <= 4194304 && fssAdminCanWs()) {
		var opWire = operation.join(",");
		if (/^[A-Za-z0-9,._+/=-]+$/.test(opWire)) {
			return fssAdminRpcWs(id, "begin", opWire, payload, accepted, httpChunkedFallback, failed, (opts && opts.timeout) || 65000);
		}
	}
	return httpChunkedFallback();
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
		"/_temp/webtest.txt":"test-cache","/_temp/webtest_bakcup.txt":"test-backup",
		"/_temp/ss_status_front.txt":"status-cache",
		"/_temp/dns_cdn.txt":"log-dns 1","/_temp/dns_cdn_apple.txt":"log-dns 2",
		"/_temp/dns_cdn_google.txt":"log-dns 3","/_temp/dns_gfwlist.txt":"log-dns 4",
		"/_temp/dns_cdn_china.txt":"log-dns 5","/_temp/dns_dig_result.txt":"log-dns 6"};
	var view = views[path], match = /^\/_temp\/ss_import_([a-f0-9]{32})\.log$/.exec(path);
	if (match) view = "log-import " + match[1];
	return view ? fssAdminRead(view, opts) : $.ajax(opts);
}

var fssAdminLastHint = 0;
function fssAdminSessionHint() {
	if (Date.now()-fssAdminLastHint < 10000) return;
	fssAdminLastHint = Date.now();
	if (typeof window !== "undefined" && window.FssUi && typeof window.FssUi.msg === "function") window.FssUi.msg("管理请求未获授权，请确认已登录。", { tone: "warn" });
}

// The initial RPC acknowledges admission. Only the matching worker can report completion.
var fssApplyPending = false;
function fssApplySettings(action, fields, requestedTarget, opts) {
	var bypassShunt = opts && opts.bypassShuntSave === true;
	if (!bypassShunt && typeof window !== "undefined" && window.fssShuntPage && action === "start" && window.fssShuntPage.save()) return;
	if (fssApplyPending) return;
	fssApplyPending = true;
	submit_flag = "1";
	var id = 1 + Math.floor(Math.random() * 99999999), fullLog = false;
	var startedAt = performance.now();
	var mode = action === "restart"
		? db_ss.ss_basic_mode
		: ((typeof window !== "undefined" && window.FssRuntime && window.FssRuntime.shellState && window.FssRuntime.shellState.mode) || db_ss.ss_basic_mode);
	var startingFromOff = action === "start" && String(db_ss.ss_basic_enable || "0") !== "1";
	var expectedUi = opts && opts.expectedUi ? String(opts.expectedUi) : "";
	var scopeHint = opts && opts.scopeHint ? String(opts.scopeHint) : "";
	var logOnly = action === "restart" || action === "stop" || startingFromOff || expectedUi === "log";
	var logOpenDelayMs = (opts && typeof opts.logOpenDelayMs === "number" && opts.logOpenDelayMs > 0) ? opts.logOpenDelayMs : 0;
	var logOpenTimer = null;
	function cancelLogOpenTimer() {
		if (logOpenTimer != null) { clearTimeout(logOpenTimer); logOpenTimer = null; }
	}
	var labels = {shunt:mode === "7" ? "正在热更新分流规则" : "正在热切换 Xray 节点", acl:"正在更新访问控制防火墙", cron:"正在更新定时任务", dns:"正在热重载 DNS 服务", "acl-cron":"正在更新访问控制和定时任务", "acl-dns":"正在更新访问控制和 DNS", "cron-dns":"正在更新定时任务和 DNS", "acl-cron-dns":"正在局部更新配置"};
	function hasVueUi() {
		return typeof window !== "undefined" && window.FssUi && typeof window.FssUi.showHotToast === "function";
	}
	function target(tag) {
		if (tag === "direct") return "DIRECT（直连）";
		var match = /^proxy([0-9]+)$/.exec(tag);
		return match ? String((confs[match[1]] || {}).name || ("节点 " + match[1])) : "";
	}
	function notice(title, running, from, to, pid, step, detail) {
		if (!hasVueUi()) return;
		var elapsedMs = Math.max(0, Math.round(performance.now() - startedAt));
		window.FssUi.showHotToast({
			running: !!running,
			title: title,
			from: from || "",
			to: to || "",
			pid: pid || "",
			step: step || "",
			detail: detail || (pid ? ("Xray PID " + pid + " 保持不变") : ""),
			elapsedMs: elapsedMs
		});
	}
	var applyWs = null, applyWsOpenTimer = null, wsLogs = [], wsFallbackStarted = false, completed = false;
	function closeApplyWs() {
		if (applyWsOpenTimer != null) { clearTimeout(applyWsOpenTimer); applyWsOpenTimer = null; }
		if (applyWs) {
			var s = applyWs;
			applyWs = null;
			try { s.close(); } catch (e) {}
		}
	}
	function finish(keepHotToast) {
		completed = true;
		cancelLogOpenTimer();
		closeApplyWs();
		fssApplyPending = false;
		submit_flag = "0";
		if (!keepHotToast && hasVueUi()) window.FssUi.hideHotToast();
	}
	function showLog() {
		cancelLogOpenTimer();
		if (fullLog) return;
		fullLog = true;
		if (hasVueUi()) window.FssUi.hideHotToast();
		db_ss.ss_basic_action = action === "stop" ? "0" : (mode === "7" ? "28" : mode);
		var text = wsLogs.join("\n").trim();
		var initMsg = action === "restart"
			? "正在通知路由器重启【科学上网】，连接实时日志流…"
			: (action === "stop"
				? "正在通知路由器关闭【科学上网】，连接实时日志流…"
				: (startingFromOff
					? "正在通知路由器启动【科学上网】，连接实时日志流…"
					: "正在提交配置至路由器，连接实时日志流…"));
		if (hasVueUi()) {
			showSSLoadingBar();
			window.FssUi.setLogText(text || initMsg);
		}
	}
	function finishLog(note, unchanged) {
		finish();
		if (hasVueUi()) {
			if (note) window.FssUi.appendLogText(note);
			window.FssUi.finishLogModal({ unchanged: !!unchanged, closeLabel: unchanged ? "取消" : "关闭" });
		}
	}
	function applyLogText(text, phase, scope, fromWs) {
		var clean = text ? text.replace(/^XU6J03M6$/gm, "").trim() : "";
		if (hasVueUi()) {
			if (clean) window.FssUi.setLogText(clean);
			else if (phase !== "running") window.FssUi.setLogText("本次操作的详细日志已不可用。");
		}
		if (phase === "running") { if (!fromWs) retry(); return; }
		if (phase === "error") {
			var failure = text ? "应用失败，请检查上方日志。" : "本次配置应用失败。";
			if (scope === "restored") failure = "应用失败，已保留原运行配置。";
			if (scope === "restore-failed") failure = "回滚未完成，请检查插件日志和运行状态。";
			finishLog(failure);
			if (typeof get_dbus_data === "function") get_dbus_data();
			return;
		}
		if (scope === "unchanged") {
			finishLog("没有检测到配置更改，已跳过插件重启。如需重新启动服务，请点击“重启插件”。", true);
		} else {
			finishLog();
			if (typeof window !== "undefined" && window.fssShuntPage && typeof window.fssShuntPage.invalidate === "function") {
				window.fssShuntPage.invalidate();
			}
			if (typeof get_dbus_data === "function") get_dbus_data();
			if (scope !== "off" && text) count_down_close();
		}
	}
	function readLog(phase, scope) {
		fssAdminRead("apply-log " + id, {timeout:6000, silentAuth:true, success:function(text) {
			applyLogText(text, phase, scope, false);
		}, error:retry});
	}
	function unavailable() {
		showLog();
		finishLog("未能确认本次应用结果，请检查插件日志和管理会话。");
	}
	function handleState(raw, fromWs) {
		if (completed) return;
		var s = raw.trim().split(/\s+/), phase = s[0], scope = s[1];
		if (phase !== "running" && phase !== "ok" && phase !== "error") { if (!fromWs) retry(); return; }
		if (logOpenTimer != null && phase === "running") { if (!fromWs) retry(); return; }
		if (phase === "running" && scope === "checking" && !fullLog) {
			if (hasVueUi() && typeof window.FssUi.updateHotToastStep === "function") {
				window.FssUi.updateHotToastStep("正在核验配置并选择最优生效方式…");
			}
			if (!fromWs) retry();
			return;
		}
		var pidChanged = scope === "shunt" && phase === "ok" && s[2] !== s[3];
		if (fullLog || phase === "error" || pidChanged || (!labels[scope] && scope !== "unchanged")) {
			showLog();
			if (fromWs) {
				var text = wsLogs.join("\n").trim();
				if (phase === "running") {
					if (text) applyLogText(text, phase, scope, true);
					return;
				}
				closeApplyWs();
				if (text) applyLogText(text, phase, scope, true);
				else readLog(phase, scope);
				return;
			}
			readLog(phase, scope);
			return;
		}
		var from = target(s[4] || ""), to = target(s[5] || "");
		var switching = scope === "shunt" && from && requestedTarget && from !== requestedTarget;
		if (phase === "running") {
			var step = s.slice(6).join(" ") || "准备应用配置";
			if (switching) notice(mode === "7" ? "正在热切换主节点" : "正在热切换 Xray 节点", true, from, requestedTarget, "", step);
			else if (labels[scope]) notice(labels[scope], true, "", "", "", step);
			if (!fromWs) retry();
			return;
		}
		if (scope === "unchanged") {
			finish(false);
			if (hasVueUi() && typeof window.FssUi.confirm === "function") {
				window.FssUi.confirm("配置未更改", "没有检测到配置更改，已跳过插件重启。\n如需重新启动服务，请点击“重启插件”。", {
					tone: "info",
					confirmText: "重启插件",
					cancelText: "取消"
				}).then(function(ok) {
					if (ok) fssApplySettings("restart", {});
				});
			}
			return;
		}
		finish(true);
		var samePid = /^[1-9][0-9]*$/.test(s[2]) && s[2] === s[3] ? s[3] : "";
		var pid = scope === "shunt" ? samePid : "";
		if (scope === "shunt" && from && to && from !== to) {
			notice(mode === "7" ? "主节点已热切换" : "Xray 节点已热切换", false, from, to, pid);
		} else {
			var title = {shunt:mode === "7" ? "分流规则已热更新" : "Xray 节点已热更新", cron:"定时任务已更新", acl:"访问控制防火墙已更新", dns:"DNS 服务已热重载", "acl-cron":"访问控制和定时任务已更新", "acl-dns":"访问控制和 DNS 已热更新", "cron-dns":"定时任务和 DNS 已热更新", "acl-cron-dns":"局部配置已热更新"}[scope];
			var doneDetail = scope === "dns" ? (samePid ? ("Xray PID " + samePid + " 与防火墙规则未中断") : "代理核心与防火墙规则未中断") : "";
			notice(title || "配置已应用", false, "", "", pid, "", doneDetail);
		}
		if (typeof window !== "undefined" && window.fssShuntPage && typeof window.fssShuntPage.invalidate === "function") {
			window.fssShuntPage.invalidate();
		}
		get_dbus_data();
	}
	function poll() {
		if (completed) return;
		fssAdminRead("apply-result " + id, {timeout:6000, silentAuth:true, success:function(raw) {
			handleState(raw, false);
		}, error:retry});
	}
	var deadline = Date.now() + 240000;
	function retry() {
		if (completed) return;
		if (Date.now() >= deadline) unavailable();
		else {
			var curLog = hasVueUi() ? window.FssUi.getLogText() : "";
			var waitFirstLog = fullLog && (!curLog || curLog === "正在读取本次操作日志…");
			var armGuard = fssIsArmHttpdGuardEnabled();
			var nextDelay = armGuard
				? (fullLog ? (waitFirstLog ? 700 : 1200) : 700)
				: (fullLog ? (waitFirstLog ? 350 : 1000) : 250);
			setTimeout(poll, nextDelay);
		}
	}
	function fallbackToHttpPoll() {
		if (completed || wsFallbackStarted) return;
		wsFallbackStarted = true;
		closeApplyWs();
		poll();
	}
	function startWatch() {
		var wsOk = typeof is_ws_available === "function"
			? is_ws_available()
			: (typeof ws_flag !== "undefined" && ws_flag == 1 && typeof WebSocket !== "undefined");
		if (!wsOk || typeof WebSocket === "undefined") {
			poll();
			return;
		}
		var opened = false;
		try {
			applyWs = fssAdminSocket();
		} catch (e) {
			if (typeof window.__fssMarkWsUnavailable === "function") window.__fssMarkWsUnavailable();
			fallbackToHttpPoll();
			return;
		}
		applyWsOpenTimer = setTimeout(function() {
			if (!opened && typeof window.__fssMarkWsUnavailable === "function") window.__fssMarkWsUnavailable();
			fallbackToHttpPoll();
		}, 2500);
		applyWs.onopen = function() {
			opened = true;
			if (applyWsOpenTimer != null) { clearTimeout(applyWsOpenTimer); applyWsOpenTimer = null; }
			if (!applyWs || completed) return;
			try {
				applyWs.send("apply-stream " + id);
			} catch (e) {
				fallbackToHttpPoll();
			}
		};
		applyWs.onmessage = function(e) {
			if (completed) return;
			var msg = String(e.data || "");
			if (msg.indexOf("__FSS_APPLY_LOG__ ") === 0) {
				var line = msg.slice(18);
				if (line !== "XU6J03M6") {
					wsLogs.push(line);
					if (fullLog && hasVueUi()) {
						window.FssUi.setLogText(wsLogs.join("\n").trim());
					}
				}
			} else if (msg.indexOf("__FSS_APPLY_STATE__ ") === 0) {
				handleState(msg.slice(20), true);
			}
		};
		applyWs.onend = function() {
			if (!completed) fallbackToHttpPoll();
		};
		applyWs.onerror = applyWs.onclose = function() {
			if (!opened && typeof window.__fssMarkWsUnavailable === "function") window.__fssMarkWsUnavailable();
			fallbackToHttpPoll();
		};
	}
	if (logOnly) {
		if (logOpenDelayMs > 0) {
			logOpenTimer = setTimeout(function() {
				logOpenTimer = null;
				if (!completed) showLog();
			}, logOpenDelayMs);
		} else {
			showLog();
		}
	} else {
		var curId = String((typeof window !== "undefined" && window.FssRuntime && window.FssRuntime.shellState && window.FssRuntime.shellState.runningNodeId) || db_ss.fss_node_current || db_ss.ssconf_basic_node || "");
		var curName = curId && confs[curId] ? String(confs[curId].name || "") : "";
		var switchingEarly = !!(requestedTarget && curName && requestedTarget !== curName);
		if (scopeHint === "dns") {
			notice(labels.dns, true, "", "", "", "正在提交 DNS 配置…");
		} else if (scopeHint === "cron") {
			notice(labels.cron, true, "", "", "", "正在提交定时任务配置…");
		} else if (switchingEarly) {
			notice(mode === "7" ? "正在热切换主节点" : "正在热切换 Xray 节点", true, curName, requestedTarget, "", "正在提交节点配置…");
		} else if (scopeHint === "shunt") {
			notice(labels.shunt, true, "", requestedTarget || "", "", "正在提交配置…");
		} else {
			notice("正在应用配置", true, "", "", "", "正在提交配置并检测最优生效方式…");
		}
	}
	fssAdminControl(id, [action], fields, startWatch, function(message) {
		showLog();
		finishLog(message || "提交未获确认，请检查管理会话及插件状态。");
		if (typeof get_dbus_data === "function") get_dbus_data();
		return true;
	});
}
