// Teste de tela (modo demonstração, quem SOLTA frete) — revisão d-solta 24/12/2026.
// Roda no navegador headless do ambiente de revisão:  node sistema-controle/supabase/testes/d-solta.mjs
// (usa playwright de /opt/node-tools e o chromium de /home/user/render; ajuste os caminhos em outra máquina).
// Não acessa nada fora: Mapbox e qualquer endereço externo são simulados/bloqueados. Termina com código 1 se algo falhar.
import http from 'http'; import fs from 'fs'; import path from 'path'; import { createRequire } from 'module';
const req=createRequire('/home/user/render/package.json');
const chromium=(await import(req.resolve('@sparticuz/chromium'))).default;
const { chromium:pw }=await import('/opt/node-tools/node_modules/playwright/index.mjs');
const RAIZ=path.resolve(path.dirname(new URL(import.meta.url).pathname),'../../..');
const tipos={'.html':'text/html','.js':'application/javascript','.png':'image/png','.json':'application/json','.txt':'text/plain'};
const srv=http.createServer((q,r)=>{ const f=path.join(RAIZ,decodeURIComponent(q.url.split('?')[0])); if(!f.startsWith(RAIZ)||!fs.existsSync(f)||fs.statSync(f).isDirectory()){ r.writeHead(404); return r.end(); } r.writeHead(200,{'Content-Type':tipos[path.extname(f)]||'application/octet-stream'}); fs.createReadStream(f).pipe(r); });
await new Promise(ok=>srv.listen(0,'127.0.0.1',ok)); const BASE='http://127.0.0.1:'+srv.address().port;
const falhas=[]; const ok=(c,m)=>{ console.log((c?'ok   ':'FALHA ')+m); if(!c) falhas.push(m); };
const b=await pw.launch({executablePath:await chromium.executablePath(),args:chromium.args,headless:true});
const ctx=await b.newContext({viewport:{width:390,height:844},locale:'pt-BR'});
if(ctx.routeWebSocket) await ctx.routeWebSocket(/.*/,ws=>ws.close());
await ctx.route(/^https?:\/\/(?!127\.0\.0\.1)/,r=>{ const u=r.request().url();
  if(u.includes('api.mapbox.com/search')) return r.fulfill({json:{features:[{geometry:{coordinates:[-46.56,-23.69]},properties:{feature_type:'address',name:'Rua Teste',full_address:'Rua Teste, Centro, São Bernardo do Campo - SP',context:{}}}]}});
  if(u.includes('api.mapbox.com/directions')) return r.fulfill({json:{routes:[{distance:4200,duration:700,legs:[{distance:4200}]}]}});
  return r.abort(); });
const p=await ctx.newPage(); const erros=[]; p.on('pageerror',e=>erros.push(e.message));
await p.goto(BASE+'/megaentregas/index.html?demo_u=loja'); await p.waitForTimeout(3000);
await p.evaluate(()=>{ window.RL_MAPBOX_TOKEN='pk.demo'; });
ok(await p.locator('#peRet').count()===1,'formulário de soltar aparece');
// 1) autocomplete: digitar e trocar de campo antes de 550 ms não pode deixar "Buscando endereços…" preso
await p.fill('#peRet','Rua Marechal Deodoro, Centro'); await p.locator('#peRetX .pt-xn').fill('1500');
await p.waitForTimeout(2000);
ok(await p.evaluate(()=>getComputedStyle(document.querySelector('#acBox')).display!=='block'),'caixa "Buscando endereços…" fecha quando a pessoa sai do campo');
// 2) texto do endereço não passa por baixo dos botões 📍/🎤
const pr=await p.evaluate(()=>parseFloat(getComputedStyle(document.querySelector('#peRet')).paddingRight));
ok(pr>=40,`endereço com espaço para os ícones (padding-right ${pr}px)`);
// 3) contraste do botão principal e do selecionado
const con=await p.evaluate(()=>{ const L=c=>{ const v=c.match(/\d+/g).slice(0,3).map(x=>{x/=255;return x<=.03928?x/12.92:((x+.055)/1.055)**2.4}); return .2126*v[0]+.7152*v[1]+.0722*v[2]; };
  const r=el=>{ const cs=getComputedStyle(el), a=L(cs.color), b=L(cs.backgroundColor); return (Math.max(a,b)+.05)/(Math.min(a,b)+.05); };
  return {soltar:r(document.querySelector('#peSoltar')), sel:r(document.querySelector('#peQuando button.on,#peQuando [aria-pressed=true]')||document.querySelector('#peSoltar'))}; });
ok(con.soltar>=4.5,`"Soltar serviço" com contraste AA (${con.soltar.toFixed(2)}:1)`);
ok(con.sel>=4.5,`opção selecionada (Agora) com contraste AA (${con.sel.toFixed(2)}:1)`);
// 4) Meus serviços carrega na demo (antes: "is is not a function")
await p.evaluate(()=>ptMeusTela('todos')); await p.waitForTimeout(1500);
ok(await p.locator('#peMeus .sv-card').count()>=3,'Meus serviços lista os serviços da demo');
await p.evaluate(()=>closeModal());
// 5) folha de preço explica a taxa (sai dos créditos, frete direto ao motoboy)
await p.locator('#peParadas .pt-in').first().fill('Av. Kennedy, Jardim do Mar'); await p.locator('#peParadas .pt-xn').first().fill('800');
await p.evaluate(()=>document.activeElement.blur()); await p.waitForTimeout(3500); await p.evaluate(()=>ptDet(true)); await p.waitForTimeout(600);
const tx=await p.evaluate(()=>(document.querySelector('#peRes .pt-taxa')||{}).innerText||'');
ok(/direto ao motoboy/.test(tx),'taxa explica que o frete é pago direto ao motoboy');
ok(erros.length===0,'sem erro de JavaScript na página'+(erros.length?': '+erros.join(' | '):''));
await b.close(); srv.close();
if(falhas.length){ console.log(`\n${falhas.length} falha(s)`); process.exit(1); } console.log('\ntudo ok');
