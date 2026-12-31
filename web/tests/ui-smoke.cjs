const fs = require("fs"), vm = require("vm"), assert = require("node:assert/strict");
class Element {
 constructor(tag){this.tag=tag;this.children=[];this.attrs={};this.handlers={};this._text="";this.className="";this.value="";this.classList={add:x=>{},remove:x=>{},contains:x=>false};}
 setAttribute(k,v){this.attrs[k]=v;if(k==="value")this.value=v;}
 append(...kids){for(const k of kids){if(k instanceof Element)k.parentElement=this;this.children.push(k);}}
 replaceChildren(...kids){this.children=[];this.append(...kids);}
 addEventListener(event, fn){this.handlers[event]=fn;}
 focus(){}
 set textContent(t){this._text=t;this.children=[];}
 get textContent(){return this._text + this.children.map(x=>x.textContent).join("");}
 querySelectorAll(s){return descendants(this).filter(e=>e.tag===s);}
 querySelector(s){return this.querySelectorAll(s)[0]||null;}
}
const descendants = e=>[e,...e.children.flatMap(x=>x instanceof Element?descendants(x):[])];
const elements={main:new Element("main"),tabs:new Element("nav"),ver:new Element("span")};
const context={console,Node:Element,Intl,document:{getElementById:id=>elements[id],createElement:t=>new Element(t),createElementNS:(ns,t)=>new Element(t),createTextNode:t=>{const e=new Element("#text");e.textContent=t;return e;}},window:{scrollTo(){},addEventListener(){}},location:{hash:"",protocol:"http:",hostname:"127.0.0.1"},setTimeout,clearTimeout};
vm.createContext(context);
let src=fs.readFileSync(require("node:path").join(__dirname,"../app/static/app.js"),"utf8").replace(/\nboot\(\);\s*$/,"");
vm.runInContext(src,context);
const run=s=>vm.runInContext(s,context);
const main=elements.main;
const submit=()=>{let f=main.querySelector("form");assert(f);f.handlers.submit({preventDefault(){}})};
const findText=t=>assert(main.textContent.includes(t),main.textContent.slice(0,500));
run('FACTS={mem_gb:"8",disk_gb:"80"}; viewWizard();');
findText("Welcome to Bip Home");submit();findText("Make it yours");submit();findText("Your account");
main.querySelectorAll("input").find(e=>e.attrs.type==="email").value="test@example.org";
submit();findText("Where will you use Bip Home?");
assert(main.querySelectorAll("input").some(e=>e.value==="lan" && e.attrs.checked===""));
submit();findText("Ready to install");
run('let calls=[]; startJob=async (action,args,secrets)=>{calls.push({action,args}); return "mock";}; setupJob=()=>{};');
submit();
assert.equal(run('calls.length'),1);assert.equal(run('calls[0].args.access'),"lan");assert.equal(run('calls[0].args.apps'),"both");
submit();assert.equal(run('calls.length'),1);
run('FACTS={mem_gb:"8",disk_gb:"4"}; viewWizard();');
submit();findText("needs at least 10 GB");assert.equal(run('calls.length'),1);
run('FACTS={mem_gb:"8",disk_gb:"80",apps:"bipplay bippic",access:"lan",done:"1"}; runQuick=async()=>({rc:0,log:"[ok] Passed"}); tabStatus();');
assert.equal(descendants(main).filter(e=>e.className==="home-tile").length,6);
console.log("Wizard defaults, account progression, single submission, low-storage block and dashboard tiles passed (mock DOM).");
