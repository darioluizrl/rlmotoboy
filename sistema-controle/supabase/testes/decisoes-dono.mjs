/* Teste de tela das 3 decisões do dono (100-decisoes-dono.sql), no modo demonstração (28/12/2026).
   Roda: node sistema-controle/supabase/testes/decisoes-dono.mjs [raiz]   (na raiz do repositório, depois de node build.js)
   Precisa de playwright (/opt/node-tools) e @sparticuz/chromium (/home/user/render). Termina com código 1 se algo falhar.
   1. Aviso do motoboy "Envie seus documentos para pegar fretes" (ligado/desligado, banco antigo), Meu cadastro, botão Quero pegar;
      Painel do dono › Pagamento e bloqueio (parâmetro + quantos aprovados ficam sem pegar); Cadastros ("não pega frete até enviar").
   2. Viagem só para moto: spPreco/spDetalhe/ptEncBloq/ptViagBanner e o simulador do Painel do dono, com a MESMA tabela de casos
      que testes/decisoes-dono.sql confere no banco (6 veículos × 60/120 km × com/sem encaixe, ligado e desligado).
   3. Menu: "Configurações gerais" e "Permissões" fora do menu e da gaveta; telas abrem pelos botões do Painel do dono. */
import http from 'http'; import fs from 'fs'; import path from 'path';
import chromium from '/home/user/render/node_modules/@sparticuz/chromium/build/index.js';
import { chromium as pw } from '/opt/node-tools/node_modules/playwright/index.mjs';
const RAIZ=path.resolve(process.argv[2]||'.');
const srv=http.createServer((q,r)=>{ const f=path.join(RAIZ,decodeURIComponent(q.url.split('?')[0])); fs.readFile(f,(e,d)=>{ if(e){ r.writeHead(404); r.end(); return; } r.writeHead(200,{'content-type':f.endsWith('.js')?'text/javascript':f.endsWith('.html')?'text/html; charset=utf-8':'application/octet-stream'}); r.end(d); }); }).listen(0);
const BASE=`http://127.0.0.1:${srv.address().port}/megaentregas/index.html`;
const AUDIT_DE=sel=>`(()=>{ const lum=c=>{ const m=c.match(/[\\d.]+/g); if(!m) return null; let [r,g,b,a]=m.map(Number); if(a===undefined)a=1; const f=v=>{v/=255; return v<=.03928?v/12.92:Math.pow((v+.055)/1.055,2.4)}; return {L:.2126*f(r)+.7152*f(g)+.0722*f(b),a}; };
 const bgOf=el=>{ while(el){ const s=getComputedStyle(el); const c=lum(s.backgroundColor); if(c&&c.a>0.9) return c; el=el.parentElement; } return lum('rgb(255,255,255)'); };
 let n=0, ex=[]; document.querySelectorAll('${sel} *').forEach(el=>{ const r=el.getBoundingClientRect(), s=getComputedStyle(el); if(!r.width||!r.height||s.visibility==='hidden'||s.display==='none') return;
  if(![...el.childNodes].some(x=>x.nodeType===3&&x.textContent.trim().length>1)) return;
  const fg=lum(s.color), bg=bgOf(el); if(!fg||!bg) return; const hi=Math.max(fg.L,bg.L), lo=Math.min(fg.L,bg.L), k=(hi+.05)/(lo+.05), fs=parseFloat(s.fontSize);
  const need=(fs>=24||(+s.fontWeight>=700&&fs>=18.66))?3:4.5; if(k<need-0.05){ n++; ex.push(el.textContent.trim().slice(0,30)+' '+k.toFixed(2)); } }); return {n,ex:ex.slice(0,5)}; })()`;
