/* Teste de tela da lista de CADASTROS do admin ("Motoboys e motoristas" › Cadastros) no modo demonstração (painel-cad, 26/12/2026).
   Roda: node sistema-controle/supabase/testes/cadastros.mjs [raiz] [--prints DIR]   (na raiz do repositório, depois de node build.js)
   Precisa de playwright (/opt/node-tools) e @sparticuz/chromium (/home/user/render). Termina com código 1 se algo falhar.
   O modo demo não tem adm_cadastros: o teste simula aqui a função da migração 98 (mesmas chaves de saída; nada vai a banco nenhum).
   --prints DIR  só tira os prints (dono, celular 390×844 e computador 1366×768) em DIR e não confere nada.
   2ª rodada (filtros): o que falta, veículo, cidade, período e ordem vão ao "banco" em p_filtro JSON; folha de filtros no celular. */
import http from 'http'; import fs from 'fs'; import path from 'path';
import chromium from '/home/user/render/node_modules/@sparticuz/chromium/build/index.js';
import { chromium as pw } from '/opt/node-tools/node_modules/playwright/index.mjs';
const args=process.argv.slice(2); const iP=args.indexOf('--prints'); const PRINTS=iP>=0?args.splice(iP,2)[1]:null;
const RAIZ=path.resolve(args[0]||'.');
const srv=http.createServer((q,r)=>{ const f=path.join(RAIZ,decodeURIComponent(q.url.split('?')[0])); fs.readFile(f,(e,d)=>{ if(e){ r.writeHead(404); r.end(); return; } r.writeHead(200,{'content-type':f.endsWith('.js')?'text/javascript':f.endsWith('.html')?'text/html':'application/octet-stream'}); r.end(d); }); }).listen(0);
const BASE=`http://127.0.0.1:${srv.address().port}/megaentregas/index.html`;

