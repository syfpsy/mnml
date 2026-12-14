// Disposable native Mac panel. The test driver and fixture generator never
// enter RSS/CPU counters. Only --monitor reads the general pasteboard.
import { spawn, execFileSync } from "node:child_process";
import { createInterface } from "node:readline";
import { once } from "node:events";
import { setTimeout as sleep } from "node:timers/promises";
import { mkdtempSync, rmSync, readFileSync, writeFileSync, cpSync, existsSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { createRequire } from "node:module";
import assert from "node:assert/strict";
import { buildAgent } from "../build-mac-agent.mjs";
import Database from "better-sqlite3";

const require = createRequire(import.meta.url);
assert.equal(process.platform,"darwin");
const flags = process.argv.slice(2);
const paste = flags.includes("--paste");
if (paste) assert.equal(flags.length,1,"--paste must run alone");
const live = flags.includes("--monitor");
const sweep = flags.includes("--sweep");
const benchmark = live || sweep;
const alternate = sweep || flags.includes("--alternate");
const capture = flags.includes("--capture");
const shots = !benchmark && flags.includes("--shots");
const count = sweep || capture ? 14 : alternate ? 5 : 1;
assert.ok(!benchmark || !(capture || flags.includes("--shots")));
const dir = mkdtempSync(path.join(tmpdir(),"mnml-agent-"));
const pkg = flags.find(s=>s.startsWith("--packaged="))?.slice(11);
const agent = pkg ? path.join(dir,"mnml.app/Contents/MacOS/mnml") : path.join(dir,"agent");
const probe = require("./mac-memory.cjs").createProbe(dir);
const sample = () => probe([{pid:child.pid,type:"AppKit"}]);
let child;
function seed() {
  const db = new Database(path.join(dir,"mnml.sqlite"));
  const article = require("./mac-article.cjs");
  writeFileSync(path.join(dir,"article.txt"),article);
  const images = JSON.parse(readFileSync(path.join(dir,"fixtures.json"),"utf8"));
  const add = db.prepare("INSERT INTO items(type,content_text,preview,hash,created_at,updated_at,image_path,title,byte_size,pinned_at) VALUES (?,?,?,?,1,1,?,?,?,?)");
  for (const [i,{file,hash,bytes}] of images.entries())
    add.run("image",null,"Image",hash,file,"2560×1600",bytes,i===0?102:100-i);
  add.run("text",article,article.slice(0,100),"article",null,null,Buffer.byteLength(article),101);
  db.close();
}
try {
  if (pkg) {
    assert.equal(path.basename(pkg),"mnml.app");
    assert.ok(!existsSync(path.join(pkg,"Contents/Frameworks")));
    assert.doesNotMatch(execFileSync("otool",["-L",path.join(pkg,"Contents/MacOS/mnml")],{encoding:"utf8"}),/Electron|Chromium/);
    // Exercise bundle resolution without enabling login items/global input.
    cpSync(pkg,path.join(dir,"mnml.app"),{recursive:true});
  }
  buildAgent(agent,process.arch,true);
  const env={...process.env,MNML_TEST_PROFILE:dir};
  if (paste) {
    env.MNML_TEST_PASTE=path.join(dir,"receiver");
    execFileSync("xcrun",["clang","-fobjc-arc","-framework","AppKit","scripts/test/mac-paste-receiver.m","-o",env.MNML_TEST_PASTE]);
  }
  if (live) env.MNML_TEST_LIVE="1";
  if (shots) {
    env.MNML_TEST_SHOTS=mkdtempSync(path.join(tmpdir(),"mnml-views-"));
    console.log("Screens",env.MNML_TEST_SHOTS);
  }
  if (benchmark || capture) execFileSync(require("electron"),["scripts/test/mac-look-fixtures.cjs",dir,String(count)],{timeout:30000});
  child=spawn(agent,[],{env,stdio:["pipe","pipe","inherit"]});
  const lines=createInterface({input:child.stdout})[Symbol.asyncIterator]();
  async function send(input,expected) {
    if (input) child.stdin.write(input);
    const timer=setTimeout(()=>child.kill(),12000);
    const {value}=await lines.next();
    clearTimeout(timer);
    assert.equal(value?.split(" ")[0],expected,"expected "+expected+", got "+value);
    return value;
  }
  await send(null,"ready");
  if (benchmark) seed();
  console.log("Before summon",sample());
  const times=[];
  const runs = paste ? 0 : benchmark || capture || shots || flags.includes("--dismiss") ? 1 : 5;
  for (let i=0;i<runs;i++) {
    if (i) await sleep(1100);
    const start=performance.now();
    await send("s","native-ready");
    times.push(Math.round(performance.now()-start));
    if (!benchmark && (i<runs-1 || capture || shots || flags.includes("--dismiss"))) {
      if (shots) { await send("t","checks-ok"); console.log("Interaction checks passed"); }
      await send("h","hidden");
    }
  }
  if (paste) {
    await send("p","native-ready");
    await send(null,"hidden");
    await send(null,"paste-ok");
    console.log("Denied fallback and click to paste into a separate app passed");
  } else console.log("Double tap to interactive (ms)",times);
  if (capture) {
    await send("c","captured");
    const db=new Database(path.join(dir,"mnml.sqlite"));
    assert.equal(db.prepare("SELECT count(*) AS n FROM items WHERE type='image'").get().n,15);
    db.close();
    console.log("14 private PNGs captured",sample());
  } else if (!paste && !benchmark && !shots && !flags.includes("--dismiss")) {
    await send("t","checks-ok");
    console.log("Interaction checks passed");
    const db=new Database(path.join(dir,"mnml.sqlite"));
    db.exec(`WITH RECURSIVE nums(i) AS (VALUES(1) UNION ALL SELECT i+1 FROM nums WHERE i<500)
      INSERT INTO saved_snippets(label,content,created_at,updated_at)
      SELECT 'snippet-'||i,'body-'||i,i,i FROM nums`);
    db.close();
    await send("v","saved-ok");
    console.log("500 snippets, scrolling, search and click passed");
    await send("h","hidden");
  } else if (benchmark) {
    const first=performance.now();
    await send("i","frame");
    console.log("First 880x550 image ms", Math.round(performance.now()-first));
    await send("d","frame"); await send("l","pages-ok");
    console.log("Lossless text paging passed");
    if (alternate) for (let i=1;i<count;i++) await send("d","frame");
    else await send("b","closed");
    let peak=0, elapsed=0, cpu=0;
    const record=()=>{ const s=sample(); peak=Math.max(peak,s.kernelRss); return s; };
    for (let batch=1;batch<=3;batch++) {
      const timer=setInterval(record,500);
      const before=record(), start=performance.now();
      try {
        if (alternate) {
          for (let i=0;i<24;i++) {
            const span=count-2, step=i%(span*2);
            const frame=await send(step<span?"a":"d","frame");
            assert.equal(Number(frame.split(" ")[1]),2+Math.abs(step+1-span));
            await sleep(150);
          }
        } else {
          for (let i=0;i<20;i++) {
            await send("i","frame"); await sleep(140); await send("n","closed");
            await send("i","frame"); await sleep(140); await send("b","closed");
          }
        }
      } finally { clearInterval(timer); }
      const seconds=(performance.now()-start)/1000;
      const after=record(), diff=after.cpu-before.cpu;
      elapsed+=seconds; cpu+=diff;
      console.log("Batch",batch,"CPU %",(100*diff/seconds).toFixed(2),"RSS / footprint MiB",after.kernelRss.toFixed(1),after.cost.toFixed(1));
    }
    const n=alternate?72:120;
    console.log("Total",n,"previews",(100*cpu/elapsed).toFixed(2)+"% CPU",(1000*cpu/n).toFixed(2),"CPU ms/preview, peak RSS MiB",peak.toFixed(1));
    await send("h","hidden");
  }
  await sleep(600);
  const idle=sample(),start=performance.now();
  console.log("After hide",idle);
  for (let i=10;i<=(flags.includes("--soak")?180:benchmark?10:0);i+=10) {
    await sleep(10000);
    if (i===10 || i%60===0) console.log("Hidden",i,sample());
  }
  if (benchmark) console.log("Idle CPU %",100000*(sample().cpu-idle.cpu)/(performance.now()-start));
  child.stdin.end("q");
  const [code]=await once(child,"exit");
  assert.equal(code,0);
} finally {
  if (child?.exitCode===null) child.kill();
  rmSync(dir,{recursive:true,force:true});
}
