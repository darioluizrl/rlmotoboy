/* Teste de tela do SUPORTE do admin (v-suporte, visual de WhatsApp) no modo demonstração (painel-suporte, 26/12/2026).
   Roda: node sistema-controle/supabase/testes/suporte.mjs [raiz] [--prints DIR]   (na raiz do repositório, depois de node build.js)
   Precisa de playwright (/opt/node-tools) e @sparticuz/chromium (/home/user/render). Termina com código 1 se algo falhar.
   As RPCs da migração 99 (suporte_painel, suporte_cabecalho, suporte_marcar) e as antigas do suporte estão simuladas em demo/sbmock.js
   com as mesmas regras de prioridade do banco (nada vai a banco nenhum). "Banco antigo" = o teste troca suporte_painel por um erro de
   função inexistente, como o banco sem a 99 responde.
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
/* alvos de toque visíveis dentro de sel com menos de 44 px (altura e largura) */
const PEQ=sel=>`[...document.querySelectorAll('${sel} button, ${sel} a[href], ${sel} input, ${sel} textarea')].filter(e=>{ const r=e.getBoundingClientRect(), s=getComputedStyle(e); return r.width&&r.height&&s.visibility!=='hidden'&&(r.height<43.5||r.width<43.5); }).map(e=>(e.getAttribute('aria-label')||e.textContent.trim()||e.id||e.tagName).slice(0,24)+' '+Math.round(e.getBoundingClientRect().width)+'x'+Math.round(e.getBoundingClientRect().height))`;
let falhas=0; const ok=(c,m)=>{ console.log((c?'OK   ':'FALHA ')+m); if(!c) falhas++; };
const EXE=await chromium.executablePath();
/* conversas inventadas: a ordem esperada é a regra de prioridade da 99 */
const PREP=`const ago=m=>new Date(Date.now()-m*60000).toISOString();
  const P=(id,nome,tipo,tel,x)=>Object.assign({user_id:id,email:id+"@demo.soltoupegou",tipo,pessoa:"pf",nome,documento:"0",telefone:tel,status:"aprovado",envia:tipo==="contratante",recebe:tipo==="prestador",cidade:"São Bernardo do Campo",veiculo:tipo==="prestador"?"moto":null},x||{});
  db.perfis=db.perfis.filter(p=>!["mA","mB","mG","mD","eC","mE","mH"].includes(p.user_id));
  db.perfis.push(P("mA","Rafael Lima","prestador","11988887777",{visto_em:ago(0.5)}),P("mB","Bruno Souza","prestador","11977776666",{visto_em:ago(12)}),P("mG","Diego Santos","prestador","11966665555"),
    P("mD","Thiago Rocha","prestador","11955554444",{visto_em:ago(40)}),P("eC","Farmácia Vida","contratante","11944443333"),P("mE","Lucas Dias","prestador","11933332222",{visto_em:ago(2)}),
    P("mH","Pedro Alves","prestador","11922221111",{visto_em:ago(1)}));
  db.documentos=(db.documentos||[]).concat([{id:"dA",user_id:"mA",tipo:"selfie",caminho:"mA/selfie.jpg",criado_em:ago(9000)}]);
  db.servicos=(db.servicos||[]).filter(s=>!["sup-b","sup-c"].includes(s.id)).concat([
    {id:"sup-b",numero:131,criado_por:"loja",pego_por:"mB",status:"aceito",retirada:{e:"Rua Marechal Deodoro, 100",la:-23.69,lo:-46.56},paradas:[{e:"Av. Kennedy, 700",la:-23.70,lo:-46.55,t:"entrega"}],km:3,veiculo:"moto",valor:20,forma_pag:"pix",criado_em:ago(15)},
    {id:"sup-c",numero:95,criado_por:"eC",pego_por:"mE",status:"concluido",concluido_em:ago(3*1440),retirada:{e:"Rua A",la:-23.69,lo:-46.56},paradas:[{e:"Rua B",la:-23.70,lo:-46.55,t:"entrega"}],km:3,veiculo:"moto",valor:18,forma_pag:"pix",criado_em:ago(3*1440+60)}]);
  let id=0; const M=(u,t,min,adm,x)=>Object.assign({id:++id,user_id:u,autor:adm?"dono":u,de_admin:!!adm,texto:t,tipo:"texto",atendente:adm?"Dono":null,lida:!!adm,criado_em:ago(min)},x||{});
  db.suporte=[M("moto1","Bom dia, o app pediu para atualizar",1500),M("moto1","Pode atualizar sim, é a versão nova.",1490,true,{lida:true}),
    M("loja","Não consigo ver o comprovante do frete #120",50,false,{lida:true}),M("loja","Pronto, liberado ✅",48,true,{lida:true}),
    M("mA","Oi, preciso de ajuda com o app",22),M("mA","Alguém aí?",18),M("mD","Como troco minha chave PIX?",8),M("eC","Por que não consigo soltar frete?",3),
    M("mB","O cliente não atende o interfone",2),M("mG","Não recebi o PIX do frete #95",1),M("mE","Bom dia!",0.4)];
  db.suporte_marcas=[];`;