/* simulação de adm_cadastros (95): roda dentro da página, por isso tudo fica dentro da função */
function adm_cadastros(db,a){
  const h=new Date(), dia=n=>new Date(h-n*864e5).toISOString();
  const L=[ /* nome, cidade, recebe, envia, pessoa, veículo, situação, documentos enviados, pix completo */
    ["Guilherme Teixeira Lopes","São Paulo",false,true,"pf",null,"aprovado",["selfie","cnh","comprovante"],true],
    ["Igor Martins Prado","São Paulo",true,true,"pf","moto","aprovado",[],true],
    ["Gabriel Nogueira Alves","São Bernardo do Campo",true,true,"pf","moto","aprovado",[],true,"semcnh"],
    ["Vinícius Rocha Bastos","Santo André",true,true,"pf","moto","aprovado",[],true],
    ["Iago Ferreira Souto","São Paulo",true,true,"pf","moto","aprovado",["selfie","cnh","crlv"],true],
    ["Adriano Cunha Lemos","Santo André",true,false,"pf","moto","aprovado",["selfie","cnh","crlv"],true],
    ["Marcos Vieira Dantas","Diadema",true,false,"pf","moto","aprovado",["selfie"],true],
    ["Patrícia Gomes Rezende","São Paulo",true,false,"pf","carro","aprovado",["selfie","cnh","crlv","antt","outro"],true],
    ["Transportes Serra Azul","Mauá",true,true,"pj","caminhao","aprovado",["selfie","cnh","crlv"],true],
    ["Farmácia Boa Saúde","São Caetano do Sul",false,true,"pj",null,"aprovado",["selfie","cnh","cnpj"],true],
    ["Renato Siqueira Melo","São Paulo",true,false,"pf","moto","aprovado",["selfie","cnh","crlv"],false],
    ["Lucas Andrade Pires","Santo André",true,false,"pf","moto","pendente",["selfie","cnh","crlv"],true],
    ["Bruna Carvalho Neves","São Paulo",true,false,"pf","moto","pendente",["selfie"],true],
    ["Felipe Moura Castro","Diadema",true,false,"pf","utilitario","recusado",["selfie","cnh"],true],
    ["Thiago Barros Leal","São Bernardo do Campo",true,false,"pf","moto","bloqueado",["selfie","cnh","crlv"],true],
    ["Carlos Andrade","São Bernardo do Campo",true,false,"pf","moto","aprovado",["selfie","cnh","crlv"],true],
    ["Padaria Bom Pão","São Bernardo do Campo",false,true,"pj",null,"aprovado",["selfie","cnh"],true],
    ["Rafael Lima","São Paulo",true,false,"pf","moto","aprovado",["selfie","cnh","crlv"],true]];
  const DOCN={selfie:"Selfie",crlv:"Documento do veículo",antt:"Registro ANTT",cnpj:"Cartão CNPJ ou contrato social"};
  const base=L.map(([nome,cidade,recebe,envia,pessoa,veiculo,status,docs,pix,obs],i)=>{
    const req=recebe?["selfie","cnh","crlv"].concat(veiculo==="caminhao"?["antt"]:[]).concat(pessoa==="pj"&&envia?["cnpj"]:[]):["selfie","cnh"].concat(pessoa==="pj"?["cnpj"]:[]);
    const docs_falta=req.filter(t=>!docs.includes(t)).map(t=>t==="cnh"?(recebe?"CNH":"Documento com foto do responsável"):DOCN[t]);
    const falta=[...(obs==="semcnh"?["Validade da CNH"]:[]),...(pix?[]:["Chave PIX"]),...docs_falta];
    return {user_id:"c-"+(i+1),nome,email:"cad"+(i+1)+"@demo.soltoupegou",tipo:recebe?"prestador":"contratante",pessoa,documento:pessoa==="pj"?"12345678000190":"12345678909",
      telefone:"119"+String(60000000+i*137731).slice(0,8),cidade,veiculo,placa:recebe?"ABC"+(1000+i):null,modelo:recebe?"Modelo":null,cnh_validade:recebe?"2028-01-01":null,
      status,motivo:status==="recusado"?"Foto da CNH ilegível":null,convite:"P-H5ABG3",aprovado_em:status==="aprovado"?dia(i+2):null,aprovado_por:status==="aprovado"?"dono":null,
      liberou:status==="aprovado"?"Dono (demonstração)":null,criado_em:dia(i+3),atualizado_em:dia(i+1),envia,recebe,equipe:false,
      bloqueado_ate:status==="bloqueado"?new Date(+h+3*864e5).toISOString():null,bloqueio_motivo:status==="bloqueado"?"Atraso repetido":null,
      ndocs:new Set(docs).size,ndocs_nec:req.length,ndocs_ok:req.filter(t=>docs.includes(t)).length,falta,docs_falta}; });
  const tipoTem=(t,b)=>!t||(t==="motoboy"?b.recebe&&(!b.veiculo||b.veiculo==="moto"):t==="motorista"?b.recebe&&b.veiculo&&b.veiculo!=="moto":t==="empresa"?b.envia&&b.pessoa==="pj":t==="pessoa"?b.envia&&b.pessoa!=="pj":t==="ambos"?b.envia&&b.recebe:t==="equipe"?b.equipe:true);
  const ap=b=>b.status==="aprovado";
  /* p_filtro: texto simples (como antes) ou JSON (2ª rodada) — mesma regra da 98 */
  let fl=a.p_filtro||"", J=null; if(!db.__sem95&&String(fl).trim().startsWith("{")){ J=JSON.parse(fl); fl=J.s||""; }
  const ff=J&&J.f&&J.f.length?J.f:null, fv=J&&J.v&&J.v.length?J.v:null, fc=J&&J.c&&J.c.length?J.c.map(x=>x.trim().toLowerCase()):null, fd=J&&J.d>0?J.d:null, ord=J&&["novos","antigos","nome","pend"].includes(J.o)?J.o:"novos";
  const G={selfie:["Selfie"],cnh:["CNH","Documento com foto do responsável"],veiculo:["Documento do veículo","Registro ANTT"],validade:["Validade da CNH","CNH vencida"],pix:["Chave PIX","Titular do PIX","Banco do PIX"],dados:["Nome","CPF","CNPJ","WhatsApp","Cidade","Veículo","Placa","Modelo do veículo"],cnpj:["Cartão CNPJ ou contrato social"]};
  const tem=(b,g)=>b.falta.some(x=>G[g].includes(x));
  const sitOk=(s,b)=>!s||(s==="faltando"&&b.falta.length)||(s==="aprovado_ok"&&ap(b)&&!b.falta.length)||(s==="aprovado_pend"&&ap(b)&&b.falta.length)||(s==="sem_docs"&&ap(b)&&b.docs_falta.length)||b.status===s;
  const M=b=>({tipo:tipoTem(a.p_tipo,b),sit:!!sitOk(fl,b),q:!a.p_q||(b.nome+" "+b.cidade).toLowerCase().includes(String(a.p_q).toLowerCase()),
    falta:!ff||ff.some(g=>G[g]&&tem(b,g)),veic:!fv||fv.includes(b.veiculo),cid:!fc||fc.includes((b.cidade||"").trim().toLowerCase()),dias:!fd||new Date(b.criado_em)>=new Date(h-fd*864e5),user:!a.p_user||b.user_id===a.p_user});
  const menos=(b,k)=>{ const m=M(b); return Object.entries(m).every(([kk,v])=>kk===k||v); };
  const f=base.filter(b=>menos(b,null)).sort((x,y)=>ord==="nome"?x.nome.toLowerCase().localeCompare(y.nome.toLowerCase()):ord==="pend"?(y.falta.length-x.falta.length)||(y.criado_em<x.criado_em?-1:1):ord==="antigos"?(x.criado_em<y.criado_em?-1:1):(y.criado_em<x.criado_em?-1:1));
  const cnt=(k,fn)=>base.filter(b=>menos(b,k)&&fn(b)).length;
  const cidM={}; base.filter(b=>menos(b,"cid")&&(b.cidade||"").trim()).forEach(b=>{ const k=b.cidade.trim().toLowerCase(); (cidM[k]=cidM[k]||{c:b.cidade.trim(),n:0}).n++; });
  const contagens={sit:{todos:cnt("sit",()=>1),pendente:cnt("sit",b=>b.status==="pendente"),aprovado:cnt("sit",ap),recusado:cnt("sit",b=>b.status==="recusado"),bloqueado:cnt("sit",b=>b.status==="bloqueado"),
      faltando:cnt("sit",b=>b.falta.length),aprovado_ok:cnt("sit",b=>ap(b)&&!b.falta.length),aprovado_pend:cnt("sit",b=>ap(b)&&b.falta.length),sem_docs:cnt("sit",b=>ap(b)&&b.docs_falta.length)},
    falta:Object.fromEntries(Object.keys(G).map(g=>[g,cnt("falta",b=>tem(b,g))])),
    veic:Object.fromEntries(["moto","carro","utilitario","utilitario_medio","furgao","caminhao"].map(v=>[v,cnt("veic",b=>b.veiculo===v)])),
    cid:Object.values(cidM).sort((x,y)=>y.n-x.n||x.c.localeCompare(y.c)).slice(0,40),
    tipos:Object.fromEntries(["","motoboy","motorista","empresa","pessoa","ambos","equipe"].map(t=>[t,cnt("tipo",b=>tipoTem(t,b))])),
    periodo:{"7":cnt("dias",b=>new Date(b.criado_em)>=new Date(h-7*864e5)),"30":cnt("dias",b=>new Date(b.criado_em)>=new Date(h-30*864e5)),tudo:cnt("dias",()=>1)}};
  const u=db.session&&db.session.user, dono=!!u&&db.membros.some(m=>m.user_id===u.id&&m.papel==="dono");
  const pm=((db.config_sistema||[]).find(c=>c.chave==="permissoes")||{}).valor||{};
  const n=fn=>base.filter(fn).length, so=!!(a.p_user||a.p_convite);
  if(db.__sem95){ /* banco ainda na 89: sem as chaves novas */
    return {total:f.length,limite:a.p_limite||50,offset:a.p_offset||0,kpis:so?null:{todos:base.length,pendente:n(b=>b.status==="pendente"),aprovado:n(ap),recusado:n(b=>b.status==="recusado"),bloqueado:n(b=>b.status==="bloqueado"),faltando:n(b=>b.falta.length)},
      tipos:so?null:Object.fromEntries(["","motoboy","motorista","empresa","pessoa","ambos","equipe"].map(t=>[t,n(b=>tipoTem(t,b))])),convites:{},
      linhas:f.slice(a.p_offset||0,(a.p_offset||0)+(a.p_limite||50)).map(({ndocs_ok,docs_falta,...x})=>x)}; }
  return {total:f.length,limite:a.p_limite||50,offset:a.p_offset||0,
    perm:{bloquear:dono||pm.admin_bloquear!==false,excluir:dono||pm.admin_excluir!==false},
    kpis:so?null:{todos:base.length,pendente:n(b=>b.status==="pendente"),aprovado:n(ap),recusado:n(b=>b.status==="recusado"),bloqueado:n(b=>b.status==="bloqueado"),
      faltando:n(b=>b.falta.length),aprovado_ok:n(b=>ap(b)&&!b.falta.length),aprovado_pend:n(b=>ap(b)&&b.falta.length),aprovado_sem_docs:n(b=>ap(b)&&b.docs_falta.length)},
    tipos:so?null:Object.fromEntries(["","motoboy","motorista","empresa","pessoa","ambos","equipe"].map(t=>[t,n(b=>tipoTem(t,b))])),
    convites:{"P-H5ABG3":base.length},
    filtros:{s:fl,f:ff||[],v:fv||[],c:fc||[],d:fd,o:ord}, contagens:so?null:contagens,
    linhas:f.slice(a.p_offset||0,(a.p_offset||0)+(a.p_limite||50))};
}
const EXTRA=`adm_cadastros:${adm_cadastros.toString()},\n`;
const AUDIT_DE=sel=>`(()=>{ const lum=c=>{ const m=c.match(/[\\d.]+/g); if(!m) return null; let [r,g,b,a]=m.map(Number); if(a===undefined)a=1; const f=v=>{v/=255; return v<=.03928?v/12.92:Math.pow((v+.055)/1.055,2.4)}; return {L:.2126*f(r)+.7152*f(g)+.0722*f(b),a}; };
 const bgOf=el=>{ while(el){ const s=getComputedStyle(el); const c=lum(s.backgroundColor); if(s.backgroundImage&&s.backgroundImage!=='none'&&!el.classList.contains('tbl-wrap')) return null; if(c&&c.a>0.9) return c; el=el.parentElement; } return lum('rgb(255,255,255)'); };
 let n=0, ex=[]; document.querySelectorAll('${sel} *').forEach(el=>{ const r=el.getBoundingClientRect(), s=getComputedStyle(el); if(!r.width||!r.height||s.visibility==='hidden'||s.display==='none') return;
  if(![...el.childNodes].some(x=>x.nodeType===3&&x.textContent.trim().length>1)) return;
  const fg=lum(s.color), bg=bgOf(el); if(!fg||!bg) return; const hi=Math.max(fg.L,bg.L), lo=Math.min(fg.L,bg.L), k=(hi+.05)/(lo+.05), fs=parseFloat(s.fontSize);
  const need=(fs>=24||(+s.fontWeight>=700&&fs>=18.66))?3:4.5; if(k<need-0.05){ n++; ex.push(el.textContent.trim().slice(0,30)+' '+k.toFixed(2)); } }); return {n,ex:ex.slice(0,5)}; })()`;
