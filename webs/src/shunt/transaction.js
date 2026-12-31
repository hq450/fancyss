import { SCHEMA_VERSION, normalizeProfiles, validateProfileStructure } from './schema.js';

export const snapshot = value => JSON.parse(JSON.stringify(value));
export const isRevision = value => Number.isSafeInteger(value) && value >= 0;

export function bridgeReady(bridge, production = false) {
  // Bridge protocol v2 predates the ordered devices schema. A host must
  // explicitly support writing it before this editor is allowed to load.
  return bridge?.bridgeVersion === 2 && bridge.profileSchemaVersion === SCHEMA_VERSION && !(production && bridge.isMock) &&
    ['loadProfiles', 'planChanges', 'saveProfiles', 'applyChanges', 'getMainMode', 'getNodes', 'getPresets']
      .every(key => typeof bridge[key] === 'function');
}

export function profileContent(profile) {
  const { rev, updated_at, ...content } = profile;
  return JSON.stringify(content);
}

// Never feed a missing or malformed snapshot to the default-filling normalizer.
export function readLoadedProfiles(res) {
  if (res?.status === 'future_schema' || [res?.schemaVersion, res?.profiles?.version, res?.appliedProfiles?.version].some(v => Number.isSafeInteger(v) && v > SCHEMA_VERSION)) {
    return { error: 'future_schema', message: '配置版本高于当前前端支持的版本，已进入只读保护模式。' };
  }
  if (['not_initialized', 'empty', 'corrupted'].includes(res?.status)) {
    const fallback = {
      not_initialized: '设备还没有高级分流档案，等待初始化。',
      empty: '档案为空，不能按无设备的配置加载。',
      corrupted: '档案校验失败，保留现有配置。',
    };
    return { error: res.status, issues: res.errors || [], message: res.message || res.errors?.[0]?.message || fallback[res.status] };
  }
  if (res?.ok !== true || res.status !== 'ok' || res.schemaVersion !== SCHEMA_VERSION) {
    return { error: 'error', message: res?.message || '未取得有效的高级分流配置，请检查宿主版本与初始化状态。' };
  }
  const { savedRev, appliedRev, runtimeState } = res;
  const applied = res.appliedProfiles === undefined && savedRev === appliedRev ? res.profiles : res.appliedProfiles;
  if (res.profiles?.version !== res.schemaVersion) {
    return { error: 'corrupted', message: '档案内容与声明的版本不一致。' };
  }
  if (!isRevision(savedRev) || !isRevision(appliedRev) || savedRev < appliedRev ||
      !['applied', 'draft_pending', 'rolled_back', 'rollback_failed', 'disabled'].includes(runtimeState) ||
      (runtimeState === 'applied' && savedRev !== appliedRev)) {
    return { error: 'error', message: '无法核实配置修订号或运行状态，请稍后重试。' };
  }
  for (const [profile, rev] of [[res.profiles, savedRev], [applied, appliedRev]]) {
    if (!profile || profile.version !== SCHEMA_VERSION || (profile.rev != null && profile.rev !== rev)) {
      return { error: 'corrupted', message: '已保存配置或运行快照缺失，或版本不符。' };
    }
    const result = validateProfileStructure(profile);
    if (!result.ok) return { error: 'corrupted', issues: result.issues, message: result.errors[0] || '配置结构无效。' };
  }
  if (savedRev === appliedRev && profileContent(res.profiles) !== profileContent(applied)) {
    return { error: 'corrupted', message: '同一修订的运行快照和已保存配置不一致。' };
  }
  try {
    const saved = normalizeProfiles({ ...res.profiles, rev: savedRev });
    const running = savedRev === appliedRev ? snapshot(saved) : normalizeProfiles({ ...applied, rev: appliedRev });
    return { saved, running };
  } catch (err) {
    return { error: 'corrupted', issues: err.issues || [], message: err.message || '设备配置解析失败，原配置未改动。' };
  }
}

// Exclude live measurements. A stats tick must not invalidate a confirmed plan.
export { planContextKey } from './planContext.js';

export function runningContextReady(ctx) {
  return Boolean(ctx && ctx.ok !== false && ctx.routingCompiled !== false &&
    [1, 2, 3, 5, 6, 7].includes(ctx.mainMode) && typeof ctx.proxyIpv6 === 'boolean' &&
    Array.isArray(ctx.nodes) && ((ctx.awaitingNode === true && ctx.currentNode === null) ||
      (ctx.currentNode?.id && ctx.nodes.some(n => n?.id === ctx.currentNode.id))) &&
    Array.isArray(ctx.presets) && ctx.capabilities && typeof ctx.capabilities === 'object' && !Array.isArray(ctx.capabilities));
}

export function planMatches(plan, tx) {
  if (!plan || plan.baseRev !== tx.baseRev) return false;
  if (plan.ok === true && plan.routingCompiled === false) return false;
  const needsToken = plan.ok === true || plan.canSaveDraft === true;
  if (needsToken) {
    if (plan.appliedRev !== undefined && plan.appliedRev !== tx.appliedRev) return false;
    if (typeof plan.planId !== 'string' || !plan.planId) return false;
  } else {
    if (plan.appliedRev !== undefined && plan.appliedRev !== null && plan.appliedRev !== tx.appliedRev) return false;
    if (plan.planId !== undefined && plan.planId !== null && (typeof plan.planId !== 'string' || !plan.planId)) return false;
  }
  return (plan.catalogRev === undefined || plan.catalogRev === tx.context?.catalogRev) &&
    (plan.rulesetRev === undefined || plan.rulesetRev === tx.context?.rulesetRev) &&
    typeof plan.candidateDigest === 'string' && !!plan.candidateDigest &&
    Array.isArray(plan.errors) && Array.isArray(plan.warnings) && Array.isArray(plan.affectedDevices);
}

const TERMINAL_ERROR_STATUSES = [
  'conflict',
  'failed',
  'failed_rolled_back',
  'failed_rollback_error',
  'corrupted',
  'not_initialized',
  'future_schema',
  'error',
  'denied',
];

export function validReceipt(res, tx) {
  if (!res || res.requestId !== tx.requestId) return false;
  if (res.ok === true) {
    if (res.candidateDigest !== tx.candidateDigest || res.baseRev !== tx.baseRev || res.planId !== tx.planId) {
      return false;
    }
    return ['applied', 'noop'].includes(res.status) && isRevision(res.appliedRev) &&
      res.appliedRev === res.savedRev && res.savedRev >= tx.baseRev &&
      (res.status === 'noop' || res.savedRev > tx.appliedRev);
  }
  if (res.ok !== false || !TERMINAL_ERROR_STATUSES.includes(res.status)) return false;
  if (res.baseRev !== undefined && res.baseRev !== null && res.baseRev !== tx.baseRev) return false;
  if (res.planId !== undefined && res.planId !== null && res.planId !== tx.planId) return false;
  if (res.candidateDigest !== undefined && res.candidateDigest !== null && res.candidateDigest !== tx.candidateDigest) return false;
  return true;
}
