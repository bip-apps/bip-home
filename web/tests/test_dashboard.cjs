// Run: node web/tests/test_dashboard.cjs (no browser or dependency installs).
const assert = require("node:assert/strict");
const vm = require("node:vm");
const fs = require("node:fs");
const path = require("node:path");
const source = fs.readFileSync(path.join(__dirname, "../app/static/app.js"), "utf8");
const ctx = vm.createContext({
  document: { getElementById: () => ({}) }, window: { addEventListener() {} },
});
vm.runInContext(source.replace(/\nboot\(\);\s*$/, ""), ctx);
const run = (expression) => vm.runInContext(expression, ctx);
const now = 1760000000;
for (const [last, status, title] of [
  ["0", "", "No archive yet"],
  ["", "", "Archive status unknown"],
  ["garbage", "ok", "Archive status unknown"],
  [String(now+1), "ok", "Archive status unknown"],
  [String(now-3600), "failed parts: 2", "Archive incomplete"],
  [String(now-3600), "", "Archive result unknown"],
  [String(now-48*3600), "ok", "Archive is overdue"],
  [String(now-3600), "ok", "Archive reported OK"],
]) {
  assert.equal(run("archiveSummary(" + JSON.stringify({last_backup:last,last_backup_status:status}) + "," + now + ").title"), title);
}
for (const [rc,log,kind] of [
  [0,"  [ok] service up","ok"],[0,"  [!] same disk","warn"],[0,"[x] failed","warn"],
  [1,"[ok] partial","warn"],[0,"", "warn"],
]) {
  assert.equal(run("healthSummary(" + JSON.stringify({rc,log}) + ").kind"), kind);
}
console.log("13 dashboard state assertions passed");