const AUDIT=AUDIT_DE('#cadPanel');
let falhas=0; const ok=(c,m)=>{ console.log((c?'OK   ':'FALHA ')+m); if(!c) falhas++; };
/* um navegador por janela: no chromium de processo único, fechar um contexto derruba o navegador */
const EXE=await chromium.executablePath();
async function abrir(user,w,h,semExcluir,sem95,sessao){
  const br=await pw.launch({ executablePath: EXE, args: chromium.args, headless:true });
  const ctx=await br.newContext({viewport:{width:w,height:h}}); ctx.close=()=>br.close(); const p=await ctx.newPage(); const erros=[];
  p.on('pageerror',e=>erros.push(e.message)); p.on('console',m=>{ if(m.type()==='error'&&!/Failed to load resource|ERR_FAILED|net::/.test(m.text())) erros.push('console: '+m.text()); });
  await p.route(/sbmock\.js/, async r=>{ const resp=await r.fetch(); let t=await resp.text(); t=t.replace('const rpcs={','const rpcs={'+EXTRA); await r.fulfill({response:resp, body:t}); });
  await ctx.route(/unpkg|soltoupegou\.com|tile|mapbox|jsdelivr|cdn\./, r=>r.abort());
  await p.goto(BASE+'?demo_u=dono'); await p.waitForTimeout(1200);
  await p.evaluate(([sem,s95])=>{ const db=JSON.parse(localStorage.getItem('__demodb')); db.__sem95=!!s95;
    if(!db.users.find(u=>u.id==='adm')){ db.users.push({id:'adm',email:'admin@demo.soltoupegou'}); db.membros.push({user_id:'adm',email:'admin@demo.soltoupegou',papel:'admin',ativo:true,permissoes:{ver_ocorrencias:true}}); }
    db.config_sistema=(db.config_sistema||[]).filter(c=>c.chave!=='permissoes'); db.config_sistema.push({chave:'permissoes',valor:{admin_bloquear:true,admin_excluir:!sem}});
    localStorage.setItem('__demodb',JSON.stringify(db)); }, [!!semExcluir,!!sem95]);
  if(sessao) await p.evaluate(v=>sessionStorage.setItem('rl_cad_f',v), JSON.stringify(sessao));
  await p.goto(BASE+'?demo_u='+user); await p.waitForTimeout(2500);
  await p.evaluate(()=>show('equipe')); await p.waitForTimeout(1500);
  return {p,ctx,erros};
}
async function prints(dir){
  fs.mkdirSync(dir,{recursive:true});
  { const {p,ctx}=await abrir('dono',390,844);
    await p.evaluate(()=>{ const el=document.querySelector('#cadPanel'); if(el) el.scrollIntoView({block:'start'}); }); await p.waitForTimeout(400);
    await p.screenshot({path:path.join(dir,'cadastros-dono-celular-lista.png')});
    await p.screenshot({path:path.join(dir,'cadastros-dono-celular-inteiro.png'),fullPage:true});
    await p.evaluate(()=>window.scrollBy(0,900)); await p.waitForTimeout(400);
    await p.screenshot({path:path.join(dir,'cadastros-dono-celular-rolando.png')});
    if(await p.evaluate(()=>typeof cadFolhaAbrir==='function')){
      await p.evaluate(()=>{ cadFolhaAbrir(); }); await p.waitForTimeout(300);
      await p.evaluate(()=>cadAlternar('falta','selfie')); await p.waitForTimeout(900);
      await p.screenshot({path:path.join(dir,'cadastros-dono-celular-filtros.png')});
      await p.evaluate(()=>cadFolhaFechar()); await p.waitForTimeout(700);
      await p.evaluate(()=>{ const el=document.querySelector('#cadPanel'); if(el) el.scrollIntoView({block:'start'}); }); await p.waitForTimeout(300);
      await p.screenshot({path:path.join(dir,'cadastros-dono-celular-filtrado.png')}); }
    await ctx.close(); }
  { const {p,ctx}=await abrir('dono',1366,768);
    if(await p.evaluate(()=>typeof cadAlternar==='function')){ await p.evaluate(()=>cadAlternar('falta','selfie')); await p.waitForTimeout(500); await p.evaluate(()=>cadAlternar('veic','moto')); await p.waitForTimeout(800); }
    await p.evaluate(()=>{ const el=document.querySelector('.cad-tit'); if(el) el.scrollIntoView({block:'start'}); window.scrollBy(0,-20); }); await p.waitForTimeout(400);
    await p.screenshot({path:path.join(dir,'cadastros-dono-computador-lista.png')});
    if(await p.evaluate(()=>typeof cadDd==='function')){ await p.evaluate(()=>{ document.querySelector('.cad-dd[data-dd="falta"] > button').click(); }); await p.waitForTimeout(400);
      await p.screenshot({path:path.join(dir,'cadastros-dono-computador-o-que-falta.png')}); }
    await ctx.close(); }
  console.log('prints em '+dir);
}
if(PRINTS){ await prints(PRINTS); srv.close(); process.exit(0); }

