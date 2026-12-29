/* Teste de tela do HISTÓRICO DE APROVAÇÕES em Cadastros (102-historico-cadastros.sql), no modo demonstração (29/12/2026).
   Roda: node sistema-controle/supabase/testes/historico-cadastros.mjs [raiz] [--prints DIR]   (na raiz do repositório, depois de node build.js)
   Precisa de playwright (/opt/node-tools) e @sparticuz/chromium (/home/user/render). Termina com código 1 se algo falhar.
   O modo demo não tem adm_cadastros nem o histórico: usa a simulação de adm_cadastros de cadastros.mjs e simula aqui
   adm_cadastro_historico / adm_cadastro_hist_pedido com as mesmas chaves da 102 (nada vai a banco nenhum). */
import http from 'http'; import fs from 'fs'; import path from 'path'; import { fileURLToPath } from 'url';
import chromium from '/home/user/render/node_modules/@sparticuz/chromium/build/index.js';
import { chromium as pw } from '/opt/node-tools/node_modules/playwright/index.mjs';
const args=process.argv.slice(2); const iP=args.indexOf('--prints'); const PRINTS=iP>=0?args.splice(iP,2)[1]:null;
const RAIZ=path.resolve(args[0]||'.');
const srv=http.createServer((q,r)=>{ const f=path.join(RAIZ,decodeURIComponent(q.url.split('?')[0])); fs.readFile(f,(e,d)=>{ if(e){ r.writeHead(404); r.end(); return; } r.writeHead(200,{'content-type':f.endsWith('.js')?'text/javascript':f.endsWith('.html')?'text/html':'application/octet-stream'}); r.end(d); }); }).listen(0);
const BASE=`http://127.0.0.1:${srv.address().port}/megaentregas/index.html`;
const cadSrc=fs.readFileSync(path.join(path.dirname(fileURLToPath(import.meta.url)),'cadastros.mjs'),'utf8');
const ADM_CAD=cadSrc.slice(cadSrc.indexOf('function adm_cadastros(db,a){'), cadSrc.indexOf('\nconst EXTRA='));
function adm_cadastro_historico(db,a){
  const lista=rpcs.adm_cadastros(db,{p_limite:500}).linhas, h=Date.now(), t=n=>new Date(h-n*36e5).toISOString();
  const L=[]; lista.forEach((p,i)=>{ const u=p.user_id, nm=p.nome;
    L.push({id:i*10+1,user_id:u,nome:nm,acao:'cadastro',detalhe:'Convite P-H5ABG3',por:u,quem:'A própria pessoa',por_papel:'proprio',por_email:p.email,origem:'anterior',em:t(300+i)});
    ['Selfie','CNH'].forEach((d,k)=>L.push({id:i*10+5+k,user_id:u,nome:nm,acao:'documento',detalhe:'Enviou '+d,por:u,quem:'A própria pessoa',por_papel:'proprio',origem:'anterior',em:t(280+i-k)}));
    if(p.status==='aprovado'){ L.push({id:i*10+2,user_id:u,nome:nm,acao:'aprovado',de:'pendente',para:'aprovado',detalhe:null,por:'adm',quem:'dariol',por_email:'dono@demo.soltoupegou',por_papel:'dono',origem:'anterior',em:t(250+i)}); }
    if(p.status==='bloqueado') L.push({id:i*10+3,user_id:u,nome:nm,acao:'bloqueado',de:'aprovado',para:'bloqueado',detalhe:'Atrasou 3 entregas · até 31/12/2026 12:00',por:'adm',quem:'Admin Demo',por_email:'admin@demo.soltoupegou',por_papel:'admin',origem:'app',em:t(20+i)});
    if(p.status==='recusado') L.push({id:i*10+4,user_id:u,nome:nm,acao:'recusado',de:'pendente',para:'recusado',detalhe:'Foto da CNH ilegível',por:'adm',quem:'Admin Demo',por_email:'admin@demo.soltoupegou',por_papel:'admin',origem:'app',em:t(30+i)}); });
  (db.__hist||[]).forEach(x=>L.push(x));
  const f=L.filter(x=>!a.p_user||x.user_id===a.p_user).sort((x,y)=>y.em.localeCompare(x.em)||y.id-x.id);
  const lim=Math.min(a.p_limite||50,200), off=a.p_offset||0;
  return {linhas:f.slice(off,off+lim),total:f.length,limite:lim,offset:off};
}
function adm_cadastro_hist_pedido(db,a){ db.__hist=db.__hist||[]; const p=rpcs.adm_cadastros(db,{p_user:a.p_user}).linhas[0]||{};
  db.__hist.push({id:9000+db.__hist.length,user_id:a.p_user,nome:p.nome,acao:'pedido_doc',detalhe:'Pediu pelo WhatsApp: '+(a.p_o_que||''),por:'dono',quem:'dariol',por_email:'dono@demo.soltoupegou',por_papel:'dono',origem:'app',em:new Date().toISOString()}); return 'ok'; }