let falhas=0; const ok=(c,m)=>{ console.log((c?'OK   ':'FALHA ')+m); if(!c) falhas++; };
const EXE=await chromium.executablePath();
async function abrir(user,w,h,o={}){
  const br=await pw.launch({ executablePath: EXE, args: chromium.args, headless:true });
  const ctx=await br.newContext({viewport:{width:w,height:h}}); ctx.close=()=>br.close(); const p=await ctx.newPage(); const erros=[];
  p.on('pageerror',e=>erros.push(e.message)); p.on('console',m=>{ if(m.type()==='error'&&!/Failed to load resource|ERR_FAILED|net::/.test(m.text())) erros.push('console: '+m.text()); });
  if(o.velho) await p.route(/sbmock\.js/, async r=>{ const resp=await r.fetch(); let t=await resp.text();
    for(const fn of ['cfg_painel','cfg_publico','cfg_historico_listar']) t=t.replace(fn+'(db','__sem_'+fn+'(db').replace('const rpcs={','const rpcs={'+fn+'(){ throw "Could not find the function public.'+fn+' in the schema cache"; },');
    await r.fulfill({response:resp, body:t}); });
  await ctx.route(/unpkg|soltoupegou\.com|tile|mapbox|jsdelivr|cdn\.|fonts\.g/, r=>r.abort());
  await p.goto(BASE+'?demo_u=dono'); await p.waitForTimeout(1000);
  await p.evaluate(([prep])=>{ const db=JSON.parse(localStorage.getItem('__demodb')); if(prep) (new Function('db',prep))(db); localStorage.setItem('__demodb',JSON.stringify(db)); }, [o.prep||null]);
  await p.goto(BASE+'?demo_u='+user); await p.waitForTimeout(2600);
  await p.evaluate(()=>{ window.__rpc=[]; if(typeof sbc!=='undefined'&&sbc){ const o=sbc.rpc.bind(sbc); sbc.rpc=(n,a)=>{ window.__rpc.push([n,JSON.parse(JSON.stringify(a||{}))]); return o(n,a); }; } });
  return {p,ctx,erros};
}
const rpcs=p=>p.evaluate(()=>window.__rpc.splice(0));
/* o catálogo do sbmock já tem os dois parâmetros da 100, ligados; o motoboy do demo já mandou os 3 documentos */
const SEM_DOCS=`db.documentos=(db.documentos||[]).filter(d=>d.user_id!=="moto1");`;