/* ---------------- computador, dono ---------------- */
{ const {p,ctx,erros}=await abrir('dono',1366,768);
  ok(await p.evaluate(()=>getComputedStyle(document.getElementById('cadPanel')).display!=='none'), 'dono: painel de cadastros aparece');
  const k=await p.evaluate(()=>[...document.querySelectorAll('.cad-kpis [data-k]')].map(x=>({k:x.dataset.k,n:+x.dataset.n,soma:x.dataset.soma==='1',txt:x.textContent.replace(/\s+/g,' ').trim()})));
  const todos=k.find(x=>x.k===''), soma=k.filter(x=>x.soma).reduce((s,x)=>s+x.n,0);
  ok(!!todos&&soma===todos.n&&k.filter(x=>x.soma).length>=5, `1 contadores somam o total (${k.filter(x=>x.soma).map(x=>x.n).join('+')} = ${soma} / Todos ${todos&&todos.n})`);
  ok(k.some(x=>x.k==='aprovado_ok')&&k.some(x=>x.k==='aprovado_pend'), `1 contadores "Aprovados completos" e "Aprovados com pendência" separados (${k.map(x=>x.txt).join(' | ')})`);
  ok(await p.evaluate(()=>document.getElementById('cadNota').hidden&&!!document.getElementById('cadNotaB')), '1 a nota dos contadores começa recolhida atrás do "ⓘ"');
  await p.evaluate(()=>document.getElementById('cadNotaB').click()); await p.waitForTimeout(100);
  ok(await p.evaluate(()=>{ const n=document.getElementById('cadNota'); return !n.hidden&&n.getBoundingClientRect().height>0&&/soma/i.test(n.textContent)&&document.getElementById('cadNotaB').getAttribute('aria-expanded')==='true'; }), '1 tocar no "ⓘ" mostra a regra dos contadores (aria-expanded)');
  const docs=await p.evaluate(()=>[...document.querySelectorAll('.cad-tab [data-docs]')].map(x=>x.dataset.docs.split('/').map(Number)));
  ok(docs.length>0&&docs.every(([a,n])=>a<=n), `2 docs nunca passam do necessário (${docs.map(d=>d.join('/')).join(' ')})`);
  ok(await p.evaluate(()=>{ const l=[...document.querySelectorAll('.cad-tab tr[data-uid]')].find(r=>r.textContent.includes('Guilherme Teixeira')); return !!l&&l.querySelector('[data-docs]').dataset.docs==='2/2'; }), '2 pessoa com comprovante opcional mostra 2/2 (antes 3/2)');
  const al=await p.evaluate(()=>{ const l=[...document.querySelectorAll('.cad-tab tr[data-uid]')].find(r=>r.textContent.includes('Igor Martins')); return l?{txt:l.textContent,al:!!l.querySelector('.cad-alerta'),pri:(l.querySelector('.cad-pri')||{}).textContent||''}:null; });
  ok(!!al&&al.al&&/Aprovado sem documentos/.test(al.txt), '3 aprovado sem Selfie/CNH/CRLV aparece com alerta "Aprovado sem documentos"');
  ok(!!al&&/Pedir documento/.test(al.pri), `3 ação principal de quem está sem documento é "Pedir documento" (${al&&al.pri.trim()})`);
  const wa=await p.evaluate(()=>{ const l=[...document.querySelectorAll('.cad-tab tr[data-uid]')].find(r=>r.textContent.includes('Igor Martins')); const a=l&&l.querySelector('a.cad-pri'); return a?decodeURIComponent(a.href):''; });
  ok(/wa\.me\/55\d{10,11}\?text=/.test(wa)&&/Selfie/.test(wa)&&/CNH/.test(wa)&&/Documento do veículo/.test(wa)&&/Meu cadastro/.test(wa), '3 "Pedir documento" abre o WhatsApp da pessoa com texto pronto listando o que falta');
  ok(await p.evaluate(()=>!document.querySelector('.cad-tab tr[data-uid] .cad-alerta')||[...document.querySelectorAll('.cad-tab tr[data-uid]')].filter(r=>r.querySelector('.cad-alerta')).every(r=>!/Verificado/.test(r.textContent))), '3 aprovado sem documento não aparece como "Verificado"');
  await p.evaluate(()=>cadIr('filtro','aprovado_pend')); await p.waitForTimeout(700);
  const pend=await p.evaluate(()=>({n:document.querySelectorAll('.cad-tab tr[data-uid]').length,todos:[...document.querySelectorAll('.cad-tab tr[data-uid]')].every(r=>r.querySelector('.cad-alerta')),kpi:+(document.querySelector('.cad-kpis [data-k="aprovado_pend"]')||{dataset:{n:-1}}).dataset.n}));
  ok(pend.n>0&&pend.n===pend.kpi&&pend.todos, `3 filtro "Aprovados com pendência" lista só eles, todos com alerta (${pend.n} = contador ${pend.kpi})`);
  ok(await p.evaluate(()=>!document.querySelector('#cadPanel select')&&!!document.querySelector('.cad-kpis [data-k="sem_docs"][data-soma="0"]')&&!!document.querySelector('.cad-kpis [data-k="faltando"][data-soma="0"]')),
    '3 situação só nos contadores (sem select duplicado); "Sem documento" e "Algo faltando" são atalhos fora da soma');
  await p.evaluate(()=>cadIr('filtro','')); await p.waitForTimeout(700);
  const soltos=await p.evaluate(()=>[...document.querySelectorAll('.cad-tab tr[data-uid], .cad-cards .cad-card')].filter(r=>[...r.querySelectorAll('button,a')].some(x=>/Bloquear|Excluir/.test(x.textContent)&&!/Desbloquear/.test(x.textContent))).length);
  ok(soltos===0, `4 Bloquear/Excluir não aparecem soltos nas linhas (${soltos} linha(s) com eles)`);
  ok(await p.evaluate(()=>document.querySelectorAll('.cad-tab tr[data-uid] .cad-mais').length===document.querySelectorAll('.cad-tab tr[data-uid]').length), '4 cada linha tem o menu "⋯"');
  const acs=await p.evaluate(()=>{ const r=[...document.querySelectorAll('.cad-tab tr[data-uid]')]; const by=t=>r.find(x=>x.textContent.includes(t)); const pri=t=>((by(t)||document).querySelector('.cad-pri')||{}).textContent||'';
    return {pend:pri('Lucas Andrade'),pendFalta:pri('Bruna Carvalho'),ok:pri('Adriano Cunha'),bloq:pri('Thiago Barros')}; });
  ok(/aprovar/i.test(acs.pend)&&/Pedir documento/.test(acs.pendFalta)&&/Ver documentos/.test(acs.ok)&&/Desbloquear/.test(acs.bloq), `4 ação principal conforme a situação (${JSON.stringify(acs)})`);
  await p.evaluate(()=>{ const r=[...document.querySelectorAll('.cad-tab tr[data-uid]')].find(x=>x.textContent.includes('Adriano Cunha')); r.querySelector('.cad-mais').click(); }); await p.waitForTimeout(400);
  const menu=await p.evaluate(()=>{ const bs=[...document.querySelectorAll('#modal button, #modal a')]; const ex=bs.find(x=>/Excluir/.test(x.textContent)); return {txt:bs.map(x=>x.textContent.trim()).join(' | '),ex:!!ex,exCor:ex?getComputedStyle(ex).color:'',bl:bs.some(x=>/Bloquear/.test(x.textContent))}; });
  ok(menu.bl&&menu.ex&&/200, 30, 30|200, 30, 30|c81e1e|rgb\(200, 30, 30\)/.test(menu.exCor), `4 menu "⋯" do dono tem Bloquear e Excluir (Excluir em vermelho: ${menu.exCor}) — ${menu.txt}`);
  await p.evaluate(()=>{ [...document.querySelectorAll('#modal button')].find(x=>/Excluir/.test(x.textContent)).click(); }); await p.waitForTimeout(400);
  const exc=await p.evaluate(()=>{ const bt=document.getElementById('cadExB'), i=document.getElementById('cadExNome'); return {tem:!!bt&&!!i,desab:bt&&bt.disabled,titulo:(document.querySelector('#modal .modal-h')||{}).textContent||''}; });
  ok(exc.tem&&exc.desab&&/Adriano Cunha Lemos/.test(exc.titulo), `4 Excluir pede confirmação com o nome (botão travado até digitar): ${exc.titulo}`);
  await p.fill('#cadExNome','adriano'); await p.waitForTimeout(150);
  ok(await p.evaluate(()=>!document.getElementById('cadExB').disabled), '4 depois de digitar o primeiro nome o botão Excluir libera');
  await p.evaluate(()=>closeModal());
  await p.evaluate(()=>cadAbrir('c-2')); await p.waitForTimeout(800);
  ok(await p.evaluate(()=>/Aprovado sem documentos/.test(document.getElementById('modal').textContent)&&[...document.querySelectorAll('#modal a')].some(a=>/Pedir documento/.test(a.textContent))), '3 detalhe do cadastro mostra o alerta e "Pedir documento"');
  await p.evaluate(()=>closeModal());
  /* ---- 2ª rodada: filtros (computador) ---- */
  const nres=()=>p.evaluate(()=>+document.querySelector('.cad-nres').dataset.n);
  const linhas=()=>p.evaluate(()=>[...document.querySelectorAll('.cad-tab tr[data-uid]')].map(r=>r.textContent.replace(/\s+/g,' ')));
  const espera=()=>p.waitForTimeout(450);
  ok(await p.evaluate(()=>{ const b=document.querySelector('.cad-barra'); return !!b&&['tipo','falta','veic','cid','dias','ord'].every(k=>b.querySelector(`.cad-dd[data-dd="${k}"]`))&&!!b.querySelector('#cadQ')&&getComputedStyle(document.getElementById('cadFiltrosB')).display==='none'; }),
    'F computador: busca e filtros (tipo, o que falta, veículo, cidade, período, ordem) numa barra só; sem o botão "Filtros" do celular');
  await p.click('.cad-dd[data-dd="falta"] > button'); await p.waitForTimeout(200);
  const pop=await p.evaluate(()=>[...document.querySelectorAll('.cad-dd[data-dd="falta"] .cad-chip')].map(c=>({t:c.textContent,n:+(c.querySelector('.n')||{textContent:'-1'}).textContent})));
  ok(pop.length>=6&&['Selfie','CNH','Documento do veículo','validade','Chave PIX','Dados pessoais'].every(t=>pop.some(c=>c.t.includes(t)))&&pop.every(c=>c.n>=0), `F "O que falta" tem os chips com contagem (${pop.map(c=>c.t).join(' | ')})`);
  await p.click('.cad-dd[data-dd="falta"] .cad-chip[data-f="falta:selfie"]'); await espera();
  ok(await p.evaluate(()=>!!document.querySelector('.cad-dd[data-dd="falta"] .cad-dd-p')&&document.activeElement&&document.activeElement.dataset.f==='falta:selfie'), 'F depois de escolher, a lista continua aberta e o foco fica no chip (teclado)');
  await p.keyboard.press('Escape'); await p.waitForTimeout(150);
  ok(await p.evaluate(()=>!document.querySelector('.cad-dd-p')), 'F Esc fecha a lista');
  await p.evaluate(()=>cadAlternar('veic','moto')); await espera();
  let L=await linhas(), n1=await nres();
  ok(n1===3&&L.length===3&&L.every(t=>/Selfie/.test(t)&&/Moto/.test(t)), `F combinados: falta Selfie + Moto = 3 (Igor, Gabriel, Vinícius): ${n1} — ${L.map(t=>t.slice(0,22)).join(' | ')}`);
  await p.evaluate(()=>cadAlternar('cid','Santo André')); await espera();
  L=await linhas(); ok(await nres()===1&&/Vinícius/.test(L[0]||''), `F + cidade Santo André = 1 (Vinícius): ${await nres()}`);
  const at=await p.evaluate(()=>[...document.querySelectorAll('.cad-ativos .cad-ativo')].map(b=>b.textContent));
  ok(at.length===3&&at.some(t=>/Selfie/.test(t))&&at.some(t=>/Moto/.test(t))&&at.some(t=>/Santo André/.test(t))&&await p.evaluate(()=>!!document.querySelector('.cad-ativos .cad-limpar')), `F linha de filtros ativos com × e "Limpar filtros" (${at.join(' | ')})`);
  await p.evaluate(()=>document.querySelector('.cad-ativo[data-k="cid"]').click()); await espera();
  ok(await nres()===3&&await p.evaluate(()=>document.querySelectorAll('.cad-ativo').length===2), 'F tirar um filtro pelo × volta para 3');
  /* contagens batem: o número ao lado de cada chip = resultados ao clicar só nele */
  await p.evaluate(()=>cadLimpar()); await espera();
  const chips=await p.evaluate(()=>{ const r=[]; for(const g of ['falta','veic','cid','dias','tipo']){ cadDd(g); document.querySelectorAll(`.cad-dd[data-dd="${g}"] .cad-chip`).forEach(c=>r.push({f:c.dataset.f,n:+(c.querySelector('.n')||{textContent:'-1'}).textContent})); } cadDd(''); return r; });
  const ruins=[];
  for(const c of chips){ const [k,...v]=c.f.split(':'); const val=v.join(':');
    await p.evaluate(([k,val])=>{ cadLimpar(); if(Array.isArray(CAD[k])) cadAlternar(k,val); else cadIr(k,k==='dias'?+val:val); },[k,val]); await espera();
    const n=await nres(); if(n!==c.n) ruins.push(`${c.f} ${c.n}≠${n}`); }
  ok(chips.length>=15&&!ruins.length, `F contagens batem: ${chips.length} chips, número ao lado = resultados ao clicar (${ruins.join(' | ')||'todos iguais'})`);
  await p.evaluate(()=>cadLimpar()); await espera();
  /* contadores de situação contam com os outros filtros e continuam somando */
  await p.evaluate(()=>cadAlternar('veic','moto')); await espera();
  const km=await p.evaluate(()=>[...document.querySelectorAll('.cad-kpis [data-k]')].map(x=>({k:x.dataset.k,n:+x.dataset.n,soma:x.dataset.soma==='1'})));
  ok(km.find(x=>x.k==='').n===await nres()&&km.filter(x=>x.soma).reduce((s,x)=>s+x.n,0)===km.find(x=>x.k==='').n, `F com "Moto", "Todos" = resultados (${km.find(x=>x.k==='').n}) e os grupos continuam somando`);
  /* ordem e período */
  await p.evaluate(()=>{ cadLimpar(); cadIr('ord','nome'); }); await espera();
  L=await linhas(); const nomes=L.map(t=>t.trim());
  ok(nomes.length===18&&nomes.every((t,i)=>!i||nomes[i-1].localeCompare(t)<=0), `F ordem Nome A-Z (${nomes.slice(0,3).map(t=>t.slice(0,15)).join(' | ')}…)`);
  await p.evaluate(()=>{ cadIr('ord','novos'); cadIr('dias',7); }); await espera();
  ok(await nres()===5, `F período "últimos 7 dias" = 5 (${await nres()})`);
  /* lembra os filtros na aba (sessionStorage) */
  await p.evaluate(()=>{ cadLimpar(); cadAlternar('falta','cnh'); cadIr('filtro','aprovado_pend'); }); await espera();
  const antes=await nres();
  await p.reload(); await p.waitForTimeout(2500); await p.evaluate(()=>show('equipe')); await p.waitForTimeout(1500);
  ok(await nres()===antes&&await p.evaluate(()=>CAD.falta.join()==='cnh'&&CAD.filtro==='aprovado_pend'&&document.querySelectorAll('.cad-ativo').length===2), `F filtros lembrados ao recarregar a página (${antes} resultados, CNH + com pendência)`);
  await p.evaluate(()=>document.querySelector('.cad-limpar').click()); await espera();
  ok(await nres()===18&&await p.evaluate(()=>!document.querySelector('.cad-ativo')&&!CAD.falta.length&&!CAD.filtro&&JSON.parse(sessionStorage.getItem('rl_cad_f')).falta.length===0), '"Limpar filtros" volta aos 18 e limpa o que estava guardado');
  await p.evaluate(()=>{ cadAlternar('falta','selfie'); cadAlternar('veic','moto'); cadDd('cid'); }); await espera();
  const a=await p.evaluate(AUDIT); ok(a.n===0, `6 computador: contraste AA no painel (${a.n}${a.n?': '+a.ex.join(' | '):''})`);
  const peq=await p.evaluate(()=>[...document.querySelectorAll('#cadPanel button, #cadPanel a.btn, #cadPanel select, #cadPanel input')].filter(e=>{ const r=e.getBoundingClientRect(); return r.width&&r.height&&e.closest('.cad-tab,.cad-kpis,.cad-barra,.cad-ativos,.cad-conv-h,.cad-tit')&&r.height<44; }).map(e=>e.textContent.trim().slice(0,20)||e.id||e.tagName));
  ok(peq.length===0, `6 computador: alvos da lista com 44 px ou mais (${peq.slice(0,6).join(' | ')})`);
  ok(erros.length===0, `computador: sem erro no console (${erros.slice(0,3).join(' | ')})`);
  await ctx.close(); }

