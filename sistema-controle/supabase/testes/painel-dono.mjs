/* Teste de tela do PAINEL DO DONO (v-dono) no modo demonstração (painel-front, 26/12/2026).
   Roda: node sistema-controle/supabase/testes/painel-dono.mjs [raiz] [--prints DIR]   (na raiz do repositório, depois de node build.js)
   Precisa de playwright (/opt/node-tools) e @sparticuz/chromium (/home/user/render). Termina com código 1 se algo falhar.
   As RPCs da migração 97 (cfg_painel, cfg_publico, cfg_param_salvar, cfg_param_padrao, cfg_historico_listar, cfg_voltar) estão
   simuladas em demo/sbmock.js (mesmas chaves de saída do contrato; nada vai a banco nenhum). "Banco antigo" = o teste troca essas
   simulações por um erro de função inexistente, como o banco sem a 97 responde.
   --prints DIR  só tira os prints (computador 1366×768 e celular 390×844) em DIR e não confere nada.
   --prints2 DIR só tira os prints de veículos e regras por veículo (Preços, Espera e taxas, Veículos; celular com Preços aberto). */
import http from 'http'; import fs from 'fs'; import path from 'path';
import chromium from '/home/user/render/node_modules/@sparticuz/chromium/build/index.js';
import { chromium as pw } from '/opt/node-tools/node_modules/playwright/index.mjs';
const args=process.argv.slice(2); const iP2=args.indexOf('--prints2'); const PRINTS2=iP2>=0?args.splice(iP2,2)[1]:null; const iP=args.indexOf('--prints'); const PRINTS=iP>=0?args.splice(iP,2)[1]:null;
const RAIZ=path.resolve(args[0]||'.');
const srv=http.createServer((q,r)=>{ const f=path.join(RAIZ,decodeURIComponent(q.url.split('?')[0])); fs.readFile(f,(e,d)=>{ if(e){ r.writeHead(404); r.end(); return; } r.writeHead(200,{'content-type':f.endsWith('.js')?'text/javascript':f.endsWith('.html')?'text/html':'application/octet-stream'}); r.end(d); }); }).listen(0);
const BASE=`http://127.0.0.1:${srv.address().port}/megaentregas/index.html`;
const AUDIT_DE=sel=>`(()=>{ const lum=c=>{ const m=c.match(/[\\d.]+/g); if(!m) return null; let [r,g,b,a]=m.map(Number); if(a===undefined)a=1; const f=v=>{v/=255; return v<=.03928?v/12.92:Math.pow((v+.055)/1.055,2.4)}; return {L:.2126*f(r)+.7152*f(g)+.0722*f(b),a}; };
 const bgOf=el=>{ while(el){ const s=getComputedStyle(el); const c=lum(s.backgroundColor); if(s.backgroundImage&&s.backgroundImage!=='none'&&!el.classList.contains('tbl-wrap')) return null; if(c&&c.a>0.9) return c; el=el.parentElement; } return lum('rgb(255,255,255)'); };
 let n=0, ex=[]; document.querySelectorAll('${sel} *').forEach(el=>{ const r=el.getBoundingClientRect(), s=getComputedStyle(el); if(!r.width||!r.height||s.visibility==='hidden'||s.display==='none') return;
  if(![...el.childNodes].some(x=>x.nodeType===3&&x.textContent.trim().length>1)) return;
  const fg=lum(s.color), bg=bgOf(el); if(!fg||!bg) return; const hi=Math.max(fg.L,bg.L), lo=Math.min(fg.L,bg.L), k=(hi+.05)/(lo+.05), fs=parseFloat(s.fontSize);
  const need=(fs>=24||(+s.fontWeight>=700&&fs>=18.66))?3:4.5; if(k<need-0.05){ n++; ex.push(el.textContent.trim().slice(0,30)+' '+k.toFixed(2)); } }); return {n,ex:ex.slice(0,5)}; })()`;
/* alvos de toque visíveis dentro de sel com menos de 44 px de altura */
const PEQ=sel=>`[...document.querySelectorAll('${sel} button, ${sel} input:not([type=checkbox]), ${sel} select, ${sel} textarea, ${sel} [role=switch]')].filter(e=>{ const r=e.getBoundingClientRect(), s=getComputedStyle(e); return r.width&&r.height&&s.visibility!=='hidden'&&r.height<43.5&&!e.closest('.dn-ctl'); }).map(e=>(e.textContent.trim()||e.id||e.tagName).slice(0,24))`;
let falhas=0; const ok=(c,m)=>{ console.log((c?'OK   ':'FALHA ')+m); if(!c) falhas++; };
const EXE=await chromium.executablePath();
/* um navegador por janela (no chromium de processo único, fechar um contexto derruba o navegador) */
async function abrir(user,w,h,o={}){
  const br=await pw.launch({ executablePath: EXE, args: chromium.args, headless:true });
  const ctx=await br.newContext({viewport:{width:w,height:h}}); ctx.close=()=>br.close(); const p=await ctx.newPage(); const erros=[];
  p.on('pageerror',e=>erros.push(e.message)); p.on('console',m=>{ if(m.type()==='error'&&!/Failed to load resource|ERR_FAILED|net::/.test(m.text())) erros.push('console: '+m.text()); });
  if(o.velho) await p.route(/sbmock\.js/, async r=>{ const resp=await r.fetch(); let t=await resp.text();
    for(const fn of ['cfg_painel','cfg_publico','cfg_historico_listar']) t=t.replace(fn+'(db','__sem94_'+fn+'(db').replace('const rpcs={','const rpcs={'+fn+'(){ throw "Could not find the function public.'+fn+' in the schema cache"; },');
    await r.fulfill({response:resp, body:t}); });
  await ctx.route(/unpkg|soltoupegou\.com|tile|mapbox|jsdelivr|cdn\.|fonts\.g/, r=>r.abort());
  await p.goto(BASE+'?demo_u=dono'); await p.waitForTimeout(1000);
  await p.evaluate(([prep])=>{ const db=JSON.parse(localStorage.getItem('__demodb'));
    if(!db.users.find(u=>u.id==='adm')){ db.users.push({id:'adm',email:'admin@demo.soltoupegou'}); db.membros.push({user_id:'adm',email:'admin@demo.soltoupegou',papel:'admin',ativo:true}); }
    if(prep) (new Function('db',prep))(db); localStorage.setItem('__demodb',JSON.stringify(db)); }, [o.prep||null]);
  if(o.verAdm) await p.evaluate(()=>sessionStorage.setItem('rl_ver_adm','1'));
  await p.goto(BASE+'?demo_u='+user); await p.waitForTimeout(2600);
  await p.evaluate(()=>{ window.__rpc=[]; if(typeof sbc!=='undefined'&&sbc){ const o=sbc.rpc.bind(sbc); sbc.rpc=(n,a)=>{ window.__rpc.push([n,JSON.parse(JSON.stringify(a||{}))]); return o(n,a); }; } });
  return {p,ctx,erros};
}
const rpcs=p=>p.evaluate(()=>window.__rpc.splice(0));
const digitar=async(p,id,v)=>{ await p.fill('#dni_'+id,''); await p.type('#dni_'+id,String(v)); await p.waitForTimeout(150); };
const barra=p=>p.evaluate(()=>{ const b=document.querySelector('#dnBarra'); return b&&!b.hidden?b.querySelector('.dn-n').textContent.trim():''; });
/* parâmetros já gravados no "banco" do demo (para abrir o app do motoboy/empresa com eles) */
const PREP_PARAMS=(vals)=>`const L=[["aviso.faixa_ligada","bool",false],["aviso.faixa_texto","texto",""],["cancelamento.taxa_deslocamento","num",15,"R$"],["bloqueio.dias_permitidos","lista_int",[1,3,7],"dias"],["operacao.pausar_fretes","bool",false],["operacao.mensagem_pausa","texto","Novos fretes estão pausados no momento. Tente de novo mais tarde."]];
  const V=${JSON.stringify(vals)}; db.cfg_parametros=L.map(([chave,tipo,pad,un])=>({chave,grupo:chave.split(".")[0],nivel:"simples",tipo,valor:chave in V?V[chave]:pad,padrao:pad,minimo:0,maximo:200,unidade:un||null,publico:true,rotulo:chave,ajuda:null}));`;

