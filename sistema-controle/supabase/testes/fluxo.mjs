// testes/fluxo.mjs — app no modo demonstração (motoboy ?demo_u=moto1, quem solta ?demo_u=loja), Chromium headless.
// Uso: node sistema-controle/supabase/testes/fluxo.mjs [pasta-do-repo]   (precisa de node build.js antes)
// Roda o ciclo do motoboy na demo (pegar → escolhido → iniciar → cheguei manual → retirada → entrega → concluído)
// e confere 3 telas do fluxo com respostas simuladas do servidor. Sai com código 1 se algo falhar.
import chromium from '/home/user/render/node_modules/@sparticuz/chromium/build/index.js';
import { chromium as pw } from '/opt/node-tools/node_modules/playwright/index.mjs';
const REPO=process.argv[2]||new URL('../../..', import.meta.url).pathname;
const BASE='file://'+REPO.replace(/\/$/,'')+'/megaentregas/index.html';
const b=await pw.launch({ executablePath: await chromium.executablePath(), args: chromium.args, headless: true });
const ctx=await b.newContext({ viewport:{width:390,height:844}, deviceScaleFactor:2 });
const W=ms=>new Promise(r=>setTimeout(r,ms)); const res=[]; const erros=[];
const ok=(c,m)=>{ res.push([!!c,m]); console.log((c?'ok   ':'FALHOU ')+m); };
const abrir=async(u)=>{ const p=await ctx.newPage(); p.on('pageerror',e=>erros.push(u+': '+e.message)); await p.goto(BASE+'?demo_u='+u); await p.waitForTimeout(3500); return p; };
const txt=p=>p.evaluate(()=>document.body.innerText);
const toast=p=>p.evaluate(()=>{ const t=document.querySelector('#toast,.toast'); return t?t.innerText:''; });
const db=p=>p.evaluate(()=>JSON.parse(localStorage.getItem('__demodb')));

const moto=await abrir('moto1'), loja=await abrir('loja');
// ciclo na demo
await moto.evaluate(()=>ptCandidatar('d-101')); await W(1000);
ok(/lista/.test(await toast(moto)), 'motoboy pega o frete #101');
await loja.evaluate(()=>ptEscolher('d-101','moto1','Carlos')); await W(1000);
await moto.evaluate(()=>ptTrabalhos()); await W(1000);
ok(/Você foi escolhido/.test(await txt(moto)), 'motoboy vê "Você foi escolhido"');
await moto.evaluate(()=>{ localStorage.setItem('rl_nav_app','maps'); ptIniciar('d-101'); }); await W(1500);
await moto.evaluate(()=>ptChegou('d-101',0)); await W(600);
ok(/ainda não está no endereço/.test(await toast(moto)), 'cheguei longe (mais de 250 m) é recusado');
await moto.evaluate(()=>ptChegou('d-101',0,'teste')); await W(1000);
await moto.evaluate(()=>{ ptExecDesenhar(); }); await W(400);
await moto.evaluate(()=>{ document.getElementById('exNome').value='Atendente'; ptRetirei('d-101'); }); await W(1200);
ok((await db(moto)).servicos.find(x=>x.id==='d-101').retirada.feito_em, 'retirada registrada');
await moto.evaluate(()=>ptChegou('d-101',1,'teste')); await W(1000);
await moto.evaluate(()=>ptExecDesenhar()); await W(400);
await moto.evaluate(()=>{ exNome.value='Cliente Final'; exRg.value='12345678'; const s=document.getElementById('exSemFoto'); if(s) s.checked=true; ptEntreguei('d-101',1); }); await W(1500);
ok(/Serviço concluído/.test(await txt(moto)) && (await db(moto)).servicos.find(x=>x.id==='d-101').status==='concluido', 'entrega conclui e mostra "Serviço concluído!"');
await moto.evaluate(()=>closeModal()); await W(300);

// respostas simuladas do servidor (mesmo formato do banco)
const comRpc=async(p,fake,fn)=>p.evaluate(async([fake,fn])=>{ const orig=sbc.rpc; sbc.rpc=async(n,a)=>(fake[n]!==undefined?fake[n]:orig.call(sbc,n,a)); try{ await (0,eval)(fn)(); } finally { sbc.rpc=orig; } },[fake,fn]);
// 1) frete cancelado com o motoboy interessado: não pode dizer "Outro motoboy foi escolhido"
const agora=new Date().toISOString();
await comRpc(moto,{meus_trabalhos:{data:[{id:'x1',numero:777,status:'cancelado',minha:'recusada',valor:20,criado_em:agora,retirada:{e:'A',la:-23.7,lo:-46.55},paradas:[{e:'B',la:-23.7,lo:-46.56}]}],error:null}},'()=>ptTrabalhos()');
await W(300);
const t1=await moto.evaluate(()=>document.getElementById('prTrab').innerText);
ok(/#777/.test(t1) && /cancelado/.test(t1) && !/Outro motoboy foi escolhido/.test(t1), 'frete cancelado aparece como cancelado (não "outro motoboy foi escolhido")');
// 2) segundo toque em "Retirei" depois de a resposta demorar: o banco diz "já foi registrada" -> o app só atualiza
await moto.evaluate(()=>{ const d=document.createElement('input'); d.id='exNome'; d.value='Fulano'; if(!document.getElementById('exNome')) document.body.appendChild(d); });
await comRpc(moto,{servico_retirada:{data:null,error:{message:'A retirada já foi registrada'}}},"()=>ptRetirei('d-101')"); await W(300);
ok(/já estava registrada/.test(await toast(moto)), 'retirada repetida: app avisa que já estava registrada (sem erro)');
// 3) extra com centavos: o servidor arredonda para baixo, o app tem que mostrar o mesmo valor
const ext=await loja.evaluate(()=>{ for(const id of ['peTotal','peValSub']) if(!document.getElementById(id)){ const d=document.createElement('div'); d.id=id; document.body.appendChild(d); }
  let el=document.getElementById('peValor'); if(!el){ el=document.createElement('input'); el.id='peValor'; document.body.appendChild(el); }
  PTA.rota={base:20,valor:20,km:4,pts:[{},{}],nomes:['a','b']}; PTA.extra=0; el.value='22,50'; ptValorDigita(); const e1=PTA.extra; ptValorPronto(); return {e1, valor:PTA.rota.valor, campo:el.value}; });
ok(ext.e1===2 && ext.valor===22 && ext.campo==='22', 'extra 2,50 vira 2 no app, igual ao banco (mostra R$ 22) [app: '+JSON.stringify(ext)+']');

const ruins=erros.filter(e=>!/\.is is not a function/.test(e));   // ".is" = mock da demo (d-solta está corrigindo)
ok(!ruins.length, 'sem erro de JavaScript no fluxo '+(ruins.length?JSON.stringify(ruins):''));
await b.close();
const f=res.filter(r=>!r[0]).length; console.log(`\n${res.length-f} ok, ${f} falharam`); process.exit(f?1:0);