/* ---------------- celular, dono ---------------- */
{ const {p,ctx,erros}=await abrir('dono',390,844);
  const cel=await p.evaluate(()=>({tab:document.querySelector('.cad-tab')?getComputedStyle(document.querySelector('.cad-tab')).display:'?',cards:[...document.querySelectorAll('.cad-cards .cad-card')].filter(c=>c.getBoundingClientRect().height>0).length,
    larg:Math.max(...[...document.querySelectorAll('.cad-cards .cad-card')].map(c=>c.getBoundingClientRect().right)),vw:innerWidth}));
  ok(cel.tab==='none'&&cel.cards>0&&cel.larg<=cel.vw, `5 celular: cartões no lugar da tabela (${cel.cards} cartões, tabela ${cel.tab}, cabe na tela ${Math.round(cel.larg)}/${cel.vw})`);
  const c=await p.evaluate(()=>{ const x=[...document.querySelectorAll('.cad-cards .cad-card')].find(c=>c.textContent.includes('Igor Martins')); return x?{txt:x.textContent,pri:!!x.querySelector('.cad-pri'),mais:!!x.querySelector('.cad-mais'),al:!!x.querySelector('.cad-alerta')}:null; });
  ok(!!c&&/Moto/.test(c.txt)&&/Selfie/.test(c.txt)&&c.pri&&c.mais&&c.al, '5 cartão tem nome, tipo/veículo, situação com alerta, o que falta, ação principal e "⋯"');
  const kc=await p.evaluate(()=>{ const k=document.querySelector('.cad-kpis'), b=[...k.querySelectorAll('.cad-kpi')]; return {sw:k.scrollWidth,cw:k.clientWidth,ox:getComputedStyle(k).overflowX,tops:new Set(b.map(x=>Math.round(x.getBoundingClientRect().top))).size,h:Math.max(...b.map(x=>x.getBoundingClientRect().height)),min:Math.min(...b.map(x=>x.getBoundingClientRect().height))}; });
  ok(kc.sw>kc.cw&&/auto|scroll/.test(kc.ox)&&kc.tops===1&&kc.h<=56&&kc.min>=44, `5 celular: contadores numa faixa só, rolável para o lado, chips de ${Math.round(kc.min)}–${Math.round(kc.h)} px (${kc.sw}/${kc.cw})`);
  ok(await p.evaluate(()=>document.getElementById('cadNota').hidden&&document.getElementById('cadConvL').hidden&&/Convites/.test(document.getElementById('cadConvB').textContent)&&/ativo/.test(document.getElementById('cadConvB').textContent)), '5 celular: nota atrás do "ⓘ" e convites recolhidos num resumo "Convites (n ativos) ›"');
  await p.evaluate(()=>document.getElementById('cadConvB').click()); await p.waitForTimeout(100);
  ok(await p.evaluate(()=>!document.getElementById('cadConvL').hidden&&document.getElementById('cadConvB').getAttribute('aria-expanded')==='true'), '5 celular: tocar em "Convites" abre a lista');
  await p.evaluate(()=>document.getElementById('cadConvB').click()); await p.waitForTimeout(100);
  const sobe=await p.evaluate(()=>Math.round(document.querySelector('.cad-cards .cad-card').getBoundingClientRect().top-document.getElementById('cadPanel').getBoundingClientRect().top));
  ok(sobe<480, `5 celular: a lista começa perto do topo do painel (1º cartão a ${sobe} px; na 1ª rodada eram ~1.300)`);
  await p.evaluate(()=>window.scrollTo(0,document.querySelector('.cad-cards').getBoundingClientRect().top+scrollY+900)); await p.waitForTimeout(300);
  const fixa=await p.evaluate(()=>{ const b=document.querySelector('.cad-barra').getBoundingClientRect(); const q=document.getElementById('cadQ').getBoundingClientRect(); return {top:Math.round(b.top),q:Math.round(q.top),fb:Math.round(document.getElementById('cadFiltrosB').getBoundingClientRect().top)}; });
  ok(fixa.top>=0&&fixa.top<=4&&fixa.q>0&&fixa.q<70&&fixa.fb>0&&fixa.fb<70, `5 celular: busca e "Filtros" ficam fixas no topo ao rolar a lista (barra em ${fixa.top} px, busca em ${fixa.q} px)`);
  /* folha de filtros */
  ok(await p.evaluate(()=>getComputedStyle(document.querySelector('.cad-dds')).display==='none'&&/^\W*Filtros$/.test(document.getElementById('cadFiltrosB').textContent.trim())), 'F celular: os filtros ficam no botão "Filtros" (sem a barra do computador)');
  await p.click('#cadFiltrosB'); await p.waitForTimeout(400);
  const fo=await p.evaluate(()=>{ const f=document.querySelector('#cadFolha .cad-folha'); if(!f) return null; const r=f.getBoundingClientRect(); return {dlg:f.getAttribute('role'),modal:f.getAttribute('aria-modal'),bottom:Math.round(r.bottom),top:Math.round(r.top),vh:innerHeight,grupos:[...f.querySelectorAll('.cad-grupo')].map(g=>g.dataset.g),ver:f.querySelector('.cad-ver').textContent,foco:document.activeElement&&document.activeElement.className}; });
  ok(!!fo&&fo.dlg==='dialog'&&fo.modal==='true'&&fo.bottom===fo.vh&&fo.top>40&&['tipo','falta','veic','cid','dias','ord'].every(g=>fo.grupos.includes(g))&&/Ver 18 resultados/.test(fo.ver)&&/cad-folha-x/.test(fo.foco),
    `F celular: "Filtros" abre a folha de baixo para cima com os grupos e "Ver N resultados" (${fo&&fo.grupos.join(',')} · ${fo&&fo.ver} · topo ${fo&&fo.top})`);
  await p.click('#cadFolha .cad-chip[data-f="falta:selfie"]'); await p.waitForTimeout(80);
  ok(await p.evaluate(()=>document.querySelector('#cadFolha .cad-chip[data-f="falta:selfie"]').getAttribute('aria-pressed')==='true'), 'F celular: o chip marca na hora (antes da resposta)');
  await p.waitForTimeout(600);
  ok(await p.evaluate(()=>/Ver 3 resultados/.test(document.querySelector('#cadFolha .cad-ver').textContent)&&/Filtros \(1\)/.test(document.getElementById('cadFolhaT').textContent)), `F celular: a folha mostra "Ver 3 resultados" e "Filtros (1)" (${await p.evaluate(()=>document.querySelector('#cadFolha .cad-ver').textContent)})`);
  const pf=await p.evaluate(()=>[...document.querySelectorAll('#cadFolha button')].filter(e=>{ const r=e.getBoundingClientRect(); return r.width&&r.height<44; }).map(e=>e.textContent.trim().slice(0,20)));
  ok(pf.length===0, `F celular: alvos da folha com 44 px ou mais (${pf.slice(0,5).join(' | ')})`);
  const af=await p.evaluate(AUDIT_DE('#cadFolha')); ok(af.n===0, `F celular: contraste AA na folha (${af.n}${af.n?': '+af.ex.join(' | '):''})`);
  await p.click('#cadFolha .cad-ver'); await p.waitForTimeout(400);
  ok(await p.evaluate(()=>!document.getElementById('cadFolha').classList.contains('on')&&document.querySelectorAll('.cad-cards .cad-card').length===3&&/Filtros\s*1/.test(document.getElementById('cadFiltrosB').textContent)&&document.activeElement===document.getElementById('cadFiltrosB')),
    'F celular: "Ver resultados" fecha a folha, a lista tem 3 e o botão mostra "Filtros 1" (foco volta ao botão)');
  await p.click('#cadFiltrosB'); await p.waitForTimeout(300); await p.keyboard.press('Escape'); await p.waitForTimeout(200);
  ok(await p.evaluate(()=>!document.getElementById('cadFolha').classList.contains('on')&&!document.documentElement.classList.contains('cad-travar')), 'F celular: Esc fecha a folha e destrava a rolagem');
  await p.click('#cadFiltrosB'); await p.waitForTimeout(300); await p.click('#cadFolha .cad-folha-r .btn.sec'); await p.waitForTimeout(600);
  ok(await p.evaluate(()=>/Ver 18 resultados/.test(document.querySelector('#cadFolha .cad-ver').textContent)), 'F celular: "Limpar" na folha volta para 18');
  await p.evaluate(()=>cadFolhaFechar()); await p.waitForTimeout(200);
  await p.evaluate(()=>window.scrollTo(0,0)); await p.waitForTimeout(200);
  const peq=await p.evaluate(()=>[...document.querySelectorAll('.cad-cards button, .cad-cards a.btn, .cad-kpis button, .cad-barra button, .cad-barra input, .cad-ativos button, .cad-conv-h button, .cad-tit button')].filter(e=>{ const r=e.getBoundingClientRect(); return r.width&&r.height<44; }).map(e=>e.textContent.trim().slice(0,20)||e.tagName));
  ok(peq.length===0, `6 celular: alvos de toque com 44 px ou mais (${peq.slice(0,6).join(' | ')})`);
  const a=await p.evaluate(AUDIT); ok(a.n===0, `6 celular: contraste AA no painel (${a.n}${a.n?': '+a.ex.join(' | '):''})`);
  ok(erros.length===0, `celular: sem erro no console (${erros.slice(0,3).join(' | ')})`);
  await ctx.close(); }