const ORDEM=['Rafael Lima','Bruno Souza','Diego Santos','Thiago Rocha','Farmácia Vida','Lucas Dias','Padaria Bom Pão','Carlos Andrade'];
async function abrir(user,w,h,o={}){
  const br=await pw.launch({ executablePath: EXE, args: chromium.args, headless:true });
  const ctx=await br.newContext({viewport:{width:w,height:h}}); ctx.close=()=>br.close(); const p=await ctx.newPage(); const erros=[];
  p.on('pageerror',e=>erros.push(e.message)); p.on('console',m=>{ if(m.type()==='error'&&!/Failed to load resource|ERR_FAILED|net::/.test(m.text())) erros.push('console: '+m.text()); });
  if(o.velho) await p.route(/sbmock\.js/, async r=>{ const resp=await r.fetch(); let t=await resp.text();
    t=t.replace('suporte_painel(db','__sem99_suporte_painel(db').replace('const rpcs={','const rpcs={suporte_painel(){ throw "Could not find the function public.suporte_painel(p_filtro, p_limite, p_q) in the schema cache"; },');
    await r.fulfill({response:resp, body:t}); });
  await ctx.route(/unpkg|soltoupegou\.com|tile|mapbox|jsdelivr|cdn\.|fonts\.g/, r=>r.abort());
  await p.goto(BASE+'?demo_u=dono'); await p.waitForTimeout(1000);
  await p.evaluate(([prep,semSelfie])=>{ const db=JSON.parse(localStorage.getItem('__demodb'));
    if(!db.users.find(u=>u.id==='adm')){ db.users.push({id:'adm',email:'admin@demo.soltoupegou'}); db.membros.push({user_id:'adm',email:'admin@demo.soltoupegou',papel:'admin',ativo:true,permissoes:{ver_ocorrencias:true}}); }
    (new Function('db',prep))(db); if(semSelfie) db.documentos=db.documentos.filter(d=>d.id!=='dA'); localStorage.setItem('__demodb',JSON.stringify(db)); }, [PREP, !!o.semSelfie]);
  await p.goto(BASE+'?demo_u='+user); await p.waitForTimeout(2600);
  await p.evaluate(()=>{ window.__rpc=[]; if(typeof sbc!=='undefined'&&sbc){ const o=sbc.rpc.bind(sbc); sbc.rpc=(n,a)=>{ window.__rpc.push([n,JSON.parse(JSON.stringify(a||{}))]); return o(n,a); }; } });
  await p.evaluate(()=>show('suporte')); await p.waitForTimeout(900);
  return {p,ctx,erros};
}
const rpcs=p=>p.evaluate(()=>window.__rpc.splice(0));
const nomes=p=>p.evaluate(()=>[...document.querySelectorAll('#supLista .wa-item .wa-nome')].map(b=>b.textContent.replace('📌 ','').trim()));
const selos=p=>p.evaluate(()=>[...document.querySelectorAll('#supLista .wa-item')].map(i=>{ const s=i.querySelector('.wa-selo'); return s?s.textContent.trim():''; }));
const aba=async(p,k)=>{ await p.click(`.wa-aba[data-k="${k}"]`); await p.waitForTimeout(500); };

