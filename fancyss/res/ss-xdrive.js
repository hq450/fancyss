function readXdriveImportFile(input) {
	if (!input.files.length) return;
	var reader = new FileReader();
	reader.onload = function() { $('#submgr_uri_input').val(reader.result); };
	reader.onerror = function() { alert('读取 JSON 文件失败。'); };
	reader.readAsText(input.files[0]);
}

// Keep numeric literals lossless in both complete documents and the optional JSON editors.
var XrayJson = (function() {
	var jsonTokens = /"(?:\\.|[^"\\])*"|-?(?:0|[1-9]\d*)(?:\.\d+)?(?:[eE][+-]?\d+)?/g;
	function NumericLiteral(text) { this.text = text; }
	NumericLiteral.prototype.toString = function() { return this.text; };
	function parse(text) {
		var parsed = JSON.parse(text);
		var numbers = [];
		var indexed = text.replace(jsonTokens, function(token) {
			if (token[0] === '"') return token;
			numbers.push(token);
			return String(numbers.length - 1);
		});
		if (numbers.every(function(literal) { return String(Number(literal)) === literal; })) return parsed;
		return JSON.parse(indexed, function(key, value) {
			if (typeof value !== 'number') return value;
			var literal = numbers[value];
			return String(Number(literal)) === literal ? Number(literal) : new NumericLiteral(literal);
		});
	}
	function format(value) {
		var numbers = [], i = 0;
		var encoded = JSON.stringify(value, function(key, item) {
			if (item instanceof NumericLiteral) { numbers.push(item.text); return 0; }
			if (typeof item === 'number') numbers.push(String(item));
			return item;
		}, 2);
		return encoded.replace(jsonTokens, function(token) { return token[0] === '"' ? token : numbers[i++]; });
	}
	function parseObject(text) {
		var object = parse(text);
		if (!object || typeof object !== 'object' || Array.isArray(object) || object instanceof NumericLiteral) {
			throw new Error('请输入 JSON 对象。');
		}
		return object;
	}
	function objectButton(id, title, label) {
		return '<input type="hidden" id="' + id + '">' +
			'<button type="button" class="ss_btn xray-form-action" aria-haspopup="dialog" aria-label="编辑 ' + title +
			'" data-input="' + id + '" data-title="' + title + '" onclick="XrayJson.edit(this)">' + label + '</button>';
	}
	function extraButton(prefix) {
		return '<span data-show="xray_on x_json_off x_xhttp_on">' +
			objectButton(prefix + '_xray_xhttp_extra', 'XHTTP extra', 'XHTTP extra') + '</span>';
	}
	function finalMaskField(prefix) {
		return {
			title: 'FinalMask fm（选填）',
			data: {show: 'xray_on x_json_off'},
			custom: objectButton(prefix + '_xray_fm', 'FinalMask fm', '编辑 JSON')
		};
	}
	function normalizeHy2PortSpec(raw) {
		return String(raw || '').replace(/\s+/g, '').replace(/\//g, ',').replace(/:/g, '-');
	}
	function readHy2FormValues(prefix) {
		var container = prefix === 'ss_node_table' ? E('table_add_nodes') : E('table_basic');
		function val(suffix) {
			var fullId = prefix + '_' + suffix;
			var el = (container && container.querySelector) ? container.querySelector('#' + fullId) : null;
			if (!el) el = E(fullId);
			return el ? String(el.value || '').trim() : '';
		}
		return {
			port: val('hy2_port'),
			hopInterval: val('hy2_hop_interval'),
			up: val('hy2_up').replace(/\s*mbps$/i, ''),
			dl: val('hy2_dl').replace(/\s*mbps$/i, ''),
			cg: val('hy2_cg'),
			obfs: val('hy2_obfs'),
			obfsPass: val('hy2_obfs_pass')
		};
	}
	function resolveHy2BaseCongestion(form) {
		var hasUp = !!form.up;
		var hasDl = !!form.dl;
		var cg = String(form.cg || '').trim().toLowerCase();
		if (hasUp && hasDl) {
			return { value: cg || 'brutal', fallbackBbr: false };
		}
		if (!hasUp && !hasDl) {
			if (cg === 'reno' || cg === 'bbr') {
				return { value: cg, fallbackBbr: false };
			}
			return { value: 'bbr', fallbackBbr: cg === 'brutal' || cg === 'force-brutal' };
		}
		return { value: cg || 'bbr', fallbackBbr: false };
	}
	function buildHy2BaseFinalmask(form) {
		var out = {};
		var udp = [];
		var normPort = normalizeHy2PortSpec(form.port);
		var hasRange = normPort.indexOf(',') >= 0 || normPort.indexOf('-') >= 0;
		if (form.obfs === '1' && form.obfsPass) {
			udp.push({
				type: 'salamander',
				settings: { password: form.obfsPass }
			});
		}
		if (hasRange) {
			var iv = /^\d+$/.test(form.hopInterval) ? Number(form.hopInterval) : 30;
			if (iv < 5) iv = 30;
			udp.push({
				type: 'udphop',
				settings: {
					mode: 'intervalLocal,intervalRemote',
					remotePorts: normPort,
					interval: iv
				}
			});
		}
		if (udp.length) out.udp = udp;

		var qp = {};
		var hasUp = !!form.up;
		var hasDl = !!form.dl;
		var cgInfo = resolveHy2BaseCongestion(form);
		if (cgInfo.value) qp.congestion = cgInfo.value;
		if (hasUp) qp.brutalUp = form.up + 'mbps';
		if (hasDl) qp.brutalDown = form.dl + 'mbps';
		if (Object.keys(qp).length) out.quicParams = qp;
		return out;
	}
	function cloneJsonVal(v) {
		return v === undefined ? undefined : parse(format(v));
	}
	function jsonEqual(a, b) {
		if (a === undefined && b === undefined) return true;
		if (a === undefined || b === undefined) return false;
		return format(a) === format(b);
	}
	function maskTypeOf(item) {
		return item && typeof item === 'object' && !Array.isArray(item) && typeof item.type === 'string' && item.type ? item.type : '';
	}
	function orderHy2UdpMasks(list) {
		var nonHop = [];
		var hop = [];
		for (var i = 0; i < list.length; i++) {
			if (maskTypeOf(list[i]) === 'udphop') hop.push(list[i]);
			else nonHop.push(list[i]);
		}
		return nonHop.concat(hop);
	}
	function mergeHy2Udp(baseUdp, overUdp) {
		var baseList = Array.isArray(baseUdp) ? baseUdp : [];
		if (!Array.isArray(overUdp) || overUdp.length === 0) return [];
		if (overUdp.length === 1 && maskTypeOf(overUdp[0])) {
			var targetType = maskTypeOf(overUdp[0]);
			var replaced = false;
			var res = [];
			for (var i = 0; i < baseList.length; i++) {
				if (!replaced && maskTypeOf(baseList[i]) === targetType) {
					res.push(cloneJsonVal(overUdp[0]));
					replaced = true;
				} else {
					res.push(cloneJsonVal(baseList[i]));
				}
			}
			if (!replaced) res.push(cloneJsonVal(overUdp[0]));
			return orderHy2UdpMasks(res);
		}
		var overTypes = Object.create(null);
		for (var j = 0; j < overUdp.length; j++) {
			var ot = maskTypeOf(overUdp[j]);
			if (ot) overTypes[ot] = true;
		}
		var merged = [];
		for (var k = 0; k < baseList.length; k++) {
			var bt = maskTypeOf(baseList[k]);
			if (!bt || !overTypes[bt]) merged.push(cloneJsonVal(baseList[k]));
		}
		for (var m = 0; m < overUdp.length; m++) {
			merged.push(cloneJsonVal(overUdp[m]));
		}
		return orderHy2UdpMasks(merged);
	}
	function mergeHy2Finalmask(base, overlay) {
		var result = {};
		var baseObj = base && typeof base === 'object' ? base : {};
		var overObj = overlay && typeof overlay === 'object' ? overlay : {};
		Object.keys(overObj).forEach(function(k) {
			if (k === 'udp' || k === 'quicParams') return;
			if (overObj[k] !== null) result[k] = cloneJsonVal(overObj[k]);
		});

		var finalUdp = Array.isArray(baseObj.udp) ? cloneJsonVal(baseObj.udp) : [];
		if (Object.prototype.hasOwnProperty.call(overObj, 'udp')) {
			finalUdp = overObj.udp === null ? [] : mergeHy2Udp(baseObj.udp, overObj.udp);
		}
		if (finalUdp.length) result.udp = finalUdp;

		var qp = baseObj.quicParams && typeof baseObj.quicParams === 'object' ? cloneJsonVal(baseObj.quicParams) : {};
		if (Object.prototype.hasOwnProperty.call(overObj, 'quicParams')) {
			if (overObj.quicParams === null) {
				qp = {};
			} else if (overObj.quicParams && typeof overObj.quicParams === 'object') {
				Object.keys(overObj.quicParams).forEach(function(qk) {
					if (overObj.quicParams[qk] === null) delete qp[qk];
					else qp[qk] = cloneJsonVal(overObj.quicParams[qk]);
				});
			}
		}
		if (Object.keys(qp).length) result.quicParams = qp;
		return result;
	}
	function diffHy2Finalmask(base, edited) {
		var diff = {};
		var baseObj = base && typeof base === 'object' ? base : {};
		var editObj = edited && typeof edited === 'object' ? edited : {};

		Object.keys(editObj).forEach(function(k) {
			if (k === 'udp' || k === 'quicParams') return;
			if (editObj[k] !== null) diff[k] = cloneJsonVal(editObj[k]);
		});

		var baseUdp = Array.isArray(baseObj.udp) ? baseObj.udp : [];
		var editUdp = Array.isArray(editObj.udp) ? editObj.udp : [];
		if (!jsonEqual(baseUdp, editUdp)) {
			if (editUdp.length === 0) {
				if (baseUdp.length > 0) diff.udp = [];
			} else {
				var changed = [];
				for (var i = 0; i < editUdp.length; i++) {
					var sameInBase = false;
					for (var j = 0; j < baseUdp.length; j++) {
						if (jsonEqual(editUdp[i], baseUdp[j])) { sameInBase = true; break; }
					}
					if (!sameInBase) changed.push(cloneJsonVal(editUdp[i]));
				}
				var candidate = changed.length ? mergeHy2Udp(baseUdp, changed) : null;
				if (candidate && jsonEqual(candidate, editUdp)) {
					diff.udp = changed;
				} else {
					diff.udp = cloneJsonVal(editUdp);
				}
			}
		}

		var baseQp = baseObj.quicParams && typeof baseObj.quicParams === 'object' ? baseObj.quicParams : {};
		var editQp = editObj.quicParams && typeof editObj.quicParams === 'object' ? editObj.quicParams : {};
		var baseQpKeys = Object.keys(baseQp);
		var editQpKeys = Object.keys(editQp);
		if (editQpKeys.length === 0) {
			if (baseQpKeys.length > 0) diff.quicParams = null;
		} else {
			var diffQp = {};
			editQpKeys.forEach(function(qk) {
				if (!Object.prototype.hasOwnProperty.call(baseQp, qk) || !jsonEqual(baseQp[qk], editQp[qk])) {
					diffQp[qk] = cloneJsonVal(editQp[qk]);
				}
			});
			baseQpKeys.forEach(function(qk) {
				if (!Object.prototype.hasOwnProperty.call(editQp, qk)) {
					diffQp[qk] = null;
				}
			});
			if (Object.keys(diffQp).length) diff.quicParams = diffQp;
		}

		return Object.keys(diff).length ? diff : null;
	}
	function syncHy2JsonToForm(prefix, edited) {
		var setVal = function(suffix, v) {
			var el = E(prefix + '_' + suffix);
			if (el) el.value = v;
		};
		var qp = edited && edited.quicParams && typeof edited.quicParams === 'object' && !Array.isArray(edited.quicParams) ? edited.quicParams : null;
		if (qp) {
			if (typeof qp.brutalUp === 'string') {
				var mUp = /^\s*(\d+)\s*mbps\s*$/i.exec(qp.brutalUp);
				if (mUp) setVal('hy2_up', mUp[1]);
			} else if (!Object.prototype.hasOwnProperty.call(qp, 'brutalUp')) {
				setVal('hy2_up', '');
			}
			if (typeof qp.brutalDown === 'string') {
				var mDl = /^\s*(\d+)\s*mbps\s*$/i.exec(qp.brutalDown);
				if (mDl) setVal('hy2_dl', mDl[1]);
			} else if (!Object.prototype.hasOwnProperty.call(qp, 'brutalDown')) {
				setVal('hy2_dl', '');
			}
			if (typeof qp.congestion === 'string') {
				var cg = qp.congestion.trim().toLowerCase();
				if (cg === 'reno' || cg === 'bbr' || cg === 'brutal' || cg === 'force-brutal') {
					setVal('hy2_cg', cg);
				}
			}
		} else if (edited && !Object.prototype.hasOwnProperty.call(edited, 'quicParams')) {
			setVal('hy2_up', '');
			setVal('hy2_dl', '');
		}

		var udp = edited && Array.isArray(edited.udp) ? edited.udp : [];
		var foundSalamander = null;
		var foundHop = null;
		for (var i = 0; i < udp.length; i++) {
			var item = udp[i];
			if (!item || typeof item !== 'object') continue;
			if (item.type === 'salamander' && !foundSalamander) foundSalamander = item;
			if (item.type === 'udphop' && !foundHop) foundHop = item;
		}
		if (foundSalamander && foundSalamander.settings && typeof foundSalamander.settings === 'object') {
			var sKeys = Object.keys(foundSalamander.settings);
			if (sKeys.length === 1 && sKeys[0] === 'password' && typeof foundSalamander.settings.password === 'string' && foundSalamander.settings.password) {
				setVal('hy2_obfs', '1');
				setVal('hy2_obfs_pass', foundSalamander.settings.password);
			}
		} else if (!foundSalamander) {
			var obfsEl = E(prefix + '_hy2_obfs');
			if (obfsEl && obfsEl.value === '1') {
				setVal('hy2_obfs', '0');
				setVal('hy2_obfs_pass', '');
			}
		}
		if (foundHop && foundHop.settings && typeof foundHop.settings === 'object') {
			var hs = foundHop.settings;
			var hKeys = Object.keys(hs);
			var standardHop = hKeys.every(function(k) { return k === 'mode' || k === 'remotePorts' || k === 'interval'; }) &&
				String(hs.mode || '').toLowerCase() === 'intervallocal,intervalremote' &&
				typeof hs.remotePorts === 'string' && hs.remotePorts.trim() &&
				typeof hs.interval === 'number' && Math.floor(hs.interval) === hs.interval && hs.interval >= 5;
			if (standardHop) {
				setVal('hy2_port', normalizeHy2PortSpec(hs.remotePorts));
				setVal('hy2_hop_interval', String(hs.interval));
			}
		}
		if (prefix === 'ss_node_table' && typeof applyNodeVisibility === 'function') applyNodeVisibility();
		else if (typeof verifyFields === 'function') verifyFields();
	}
	function syncHy2FinalMaskButton(prefix) {
		var input = E(prefix + '_hy2_fm');
		var btn = E(prefix + '_hy2_fm_btn');
		if (!input || !btn) return;
		btn.textContent = input.value && input.value.trim() ? '编辑 JSON（已自定义）' : '编辑 JSON';
	}
	function hy2FinalMaskField(prefix) {
		var id = prefix + '_hy2_fm';
		return {
			title: 'FinalMask（选填）',
			data: {show: 'hy2_on'},
			custom: '<input type="hidden" id="' + id + '">' +
				'<button type="button" id="' + id + '_btn" class="ss_btn xray-form-action" aria-haspopup="dialog" aria-label="编辑 Hysteria2 FinalMask" data-prefix="' + prefix + '" onclick="XrayJson.editHy2FinalMask(this)">编辑 JSON</button>'
		};
	}
	function validateHy2FinalmaskObject(obj) {
		if (Object.prototype.hasOwnProperty.call(obj, 'udp') && obj.udp !== null && !Array.isArray(obj.udp)) {
			return 'finalmask.udp 必须是 JSON 数组。';
		}
		if (Object.prototype.hasOwnProperty.call(obj, 'quicParams') && obj.quicParams !== null && (typeof obj.quicParams !== 'object' || Array.isArray(obj.quicParams))) {
			return 'finalmask.quicParams 必须是 JSON 对象。';
		}
		return '';
	}
	function editHy2FinalMask(button) {
		var prefix = button.getAttribute('data-prefix') || 'ss_basic';
		var input = E(prefix + '_hy2_fm');
		var title = 'Hysteria2 FinalMask';
		var errorId = input.id + '_error';
		var helpId = input.id + '_help';
		var formNow = readHy2FormValues(prefix);
		var cgNote = resolveHy2BaseCongestion(formNow).fallbackBbr ? '（注：未填写上下行带宽时，brutal / force-brutal 会自动回退为 bbr）' : '';
		var base = buildHy2BaseFinalmask(formNow);
		var savedRaw = input.value ? input.value.trim() : '';
		var display = '';
		var invalid = false;
		var errorText = '请输入有效的 FinalMask JSON 对象，或留空以恢复表单默认配置。';
		if (savedRaw) {
			try {
				var savedObj = parseObject(savedRaw);
				var vErr = validateHy2FinalmaskObject(savedObj);
				if (vErr) {
					invalid = true;
					errorText = vErr;
					display = savedRaw;
				} else {
					display = format(mergeHy2Finalmask(base, savedObj));
				}
			} catch (err) {
				invalid = true;
				display = savedRaw;
			}
		} else {
			display = format(base);
		}
		layer.open({
			type: 1, title: title, skin: 'shunt-editor-layer xray-json-layer',
			area: [Math.min(620, document.documentElement.clientWidth - 24) + 'px', 'auto'],
			shadeClose: false, btn: ['确定', '恢复默认', '取消'],
			content: '<div class="shunt-editor-control xray-json-content">' +
				'<p class="xray-json-help" id="' + helpId + '">当前内容已根据上方表单实时生成，可直接修改或补充 quicParams（如 bbrProfile、keepAlivePeriod、窗口大小等）及 UDP 掩码；常规项将同步回表单，扩展项按差量覆盖保存。' + cgNote + '</p>' +
				'<textarea spellcheck="false" autocomplete="off" placeholder="{}"></textarea>' +
				'<div class="xray-json-error" role="alert"></div></div>',
			success: function(box, index) {
				box.attr({role:'dialog', 'aria-modal':'true', 'aria-label':title});
				var error = box.find('.xray-json-error').attr('id', errorId);
				var editor = box.find('textarea').val(display).attr({'aria-label': title, 'aria-describedby': helpId + ' ' + errorId});
				if (invalid) { error.text(errorText); editor.attr('aria-invalid', 'true'); }
				editor.on('input', function() { error.text(''); editor.removeAttr('aria-invalid'); });
				editor.on('keydown', function(e) {
					if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); layer.close(index); }
				});
				editor[0].focus();
			},
			yes: function(index, box) {
				var editor = box.find('textarea');
				var text = editor.val().trim();
				if (!text) {
					input.value = '';
					syncHy2FinalMaskButton(prefix);
					layer.close(index);
					return;
				}
				var parsed;
				try {
					parsed = parseObject(text);
					var vErr2 = validateHy2FinalmaskObject(parsed);
					if (vErr2) throw new Error(vErr2);
				} catch (err) {
					box.find('.xray-json-error').text(err && err.message ? err.message : errorText);
					editor.attr('aria-invalid', 'true')[0].focus();
					return;
				}
				if (editor.val() === display && !invalid) {
					layer.close(index);
					return;
				}
				syncHy2JsonToForm(prefix, parsed);
				var newBase = buildHy2BaseFinalmask(readHy2FormValues(prefix));
				var diff = diffHy2Finalmask(newBase, parsed);
				input.value = diff ? compact_node_json(format(diff)) : '';
				syncHy2FinalMaskButton(prefix);
				layer.close(index);
			},
			btn2: function(index, box) {
				var freshBase = buildHy2BaseFinalmask(readHy2FormValues(prefix));
				var freshText = format(freshBase);
				input.value = '';
				display = freshText;
				invalid = false;
				box.find('.xray-json-error').text('');
				box.find('textarea').val(freshText).removeAttr('aria-invalid')[0].focus();
				syncHy2FinalMaskButton(prefix);
				return false;
			},
			end: function() { button.focus(); }
		});
	}
	function edit(button) {
		var input = E(button.getAttribute('data-input'));
		var title = button.getAttribute('data-title');
		var errorId = input.id + '_error';
		var helpId = input.id + '_help';
		var showHelp = title === 'XHTTP extra';
		var original = input.value;
		var display = original;
		var invalid = false;
		var errorText = '请输入有效的 JSON 对象，或留空以清除配置。';
		if (original.trim()) {
			try {
				var pretty = format(parseObject(original));
				if (compact_node_json(pretty) === compact_node_json(original)) display = pretty;
			} catch (err) { invalid = true; }
		}
		layer.open({
			type: 1, title: title, skin: 'shunt-editor-layer xray-json-layer',
			area: [Math.min(600, document.documentElement.clientWidth - 24) + 'px', 'auto'],
			shadeClose: false, btn: ['确定', '取消'],
			content: '<div class="shunt-editor-control xray-json-content">' +
				(showHelp ? '<p class="xray-json-help" id="' + helpId + '">在此填写 XHTTP extra 的 JSON 对象，选填，留空使用默认配置。</p>' : '') +
				'<textarea spellcheck="false" autocomplete="off" placeholder="{}"></textarea>' +
				'<div class="xray-json-error" role="alert"></div></div>',
			success: function(box, index) {
				box.attr({role:'dialog', 'aria-modal':'true', 'aria-label':title});
				var error = box.find('.xray-json-error').attr('id', errorId);
				var editor = box.find('textarea').val(display).attr({'aria-label': title, 'aria-describedby': showHelp ? helpId + ' ' + errorId : errorId});
				if (invalid) { error.text(errorText); editor.attr('aria-invalid', 'true'); }
				editor.on('input', function() { error.text(''); editor.removeAttr('aria-invalid'); });
				editor.on('keydown', function(e) {
					if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); layer.close(index); }
				});
				editor[0].focus();
			},
			yes: function(index, box) {
				var editor = box.find('textarea');
				var text = editor.val().trim();
				try { if (text) parseObject(text); }
				catch (err) {
					box.find('.xray-json-error').text(errorText);
					editor.attr('aria-invalid', 'true')[0].focus();
					return;
				}
				if (editor.val() !== display) input.value = text ? compact_node_json(text) : '';
				layer.close(index);
			},
			end: function() { button.focus(); }
		});
	}
	return {parse:parse, format:format, parseObject:parseObject, extraButton:extraButton, finalMaskField:finalMaskField, hy2FinalMaskField:hy2FinalMaskField, edit:edit, editHy2FinalMask:editHy2FinalMask, syncHy2FinalMaskButton:syncHy2FinalMaskButton, buildHy2BaseFinalmask:buildHy2BaseFinalmask, mergeHy2Finalmask:mergeHy2Finalmask, diffHy2Finalmask:diffHy2Finalmask};
})();

