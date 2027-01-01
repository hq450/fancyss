// Bootstraps the Vue 3 AppShell inside Module_shadowsocks.asp and bridges
// profile transactions, WebSocket telemetry, and host commands.
(function (w, d) {
	'use strict';
	var revision = 's06.1', owner = 'checking', editor, bridge, assetLoading, assetsReady = false;
	var active = false, appShellMounted = false, visible = false, currentTab = -1, timer, nodesSyncTimer = null, polling = false;
	var shuntStale = false, shuntReloadTimer = null;
	var monitorWs = null, wsReadyOnce = false;
	var queued = false, requested = false;
	function el(id) { return d.getElementById(id); }
	function notice(text) {
		if (text && w.FssUi && typeof w.FssUi.msg === 'function') {
			w.FssUi.msg(text, { tone: 'warn', duration: 4200 });
		}
	}
	function readHttp(view) {
		return new Promise(function (resolve, reject) {
			w.fssAdminRead(view, {
				timeout: 12000, silentAuth: true,
				success: function (raw) {
					try { resolve(JSON.parse(raw)); } catch (_) { reject(Error('管理接口返回内容无效。')); }
				},
				error: function () { reject(Error('无法确认管理会话或组件版本，请刷新页面并检查登录状态。')); }
			});
		});
	}
	function readWs(view) {
		return new Promise(function (resolve, reject) {
			var sock, done = false, opened = false, buf = [];
			var alarm = setTimeout(function () { finish(Error('ws_timeout')); }, 12000);
			var openAlarm = setTimeout(function () {
				if (!opened) {
					if (typeof w.__fssMarkWsUnavailable === 'function') w.__fssMarkWsUnavailable();
					finish(Error('ws_open_timeout'));
				}
			}, 2500);
			function finish(err, val) {
				if (done) return;
				done = true;
				clearTimeout(alarm);
				clearTimeout(openAlarm);
				if (sock) {
					sock.onopen = sock.onmessage = sock.onend = sock.onerror = sock.onclose = null;
					try { sock.close(); } catch (_) {}
				}
				if (err) reject(err); else resolve(val);
			}
			try { sock = w.fssAdminSocket(); } catch (e) {
				if (typeof w.__fssMarkWsUnavailable === 'function') w.__fssMarkWsUnavailable();
				finish(e);
				return;
			}
			sock.onopen = function () {
				opened = true;
				clearTimeout(openAlarm);
				try { sock.send(view); } catch (e) { finish(e); }
			};
			sock.onmessage = function (ev) {
				var chunk = String(ev.data == null ? '' : ev.data);
				buf.push(chunk);
				if (buf.length === 1) {
					var trimmed = chunk.trim();
					if (trimmed && ((trimmed[0] === '{' && trimmed[trimmed.length - 1] === '}') || (trimmed[0] === '[' && trimmed[trimmed.length - 1] === ']'))) {
						try { finish(null, JSON.parse(trimmed)); } catch (_) {}
					}
				}
			};
			sock.onend = function () {
				if (!buf.length) { finish(Error('ws_empty')); return; }
				try {
					finish(null, JSON.parse(buf.join('')));
				} catch (_) {
					try { finish(null, JSON.parse(buf.join('\n'))); } catch (_) { finish(Error('ws_invalid_json')); }
				}
			};
			sock.onerror = sock.onclose = function () {
				if (!opened && typeof w.__fssMarkWsUnavailable === 'function') w.__fssMarkWsUnavailable();
				finish(Error('ws_closed'));
			};
		});
	}
	function waitProbeIfPending() {
		if (!w.ws_probe_pending) return Promise.resolve();
		if (w.__fssWsProbePromise && typeof w.__fssWsProbePromise.then === 'function') {
			return Promise.race([w.__fssWsProbePromise, new Promise(function (r) { setTimeout(r, 2200); })]);
		}
		return Promise.resolve();
	}
	function read(view) {
		return waitProbeIfPending().then(function () {
			if (canUseWsMonitor()) {
				return readWs(view).catch(function () { return readHttp(view); });
			}
			return readHttp(view);
		});
	}
	function scheduleSilentReload(delayMs) {
		if (!editor || typeof editor.reload !== 'function') return;
		if (shuntReloadTimer) { clearTimeout(shuntReloadTimer); shuntReloadTimer = null; }
		var wait = typeof delayMs === 'number' && delayMs >= 0 ? delayMs : 160;
		shuntReloadTimer = setTimeout(function () {
			shuntReloadTimer = null;
			if (!editor || typeof editor.reload !== 'function') return;
			if (typeof editor.pending === 'function' && editor.pending()) return;
			shuntStale = false;
			try { editor.reload({ silent: true }); } catch (_) {}
		}, wait);
	}
	function invalidatePrefetch(opts) {
		if (bridge && typeof bridge.clearPrefetch === 'function') bridge.clearPrefetch();
		shuntStale = true;
		if (!opts || opts.reload !== false) {
			scheduleSilentReload(opts && typeof opts.delayMs === 'number' ? opts.delayMs : 160);
		}
	}
	function scope() {
		var rt = w.FssRuntime && w.FssRuntime.shellState ? w.FssRuntime.shellState : null;
		var db = w.db_ss || {};
		return JSON.stringify([
			rt ? String(rt.mode || '') : (db.ss_basic_mode != null ? String(db.ss_basic_mode) : null),
			rt ? String(rt.selectedNodeId || '') : (db.ssconf_basic_node != null ? String(db.ssconf_basic_node) : null),
			rt ? !!rt.proxyIpv6 : (db.ss_basic_proxy_ipv6 != null ? db.ss_basic_proxy_ipv6 === '1' : null),
			rt ? !!rt.enabled : (db.ss_basic_enable != null ? db.ss_basic_enable === '1' : null)
		]);
	}
	function prefetchKey() {
		var db = w.db_ss || {};
		var nlen = Array.isArray(w.ss_nodes) ? w.ss_nodes.length : -1;
		return JSON.stringify([
			scope(),
			db.ss_basic_mode || '',
			db.ssconf_basic_node || '',
			db.fss_node_current || '',
			db.ss_basic_proxy_ipv6 || '',
			db.ss_basic_enable || '',
			db.ss_basic_shunt_rule_ts || '',
			nlen
		]);
	}
	function check() {
		if (owner !== 'managed') throw Error('高级分流尚未接管，请检查档案和运行状态。');
		return scope();
	}
	function ready() { return owner === 'managed'; }
	function refuse() {
		notice('分流档案不可用，请检查插件安装或重新加载。');
		return true;
	}
	function asset(tag, path) {
		return new Promise(function (resolve, reject) {
			var item = d.createElement(tag), done = false;
			var alarm = setTimeout(function () { end(false); }, 15000);
			function end(ok) {
				if (done) return;
				clearTimeout(alarm); done = true;
				if (ok) resolve();
				else { item.remove(); reject(Error('高级分流资源未加载，请检查插件安装并刷新缓存。')); }
			}
			item.onload = function () { end(true); };
			item.onerror = function () { end(false); };
			if (tag === 'link') { item.rel = 'stylesheet'; item.href = path; } else item.src = path;
			d.head.appendChild(item);
		});
	}
	function pushLatencies() {
		if (!editor || typeof editor.latencies !== 'function') return;
		var map = w.nodeLatencyStateMap;
		if (!map || typeof map !== 'object') return;
		var copy = {};
		for (var k in map) {
			if (Object.prototype.hasOwnProperty.call(map, k) && map[k] !== '' && map[k] != null) {
				copy[k] = String(map[k]);
			}
		}
		editor.latencies(copy);
	}
	function syncNodes(immediate) {
		if (!editor) return;
		function run() {
			nodesSyncTimer = null;
			if (!editor) return;
			if (typeof editor.syncNodes === 'function') editor.syncNodes();
			pushLatencies();
		}
		if (immediate) {
			if (nodesSyncTimer) { clearTimeout(nodesSyncTimer); nodesSyncTimer = null; }
			run();
			return;
		}
		if (nodesSyncTimer) return;
		nodesSyncTimer = setTimeout(run, 40);
	}
	function stopMonitorWs() {
		if (!monitorWs) return;
		var s = monitorWs;
		monitorWs = null;
		s.onopen = s.onmessage = s.onerror = s.onclose = null;
		try { s.close(); } catch (_) {}
	}
	function isArmHttpdGuard() {
		return typeof w.fssIsArmHttpdGuardEnabled === 'function' && w.fssIsArmHttpdGuardEnabled();
	}
	function canUseWsMonitor() {
		return typeof w.is_ws_available === 'function' && w.is_ws_available() && typeof w.fssAdminSocket === 'function';
	}
	function startMonitorWs() {
		if (!active || !visible || d.hidden || !editor || monitorWs) return false;
		if (!canUseWsMonitor()) return false;
		var sock, opened = false, openAlarm = null;
		try { sock = w.fssAdminSocket(); } catch (_) {
			if (typeof w.__fssMarkWsUnavailable === 'function') w.__fssMarkWsUnavailable();
			return false;
		}
		monitorWs = sock;
		function failOpen() {
			if (openAlarm != null) { clearTimeout(openAlarm); openAlarm = null; }
			if (monitorWs !== sock) return;
			stopMonitorWs();
			if (!opened && typeof w.__fssMarkWsUnavailable === 'function') w.__fssMarkWsUnavailable();
			if (active && visible && !d.hidden) {
				clearTimeout(timer);
				timer = setTimeout(poll, opened ? 5000 : 120);
			}
		}
		openAlarm = setTimeout(function () {
			if (!opened) failOpen();
		}, 2500);
		sock.onopen = function () {
			opened = true;
			if (openAlarm != null) { clearTimeout(openAlarm); openAlarm = null; }
			if (monitorWs !== sock || !visible || d.hidden) { stopMonitorWs(); return; }
			try { sock.send('shunt-monitor'); } catch (_) { stopMonitorWs(); poll(); }
		};
		sock.onmessage = function (ev) {
			if (monitorWs !== sock || !editor) return;
			try {
				var data = JSON.parse(String(ev.data || ''));
				editor.stats(visible && !d.hidden ? data : { paused: true });
				pushLatencies();
			} catch (_) {
				editor.stats({ error: true });
			}
		};
		sock.onerror = sock.onclose = failOpen;
		return true;
	}
	function poll() {
		clearTimeout(timer);
		if (!active || !visible || d.hidden || polling || !editor) return;
		if (startMonitorWs()) return;
		var armGuard = isArmHttpdGuard();
		if (armGuard && (w.submit_flag === '1' || w.fssApplyPending)) {
			timer = setTimeout(poll, 5000);
			return;
		}
		polling = true;
		read('shunt-monitor').then(function (data) {
			editor.stats(visible && !d.hidden ? data : { paused: true });
			pushLatencies();
		}, function () { editor.stats({ error: true }); }).then(function () {
			polling = false;
			if (visible && !d.hidden) timer = setTimeout(poll, armGuard ? 10000 : 5000);
		});
	}
	function activity(delayMs) {
		clearTimeout(timer);
		if (!visible || d.hidden) { stopMonitorWs(); if (editor) editor.stats({ paused: true }); return; }
		if (monitorWs) return;
		if (w.ws_probe_pending && w.__fssWsProbePromise && typeof w.__fssWsProbePromise.then === 'function') {
			w.__fssWsProbePromise.then(function () {
				if (active && visible && !d.hidden && !monitorWs) activity(0);
			});
			return;
		}
		if (typeof delayMs === 'number' && delayMs >= 0) { timer = setTimeout(poll, delayMs); return; }
		poll();
	}
	function bundleApiValid(app) {
		return !!(app && app.bridgeCompatibility === 2 && app.pageRevision === revision &&
			typeof app.createFssBridge === 'function' && typeof w.fssAdminProfileGrant === 'function');
	}
	function normalizeCssToken(raw) {
		var s = String(raw == null ? '' : raw).trim();
		if (s.length >= 2 && ((s.charAt(0) === '"' && s.charAt(s.length - 1) === '"') ||
			(s.charAt(0) === "'" && s.charAt(s.length - 1) === "'"))) {
			s = s.slice(1, -1);
		}
		return s.replace(/\/\*\*\//g, '').trim();
	}
	function cssMatches(app) {
		if (!w.getComputedStyle) return true;
		var root = el('fss_app_v2') || el('fss_shunt_v2');
		if (!root) return true;
		var cs = w.getComputedStyle(root);
		var cssRev = normalizeCssToken(cs.getPropertyValue('--fss-page-revision'));
		if (cssRev !== revision && cssRev !== revision.replace('.', '0.')) return false;
		var fp = app && typeof app.cssFingerprint === 'string' ? app.cssFingerprint.trim() : '';
		if (fp && fp !== '__FSS_CSS_FINGERPRINT__' && normalizeCssToken(cs.getPropertyValue('--fss-css-fingerprint')) !== fp) return false;
		return true;
	}
	function reloadFreshCss() {
		if (typeof w.fetch !== 'function') return Promise.reject(Error('高级分流样式版本不匹配，请强制刷新。'));
		return w.fetch('/res/app/shunt-v2.css', { cache: 'reload', credentials: 'same-origin' })
			.then(function (resp) {
				if (!resp.ok) throw Error('高级分流样式刷新失败，请强制刷新。');
				return resp.text();
			})
			.then(function (cssText) {
				var oldLink = d.querySelector('link[href="/res/app/shunt-v2.css"]');
				var style = el('fss_shunt_v2_css_fresh') || d.createElement('style');
				style.id = 'fss_shunt_v2_css_fresh';
				style.textContent = cssText;
				d.head.appendChild(style);
				if (oldLink) oldLink.remove();
			});
	}
	function ensureAssets() {
		if (assetsReady) return Promise.resolve();
		if (bundleApiValid(w.FssShuntV2) && cssMatches(w.FssShuntV2)) {
			assetsReady = true;
			return Promise.resolve();
		}
		if (assetLoading) return assetLoading;
		var tasks = [];
		var hasCssLink = !!(d.querySelector('link[href="/res/app/shunt-v2.css"]') || el('fss_shunt_v2_css_fresh'));
		if (!hasCssLink) tasks.push(asset('link', '/res/app/shunt-v2.css'));
		if (!bundleApiValid(w.FssShuntV2)) tasks.push(asset('script', '/res/app/shunt-v2.js?v=3.7.6'));
		assetLoading = (tasks.length ? Promise.all(tasks) : Promise.resolve()).then(function () {
			var app = w.FssShuntV2;
			if (!bundleApiValid(app)) {
				throw Error('高级分流资源版本过旧，已进入只读保护，请强制刷新。');
			}
			// ASUS httpd can return 404 for a CSS path with a query.
			// Verify both --fss-page-revision and build-stamped --fss-css-fingerprint;
			// auto-reload stale cached CSS after upgrade so users never need Ctrl+F5.
			if (cssMatches(app)) {
				assetsReady = true;
				return;
			}
			return reloadFreshCss().then(function () {
				if (!cssMatches(app)) throw Error('高级分流样式版本不匹配，请强制刷新。');
				assetsReady = true;
			});
		}).catch(function (err) {
			assetLoading = null;
			throw err;
		});
		return assetLoading;
	}
	function escHtml(s) {
		if (typeof w.htmlEscape === 'function') return w.htmlEscape(s);
		return String(s == null ? '' : s).replace(/[&<>"']/g, function (c) {
			return ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c];
		});
	}
	function hasVueUi() {
		return !!(w.FssUi && typeof w.FssUi.showHotToast === 'function');
	}
	function hideHotToast() {
		if (hasVueUi()) { try { w.FssUi.hideHotToast(); } catch (_) {} }
	}
	function showHotToast(opts) {
		if (!opts || !hasVueUi()) return;
		w.FssUi.showHotToast({
			running: !!opts.running,
			title: String(opts.title || (opts.running ? '正在热更新高级分流' : '高级分流已热更新')),
			step: String(opts.step || ''),
			detail: String(opts.detail || '')
		});
	}
	var logWs = null, logTimer = null, logActive = false, logStale = null, logSawFresh = false, logOpenedAt = 0;
	function readLogOnce() {
		return new Promise(function (resolve) {
			if (canUseWsMonitor()) {
				var s, lines = [], done = false, opened = false;
				var t = setTimeout(function () { end(null); }, 6000);
				var openT = setTimeout(function () {
					if (!opened) {
						if (typeof w.__fssMarkWsUnavailable === 'function') w.__fssMarkWsUnavailable();
						end(null);
					}
				}, 2500);
				function end(text) {
					if (done) return;
					done = true; clearTimeout(t); clearTimeout(openT);
					if (s) { s.onopen = s.onmessage = s.onend = s.onerror = s.onclose = null; try { s.close(); } catch (_) {} }
					if (text !== null) resolve(text);
					else w.fssAdminRead('log-plugin', { timeout: 5000, silentAuth: true, success: resolve, error: function () { resolve(''); } });
				}
				try { s = w.fssAdminSocket(); } catch (_) {
					if (typeof w.__fssMarkWsUnavailable === 'function') w.__fssMarkWsUnavailable();
					end(null);
					return;
				}
				s.onopen = function () { opened = true; clearTimeout(openT); try { s.send('log-plugin'); } catch (_) { end(null); } };
				s.onmessage = function (ev) { lines.push(String(ev.data || '')); };
				s.onend = function () { end(lines.join('\n')); };
				s.onerror = s.onclose = function () {
					if (!opened && typeof w.__fssMarkWsUnavailable === 'function') w.__fssMarkWsUnavailable();
					end(lines.length ? lines.join('\n') : null);
				};
				return;
			}
			w.fssAdminRead('log-plugin', { timeout: 5000, silentAuth: true, success: resolve, error: function () { resolve(''); } });
		});
	}
	function applyRestartLogText(raw) {
		if (!raw || !hasVueUi()) return false;
		if (!logSawFresh) {
			if (logStale === null && raw.indexOf('XU6J03M6') !== -1 && (Date.now() - logOpenedAt) < 8000) {
				logStale = raw;
				return false;
			}
			if (logStale !== null && raw === logStale) return false;
			logSawFresh = true;
			logStale = null;
		}
		var clean = raw.replace(/^XU6J03M6$/gm, '').trim();
		if (clean) w.FssUi.setLogText(clean);
		return true;
	}
	function updateRestartLogStage(text) {
		if (!logActive || logSawFresh || !text || !hasVueUi()) return;
		w.FssUi.setLogText(String(text));
	}
	function stopRestartLogPoll() {
		logActive = false;
		if (logTimer != null) { clearTimeout(logTimer); logTimer = null; }
		if (logWs) {
			var s = logWs; logWs = null;
			s.onopen = s.onmessage = s.onend = s.onerror = s.onclose = null;
			try { s.close(); } catch (_) {}
		}
	}
	function openRestartLog(mode, initialText) {
		hideHotToast();
		stopRestartLogPoll();
		if (!hasVueUi()) return false;
		logActive = true; logStale = null; logSawFresh = false; logOpenedAt = Date.now();
		if (w.db_ss) w.db_ss.ss_basic_action = String(mode) === '7' ? '28' : String(mode || '2');
		w.FssUi.openLogModal({
			title: '应用高级分流配置',
			subtitle: '需要受控重启服务，请耐心等待执行完成…',
			text: String(initialText || '正在应用高级分流配置（需要受控重启服务）…'),
			running: true,
			canRestart: false
		});
		function pollHttp() {
			if (!logActive) return;
			var armGuard = isArmHttpdGuard();
			w.fssAdminRead('log-plugin', {
				timeout: 5000, silentAuth: true,
				success: function (raw) {
					if (!logActive) return;
					applyRestartLogText(raw);
					logTimer = setTimeout(pollHttp, armGuard ? (logSawFresh ? 800 : 600) : (logSawFresh ? 220 : 140));
				},
				error: function () { if (logActive) logTimer = setTimeout(pollHttp, armGuard ? 800 : 400); }
			});
		}
		if (canUseWsMonitor()) {
			var buf = [], logOpened = false, logOpenTimer = null;
			function switchToHttp() {
				if (logOpenTimer != null) { clearTimeout(logOpenTimer); logOpenTimer = null; }
				if (!logActive) return;
				if (!logOpened && typeof w.__fssMarkWsUnavailable === 'function') w.__fssMarkWsUnavailable();
				if (logWs) {
					var s = logWs; logWs = null;
					s.onopen = s.onmessage = s.onend = s.onerror = s.onclose = null;
					try { s.close(); } catch (_) {}
				}
				logTimer = setTimeout(pollHttp, 150);
			}
			try {
				logWs = w.fssAdminSocket();
				logOpenTimer = setTimeout(function () { if (!logOpened) switchToHttp(); }, 2500);
				logWs.onopen = function () {
					logOpened = true;
					if (logOpenTimer != null) { clearTimeout(logOpenTimer); logOpenTimer = null; }
					if (!logActive || !logWs) return;
					buf = [];
					try { logWs.send('log-plugin'); } catch (_) { switchToHttp(); }
				};
				logWs.onmessage = function (ev) { if (logActive) buf.push(String(ev.data || '')); };
				logWs.onend = function () {
					if (!logActive || !logWs) return;
					applyRestartLogText(buf.join('\n'));
					buf = [];
					logTimer = setTimeout(function () {
						if (!logActive || !logWs) return;
						try { logWs.send('log-plugin'); } catch (_) { switchToHttp(); }
					}, logSawFresh ? 200 : 120);
				};
				logWs.onerror = logWs.onclose = switchToHttp;
			} catch (_) {
				if (logOpenTimer != null) { clearTimeout(logOpenTimer); logOpenTimer = null; }
				logWs = null;
				pollHttp();
			}
		} else {
			pollHttp();
		}
		return true;
	}
	function finishRestartLog(ok, note) {
		var wasOpen = logActive || (hasVueUi() && w.FssUi.isLogOpen());
		stopRestartLogPoll();
		if (!wasOpen || !hasVueUi()) return;
		readLogOnce().then(function (raw) {
			if (raw && (logSawFresh || raw !== logStale)) {
				var clean = raw.replace(/^XU6J03M6$/gm, '').trim();
				if (clean) w.FssUi.setLogText(clean);
			}
			if (note) w.FssUi.appendLogText(note);
			w.FssUi.finishLogModal({ unchanged: false, closeLabel: '关闭' });
			if (ok) w.FssUi.startLogCountdown(5);
		});
	}
	function getStatusSettings() {
		var rt = w.FssRuntime && w.FssRuntime.shellState && w.FssRuntime.shellState.statusMonitor;
		if (rt) return { bg: Boolean(rt.bg), interval: String(rt.interval || '2'), furl: String(rt.furl || ''), curl: String(rt.curl || '') };
		return {
			bg: Boolean(w.db_ss && w.db_ss.ss_basic_status_bg === '1'),
			interval: String((w.db_ss && w.db_ss.ss_basic_interval) || '2'),
			furl: String((w.db_ss && (w.db_ss.ss_basic_status_furl || w.db_ss.ss_basic_furl)) || ''),
			curl: String((w.db_ss && (w.db_ss.ss_basic_status_curl || w.db_ss.ss_basic_curl)) || '')
		};
	}
	function setStatusSettings(val) {
		if (w.FssRuntime && typeof w.FssRuntime.save_status_settings === 'function') {
			return w.FssRuntime.save_status_settings(val);
		}
		return Promise.resolve({ ok: false });
	}
	function buildNodesHost() {
		return {
			getSnapshot: function () {
				return typeof w.fssGetNodesHostSnapshot === 'function' ? w.fssGetNodesHostSnapshot() : null;
			},
			getAccountSnapshot: function () {
				return typeof w.fssGetAccountHostSnapshot === 'function' ? w.fssGetAccountHostSnapshot() : null;
			},
			getNodeEditorData: function (nodeId) {
				return typeof w.fssGetNodeEditorData === 'function' ? w.fssGetNodeEditorData(nodeId) : null;
			},
			getNodeQrData: function (nodeId) {
				return typeof w.fssGetNodeQrData === 'function' ? w.fssGetNodeQrData(nodeId) : null;
			},
			downloadNodeJson: function (raw, name) {
				if (typeof w.downloadNodeJson === 'function') w.downloadNodeJson(raw, name);
			},
			saveNode: function (payload) {
				if (typeof w.fssSaveNodeFromVue === 'function') return w.fssSaveNodeFromVue(payload);
				return Promise.resolve({ ok: false, error: '当前宿主未提供节点保存接口。' });
			},
			selectAccountNode: function (id) {
				if (typeof w.fssSelectAccountNodeFromVue === 'function') w.fssSelectAccountNodeFromVue(String(id || ''));
			},
			syncCurrentMainNode: function (id) {
				if (typeof w.fssSyncCurrentMainNodeFromVue === 'function') w.fssSyncCurrentMainNodeFromVue(String(id || ''));
			},
			selectAccountMode: function (mode) {
				if (typeof w.fssSelectAccountModeFromVue === 'function') w.fssSelectAccountModeFromVue(String(mode || '7'));
			},
			applyAccountForm: function (payload) {
				if (typeof w.fssApplyAccountFromVue === 'function') return w.fssApplyAccountFromVue(payload);
				return Promise.resolve({ ok: false, error: '当前宿主未提供帐号保存接口。' });
			},
			updateXrayBinary: function () {
				openXrayUpdateModal();
			},
			selectNode: function (id) {
				if (typeof w.select_node_card === 'function') w.select_node_card(String(id));
			},
			applySelected: function () {
				if (typeof w.save === 'function') w.save();
			},
			cancelSelection: function () {
				if (typeof w.select_default_node === 'function') w.select_default_node(1, { scroll: false });
			},
			deleteNode: function (id) {
				if (typeof w.fssDeleteNodeById === 'function') w.fssDeleteNodeById(String(id));
			},
			batchDeleteNodes: function (ids) {
				if (typeof w.fssBatchDeleteNodes === 'function') w.fssBatchDeleteNodes(ids);
			},
			saveOrder: function (ids) {
				if (typeof w.fssSaveNodeOrder === 'function') w.fssSaveNodeOrder(ids);
			},
			testSingle: function (id) {
				if (typeof w.test_latency_single === 'function') w.test_latency_single(Number(id) || id);
			},
			testGroup: function (key) {
				if (typeof w.test_latency_group === 'function') w.test_latency_group(String(key));
			},
			testAll: function () {
				if (typeof w.test_latency_now === 'function') w.test_latency_now(2);
			},
			stopTest: function () {
				if (typeof w.stop_latency_batch === 'function') w.stop_latency_batch();
			},
			clearLatency: function () {
				if (typeof w.clear_latency_cache === 'function') w.clear_latency_cache();
			},
			openLatencySettings: function () {
				if (typeof w.open_latency_sett === 'function') w.open_latency_sett();
			},
			toggleLatencyFeature: function (on) {
				if (on) {
					if (typeof w.enable_latency_feature === 'function') w.enable_latency_feature();
				} else if (typeof w.test_latency_now === 'function') {
					w.test_latency_now(0);
				}
			},
			runSubscribe: function () {
				if (typeof w.get_online_nodes === 'function') w.get_online_nodes(3);
			},
			syncSectionSubscribe: function (profileId) {
				if (typeof w.fssSyncSubscribeSection === 'function') w.fssSyncSubscribeSection(profileId ? String(profileId) : '');
				else if (typeof w.get_online_nodes === 'function') w.get_online_nodes(3);
			},
			openSubscribeTab: function () {
				if (typeof w.fssSwitchTab === 'function') w.fssSwitchTab(7);
			},
			switchToTab: function (idx) {
				if (typeof w.fssSwitchTab === 'function') return w.fssSwitchTab(idx);
				return false;
			},
			switchToNodesTab: function () {
				if (typeof w.fssSwitchTab === 'function') return w.fssSwitchTab(1);
				return false;
			},
			switchToShuntTab: function () {
				if (typeof w.fssSwitchTab === 'function') return w.fssSwitchTab(6);
				return false;
			}
		};
	}
	function buildPagesHost() {
		function h() { return w.fssPagesHostBridge || {}; }
		return {
			readJsonView: read,
			getDnsSnapshot: function () { return h().getDnsSnapshot ? h().getDnsSnapshot() : null; },
			refreshWanDns: function () { return h().refreshWanDns ? h().refreshWanDns(read) : Promise.resolve({}); },
			applyDns: function (payload) { return h().applyDns ? h().applyDns(payload) : Promise.resolve({ ok: false, message: '未就绪' }); },
			saveSmartDnsCustomPools: function (a, b, c, d2) { return h().saveSmartDnsCustomPools ? h().saveSmartDnsCustomPools(a, b, c, d2) : Promise.resolve({ ok: true }); },
			restartDnsmasq: function () { return h().restartDnsmasq ? h().restartDnsmasq() : Promise.resolve({ ok: false }); },
			startDnsTest: function (type, digOpt, digUsr, onChunk) { return h().startDnsTest ? h().startDnsTest(type, digOpt, digUsr, onChunk) : null; },
			readDnsCache: function (mode) { return h().readDnsCache ? h().readDnsCache(mode, read) : Promise.resolve({ running: false }); },
			saveDnsCache: function (mode, cfg, nc) { return h().saveDnsCache ? h().saveDnsCache(mode, cfg, nc) : Promise.resolve({ ok: false }); },
			actionDnsCache: function (mode, act, arg) { return h().actionDnsCache ? h().actionDnsCache(mode, act, arg) : Promise.resolve({ ok: false }); },
			getWblistSnapshot: function () { return h().getWblistSnapshot ? h().getWblistSnapshot() : null; },
			openWblistTab: function () { return h().openWblistTab ? h().openWblistTab() : (typeof w.fssSwitchTab === 'function' ? w.fssSwitchTab(4) : false); },
			applyWblist: function (payload) { return h().applyWblist ? h().applyWblist(payload) : Promise.resolve({ ok: false }); },
			getUpdateSnapshot: function () { return h().getUpdateSnapshot ? h().getUpdateSnapshot() : null; },
			refreshRuleSummary: function () { return h().refreshRuleSummary ? h().refreshRuleSummary(read) : Promise.resolve(null); },
			saveRuleSchedule: function (sched) { return h().saveRuleSchedule ? h().saveRuleSchedule(sched) : Promise.resolve({ ok: false }); },
			updateRulesNow: function () { return h().updateRulesNow ? h().updateRulesNow() : Promise.resolve({ ok: false }); },
			startXrayUpdate: function () { return h().startXrayUpdate ? h().startXrayUpdate() : Promise.resolve({ ok: false }); },
			loadSubscriptionProfiles: function () { return h().loadSubscriptionProfiles ? h().loadSubscriptionProfiles() : Promise.resolve([]); },
			resolveProfileAirportDnsId: function (prof) { return h().resolveProfileAirportDnsId ? h().resolveProfileAirportDnsId(prof) : ''; },
			loadAirportDns: function () { return h().loadAirportDns ? h().loadAirportDns(read) : read('airport-dns'); },
			saveSubscriptionProfile: function (p) { return h().saveSubscriptionProfile ? h().saveSubscriptionProfile(p) : Promise.resolve({ ok: false }); },
			deleteSubscriptionProfile: function (id) { return h().deleteSubscriptionProfile ? h().deleteSubscriptionProfile(id) : Promise.resolve({ ok: false }); },
			runSubscriptionTask: function (opts) { return h().runSubscriptionTask ? h().runSubscriptionTask(opts) : Promise.resolve({ ok: false }); },
			loadLog: function (view, cbs) { return h().loadLog ? h().loadLog(view, cbs) : function () {}; },
			getRuntimeLogStatus: function () { return h().getRuntimeLogStatus ? h().getRuntimeLogStatus(read) : Promise.resolve(null); },
			enableRuntimeLog: function (target, opts) { return h().enableRuntimeLog ? h().enableRuntimeLog(target, opts) : Promise.resolve({ ok: false }); },
			disableRuntimeLog: function (target) { return h().disableRuntimeLog ? h().disableRuntimeLog(target) : Promise.resolve({ ok: false }); },
			clearRuntimeLog: function (kind) { return h().clearRuntimeLog ? h().clearRuntimeLog(kind) : Promise.resolve({ ok: false }); },
			setVNodeLogMode: function (mode) { return h().setVNodeLogMode ? h().setVNodeLogMode(mode) : Promise.resolve({ ok: false }); },
			getAddonsSnapshot: function () { return h().getAddonsSnapshot ? h().getAddonsSnapshot() : null; },
			exportBackup: function (kind) { return h().exportBackup ? h().exportBackup(kind) : Promise.resolve({ ok: false }); },
			packPlugin: function () { return h().packPlugin ? h().packPlugin() : Promise.resolve({ ok: false }); },
			restoreBackupFile: function (file, kind) { return h().restoreBackupFile ? h().restoreBackupFile(file, kind) : Promise.resolve({ ok: false }); },
			resetAllConfig: function () { return h().resetAllConfig ? h().resetAllConfig() : Promise.resolve({ ok: false }); },
			saveRebootCron: function (sched) { return h().saveRebootCron ? h().saveRebootCron(sched) : Promise.resolve({ ok: false }); },
			saveAddonsUiPref: function (key, val) { return h().saveAddonsUiPref ? h().saveAddonsUiPref(key, val) : Promise.resolve({ ok: false }); },
			applyAddons: function (beh) { return h().applyAddons ? h().applyAddons(beh) : Promise.resolve({ ok: false }); },
			saveRouterProxyDomains: function (domainsText) { return h().saveRouterProxyDomains ? h().saveRouterProxyDomains(domainsText) : Promise.resolve({ ok: false, message: '宿主接口未就绪，请刷新页面后重试' }); },
			saveSniffExcludeDomains: function (domainsText) { return h().saveSniffExcludeDomains ? h().saveSniffExcludeDomains(domainsText) : Promise.resolve({ ok: false, message: '宿主接口未就绪，请刷新页面后重试' }); },
			saveLocalSocks: function (cfg) { return h().saveLocalSocks ? h().saveLocalSocks(cfg) : Promise.resolve({ ok: false, message: '宿主接口未就绪，请刷新页面后重试' }); }
		};
	}
	function ensureBridge() {
		if (bridge) return bridge;
		var app = w.FssShuntV2;
		var created = app.createFssBridge({
			skin: function () { return d.body.getAttribute('skin') || 'ASUSWRT'; },
			pageScope: check,
			prefetchKey: prefetchKey,
			getLatencies: function () { return (w.nodeLatencyStateMap && typeof w.nodeLatencyStateMap === 'object') ? w.nodeLatencyStateMap : {}; },
			getStatusSettings: getStatusSettings,
			setStatusSettings: setStatusSettings,
			nodesHost: buildNodesHost(),
			pagesHost: buildPagesHost(),
			bindEditor: function (api) { editor = api; },
			onReady: function () {
				pushLatencies();
				if (editor && typeof editor.syncNodes === 'function') editor.syncNodes();
				if (queued) { queued = false; save(); }
				if (!wsReadyOnce && visible && canUseWsMonitor()) { wsReadyOnce = true; activity(0); }
			},
			openNodeEditor: function (id) {
				openNodeModal(id);
			},
			ui: {
				showHotToast: showHotToast,
				hideHotToast: hideHotToast,
				openRestartLog: openRestartLog,
				updateRestartLogStage: updateRestartLogStage,
				finishRestartLog: finishRestartLog
			}
		});
		if (created.bridgeVersion !== 2 || created.profileSchemaVersion !== 2 || created.isMock) throw Error('配置桥版本不兼容。');
		bridge = created;
		w.FssBridge = bridge;
		return bridge;
	}
	function openNodeModal(nodeId) {
		if (owner === 'protected') return false;
		ensureAssets().then(function () {
			ensureBridge();
			if (editor && typeof editor.syncNodes === 'function') editor.syncNodes();
			if (editor && typeof editor.openNodeModal === 'function') {
				editor.openNodeModal(nodeId ? String(nodeId) : '');
			}
		}).catch(function (error) {
			notice(error.message);
		});
		return true;
	}
	function openQrModal(nodeId) {
		if (owner === 'protected' || !nodeId) return false;
		ensureAssets().then(function () {
			ensureBridge();
			if (editor && typeof editor.openQrModal === 'function') {
				editor.openQrModal(String(nodeId));
			}
		}).catch(function (error) {
			notice(error.message);
		});
		return true;
	}
	function openGlobalModal(fnName, arg1, arg2) {
		if (owner === 'protected') return false;
		ensureAssets().then(function () {
			ensureBridge();
			if (editor && typeof editor[fnName] === 'function') {
				editor[fnName](arg1, arg2);
			}
		}).catch(function (error) {
			notice(error.message);
		});
		return true;
	}
	function openXrayUpdateModal() { return openGlobalModal('openXrayUpdateModal'); }
	function openDnsCacheModal(mode) { return openGlobalModal('openDnsCacheModal', mode === 'smartdns' ? 'smartdns' : 'chinadns'); }
	function openRulesDetailModal(kind, summary) { return openGlobalModal('openRulesDetailModal', kind === 'ip' ? 'ip' : 'site', summary || null); }
	function openSubLogModal(opts) { return openGlobalModal('openSubLogModal', opts || {}); }
	function patchSubLogModal(patch) { if (editor && typeof editor.patchSubLogModal === 'function') editor.patchSubLogModal(patch || {}); }
	function bumpPagesRefresh() { if (editor && typeof editor.bumpPagesRefresh === 'function') editor.bumpPagesRefresh(); }
	function inspect() {
		owner = 'checking';
		return read('shunt-host').then(function (result) {
			if (typeof result.uptimeSeconds === 'number') {
				w.__FSS_HOST_UPTIME__ = { seconds: result.uptimeSeconds, at: Date.now() };
				if (w.FssRuntime && typeof w.FssRuntime.syncUptimeSeconds === 'function') {
					w.FssRuntime.syncUptimeSeconds(result.uptimeSeconds);
				}
			}
			if (result && typeof result.runtimeState === 'string') {
				w.__FSS_HOST_RUNTIME__ = {
					runtimeState: result.runtimeState,
					suspendCode: String(result.suspendCode || ''),
					suspendReason: String(result.suspendReason || ''),
					suspendSince: Number(result.suspendSince || 0),
					uptimeSeconds: typeof result.uptimeSeconds === 'number' ? result.uptimeSeconds : -1,
					at: Date.now(),
				};
				if (w.FssRuntime && typeof w.FssRuntime.syncHostRuntimeState === 'function') {
					w.FssRuntime.syncHostRuntimeState(w.__FSS_HOST_RUNTIME__);
				}
			}
			if (result.bridgeVersion !== 2 || result.profileSchemaVersion !== 2 || result.revision !== revision ||
				result.mode !== 'managed') throw Error('分流档案或接口版本无法核实，当前只读。请检查插件版本。');
			owner = result.mode;
		}).catch(function (error) {
			owner = 'protected';
			notice(error.message);
		});
	}
	function tab(index) {
		currentTab = index;
		visible = (index === 0 || index === 1 || index === 6);
		if (!appShellMounted) return;
		if (index === 0 || index === 1) syncNodes(true);
		if (index === 6 && shuntStale) scheduleSilentReload(0);
		if (index === 3 || index === 4 || index === 7 || index === 9 || index === 10) bumpPagesRefresh();
		if (visible) {
			pushLatencies();
			if (owner === 'protected') inspect();
		}
		activity();
	}
	function save() {
		if (!ready()) return refuse();
		if (currentTab !== 6) {
			if (editor && (editor.pending() || (editor.unsaved && editor.unsaved()))) {
				notice('请先暂存高级分流的修改，或等待上次操作完成。');
				return true;
			}
			return false;
		}
		if (!editor) { queued = true; notice('正在加载高级分流，完成后将应用更改。'); return true; }
		try { check(); notice(''); if (editor.apply) editor.apply(); else editor.preview(); } catch (e) { notice(e.message); }
		return true;
	}
	var removing = false;
	function showReferences(result) {
		var hits = result && result.report && result.report.hits;
		if (!result || !result.ok || !Array.isArray(hits)) throw Error('未能核实引用，请刷新重试。');
		if (!hits.length && result.inUse === false) return false;
		var running = hits.filter(function (r) { return r.side === 'applied'; }).length;
		var asleep = hits.filter(function (r) { return !r.active; }).length;
		var chain = hits.filter(function (r) { return /^chain_/.test(r.field); }).length;
		var first = hits.find(function (r) { return r.side === 'saved' && r.cardId !== '__main__'; }) || hits[0];
		var desc = '仍有引用，已取消删除。运行版 ' + running + ' 处';
		if (result.report.separate) desc += '，草稿 ' + (hits.length - running) + ' 处';
		if (asleep) desc += '，其中暂停或休眠 ' + asleep + ' 处';
		if (chain) desc += '，链式引用 ' + chain + ' 处';
		if (first && first.cardId !== '__main__') {
			if (currentTab !== 6 && typeof w.fssSwitchTab === 'function') w.fssSwitchTab(6);
			if (editor && editor.locate) editor.locate(first);
		}
		notice(desc + '。请先调整相应规则。');
		return true;
	}
	function remove(kind, id, key, done, onFail) {
		function abort(reason) {
			removing = false;
			if (reason) notice(reason);
			if (typeof onFail === 'function') { try { onFail(reason || ''); } catch (_) {} }
			return true;
		}
		if (owner !== 'managed' || removing) { refuse(); return abort(''); }
		if (editor && (editor.pending() || (editor.unsaved && editor.unsaved()))) {
			return abort('请先暂存或放弃编辑中的更改。');
		}
		if (!/^[A-Za-z0-9_.-]{1,128}$/.test(id) || (kind === 'node' && !/^[1-9]\d*$/.test(id))) {
			return abort('编号无效，请刷新页面。');
		}
		removing = true;
		function failed(reason) {
			return abort(reason || '删除未确认。请检查节点身份、主备和链式引用并刷新。');
		}
		function runDeleteRpc() {
			if (kind !== 'node') { refuse(); abort(''); return; }
			if (!key || !/^[A-Za-z0-9_.-]{1,128}$/.test(key)) { failed('节点身份缺失，请刷新后核实。'); return; }
			var rpc = 1 + Math.floor(Math.random() * 99999999);
			w.fssAdminControl(rpc, ['shunt-delete', id, key], {}, function (reply) {
				if (String(reply.result) !== String(rpc)) return failed();
				removing = false;
				invalidatePrefetch({ delayMs: 240 });
				done();
			}, failed);
		}
		var pluginEnabled = !!(w.FssRuntime && w.FssRuntime.shellState
			? w.FssRuntime.shellState.enabled
			: (w.db_ss && w.db_ss.ss_basic_enable === '1'));
		if (!pluginEnabled && kind === 'node') {
			runDeleteRpc();
			return true;
		}
		read('shunt-' + kind + '-refs ' + id).then(function (result) {
			if (showReferences(result)) { abort(''); return; }
			runDeleteRpc();
		}).catch(function (err) { failed(err.message); });
		return true;
	}
	function init() {
		if (requested) return;
		requested = true;
		d.addEventListener('visibilitychange', activity);
		var tries = 0;
		function startInspect() {
			if (w.ws_probe_pending) {
				if (w.__fssWsProbePromise && typeof w.__fssWsProbePromise.then === 'function') {
					w.__fssWsProbePromise.then(inspect);
					return;
				}
				if (tries < 15) {
					tries++;
					setTimeout(startInspect, 80);
					return;
				}
			}
			inspect();
		}
		var appRoot = el('fss_app_v2');
		if (!appRoot) return;
		function mountNow() {
			if (w.FssShuntV2 && typeof w.FssShuntV2.initRuntime === 'function') {
				w.FssShuntV2.initRuntime();
			}
			var b = ensureBridge();
			if (w.FssShuntV2 && typeof w.FssShuntV2.mountAppShell === 'function') {
				w.FssShuntV2.mountAppShell(appRoot, b);
				appShellMounted = true;
				active = true;
				var initTab = (w.FssShuntV2.shellState && typeof w.FssShuntV2.shellState.activeTab === 'number') ? w.FssShuntV2.shellState.activeTab : 0;
				currentTab = initTab;
				visible = (initTab === 0 || initTab === 1 || initTab === 6);
				activity();
			}
			startInspect();
		}
		function showBootError(err) {
			appRoot.innerHTML = '<div style="padding:18px;margin:12px;border:1px solid #ef4444;border-radius:6px;background:rgba(239,68,68,.12);color:#fecaca;font-size:13px;line-height:1.6;">'
				+ '<strong>fancyss 界面资源加载失败</strong><br>' + escHtml((err && err.message) || '请刷新浏览器缓存或重新安装插件。') + '</div>';
		}
		// Synchronous fast path when <head> preloaded shunt-v2.css + shunt-v2.js?v=...
		if (bundleApiValid(w.FssShuntV2) && cssMatches(w.FssShuntV2)) {
			assetsReady = true;
			try { mountNow(); } catch (err) { showBootError(err); }
			return;
		}
		ensureAssets().then(mountNow).catch(showBootError);
	}
	w.fssShuntPage = {
		init: init,
		tab: tab,
		save: save,
		remove: remove,
		refuse: refuse,
		ready: ready,
		readJsonView: read,
		invalidate: invalidatePrefetch,
		syncNodes: syncNodes,
		openNodeModal: openNodeModal,
		openQrModal: openQrModal,
		openXrayUpdateModal: openXrayUpdateModal,
		openDnsCacheModal: openDnsCacheModal,
		openRulesDetailModal: openRulesDetailModal,
		openSubLogModal: openSubLogModal,
		patchSubLogModal: patchSubLogModal,
		bumpPagesRefresh: bumpPagesRefresh,
		getVirtualMainFallbackNodeId: function () {
			return editor && typeof editor.getVirtualMainFallbackNodeId === 'function'
				? String(editor.getVirtualMainFallbackNodeId() || '')
				: '';
		}
	};
})(window, document);