const EXTRA=`adm_cadastros:${ADM_CAD},\nadm_cadastro_historico:${adm_cadastro_historico.toString()},\nadm_cadastro_hist_pedido:${adm_cadastro_hist_pedido.toString()},\n`;
let falhas=0; const ok=(c,m)=>{ console.log((c?'OK   ':'FALHA ')+m); if(!c) falhas++; };
const EXE=await chromium.executablePath();
async function abrir(w,h){
  const br=await pw.launch({ executablePath: EXE, args: chromium.args, headless:true });
  const ctx=await br.newContext({viewport:{width:w,height:h}}); ctx.close=()=>br.close(); const p=await ctx.newPage(); const erros=[];
  p.on('pageerror',e=>erros.push(e.message)); p.on('console',m=>{ if(m.type()==='error'&&!/Failed to load resource|ERR_FAILED|net::/.test(m.text())) erros.push('console: '+m.text()); });
  await p.route(/sbmock\.js/, async r=>{ const resp=await r.fetch(); let t=await resp.text(); t=t.replace('const rpcs={','const rpcs={'+EXTRA); await r.fulfill({response:resp, body:t}); });
  await ctx.route(/unpkg|soltoupegou\.com|tile|mapbox|jsdelivr|cdn\.|wa\.me/, r=>r.abort());
  await p.goto(BASE+'?demo_u=dono'); await p.waitForTimeout(2500);
  await p.evaluate(()=>show('equipe')); await p.waitForTimeout(1800);
  return {p,ctx,erros};
}
const uidDe=(p,nome)=>p.evaluate(n=>(CAD.perfis||[]).find(x=>x.nome===n)?.user_id,nome);
async function rodar(w,h,pref){
  const {p,ctx,erros}=await abrir(w,h);
  ok(await p.locator('.cad-hist-b').count()===1, `${pref}: botão "🕘 Histórico" no topo de Cadastros`);
  await p.locator('.cad-hist-b').click(); await p.waitForTimeout(700);
  const nG=await p.locator('#cadHistG li').count(); ok(nG>=10&&nG<=50, `${pref}: histórico geral lista as últimas ações (${nG})`);
  ok(await p.locator('#cadHistG').innerText().then(t=>/por dariol/.test(t)&&/Admin Demo/.test(t)&&/Bloqueado/.test(t)), `${pref}: histórico geral diz quem fez e o quê`);
  ok(await p.locator('.cad-hist-mais').count()===1, `${pref}: "Ver mais" quando há mais de 50`);
  if(PRINTS) await p.screenshot({path:path.join(PRINTS,`historico-geral-${pref}.png`)});
  await p.locator('.cad-hist-mais').click(); await p.waitForTimeout(600);
  ok(await p.locator('#cadHistG li').count()>nG, `${pref}: "Ver mais" acrescenta linhas`);
  await p.evaluate(()=>closeModal());
  const u=await uidDe(p,'Igor Martins Prado');
  await p.evaluate(u=>cadAbrir(u),u); await p.waitForTimeout(1200);
  const nA=await p.locator('#cadHistBox li').count(); ok(nA>=2, `${pref}: detalhe do cadastro mostra o histórico (${nA} linhas)`);
  ok(await p.locator('#cadHistBox').innerText().then(t=>/Aprovado/.test(t)&&/dariol/.test(t)&&/Cadastro criado/.test(t)), `${pref}: aparece quem aprovou e o cadastro criado`);
  if(PRINTS){ await p.locator('#cadHistBox').scrollIntoViewIfNeeded(); await p.waitForTimeout(300); await p.screenshot({path:path.join(PRINTS,`historico-no-cadastro-${pref}.png`)}); }
  await p.evaluate(()=>closeModal());
  ok(await p.evaluate(()=>[...document.querySelectorAll('a.cad-pri')].every(a=>/cadHistPedido\(/.test(a.getAttribute('onclick')||''))), `${pref}: todo "Pedir documento" anota o pedido`);
  await p.evaluate(u=>cadHistPedido(u),u); await p.waitForTimeout(500);
  await p.evaluate(u=>cadMenu(u),u); await p.waitForTimeout(300);
  ok(await p.locator('#modal button:has-text("Histórico de aprovações")').count()===1, `${pref}: menu ⋯ tem "Histórico de aprovações"`);
  await p.locator('#modal button:has-text("Histórico de aprovações")').click(); await p.waitForTimeout(800);
  const t=await p.locator('#cadHistTudo').innerText();
  ok(/Pediu documento/.test(t)&&/Pediu pelo WhatsApp: /.test(t), `${pref}: pedido de documento aparece no histórico da pessoa`);
  ok(/anotado antes do histórico existir/.test(t), `${pref}: liberação antiga marcada como "anotado antes do histórico"`);
  if(PRINTS) await p.screenshot({path:path.join(PRINTS,`historico-da-pessoa-${pref}.png`)});
  const larg=await p.evaluate(()=>document.documentElement.scrollWidth<=window.innerWidth+1); ok(larg, `${pref}: nada passa da largura da tela`);
  ok(erros.length===0, `${pref}: sem erro na página ${erros.slice(0,3).join(' | ')}`);
  await ctx.close();
}
if(PRINTS) fs.mkdirSync(PRINTS,{recursive:true});
await rodar(1366,768,'computador'); await rodar(390,844,'celular');
srv.close(); console.log(falhas?`${falhas} FALHA(S)`:'TODOS OK'); process.exit(falhas?1:0);