/* ---------------- 1. aviso do motoboy ---------------- */
{ const {p,ctx,erros}=await abrir('moto1',390,844,{prep:SEM_DOCS});
  await p.evaluate(()=>ptAba('receber')); await p.waitForTimeout(500);
  const a=await p.evaluate(()=>{ const e=document.querySelector('#prDocs .pt-docs-av'); if(!e) return null; const r=e.getBoundingClientRect(), b=e.querySelector('button').getBoundingClientRect();
    return {t:e.textContent.replace(/\s+/g,' ').trim(), top:r.top, w:r.width, bh:b.height, bw:b.width, prim:document.querySelector('#prDocs').nextElementSibling&&document.querySelector('#prDocs').nextElementSibling.id}; });
  ok(!!a&&/Envie seus documentos para pegar fretes/.test(a.t)&&/Selfie, CNH e Documento do veículo/.test(a.t), `motoboy sem documentos: aviso "Envie seus documentos para pegar fretes" com o que falta (${a&&a.t})`);
  ok(!!a&&a.top<330&&a.w<=390, `aviso no topo da aba Serviços, sem vazar da tela (${a&&a.top} px, ${a&&a.w} px)`);
  ok(!!a&&a.bh>=44, `botão "Enviar documentos" com 44 px ou mais (${a&&a.bh})`);
  const au=await p.evaluate(AUDIT_DE('#prDocs')); ok(au.n===0, `aviso com contraste AA (${au.n} ${au.ex.join(' | ')})`);
  ok(await p.evaluate(()=>!!document.querySelector('#prLista')), 'a lista de fretes continua na tela');
  /* Quero pegar: explica antes, sem chamar o banco */
  await p.evaluate(()=>ptCandidatar('qualquer')); await p.waitForTimeout(300);
  const m=await p.evaluate(()=>{ const o=document.getElementById('modal'); return o&&$("#ov").classList.contains('show')?o.textContent.replace(/\s+/g,' '):''; });
  ok(/Envie seus documentos/.test(m)&&/Para pegar fretes, envie em Meu cadastro: Selfie, CNH e Documento do veículo\./.test(m), `"Quero pegar" sem documentos abre a explicação (${m.slice(0,120)})`);
  ok(!(await rpcs(p)).some(([n])=>n==='servico_candidatar'), 'sem documentos o app nem chama servico_candidatar (o banco também barra)');
  await p.evaluate(()=>{ const b=[...document.querySelectorAll('#modal button')].find(x=>/Enviar documentos/.test(x.textContent)); b&&b.click(); }); await p.waitForTimeout(500);
  const cad=await p.evaluate(()=>({aba:PTA.aba, box:!!document.getElementById('ptDocsBox'), ban:(document.getElementById('ptDocsFaixa')||{}).textContent||'',
    quando:[...document.querySelectorAll('#ptConteudo .eco')].filter(e=>/Quando puder/.test(e.textContent)).map(e=>e.textContent).join(' ')}));
  ok(cad.aba==='cadastro'&&cad.box, `"Enviar documentos" leva a Meu cadastro › Documentos (${cad.aba})`);
  ok(/Envie seus documentos para pegar fretes: Selfie, CNH e Documento do veículo/.test(cad.ban.replace(/\s+/g,' '))&&!/Selfie|Documento do veículo/.test(cad.quando), `Meu cadastro: faixa vermelha com os documentos (e eles saem do "quando puder": ${cad.quando})`);
  const au2=await p.evaluate(AUDIT_DE('#ptDocsFaixa')); ok(au2.n===0, `faixa de Meu cadastro com contraste AA (${au2.n} ${au2.ex.join(' | ')})`);
  /* mandou 2 dos 3: o aviso mostra só o que falta */
  await p.evaluate(()=>{ PT.docs=[{tipo:'selfie',caminho:'moto1/s.jpg',criado_em:new Date().toISOString()},{tipo:'cnh',caminho:'moto1/c.jpg',criado_em:new Date().toISOString()}]; ptAba('receber'); }); await p.waitForTimeout(300);
  ok(await p.evaluate(()=>/em Meu cadastro: Documento do veículo\./.test(document.querySelector('#prDocs').textContent)), 'com selfie e CNH, o aviso pede só o Documento do veículo');
  await p.evaluate(()=>{ PT.docs.push({tipo:'crlv',caminho:'moto1/v.jpg',criado_em:new Date().toISOString()}); ptAba('receber'); }); await p.waitForTimeout(300);
  ok(await p.evaluate(()=>!document.querySelector('#prDocs .pt-docs-av')), 'com os 3 documentos o aviso some');
  ok(erros.length===0, `motoboy: sem erro no console (${erros.slice(0,3).join(' | ')})`); await ctx.close(); }
{ const {p,ctx,erros}=await abrir('moto1',390,844);   /* demo: o motoboy já mandou os 3 documentos */
  await p.evaluate(()=>ptAba('receber')); await p.waitForTimeout(400);
  ok(await p.evaluate(()=>!document.querySelector('.pt-docs-av')&&ptDocsPegarFalta().length===0), 'motoboy com os documentos: nenhum aviso');
  ok(erros.length===0, 'motoboy com documentos: sem erro no console'); await ctx.close(); }
{ const {p,ctx,erros}=await abrir('moto1',390,844,{prep:SEM_DOCS});
  /* desligado pelo dono: some o aviso */
  await p.evaluate(async()=>{ CFGPUB["cadastro.exigir_docs_para_pegar"]=false; ptAba('receber'); }); await p.waitForTimeout(300);
  ok(await p.evaluate(()=>!document.querySelector('.pt-docs-av')&&spDocsExigidos()===false), 'regra desligada: motoboy sem documentos não vê aviso');
  await p.evaluate(()=>ptAba('cadastro')); await p.waitForTimeout(300);
  ok(await p.evaluate(()=>!/Envie seus documentos para pegar fretes/.test(document.querySelector('#ptConteudo').textContent)), 'regra desligada: Meu cadastro sem a faixa vermelha');
  ok(erros.length===0, 'regra desligada: sem erro no console'); await ctx.close(); }
{ const {p,ctx,erros}=await abrir('moto1',390,844,{velho:true,prep:SEM_DOCS});
  await p.evaluate(()=>ptAba('receber')); await p.waitForTimeout(300);
  ok(await p.evaluate(()=>!document.querySelector('.pt-docs-av')&&spDocsExigidos()===false&&spViagSoMoto()===true), 'banco antigo (sem cfg_publico): sem aviso de documentos; viagem só moto fica no padrão (ligado)');
  ok(erros.length===0, `banco antigo: sem erro no console (${erros.slice(0,3).join(' | ')})`); await ctx.close(); }