async function prints(dir){
  fs.mkdirSync(dir,{recursive:true}); const P=f=>path.join(dir,f);
  { const {p,ctx}=await abrir('dono',1366,768,{semSelfie:true});
    await p.click('.wa-item[data-uid="mA"] .wa-it'); await p.waitForTimeout(700);
    await p.fill('#supT','Oi Rafael! Estou vendo aqui. O que aconteceu no app?'); await p.press('#supT','Enter'); await p.waitForTimeout(700);
    await p.evaluate(()=>{ const db=JSON.parse(localStorage.getItem('__demodb')); db.suporte.push({id:99,user_id:'mA',autor:'mA',de_admin:false,texto:'Ele trava na hora de iniciar o frete',tipo:'texto',lida:false,criado_em:new Date().toISOString()}); db.suporte.filter(m=>m.user_id==='mA'&&m.de_admin).forEach(m=>m.lida=true); localStorage.setItem('__demodb',JSON.stringify(db)); });
    await p.evaluate(async()=>{ await supCarregar(SUP.uid,$('#supMsgs'),true); await supCabRecarregar(); }); await p.waitForTimeout(300);
    await p.evaluate(()=>supConversa('mB')); await p.waitForTimeout(800);
    await p.screenshot({path:P('computador-lista-prioridades-conversa.png')});
    await aba(p,'online'); await p.waitForTimeout(400); await p.screenshot({path:P('computador-online-agora.png')});
    await ctx.close(); }
  { const {p,ctx}=await abrir('dono',390,844,{semSelfie:true});
    await p.screenshot({path:P('celular-lista.png')});
    await p.click('.wa-item[data-uid="mA"] .wa-it'); await p.waitForTimeout(800); await p.screenshot({path:P('celular-conversa-aberta.png')});
    await ctx.close(); }
  console.log('prints em '+dir);
}
if(PRINTS){ await prints(PRINTS); srv.close(); process.exit(0); }