/* ---------------- admin sem permissão de excluir ---------------- */
{ const {p,ctx,erros}=await abrir('adm',1366,768,true);
  ok(await p.evaluate(()=>S.papel==='admin'), 'admin: entrou como administrador');
  await p.evaluate(()=>{ const r=[...document.querySelectorAll('.cad-tab tr[data-uid]')].find(x=>x.textContent.includes('Adriano Cunha')); r.querySelector('.cad-mais').click(); }); await p.waitForTimeout(400);
  const m=await p.evaluate(()=>[...document.querySelectorAll('#modal button, #modal a')].map(x=>x.textContent.trim()));
  ok(!m.some(x=>/Excluir/.test(x))&&m.some(x=>/Bloquear/.test(x)), `4 admin sem permissão de excluir não vê Excluir no menu (vê: ${m.join(' | ')})`);
  await p.evaluate(()=>{ closeModal(); cadAbrir('c-6'); }); await p.waitForTimeout(700);
  ok(await p.evaluate(()=>![...document.querySelectorAll('#modal button')].some(x=>/Excluir/.test(x.textContent))), '4 admin sem permissão de excluir não vê Excluir no detalhe');
  ok(erros.length===0, `admin: sem erro no console (${erros.slice(0,3).join(' | ')})`);
  await ctx.close(); }