/* ---------------- 2. viagem só para moto (mesmos casos de decisoes-dono.sql) ---------------- */
const TAB_PROD={"fator":{"carro":1.8,"caminhao":4,"utilitario":2.5},"carro_tab":{"valor":70,"ate_km":23,"por_km":3,"ponto_extra":5},"faixa1_km":6,"faixa2_km":16,"ponto_extra":2,"faixa1_valor":20,"faixa2_valor":25,"por_km_acima":1.5};
const CASOS=[['moto',60,false,90],['moto',60,true,90],['moto',120,false,180],['moto',120,true,120],
 ['carro',60,false,180],['carro',60,true,180],['carro',120,false,360],['carro',120,true,360],
 ['utilitario',60,false,240],['utilitario',60,true,240],['utilitario',120,false,420],['utilitario',120,true,420],
 ['utilitario_medio',60,false,340],['utilitario_medio',60,true,340],['utilitario_medio',120,false,580],['utilitario_medio',120,true,580],
 ['furgao',60,false,470],['furgao',60,true,470],['furgao',120,false,770],['furgao',120,true,770],
 ['caminhao',60,false,360],['caminhao',60,true,360],['caminhao',120,false,720],['caminhao',120,true,720]];
{ const {p,ctx,erros}=await abrir('loja',1366,768);
  const r=await p.evaluate(([T,C])=>{ const lig=C.map(([v,km,enc,val])=>[v,km,enc,val,spPreco(km,1,v,T,enc)]);
    const des=C.map(([v,km,enc,val])=>[v,km,enc,km===120&&enc?120:val,spPreco(km,1,v,T,enc,{vg:{so_moto:false}})]);
    CFGPUB["viagem.so_moto"]=false; const desG=C.map(([v,km,enc,val])=>[v,km,enc,km===120&&enc?120:val,spPreco(km,1,v,T,enc)]); CFGPUB["viagem.so_moto"]=true;
    const det=spDetalhe(120,1,'furgao',true,{t:T}).map(x=>x[0]).join(' | '), detM=spDetalhe(120,1,'moto',true,{t:T}).map(x=>x[0]).join(' | ');
    return {lig:lig.filter(x=>x[3]!==x[4]),des:des.filter(x=>x[3]!==x[4]),desG:desG.filter(x=>x[3]!==x[4]),det,detM,
      dois:[spPreco(120,2,'carro',T,true),spPreco(120,2,'utilitario',T,true),spPreco(120,2,'furgao',T,true)]}; }, [TAB_PROD,CASOS]);
  ok(!r.lig.length, `ligado: app = banco nos 24 casos (6 veículos × 60/120 km × com/sem encaixe) ${JSON.stringify(r.lig)}`);
  ok(!r.des.length, `desligado (simulador, x.vg.so_moto=false): app = banco, 120 km com encaixe = R$ 120 em todos ${JSON.stringify(r.des)}`);
  ok(!r.desG.length, `desligado (cfg_publico viagem.so_moto=false): app = banco ${JSON.stringify(r.desG)}`);
  ok(/Distância/.test(r.det)&&!/Viagem/.test(r.det)&&/Viagem \(acima de 90 km\)/.test(r.detM), `conta detalhada: Iveco/Master 120 km com encaixe pela tabela; moto como viagem (${r.det} / ${r.detM})`);
  ok(JSON.stringify(r.dois)==='[365,430,795]', `carro/utilitário/Iveco 120 km com 2 entregas e encaixe = tabela (${r.dois}) — igual ao banco`);
  const b=await p.evaluate(()=>{ const R={km:120,pts:[{},{},{}]}, R1={km:120,pts:[{},{}]}; const o={}; PTA.encaixe=true;
    PTA.veic='moto'; o.bm=ptEncBloq(R); o.vm=!!ptViagBanner(R1); PTA.veic='carro'; o.bc=ptEncBloq(R); o.vc=ptViagBanner(R1); PTA.veic='furgao'; o.vf=ptViagBanner(R1);
    CFGPUB["viagem.so_moto"]=false; o.bcD=ptEncBloq(R); o.vcD=!!ptViagBanner(R1); CFGPUB["viagem.so_moto"]=true; PTA.veic='moto'; return o; });
  ok(b.bm===true&&b.bc===false&&b.bcD===true, `encaixe travado só na moto com 2 entregas (moto ${b.bm}, carro ${b.bc}; desligado carro ${b.bcD})`);
  ok(b.vm&&b.vc===''&&b.vf===''&&b.vcD, 'faixa "Viagem" só para moto (carro e Iveco sem faixa; desligado aparece para o carro)');
  ok(erros.length===0, `empresa: sem erro no console (${erros.slice(0,3).join(' | ')})`); await ctx.close(); }

