function readXdriveImportFile(input) {
	if (!input.files.length) return;
	var reader = new FileReader();
	reader.onload = function() { $('#submgr_uri_input').val(reader.result); };
	reader.onerror = function() { alert('读取 JSON 文件失败。'); };
	reader.readAsText(input.files[0]);
}

// The complete node document is the editable model. Only changed controls write to it.
function openXdriveEditor(prefix) {
	var output = E(prefix + '_xray_json');
	var custom = E(prefix + '_xray_use_json');
	var raw = custom.checked ? output.value.trim() : '';
	var draft;
	var serviceDrafts = Object.create(null);
	var jsonTokens = /"(?:\\.|[^"\\])*"|-?(?:0|[1-9]\d*)(?:\.\d+)?(?:[eE][+-]?\d+)?/g;

	// Keep the original spelling of numeric literals outside the edited controls.
	// JSON.parse alone rounds large integers in otherwise unrelated extensions.
	function NumericLiteral(text) { this.text = text; }
	NumericLiteral.prototype.toString = function() { return this.text; };

	function formatDraft() {
		var numbers = [];
		var encoded = JSON.stringify(draft, function(key, value) {
			if (value instanceof NumericLiteral) {
				numbers.push(value.text);
				return 0;
			}
			if (typeof value === 'number') numbers.push(String(value));
			return value;
		}, 2);
		var i = 0;
		return encoded.replace(jsonTokens, function(token) { return token[0] === '"' ? token : numbers[i++]; });
	}

	function emptyConfig() {
		return {outbounds: [{
			protocol: 'vless',
			settings: {vnext: [{address: '', port: 443, users: [{id: '', encryption: ''}]}]},
			streamSettings: {network: 'xdrive', security: 'tls', xdriveSettings: {service: 's3'}},
			mux: {enabled: true, concurrency: 8, xudpConcurrency: 8}
		}]};
	}
	function parse(text) {
		var doc = JSON.parse(text);
		var numbers = [];
		var indexed = text.replace(jsonTokens, function(token) {
			if (token[0] === '"') return token;
			numbers.push(token);
			return String(numbers.length - 1);
		});
		if (numbers.some(function(s) { return String(Number(s)) !== s; })) {
			doc = JSON.parse(indexed, function(key, value) {
				if (typeof value !== 'number') return value;
				var s = numbers[value];
				return String(Number(s)) === s ? Number(s) : new NumericLiteral(s);
			});
		}
		var ob = get_xray_json_outbound(doc);
		if (!ob || ob.protocol !== 'vless' || !ob.streamSettings || ob.streamSettings.network !== 'xdrive' ||
			!ob.settings || !Array.isArray(ob.settings.vnext) || !ob.settings.vnext[0] ||
			!Array.isArray(ob.settings.vnext[0].users) || !ob.settings.vnext[0].users[0]) {
			throw new Error('请选择包含 VLESS vnext 和 XDRIVE 传输的客户端出站。');
		}
		return doc;
	}
	try {
		draft = raw ? parse(raw) : emptyConfig();
	} catch (err) {
		alert(err.message);
		return;
	}

	var box = $('<div class="xdrive-editor"></div>');
	var modes = $('<div></div>').appendTo(box);
	var formButton = $('<button type="button" class="ss_btn">表单</button>').appendTo(modes);
	var jsonButton = $('<button type="button" class="ss_btn">完整 JSON</button>').appendTo(modes);
	var form = $('<div class="xdrive-fields"></div>').appendTo(box);
	var json = $('<textarea class="xdrive-raw" aria-label="完整 JSON" spellcheck="false"></textarea>').hide().appendTo(box);
	var error = $('<div role="alert" class="xdrive-error"></div>').appendTo(box);
	var inJson = false;
	var changed = false;
	var controls = [];

	function property(parent, key) {
		return Object.prototype.hasOwnProperty.call(parent, key) ? parent[key] : undefined;
	}
	function field(label, path, type, choices) {
		var ob = get_xray_json_outbound(draft);
		var steps = path.split('.');
		var value = ob;
		steps.forEach(function(key) { value = value == null ? undefined : property(value, key); });
		var row = $('<label></label>').appendTo(form);
		$('<span></span>').text(label).appendTo(row);
		var control = choices ? $('<select></select>') : $('<input>').attr('type', type || 'text');
		if (choices) {
			choices = choices.slice();
			if (value != null && choices.indexOf(String(value)) < 0) choices.push(String(value));
			choices.forEach(function(item) { $('<option></option>').val(item).text(item || '默认').appendTo(control); });
		}
		control.attr({'data-path':path, autocomplete:'off', spellcheck:'false'}).appendTo(row);
		control.val(value == null ? '' : String(value));
		var original = control.val();
		controls.push(function() {
			var text = control.val();
			if (text === original) return;
			var replacement = text;
			if (type === 'number' && text !== '') {
				replacement = Number(text);
				if (!isFinite(replacement) || replacement < 0 || Math.floor(replacement) !== replacement) throw new Error(label + '需要非负整数。');
			}
			if (type === 'boolean' && text !== '') replacement = text === 'true';
			var parent = ob;
			steps.slice(0, -1).forEach(function(key, i) {
				if (parent[key] == null) parent[key] = /^\d+$/.test(steps[i+1]) ? [] : {};
				if (typeof parent[key] !== 'object') throw new Error(label + '的上级字段类型有误，请检查完整 JSON。');
				parent = parent[key];
			});
			var key = steps[steps.length - 1];
			if (text === '' && !Array.isArray(parent)) delete parent[key];
			else parent[key] = replacement;
			original = text;
			changed = true;
		});
		return control;
	}
	function collect() {
		controls.forEach(function(saveField) { saveField(); });
	}
	function render() {
		form.empty();
		controls = [];
		var ob = get_xray_json_outbound(draft);
		var stream = ob.streamSettings;
		var storage = stream.xdriveSettings || {};
		var base = 'streamSettings.xdriveSettings.';
		field('地址', 'settings.vnext.0.address');
		field('端口', 'settings.vnext.0.port', 'number');
		field('UUID', 'settings.vnext.0.users.0.id');
		field('VLESS encryption', 'settings.vnext.0.users.0.encryption');
		field('传输安全', 'streamSettings.security', 'text', ['', 'tls', 'none']);
		field('TLS 服务器名称', 'streamSettings.tlsSettings.serverName');
		field('Mux 并发', 'mux.concurrency', 'number');
		field('XUDP 并发', 'mux.xudpConcurrency', 'number');
		var row = $('<label><span>存储后端</span></label>').appendTo(form);
		var select = $('<select data-path="service"></select>').appendTo(row);
		var backends = ['s3','google-drive','template','local'];
		if (backends.indexOf(storage.service) < 0 && storage.service) backends.push(storage.service);
		backends.forEach(function(v) { $('<option></option>').text(v).val(v).appendTo(select); });
		select.val(storage.service || '');
		select.on('change', function() {
			try {
				collect();
				storage = stream.xdriveSettings || (stream.xdriveSettings = {});
				var previous = storage.service;
				var next = this.value;
				serviceDrafts[previous] = {};
				['remoteFolder','secrets','s3','template'].forEach(function(k) {
					if (property(storage,k) !== undefined) serviceDrafts[previous][k] = storage[k];
					delete storage[k];
				});
				$.extend(storage, serviceDrafts[next] || {});
				storage.service = next;
				changed = true;
				error.text('');
				render();
			} catch (err) { this.value = storage.service; error.text(err.message); }
		});
		field(storage.service === 'google-drive' || storage.service === 'Google Drive' ? 'Drive 目录 ID' : '存储目录 / 前缀', base + 'remoteFolder');
		if (storage.service === 's3') {
			field('Endpoint',base+'s3.endpoint');
			field('Region',base+'s3.region');
			field('Bucket',base+'s3.bucket');
			field('Path style',base+'s3.pathStyle','boolean',['','true','false']);
			['Access Key ID','Secret Access Key','Session Token（选填）'].forEach(function(label,i) { field(label,base+'secrets.'+i,'password'); });
		} else if (storage.service === 'google-drive' || storage.service === 'Google Drive') {
			['Client ID','Client Secret','Refresh Token'].forEach(function(label,i) { field(label,base+'secrets.'+i,'password'); });
		} else if (storage.service === 'template') {
			['put','get','delete','list'].forEach(function(op) {
				field(op.toUpperCase()+' URL',base+'template.'+op+'.url');
				field(op.toUpperCase()+' 方法',base+'template.'+op+'.method');
			});
			field('列表名称正则',base+'template.list.namesRegex');
			field('扁平化对象名',base+'template.flatten','boolean',['','true','false']);
			field('认证方式',base+'template.auth.type','text',['','none','static','basic','oauth2']);
			field('Authorization 头',base+'template.auth.header.Authorization','password');
			field('Basic 用户名',base+'template.auth.username');
			field('Basic 密码',base+'template.auth.password','password');
			field('OAuth Token URL',base+'template.auth.tokenUrl');
			var count = Math.max(1,(storage.secrets || []).length);
			for (var i=0; i<count; i++) field('secret'+i,base+'secrets.'+i,'password');
		}
	}
	function switchMode(toJson) {
		if (inJson === toJson) return;
		try {
			if (toJson) {
				collect();
				json.val(!changed && raw ? raw : formatDraft());
			} else {
				var next = json.val();
				draft = parse(next);
				if (next !== raw) serviceDrafts = Object.create(null);
				raw = next;
				changed = false;
				render();
			}
			inJson = toJson;
			form.toggle(!toJson); json.toggle(toJson);
			formButton.prop('disabled',!toJson); jsonButton.prop('disabled',toJson);
			error.text('');
		} catch (err) { error.text(err.message); }
	}
	formButton.prop('disabled',true).on('click',function() { switchMode(false); });
	jsonButton.on('click',function() { switchMode(true); });
	$('<button type="button" class="ss_btn">导出原始 JSON</button>').appendTo(modes).on('click', function() {
		try {
			var text;
			if (inJson) { text = json.val(); parse(text); }
			else { collect(); text = changed || !raw ? formatDraft() : raw; }
			var name = E(prefix + '_name');
			downloadNodeJson(text, (name && name.value) || "XDRIVE");
			error.text('');
		} catch (err) { error.text(err.message); }
	});
	render();
	box.hide().appendTo(document.body);
	layer.open({
		type:1, title:'XDRIVE 节点配置', shadeClose:false, area:[$(window).width()<700 ? '94%' : '660px','80%'],
		content:box, btn:['应用到节点','取消'],
		yes:function(index) {
			try {
				if (inJson) { raw=json.val(); draft=parse(raw); }
				else { collect(); if (changed || !raw) raw=formatDraft(); }
				var message=validate_xray_node_json(raw);
				if (message) throw new Error(message);
				output.value=raw;
				custom.checked=true;
				verifyFields(custom);
				layer.close(index);
			} catch (err) { error.text(err.message); }
		},
		end:function() { box.remove(); }
	});
}
