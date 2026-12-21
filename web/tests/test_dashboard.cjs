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
vm.runInContext("Date.now = () => 1760000000000", ctx);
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

// Friend-copy state must not equate a timestamp (or a missing warning) with verification.
for (const [copy, attempt, error, check, ok, kind, copyLabel, checkLabel, note] of [
  ["0","0","","0","","warn","No completed copy","Not checked yet","restore test"],
  ["0",String(now-20),"unreachable","0","","bad","No completed copy","Not checked yet","problem"],
  [String(now-100),String(now-100),"","0","","warn","min ago","Not checked yet","restore test"],
  [String(now-100),String(now-100),"",String(now-90),"0","bad","min ago","Problem reported","restore test"],
  [String(now-100),String(now-100),"",String(now-90),"1","neutral","min ago","OK reported","restore test"],
  [String(now-90),String(now-90),"",String(now-100),"1","warn","min ago","OK reported","newer copy"],
  [String(now-86400*3),String(now-86400*3),"",String(now-86400*3+10),"1","warn","ago","OK reported","restore test"],
  [String(now-10),String(now-10),"",String(now+1),"1","warn","min ago","Check status unknown","restore test"],
  ["bad","0","","0","","warn","Unknown","Not checked yet","restore test"],
  [String(now-100),String(now-50),"other",String(now-90),"1","bad","min ago","OK reported","problem"],
  [String(now-100),String(now-100),"",String(now-90),"","warn","min ago","Check result unknown","restore test"],
  [String(now-100),String(now-50),"",String(now-90),"1","warn","min ago","OK reported","restore test"],
]) {
  const result = run("buddyCopySummary(" + [copy,attempt,error,check,ok,now].map(x => JSON.stringify(x)).join(",") + ")");
  assert.equal(result.kind,kind);
  assert.ok(result.copyText.includes(copyLabel));
  assert.ok(result.checkText.includes(checkLabel));
  assert.ok(result.note.includes(note));
}
console.log("48 friend-copy state assertions passed");

// Cache inventory is not a device installation or signature assertion.
const cacheRows = [
  {key:"bippic-phone",state:"apk_only"},
  {key:"bipplay-phone",state:"cached",version:"0.26.0",build:251,sizeBytes:1240000},
  {key:"bipplay-tv",state:"invalid"},
].map(JSON.stringify);
const result = JSON.parse(run("JSON.stringify(appCacheSummary('bippic bipplay'," + JSON.stringify(cacheRows) + "))"));
assert.equal(result.length,4);
assert.equal(result[0].title,"APK without version metadata");
assert.equal(result[1].title,"Not reported");
assert.equal(result[2].title,"APK and metadata present");
assert.equal(result[2].kind,"neutral");
assert.equal(result[3].title,"Cache needs attention");
assert.equal(run("appCacheSummary('bippic',[])[0].title"),"Cache status unknown");
assert.equal(run("appCacheSummary('bipplay',[]).length"),2);
const broken = [{key:"bipplay-phone",state:"cached",version:"0.26.0",build:0,sizeBytes:1}].map(JSON.stringify);
assert.equal(run("appCacheSummary('bipplay',"+JSON.stringify(broken)+")[0].title"),"Cache status unknown");
const duplicate = [cacheRows[1],cacheRows[1]];
assert.equal(run("appCacheSummary('bipplay',"+JSON.stringify(duplicate)+")[0].title"),"Cache status unknown");
assert.equal(run("archiveSummary({last_backup:String("+now+"-60),last_backup_status:'running'},"+now+").title"),"Archive result pending");
console.log("10 cache inventory and pending archive assertions passed");