async function prints(dir){
  fs.mkdirSync(dir,{recursive:true}); const P=f=>path.join(dir,f);
  { const {p,ctx}=await abrir('dono',1366,768);
    /* um pouco de histórico para a visão geral não ficar vazia */
    await p.evaluate(async()=>{ await sbc.rpc('cfg_param_salvar',{p_chave:'cancelamento.taxa_deslocamento',p_valor:18,p_motivo:'reajuste de dezembro'}); await sbc.rpc('cfg_salvar',{p_chave:'espera',p_valor:{minutos_gratis:10,valor_minuto:0.5}}); await sbc.rpc('cfg_param_salvar',{p_chave:'aviso.faixa_ligada',p_valor:true}); await sbc.rpc('cfg_param_salvar',{p_chave:'aviso.faixa_texto',p_valor:'Feriado de Ano Novo: suporte só até 14h no dia 31.'}); cfgPubCarregar(); });
    await p.evaluate(()=>show('dono')); await p.waitForTimeout(900);
    await p.screenshot({path:P('computador-visao-geral.png')});
    await p.evaluate(()=>dnIrSec('precos')); await p.waitForTimeout(400); await digitar(p,'t_f2v','28'); await p.evaluate(()=>dnSimEx(8,2,false)); await p.waitForTimeout(300);
    await p.evaluate(()=>window.scrollTo(0,0)); await p.screenshot({path:P('computador-precos-simulador.png')});
    await p.evaluate(()=>{ document.querySelector('#dnComo').scrollIntoView({block:'center'}); }); await p.waitForTimeout(200); await p.screenshot({path:P('computador-precos-como-fica-e-barra.png')});
    await p.evaluate(()=>dnRevisar()); await p.waitForTimeout(400); await p.screenshot({path:P('computador-confirmacao-antes-depois.png')});
    await p.evaluate(()=>{ closeModal(); dnDescartar(); dnIrSec('hist'); }); await p.waitForTimeout(700); await p.evaluate(()=>window.scrollTo(0,0)); await p.screenshot({path:P('computador-historico.png')});
    await p.evaluate(()=>{ dnIrSec('avancado'); dnAv('avancado',true); }); await p.waitForTimeout(400); await p.evaluate(()=>window.scrollTo(0,0)); await p.screenshot({path:P('computador-avancado.png')});
    await p.evaluate(()=>{ const b=document.querySelector('#dnBusca'); b.value='raio'; dnBuscar('raio'); }); await p.waitForTimeout(200); await p.screenshot({path:P('computador-busca.png')});
    await ctx.close(); }
  { const {p,ctx}=await abrir('dono',390,844,{prep:PREP_PARAMS({})});
    await p.evaluate(()=>show('dono')); await p.waitForTimeout(900); await p.screenshot({path:P('celular-lista-de-secoes.png')});
    await p.evaluate(()=>dnIrSec('espera')); await p.waitForTimeout(400); await digitar(p,'e_min','20'); await p.waitForTimeout(200);
    await p.screenshot({path:P('celular-secao-aberta-barra-salvar.png')});
    await ctx.close(); }
  { const {p,ctx}=await abrir('moto1',390,844,{prep:PREP_PARAMS({"aviso.faixa_ligada":true,"aviso.faixa_texto":"Feriado de Ano Novo: suporte só até 14h no dia 31."})});
    await p.waitForTimeout(800); await p.screenshot({path:P('celular-faixa-de-aviso-motoboy.png')}); await ctx.close(); }
  console.log('prints em '+dir);
}
async function prints2(dir){
  fs.mkdirSync(dir,{recursive:true}); const P=f=>path.join(dir,f);
  { const {p,ctx}=await abrir('dono',1366,768);
    await p.evaluate(()=>show('dono')); await p.waitForTimeout(900);
    await p.evaluate(()=>dnIrSec('precos')); await p.waitForTimeout(400);
    await p.evaluate(()=>dnSimEx(45,1,false,{v:'utilitario_medio',ret:true,aj:true})); await p.waitForTimeout(200); await digitar(p,'vt_utilitario_medio_valor','240'); await p.waitForTimeout(200);
    await p.evaluate(()=>window.scrollTo(0,0)); await p.screenshot({path:P('computador-precos-veiculo-e-simulador.png')});
    await p.evaluate(()=>{ [...document.querySelectorAll('.dn-vb-p .dn-g')].pop().scrollIntoView({block:'start'}); window.scrollBy(0,-90); }); await p.waitForTimeout(200); await p.screenshot({path:P('computador-precos-retorno-ajudante-e-barra.png')});
    await p.evaluate(()=>dnDescartar()); await p.evaluate(()=>dnIrSec('espera')); await p.waitForTimeout(300);
    await p.evaluate(()=>dnVbIr('espera','caminhao')); await p.waitForTimeout(200);
    await p.evaluate(()=>window.scrollTo(0,0)); await p.screenshot({path:P('computador-espera-e-taxas.png')});
    await p.evaluate(()=>{ document.querySelector('.dn-vb-p').scrollIntoView({block:'start'}); window.scrollBy(0,-170); }); await p.waitForTimeout(200); await p.screenshot({path:P('computador-espera-por-veiculo.png')});
    await p.evaluate(()=>dnIrSec('veic')); await p.waitForTimeout(300); await p.evaluate(()=>window.scrollTo(0,0)); await p.screenshot({path:P('computador-veiculos.png')});
    await p.evaluate(()=>{ show('orcamentos'); }); await p.waitForTimeout(900); await p.evaluate(()=>{ document.querySelector('#spTabCard').scrollIntoView({block:'start'}); window.scrollBy(0,-20); }); await p.waitForTimeout(200); await p.screenshot({path:P('computador-orcamentos-aviso.png')});
    await p.evaluate(()=>{ CFGU.aba='regras'; show('config'); }); await p.waitForTimeout(900); await p.evaluate(()=>window.scrollTo(0,0)); await p.screenshot({path:P('computador-configuracoes-aviso.png')});
    await p.evaluate(()=>{ const c=[...document.querySelectorAll('#cfgRegBox .cfg-card')].find(x=>/Créditos/.test(x.querySelector('h3').textContent)); c.scrollIntoView({block:'center'}); }); await p.waitForTimeout(200); await p.screenshot({path:P('computador-configuracoes-creditos-valor-salvo.png')});
    await ctx.close(); }
  { const {p,ctx}=await abrir('dono',390,844);
    await p.evaluate(()=>show('dono')); await p.waitForTimeout(900); await p.evaluate(()=>dnIrSec('precos')); await p.waitForTimeout(400);
    await p.evaluate(()=>dnVbIr('precos','utilitario_medio')); await digitar(p,'vt_utilitario_medio_valor','240'); await p.waitForTimeout(200);
    await p.evaluate(()=>window.scrollTo(0,0)); await p.screenshot({path:P('celular-precos-aberto.png')});
    await p.evaluate(()=>{ document.querySelector('#dnSimR').scrollIntoView({block:'center'}); }); await p.waitForTimeout(200); await p.screenshot({path:P('celular-precos-simulador.png')});
    await ctx.close(); }
  console.log('prints em '+dir);
}
if(PRINTS2){ await prints2(PRINTS2); srv.close(); process.exit(0); }
if(PRINTS){ await prints(PRINTS); srv.close(); process.exit(0); }

