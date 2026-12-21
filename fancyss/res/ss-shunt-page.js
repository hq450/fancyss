// The ASP owns navigation and the only save decision. The profile editor
// owns the draft, the immutable preview and its eventual receipt.
(function (w, d) {
	'use strict';
	var revision = 's06.1', owner = 'checking', editor, bridge, loading, assetLoading, assetsReady = false;
	var active = false, visible = false, timer, idleTimer = null, generation = 0, polling = false;
	var monitorWs = null, wsReadyOnce = false;
	var queued = false;
	var touched = {}, initial = {}, requested = false;
	function el(id) { return d.getElementById(id); }
	function notice(text) {
		var box = el('fss_shunt_message');
		if (box) { box.textContent = text; box.style.display = text ? '' : 'none'; }
		if (text && !visible && w.layer) w.layer.msg(text);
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
					sock.onopen = sock.onmessage = sock.onerror = sock.onclose = null;
					try { sock.close(); } catch (_) {}
				}
				if (err) reject(err); else resolve(val);
			}
			try { sock = w.fssAdminSocket(); } catch (e) { finish(e); return; }
			sock.onopen = function () {
				try { sock.send(view); } catch (e) { finish(e); }
			};
			sock.onmessage = function (ev) {
				var line = String(ev.data || '').trim();
				if (!line) return;
				buf.push(line);
				try {
					var parsed = JSON.parse(buf.join('\n'));
					finish(null, parsed);
				} catch (_) {}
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
			!/^(button|submit|reset)$/.test(input.type) && !input.closest('#tablet_6');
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
		return JSON.stringify(['ss_basic_mode','ssconf_basic_node','ss_basic_proxy_ipv6','ss_basic_enable'].map(function (id) {
			return el(id) ? value(el(id)) : null;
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
	function ensureAssets() {
		if (assetsReady) return Promise.resolve();
		if (assetLoading) return assetLoading;
		assetLoading = Promise.all([
			asset('link', '/res/app/shunt-v2.css'),
			asset('script', '/res/app/shunt-v2.js?v=3.6.12-s06.1')
		]).then(function () {
			// ASUS httpd can return 404 for a CSS path with a query.
			// Verify an in-sheet marker even when the cache key is stable.
			if (w.getComputedStyle && w.getComputedStyle(el('fss_shunt_v2')).getPropertyValue('--fss-page-revision').trim() !== revision)
				throw Error('高级分流样式版本不匹配，请强制刷新。');
			var app = w.FssShuntV2;
			if (!app || app.bridgeCompatibility !== 2 || app.pageRevision !== revision ||
				typeof app.createFssBridge !== 'function' || typeof w.fssAdminProfileGrant !== 'function') {
				throw Error('高级分流资源版本过旧，已进入只读保护，请强制刷新。');
			}
			assetsReady = true;
		}).catch(function (err) {
			assetLoading = null;
			throw err;
		});
		return assetLoading;
	}
	function ensureBridge() {
		if (bridge) return bridge;
		var app = w.FssShuntV2;
		var created = app.createFssBridge({
			skin: function () { return d.body.getAttribute('skin') || 'ASUSWRT'; },
			pageScope: check,
			prefetchKey: prefetchKey,
			getLatencies: function () { return (w.nodeLatencyStateMap && typeof w.nodeLatencyStateMap === 'object') ? w.nodeLatencyStateMap : {}; },
			bindEditor: function (api) { editor = api; },
			onReady: function () {
				pushLatencies();
				if (queued) { queued = false; save(); }
				if (!wsReadyOnce && canUseWsMonitor()) { wsReadyOnce = true; activity(0); }
			},
			openNodeEditor: function (id) { if (w.open_node_card_editor) w.open_node_card_editor(id); }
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
	function mount() {
		if (active) { activity(); return; }
		if (loading || owner === 'checking') return;
		if (!assetsReady) notice('正在加载高级分流…');
		loading = ensureAssets().then(function () {
			var b = ensureBridge();
			w.FssShuntV2.mount(el('fss_shunt_v2'), b);
			active = true;
			notice('');
			if (!canUseWsMonitor()) activity();
		}).catch(function (error) { notice(error.message); }).then(function () { loading = null; });
	}
	function inspect() {
		owner='checking';

		return read('shunt-host').then(function (result) {
			if (result.bridgeVersion!==2 || result.profileSchemaVersion!==2 || result.revision!==revision ||
				result.mode!=='managed') throw Error('分流档案或接口版本无法核实，当前只读。请检查插件版本。');
			owner=result.mode;

			if(visible)mount();
			else scheduleIdlePreload();
		}).catch(function(error){owner='protected';notice(error.message);});
	}
	function tab(index) {
		visible=index===6;
		if(!visible){activity();return;}
		if(active) pushLatencies();
		if(owner==='protected')inspect();else mount();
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
		if(!editor){queued=true; notice('正在加载高级分流，完成后将预览更改。');return true;}
		try { check(); notice(''); editor.preview(); } catch(e){notice(e.message);}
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
			if (!visible) w.jQuery('#show_btn6').trigger('click');
			if (editor && editor.locate) editor.locate(first);
		}
		notice(desc + '。请先调整相应规则。');
		return true;
	}
	function remove(kind,id,key,done) {

		if (owner !== 'managed' || removing) { refuse(); return true; }
		if (editor && (editor.pending() || (editor.unsaved && editor.unsaved()))) {
			notice('请先暂存或放弃编辑中的更改。'); return true;
		}
		if (!/^[A-Za-z0-9_.-]{1,128}$/.test(id) || (kind === 'node' && !/^[1-9]\d*$/.test(id))) {
			notice('编号无效，请刷新页面。'); return true;
		}
		removing = true;
		function failed(reason) {
			removing = false;
			notice(reason || '删除未确认。请检查节点身份、主备和链式引用并刷新。');
			return true;
		}
		read('shunt-'+kind+'-refs '+id).then(function (result) {
			if (showReferences(result)) { removing = false; return; }
			if (kind !== 'node') { removing = false; refuse(); return; }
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
		d.querySelectorAll('input,textarea,select').forEach(function(field){
			if(watched(field))initial[field.id]=value(field);
		});
		d.addEventListener('change',track,true);
		d.addEventListener('input',track,true);
		d.addEventListener('visibilitychange',activity);
		var tabBtn = el('show_btn6');
		if (tabBtn && typeof tabBtn.addEventListener === 'function') {
			var onIntent = function () { warmPrefetch(); };
			tabBtn.addEventListener('mouseenter', onIntent);
			tabBtn.addEventListener('pointerdown', onIntent);
			tabBtn.addEventListener('touchstart', onIntent, { passive: true });
		}
		var tries = 0;
		function startInspect() {
			if (w.ws_probe_pending && tries < 15) {
				tries++;
				setTimeout(startInspect, 80);
				return;
			}
			inspect();
		}
		startInspect();
	}
	w.fssShuntPage={init:init,tab:tab,save:save,remove:remove,refuse:refuse,ready:ready,invalidate:invalidatePrefetch};
})(window,document);