/* ---------------- Painel do dono: os dois parâmetros ---------------- */
{ const {p,ctx,erros}=await abrir('dono',1366,768,{prep:SEM_DOCS});
  await p.evaluate(()=>show('dono')); await p.waitForTimeout(900);
  await p.evaluate(()=>dnIrSec('pag')); await p.waitForTimeout(700);
  const c=await p.evaluate(()=>{ const e=document.getElementById('dnc_p_docs'); const n=document.getElementById('dnDocsN'); const sec=[...document.querySelectorAll('#dnCorpo .dn-g')].map(x=>x.textContent);
    return e?{t:e.textContent.replace(/\s+/g,' '), sw:(e.querySelector('[role=switch]')||{}).getAttribute&&e.querySelector('[role=switch]').getAttribute('aria-checked'), n:n?n.textContent.replace(/\s+/g,' '):'', g:sec[0]}:null; });
  ok(!!c&&/Exigir documentos para pegar frete/.test(c.t)&&c.sw==='true'&&c.g==='Documentos para pegar frete', `Pagamento e bloqueio: "Exigir documentos para pegar frete" ligado, no 1º grupo (${c&&c.g})`);
  ok(!!c&&/1 de 1 aprovado que pega frete está sem documento/.test(c.n)&&/não pega frete até enviar/.test(c.n), `aviso de quantos aprovados ficam sem pegar frete agora (${c&&c.n})`);
  const au=await p.evaluate(AUDIT_DE('#dnc_p_docs')); ok(au.n===0, `campo e aviso com contraste AA (${au.n} ${au.ex.join(' | ')})`);
  await p.evaluate(()=>dnSw('p_docs')); await p.waitForTimeout(200);
  ok(await p.evaluate(()=>/Desligado, pega frete assim/.test(document.getElementById('dnDocsN').textContent)), 'ao desligar (antes de salvar) o aviso explica que passa a pegar assim');
  await p.evaluate(()=>dnRevisar()); await p.waitForTimeout(300);
  const rv=await p.evaluate(()=>({h:(document.querySelector('#modal .modal-h')||{}).textContent, t:document.getElementById('modal').textContent.replace(/\s+/g,' '), dis:document.getElementById('dnSalvarB').disabled}));
  ok(rv.h==='Deixar de exigir documentos?'&&/volta a pegar frete mesmo sem selfie/.test(rv.t)&&rv.dis, `revisão ao desligar: título, efeito e "Entendi" obrigatório (${rv.h})`);
  await p.evaluate(()=>{ const e=document.getElementById('dnEntendi'); e.checked=true; e.dispatchEvent(new Event('change')); }); await rpcs(p);
  await p.evaluate(()=>dnSalvar()); await p.waitForTimeout(900);
  const s=(await rpcs(p)).filter(([n])=>n==='cfg_param_salvar');
  ok(s.length===1&&s[0][1].p_chave==='cadastro.exigir_docs_para_pegar'&&s[0][1].p_valor===false, `salvar: cfg_param_salvar(cadastro.exigir_docs_para_pegar, false) ${JSON.stringify(s)}`);
  ok(await p.evaluate(()=>CFGPUB["cadastro.exigir_docs_para_pegar"]===false), 'depois de salvar, o app relê cfg_publico (desligado)');
  /* busca */
  await p.evaluate(()=>dnBuscar('documentos')); await p.waitForTimeout(200);
  ok(await p.evaluate(()=>(DONO.busca||[]).some(x=>x.id==='p_docs')), 'busca "documentos" acha o parâmetro');
  /* Preços: viagem só para moto (avançado) + simulador */
  await p.evaluate(()=>{ dnIrSec('precos','p_vsomoto'); }); await p.waitForTimeout(500);
  ok(await p.evaluate(()=>{ const e=document.getElementById('dnc_p_vsomoto'); return !!e&&e.closest('.dn-av')&&e.querySelector('[role=switch]').getAttribute('aria-checked')==='true'; }), 'Preços › Avançado: "Viagem com encaixe só para moto" ligado');
  await p.evaluate(()=>{ DONO.sim={v:'furgao',km:120,n:1,enc:true,ret:false,volta:null,aj:false}; dnVbIr('precos','furgao'); dnAtualizar(); }); await p.waitForTimeout(200);
  const sm=await p.evaluate(()=>({novo:+document.getElementById('dnSimNovo').dataset.v, nota:!!document.getElementById('dnSimSoMoto'), mesmo:dnSimPreco(true)===spPreco(120,1,'furgao',dnTab(true),true,{vg:dnVg(true)})}));
  ok(sm.novo===770&&sm.nota&&sm.mesmo, `simulador: Iveco/Master 120 km com encaixe pela tabela + nota "só para a moto" (${JSON.stringify(sm)})`);
  await p.evaluate(()=>dnSw('p_vsomoto')); await p.waitForTimeout(200);
  const sm2=await p.evaluate(()=>({novo:+document.getElementById('dnSimNovo').dataset.v, hoje:+document.getElementById('dnSimHoje').dataset.v, nota:!!document.getElementById('dnSimSoMoto')}));
  ok(sm2.novo===120&&sm2.hoje===sm.novo&&!sm2.nota, `simulador ao desligar: hoje ${sm2.hoje} → novo R$ 120 (viagem por km para todos)`);
  await p.evaluate(()=>dnRevisar()); await p.waitForTimeout(300);
  ok(await p.evaluate(()=>/A viagem por km passa a valer para todos os veículos/.test(document.getElementById('modal').textContent)), 'revisão: efeito "passa a valer para todos os veículos" com o exemplo do Iveco');
  await p.evaluate(()=>closeModal());
  ok(erros.length===0, `painel do dono: sem erro no console (${erros.slice(0,3).join(' | ')})`); await ctx.close(); }

