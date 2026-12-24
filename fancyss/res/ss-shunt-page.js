// The ASP owns navigation and the only save decision. The profile editor
// owns the draft, the immutable preview and its eventual receipt.
(function (w, d) {
	'use strict';
	var revision = 's06.1', owner = 'checking', editor, bridge, loading, assetLoading, assetsReady = false;
	var active = false, appShellMounted = false, accountMounted = false, shuntMounted = false, groupsMounted = false, nodesMounted = false, dnsMounted = false, wblistMounted = false, updateMounted = false, addonsMounted = false, logsMounted = false, nodeModalMounted = false, visible = false, currentTab = -1, timer, idleTimer = null, nodesSyncTimer = null, generation = 0, polling = false;
	var monitorWs = null, wsReadyOnce = false;
	var queued = false;
	var touched = {}, initial = {}, requested = false;
	function el(id) { return d.getElementById(id); }
	function showLegacyAccountFallback() {
		var wrap = el('fss_legacy_account_wrap');
		if (wrap && wrap.style.display === 'none') {
			wrap.style.display = '';
		}
		if (currentTab === 0) {
			var ab = el('apply_button');
			if (ab) ab.style.display = '';
		}
	}
	function showLegacyNodesFallback() {
		var wrap = el('fss_legacy_nodes_wrap');
		if (wrap && wrap.style.display === 'none') {
			wrap.style.display = '';
			if (typeof w.refresh_html === 'function') {
				try { w.refresh_html(); } catch (_) {}
			}
		}
	}
	function showLegacyTabFallback(wrapId, showApply, isLogs) {
		var wrap = el(wrapId);
		if (wrap && wrap.style.display === 'none') wrap.style.display = '';
		if (showApply) {
			var ab = el('apply_button');
			if (ab) ab.style.display = '';
		}
		if (isLogs && typeof w.show_log_switch_panel === 'function') {
			try { w.show_log_switch_panel(); if (typeof w.get_log === 'function') w.get_log(); } catch (_) {}
		}
	}
	function notice(text) {
		var shownInDom = false;
		['fss_account_message', 'fss_shunt_message', 'fss_groups_message', 'fss_nodes_message', 'fss_dns_message', 'fss_wblist_message', 'fss_update_message', 'fss_addons_message', 'fss_logs_message'].forEach(function (id) {
			var box = el(id);
			if (box) { box.textContent = text; box.style.display = text ? '' : 'none'; shownInDom = true; }
		});
		if (text) {
			if (w.FssUi && typeof w.FssUi.msg === 'function') {
				w.FssUi.msg(text, { tone: 'warn', duration: 4200 });
			} else if (!shownInDom && !visible && currentTab !== 0 && currentTab !== 1 && currentTab !== 3 && currentTab !== 4 && currentTab !== 7 && currentTab !== 9 && currentTab !== 10 && w.layer) {
				w.layer.msg(text);
			}
		}
	}
	function readHttp(view) {
		return new Promise(function (resolve, reject) {
			w.fssAdminRead(view, {timeout:12000, silentAuth:true,
				success:function (raw) {
					try { resolve(JSON.parse(raw)); } catch (_) { reject(Error('管理接口返回内容无效。')); }
				}, error:function () { reject(Error('无法确认管理会话或组件版本，请刷新页面并检查登录状态。')); }
			});
		});
	}
	function readWs(view) {
		return new Promise(function (resolve, reject) {
			var sock, done = false, buf = [];
			var alarm = setTimeout(function () { finish(Error('ws_timeout')); }, 8000);
			function finish(err, val) {
				if (done) return;
				done = true;
				clearTimeout(alarm);
				if (sock) {
					sock.onopen = sock.onmessage = sock.onend = sock.onerror = sock.onclose = null;
					try { sock.close(); } catch (_) {}
				}
				if (err) reject(err); else resolve(val);
			}
			try { sock = w.fssAdminSocket(); } catch (e) { finish(e); return; }
			sock.onopen = function () {
				try { sock.send(view); } catch (e) { finish(e); }
			};
			sock.onmessage = function (ev) {
				var chunk = String(ev.data == null ? '' : ev.data);
				buf.push(chunk);
				if (buf.length === 1) {
					var trimmed = chunk.trim();
					if (trimmed && ((trimmed[0] === '{' && trimmed[trimmed.length - 1] === '}') || (trimmed[0] === '[' && trimmed[trimmed.length - 1] === ']'))) {
						try {
							finish(null, JSON.parse(trimmed));
						} catch (_) {}
					}
				}
			};
			sock.onend = function () {
				if (!buf.length) { finish(Error('ws_empty')); return; }
				try {
					finish(null, JSON.parse(buf.join('')));
				} catch (_) {
					try {
						finish(null, JSON.parse(buf.join('\n')));
					} catch (_) {
						finish(Error('ws_invalid_json'));
					}
				}
			};
			sock.onerror = sock.onclose = function () { finish(Error('ws_closed')); };
		});
	}
	function read(view) {
		if (canUseWsMonitor()) {
			return readWs(view).catch(function () { return readHttp(view); });
		}
		return readHttp(view);
	}
	function value(input) {
		return input.type === 'checkbox' || input.type === 'radio' ? input.checked : input.value;
	}
	function watched(input) {
		return input && /^(ss_basic_|ssconf_basic_node$|ss_wan_|ss_failover_|ss_reboot_)/.test(input.id) &&
			!/^(button|submit|reset)$/.test(input.type) && !input.closest('#tablet_6') && !input.closest('#fss_groups_v2') && !input.closest('#fss_nodes_v2') && !input.closest('#fss_account_v2') && !input.closest('#fss_dns_v2') && !input.closest('#fss_wblist_v2') && !input.closest('#fss_update_v2') && !input.closest('#fss_addons_v2') && !input.closest('#fss_logs_v2') && !input.closest('.fss-modal-portal');
	}
	function changed() {
		return Object.keys(touched).some(function (id) {
			return !el(id) || initial[id] !== value(el(id));
		});
	}
	function invalidatePrefetch() {
		if (bridge && typeof bridge.clearPrefetch === 'function') bridge.clearPrefetch();
	}
	function track(event) {
		var field = event.target;
		if (!watched(field) || !event.isTrusted) return;
		touched[field.id] = true;
		generation++;
		invalidatePrefetch();
	}
	function scope() {
		var rt = w.FssRuntime && w.FssRuntime.shellState ? w.FssRuntime.shellState : null;
		var db = w.db_ss || {};
		var fallback = {
			ss_basic_mode: rt ? String(rt.mode || '') : (db.ss_basic_mode != null ? String(db.ss_basic_mode) : null),
			ssconf_basic_node: rt ? String(rt.selectedNodeId || '') : (db.ssconf_basic_node != null ? String(db.ssconf_basic_node) : null),
			ss_basic_proxy_ipv6: rt ? !!rt.proxyIpv6 : (db.ss_basic_proxy_ipv6 != null ? db.ss_basic_proxy_ipv6 === '1' : null),
			ss_basic_enable: rt ? !!rt.enabled : (db.ss_basic_enable != null ? db.ss_basic_enable === '1' : null)
		};
		return JSON.stringify(['ss_basic_mode','ssconf_basic_node','ss_basic_proxy_ipv6','ss_basic_enable'].map(function (id) {
			return el(id) ? value(el(id)) : fallback[id];
		}).concat([generation]));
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
		if (changed()) throw Error('其他标签页有尚未提交的更改。请先还原这些更改并重新预览，未写入任何设置。');
		return scope();
	}
	function ready(){ return owner === 'managed'; }
	function refuse(){
		notice('分流档案不可用，请检查插件安装或重新加载。');
		return true;
	}
	function asset(tag, path) {
		return new Promise(function (resolve, reject) {
			var item = d.createElement(tag), done=false;
			var alarm=setTimeout(function () { end(false); },15000);
			function end(ok) {
				if (done) return;
				clearTimeout(alarm); done=true;
				if (ok) resolve();
				else { item.remove(); reject(Error('高级分流资源未加载，请检查插件安装并刷新缓存。')); }
			}
			item.onload=function () { end(true); };
			item.onerror=function () { end(false); };
			if(tag==='link'){item.rel='stylesheet';item.href=path;} else item.src=path;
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
	function canUseWsMonitor() {
		return typeof w.is_ws_available === 'function' && w.is_ws_available() && typeof w.fssAdminSocket === 'function';
	}
	function startMonitorWs() {
		if (!active || !visible || d.hidden || !editor || monitorWs) return false;
		if (!canUseWsMonitor()) return false;
		var sock;
		try { sock = w.fssAdminSocket(); } catch (_) { return false; }
		monitorWs = sock;
		sock.onopen = function () {
			if (monitorWs !== sock || !visible || d.hidden) { stopMonitorWs(); return; }
			try { sock.send('shunt-monitor'); } catch (_) { stopMonitorWs(); poll(); }
		};
		sock.onmessage = function (ev) {
			if (monitorWs !== sock || !editor) return;
			try {
				var data = JSON.parse(String(ev.data || ''));
				editor.stats(visible && !d.hidden ? data : {paused:true});
				pushLatencies();
			} catch (_) {
				editor.stats({error:true});
			}
		};
		sock.onerror = sock.onclose = function () {
			if (monitorWs !== sock) return;
			monitorWs = null;
			if (active && visible && !d.hidden) {
				clearTimeout(timer);
				timer = setTimeout(poll, 5000);
			}
		};
		return true;
	}
	function poll() {
		clearTimeout(timer);
		if (!active || !visible || d.hidden || polling || !editor) return;
		if (startMonitorWs()) return;
		polling = true;
		read('shunt-monitor').then(function(data) {
			editor.stats(visible && !d.hidden ? data : {paused:true});
			pushLatencies();
		},function(){ editor.stats({error:true}); }).then(function(){
			polling=false;
			if(visible && !d.hidden) timer=setTimeout(poll,5000);
		});
	}
	function activity(delayMs) {
		clearTimeout(timer);
		if (!visible || d.hidden) { stopMonitorWs(); if(editor)editor.stats({paused:true}); return; }
		if (monitorWs) return;
		if (typeof delayMs === 'number' && delayMs >= 0) { timer = setTimeout(poll, delayMs); return; }
		poll();
	}
	function cssMatches(app) {
		if (!w.getComputedStyle) return true;
		var root = el('fss_app_v2') || el('fss_shunt_v2') || el('fss_groups_v2') || el('fss_nodes_v2') || el('fss_account_v2') || el('fss_dns_v2') || el('fss_wblist_v2') || el('fss_update_v2') || el('fss_addons_v2') || el('fss_logs_v2');
		if (!root) return true;
		var cs = w.getComputedStyle(root);
		if (cs.getPropertyValue('--fss-page-revision').trim() !== revision) return false;
		var fp = app && typeof app.cssFingerprint === 'string' ? app.cssFingerprint.trim() : '';
		if (fp && fp !== '__FSS_CSS_FINGERPRINT__' && cs.getPropertyValue('--fss-css-fingerprint').trim() !== fp) return false;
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
		if (assetLoading) return assetLoading;
		assetLoading = Promise.all([
			asset('link', '/res/app/shunt-v2.css'),
			asset('script', '/res/app/shunt-v2.js?v=3.7.0')
		]).then(function () {
			var app = w.FssShuntV2;
			if (!app || app.bridgeCompatibility !== 2 || app.pageRevision !== revision ||
				typeof app.createFssBridge !== 'function' || typeof w.fssAdminProfileGrant !== 'function') {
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
	var hotToast = null, hotToastStartedAt = 0, hotToastHtml = '', hotToastStepEl = null;
	function hasVueUi() {
		return !!(w.FssUi && typeof w.FssUi.showHotToast === 'function');
	}
	function hideHotToast() {
		if (hasVueUi()) { try { w.FssUi.hideHotToast(); } catch (_) {} }
		if (hotToast != null && w.layer) { try { w.layer.close(hotToast); } catch (_) {} }
		hotToast = null; hotToastHtml = ''; hotToastStepEl = null;
	}
	function showHotToast(opts) {
		if (!opts) return;
		if (hasVueUi()) {
			w.FssUi.showHotToast({
				running: !!opts.running,
				title: String(opts.title || (opts.running ? '正在热更新高级分流' : '高级分流已热更新')),
				step: String(opts.step || ''),
				detail: String(opts.detail || '')
			});
			return;
		}
		if (!w.layer) return;
		var running = !!opts.running;
		var title = String(opts.title || (running ? '正在热更新高级分流' : '高级分流已热更新'));
		var step = String(opts.step || '');
		var detail = String(opts.detail || '');
		if (running && hotToast == null) hotToastStartedAt = (w.performance && w.performance.now) ? w.performance.now() : Date.now();
		if (!hotToastStartedAt) hotToastStartedAt = (w.performance && w.performance.now) ? w.performance.now() : Date.now();
		var html = '<div class="fss-notice" role="status"><span class="fss-notice-icon ' +
			(running ? 'is-busy' : 'is-done') + '" aria-hidden="true"></span><div class="fss-notice-body">' +
			'<div class="fss-notice-heading"><div class="fss-notice-title">' + escHtml(title) +
			'</div><span class="fss-notice-elapsed" role="timer" aria-live="off" title="本次操作用时">0 秒</span></div>';
		if (running) html += '<div class="fss-notice-detail fss-notice-step"></div>';
		else if (detail) html += '<div class="fss-notice-detail">' + escHtml(detail) + '</div>';
		html += '</div></div>';
		if (html === hotToastHtml && hotToast != null) {
			if (hotToastStepEl && hotToastStepEl.textContent !== step) hotToastStepEl.textContent = step;
			return;
		}
		hotToastHtml = html;
		if (hotToast != null) { try { w.layer.close(hotToast); } catch (_) {} hotToast = null; }
		var clockTimer = null;
		hotToast = w.layer.msg(html, {
			skin: 'fss-apply-toast', icon: -1, maxWidth: 0, time: running ? 0 : 4000,
			shade: [1, running ? 'rgba(11,18,25,.22)' : 'rgba(11,18,25,.10)'],
			success: function (layero, index) {
				var shade = el('layui-layer-shade' + index);
				if (shade) shade.classList.add(running ? 'fss-notice-shade-busy' : 'fss-notice-shade-done');
				var clock = layero[0] && layero[0].querySelector('.fss-notice-elapsed');
				function updateClock() {
					if (!clock) return;
					var now = (w.performance && w.performance.now) ? w.performance.now() : Date.now();
					var seconds = Math.max(0, Math.floor((now - hotToastStartedAt) / 1000));
					clock.textContent = !running && seconds === 0 ? '<1 秒' : seconds + ' 秒';
				}
				updateClock();
				hotToastStepEl = layero[0] && layero[0].querySelector('.fss-notice-step');
				if (hotToastStepEl) hotToastStepEl.textContent = step;
				if (running) clockTimer = setInterval(updateClock, 1000);
			},
			end: function () {
				if (clockTimer != null) clearInterval(clockTimer);
				if (!running) { hotToast = null; hotToastHtml = ''; hotToastStepEl = null; hotToastStartedAt = 0; }
			}
		});
	}
	var logWs = null, logTimer = null, logCloseTimer = null, logActive = false, logStale = null, logSawFresh = false, logOpenedAt = 0;
	function readLogOnce() {
		return new Promise(function (resolve) {
			if (canUseWsMonitor()) {
				var s, lines = [], done = false;
				var t = setTimeout(function () { end(null); }, 4000);
				function end(text) {
					if (done) return;
					done = true; clearTimeout(t);
					if (s) { s.onopen = s.onmessage = s.onend = s.onerror = s.onclose = null; try { s.close(); } catch (_) {} }
					if (text !== null) resolve(text);
					else w.fssAdminRead('log-plugin', { timeout: 5000, silentAuth: true, success: resolve, error: function () { resolve(''); } });
				}
				try { s = w.fssAdminSocket(); } catch (_) { end(null); return; }
				s.onopen = function () { try { s.send('log-plugin'); } catch (_) { end(null); } };
				s.onmessage = function (ev) { lines.push(String(ev.data || '')); };
				s.onend = function () { end(lines.join('\n')); };
				s.onerror = s.onclose = function () { end(lines.length ? lines.join('\n') : null); };
				return;
			}
			w.fssAdminRead('log-plugin', { timeout: 5000, silentAuth: true, success: resolve, error: function () { resolve(''); } });
		});
	}
	function applyRestartLogText(raw) {
		if (!raw) return false;
		var useVue = hasVueUi();
		var area = useVue ? null : el('log_content3');
		if (!useVue && !area) return false;
		if (!logSawFresh) {
			if (logStale === null && raw.indexOf('XU6J03M6') !== -1 && (Date.now() - logOpenedAt) < 1500) {
				logStale = raw;
				return false;
			}
			if (logStale !== null && raw === logStale) return false;
			logSawFresh = true;
			logStale = null;
		}
		var clean = raw.replace(/^XU6J03M6$/gm, '').trim();
		if (clean) {
			if (useVue) {
				w.FssUi.setLogText(clean);
			} else {
				area.value = clean;
				area.scrollTop = area.scrollHeight;
			}
		}
		return true;
	}
	function stopRestartLogPoll() {
		logActive = false;
		if (logTimer != null) { clearTimeout(logTimer); logTimer = null; }
		if (logCloseTimer != null) { clearTimeout(logCloseTimer); logCloseTimer = null; }
		if (logWs) {
			var s = logWs; logWs = null;
			s.onopen = s.onmessage = s.onend = s.onerror = s.onclose = null;
			try { s.close(); } catch (_) {}
		}
	}
	function closeRestartLogOverlay() {
		if (logCloseTimer != null) { clearTimeout(logCloseTimer); logCloseTimer = null; }
		if (hasVueUi() && typeof w.FssUi.closeLogModal === 'function') {
			w.FssUi.closeLogModal();
			return;
		}
		var bar = el('LoadingBar');
		if (bar) bar.style.visibility = 'hidden';
		var html = d.getElementsByTagName('html')[0];
		if (html) html.style.overflow = '';
		var okInput = el('ok_button1');
		if (okInput && typeof w.hideSSLoadingBar === 'function') okInput.onclick = w.hideSSLoadingBar;
	}
	function openRestartLog(mode) {
		hideHotToast();
		stopRestartLogPoll();
		var useVue = hasVueUi();
		if (!useVue && (typeof w.showSSLoadingBar !== 'function' || !el('log_content3'))) return false;
		logActive = true; logStale = null; logSawFresh = false; logOpenedAt = Date.now();
		if (w.db_ss) w.db_ss.ss_basic_action = String(mode) === '7' ? '28' : String(mode || '2');
		if (useVue) {
			w.FssUi.openLogModal({
				title: '应用高级分流配置',
				subtitle: '需要受控重启服务，请耐心等待执行完成…',
				text: '正在应用高级分流配置（需要受控重启服务）…',
				running: true,
				canRestart: false
			});
		} else {
			w.showSSLoadingBar();
			var okBtn = el('ok_button'), restartBtn = el('ss_apply_restart'), area = el('log_content3');
			if (okBtn) okBtn.style.display = 'none';
			if (restartBtn) restartBtn.style.display = 'none';
			area.value = '正在应用高级分流配置（需要受控重启服务）…';
		}
		function pollHttp() {
			if (!logActive) return;
			w.fssAdminRead('log-plugin', {
				timeout: 5000, silentAuth: true,
				success: function (raw) {
					if (!logActive) return;
					applyRestartLogText(raw);
					logTimer = setTimeout(pollHttp, 300);
				},
				error: function () { if (logActive) logTimer = setTimeout(pollHttp, 500); }
			});
		}
		if (canUseWsMonitor()) {
			var buf = [];
			try {
				logWs = w.fssAdminSocket();
				logWs.onopen = function () {
					if (!logActive || !logWs) return;
					buf = [];
					try { logWs.send('log-plugin'); } catch (_) { stopRestartLogPoll(); logActive = true; pollHttp(); }
				};
				logWs.onmessage = function (ev) { if (logActive) buf.push(String(ev.data || '')); };
				logWs.onend = function () {
					if (!logActive || !logWs) return;
					applyRestartLogText(buf.join('\n'));
					buf = [];
					logTimer = setTimeout(function () {
						if (!logActive || !logWs) return;
						try { logWs.send('log-plugin'); } catch (_) { pollHttp(); }
					}, 250);
				};
				logWs.onerror = logWs.onclose = function () {
					if (!logActive) return;
					logWs = null;
					logTimer = setTimeout(pollHttp, 300);
				};
			} catch (_) {
				logWs = null;
				pollHttp();
			}
		} else {
			pollHttp();
		}
		return true;
	}
	function finishRestartLog(ok, note) {
		var useVue = hasVueUi();
		var wasOpen = logActive || (useVue ? w.FssUi.isLogOpen() : (el('LoadingBar') && el('LoadingBar').style.visibility === 'visible'));
		stopRestartLogPoll();
		if (!wasOpen || (!useVue && !el('log_content3'))) return;
		readLogOnce().then(function (raw) {
			if (useVue) {
				if (raw && (logSawFresh || raw !== logStale)) {
					var clean = raw.replace(/^XU6J03M6$/gm, '').trim();
					if (clean) w.FssUi.setLogText(clean);
				}
				if (note) w.FssUi.appendLogText(note);
				w.FssUi.finishLogModal({ unchanged: false, closeLabel: '关闭' });
				if (ok) w.FssUi.startLogCountdown(5);
				return;
			}
			var area = el('log_content3');
			if (area) {
				if (raw && (logSawFresh || raw !== logStale)) {
					var clean = raw.replace(/^XU6J03M6$/gm, '').trim();
					if (clean) area.value = clean;
				}
				if (note) area.value = (area.value ? area.value + '\n' : '') + note;
				area.scrollTop = area.scrollHeight;
			}
			var okBtn = el('ok_button'), okInput = el('ok_button1'), restartBtn = el('ss_apply_restart');
			if (restartBtn) restartBtn.style.display = 'none';
			if (okBtn) okBtn.style.display = '';
			if (okInput) {
				okInput.onclick = closeRestartLogOverlay;
				if (ok) {
					var left = 5;
					(function tick() {
						if (!el('LoadingBar') || el('LoadingBar').style.visibility !== 'visible') {
							closeRestartLogOverlay();
							return;
						}
						if (left <= 0) { closeRestartLogOverlay(); return; }
						okInput.value = '自动关闭（' + left + '）';
						left--;
						logCloseTimer = setTimeout(tick, 1000);
					})();
				} else {
					okInput.value = '关闭';
				}
			}
		});
	}
	function getLegacyFailover() {
		var db = w.db_ss || {};
		if (String(db.ss_failover_enable || '') !== '1') return null;
		var sub = String(db.ss_failover_s4_2 || '1');
		return {
			enabled: true,
			backupId: String(db.ss_failover_s4_3 || ''),
			strategy: sub === '3' ? 'lowest_ping' : 'failover'
		};
	}
	function getStatusInterval() {
		var field = el('ss_basic_interval');
		if (field && field.value) return String(field.value);
		return String((w.db_ss && w.db_ss.ss_basic_interval) || '2');
	}
	function setStatusInterval(val) {
		var field = el('ss_basic_interval');
		if (field) field.value = String(val || '2');
		if (w.db_ss) w.db_ss.ss_basic_interval = String(val || '2');
		if (typeof w.save_failover === 'function') {
			try { w.save_failover(); } catch (_) {}
		}
	}
	function openStatusLog(kind) {
		if (typeof w.lookup_status_log === 'function') w.lookup_status_log(kind === 2 ? 2 : 1);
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
			selectAccountMode: function (mode) {
				if (typeof w.fssSelectAccountModeFromVue === 'function') w.fssSelectAccountModeFromVue(String(mode || '7'));
			},
			applyAccountForm: function (payload) {
				if (typeof w.fssApplyAccountFromVue === 'function') return w.fssApplyAccountFromVue(payload);
				return Promise.resolve({ ok: false, error: '当前宿主未提供帐号保存接口。' });
			},
			updateXrayBinary: function () {
				if (!openXrayUpdateModal() && typeof w.xray_binary_update === 'function') w.xray_binary_update(2);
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
			addNode: function () {
				if (typeof w.Add_profile === 'function') w.Add_profile();
			},
			editNode: function (id) {
				if (typeof w.open_node_card_editor === 'function') w.open_node_card_editor(String(id));
			},
			openQr: function (id) {
				if (typeof w.open_node_card_qrcode === 'function') w.open_node_card_qrcode(String(id));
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
				else if (w.jQuery) w.jQuery('.show-btn7').trigger('click');
			},
			switchToNodesTab: function () {
				if (typeof w.fssSwitchTab === 'function') w.fssSwitchTab(1);
				else if (w.jQuery) w.jQuery('.show-btn1').trigger('click');
			},
			switchToGroupsTab: function () {
				if (typeof w.fssSwitchTab === 'function') w.fssSwitchTab(1);
				else if (w.jQuery) w.jQuery('.show-btn1').trigger('click');
			},
			switchToShuntTab: function () {
				if (typeof w.fssSwitchTab === 'function') w.fssSwitchTab(6);
				else if (w.jQuery) w.jQuery('.show-btn6').trigger('click');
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
			applyWblist: function (payload) { return h().applyWblist ? h().applyWblist(payload) : Promise.resolve({ ok: false }); },
			getUpdateSnapshot: function () { return h().getUpdateSnapshot ? h().getUpdateSnapshot() : null; },
			refreshRuleSummary: function () { return h().refreshRuleSummary ? h().refreshRuleSummary(read) : Promise.resolve(null); },
			saveRuleSchedule: function (sched) { return h().saveRuleSchedule ? h().saveRuleSchedule(sched) : Promise.resolve({ ok: false }); },
			updateRulesNow: function () { return h().updateRulesNow ? h().updateRulesNow() : Promise.resolve({ ok: false }); },
			startXrayUpdate: function () { return h().startXrayUpdate ? h().startXrayUpdate() : Promise.resolve({ ok: false }); },
			loadSubscriptionProfiles: function () { return h().loadSubscriptionProfiles ? h().loadSubscriptionProfiles() : Promise.resolve([]); },
			saveSubscriptionProfile: function (p) { return h().saveSubscriptionProfile ? h().saveSubscriptionProfile(p) : Promise.resolve({ ok: false }); },
			deleteSubscriptionProfile: function (id) { return h().deleteSubscriptionProfile ? h().deleteSubscriptionProfile(id) : Promise.resolve({ ok: false }); },
			runSubscriptionTask: function (opts) { return h().runSubscriptionTask ? h().runSubscriptionTask(opts) : Promise.resolve({ ok: false }); },
			loadLog: function (view, cbs) { return h().loadLog ? h().loadLog(view, cbs) : function () {}; },
			getAddonsSnapshot: function () { return h().getAddonsSnapshot ? h().getAddonsSnapshot() : null; },
			exportBackup: function (kind) { return h().exportBackup ? h().exportBackup(kind) : Promise.resolve({ ok: false }); },
			packPlugin: function () { return h().packPlugin ? h().packPlugin() : Promise.resolve({ ok: false }); },
			restoreBackupFile: function (file, kind) { return h().restoreBackupFile ? h().restoreBackupFile(file, kind) : Promise.resolve({ ok: false }); },
			resetAllConfig: function () { return h().resetAllConfig ? h().resetAllConfig() : Promise.resolve({ ok: false }); },
			saveRebootCron: function (sched) { return h().saveRebootCron ? h().saveRebootCron(sched) : Promise.resolve({ ok: false }); },
			saveAddonsUiPref: function (key, val) { return h().saveAddonsUiPref ? h().saveAddonsUiPref(key, val) : Promise.resolve({ ok: false }); },
			applyAddons: function (beh) { return h().applyAddons ? h().applyAddons(beh) : Promise.resolve({ ok: false }); }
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
			getLegacyFailover: getLegacyFailover,
			getStatusInterval: getStatusInterval,
			setStatusInterval: setStatusInterval,
			openStatusLog: openStatusLog,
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
				if (!openNodeModal(id) && w.open_node_card_editor) w.open_node_card_editor(id);
			},
			ui: {
				showHotToast: showHotToast,
				hideHotToast: hideHotToast,
				openRestartLog: openRestartLog,
				finishRestartLog: finishRestartLog
			}
		});
		if (created.bridgeVersion !== 2 || created.profileSchemaVersion !== 2 || created.isMock) throw Error('配置桥版本不兼容。');
		bridge = created;
		w.FssBridge = bridge;
		return bridge;
	}
	function warmPrefetch() {
		if (active || visible || d.hidden || owner !== 'managed') return;
		ensureAssets().then(function () {
			if (active || visible || d.hidden || owner !== 'managed') return;
			// Only prefetch profile data over pure WS; never add background /_api/ load on httpd.
			if (!canUseWsMonitor() || changed()) return;
			var b = ensureBridge();
			if (typeof b.prefetchFast === 'function') b.prefetchFast(prefetchKey());
		}).catch(function () {});
	}
	function scheduleIdlePreload() {
		if (active || visible || owner !== 'managed' || idleTimer !== null) return;
		var run = function () {
			idleTimer = null;
			warmPrefetch();
		};
		if (typeof w.requestIdleCallback === 'function') {
			idleTimer = w.requestIdleCallback(run, { timeout: 1500 });
		} else {
			idleTimer = setTimeout(run, 700);
		}
	}
	function ensureNodeModalMounted(b) {
		if (nodeModalMounted) return;
		var targetM = el('fss_node_modal_v2');
		if (targetM && w.FssShuntV2 && typeof w.FssShuntV2.mountNodeModal === 'function') {
			w.FssShuntV2.mountNodeModal(targetM, b);
			nodeModalMounted = true;
		}
	}
	function openNodeModal(nodeId) {
		if (owner === 'protected') return false;
		ensureAssets().then(function () {
			var b = ensureBridge();
			ensureNodeModalMounted(b);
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
			var b = ensureBridge();
			ensureNodeModalMounted(b);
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
			var b = ensureBridge();
			ensureNodeModalMounted(b);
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
	function isTabMounted(tabIdx) {
		return tabIdx === 0 ? accountMounted
			: tabIdx === 1 ? nodesMounted
			: tabIdx === 2 ? groupsMounted
			: tabIdx === 3 ? dnsMounted
			: tabIdx === 4 ? wblistMounted
			: tabIdx === 7 ? updateMounted
			: tabIdx === 9 ? addonsMounted
			: tabIdx === 10 ? logsMounted
			: shuntMounted;
	}
	function mountForTab(tabIdx) {
		if (isTabMounted(tabIdx)) {
			if (tabIdx === 0 || tabIdx === 1) syncNodes(true);
			if (tabIdx === 0 || tabIdx === 3 || tabIdx === 4 || tabIdx === 7 || tabIdx === 9 || tabIdx === 10) {
				var ab = el('apply_button');
				if (ab) ab.style.display = 'none';
			}
			if (tabIdx === 10 && typeof w.hide_log_switch_panel === 'function') w.hide_log_switch_panel();
			if (tabIdx === 3 || tabIdx === 4 || tabIdx === 7 || tabIdx === 9 || tabIdx === 10) bumpPagesRefresh();
			activity();
			return;
		}
		if (loading || owner === 'checking') return;
		var loadLabels = { 0: '正在加载帐号设置…', 1: '正在加载节点管理…', 2: '正在加载节点分组…', 3: '正在加载 DNS 设定…', 4: '正在加载黑白名单…', 6: '正在加载高级分流…', 7: '正在加载更新管理…', 9: '正在加载附加功能…', 10: '正在加载日志查看器…' };
		if (!assetsReady) notice(loadLabels[tabIdx] || '正在加载页面…');
		loading = ensureAssets().then(function () {
			var b = ensureBridge();
			ensureNodeModalMounted(b);
			if (tabIdx === 0) {
				var targetA = el('fss_account_v2');
				if (targetA && typeof w.FssShuntV2.mountAccount === 'function') {
					var legacyAcc = el('fss_legacy_account_wrap');
					if (legacyAcc) legacyAcc.style.display = 'none';
					var ab0 = el('apply_button');
					if (ab0) ab0.style.display = 'none';
					w.FssShuntV2.mountAccount(targetA, b);
					accountMounted = true;
					syncNodes(true);
				} else {
					showLegacyAccountFallback();
				}
			} else if (tabIdx === 1) {
				var targetN = el('fss_nodes_v2');
				if (targetN && typeof w.FssShuntV2.mountNodes === 'function') {
					var legacyWrap = el('fss_legacy_nodes_wrap');
					if (legacyWrap) legacyWrap.style.display = 'none';
					w.FssShuntV2.mountNodes(targetN, b);
					nodesMounted = true;
					syncNodes(true);
				}
			} else if (tabIdx === 2) {
				var targetG = el('fss_groups_v2');
				if (targetG && typeof w.FssShuntV2.mountGroups === 'function') {
					w.FssShuntV2.mountGroups(targetG, b);
					groupsMounted = true;
				}
			} else if (tabIdx === 3) {
				var targetD = el('fss_dns_v2');
				if (targetD && typeof w.FssShuntV2.mountDns === 'function') {
					var legacyD = el('fss_legacy_dns_wrap');
					if (legacyD) legacyD.style.display = 'none';
					var ab3 = el('apply_button');
					if (ab3) ab3.style.display = 'none';
					w.FssShuntV2.mountDns(targetD, b);
					dnsMounted = true;
				} else {
					showLegacyTabFallback('fss_legacy_dns_wrap', true, false);
				}
			} else if (tabIdx === 4) {
				var targetW = el('fss_wblist_v2');
				if (targetW && typeof w.FssShuntV2.mountWblist === 'function') {
					var legacyW = el('fss_legacy_wblist_wrap');
					if (legacyW) legacyW.style.display = 'none';
					var ab4 = el('apply_button');
					if (ab4) ab4.style.display = 'none';
					w.FssShuntV2.mountWblist(targetW, b);
					wblistMounted = true;
				} else {
					showLegacyTabFallback('fss_legacy_wblist_wrap', true, false);
				}
			} else if (tabIdx === 7) {
				var targetU = el('fss_update_v2');
				if (targetU && typeof w.FssShuntV2.mountUpdate === 'function') {
					var legacyU = el('fss_legacy_update_wrap');
					if (legacyU) legacyU.style.display = 'none';
					var ab7 = el('apply_button');
					if (ab7) ab7.style.display = 'none';
					w.FssShuntV2.mountUpdate(targetU, b);
					updateMounted = true;
				} else {
					showLegacyTabFallback('fss_legacy_update_wrap', false, false);
				}
			} else if (tabIdx === 9) {
				var targetAd = el('fss_addons_v2');
				if (targetAd && typeof w.FssShuntV2.mountAddons === 'function') {
					var legacyAd = el('fss_legacy_addons_wrap');
					if (legacyAd) legacyAd.style.display = 'none';
					var ab9 = el('apply_button');
					if (ab9) ab9.style.display = 'none';
					w.FssShuntV2.mountAddons(targetAd, b);
					addonsMounted = true;
				} else {
					showLegacyTabFallback('fss_legacy_addons_wrap', true, false);
				}
			} else if (tabIdx === 10) {
				var targetL = el('fss_logs_v2');
				if (targetL && typeof w.FssShuntV2.mountLogs === 'function') {
					var legacyL = el('fss_legacy_logs_wrap');
					if (legacyL) legacyL.style.display = 'none';
					var ab10 = el('apply_button');
					if (ab10) ab10.style.display = 'none';
					if (typeof w.hide_log_switch_panel === 'function') w.hide_log_switch_panel();
					w.FssShuntV2.mountLogs(targetL, b);
					logsMounted = true;
				} else {
					showLegacyTabFallback('fss_legacy_logs_wrap', false, true);
				}
			} else {
				var targetS = el('fss_shunt_v2');
				if (targetS) {
					w.FssShuntV2.mount(targetS, b);
					shuntMounted = true;
				}
			}
			active = accountMounted || shuntMounted || groupsMounted || nodesMounted || dnsMounted || wblistMounted || updateMounted || addonsMounted || logsMounted;
			notice('');
			if (visible && !canUseWsMonitor()) activity();
		}).catch(function (error) {
			if (tabIdx === 0) showLegacyAccountFallback();
			if (tabIdx === 1) showLegacyNodesFallback();
			if (tabIdx === 3) showLegacyTabFallback('fss_legacy_dns_wrap', true, false);
			if (tabIdx === 4) showLegacyTabFallback('fss_legacy_wblist_wrap', true, false);
			if (tabIdx === 7) showLegacyTabFallback('fss_legacy_update_wrap', false, false);
			if (tabIdx === 9) showLegacyTabFallback('fss_legacy_addons_wrap', true, false);
			if (tabIdx === 10) showLegacyTabFallback('fss_legacy_logs_wrap', false, true);
			notice(error.message);
		}).then(function () {
			loading = null;
			if (currentTab !== tabIdx && owner === 'managed' && isVueTab(currentTab) && !isTabMounted(currentTab)) {
				mountForTab(currentTab);
			}
		});
	}
	function mount() { mountForTab([0, 1, 2, 3, 4, 7, 9, 10].indexOf(currentTab) !== -1 ? currentTab : 6); }
	function isVueTab(idx) {
		return idx === 0 || idx === 1 || idx === 2 || idx === 3 || idx === 4 || idx === 6 || idx === 7 || idx === 9 || idx === 10;
	}
	function inspect() {
		owner='checking';

		return read('shunt-host').then(function (result) {
			if (typeof result.uptimeSeconds === 'number') {
				w.__FSS_HOST_UPTIME__ = { seconds: result.uptimeSeconds, at: Date.now() };
				if (w.FssRuntime && typeof w.FssRuntime.syncUptimeSeconds === 'function') {
					w.FssRuntime.syncUptimeSeconds(result.uptimeSeconds);
				}
			}
			if (result.bridgeVersion!==2 || result.profileSchemaVersion!==2 || result.revision!==revision ||
				result.mode!=='managed') throw Error('分流档案或接口版本无法核实，当前只读。请检查插件版本。');
			owner=result.mode;

			if (isVueTab(currentTab)) mountForTab(currentTab);
			else scheduleIdlePreload();
		}).catch(function(error){
			owner='protected';
			if (currentTab === 0) showLegacyAccountFallback();
			if (currentTab === 1) showLegacyNodesFallback();
			if (currentTab === 3) showLegacyTabFallback('fss_legacy_dns_wrap', true, false);
			if (currentTab === 4) showLegacyTabFallback('fss_legacy_wblist_wrap', true, false);
			if (currentTab === 7) showLegacyTabFallback('fss_legacy_update_wrap', false, false);
			if (currentTab === 9) showLegacyTabFallback('fss_legacy_addons_wrap', true, false);
			if (currentTab === 10) showLegacyTabFallback('fss_legacy_logs_wrap', false, true);
			notice(error.message);
		});
	}
	function tab(index) {
		currentTab = index;
		visible = (index === 0 || index === 1 || index === 6);
		if (appShellMounted) {
			if (index === 0 || index === 1) syncNodes(true);
			if (index === 3 || index === 4 || index === 7 || index === 9 || index === 10) bumpPagesRefresh();
			if (visible) {
				pushLatencies();
				if (owner === 'protected') inspect();
			}
			activity();
			return;
		}
		if (!visible) {
			activity();
			if (index === 0 || index === 1 || index === 3 || index === 4 || index === 7 || index === 9 || index === 10) {
				if (owner === 'protected') inspect();
				else mountForTab(index);
			}
			return;
		}
		if (active) pushLatencies();
		if (owner === 'protected') inspect(); else mountForTab(index);
	}
	function save() {
		if(!ready()) return refuse();
		if(!visible) {
			if (editor && (editor.pending() || (editor.unsaved && editor.unsaved()))) {
				notice('请先暂存高级分流的修改，或等待上次操作完成。');
				return true;
			}
			return false;
		}
		if(!editor){queued=true; notice('正在加载高级分流，完成后将应用更改。');return true;}
		try { check(); notice(''); if (editor.apply) editor.apply(); else editor.preview(); } catch(e){notice(e.message);}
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
		if (result.report.separate) desc += '，草稿 ' + (hits.length-running) + ' 处';
		if (asleep) desc += '，其中暂停或休眠 ' + asleep + ' 处';
		if (chain) desc += '，链式引用 ' + chain + ' 处';
		if (first && first.cardId !== '__main__') {
			if (!visible) {
				if (typeof w.fssSwitchTab === 'function') w.fssSwitchTab(6);
				else if (w.jQuery) w.jQuery('#show_btn6').trigger('click');
			}
			if (editor && editor.locate) editor.locate(first);
		}
		notice(desc + '。请先调整相应规则。');
		return true;
	}
	function remove(kind,id,key,done,onFail) {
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
		read('shunt-'+kind+'-refs '+id).then(function (result) {
			if (showReferences(result)) { abort(''); return; }
			if (kind !== 'node') { refuse(); abort(''); return; }
			if (!key || !/^[A-Za-z0-9_.-]{1,128}$/.test(key)) throw Error('节点身份缺失，请刷新后核实。');
			var rpc = 1+Math.floor(Math.random()*99999999);
			w.fssAdminControl(rpc,['shunt-delete',id,key],{},function (reply) {
				if (String(reply.result) !== String(rpc)) return failed();
				removing = false;
				invalidatePrefetch();
				done();
			},failed);
		}).catch(function (err) { failed(err.message); });
		return true;
	}
	function init() {
		if(requested)return;
		requested=true;
		d.addEventListener('visibilitychange',activity);
		var tries = 0;
		function startInspect() {
			if (w.ws_probe_pending && tries < 15) {
				tries++;
				setTimeout(startInspect, 80);
				return;
			}
			inspect();
		}
		var appRoot = el('fss_app_v2');
		if (appRoot) {
			ensureAssets().then(function () {
				if (w.FssShuntV2 && typeof w.FssShuntV2.initRuntime === 'function') {
					w.FssShuntV2.initRuntime();
				}
				var b = ensureBridge();
				if (w.FssShuntV2 && typeof w.FssShuntV2.mountAppShell === 'function') {
					w.FssShuntV2.mountAppShell(appRoot, b);
					appShellMounted = true;
					active = true;
					nodeModalMounted = true;
					accountMounted = nodesMounted = shuntMounted = groupsMounted = dnsMounted = wblistMounted = updateMounted = addonsMounted = logsMounted = true;
					var initTab = (w.FssShuntV2.shellState && typeof w.FssShuntV2.shellState.activeTab === 'number') ? w.FssShuntV2.shellState.activeTab : 0;
					currentTab = initTab;
					visible = (initTab === 0 || initTab === 1 || initTab === 6);
					activity();
				}
				startInspect();
			}).catch(function (err) {
				appRoot.innerHTML = '<div style="padding:18px;margin:12px;border:1px solid #ef4444;border-radius:6px;background:rgba(239,68,68,.12);color:#fecaca;font-size:13px;line-height:1.6;">'
					+ '<strong>fancyss 界面资源加载失败</strong><br>' + escHtml((err && err.message) || '请刷新浏览器缓存或重新安装插件。') + '</div>';
			});
			return;
		}
		d.querySelectorAll('input,textarea,select').forEach(function(field){
			if(watched(field))initial[field.id]=value(field);
		});
		d.addEventListener('change',track,true);
		d.addEventListener('input',track,true);
		['show_btn0', 'show_btn1', 'show_btn2', 'show_btn3', 'show_btn4', 'show_btn6', 'show_btn7', 'show_btn9', 'show_btn10'].forEach(function (btnId) {
			var tabBtn = el(btnId);
			if (tabBtn && typeof tabBtn.addEventListener === 'function') {
				var onIntent = function () { warmPrefetch(); };
				tabBtn.addEventListener('mouseenter', onIntent);
				tabBtn.addEventListener('pointerdown', onIntent);
				tabBtn.addEventListener('touchstart', onIntent, { passive: true });
			}
		});
		startInspect();
	}
	w.fssShuntPage={init:init,tab:tab,save:save,remove:remove,refuse:refuse,ready:ready,readJsonView:read,invalidate:invalidatePrefetch,syncNodes:syncNodes,openNodeModal:openNodeModal,openQrModal:openQrModal,openXrayUpdateModal:openXrayUpdateModal,openDnsCacheModal:openDnsCacheModal,openRulesDetailModal:openRulesDetailModal,openSubLogModal:openSubLogModal,patchSubLogModal:patchSubLogModal,bumpPagesRefresh:bumpPagesRefresh,isNodesMounted:function(){return nodesMounted;},isAccountMounted:function(){return accountMounted;},isDnsMounted:function(){return dnsMounted;},isWblistMounted:function(){return wblistMounted;},isUpdateMounted:function(){return updateMounted;},isAddonsMounted:function(){return addonsMounted;},isLogsMounted:function(){return logsMounted;}};
})(window,document);