/* ---------------- 1. dono no computador ---------------- */
{ const {p,ctx,erros}=await abrir('dono',1366,768);
  const item=await p.evaluate(()=>{ const b=document.querySelector('#navDono'); const c=document.querySelector('#nav button[data-v="config"]'); return {tem:!!b&&getComputedStyle(b).display!=='none',txt:b&&b.textContent.trim(),antes:!!b&&!!c&&(b.compareDocumentPosition(c)&Node.DOCUMENT_POSITION_FOLLOWING)>0}; });
  ok(item.tem&&/Painel do dono/.test(item.txt)&&item.antes, `dono: vê "${item.txt}" no menu, logo acima de Configurações gerais`);
  await p.evaluate(()=>show('dono')); await p.waitForTimeout(900);
  const tela=await p.evaluate(()=>({on:!!document.querySelector('#v-dono.on'),h:(document.querySelector('#v-dono h2')||{}).textContent,menu:document.querySelectorAll('#dnMenu button').length,selo:!!document.querySelector('#v-dono .dn-selo')}));
  ok(tela.on&&/Painel do dono/.test(tela.h)&&tela.menu===11&&tela.selo, `dono: tela abre com 11 seções e o selo "Só o dono" (${tela.menu})`);
  const vg=await p.evaluate(()=>({pausa:!!document.querySelector('.dn-pausa-b'),cards:document.querySelectorAll('.dn-vg-c').length,txt:document.querySelector('#dnCorpo').textContent}));
  ok(vg.pausa&&vg.cards>=5&&/DESLIGADA/.test(vg.txt)&&/Moto/.test(vg.txt), `visão geral: botão de pausar, ${vg.cards} cartões de estado (cobrança, preço, veículos…)`);
  /* 2. editar campo → barra "1 alteração não salva" e simulador igual à função de preço do app */
  await p.evaluate(()=>dnIrSec('precos')); await p.waitForTimeout(300);
  ok((await barra(p))==='', 'preços: sem alteração, a barra de salvar fica escondida');
  await digitar(p,'t_f2v','28');
  ok(/1 alteração não salva/.test(await barra(p)), `preços: mudou 1 campo → "${await barra(p)}"`);
  const era=await p.evaluate(()=>({mud:document.querySelector('#dnc_t_f2v').classList.contains('mud'),pe:document.querySelector('#dnp_t_f2v').textContent}));
  ok(era.mud&&/era R\$\s?25,00/.test(era.pe)&&/Padrão: R\$\s?25,00/.test(era.pe), `preços: campo marcado com "era R$ 25,00" e "Padrão: R$ 25,00" (${era.pe.replace(/\s+/g,' ')})`);
  for(const [km,n,v,enc] of [[8,2,'moto',false],[12,1,'moto',false],[30,3,'utilitario',false],[120,1,'moto',true],[40,2,'carro',false]]){
    await p.evaluate(([km,n,v,enc])=>{ document.querySelector('#dnSimV').value=v; DONO.sim.v=v; dnSimEx(km,n,enc); },[km,n,v,enc]); await p.waitForTimeout(80);
    const s=await p.evaluate(([km,n,v,enc])=>{ const t=JSON.parse(JSON.stringify((DONO.R.tabela_oficial||{}).valor||{})); const novo={...t,faixa2_valor:28};
      return {tela:Number(document.querySelector('#dnSimNovo').dataset.v),hojeTela:Number(document.querySelector('#dnSimHoje').dataset.v),app:spPreco(km,n,v,novo,enc),appHoje:spPreco(km,n,v,t,enc),frase:document.querySelector('.dn-sim-frase').textContent}; },[km,n,v,enc]);
    ok(s.tela===s.app&&s.hojeTela===s.appHoje, `simulador ${km} km, ${n} entrega(s), ${v}${enc?' encaixe':''}: R$ ${s.tela} (app: ${s.app}) · hoje R$ ${s.hojeTela} (app: ${s.appHoje})`); }
  await p.evaluate(()=>{ document.querySelector('#dnSimV').value='moto'; DONO.sim.v='moto'; dnSimEx(12,1,false); }); await p.waitForTimeout(80);
  ok(/fica R\$\s?28,00, hoje R\$\s?25,00/.test(await p.evaluate(()=>document.querySelector('.dn-sim-frase').textContent)), 'simulador: "frete de 12 km com 1 entrega de moto fica R$ 28,00, hoje R$ 25,00"');
  /* 3. risco: confirmação antes → depois com "Entendi" */
  await rpcs(p); await p.click('#dnRev'); await p.waitForTimeout(300);
  const rev=await p.evaluate(()=>({h:document.querySelector('#modal .modal-h').textContent,l:document.querySelector('.dn-rev-lista').textContent.replace(/\s+/g,' '),dis:document.querySelector('#dnSalvarB').disabled,ef:(document.querySelector('.dn-efeito')||{}).textContent||''}));
  ok(/Mudar o preço do frete/.test(rev.h)&&/R\$\s?25,00 → passa para R\$\s?28,00 \(\+12%\)/.test(rev.l)&&rev.dis, `risco: janela "${rev.h}" com antes → depois (+12%) e botão travado até marcar "Entendi"`);
  ok(/passa de R\$\s?25,00 para R\$\s?28,00/.test(rev.ef)&&/não mudam/.test(rev.ef), 'risco: efeito calculado ("um frete de 12 km … passa de R$ 25,00 para R$ 28,00") e "os já soltos não mudam"');
  await p.check('#dnEntendi'); await p.click('#dnSalvarB'); await p.waitForTimeout(700);
  const r1=(await rpcs(p)).filter(x=>/cfg_/.test(x[0])&&!/historico|painel|publico/.test(x[0]));
  ok(r1.length===1&&r1[0][0]==='cfg_salvar'&&r1[0][1].p_chave==='tabela_oficial'&&r1[0][1].p_valor.faixa2_valor===28&&r1[0][1].p_valor.faixa1_km===6&&r1[0][1].p_valor.carro_tab&&r1[0][1].p_valor.fator, `salvar: cfg_salvar('tabela_oficial') com o objeto completo e faixa2_valor=28 (${JSON.stringify(r1.map(x=>x[0]))})`);
  ok((await barra(p))===''&&!(await p.evaluate(()=>document.querySelector('#ov').classList.contains('show'))), 'salvar: janela fecha e a barra some');
  ok(await p.evaluate(()=>JSON.parse(localStorage.getItem('__demodb')).config_sistema.find(c=>c.chave==='tabela_oficial').valor.faixa2_valor===28), 'salvar: valor gravado no "banco" do demo');
  /* mudança grande (> 30%) */
  await digitar(p,'t_f1v','9'); await p.click('#dnRev'); await p.waitForTimeout(300);
  ok(/Mudança grande/.test(await p.evaluate(()=>(document.querySelector('.dn-grande')||{}).textContent||'')), 'risco: R$ 20 → R$ 9 (−55%) mostra a faixa vermelha "Mudança grande … confira se não faltou um zero"');
  await p.evaluate(()=>closeModal());
  /* erro de faixa: mensagem embaixo do campo, sem salvar */
  await digitar(p,'t_f2km','3'); await p.waitForTimeout(100);
  const e1=await p.evaluate(()=>document.querySelector('#dne_t_f2km').textContent);
  ok(/2ª faixa precisa ser maior que a 1ª/.test(e1), `validação: "${e1}"`);
  await p.click('#dnRev'); await p.waitForTimeout(200);
  ok(!(await p.evaluate(()=>document.querySelector('#ov').classList.contains('show'))), 'validação: com erro, "Revisar e salvar" não abre a janela');
  /* aviso ao sair com alterações */
  await p.evaluate(()=>dnIrSec('espera')); await p.waitForTimeout(200);
  ok(/Sair sem salvar/.test(await p.evaluate(()=>document.querySelector('#modal .modal-h').textContent)), 'sair da seção com alteração pergunta "Sair sem salvar?"');
  await p.evaluate(()=>dnContinuar()); await p.waitForTimeout(100);
  ok(await p.evaluate(()=>DONO.sec==='precos'&&dnNMud()===2), '"Continuar editando" mantém a seção e as 2 alterações');
  await p.evaluate(()=>show('painel')); await p.waitForTimeout(200);
  ok(await p.evaluate(()=>!!document.querySelector('#v-dono.on')&&/Sair sem salvar/.test(document.querySelector('#modal .modal-h').textContent)), 'ir para outra tela do menu também pergunta antes');
  await p.evaluate(()=>dnSairDescartar()); await p.waitForTimeout(400);
  ok(await p.evaluate(()=>!!document.querySelector('#v-painel.on')), '"Sair e descartar" leva para a outra tela');
  /* 4. parâmetro solto (taxa de deslocamento): cfg_param_salvar com o valor e o motivo */
  await p.evaluate(()=>show('dono')); await p.waitForTimeout(700); await p.evaluate(()=>dnIrSec('espera')); await p.waitForTimeout(300);
  const tx=await p.evaluate(()=>document.querySelector('#dnp_p_taxa').textContent);
  ok(/Padrão ✓/.test(tx), `taxa: mostra "Padrão ✓" quando igual ao padrão (${tx.trim()})`);
  await digitar(p,'p_taxa','20'); await rpcs(p); await p.click('#dnRev'); await p.waitForTimeout(300);
  ok(await p.evaluate(()=>document.querySelector('#dnSalvarB').disabled&&/R\$\s?15,00 → passa para R\$\s?20,00/.test(document.querySelector('.dn-rev-lista').textContent.replace(/\s+/g,' '))), 'taxa: confirmação antes → depois (R$ 15,00 → R$ 20,00) com "Entendi"');
  await p.fill('#dnMotivo','teste do painel'); await p.check('#dnEntendi'); await p.click('#dnSalvarB'); await p.waitForTimeout(700);
  const r2=(await rpcs(p)).filter(x=>x[0]==='cfg_param_salvar');
  ok(r2.length===1&&r2[0][1].p_chave==='cancelamento.taxa_deslocamento'&&r2[0][1].p_valor===20&&r2[0][1].p_motivo==='teste do painel', `taxa: cfg_param_salvar(cancelamento.taxa_deslocamento, 20, "teste do painel") (${JSON.stringify(r2[0]&&r2[0][1])})`);
  ok(await p.evaluate(()=>spTaxaDesloc()===20), 'taxa: o app relê cfg_publico depois de salvar (taxa agora R$ 20)');
  /* 5. voltar ao padrão: regra (só preenche) e parâmetro (salva com cfg_param_padrao) */
  await digitar(p,'e_min','25'); await p.evaluate(()=>dnPadraoCampo('e_min')); await p.waitForTimeout(100);
  ok(await p.evaluate(()=>document.querySelector('#dni_e_min').value==='15'&&document.querySelector('#dnBarra').hidden), 'voltar ao padrão (espera): campo volta a 15 e, igual ao salvo, a barra some');
  await p.evaluate(()=>dnPadraoCampo('p_taxa')); await p.waitForTimeout(100);
  ok(/1 alteração não salva/.test(await barra(p))&&await p.evaluate(()=>document.querySelector('#dni_p_taxa').value==='15'), 'voltar ao padrão (taxa): preenche R$ 15 e espera o Salvar');
  await rpcs(p); await p.click('#dnRev'); await p.waitForTimeout(250); await p.check('#dnEntendi'); await p.click('#dnSalvarB'); await p.waitForTimeout(700);
  const r3=(await rpcs(p)).filter(x=>/^cfg_param/.test(x[0]));
  ok(r3.length===1&&r3[0][0]==='cfg_param_padrao'&&r3[0][1].p_chave==='cancelamento.taxa_deslocamento', `voltar ao padrão: salva com cfg_param_padrao (${JSON.stringify(r3)})`);
  /* 6. lista de prazos de bloqueio (chips) */
  await p.evaluate(()=>{ dnIrSec('pag'); dnAv('pag',true); }); await p.waitForTimeout(300);
  await p.evaluate(()=>dnLista('p_bloq','-',3)); await p.fill('#dni_p_bloq','15'); await p.evaluate(()=>dnLista('p_bloq','+')); await p.waitForTimeout(100);
  await rpcs(p); await p.click('#dnRev'); await p.waitForTimeout(250); await p.click('#dnSalvarB'); await p.waitForTimeout(700);
  const r4=(await rpcs(p)).filter(x=>x[0]==='cfg_param_salvar');
  ok(r4.length===1&&r4[0][1].p_chave==='bloqueio.dias_permitidos'&&JSON.stringify(r4[0][1].p_valor)==='[1,7,15]', `bloqueio: lista editável salva [1,7,15] (${JSON.stringify(r4[0]&&r4[0][1].p_valor)})`);
  await p.evaluate(()=>{ show('equipe'); }); await p.waitForTimeout(600); await p.evaluate(()=>cadBloqAbrir('moto1')); await p.waitForTimeout(200);
  const chips=await p.evaluate(()=>[...document.querySelectorAll('#blqDias button')].map(b=>b.textContent.trim()+(b.classList.contains('on')?'*':'')));
  ok(chips.join('|')==='1 dia*|7 dias|15 dias|Sem prazo', `modal de bloquear usa bloqueio.dias_permitidos (${chips.join(', ')})`);
  await p.evaluate(()=>{ closeModal(); show('dono'); }); await p.waitForTimeout(700);
  /* 7. histórico: lista e desfazer (cfg_voltar com confirmação) */
  await p.evaluate(()=>dnIrSec('hist')); await p.waitForTimeout(600);
  const hl=await p.evaluate(()=>[...document.querySelectorAll('#dnHist .dn-h')].map(h=>h.querySelector('.dn-h-c').textContent.replace(/\s+/g,' ').trim()));
  ok(hl.length>=4&&/Prazos de bloqueio/.test(hl[0])&&/Taxa de deslocamento/.test(hl.join('|'))&&/Moto — valor da 2ª faixa: R\$\s?25,00 → passou para R\$\s?28,00|Moto — valor da 2ª faixa/.test(hl.join('|')), `histórico: ${hl.length} linhas com nome amigável, antes → depois, quem e quando (1ª: ${hl[0]&&hl[0].slice(0,90)})`);
  ok(/teste do painel/.test(hl.join('|')), 'histórico: mostra o motivo');
  const idTaxa=await p.evaluate(()=>{ const h=DONO.histPag.find(x=>x.chave==='cancelamento.taxa_deslocamento'&&x.depois===20); return h&&h.id; });
  await p.evaluate(id=>dnDesfazer(id),idTaxa); await p.waitForTimeout(250);
  const dz=await p.evaluate(()=>({h:document.querySelector('#modal .modal-h').textContent,t:document.querySelector('#modal .modal-b').textContent.replace(/\s+/g,' ')}));
  ok(/Desfazer esta alteração/.test(dz.h)&&/R\$\s?20,00 → volta para R\$\s?15,00/.test(dz.t)&&/mudou de novo depois/.test(dz.t), `desfazer: pede confirmação com "R$ 20,00 → volta para R$ 15,00" e avisa que mudou de novo depois`);
  await rpcs(p); await p.click('#dnDesB'); await p.waitForTimeout(700);
  const r5=(await rpcs(p)).filter(x=>x[0]==='cfg_voltar');
  ok(r5.length===1&&r5[0][1].p_hist===idTaxa, `desfazer: chama cfg_voltar(p_hist=${idTaxa})`);
  /* 8. busca de configuração */
  await p.evaluate(()=>{ const b=document.querySelector('#dnBusca'); b.value='raio'; dnBuscar('raio'); }); await p.waitForTimeout(150);
  const br=await p.evaluate(()=>[...document.querySelectorAll('#dnBuscaRes button')].map(b=>b.textContent));
  ok(br.some(x=>/Moto — raio inicial/.test(x)), `busca "raio": acha ${br.length} resultado(s) (${br.slice(0,3).map(x=>x.slice(0,30)).join(' | ')})`);
  await p.evaluate(()=>{ const b=document.querySelector('#dnBusca'); b.value='mapbox'; dnBuscar('mapbox'); }); await p.waitForTimeout(100);
  await p.evaluate(()=>{ const i=DONO.busca.findIndex(x=>x.id==='m_token'); dnBuscaIr(i); }); await p.waitForTimeout(300);
  ok(await p.evaluate(()=>DONO.sec==='avancado'&&!!document.querySelector('#dnc_m_token.dn-pisca')&&document.activeElement&&document.activeElement.id==='dni_m_token'), 'busca "mapbox": abre o Avançado (mesmo escondido), rola até o campo e pisca');
  await digitar(p,'m_token','sk.segredo123456789012345');
  ok(/chave pública/.test(await p.evaluate(()=>document.querySelector('#dne_m_token').textContent)), 'mapa: recusa chave que não começa com pk.');
  await p.evaluate(()=>dnDescartar());
  /* 9. pausar novos fretes */
  await p.evaluate(()=>dnIrSec('geral')); await p.waitForTimeout(200); await p.click('.dn-pausa-b'); await p.waitForTimeout(250);
  ok(await p.evaluate(()=>document.querySelector('#dnPausaB').disabled&&/aceitando → passa para pausados/.test(document.querySelector('#modal .dn-rev-lista').textContent.replace(/\s+/g,' '))), 'pausar: confirmação antes → depois e botão travado até marcar');
  await rpcs(p); await p.check('#modal .dn-entendi input'); await p.click('#dnPausaB'); await p.waitForTimeout(700);
  const r6=(await rpcs(p)).filter(x=>x[0]==='cfg_param_salvar');
  ok(r6.some(x=>x[1].p_chave==='operacao.pausar_fretes'&&x[1].p_valor===true), 'pausar: cfg_param_salvar(operacao.pausar_fretes, true)');
  ok(await p.evaluate(()=>/PAUSADOS/.test(document.querySelector('.dn-pausa').textContent)&&/pausados/.test(document.querySelector('#spFaixaAdm').textContent)), 'pausar: visão geral mostra PAUSADOS e a equipe vê a faixa de pausa');
  await p.click('.dn-pausa-b'); await p.waitForTimeout(200); await p.click('#dnPausaB'); await p.waitForTimeout(700);
  ok(await p.evaluate(()=>/aceitando/.test(document.querySelector('.dn-pausa').textContent)), 'voltar a aceitar fretes');
  /* 10. faixa de aviso: liga, prévia, salva */
  await p.evaluate(()=>dnIrSec('avisos')); await p.waitForTimeout(200); await p.click('#dni_p_faixa'); await digitar(p,'p_faixa_t','Feriado: suporte até 14h');
  ok(/Feriado: suporte até 14h/.test(await p.evaluate(()=>document.querySelector('#dnPrev').textContent)), 'avisos: pré-visualização da faixa');
  await rpcs(p); await p.click('#dnRev'); await p.waitForTimeout(250); await p.click('#dnSalvarB'); await p.waitForTimeout(800);
  const r7=(await rpcs(p)).filter(x=>x[0]==='cfg_param_salvar').map(x=>x[1].p_chave+'='+JSON.stringify(x[1].p_valor));
  ok(r7.includes('aviso.faixa_ligada=true')&&r7.includes('aviso.faixa_texto="Feriado: suporte até 14h"'), `avisos: salva os dois parâmetros (${r7.join(', ')})`);
  ok(/Feriado: suporte até 14h/.test(await p.evaluate(()=>document.querySelector('#spFaixaAdm').textContent)), 'avisos: a faixa aparece no topo do painel da equipe');
  /* 11. contraste AA e alvos de toque em todas as seções */
  for(const s of ['geral','precos','espera','creditos','dist','veic','pag','avisos','admins','avancado','hist']){ await p.evaluate(s=>{ dnIrSec(s); if(s!=='geral'&&s!=='hist') dnAv(s,true); },s); await p.waitForTimeout(s==='hist'?500:150);
    const a=await p.evaluate(AUDIT_DE('#v-dono')); ok(a.n===0, `computador ${s}: contraste AA (${a.n}${a.n?': '+a.ex.join(' | '):''})`);
    const pq=await p.evaluate(PEQ('#v-dono')); ok(pq.length===0, `computador ${s}: alvos com 44 px ou mais (${pq.slice(0,5).join(' | ')})`); }
  await p.evaluate(()=>{ dnIrSec('creditos'); }); await p.click('#dni_c_cobrar'); await p.click('#dnRev'); await p.waitForTimeout(300);
  const cb=await p.evaluate(()=>({h:document.querySelector('#modal .modal-h').textContent,f:!!document.querySelector('.dn-efeito .dn-forte'),dis:document.querySelector('#dnSalvarB').disabled}));
  ok(/Ligar a cobrança/.test(cb.h)&&cb.f&&cb.dis, 'créditos: ligar a cobrança mostra alerta forte e pede "Entendi"');
  const am=await p.evaluate(AUDIT_DE('#modal')); ok(am.n===0, `janela de revisão: contraste AA (${am.n}${am.n?': '+am.ex.join(' | '):''})`);
  await p.evaluate(()=>{ closeModal(); dnDescartar(); });
  ok(erros.length===0, `dono computador: sem erro no console (${erros.slice(0,3).join(' | ')})`);
  await ctx.close(); }