/* ---------------- Cadastros: selo ---------------- */
{ const {p,ctx,erros}=await abrir('dono',1366,768);
  const r=await p.evaluate(()=>{ const P={status:'aprovado',recebe:true,envia:false,equipe:false,falta:['Selfie','CNH','Documento do veículo'],docs_falta:['Selfie','CNH','Documento do veículo'],atualizado_em:new Date().toISOString()};
    const Q={...P,falta:['Cartão CNPJ ou contrato social'],docs_falta:['Cartão CNPJ ou contrato social'],pessoa:'pj'}, E={...P,equipe:true};
    CFGPUB["cadastro.exigir_docs_para_pegar"]=true; const lig=cadSitHtml(P), ligA=cadAlertaHtml(P), ligPF=cadPegaFrete(P), ligQ=cadSitHtml(Q), ligE=cadPegaFrete(E);
    CFGPUB["cadastro.exigir_docs_para_pegar"]=false; const des=cadSitHtml(P), desPF=cadPegaFrete(P);
    delete CFGPUB["cadastro.exigir_docs_para_pegar"]; const vel=cadSitHtml(P); CFGPUB["cadastro.exigir_docs_para_pegar"]=true;
    return {lig,ligA,ligPF,ligQ,ligE,des,desPF,vel}; });
  ok(/não pega frete até enviar/.test(r.lig)&&!/pode pegar frete assim/.test(r.lig)&&/não pega frete até enviar/.test(r.ligA)&&r.ligPF===false, 'ligado: "Aprovado sem documentos · não pega frete até enviar"');
  ok(/pode pegar frete assim/.test(r.ligQ), 'ligado: falta só o Cartão CNPJ (não é documento de quem pega) → continua "pode pegar frete assim"');
  ok(r.ligE===true, 'ligado: cadastro da equipe pega sem documentos (igual ao banco)');
  ok(/pode pegar frete assim/.test(r.des)&&r.desPF===true&&/pode pegar frete assim/.test(r.vel), 'desligado (e banco antigo): "pode pegar frete assim", como antes');
  ok(erros.length===0, 'cadastros: sem erro no console'); await ctx.close(); }

