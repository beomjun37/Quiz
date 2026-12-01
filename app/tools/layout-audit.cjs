const {chromium}=require('playwright');const {execFileSync}=require('child_process');
const sql=(q)=>execFileSync('psql',['-h','/var/tmp/hqpg','-p','5499','-U','postgres','-At','-c',q]).toString().trim();
const lit=v=>v===null||v===undefined?'null':typeof v==='number'?String(v):typeof v==='object'?`'${JSON.stringify(v).replace(/'/g,"''")}'::jsonb`:`'${String(v).replace(/'/g,"''")}'`;
async function route(r){const u=r.request().url();const m=u.match(/rpc\/(\w+)/);if(!m)return r.abort();const a=JSON.parse(r.request().postData()||'{}');
 const args=Object.entries(a).map(([k,v])=>`${k}=>${lit(v)}${(k==='p_player'||k==='p_id')?'::uuid':''}`).join(',');
 try{const out=sql(`select ${m[1]}(${args})`);r.fulfill({status:200,contentType:'application/json',body:out===''?'null':(m[1]==='hq_image'?JSON.stringify(out):out)})}catch(e){const msg=String(e.stderr||e).match(/ERROR:\s+(\w+)/);r.fulfill({status:400,contentType:'application/json',body:JSON.stringify({message:msg?msg[1]:'ERR'})})}}
const next=()=>sql(`select hq_admin('1234','next')`);
(async()=>{const b=await chromium.launch();const errs=[];const issues=[];const fitCount={};
 const phones=[[360,640],[390,740],[412,915]];const screens=[[1280,720],[1366,650]];const P=[],S=[];
 for(const [w,h] of phones){const c=await b.newContext({viewport:{width:w,height:h}});await c.route(/supabase\.co/,route);const p=await c.newPage();p.on('pageerror',e=>errs.push(w+':'+e.message));p.on('console',m=>{if(m.type()==='error')errs.push(w+':console:'+m.text().slice(0,80))});await p.goto('http://localhost:4173/Quiz/#/');await p.waitForTimeout(1000);await p.fill('input','점검'+w);await p.click('text=입장하기');P.push([`${w}x${h}`,p]);}
 for(const [w,h] of screens){const c=await b.newContext({viewport:{width:w,height:h}});await c.route(/supabase\.co/,route);const s=await c.newPage();s.on('pageerror',e=>errs.push('scr:'+e.message));await s.goto('http://localhost:4173/Quiz/#/screen');S.push([`${w}x${h}`,s]);}
 const wait=(ms)=>new Promise(r=>setTimeout(r,ms));
 const check=async(qi,stage)=>{
  for(const [k,p] of P){const r=await p.evaluate(()=>{const e=document.querySelector('#root > .phone');if(!e)return null;const fit=['fit1','fit2','fit3'].filter(c=>e.classList.contains(c)).length;
    const clipped=[...e.querySelectorAll('.choice,.mini-row,.dist-row,.note,.answer-pill')].filter(x=>{const r=x.getBoundingClientRect();return r.bottom>innerHeight+1||r.right>innerWidth+1}).length;
    return {over:e.scrollHeight-e.clientHeight,fit,clipped}});
   if(!r)continue;fitCount[`${k}:${r.fit}`]=(fitCount[`${k}:${r.fit}`]??0)+1;if(r.over>1||r.clipped)issues.push([qi,stage,k,r]);if(r.fit===3)issues.push([qi,stage,k,'fit3(최소글자)'])}
  for(const [k,s] of S){const r=await s.evaluate(()=>{const e=document.querySelector('.screen');const clipped=[...document.querySelectorAll('.screen-choice,.row,.rs-row,.screen-note,h1')].filter(x=>{const r=x.getBoundingClientRect();const st=getComputedStyle(x);return st.opacity!=='0'&&r.height>0&&(r.bottom>innerHeight+1)}).length;return {over:e?e.scrollHeight-e.clientHeight:0,clipped}});
   if(r.over>1||r.clipped)issues.push([qi,stage,'screen'+k,r])}
 };
 for(let qi=0;qi<30;qi++){
  sql(`select hq_admin('1234','goto','{"qi":${qi}}')`);await wait(2300);await check(qi,'q');
  sql("update hq_answers set at=now() - interval '1 second' * random()*8 where true");sql(`select hq_admin('1234','next','{"from_phase":"q","from_qi":${qi}}')`);
  await wait(2300);await check(qi,'ans');await wait(5000);await check(qi,'top5');await wait(5200);await check(qi,'total');
 }
 console.log('ISSUES',JSON.stringify(issues));console.log('FIT',JSON.stringify(fitCount));console.log('ERRS',JSON.stringify(errs.slice(0,10)),errs.length);await b.close()})();