/* ---------------- 1b. veículos e regras por veículo (tabela_oficial.veic_tab, migrações 95/96) ---------------- */
{ /* já existe uma tabela salva com valores próprios (furgão R$ 350, carro R$ 80): salvar outra coisa não pode perder nada */
  const PREP_TAB=`db.config_sistema.push({chave:"tabela_oficial",valor:{faixa1_km:6,faixa1_valor:20,faixa2_km:16,faixa2_valor:25,por_km_acima:1.5,ponto_extra:2,fator:{carro:1.8,utilitario:2.5,caminhao:4},carro_tab:{ate_km:23,valor:80,por_km:3,ponto_extra:5},veic_tab:{furgao:{nome:"Iveco, Master baú",ate_km:30,valor:350,por_km:5,ponto_extra:25,retorno_pct:60,ajudante:90}}}});`;
  const {p,ctx,erros}=await abrir('dono',1366,768,{prep:PREP_TAB});
  await p.evaluate(()=>show('dono')); await p.waitForTimeout(900); await p.evaluate(()=>dnIrSec('precos')); await p.waitForTimeout(300);
  const ch=await p.evaluate(()=>[...document.querySelectorAll('.dn-vchips button')].map(b=>b.id.slice(5)+':'+b.querySelector('.dn-vn').textContent));
  ok(ch.length===6&&['utilitario_medio','furgao','caminhao','utilitario','carro','moto'].every(k=>ch.some(x=>x.startsWith(k+':'))), `preços: filtro com os 6 veículos, inclusive os novos (${ch.join(' | ')})`);
  await p.evaluate(()=>dnVbIr('precos','utilitario_medio')); await p.waitForTimeout(150);
  const blk=await p.evaluate(()=>({ids:[...document.querySelectorAll('.dn-vb-p .dn-campo')].map(c=>c.dataset.id),h:document.querySelector('.dn-vb-h').textContent,d:(document.querySelector('.dn-vb-d')||{}).textContent,sim:document.querySelector('#dnSimV').value}));
  ok(['ate_km','valor','por_km','ponto_extra','retorno_pct','ajudante'].every(c=>blk.ids.includes('vt_utilitario_medio_'+c))&&/Utilitário médio/.test(blk.h)&&/HR, Bongo/.test(blk.d||'')&&blk.sim==='utilitario_medio', `preços: bloco do utilitário médio com até X km, valor, por km, parada extra, retorno e ajudante; o simulador acompanha (${blk.ids.length} campos)`);
  await p.evaluate(()=>dnVbIr('precos','caminhao')); await p.waitForTimeout(100);
  ok(/a combinar/.test(await p.evaluate(()=>document.querySelector('.dn-vb-p').textContent)), 'preços: caminhão aparece como "a combinar"');
  await p.evaluate(()=>dnVbIr('precos','furgao')); await p.waitForTimeout(100);
  ok(await p.evaluate(()=>document.querySelector('#dni_vt_furgao_valor').value==='350'&&document.querySelector('#dni_vt_furgao_ajudante').value==='90'), 'preços: Iveco mostra o valor salvo (R$ 350, ajudante R$ 90), não o padrão');
  /* edita valores em edição de 3 veículos e confere o simulador contra a função de preço do app, com e sem retorno e ajudante */
  await p.evaluate(()=>dnVbIr('precos','utilitario_medio')); await digitar(p,'vt_utilitario_medio_valor','240'); await digitar(p,'vt_utilitario_medio_retorno_pct','40'); await digitar(p,'vt_utilitario_medio_ajudante','80');
  await p.evaluate(()=>dnVbIr('precos','carro')); await digitar(p,'vt_carro_ajudante','75');
  await p.evaluate(()=>dnVbIr('precos','moto')); await digitar(p,'t_ponto','3');
  ok(/5 alterações não salvas/.test(await barra(p)), `preços: alterações em 3 veículos somam na mesma barra (${await barra(p)})`);
  ok(await p.evaluate(()=>['utilitario_medio','carro','moto'].every(v=>document.querySelector('#dnVp_'+v).classList.contains('on'))&&!document.querySelector('#dnVp_furgao').classList.contains('on')), 'preços: o filtro marca com um ponto os veículos com alteração');
  let bate=0, tot=0, ex='';
  for(const v of ['moto','carro','utilitario','utilitario_medio','furgao','caminhao']) for(const [km,n,ret,aj,volta] of [[12,1,false,false,null],[45,2,true,false,null],[45,1,true,true,30],[8,3,false,true,null]]){
    const r=await p.evaluate(([v,km,n,ret,aj,volta])=>{ dnSimEx(km,n,false,{v,ret,aj,volta}); const t=JSON.parse(JSON.stringify((DONO.R.tabela_oficial||{}).valor||{}));
      const novo=JSON.parse(JSON.stringify(t)); novo.veic_tab=novo.veic_tab||{}; novo.veic_tab.utilitario_medio={...(novo.veic_tab.utilitario_medio||{}),valor:240,retorno_pct:40,ajudante:80}; novo.veic_tab.carro={...(novo.veic_tab.carro||{}),ajudante:75}; novo.ponto_extra=3;
      const temAj=aj&&spAjud(v,spTab(novo))!=null, kmT=ret?km+(volta??km):km, nT=ret?n+1:n, x=ret?{ret:true,kmIda:km,aj:temAj}:{aj:temAj};
      return {tela:Number(document.querySelector('#dnSimNovo').dataset.v),app:spPreco(kmT,nT,v,novo,false,x),hoje:Number(document.querySelector('#dnSimHoje').dataset.v),appHoje:spPreco(kmT,nT,v,t,false,{...x,aj:aj&&spAjud(v,spTab(t))!=null}),
        linhas:document.querySelectorAll('.dn-sim-det>div').length,det:spDetalhe(kmT,nT,v,false,{...x,t:novo}).length}; },[v,km,n,ret,aj,volta]);
    tot++; if(r.tela===r.app&&r.hoje===r.appHoje&&r.linhas===r.det) bate++; else ex+=` ${v} ${km}km ${n}e ${ret?'ret':''}${aj?'aj':''}: tela ${r.tela}/${r.hoje} app ${r.app}/${r.appHoje} linhas ${r.linhas}/${r.det};`; }
  ok(bate===tot, `simulador = spPreco/spDetalhe do app em ${bate} de ${tot} casos (6 veículos × com/sem retorno e ajudante, tabela em edição)${ex}`);
  const um=await p.evaluate(()=>{ dnSimEx(45,1,false,{v:'utilitario_medio',ret:true,aj:true}); return {f:document.querySelector('.dn-sim-frase').textContent.replace(/\s+/g,' '),d:document.querySelector('.dn-sim-det').textContent}; });
  ok(/com retorno e com ajudante fica R\$\s?620,00/.test(um.f)&&/Retorno à retirada \(40% do frete/.test(um.d)&&/Ajudante/.test(um.d), `simulador: utilitário médio 45 km com retorno e ajudante = 300 + 240 + 80 = R$ 620,00 (${um.f.slice(0,120)})`);
  ok(await p.evaluate(()=>{ dnSimEx(10,1,false,{v:'moto'}); return document.querySelector('#dnSimAj').disabled&&/não tem/.test(document.querySelector('#dnSimAjT').textContent); }), 'simulador: ajudante fica desligado para a moto ("este veículo não tem")');
  /* validação fora do veículo visível: Revisar leva ao veículo com erro */
  await p.evaluate(()=>dnVbIr('precos','furgao')); await digitar(p,'vt_furgao_valor','0'); await p.evaluate(()=>dnVbIr('precos','moto')); await p.click('#dnRev'); await p.waitForTimeout(250);
  ok(await p.evaluate(()=>dnVbSel('precos')==='furgao'&&/entre 1 e 5\.000/.test(document.querySelector('#dne_vt_furgao_valor').textContent)&&!document.querySelector('#ov').classList.contains('show')&&document.querySelector('#dnVp_furgao').classList.contains('err')), 'validação: valor do Iveco fora da faixa abre o Iveco, mostra o erro e não abre a revisão');
  await digitar(p,'vt_furgao_valor','350');
  /* salvar Preços: tabela_oficial completa, sem perder veic_tab e carro_tab salvos */
  await rpcs(p); await p.click('#dnRev'); await p.waitForTimeout(300);
  const rv=await p.evaluate(()=>({l:document.querySelector('.dn-rev-lista').textContent.replace(/\s+/g,' '),ef:document.querySelector('.dn-efeito').textContent}));
  ok(/Utilitário médio — valor até essa distância/.test(rv.l)&&/R\$\s?220,00 → passa para R\$\s?240,00/.test(rv.l)&&/Utilitário médio/.test(rv.ef), `revisão: antes → depois com o nome do veículo e o efeito por veículo`);
  await p.check('#dnEntendi'); await p.click('#dnSalvarB'); await p.waitForTimeout(800);
  const sv=(await rpcs(p)).filter(x=>x[0]==='cfg_salvar'); const T=sv[0]&&sv[0][1].p_valor||{};
  ok(sv.length===1&&sv[0][1].p_chave==='tabela_oficial'&&T.faixa1_km===6&&T.ponto_extra===3&&T.fator&&T.fator.utilitario===2.5&&T.carro_tab&&T.carro_tab.valor===80&&T.carro_tab.ate_km===23, `salvar Preços: tabela_oficial completa (faixas, fator, carro_tab com o R$ 80 salvo)`);
  const VT=T.veic_tab||{};
  ok(['carro','utilitario','utilitario_medio','furgao','caminhao'].every(k=>VT[k])&&VT.utilitario_medio.valor===240&&VT.utilitario_medio.retorno_pct===40&&VT.utilitario_medio.ajudante===80&&VT.furgao.valor===350&&VT.furgao.ajudante===90&&VT.furgao.retorno_pct===60&&VT.utilitario.valor===150&&VT.carro.ajudante===75&&VT.carro.espera_min===20&&!VT.moto, `salvar Preços: veic_tab com os 5 veículos (médio 240/40%/80, Iveco salvo 350/60%/90 mantido, leve no padrão, carro ajudante 75)`);
  ok(await p.evaluate(()=>{ const t=JSON.parse(localStorage.getItem('__demodb')).config_sistema.find(c=>c.chave==='tabela_oficial').valor; return t.veic_tab.utilitario_medio.valor===240&&t.veic_tab.furgao.valor===350&&t.carro_tab.valor===80; }), 'salvar Preços: gravado no "banco" do demo sem perder o Iveco nem o carro');
  /* espera por veículo */
  await p.evaluate(()=>dnIrSec('espera')); await p.waitForTimeout(300);
  ok(await p.evaluate(()=>['moto','carro','utilitario','utilitario_medio','furgao','caminhao'].every(v=>!!document.querySelector('#dnVt_'+v))&&['espera_min','espera_valor','taxa_cancel','multa_atraso'].every(c=>!!document.querySelector('#dni_vt_carro_'+c))), 'espera: filtro com os 6 veículos; carro com espera, valor por minuto, cancelamento e multa');
  await p.evaluate(()=>dnVbIr('espera','moto')); await p.waitForTimeout(100);
  ok(/usa sempre a regra geral/.test(await p.evaluate(()=>document.querySelector('.dn-vb-p').textContent)), 'espera: moto explica que usa sempre a regra geral');
  await p.evaluate(()=>dnVbIr('espera','caminhao')); await p.waitForTimeout(100);
  const cm=await p.evaluate(()=>({v:document.querySelector('#dni_vt_caminhao_espera_min').value,pe:document.querySelector('#dnp_vt_caminhao_espera_min').textContent,tx:document.querySelector('#dnp_vt_caminhao_taxa_cancel').textContent,mu:document.querySelector('#dni_vt_caminhao_multa_atraso').value,aj:document.querySelector('#dnc_vt_caminhao_multa_atraso .dn-aj').textContent}));
  ok(cm.v===''&&/Usa a regra geral \(15 min\)/.test(cm.pe)&&/Usa a regra geral \(R\$\s?15,00\)/.test(cm.tx)&&cm.mu==='50'&&/23:59/.test(cm.aj), `espera: caminhão vazio = "usa a regra geral" (${cm.pe.trim()} · ${cm.tx.trim()}), multa R$ 50 explicada`);
  await digitar(p,'vt_caminhao_espera_min','25'); await p.evaluate(()=>dnVbIr('espera','utilitario')); await digitar(p,'vt_utilitario_taxa_cancel','45'); await digitar(p,'vt_utilitario_multa_atraso','35');
  ok(/Utilitário leve esperou 40 min/.test(await p.evaluate(()=>document.querySelector('#dnEspExV').textContent))&&/cancelar R\$\s?45,00/.test(await p.evaluate(()=>document.querySelector('#dnEspQuem').textContent)), 'espera: exemplo e "quem usa qual regra" mostram o valor em edição');
  await rpcs(p); await p.click('#dnRev'); await p.waitForTimeout(250); await p.check('#dnEntendi'); await p.click('#dnSalvarB'); await p.waitForTimeout(800);
  const se=(await rpcs(p)).filter(x=>x[0]==='cfg_salvar'); const T2=(se.find(x=>x[1].p_chave==='tabela_oficial')||[,{}])[1].p_valor||{};
  ok(T2.veic_tab&&T2.veic_tab.caminhao.espera_min===25&&!('espera_valor' in T2.veic_tab.caminhao)&&T2.veic_tab.utilitario.taxa_cancel===45&&T2.veic_tab.utilitario.multa_atraso===35&&T2.veic_tab.utilitario_medio.valor===240&&T2.carro_tab.valor===80, `espera por veículo salva em tabela_oficial (caminhão 25 min, sem valor/min = regra geral; leve taxa 45 e multa 35; preços mantidos)`);
  await p.evaluate(()=>dnVbIr('espera','caminhao')); await p.evaluate(()=>dnGeralCampo('vt_caminhao_espera_min')); await p.waitForTimeout(100);
  await rpcs(p); await p.click('#dnRev'); await p.waitForTimeout(250); await p.click('#dnSalvarB'); await p.waitForTimeout(800);
  const se2=(await rpcs(p)).filter(x=>x[0]==='cfg_salvar'); const T3=(se2[0]||[,{}])[1].p_valor||{};
  ok(se2.length===1&&T3.veic_tab&&!('espera_min' in T3.veic_tab.caminhao)&&T3.veic_tab.caminhao.multa_atraso===50, '"Usar a regra geral" tira o campo do caminhão (o servidor volta a usar a espera geral)');
  for(const [s,v] of [['precos','utilitario_medio'],['espera','caminhao']]){ await p.evaluate(([s,v])=>{ dnIrSec(s); dnVbIr(s,v); },[s,v]); await p.waitForTimeout(150);
    const a=await p.evaluate(AUDIT_DE('#v-dono')); ok(a.n===0, `computador ${s}/${v}: contraste AA (${a.n}${a.n?': '+a.ex.join(' | '):''})`);
    const pq=await p.evaluate(PEQ('#v-dono')); ok(pq.length===0, `computador ${s}/${v}: alvos com 44 px ou mais (${pq.slice(0,5).join(' | ')})`); }
  /* veículos: liga/desliga dos 6, nome no app */
  await p.evaluate(()=>dnIrSec('veic')); await p.waitForTimeout(300);
  const vs=await p.evaluate(()=>[...document.querySelectorAll('#dnCorpo [role=switch]')].map(b=>b.id.slice(6)));
  ok(['moto','carro','utilitario','utilitario_medio','furgao','caminhao'].every(k=>vs.includes(k)), `veículos: liga/desliga dos 6 tipos (${vs.join(', ')})`);
  await p.click('#dni_v_utilitario_medio'); await p.fill('#dni_vn_utilitario_medio',''); await p.type('#dni_vn_utilitario_medio','HR / van'); await p.waitForTimeout(150);
  await rpcs(p); await p.click('#dnRev'); await p.waitForTimeout(250);
  ok(/HR \/ van passa a aparecer/.test(await p.evaluate(()=>document.querySelector('.dn-efeito').textContent)), 'veículos: revisão já usa o nome novo ("HR / van passa a aparecer no cadastro")');
  await p.check('#dnEntendi'); await p.click('#dnSalvarB'); await p.waitForTimeout(900);
  const sv3=(await rpcs(p)).filter(x=>x[0]==='cfg_salvar'); const VV=(sv3.find(x=>x[1].p_chave==='veiculos')||[,{}])[1].p_valor||{}, T4=(sv3.find(x=>x[1].p_chave==='tabela_oficial')||[,{}])[1].p_valor||{};
  ok(VV.utilitario_medio===true&&VV.moto===true&&VV.furgao===false&&T4.veic_tab&&T4.veic_tab.utilitario_medio.nome==='HR / van'&&T4.veic_tab.utilitario_medio.valor===240, `veículos: cfg_salvar('veiculos') com utilitario_medio=true e o nome "HR / van" em veic_tab (${JSON.stringify(VV)})`);
  await p.evaluate(()=>dnIrSec('precos')); await p.waitForTimeout(300);
  ok(await p.evaluate(()=>/HR \/ van/.test(document.querySelector('#dnVt_utilitario_medio').textContent)&&/liberado/.test(document.querySelector('#dnVt_utilitario_medio .dn-vst').textContent)), 'preços: o filtro mostra o nome novo e "liberado"');
  /* distribuição: raios dos veículos novos */
  await p.evaluate(()=>{ dnIrSec('dist'); dnAv('dist',true); }); await p.waitForTimeout(300);
  ok(await p.evaluate(()=>['utilitario_medio','furgao','caminhao'].every(k=>!!document.querySelector('#dni_d_i_'+k)&&!!document.querySelector('#dni_d_m_'+k))), 'distribuição: raio inicial e máximo também para utilitário médio, Iveco e caminhão');
  await digitar(p,'d_m_furgao','30'); await rpcs(p); await p.click('#dnRev'); await p.waitForTimeout(250); await p.check('#dnEntendi'); await p.click('#dnSalvarB'); await p.waitForTimeout(800);
  const sd=(await rpcs(p)).filter(x=>x[0]==='cfg_salvar'&&x[1].p_chave==='distribuicao'); const PV=(sd[0]&&sd[0][1].p_valor.por_veiculo)||{};
  ok(PV.furgao&&PV.furgao.raio_maximo_km===30&&PV.utilitario_medio&&PV.caminhao&&Object.keys(PV).length===6, `distribuição: salva por_veiculo dos 6 (Iveco máximo 30 km)`);
  /* Créditos: texto da tela antiga e do painel com o valor salvo (demo: R$ 0,50, 2 de quem solta, 1 de quem pega) */
  await p.evaluate(()=>{ dnIrSec('geral'); }); await p.waitForTimeout(200);
  ok(/1 crédito = R\$\s?0,50/.test(await p.evaluate(()=>document.querySelector('#dnCorpo').textContent)), 'painel: cartão de cobrança com o valor salvo (1 crédito = R$ 0,50)');
  await p.evaluate(()=>{ CFGU.aba='regras'; show('config'); }); await p.waitForTimeout(900);
  const cr=await p.evaluate(()=>{ const c=[...document.querySelectorAll('#cfgRegBox .cfg-card')].find(x=>/Créditos/.test(x.querySelector('h3').textContent)); return c?c.querySelector('.muted').textContent:''; });
  ok(/R\$\s?1,00 de quem solta \+ R\$\s?0,50 de quem pega/.test(cr)&&/1 crédito = R\$\s?0,50/.test(cr)&&!/0,75/.test(cr), `Configurações gerais: texto dos créditos usa o salvo (${cr})`);
  const av=await p.evaluate(()=>{ const a=document.querySelector('#cfgDonoAviso'); return a&&a.getBoundingClientRect().height>0?a.textContent:''; });
  ok(/Tudo isto agora está no Painel do dono, com histórico e desfazer/.test(av), 'Configurações gerais: aviso no topo leva ao Painel do dono');
  await p.click('#cfgDonoAviso button'); await p.waitForTimeout(900);
  ok(await p.evaluate(()=>!!document.querySelector('#v-dono.on')&&DONO.sec==='geral'), 'Configurações gerais: o botão abre o Painel do dono');
  /* Orçamentos → Rotas e tabela de preços: aviso para o dono e a tabela antiga continua */
  await p.evaluate(()=>show('orcamentos')); await p.waitForTimeout(900);
  const oa=await p.evaluate(()=>{ const a=document.querySelector('#spTabAviso'); return {vis:!!a&&a.getBoundingClientRect().height>0,t:a&&a.textContent,ex:document.querySelectorAll('#stEx tbody tr').length,veic:!!document.querySelector('#stV_utilitario_medio_valor'),rl:!!document.querySelector('#rlTabGrid #tcAte')}; });
  ok(oa.vis&&/Agora você edita a tabela no Painel do dono/.test(oa.t)&&oa.ex>=4&&oa.veic&&oa.rl, `Orçamentos: aviso "Agora você edita a tabela no Painel do dono"; a tabela antiga (exemplos, veículos e "Cobrar do cliente") continua (${JSON.stringify(oa)})`);
  await p.click('#spTabAviso button'); await p.waitForTimeout(1000);
  ok(await p.evaluate(()=>!!document.querySelector('#v-dono.on')&&DONO.sec==='precos'&&!!document.querySelector('.dn-vchips')), 'Orçamentos: o botão abre Preços no Painel do dono');
  ok(erros.length===0, `veículos e regras: sem erro no console (${erros.slice(0,3).join(' | ')})`);
  await ctx.close(); }
{ const {p,ctx,erros}=await abrir('adm',1366,768);
  await p.evaluate(()=>show('orcamentos')); await p.waitForTimeout(900);
  ok(await p.evaluate(()=>{ const a=document.querySelector('#spTabAviso'); return !a||a.getBoundingClientRect().height===0; }), 'Orçamentos: admin não vê o aviso do Painel do dono');
  ok(erros.length===0, 'admin Orçamentos: sem erro no console'); await ctx.close(); }

/* ---------------- 2. admin: não vê o item, show('dono') e show('v-dono') não abrem ---------------- */
{ const {p,ctx,erros}=await abrir('adm',1366,768);
  const r=await p.evaluate(()=>{ const a=!!document.querySelector('#navDono'); show('dono'); const b=!!document.querySelector('#v-dono.on'); show('v-dono'); const c=!!document.querySelector('#v-dono.on'); location.hash='dono'; return {a,b,c}; });
  await p.waitForTimeout(300); const d=await p.evaluate(()=>!!document.querySelector('#v-dono.on')||document.querySelector('#v-dono').innerHTML.length>0);
  ok(!r.a&&!r.b&&!r.c&&!d, `admin: sem o item no menu; show('dono'), show('v-dono') e #dono não abrem nada (${JSON.stringify(r)}, ${d})`);
  ok(erros.length===0, `admin: sem erro no console (${erros.slice(0,3).join(' | ')})`); await ctx.close(); }
{ const {p,ctx,erros}=await abrir('adm',390,844);
  await p.evaluate(()=>navDrawerToggle(true)); await p.waitForTimeout(200);
  ok(!(await p.evaluate(()=>[...document.querySelectorAll('#navDrawerPanel button, #navBottom button')].some(b=>b.dataset.v==='dono'))), 'admin celular: gaveta e barra de baixo sem o Painel do dono');
  ok(erros.length===0, 'admin celular: sem erro no console'); await ctx.close(); }
/* ---------------- 3. dono no "Ver como adm" ---------------- */
{ const {p,ctx,erros}=await abrir('dono',1366,768,{verAdm:true});
  const r=await p.evaluate(()=>{ const a=!!document.querySelector('#navDono'); show('dono'); return {a,on:!!document.querySelector('#v-dono.on'),faixa:!!document.querySelector('.ver-adm-faixa')}; });
  ok(r.faixa&&!r.a&&!r.on, `ver como adm: item escondido e a tela não abre (${JSON.stringify(r)})`);
  ok(erros.length===0, 'ver como adm: sem erro no console'); await ctx.close(); }

/* ---------------- 4. celular 390 ---------------- */
{ const {p,ctx,erros}=await abrir('dono',390,844);
  await p.evaluate(()=>navDrawerToggle(true)); await p.waitForTimeout(200);
  const gav=await p.evaluate(()=>{ const g=[...document.querySelectorAll('#navDrawerPanel .nav-drawer-group')].find(x=>/Sistema/.test(x.textContent)); return g?[...g.querySelectorAll('button')].map(b=>b.dataset.v):[]; });
  ok(gav[0]==='dono', `celular: Painel do dono no topo do grupo Sistema da gaveta (${gav.join(', ')})`);
  await p.evaluate(()=>{ navDrawerToggle(false); show('dono'); }); await p.waitForTimeout(800);
  const l=await p.evaluate(()=>({lista:getComputedStyle(document.querySelector('.dn-lista-m')).display!=='none',n:document.querySelectorAll('.dn-lista-m button').length,grade:getComputedStyle(document.querySelector('.dn-grade')).display,res:[...document.querySelectorAll('.dn-li-t span')].map(s=>s.textContent).slice(0,3)}));
  ok(l.lista&&l.n===11&&l.grade==='none'&&l.res[1]&&/Moto até/.test(l.res[1]), `celular: lista de seções com resumo do valor (${l.res.join(' | ')})`);
  const a0=await p.evaluate(AUDIT_DE('#v-dono')); ok(a0.n===0, `celular lista: contraste AA (${a0.n}${a0.n?': '+a0.ex.join(' | '):''})`);
  const pq0=await p.evaluate(PEQ('#v-dono')); ok(pq0.length===0, `celular lista: alvos com 44 px ou mais (${pq0.join(' | ')})`);
  await p.click('.dn-lista-m button:nth-child(3)'); await p.waitForTimeout(400);
  const s=await p.evaluate(()=>({sec:DONO.sec,voltar:getComputedStyle(document.querySelector('.dn-voltar')).display!=='none',nb:getComputedStyle(document.querySelector('#navBottom')).display,lista:getComputedStyle(document.querySelector('.dn-lista-m')).display,menu:getComputedStyle(document.querySelector('.dn-menu')).display}));
  ok(s.sec==='espera'&&s.voltar&&s.nb==='none'&&s.lista==='none'&&s.menu==='none', `celular: seção abre em tela cheia com "‹ Voltar" e sem a barra de baixo do app (${JSON.stringify(s)})`);
  await digitar(p,'e_min','20');
  const b=await p.evaluate(()=>{ const r=document.querySelector('#dnBarra').getBoundingClientRect(); return {vis:!document.querySelector('#dnBarra').hidden,bottom:Math.round(r.bottom),top:Math.round(r.top),pos:getComputedStyle(document.querySelector('#dnBarra')).position,t:document.querySelector('#dnBarra').textContent}; });
  ok(b.vis&&b.pos==='fixed'&&b.bottom<=844&&b.top>600&&/1 alteração não salva/.test(b.t), `celular: barra Salvar fixa embaixo (${b.top}–${b.bottom} px)`);
  for(const sec of ['espera','precos','creditos','dist','avisos','hist']){ if(sec!=='espera'){ await p.evaluate(()=>dnDescartar()); await p.evaluate(s=>dnIrSec(s),sec); await p.waitForTimeout(sec==='hist'?500:200); }
    const a=await p.evaluate(AUDIT_DE('#v-dono')); ok(a.n===0, `celular ${sec}: contraste AA (${a.n}${a.n?': '+a.ex.join(' | '):''})`);
    const pq=await p.evaluate(PEQ('#v-dono')); ok(pq.length===0, `celular ${sec}: alvos com 44 px ou mais (${pq.slice(0,5).join(' | ')})`);
    const lado=await p.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1); ok(lado, `celular ${sec}: nada vaza para o lado`); }
  await p.evaluate(()=>dnIrSec('espera')); await p.waitForTimeout(200); await digitar(p,'e_min','21');
  await p.click('.dn-voltar'); await p.waitForTimeout(200);
  ok(/Sair sem salvar/.test(await p.evaluate(()=>document.querySelector('#modal .modal-h').textContent)), 'celular: "‹ Voltar" com alteração pergunta antes');
  await p.evaluate(()=>dnSairDescartar()); await p.waitForTimeout(300);
  const v=await p.evaluate(()=>({lista:getComputedStyle(document.querySelector('.dn-lista-m')).display!=='none',nb:getComputedStyle(document.querySelector('#navBottom')).display}));
  ok(v.lista&&v.nb!=='none', 'celular: volta para a lista e a barra de baixo do app reaparece');
  ok(erros.length===0, `celular: sem erro no console (${erros.slice(0,3).join(' | ')})`); await ctx.close(); }