/* ---------------- 3. menu ---------------- */
for(const [w,h,nome] of [[1366,768,'computador'],[390,844,'celular']]){
  const {p,ctx,erros}=await abrir('dono',w,h);
  const m=await p.evaluate(()=>{ const vis=[...document.querySelectorAll('#nav button[data-v],#navBottom button,#navDrawerPanel button')].filter(b=>getComputedStyle(b).display!=='none'&&(b.closest('#navDrawerPanel')||b.getBoundingClientRect().width>0)).map(b=>b.dataset.v);
    return {cfg:vis.includes('config'),perm:vis.includes('permissoes'),dono:vis.includes('dono')}; });
  ok(!m.cfg&&!m.perm&&m.dono, `${nome}: menu sem "Configurações gerais" e "Permissões", com o Painel do dono (${JSON.stringify(m)})`);
  if(nome==='celular') ok(await p.evaluate(()=>![...document.querySelectorAll('#navDrawerPanel button')].some(b=>/Configurações gerais|Permissões/.test(b.textContent))), 'celular: gaveta sem os dois itens');
  await p.evaluate(()=>{ show('dono'); }); await p.waitForTimeout(700); await p.evaluate(()=>dnIrSec('admins')); await p.waitForTimeout(300);
  await p.evaluate(()=>{ [...document.querySelectorAll('#dnCorpo .dn-atalhos button')].find(b=>/Permissões/.test(b.textContent)).click(); }); await p.waitForTimeout(500);
  const pm=await p.evaluate(()=>({on:document.querySelector('#v-permissoes.on')!=null, nav:(document.querySelector('#nav button.on')||{dataset:{}}).dataset.v, volta:(()=>{ const b=document.querySelector('#v-permissoes .so-dono-novo'); return b&&getComputedStyle(b).display!=='none'&&b.getBoundingClientRect().height>=44; })()}));
  ok(pm.on&&pm.nav==='dono'&&pm.volta, `${nome}: "Permissões de cada administrador" abre a tela, o menu marca o Painel do dono e há "‹ Painel do dono" (${JSON.stringify(pm)})`);
  await p.evaluate(()=>show('dono')); await p.waitForTimeout(500); await p.evaluate(()=>dnIrSec('admins')); await p.waitForTimeout(300);
  await p.evaluate(()=>{ [...document.querySelectorAll('#dnCorpo .dn-atalhos button')].find(b=>/Usuários e perfis/.test(b.textContent)).click(); }); await p.waitForTimeout(500);
  ok(await p.evaluate(()=>document.querySelector('#v-config.on')!=null&&document.getElementById('cfgUsu').style.display!=='none'), `${nome}: "Usuários e perfis" abre Configurações gerais › Usuários`);
  await p.evaluate(()=>cfgMenuIrPara('config','cred')); await p.waitForTimeout(400);
  ok(await p.evaluate(()=>document.querySelector('#v-config.on')!=null&&document.getElementById('cfgCred').style.display!=='none'), `${nome}: cfgMenuIrPara("config","cred") continua funcionando`);
  await p.evaluate(()=>{ const b=document.querySelector('#v-config .so-dono-novo'); b.click(); }); await p.waitForTimeout(600);
  ok(await p.evaluate(()=>document.querySelector('#v-dono.on')!=null), `${nome}: "‹ Painel do dono" volta ao painel`);
  ok(erros.length===0, `${nome}: menu sem erro no console (${erros.slice(0,3).join(' | ')})`); await ctx.close();
}
{ const {p,ctx,erros}=await abrir('adm',1366,768,{prep:`if(!db.users.find(u=>u.id==='adm')){ db.users.push({id:'adm',email:'admin@demo.soltoupegou'}); db.membros.push({user_id:'adm',email:'admin@demo.soltoupegou',papel:'admin',ativo:true}); }`});
  ok(await p.evaluate(()=>!document.body.classList.contains('dono-menu-novo')&&![...document.querySelectorAll('#nav button')].some(b=>['config','permissoes','dono'].includes(b.dataset.v)&&getComputedStyle(b).display!=='none')), 'admin: continua sem os itens do dono');
  ok(erros.length===0, 'admin: sem erro no console'); await ctx.close(); }

srv.close(); console.log(falhas?`\n${falhas} FALHA(S)`:'\nTUDO OK'); process.exit(falhas?1:0);