/* ---------------- computador ---------------- */
{ const {p,ctx,erros}=await abrir('dono',1366,768);
  const r0=await rpcs(p);
  ok(await p.evaluate(()=>!!document.querySelector('#v-suporte.on .wa')), 'computador: tela de Suporte com o layout novo');
  const n0=await nomes(p); ok(JSON.stringify(n0)===JSON.stringify(ORDEM), `ordem por prioridade (${n0.join(', ')})`);
  const s0=await selos(p); ok(s0.slice(0,3).every(x=>/Urgente/.test(x))&&s0.slice(3,5).every(x=>/Alta/.test(x))&&/Normal/.test(s0[5])&&s0.slice(6).every(x=>/Respondida/.test(x)), `selos: 3 urgentes, 2 altas, 1 normal, 2 respondidas (${s0.join(' | ')})`);
  const mot=await p.evaluate(()=>[...document.querySelectorAll('#supLista .wa-mot')].map(x=>x.textContent.trim()));
  ok(/Esperando há 22 min/.test(mot[0])&&/Frete #131 aceito/.test(mot[1])&&/não recebeu/.test(mot[2])&&/Pagamento vencido/.test(mot[4]), `motivos (${mot.slice(0,5).join(' | ')})`);
  const it=await p.evaluate(()=>{ const i=document.querySelector('.wa-item[data-uid="mA"]'); return {nl:(i.querySelector('.wa-nl')||{}).textContent, on:!!i.querySelector('.wa-on'), img:!!i.querySelector('.wa-av img'), hora:i.querySelector('.wa-hora').textContent, cor:getComputedStyle(i,'::before').backgroundColor}; });
  ok(it.nl==='2'&&it.on&&it.hora.length>=4, `item: 2 não lidas em bolha, ponto verde de online, hora (${JSON.stringify(it)})`);
  ok(it.img, 'item: selfie pequena no avatar quando há selfie');
  ok(await p.evaluate(()=>!!document.querySelector('.wa-item[data-uid="mD"] .wa-av:not(:has(img))')&&/^[A-Z]{2}$/.test(document.querySelector('.wa-item[data-uid="mD"] .wa-av').textContent.trim())), 'item: iniciais quando não há selfie');
  ok(r0.some(([n,a])=>n==='suporte_painel'&&a.p_filtro==='todas'), 'lista vem de uma chamada suporte_painel');
  const ab=await p.evaluate(()=>[...document.querySelectorAll('.wa-aba')].map(b=>b.textContent.trim()));
  ok(ab.join('|')==='Todas8|Não respondidas6|Urgentes3|Motoboys6|Empresas2|🟢 Online agora3', `abas com contagem (${ab.join(' | ')})`);
  ok(await p.evaluate(()=>!document.querySelector('#supVazio').hidden&&/Escolha uma conversa/.test(document.querySelector('#supVazio').textContent)&&/15 min/.test(document.querySelector('#supLeg').textContent)), 'sem conversa aberta: "Escolha uma conversa" + legenda com os limites');
  // filtros
  await aba(p,'urgentes'); ok(JSON.stringify(await nomes(p))===JSON.stringify(ORDEM.slice(0,3)), 'filtro Urgentes');
  await aba(p,'nao_respondidas'); ok(JSON.stringify(await nomes(p))===JSON.stringify(ORDEM.slice(0,6)), 'filtro Não respondidas');
  await aba(p,'motoboys'); ok((await nomes(p)).every(n=>!['Farmácia Vida','Padaria Bom Pão'].includes(n))&&(await nomes(p)).length===6, 'filtro Motoboys');
  await aba(p,'empresas'); ok(JSON.stringify(await nomes(p))===JSON.stringify(['Farmácia Vida','Padaria Bom Pão']), 'filtro Empresas');
  await aba(p,'online'); const on=await nomes(p);
  ok(JSON.stringify(on)===JSON.stringify(['Rafael Lima','Lucas Dias','Pedro Alves']), `Online agora: quem viu o app há menos de 3 min, com e sem conversa; quem espera resposta primeiro (${on.join(', ')})`);
  ok(await p.evaluate(()=>document.querySelectorAll('#supLista .wa-conversar').length===3&&/Sem conversa ainda/.test(document.querySelector('.wa-item[data-uid="mH"]').textContent)&&/agora|há 1 min/.test(document.querySelector('.wa-item[data-uid="mH"] .wa-hora').textContent)), 'Online: "visto há" e botão "Conversar" em cada pessoa');
  await rpcs(p);
  await p.click('.wa-item[data-uid="mH"] .wa-conversar'); await p.waitForTimeout(700);
  const r1=await rpcs(p);
  ok(!r1.some(([n])=>n==='suporte_assumir'), 'conversa nova (sem mensagem) não grava "abriu a conversa"');
  ok(await p.evaluate(()=>/ainda não conversaram/.test(document.querySelector('#supMsgs').textContent)&&!document.querySelector('#supF').hidden), 'conversa nova: aviso e campo de digitar');
  await p.fill('#supT','Oi Pedro, tudo certo com o app?'); await p.press('#supT','Enter'); await p.waitForTimeout(700);
  const r2=await rpcs(p); const env=r2.find(([n])=>n==='suporte_enviar');
  ok(env&&env[1].p_user==='mH'&&env[1].p_texto==='Oi Pedro, tudo certo com o app?', `Enter envia: suporte_enviar com p_user (${JSON.stringify(env)})`);
  ok(await p.evaluate(()=>{ const b=[...document.querySelectorAll('#supMsgs .wa-b.eu')].pop(); return b&&/Oi Pedro/.test(b.textContent)&&b.querySelector('.wa-tk').textContent==='✓'; }), 'mensagem nova à direita (verde) com ✓ de entregue');
  ok(await p.evaluate(()=>!document.querySelector('#supMsgs .wa-nada')), 'o aviso de conversa nova some depois da 1ª mensagem');
  // conversa existente
  await aba(p,'todas'); await rpcs(p);
  await p.click('.wa-item[data-uid="mA"] .wa-it'); await p.waitForTimeout(800);
  const r3=await rpcs(p);
  ok(r3.some(([n,a])=>n==='suporte_assumir'&&a.p_user==='mA')&&r3.some(([n,a])=>n==='suporte_listar'&&a.p_user==='mA')&&r3.some(([n,a])=>n==='suporte_cabecalho'&&a.p_user==='mA'), 'abrir conversa: assumir + listar + cabeçalho');
  const cab=await p.evaluate(()=>({nome:document.querySelector('#supCab b').textContent, st:document.querySelector('#supCab small').textContent, zap:(document.querySelector('#supInfo .wa-chip.zap')||{}).href, tel:(document.querySelector('#supInfo .wa-chip.zap')||{}).textContent,
    chips:[...document.querySelectorAll('#supInfo .wa-chip, #supCab .wa-acoes .wa-chip')].filter(c=>c.offsetParent).map(c=>c.textContent.trim())}));
  ok(cab.nome==='Rafael Lima'&&/online/.test(cab.st)&&cab.zap==='https://wa.me/5511988887777'&&/\(11\) 98888-7777/.test(cab.tel), `cabeçalho: nome, online, telefone com WhatsApp (${JSON.stringify(cab)})`);
  ok(cab.chips.some(c=>/Cadastro/.test(c))&&cab.chips.some(c=>/Fixar/.test(c))&&cab.chips.some(c=>/Resolver/.test(c)), `cabeçalho: Cadastro, Fixar e Resolver (${cab.chips.join(' | ')})`);
  const bal=await p.evaluate(()=>{ const ele=document.querySelector('#supMsgs .wa-b.ele'); const fundo=getComputedStyle(document.querySelector('#supMsgs')).backgroundColor;
    return {ele:ele&&getComputedStyle(ele).backgroundColor, al:ele&&getComputedStyle(ele).alignSelf, fundo, dia:[...document.querySelectorAll('#supMsgs .wa-dia')].map(d=>d.textContent)}; });
  ok(bal.ele==='rgb(255, 255, 255)'&&bal.al==='flex-start'&&bal.fundo==='rgb(239, 234, 226)'&&bal.dia.includes('Hoje'), `balões: deles brancos à esquerda, fundo bege, data separando (${JSON.stringify(bal)})`);
  await p.fill('#supT','Estou vendo aqui'); await p.press('#supT','Enter'); await p.waitForTimeout(700);
  const meu=await p.evaluate(()=>{ const b=[...document.querySelectorAll('#supMsgs .wa-b.eu')].pop(); return b&&{bg:getComputedStyle(b).backgroundColor,al:getComputedStyle(b).alignSelf}; });
  ok(meu&&meu.bg==='rgb(217, 253, 211)'&&meu.al==='flex-end', `meus balões à direita em verde claro (${JSON.stringify(meu)})`);
  ok((await selos(p))[(await nomes(p)).indexOf('Rafael Lima')].includes('Respondida'), 'depois de responder, a conversa vira Respondida');
  // visto: o motoboy abre a conversa no app → ✓✓
  await p.evaluate(()=>{ const db=JSON.parse(localStorage.getItem('__demodb')); db.suporte.filter(m=>m.user_id==='mA'&&m.de_admin).forEach(m=>m.lida=true); localStorage.setItem('__demodb',JSON.stringify(db)); });
  await p.evaluate(()=>supCabRecarregar()); await p.waitForTimeout(300);
  ok(await p.evaluate(()=>{ const t=[...document.querySelectorAll('#supMsgs .wa-b.eu .wa-tk')].pop(); return t.textContent==='✓✓'&&t.classList.contains('lido')&&t.getAttribute('aria-label')==='Visto'; }), 'visto: ✓✓ azul quando o usuário leu');
  // fixar e resolver
  await rpcs(p); await p.click('#supCab .wa-acoes .wa-chip[aria-pressed]'); await p.waitForTimeout(600);
  const r4=await rpcs(p); ok(r4.some(([n,a])=>n==='suporte_marcar'&&a.p_user==='mA'&&a.p_fixar===true), 'Fixar chama suporte_marcar');
  ok((await nomes(p))[0]==='Rafael Lima'&&await p.evaluate(()=>/📌/.test(document.querySelector('#supLista .wa-nome').textContent)), 'fixada vai para o topo com 📌');
  await p.click('.wa-item[data-uid="mD"] .wa-it'); await p.waitForTimeout(700); await rpcs(p);
  await p.click('#supCab .wa-acoes .wa-chip:has-text("Resolver")'); await p.waitForTimeout(600);
  ok((await rpcs(p)).some(([n,a])=>n==='suporte_marcar'&&a.p_user==='mD'&&a.p_resolver===true), 'Marcar como resolvida chama suporte_marcar');
  ok(await p.evaluate(()=>/Resolvida/.test(document.querySelector('.wa-item[data-uid="mD"] .wa-mot').textContent)), 'resolvida aparece na lista');
  // busca
  await p.fill('#supQ','8888'); await p.waitForTimeout(800);
  ok(JSON.stringify(await nomes(p))===JSON.stringify(['Rafael Lima']), 'busca por telefone');
  await p.fill('#supQ','pedro'); await p.waitForTimeout(800);
  ok(JSON.stringify(await nomes(p))===JSON.stringify(['Pedro Alves']), 'busca por nome');
  await p.fill('#supQ',''); await p.waitForTimeout(800);
  // acessibilidade
  const a=await p.evaluate(AUDIT_DE('#v-suporte')); ok(a.n===0, `computador: contraste AA (${a.n}${a.n?': '+a.ex.join(' | '):''})`);
  const pq=await p.evaluate(PEQ('#v-suporte')); ok(pq.length===0, `computador: alvos ≥ 44 px (${pq.join(', ')})`);
  const alt=await p.evaluate(()=>{ const w=document.querySelector('#supWa').getBoundingClientRect(); return {b:w.bottom,h:innerHeight,f:document.querySelector('#supF').getBoundingClientRect().bottom}; });
  ok(alt.b<=alt.h&&alt.f<=alt.h, `campo de digitar fixo embaixo, dentro da tela (${JSON.stringify(alt)})`);
  // Painel do dono › Avançado › Suporte: os dois tempos (suporte.min_alta / suporte.min_urgente)
  await p.evaluate(()=>show('dono')); await p.waitForTimeout(900); await p.evaluate(()=>{ dnIrSec('avancado'); dnAv('avancado',true); }); await p.waitForTimeout(400);
  const dn=await p.evaluate(()=>({a:(document.querySelector('#dni_p_sup_alta')||{}).value, u:(document.querySelector('#dni_p_sup_urg')||{}).value}));
  ok(dn.a==='5'&&dn.u==='15', `Painel do dono › Avançado: tempos do suporte (alta ${dn.a} min, urgente ${dn.u} min)`);
  await p.fill('#dni_p_sup_urg',''); await p.type('#dni_p_sup_urg','4'); await p.waitForTimeout(300);
  ok(await p.evaluate(()=>/precisa ser depois de “alta”/.test(document.querySelector('#v-dono').textContent)), 'Painel do dono: urgente menor que alta mostra o erro');
  await p.evaluate(()=>{ dnDescartar(); show('suporte'); }); await p.waitForTimeout(500);
  ok(erros.length===0, `computador: sem erro no console (${erros.join(' | ')})`);
  await ctx.close(); }

/* ---------------- celular ---------------- */
{ const {p,ctx,erros}=await abrir('dono',390,844);
  const v=await p.evaluate(()=>({lista:getComputedStyle(document.querySelector('.wa-lado')).display!=='none', conv:getComputedStyle(document.querySelector('#supConv')).display}));
  ok(v.lista&&v.conv==='none', `celular: só a lista (${JSON.stringify(v)})`);
  const a=await p.evaluate(AUDIT_DE('#v-suporte')); ok(a.n===0, `celular lista: contraste AA (${a.n}${a.n?': '+a.ex.join(' | '):''})`);
  const pq=await p.evaluate(PEQ('#v-suporte .wa-lado')); ok(pq.length===0, `celular lista: alvos ≥ 44 px (${pq.join(', ')})`);
  ok(await p.evaluate(()=>document.documentElement.scrollWidth<=390), 'celular: sem rolagem para o lado');
  await p.click('.wa-item[data-uid="mA"] .wa-it'); await p.waitForTimeout(800);
  const c=await p.evaluate(()=>{ const r=document.querySelector('#supConv').getBoundingClientRect(), f=document.querySelector('#supF').getBoundingClientRect(), vb=document.querySelector('.wa-volta');
    return {x:r.left,y:r.top,w:r.width,h:r.height,fb:f.bottom,volta:vb&&getComputedStyle(vb).display!=='none'&&vb.textContent.trim(), nb:getComputedStyle(document.querySelector('#navBottom')).display}; });
  ok(c.x===0&&c.y===0&&c.w===390&&c.h>=840&&c.volta==='‹ Voltar'&&c.fb<=844, `celular: conversa em tela cheia com ‹ Voltar e campo embaixo (${JSON.stringify(c)})`);
  const a2=await p.evaluate(AUDIT_DE('#supConv')); ok(a2.n===0, `celular conversa: contraste AA (${a2.n}${a2.n?': '+a2.ex.join(' | '):''})`);
  const pq2=await p.evaluate(PEQ('#supConv')); ok(pq2.length===0, `celular conversa: alvos ≥ 44 px (${pq2.join(', ')})`);
  await rpcs(p); await p.fill('#supT','Oi! Já vou ver'); await p.click('.wa-env'); await p.waitForTimeout(700);
  ok((await rpcs(p)).some(([n,x])=>n==='suporte_enviar'&&x.p_user==='mA'), 'celular: botão enviar chama suporte_enviar');
  await p.click('.wa-volta'); await p.waitForTimeout(600);
  const v2=await p.evaluate(()=>({conv:getComputedStyle(document.querySelector('#supConv')).display, lista:document.querySelector('#supLista').getBoundingClientRect().height>100, nb:getComputedStyle(document.querySelector('#navBottom')).display}));
  ok(v2.conv==='none'&&v2.lista&&v2.nb!=='none', `celular: ‹ Voltar volta para a lista (${JSON.stringify(v2)})`);
  await p.click('.wa-item[data-uid="mB"] .wa-it'); await p.waitForTimeout(600); await p.goBack(); await p.waitForTimeout(500);
  ok(await p.evaluate(()=>getComputedStyle(document.querySelector('#supConv')).display==='none'&&!!document.querySelector('#v-suporte.on')), 'celular: o voltar do aparelho fecha a conversa e fica no Suporte');
  ok(erros.length===0, `celular: sem erro no console (${erros.join(' | ')})`);
  await ctx.close(); }

/* ---------------- banco antigo (sem a 99) ---------------- */
{ const {p,ctx,erros}=await abrir('dono',1366,768,{velho:true});
  const n=await nomes(p);
  ok(n.length===8&&n[0]==='Rafael Lima'&&n.slice(6).every(x=>/Padaria|Carlos/.test(x)), `sem a 99: lista pela suporte_conversas, quem espera mais primeiro e respondidas no fim (${n.join(', ')})`);
  ok(await p.evaluate(()=>!document.querySelector('.wa-aba[data-k="online"]')), 'sem a 99: sem a aba Online');
  await p.click('.wa-item[data-uid="mA"] .wa-it'); await p.waitForTimeout(700);
  ok(await p.evaluate(()=>document.querySelectorAll('#supMsgs .wa-b').length>=2&&!/Fixar/.test(document.querySelector('#supConv').textContent)), 'sem a 99: conversa abre, sem Fixar/Resolver');
  ok(erros.length===0, `sem a 99: sem erro no console (${erros.join(' | ')})`);
  await ctx.close(); }

/* ---------------- admin com permissão de suporte ---------------- */
{ const {p,ctx,erros}=await abrir('adm',1366,768);
  ok((await nomes(p)).length===8, 'admin com ver_ocorrencias vê a lista');
  ok(await p.evaluate(()=>!/Painel do dono/.test(document.querySelector('#supLeg').textContent)), 'admin: legenda sem o atalho do Painel do dono');
  ok(erros.length===0, `admin: sem erro no console (${erros.join(' | ')})`);
  await ctx.close(); }

srv.close();
console.log(falhas?`\n${falhas} FALHA(S)`:'\nTODOS OS TESTES DO SUPORTE PASSARAM');
process.exit(falhas?1:0);