// XDRIVE uses Xray's normal controls and raw textarea. Keep the complete document
// behind those controls so editing one field cannot discard another outbound.
var XdriveForm = (function() {
	var editors = Object.create(null);
	var parked = Object.create(null);
	function isDrive(doc) {
		var ob = get_xray_json_outbound(doc);
		return ob && ob.streamSettings && ob.streamSettings.network === 'xdrive';
	}
	// Follow the bundled core's XDriveConfig.Build, ValidateS3Config and storage constructors.
	function filled(value) { return typeof value === 'string' && value.length > 0; }
	function validHttpUrl(value) {
		if (!filled(value) || !/^https?:\/\/[^/?#\s]+/i.test(value) || /[\x00-\x1f\x7f]/.test(value)) return false;
		try {
			// The Go URL parser accepts a zone on an IPv6 literal.
			new URL(value.replace(/(\[[0-9a-f:.]+)%25[^\]]+\]/i,'$1]'));
			return true;
		} catch (e) { return false; }
	}
	function validConcurrency(value) {
		return value == null || (typeof value === 'number' && Math.floor(value) === value && value >= 0 && value <= 32767);
	}
	function validateS3(storage) {
		var s3 = storage.s3 || {}, secrets = storage.secrets || [];
		var endpoint = s3.endpoint;
		if (!validHttpUrl(endpoint) || /^https?:\/\/[^/?#]*@/i.test(endpoint) || /[?#\\]|%(?![\da-f]{2})/i.test(endpoint)) {
			return 'S3 Endpoint 请填写 HTTP(S) 地址，去掉凭据、查询参数和片段。';
		}
		if (s3.region != null && (typeof s3.region !== 'string' || /[\x00-\x20\x7f/,]/.test(s3.region))) {
			return 'S3 Region 不能含空格、逗号、斜杠或控制字符，可留空。';
		}
		if (!filled(s3.bucket) || /^[.]{1,2}$|[\\/\x00-\x1f\x7f]/.test(s3.bucket)) return 'S3 Bucket 请填写桶名，不能包含路径分隔符。';
		if (s3.pathStyle != null && typeof s3.pathStyle !== 'boolean') return 'S3 Path style 请选择 true、false 或默认值。';
		if (s3.pathStyle === false) {
			var host = endpoint.slice(endpoint.indexOf('//')+2).split(/[/:]/)[0];
			if (host.charAt(0) === '[' || /^(?:\d{1,3}\.){3}\d{1,3}$/.test(host) && host.split('.').every(function(n){return String(Number(n)) === n && Number(n) <= 255;})) {
				return 'S3 Endpoint 使用 IP 地址时，请将 Path style 设为 true 或默认值。';
			}
			if (/[^a-z0-9.-]|\.\.|^\.|\.$/.test(s3.bucket)) return 'Path style 为 false 时，Bucket 只能用小写字母、数字、短横线和点，点不能连续或位于首尾。';
		}
		var prefix = storage.remoteFolder;
		if (!filled(prefix) || /[\\\x00-\x1f\x7f]/.test(prefix) ||
			prefix.replace(/\/$/,'').split('/').some(function(part){return !part || part === '.' || part === '..';})) {
			return 'S3 存储前缀请填写相对路径，如 fancyss/data，不能含空路径段、反斜杠、. 或 .. 段。';
		}
		if (!Array.isArray(secrets) || !filled(secrets[0]) || /[ /,\t]/.test(secrets[0])) return '请填写 S3 Access Key ID，不能含空格、斜杠、逗号或制表符。';
		if (!filled(secrets[1])) return '请填写 S3 Secret Access Key。';
		if (secrets.length > 3) return 'S3 凭据仅支持 Access Key ID、Secret Access Key 和选填的 Session Token。';
		var labels = ['Access Key ID','Secret Access Key','Session Token'];
		for (var i=0; i<secrets.length; i++) {
			if (typeof secrets[i] !== 'string' || /[\x00-\x08\x0a-\x1f\x7f]/.test(secrets[i])) return 'S3 '+labels[i]+' 必须是单行字符串，不能含非法控制字符。';
		}
		return '';
	}
	// Check group structure only. Go also accepts syntax that JavaScript RegExp rejects.
	function hasCaptureGroup(pattern) {
		if (!filled(pattern)) return false;
		var depth = 0, capture = false;
		// Skip literal text, escapes and character classes (including POSIX classes).
		var groups = pattern.replace(/\\Q[\s\S]*?(?:\\E|$)|\\[\s\S]|\[\^?\]?(?:\\[\s\S]|\[:\w+:\]|[^\]\\])*\]/g,'');
		for (var i=0; i<groups.length; i++) {
			if (groups[i] === '(') {
				depth++;
				if (/^\(\?(?:[=!]|<[=!])/.test(groups.slice(i))) return false;
				if (groups[i+1] !== '?' || /^\(\?P?<\w+>/.test(groups.slice(i))) capture = true;
			} else if (groups[i] === ')' && --depth < 0) return false;
		}
		return depth === 0 && capture;
	}
	function validateTemplate(storage) {
		var tmpl = storage.template || {}, auth = tmpl.auth || {}, ops = ['put','get','delete','list'];
		var secrets = storage.secrets == null ? [] : storage.secrets;
		if (!Array.isArray(secrets) || secrets.some(function(v){return typeof v !== 'string';})) return '模板 secrets 请使用字符串数组。';
		for (var i=0; i<ops.length; i++) {
			var op = tmpl[ops[i]] || {}, label = ops[i].toUpperCase();
			// A variable can supply the host or even the complete operation URL.
			var url = filled(op.url) && op.url.replace(/\{(folder|secret(\d+)|name|prefix|data)\}/g,function(match,key,index) {
				if (index !== undefined) return secrets[index] || '';
				return key === 'folder' ? storage.remoteFolder || '' : 'example';
			});
			if (!validHttpUrl(url)) return '模板 '+label+' URL 在替换变量后必须是完整的 HTTP(S) 地址。';
			if (op.method != null && (typeof op.method !== 'string' || /[^!#$%&'*+.^_`|~0-9A-Za-z-]/.test(op.method))) {
				return '模板 '+label+' 方法请填写 HTTP 方法名（如 PROPFIND），或留空使用 GET。';
			}
		}
		if (!hasCaptureGroup(tmpl.list.namesRegex)) return '列表名称正则需要成对的括号和至少一个捕获组，第一个捕获组用于提取对象名。';
		if (tmpl.flatten != null && typeof tmpl.flatten !== 'boolean') return '扁平化对象名请选择 true、false 或默认值。';
		var header = (auth.header || {}).Authorization;
		if ((auth.type === 'static' || auth.type === 'oauth2') && header != null &&
			(typeof header !== 'string' || /[\x00-\x08\x0a-\x1f\x7f]/.test(header))) return 'Authorization 头请填写单行字符串。';
		if (auth.type && ['none','basic','static','oauth2'].indexOf(auth.type) < 0) return '模板认证方式请选择 none、static、basic 或 oauth2。';
		if (auth.type === 'oauth2' && !validHttpUrl(auth.tokenUrl)) return '使用 OAuth2 时请填写完整的 HTTP(S) Token URL。';
		return '';
	}
	function validateStorage(storage, mux) {
		if (mux.enabled !== true) return 'XDRIVE 的「启用 Mux」必须选择 true。';
		if (!validConcurrency(mux.concurrency)) return 'Mux 并发请填写 0–32767 的整数，或留空。';
		if (!validConcurrency(mux.xudpConcurrency)) return 'XUDP 并发请填写 0–32767 的整数，或留空。';
		if (mux.xudpProxyUDP443 === 'skip') return 'XDRIVE 的 xudpProxyUDP443 不支持 skip。';
		if (storage.remoteFolder != null && typeof storage.remoteFolder !== 'string') return '存储目录 / 前缀必须是字符串。';
		switch (storage.service) {
		case 's3': return validateS3(storage);
		case 'template': return validateTemplate(storage);
		case 'Google Drive':
		case 'google-drive':
			if (!filled(storage.remoteFolder) || /[\s/]/.test(storage.remoteFolder)) return 'Drive 目录 ID 请填写文件夹 ID，例如分享地址中 folders/ 后面的 ID。';
			var names = ['Client ID','Client Secret','Refresh Token'];
			for (var i=0; i<names.length; i++) {
				if (!Array.isArray(storage.secrets) || !filled(storage.secrets[i])) return '请填写 Google Drive 的 '+names[i]+'。';
			}
			return storage.secrets.length === 3 ? '' : 'Google Drive 只使用三项凭据。';
		case 'local':
			return filled(storage.remoteFolder) && storage.remoteFolder.indexOf('\0') < 0 ? '' : '请填写可读写的本地存储目录。';
		default: return '请选择 XDRIVE 存储后端。';
		}
	}
	function reset(prefix) {
		if (editors[prefix]) editors[prefix].remove();
		delete editors[prefix];
		delete parked[prefix];
	}
	function create(prefix, raw, keepCommon) {
		var doc = raw ? XrayJson.parse(raw) : {outbounds:[{
			protocol:'vless', settings:{vnext:[{users:[{}]}]},
			streamSettings:{network:'xdrive', security:'tls', xdriveSettings:{service:'s3'}},
			mux:{enabled:true, concurrency:8, xudpConcurrency:8}
		}]};
		var ob = get_xray_json_outbound(doc);
		if (!isDrive(doc) || ob.protocol !== 'vless' || !ob.settings || !Array.isArray(ob.settings.vnext) ||
			!ob.settings.vnext[0] || !Array.isArray(ob.settings.vnext[0].users) || !ob.settings.vnext[0].users[0]) {
			throw new Error('此配置没有可用表单编辑的 VLESS vnext 用户，请使用 Xray JSON 编辑。');
		}
		var anchor = $(E(prefix+'_xray_network')).closest('tr');
		var rows = $(), addedOptions = $(), common = [], secure = [], extra = [], dirty = !raw;
		var serviceDrafts = (parked[prefix] && parked[prefix].services) || Object.create(null);
		function get(path) {
			return path.split('.').reduce(function(parent, key) {
				return parent != null && Object.prototype.hasOwnProperty.call(parent,key) ? parent[key] : undefined;
			}, ob);
		}
		function set(path, value) {
			var keys = path.split('.'), parent = ob;
			keys.slice(0,-1).forEach(function(key,i) {
				if (parent[key] == null) parent[key] = /^\d+$/.test(keys[i+1]) ? [] : {};
				if (typeof parent[key] !== 'object') throw new Error('请在 Xray JSON 中检查 '+path+' 的字段类型。');
				parent = parent[key];
			});
			var key = keys[keys.length-1];
			if (value === undefined && !Array.isArray(parent)) delete parent[key];
			else parent[key] = value === undefined ? '' : value;
			dirty = true;
		}
		// Bind both existing Xray inputs and transport-only rows to individual paths.
		function bind(list, el, path, kind, seed, protocol) {
			var value = get(path);
			function display(v) {
				if (kind === 'flag') return v === true;
				if (kind === 'alpn') return Array.isArray(v) && v.indexOf(protocol) >= 0;
				if (v == null) return '';
				if (kind === 'object') return XrayJson.format(v);
				return Array.isArray(v) ? v.join(',') : String(v);
			}
			var checkbox = kind === 'flag' || kind === 'alpn';
			var prop = checkbox ? 'checked' : 'value';
			var original = display(value);
			if (!original && el.id === prefix+'_xray_network_security') original = 'none';
			if (!seed) {
				if (el.tagName === 'SELECT' && original && !Array.prototype.some.call(el.options,function(o){return o.value === original;})) {
					var option = new Option(original, original);
					el.add(option); addedOptions = addedOptions.add(option);
				}
				el[prop] = original;
				original = el[prop];
			}
			list.push(function() {
				var text = el[prop];
				if (text === original) return;
				var v = text === '' ? undefined : text;
				if (kind === 'number' && v !== undefined) {
					if (!/^\d+$/.test(text) || Number(text) > 9007199254740991) throw new Error($(el).closest('tr').find('th').text()+'需要非负整数。');
					v = Number(text);
				} else if (kind === 'bool' && v !== undefined) v = text === 'true';
				else if (kind === 'object' && v !== undefined) {
					v = XrayJson.parseObject(text);
				} else if (kind === 'alpn') {
					var protocols = Array.isArray(get(path)) ? get(path).slice() : [];
					protocols = protocols.filter(function(p){return p !== protocol;});
					if (text) protocols.push(protocol);
					v = protocols.length ? protocols : undefined;
				} else if (kind === 'list' && Array.isArray(value) && v !== undefined) v = text.split(',').map(function(p){return p.trim();});
				set(path,v);
				original = text;
			});
		}
		function shared(field, path, kind) {
			bind(common, E(prefix+'_'+field), path, kind, !raw || keepCommon);
		}
		shared('server','settings.vnext.0.address');
		if (!raw && !E(prefix+'_port').value) E(prefix+'_port').value = '443';
		shared('port','settings.vnext.0.port','number');
		shared('xray_uuid','settings.vnext.0.users.0.id');
		shared('xray_encryption','settings.vnext.0.users.0.encryption');
		if (!raw) E(prefix+'_xray_flow').value = '';
		shared('xray_flow','settings.vnext.0.users.0.flow');
		// New XDRIVE nodes start with TLS. Restored drafts and imported documents
		// own their security choice, including an explicit or implicit "none".
		bind(common, E(prefix+'_xray_network_security'), 'streamSettings.security', 'text', false);
		shared('xray_fm','streamSettings.finalmask','object');
		var securitySelect = E(prefix+'_xray_network_security');
		var otherSecurity = $(securitySelect.options).filter(function() {
			return !this.disabled && this.value && this.value !== 'tls' && this.value !== 'none';
		}).prop('disabled',true);
		function securityFields(seed) {
			secure = [];
			if (securitySelect.value !== 'tls') return;
			var base = 'streamSettings.tlsSettings.';
			function attach(field, key, kind) { bind(secure, E(prefix+'_xray_'+field), base+key, kind, seed); }
			attach('network_security_sni','serverName');
			attach('fingerprint','fingerprint');
			attach('pcs','pinnedPeerCertSha256','list');
			attach('vcn','verifyPeerCertByName','list');
			['h2','http'].forEach(function(k) {
				var el = E(prefix+'_xray_network_security_alpn_'+k);
				bind(secure, el, base+'alpn','alpn',seed,k === 'h2' ? 'h2' : 'http/1.1');
			});
		}
		securityFields(!raw || keepCommon);
		function collect() { common.concat(secure,extra).forEach(function(save){save();}); }
		function row(label, key, type, options) {
			// UI-only controls. All values below travel together in the node's xray_json.
			var id = 'xdrive_ui_'+prefix+'_'+key.replace(/\./g,'_');
			var spec = {title:'* ' + label, id:id, type:options?'select':(type==='password'?'password':'text'),
				options:options, class:'xdrive-field', data:{show:'xray_on x_json_off x_drive_on'}};
			var tr = $(createFormFields([spec]));
			tr.insertAfter(rows.length ? rows.last() : anchor);
			rows = rows.add(tr);
			var el = E(id);
			if (type === 'password') el.type = 'password';
			if (type === 'number') el.setAttribute('inputmode','numeric');
			return el;
		}
		function renderStorage() {
			rows.remove(); rows = $(); extra = [];
			function field(label,path,hint,kind,options) {
				var el = row(label,path,kind,options);
				el.title = hint;
				if (!options) el.placeholder = hint;
				bind(extra,el,path,kind,false);
				if (!options && kind !== 'number' && kind !== 'short') change_select_width(el,null,{min:152,max:438,valueOnly:true});
				return el;
			}
			field('启用 Mux','mux.enabled','XDRIVE 必须开启 Mux。','bool',['true','false']);
			field('Mux 并发','mux.concurrency','可留空，默认 128','number').title = '填写 0–32767 的整数。留空或填写 0–128 均按 128 运行。';
			field('XUDP 并发','mux.xudpConcurrency','可留空，沿用 Mux','number').title = '填写 0–32767 的整数。留空或填 0 时，UDP 沿用 Mux。';
			var base='streamSettings.xdriveSettings.';
			var service=get(base+'service') || '';
			var choices=['s3','google-drive','template','local'];
			var select=row('XDRIVE 存储后端','service','text',choices);
			if (choices.indexOf(service)<0) select.add(new Option(service,service));
			select.value=service;
			$(select).on('change',function() {
				var next=this.value;
				try { collect(); } catch(err) { this.value=service; alert(err.message); return; }
				var storage=get('streamSettings.xdriveSettings') || {};
				serviceDrafts[service]={};
				['remoteFolder','secrets','s3','template'].forEach(function(key) {
					if (Object.prototype.hasOwnProperty.call(storage,key)) serviceDrafts[service][key]=storage[key];
					delete storage[key];
				});
				set(base+'service',next);
				Object.keys(serviceDrafts[next] || {}).forEach(function(k){set(base+k,serviceDrafts[next][k]);});
				renderStorage();
			});
			var drive = service==='google-drive' || service==='Google Drive';
			if (service==='s3') {
				field('存储目录 / 前缀',base+'remoteFolder','必填，如 fancyss/data').title = '相对前缀，允许一个末尾斜杠，不能含空段、. 或 .. 段。';
				field('Endpoint',base+'s3.endpoint','必填，HTTP(S) 地址').title = '可带路径，不能带凭据、查询参数或片段。';
				field('Region',base+'s3.region','可留空，默认 us-east-1','short');
				field('Bucket',base+'s3.bucket','必填，存储桶名');
				field('Path style',base+'s3.pathStyle','默认开启路径式寻址；关闭时 Endpoint 必须使用域名。','bool',[['','默认（true）'],'true','false']);
				field('Access Key ID',base+'secrets.0','必填，访问密钥 ID','password');
				field('Secret Access Key',base+'secrets.1','必填，访问密钥','password');
				field('Session Token（选填）',base+'secrets.2','可留空，临时凭据用','password');
			} else if (drive) {
				field('Drive 目录 ID',base+'remoteFolder','必填，仅填文件夹 ID').title = '复制 Google Drive 文件夹链接中 folders/ 后的 ID。';
				field('Client ID',base+'secrets.0','必填，OAuth 客户端 ID','password');
				field('Client Secret',base+'secrets.1','必填，OAuth 客户端密钥','password');
				field('Refresh Token',base+'secrets.2','必填，OAuth 刷新令牌','password');
			} else if (service==='local') {
				field('本地存储目录',base+'remoteFolder','必填，可读写目录');
			} else if (service==='template') {
				field('存储目录 / 前缀',base+'remoteFolder','可留空，供 {folder} 使用');
				['put','get','delete','list'].forEach(function(op){
					field(op.toUpperCase()+' URL',base+'template.'+op+'.url','必填，支持模板变量').title =
						'完整的 HTTP(S) 地址。可用 {folder}、{secret0} 和 '+(op==='list' ? '{prefix}' : '{name}')+'。';
					field(op.toUpperCase()+' 方法',base+'template.'+op+'.method','可留空，默认 GET','short');
				});
				field('列表名称正则',base+'template.list.namesRegex','必填，至少一个捕获组').title = 'Go 正则表达式，第一个捕获组提取对象名。';
				field('扁平化对象名',base+'template.flatten','默认保留对象路径。','bool',[['','默认（false）'],'true','false']);
				var authType=field('认证方式',base+'template.auth.type','可留空，默认无认证。','text',[['','默认（无认证）'],'none','static','basic','oauth2']);
				field('Authorization 头',base+'template.auth.header.Authorization','可留空，按模板填写','password').title = 'static 或 oauth2 可用。可引用 {secret0}，oauth2 也可引用 {token}。';
				field('Basic 用户名',base+'template.auth.username','可留空，按 Basic 要求填');
				field('Basic 密码',base+'template.auth.password','可留空，按 Basic 要求填','password');
				var tokenUrl=field('OAuth Token URL',base+'template.auth.tokenUrl','');
				function updateTokenHint() {
					tokenUrl.title = tokenUrl.placeholder = authType.value === 'oauth2' ? '必填，HTTP(S) 令牌地址' : '可留空，仅 OAuth2 使用';
				}
				$(authType).on('change',updateTokenHint);
				updateTokenHint();
				for (var i=0; i<Math.max(1,(get(base+'secrets')||[]).length); i++) {
					field('secret'+i,base+'secrets.'+i,'可留空，供 {secret'+i+'} 使用','password');
				}
			}
		}
		E(prefix+'_xray_network').value = 'xdrive';
		renderStorage();
		return {
			text:function(){collect();return dirty?XrayJson.format(doc):raw;},
			remove:function(){rows.remove();otherSecurity.prop('disabled',false);addedOptions.remove();},
			securityChanged:function(){secure.forEach(function(save){save();});securityFields(false);},
			serviceDrafts:serviceDrafts
		};
	}
	function load(prefix) {
		reset(prefix);
		var toggle=E(prefix+'_xray_use_json'), input=E(prefix+'_xray_json');
		if (!toggle) return;
		if (!toggle.checked) {
			if (E(prefix+'_xray_network').value === 'xdrive') editors[prefix]=create(prefix,'');
			return;
		}
		if (!input.value) return;
		try {
			if (!isDrive(JSON.parse(input.value))) return;
			editors[prefix]=create(prefix,input.value);
			toggle.checked=false;
		} catch (e) { /* Incomplete imported configurations stay in the JSON textarea. */ }
	}
	function read(prefix) {
		if (E(prefix+'_xray_use_json').checked) return E(prefix+'_xray_json').value;
		if (E(prefix+'_xray_network').value!=='xdrive') return null;
		try {
			if (!editors[prefix]) editors[prefix]=create(prefix,'');
			return editors[prefix].text();
		} catch (err) { alert(err.message); return false; }
	}
	function change(el) {
		var match=el && /^(ss_node_table|ss_basic)_xray_(use_json|network|network_security)$/.exec(el.id);
		if (!match) return;
		var prefix=match[1], input=E(prefix+'_xray_json'), editor=editors[prefix];
		try {
			if (match[2]==='network_security') {
				if (editor) editor.securityChanged();
			} else if (match[2]==='network') {
				if (el.value==='xdrive') {
					if (!editor) editors[prefix]=create(prefix, parked[prefix] ? parked[prefix].text : '', true);
					delete parked[prefix];
				} else if (editor) {
					var stash={text:editor.text(), services:editor.serviceDrafts};
					reset(prefix);
					parked[prefix]=stash;
					input.value='';
				}
			} else if (el.checked) {
				if (editor) { input.value=editor.text(); editor.lastText=input.value; }
			} else if (input.value.trim()) {
				var parsed;
				try { parsed=JSON.parse(input.value); }
				catch (err) { if (editor) throw err; return; }
				if (!isDrive(parsed)) {
					if (editor) throw new Error('传输已在 JSON 中更改，请在 JSON 模式保存此配置。');
					return;
				}
				var cached=editor && editor.lastText===input.value ? editor.serviceDrafts : null;
				reset(prefix);
				editor=editors[prefix]=create(prefix,input.value);
				if (cached) Object.keys(cached).forEach(function(k){editor.serviceDrafts[k]=cached[k];});
			} else if (editor) {
				reset(prefix); E(prefix+'_xray_network').value='tcp';
			}
		} catch(err) {
			if (match[2]==='use_json') el.checked=!el.checked;
			if (match[2]==='network' && editor) el.value='xdrive';
			alert(err.message);
		}
	}
	return {load:load, reset:reset, change:change, read:read, validateStorage:validateStorage};
})();
