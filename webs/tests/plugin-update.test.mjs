import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import {
  compareSemver,
  versionCompare,
  formatUpdateMirrorLabel,
  formatDownloadChannelSummary,
  isValidCustomMirrorUrl,
} from '../src/runtime/utils.js';
import { HINTS } from '../src/shunt/hints.js';

const ROOT = path.resolve(import.meta.dirname, '..');

test('SemVer comparison handles pure 3-part versions and prerelease tags', () => {
  assert.equal(compareSemver('3.7.1', '3.7.0'), 1);
  assert.equal(compareSemver('3.7.0', '3.7.0'), 0);
  assert.equal(compareSemver('3.6.11', '3.7.0'), -1);
  assert.equal(compareSemver('3.7.1', '3.7.1-rc.1'), 1);
  assert.equal(compareSemver('3.7.1-rc.1', '3.7.1'), -1);
  assert.equal(compareSemver('3.7.1-beta.10', '3.7.1-beta.2'), 1);
  assert.equal(compareSemver('3.7.1-rc.1', '3.7.1-beta.10'), 1);
  assert.equal(compareSemver('3.7.1-alpha.1', '3.7.0'), 1);
  assert.equal(versionCompare('3.7.1', '3.7.0'), true);
  assert.equal(versionCompare('3.7.0', '3.7.0'), false);
  assert.equal(versionCompare('3.7.1-rc.1', '3.7.1'), false);
  assert.equal(versionCompare('3.7.1', '3.7.1-rc.1'), true);
});

test('download channel summary & custom mirror URL validation', () => {
  assert.equal(formatUpdateMirrorLabel('auto'), '自动选择');
  assert.equal(formatUpdateMirrorLabel('ghfast'), 'ghfast.top 反代');
  assert.equal(formatUpdateMirrorLabel('ghproxy'), 'gh-proxy.com 反代');
  assert.equal(
    formatDownloadChannelSummary({ proxy: true, mirror: 'auto' }),
    '插件代理（SOCKS5） · 自动选择'
  );
  assert.equal(
    formatDownloadChannelSummary({ proxy: false, mirror: 'ghfast' }),
    '直连（不走代理） · ghfast.top 反代'
  );
  assert.equal(isValidCustomMirrorUrl(''), true);
  assert.equal(isValidCustomMirrorUrl('https://cf.example.com/'), true);
  assert.equal(isValidCustomMirrorUrl('https://cf.example.com/{url}'), true);
  assert.equal(isValidCustomMirrorUrl('http://insecure.example.com/'), false);
  assert.equal(isValidCustomMirrorUrl('https://bad.example.com/;id'), false);
  assert.equal(isValidCustomMirrorUrl('https://bad.example.com/ with space'), false);
});

test('update modals, hints, and static download summaries are wired across shell, addons, xray, and rules', () => {
  assert.ok(HINTS.addons_github_download, 'missing addons_github_download hint');
  assert.ok(HINTS.update_channel_hint, 'missing update_channel_hint hint');
  assert.ok(HINTS.update_downgrade, 'missing update_downgrade hint');

  const appShell = fs.readFileSync(path.join(ROOT, 'src/components/AppShell.vue'), 'utf8');
  assert.match(appShell, /fssUi\.openPluginUpdate\(\)/);
  assert.doesNotMatch(appShell, /:disabled="isEmptyNodeMode"[\s\S]{0,160}检查更新/);

  const overlays = fs.readFileSync(path.join(ROOT, 'src/components/GlobalOverlays.vue'), 'utf8');
  assert.match(overlays, /PluginUpdateModal/);
  assert.match(overlays, /DownloadSourceModal/);

  const addons = fs.readFileSync(path.join(ROOT, 'src/components/AddonsApp.vue'), 'utf8');
  assert.match(addons, /fssUi\.openDownloadSource\(\)/);
  assert.match(addons, /addons_github_download/);

  const xrayModal = fs.readFileSync(path.join(ROOT, 'src/components/XrayUpdateModal.vue'), 'utf8');
  assert.match(xrayModal, /downloadChannelSummary/);
  assert.match(xrayModal, /fssUi\.openDownloadSource\(\)/);

  const updApp = fs.readFileSync(path.join(ROOT, 'src/components/UpdateManagerApp.vue'), 'utf8');
  assert.match(updApp, /downloadChannelSummary/);
  assert.match(updApp, /fssUi\.openDownloadSource\(\)/);
});
