// The standalone UI is a second implementation of the B07 tier estimate.
// Feed it precisely the two snapshots used by the CLI, not a shared catalog.
import fs from 'node:fs';
import { computeApplyPlan } from '../../../../webs/src/shunt/schema.js';
const cases = JSON.parse(fs.readFileSync(0, 'utf8'));
const context = x => ({
  ...x,
  currentNode: x.nodes.find(n => n.id === x.mainId),
});
const output = {};
for (const [id, { running, candidate }] of Object.entries(cases)) {
  const old = context(running);
  const input = context(candidate);
  for (const [k, v] of Object.entries(old)) {
    input['running' + k[0].toUpperCase() + k.slice(1)] = v;
  }
  const plan = computeApplyPlan(running.profiles, candidate.profiles, input);
  output[id] = { ok: plan.ok, tier: plan.tier, services: plan.changedServices,
    mayInterrupt: plan.mayInterruptConnections, needsRestart: plan.needsRestart };
}
process.stdout.write(JSON.stringify(output));
