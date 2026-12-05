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
	return {parse:parse, format:format, parseObject:parseObject, extraButton:extraButton, finalMaskField:finalMaskField, edit:edit};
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
			function field(label,path,kind,options) {
				var el = row(label,path,kind,options);
				bind(extra,el,path,kind,false);
				if (!options && kind !== 'number' && kind !== 'short') fit_node_text_input(el);
			}
			field('启用 Mux','mux.enabled','bool',['true','false']);
			field('Mux 并发','mux.concurrency','number');
			field('XUDP 并发','mux.xudpConcurrency','number');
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
			field(drive?'Drive 目录 ID':'存储目录 / 前缀',base+'remoteFolder');
			if (service==='s3') {
				field('Endpoint',base+'s3.endpoint'); field('Region',base+'s3.region','short'); field('Bucket',base+'s3.bucket');
				field('Path style',base+'s3.pathStyle','bool',['','true','false']);
				['Access Key ID','Secret Access Key','Session Token（选填）'].forEach(function(label,i){field(label,base+'secrets.'+i,'password');});
			} else if (drive) {
				['Client ID','Client Secret','Refresh Token'].forEach(function(label,i){field(label,base+'secrets.'+i,'password');});
			} else if (service==='template') {
				['put','get','delete','list'].forEach(function(op){
					field(op.toUpperCase()+' URL',base+'template.'+op+'.url');
					field(op.toUpperCase()+' 方法',base+'template.'+op+'.method','short');
				});
				field('列表名称正则',base+'template.list.namesRegex');
				field('扁平化对象名',base+'template.flatten','bool',['','true','false']);
				field('认证方式',base+'template.auth.type','text',['','none','static','basic','oauth2']);
				field('Authorization 头',base+'template.auth.header.Authorization','password');
				field('Basic 用户名',base+'template.auth.username');
				field('Basic 密码',base+'template.auth.password','password');
				field('OAuth Token URL',base+'template.auth.tokenUrl');
				for (var i=0; i<Math.max(1,(get(base+'secrets')||[]).length); i++) field('secret'+i,base+'secrets.'+i,'password');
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
	return {load:load, reset:reset, change:change, read:read};
})();
