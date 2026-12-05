// Run with node scripts/tests/xdrive-form.js.
const assert = require('assert');
const fs = require('fs');
const path = require('path');
const vm = require('vm');
const context = {URL};
vm.runInNewContext(fs.readFileSync(path.join(__dirname, '../../fancyss/res/ss-xdrive.js'), 'utf8'), context);
const validate = context.XdriveForm.validateStorage;
const mux = {enabled:true};
const local = {service:'local', remoteFolder:'folder with spaces'};
const s3 = {service:'s3', remoteFolder:'folder/nested/', secrets:['key','secret+ /%'], s3:{endpoint:'https://s3.example:8443/path', bucket:'test'}};
const drive = {service:'Google Drive', remoteFolder:'drive-id', secrets:['client','secret','refresh']};
const template = {service:'template', secrets:['https://storage.example'], template:{
	put:{url:'{secret0}/{name}', method:'PUT'}, get:{url:'{secret0}/{name}'}, delete:{url:'{secret0}/{name}'},
	list:{url:'{secret0}/?p={prefix}', method:'PROPFIND', namesRegex:'(?i)(?P<name>[[:alpha:]]+)'}
}};
function check(fixture, field, value, message) {
	const storage = JSON.parse(JSON.stringify(fixture));
	const keys = field.split('.');
	const target = keys.slice(0,-1).reduce((parent,key)=>parent[key],storage);
	target[keys.pop()] = value;
	assert(message.test(validate(storage,mux)),field);
}
for (const fixture of [local,s3,drive,template]) assert.strictEqual(validate(fixture,mux),'');
for (const key of ['concurrency','xudpConcurrency']) {
	for (const n of [null,0,8,128,32767]) assert.strictEqual(validate(local,{enabled:true,[key]:n}),'');
	for (const n of [-1,32768,1.5,'8']) assert(validate(local,{enabled:true,[key]:n}).includes('32767'));
}
check(s3,'s3.endpoint','https://user:pass@s3.example',/Endpoint/);
for (const endpoint of ['s3.example','https://','https://s3.example?','https://s3.example/path#tag']) check(s3,'s3.endpoint',endpoint,/Endpoint/);
for (const folder of ['','/root','a//b','a/../b','./a','a//','a\\b']) check(s3,'remoteFolder',folder,/前缀/);
check(s3,'s3.region','bad region',/Region/);
check(s3,'s3.bucket','test/path',/Bucket/);
check(s3,'secrets.0','key/id',/Access Key ID/);
check(s3,'secrets.1','one\ntwo',/Secret Access Key/);
check(s3,'secrets.2','',/^$/);
for (const host of ['127.0.0.1','[::1]']) {
	const storage = Object.assign({},s3,{s3:{endpoint:'http://'+host+':9000',bucket:'My_bucket'}});
	check(storage,'s3.pathStyle',true,/^$/);
	check(storage,'s3.pathStyle',false,/Path style/);
}
check(Object.assign({},s3,{s3:Object.assign({},s3.s3,{pathStyle:false})}),'s3.bucket','bad..bucket',/Bucket/);
check(drive,'remoteFolder','https://drive.google.com/drive/folders/id',/目录 ID/);
check(drive,'secrets.2','',/Refresh Token/);
check(template,'template.put.method','',/^$/);
check(template,'template.put.method','P UT',/PUT 方法/);
check(template,'template.get.url','file:///foo',/GET URL/);
check(template,'template.auth',{type:'basic'},/^$/);
check(template,'template.auth',{type:'oauth2'},/Token URL/);
check(template,'template.auth',{type:'oauth2',tokenUrl:'https://auth.example/token'},/^$/);
check(template,'template.auth',{type:'static',header:{Authorization:'x\ny'}},/Authorization/);
for (const re of ['(.+)', '(?:prefix)(?<n>[^/]+)', '\\Q()\\E[(](a)', '([]()a])', '(?i)(one)(two)']) {
	check(template,'template.list.namesRegex',re,/^$/);
}
for (const re of ['', '(?:name)', '\\(name\\)', '[()]', '\\Q(a)\\E', '(a', '(a))','(?<=a)(b)']) {
	check(template,'template.list.namesRegex',re,/捕获组/);
}
console.log('XDRIVE form validation passed for S3, Drive, template, local and Mux.');