/* ---------------- site novo com o banco ainda sem a 98 (publicar antes de rodar a migração não pode quebrar) ---------------- */
{ const {p,ctx,erros}=await abrir('dono',1366,768,false,true);
  const k=await p.evaluate(()=>[...document.querySelectorAll('.cad-kpis [data-k]')].map(x=>({k:x.dataset.k,n:+x.dataset.n,soma:x.dataset.soma==='1'})));
  const todos=k.find(x=>x.k===''), soma=k.filter(x=>x.soma).reduce((s,x)=>s+x.n,0);
  ok(!!todos&&soma===todos.n, `sem a 98: contadores continuam somando o total (${soma} / ${todos&&todos.n})`);
  const docs=await p.evaluate(()=>[...document.querySelectorAll('.cad-tab [data-docs]')].map(x=>x.dataset.docs.split('/').map(Number)));
  ok(docs.length>0&&docs.every(([a,n])=>a<=n), 'sem a 98: docs nunca passam do necessário (calculado de "falta")');
  ok(await p.evaluate(()=>[...document.querySelectorAll('.cad-tab tr[data-uid]')].some(r=>/Aprovado sem documentos/.test(r.textContent))), 'sem a 98: alerta "Aprovado sem documentos" continua aparecendo');
  ok(await p.evaluate(()=>CAD.v95===false&&!document.querySelector('.cad-dd[data-dd="falta"]')&&!!document.querySelector('.cad-dd[data-dd="tipo"]')), 'sem a 98: só aparece o filtro de tipo (o que falta, veículo, cidade… ficam escondidos)');
  ok(erros.length===0, `sem a 98: sem erro no console (${erros.slice(0,3).join(' | ')})`);
  await ctx.close(); }

/* sem a 98 e com filtros novos guardados na aba: não pode ficar com a lista vazia */
{ const {p,ctx,erros}=await abrir('dono',1366,768,false,true,{falta:['cnh'],veic:['moto'],ord:'nome',filtro:'pendente'});
  ok(await p.evaluate(()=>+document.querySelector('.cad-nres').dataset.n===2&&!CAD.falta.length&&!CAD.veic.length&&CAD.filtro==='pendente'), `sem a 98 com filtros novos guardados: descarta os novos e mostra a lista (${await p.evaluate(()=>document.querySelector('.cad-nres').dataset.n)} em análise)`);
  ok(erros.length===0, `sem a 98 com filtros guardados: sem erro no console (${erros.slice(0,3).join(' | ')})`);
  await ctx.close(); }

srv.close();
console.log(falhas?`\n${falhas} FALHA(S)`:'\nTudo certo'); process.exit(falhas?1:0);
