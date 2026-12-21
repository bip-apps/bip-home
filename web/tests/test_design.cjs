// No dependencies. Run: node web/tests/test_design.cjs
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const dir = path.join(__dirname, "../app/static");
const css = fs.readFileSync(path.join(dir, "style.css"), "utf8");
const tokens = Object.fromEntries([...css.matchAll(/--([\w-]+):\s*(#[0-9A-Fa-f]{6})\b/g)].map(([, k, v]) => [k, v]));
const luminance = hex => {
  assert.match(hex, /^#[0-9a-f]{6}$/i);
  return [0.2126, 0.7152, 0.0722].reduce((sum, weight, i) => {
    const v = parseInt(hex.slice(1 + 2*i, 3 + 2*i), 16) / 255;
    return sum + weight * (v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4);
  }, 0);
};
const ratio = (a,b) => {
  const x = luminance(tokens[a]), y = luminance(tokens[b]);
  return (Math.max(x,y)+0.05)/(Math.min(x,y)+0.05);
};
const pairs = [
  ...["bg","surface","surface2"].flatMap(bg => ["text","muted","pic","play","ok","warn","bad"].map(fg => [fg,bg,4.5])),
  ["accent-ink","accent",4.5], ["control-line","bg",3], ["control-line","surface2",3],
  ["focus","bg",3], ["focus","surface",3], ["focus","surface2",3],
];
for (const [a,b,min] of pairs) assert.ok(ratio(a,b)>=min, a+" on "+b+" = "+ratio(a,b));
console.log(pairs.length + " design-token contrast checks passed");

// Minimal DOM mock exercises the real navigation renderer without any server or browser.
const ctx = vm.createContext({window:{addEventListener(){}}, Node: class Node {}});
vm.runInContext(`
class E extends Node {
  constructor(tag) { super(); this.tag=tag; this.attrs={}; this.children=[]; }
  setAttribute(k,v){ this.attrs[k]=v; }
  getAttribute(k){ return this.attrs[k] ?? null; }
  append(x){ this.children.push(x); }
  replaceChildren(...nodes){ this.children=nodes; }
  contains(node){ return this.children.includes(node); }
  focus(){ document.activeElement=this; }
}
const elements={main:new E("main"),tabs:new E("nav")};
const document={getElementById:k=>elements[k],createElement:tag=>new E(tag),activeElement:null};
`, ctx);
const source = fs.readFileSync(path.join(dir, "app.js"), "utf8");
vm.runInContext(source.replace(/\nboot\(\);\s*$/, ""), ctx);
const run = expression => vm.runInContext(expression, ctx);
run('renderTabs("status")');
assert.equal(run("tabsEl.children.length"), 7);
assert.equal(run("tabsEl.children.filter(x => x.getAttribute('aria-current') === 'page').length"), 1);
assert.equal(run("tabsEl.children[1].getAttribute('aria-label')"), "Invite someone");
assert.equal(run("tabsEl.children[2].getAttribute('aria-label')"), "Connect a device");
assert.equal(run("document.activeElement"), null);
run('tabsEl.children[1].focus(); renderTabs("invite")');
assert.equal(run("document.activeElement.getAttribute('href')"), "#invite");
assert.equal(run("document.activeElement.getAttribute('aria-current')"), "page");
console.log("7 navigation semantics/focus checks passed");