/* ---------------- 5. app do motoboy e da empresa: faixa de aviso, taxa e pausa ---------------- */
{ const {p,ctx,erros}=await abrir('moto1',390,844,{prep:PREP_PARAMS({"aviso.faixa_ligada":true,"aviso.faixa_texto":"Feriado: suporte só até 14h"})});
  const f=await p.evaluate(()=>{ const el=[...document.querySelectorAll('.sp-faixa')].find(e=>e.getBoundingClientRect().height>0); return el?{t:el.textContent,vis:true,top:Math.round(el.getBoundingClientRect().top)}:null; });
  ok(f&&f.vis&&f.top<200&&/Feriado: suporte só até 14h/.test(f.t), `motoboy: faixa de aviso no topo quando ligada (${f&&f.t}, a ${f&&f.top} px do topo)`);
  const a=await p.evaluate(AUDIT_DE('.sp-faixa-slot')); ok(a.n===0, `motoboy: faixa com contraste AA (${a.n})`);
  ok(erros.length===0, `motoboy: sem erro no console (${erros.slice(0,3).join(' | ')})`); await ctx.close(); }
{ const {p,ctx,erros}=await abrir('moto1',390,844,{prep:PREP_PARAMS({"aviso.faixa_ligada":false,"aviso.faixa_texto":"Não deve aparecer"})});
  ok(!(await p.evaluate(()=>[...document.querySelectorAll('.sp-faixa')].some(e=>e.getBoundingClientRect().height>0))), 'motoboy: faixa desligada não aparece');
  ok(erros.length===0, 'motoboy (faixa desligada): sem erro no console'); await ctx.close(); }
{ const {p,ctx,erros}=await abrir('loja',390,844,{prep:PREP_PARAMS({"cancelamento.taxa_deslocamento":22,"operacao.pausar_fretes":true,"operacao.mensagem_pausa":"Voltamos às 15h."})});
  await p.evaluate(()=>ptCancelar('x','aceito',7)); await p.waitForTimeout(200);
  ok(/taxa de deslocamento de R\$\s?22,00/.test(await p.evaluate(()=>document.querySelector('#modal').textContent)), 'empresa: aviso de cancelamento usa a taxa do painel (R$ 22,00, não "R$ 15")');
  ok(/Voltamos às 15h\./.test(await p.evaluate(()=>(document.querySelector('.sp-faixa-pausa')||{}).textContent||'')), 'empresa: com fretes pausados vê a mensagem da pausa no topo');
  ok(erros.length===0, `empresa: sem erro no console (${erros.slice(0,3).join(' | ')})`); await ctx.close(); }

