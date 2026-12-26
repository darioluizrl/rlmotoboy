/* Teste de tela do PAINEL DO DONO (v-dono) no modo demonstração (painel-front, 26/12/2026).
   Roda: node sistema-controle/supabase/testes/painel-dono.mjs [raiz] [--prints DIR]   (na raiz do repositório, depois de node build.js)
   Precisa de playwright (/opt/node-tools) e @sparticuz/chromium (/home/user/render). Termina com código 1 se algo falhar.
   As RPCs da migração 97 (cfg_painel, cfg_publico, cfg_param_salvar, cfg_param_padrao, cfg_historico_listar, cfg_voltar) estão
   simuladas em demo/sbmock.js (mesmas chaves de saída do contrato; nada vai a banco nenhum). "Banco antigo" = o teste troca essas
   simulações por um erro de função inexistente, como o banco sem a 97 responde.
   --prints DIR  só tira os prints (computador 1366×768 e celular 390×844) em DIR e não confere nada. */
import http from 'http'; import fs from 'fs'; import path from 'path';
import chromium from '/home/user/render/node_modules/@sparticuz/chromium/build/index.js';
import { chromium as pw } from '/opt/node-tools/node_modules/playwright/index.mjs';
const args=process.argv.slice(2); const iP=args.indexOf('--prints'); const PRINTS=iP>=0?args.splice(iP,2)[1]:null;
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