/* ---------------- 6. banco antigo (sem a 97): nada quebra ---------------- */
{ const {p,ctx,erros}=await abrir('dono',1366,768,{velho:true});
  await p.evaluate(()=>show('dono')); await p.waitForTimeout(900);
  const r=await p.evaluate(()=>({aviso:!!document.querySelector('.dn-aviso-banco'),cards:document.querySelectorAll('.dn-vg-c').length,pausa:!!document.querySelector('.dn-pausa-b'),taxa:spTaxaDesloc(),dias:spBloqDias().join(',')}));
  ok(r.aviso&&r.cards>=5&&!r.pausa&&r.taxa===15&&r.dias==='1,3,7', `banco antigo: aviso discreto, só o que existe (sem pausar), taxa R$ 15 e prazos 1,3,7 (${JSON.stringify(r)})`);
  await p.evaluate(()=>dnIrSec('espera')); await p.waitForTimeout(200);
  ok(await p.evaluate(()=>!!document.querySelector('#dni_e_min')&&!document.querySelector('#dni_p_taxa')), 'banco antigo: espera aparece; taxa (parâmetro novo) não aparece');
  await p.evaluate(()=>dnIrSec('hist')); await p.waitForTimeout(400);
  ok(/atualização do banco/.test(await p.evaluate(()=>document.querySelector('#dnHist').textContent)), 'banco antigo: histórico explica que começa depois da atualização');
  ok(erros.length===0, `banco antigo: sem erro no console (${erros.slice(0,3).join(' | ')})`); await ctx.close(); }
{ const {p,ctx,erros}=await abrir('moto1',390,844,{velho:true});
  ok(!(await p.evaluate(()=>!!document.querySelector('.sp-faixa')))&&await p.evaluate(()=>spTaxaDesloc()===15&&SP_VIAGEM_KM===90), 'banco antigo: app do motoboy abre normal, sem faixa, valores de sempre');
  ok(erros.length===0, `banco antigo motoboy: sem erro no console (${erros.slice(0,3).join(' | ')})`); await ctx.close(); }

srv.close();
console.log(falhas?`\n${falhas} FALHA(S)`:'\nTudo certo'); process.exit(falhas?1:0);
