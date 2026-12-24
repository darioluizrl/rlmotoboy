// testes/front.mjs — abre o app no modo demonstração (banco simulado, nada vai ao banco real),
// passa pelas telas principais de quem PEGA (moto1), quem SOLTA (loja) e do DONO, e FALHA
// (código de saída 1) se aparecer erro de console, exceção não tratada ou promessa rejeitada.
//
// Uso:  node testes/front.mjs                 (roda o teste; sai 1 se houver erro)
//       node testes/front.mjs --explorar      (também clica em todos os botões de cada tela
//                                              e imprime o inventário de timers)
// Variáveis: CHROMIUM_MOD (módulo @sparticuz/chromium), PLAYWRIGHT_MOD, LEAFLET_DIR (pasta
// com leaflet.js/leaflet.css 1.9.4 — sem ela o mapa não carrega e os erros de mapa são ignorados).
import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const CHROMIUM_MOD = process.env.CHROMIUM_MOD || '/home/user/render/node_modules/@sparticuz/chromium/build/index.js';
const PLAYWRIGHT_MOD = process.env.PLAYWRIGHT_MOD || '/opt/node-tools/node_modules/playwright/index.mjs';
const LEAFLET_DIR = process.env.LEAFLET_DIR || '/home/user/front-tmp/npm/node_modules/leaflet/dist';
const LIBS_LOCAL = path.join(ROOT, 'sistema-controle/desktop/app/lib');
const EXPLORAR = process.argv.includes('--explorar');
const VW = Number(process.env.VW || 390);

const chromium = (await import(CHROMIUM_MOD)).default;
const { chromium: pw } = await import(PLAYWRIGHT_MOD);

/* servidor estático local (file:// não deixa o app buscar versao.txt) */
const MIME = { '.html':'text/html; charset=utf-8', '.js':'text/javascript', '.css':'text/css', '.png':'image/png', '.jpg':'image/jpeg', '.svg':'image/svg+xml', '.txt':'text/plain', '.json':'application/json' };
const srv = http.createServer((q, r) => {
  let p = decodeURIComponent(new URL(q.url, 'http://x').pathname);
  if (p.endsWith('/')) p += 'index.html';
  const f = path.join(ROOT, p);
  if (!f.startsWith(ROOT) || !fs.existsSync(f) || fs.statSync(f).isDirectory()) { r.writeHead(404); r.end(); return; }
  r.writeHead(200, { 'content-type': MIME[path.extname(f)] || 'application/octet-stream' }); fs.createReadStream(f).pipe(r);
});
await new Promise(ok => srv.listen(0, '127.0.0.1', ok));
const BASE = `http://127.0.0.1:${srv.address().port}`;

const temLeaflet = fs.existsSync(path.join(LEAFLET_DIR, 'leaflet.js'));
const browser = await pw.launch({ executablePath: await chromium.executablePath(), args: chromium.args, headless: true });

/* conta timers ativos e de onde vieram (para achar polling e vazamento ao trocar de tela) */
const INIT = `(()=>{ const T=window.__T={iv:new Map(),n:0}; const si=window.setInterval, ci=window.clearInterval;
  window.setInterval=function(f,ms,...a){ const id=si.call(window,f,ms,...a); let st=""; try{ st=(new Error().stack||"").split("\\n").slice(2,4).map(s=>s.trim()).join(" < "); }catch(e){}
    T.iv.set(id,{ms,st}); return id; };
  window.clearInterval=function(id){ T.iv.delete(id); return ci.call(window,id); };
  window.addEventListener("unhandledrejection",e=>{ console.error("UNHANDLED REJECTION: "+((e.reason&&(e.reason.stack||e.reason.message))||e.reason)); });
})();`;

/* erros que não são defeito do app neste ambiente (rede bloqueada para fora) */
const IGNORAR = [
  /tile\.openstreetmap|fonts\.(googleapis|gstatic)|soltoupegou\.com\.br|github\.io|api\.mapbox|nominatim|router\.project-osrm|photon\.komoot|brasilapi|viacep/i,
  /Failed to load resource: net::ERR_(BLOCKED_BY_CLIENT|FAILED|NAME_NOT_RESOLVED|TUNNEL_CONNECTION_FAILED|INTERNET_DISCONNECTED)/,
];
if (!temLeaflet) IGNORAR.push(/\bL is not defined|leaflet/i);

const SHIM_MOCK = `
;(function(){ const C=window.supabase&&window.supabase.createClient; if(!C) return; window.supabase.createClient=function(){ const c=C.apply(this,arguments);
  const q=c.from("__x"), P=Object.getPrototypeOf(q);
  const add=(n,f)=>{ if(!P[n]) P[n]=f; };
  add("is",function(k,v){ this.f.push(r=>(r[k]??null)===v); return this; }); add("neq",function(k,v){ this.f.push(r=>r[k]!==v); return this; });
  add("gte",function(k,v){ this.f.push(r=>r[k]>=v); return this; }); add("lte",function(k,v){ this.f.push(r=>r[k]<=v); return this; });
  add("gt",function(k,v){ this.f.push(r=>r[k]>v); return this; }); add("lt",function(k,v){ this.f.push(r=>r[k]<v); return this; });
  add("limit",function(){ return this; }); add("or",function(){ return this; }); add("not",function(){ return this; });
  const rpc=c.rpc.bind(c); c.rpc=async function(n,a){ const r=await rpc(n,a);
    if(n==="meu_saldo"&&r&&!r.error&&r.data==null) return {data:{isento:true,saldo:0,cfg:{valor_credito:0.5,creditos_envia:2,creditos_pega:1},extrato:[]},error:null};
    return r; };
  return c; }; })();`;

async function abrir(u, pagina, op = {}) {
  const ctx = await browser.newContext({ viewport: { width: VW, height: 844 }, geolocation: { latitude: -23.6944, longitude: -46.5654 }, permissions: ['geolocation'] });
  await ctx.addInitScript(INIT);
  /* nunca deixa o teste falar com o banco de verdade (nem pelo canal ao vivo) */
  if (ctx.routeWebSocket) await ctx.routeWebSocket(/^wss?:\/\/(?!127\.0\.0\.1)/, ws => ws.close());
  await ctx.route(/^https?:\/\/(?!127\.0\.0\.1)/, rt => {
    const url = rt.request().url();
    if (op.semLeaflet && /leaflet/.test(url)) return rt.abort('blockedbyclient');
    if (temLeaflet && /unpkg\.com\/leaflet@1\.9\.4\/dist\/leaflet\.(js|css)/.test(url)) return rt.fulfill({ path: path.join(LEAFLET_DIR, url.endsWith('.css') ? 'leaflet.css' : 'leaflet.js') });
    if (/chart\.umd/.test(url) && fs.existsSync(path.join(LIBS_LOCAL, 'chart.umd.js'))) return rt.fulfill({ path: path.join(LIBS_LOCAL, 'chart.umd.js') });
    if (/supabase-js@[0-9.]+\/dist\/umd\/supabase(\.min)?\.js/.test(url)) return rt.fulfill({ path: path.join(ROOT, 'lib/supabase.js') });
    if (/jspdf/.test(url) && fs.existsSync(path.join(LIBS_LOCAL, 'jspdf.umd.min.js'))) return rt.fulfill({ path: path.join(LIBS_LOCAL, 'jspdf.umd.min.js') });
    return rt.abort('blockedbyclient');
  });
  /* o simulador (demo/sbmock.js) ainda não tem alguns filtros/RPCs que o app usa; até o d-solta
     acrescentar no próprio mock, o teste completa só o que faltar (não sobrescreve nada que exista) */
  await ctx.route(/\/demo\/sbmock\.js/, async rt => { const r = await rt.fetch(); const body = (await r.text()) + SHIM_MOCK; rt.fulfill({ response: r, body }); });
  const p = await ctx.newPage();
  const erros = []; let onde = 'carregando';
  const add = (tipo, txt) => { if (IGNORAR.some(r => r.test(txt))) return; erros.push({ u: u || '-', onde, tipo, txt: txt.slice(0, 400) }); };
  p.on('console', m => { if (m.type() === 'error') add('console', m.text()); });
  p.on('pageerror', e => add('exceção', e.message + (e.stack ? ' @ ' + e.stack.split('\n').slice(1, 3).join(' ').trim() : '')));
  p.on('dialog', d => d.dismiss().catch(() => {}));
  p.on('response', r => { if (r.status() >= 400 && r.url().startsWith(BASE)) add('http', r.status() + ' ' + r.url()); });
  await p.goto(pagina ? `${BASE}/${pagina}` : u ? `${BASE}/megaentregas/index.html?demo_u=${u}` : `${BASE}/megaentregas/index.html`);
  await p.waitForTimeout(3500);
  return { ctx, p, erros, setOnde: o => { onde = o; } };
}

async function telaVazia(p) {
  return p.evaluate(() => (document.body.innerText || '').trim().length < 40);
}
async function timers(p) { return p.evaluate(() => [...window.__T.iv.values()].map(x => x.ms + 'ms ' + x.st)); }

/* clica em cada botão visível da tela (um de cada vez), voltando para a tela depois */
async function clicarTudo(s, voltar, nome) {
  const { p } = s;
  const n = await p.evaluate(() => { const vis = e => !!(e.offsetParent) && !/Sair|sbSair|location|ptSair|sair\(/i.test((e.getAttribute('onclick') || '') + e.textContent);
    const bs = [...document.querySelectorAll('button, [onclick]')].filter(vis); bs.forEach((b, i) => b.setAttribute('data-tq', i)); return bs.length; });
  let feitos = 0;
  for (let i = 0; i < Math.min(n, 80); i++) {
    const ok = await p.evaluate(i => { const b = document.querySelector(`[data-tq="${i}"]`); if (!b || !b.offsetParent) return null; const t = (b.textContent || b.title || '').trim().slice(0, 40); b.click(); return t || '(sem texto)'; }, i).catch(() => null);
    if (ok === null) continue;
    s.setOnde(nome + ' › clique "' + ok + '"'); feitos++;
    await p.waitForTimeout(350);
    if (await telaVazia(p)) s.erros.push({ u: '', onde: nome + ' › "' + ok + '"', tipo: 'tela em branco', txt: '' });
    /* fecha modais e volta */
    await p.keyboard.press('Escape').catch(() => {});
    await p.evaluate(() => { try { document.querySelectorAll('#ov.show,.overlay.show:not(#login)').forEach(o => o.classList.remove('show')); if (typeof closeModal === 'function') closeModal(); } catch (e) {} }).catch(() => {});
    await voltar();
    await p.waitForTimeout(150);
    await p.evaluate(n => { const vis = e => !!(e.offsetParent) && !/Sair|sbSair|location|ptSair|sair\(/i.test((e.getAttribute('onclick') || '') + e.textContent);
      [...document.querySelectorAll('button, [onclick]')].filter(vis).forEach((b, i) => b.setAttribute('data-tq', i)); }, n).catch(() => {});
  }
  return feitos;
}

const todos = []; const relatorioTimers = {};
/* ---------- quem PEGA e quem SOLTA (portal) ---------- */
for (const u of ['moto1', 'loja']) {
  const s = await abrir(u);
  const abas = await s.p.evaluate(() => [...document.querySelectorAll('.pt-aba')].map(b => b.dataset.a));
  if (!abas.length) s.erros.push({ u, onde: 'início', tipo: 'tela', txt: 'nenhuma aba do portal apareceu' });
  const t0 = (await timers(s.p)).length;
  for (let volta = 0; volta < 3; volta++) for (const a of abas) {
    s.setOnde('aba ' + a); await s.p.evaluate(a => ptAba(a), a); await s.p.waitForTimeout(900);
    if (await telaVazia(s.p)) s.erros.push({ u, onde: 'aba ' + a, tipo: 'tela em branco', txt: '' });
  }
  const t1 = await timers(s.p);
  relatorioTimers[u] = { antes: t0, depois_3_voltas: t1.length, lista: t1 };
  if (t1.length > t0 + 2) s.erros.push({ u, onde: 'troca de abas', tipo: 'vazamento de timer', txt: `${t0} → ${t1.length} setInterval ativos depois de 3 voltas nas abas` });
  /* suporte e carteira (botões do topo) */
  for (const f of ['supAbrir', 'spCarteira']) { s.setOnde(f); await s.p.evaluate(f => { try { if (typeof window[f] === 'function') window[f](); } catch (e) { console.error(f + ': ' + e.message); } }, f); await s.p.waitForTimeout(800); await s.p.keyboard.press('Escape'); await s.p.evaluate(() => { try { closeModal(); } catch (e) {} }); }
  if (EXPLORAR) for (const a of abas) { await s.p.evaluate(a => ptAba(a), a); await s.p.waitForTimeout(700);
    const k = await clicarTudo(s, async () => { await s.p.evaluate(a => { if (PTA.aba !== a || !document.querySelector('#ptConteudo')) ptAba(a); }, a).catch(() => {}); }, u + ' aba ' + a); console.log(`  ${u} aba ${a}: ${k} cliques`); }
  todos.push(...s.erros); await s.ctx.close();
}
/* ---------- DONO (painel de administração) ---------- */
{
  const u = 'dono'; const s = await abrir(u);
  const vs = await s.p.evaluate(() => [...document.querySelectorAll('#nav button[data-v]')].filter(b => getComputedStyle(b).display !== 'none').map(b => b.dataset.v));
  if (!vs.length) s.erros.push({ u, onde: 'início', tipo: 'tela', txt: 'menu do painel vazio' });
  const t0 = (await timers(s.p)).length;
  for (let volta = 0; volta < 2; volta++) for (const v of vs) {
    s.setOnde('tela ' + v); await s.p.evaluate(v => { show(v); }, v).catch(e => s.erros.push({ u, onde: 'tela ' + v, tipo: 'exceção', txt: e.message }));
    await s.p.waitForTimeout(1200);
    const vazio = await s.p.evaluate(v => { const el = document.getElementById('v-' + v); return el ? (el.innerText || '').trim().length < 10 : true; }, v);
    if (vazio) s.erros.push({ u, onde: 'tela ' + v, tipo: 'tela em branco', txt: '' });
  }
  const t1 = await timers(s.p);
  relatorioTimers[u] = { antes: t0, depois_2_voltas: t1.length, lista: t1 };
  if (t1.length > t0 + 2) s.erros.push({ u, onde: 'troca de telas', tipo: 'vazamento de timer', txt: `${t0} → ${t1.length} setInterval ativos` });
  if (EXPLORAR) for (const v of vs) { await s.p.evaluate(v => show(v), v); await s.p.waitForTimeout(900);
    const k = await clicarTudo(s, async () => { await s.p.evaluate(v => { if (!document.querySelector('#v-' + v + '.on')) show(v); }, v).catch(() => {}); }, 'dono tela ' + v); console.log(`  dono tela ${v}: ${k} cliques`); }
  todos.push(...s.erros); await s.ctx.close();
}
/* ---------- SEM INTERNET: o banco passa a responder erro de rede (como o supabase-js faz quando
   o fetch falha) e o app não pode quebrar com exceção; anota se a tela avisa a pessoa ---------- */
const QUEDA = `(()=>{ const c=window.DEMO_SBC; if(!c) return false; const e={data:null,error:{message:"TypeError: Failed to fetch",details:"",hint:"",code:""},count:null,status:0};
  c.rpc=async()=>e; const of=c.from.bind(c); c.from=t=>{ const q=of(t); q.run=()=>e; return q; };
  if(c.storage){ const sf=c.storage.from.bind(c.storage); c.storage.from=b=>{ const o=sf(b); for(const k of Object.keys(o)) o[k]=async()=>({data:null,error:e.error}); return o; }; }
  return true; })()`;
const semAviso = [];
for (const u of ['moto1', 'loja', 'dono']) {
  const s = await abrir(u);
  const ok = await s.p.evaluate(QUEDA);
  if (!ok) { s.erros.push({ u, onde: 'sem internet', tipo: 'teste', txt: 'DEMO_SBC não encontrado' }); todos.push(...s.erros); await s.ctx.close(); continue; }
  const telas = u === 'dono'
    ? await s.p.evaluate(() => [...document.querySelectorAll('#nav button[data-v]')].filter(b => getComputedStyle(b).display !== 'none').map(b => 'show:' + b.dataset.v))
    : await s.p.evaluate(() => [...document.querySelectorAll('.pt-aba')].map(b => 'aba:' + b.dataset.a));
  telas.push('fn:supAbrir', 'fn:spCarteira');
  for (const t of telas) {
    const [k, v] = t.split(':'); s.setOnde('sem internet › ' + v);
    await s.p.evaluate(([k, v]) => { try { if (k === 'show') show(v); else if (k === 'aba') ptAba(v); else window[v](); } catch (e) { console.error('ao abrir ' + v + ': ' + e.message); } }, [k, v]);
    await s.p.waitForTimeout(1500);
    const aviso = await s.p.evaluate(() => /Failed to fetch|internet|conex|Não foi possível|erro|tente de novo/i.test(document.body.innerText));
    if (!aviso) semAviso.push(u + ' › ' + v);
    await s.p.keyboard.press('Escape'); await s.p.evaluate(() => { try { closeModal(); } catch (e) {} });
  }
  todos.push(...s.erros); await s.ctx.close();
}
/* ---------- DADO MALICIOSO de um usuário aparecendo na tela de outro (XSS) e nome com apóstrofo ---------- */
{
  const XSS = `<img src=x onerror="window.__xss=(window.__xss||0)+1">`;
  for (const u of ['moto1', 'loja', 'dono']) {
    const s = await abrir(u);
    await s.p.evaluate(X => { const db = JSON.parse(localStorage.getItem('__demodb'));
      db.perfis.forEach(p => { p.nome = p.nome + " D'Ouro " + X; p.marca_nome = (p.marca_nome || 'Loja') + " D'Ouro " + X; });
      db.servicos.forEach(v => { v.obs = 'obs ' + X; v.retirada.e = v.retirada.e + ' ' + X; v.paradas.forEach(p => p.e = p.e + ' ' + X); });
      db.docs = (db.docs || []).concat([{ colecao: 'clientes', id: 'c-xss', data: { id: 'c-xss', nome: "Pão D'Ouro " + X, telefone: '11999990000' } },
        { colecao: 'equipe', id: 'e-xss', data: { id: 'e-xss', nome: "João D'Ávila " + X, tipo: 'motoboy', ativo: true } }]);
      localStorage.setItem('__demodb', JSON.stringify(db)); }, XSS);
    await s.p.reload(); await s.p.waitForTimeout(3500);
    const telas = u === 'dono'
      ? await s.p.evaluate(() => [...document.querySelectorAll('#nav button[data-v]')].filter(b => getComputedStyle(b).display !== 'none').map(b => 'show:' + b.dataset.v))
      : await s.p.evaluate(() => [...document.querySelectorAll('.pt-aba')].map(b => 'aba:' + b.dataset.a));
    for (const t of telas) { const [k, v] = t.split(':'); s.setOnde('dado malicioso › ' + v);
      await s.p.evaluate(([k, v]) => { if (k === 'show') show(v); else ptAba(v); }, [k, v]); await s.p.waitForTimeout(900); }
    if (u === 'dono') { /* botões Excluir de cliente e de motoboy, que levam o nome dentro do onclick */
      for (const [v, sel] of [['clientes', "askDel('clientes','c-xss'"], ['equipe', "askDel('equipe','e-xss'"]]) {
        s.setOnde('dado malicioso › ' + v + ' › Excluir'); await s.p.evaluate(v => show(v), v); await s.p.waitForTimeout(800);
        const ach = await s.p.evaluate(sel => { const b = [...document.querySelectorAll('[onclick]')].find(b => b.getAttribute('onclick').startsWith(sel)); if (!b) return false; b.click(); return true; }, sel);
        if (!ach && v === 'equipe') s.erros.push({ u, onde: v, tipo: 'teste', txt: 'botão Excluir do registro de teste não apareceu' });
        await s.p.waitForTimeout(400); await s.p.keyboard.press('Escape'); await s.p.evaluate(() => { try { closeModal(); } catch (e) {} });
      } }
    const n = await s.p.evaluate(() => window.__xss || 0);
    if (n) s.erros.push({ u, onde: 'dado malicioso', tipo: 'XSS', txt: `código de outro usuário rodou ${n} vez(es) na tela` });
    todos.push(...s.erros); await s.ctx.close();
  }
}

/* ---------- avisos por cima da tela no app de motoboy/quem solta (a regra so-portal escondia todos) ---------- */
for (const u of ['moto1', 'loja']) {
  const s = await abrir(u);
  await s.p.route(/versao\.txt/, rt => rt.fulfill({ body: 'versao-de-teste-' + Date.now() }));
  s.setOnde('avisos por cima');
  await s.p.evaluate(() => { CM.fila = [{ id: 999, titulo: 'Comunicado de teste', texto: 'texto' }]; CM.aberto = null; cmMostrar(); });
  await s.ctx.setOffline(true); await s.p.waitForTimeout(600);
  await s.p.evaluate(() => window.dispatchEvent(new Event('visibilitychange')));
  await s.p.waitForTimeout(2500);
  const vis = await s.p.evaluate(() => Object.fromEntries(['cmOv', 'rlOffline'].map(id => { const d = document.getElementById(id); return [id, !!d && d.getBoundingClientRect().height > 0]; })));
  for (const [id, ok] of Object.entries(vis)) if (!ok) s.erros.push({ u, onde: 'avisos por cima', tipo: 'aviso invisível', txt: `#${id} não aparece para ${u}` });
  await s.ctx.setOffline(false); await s.p.waitForTimeout(500);
  if (await s.p.evaluate(() => !!document.getElementById('rlOffline'))) s.erros.push({ u, onde: 'avisos por cima', tipo: 'aviso preso', txt: 'faixa Sem internet não sumiu quando a conexão voltou' });
  /* botão "Atualização disponível": força a checagem de versão (o app confere ao voltar para a tela) */
  await s.p.evaluate(() => { const ev = new Event('visibilitychange'); document.dispatchEvent(ev); });
  await s.p.waitForTimeout(1500);
  const nova = await s.p.evaluate(() => { const d = document.getElementById('rlNova'); return d ? d.getBoundingClientRect().height > 0 : null; });
  if (nova === false) s.erros.push({ u, onde: 'avisos por cima', tipo: 'aviso invisível', txt: `botão "Atualização disponível" existe mas não aparece para ${u}` });
  if (nova === null) console.log(`aviso: botão de atualização não foi criado no teste (${u})`);
  todos.push(...s.erros); await s.ctx.close();
}

/* ---------- app de verdade (sem demo) com o servidor fora do ar: a mensagem tem que ser em português ---------- */
{
  const s = await abrir(null);
  s.setOnde('login sem servidor');
  await s.p.waitForSelector('#lgE', { timeout: 15000 }).catch(() => {});
  if (await s.p.$('#lgE')) {
    await s.p.fill('#lgE', 'teste@exemplo.invalid'); await s.p.fill('#lgP', 'senha-de-teste'); await s.p.click('#lgB');
    await s.p.waitForFunction(() => (document.querySelector('#lgM')?.textContent || '').trim().length > 0, null, { timeout: 30000 }).catch(() => {});
    const m = await s.p.evaluate(() => document.querySelector('#lgM')?.textContent || '');
    if (!m.trim()) s.erros.push({ u: '-', onde: 'login sem servidor', tipo: 'sem aviso', txt: 'nada apareceu depois de tocar em Entrar' });
    else if (/Failed to fetch|TypeError|NetworkError|Load failed/i.test(m)) s.erros.push({ u: '-', onde: 'login sem servidor', tipo: 'mensagem técnica', txt: m });
    else console.log('login sem servidor mostra: ' + m);
  } else s.erros.push({ u: '-', onde: 'login sem servidor', tipo: 'tela', txt: 'tela de login não apareceu' });
  todos.push(...s.erros); await s.ctx.close();
}

/* ---------- rastreio do cliente e páginas simples ---------- */
for (const pg of ['megaentregas/rastreio/index.html?v=' + 'a'.repeat(32) + '&e=' + 'b'.repeat(32), 'megaentregas/rastreio/index.html?v=' + 'a'.repeat(32), 'megaentregas/rastreio/index.html?ops=1', 'megaentregas/rastreio/index.html', 'baixar/index.html', 'inicio/index.html']) {
  const s = await abrir(null, pg); s.setOnde(pg); await s.p.waitForTimeout(2500);
  if (await telaVazia(s.p)) s.erros.push({ u: '-', onde: pg, tipo: 'tela em branco', txt: '' });
  todos.push(...s.erros); await s.ctx.close();
}

/* rastreio do cliente com o mapa (Leaflet) fora do ar: o status tem que aparecer mesmo assim */
{
  const pg = 'megaentregas/rastreio/index.html?v=' + 'a'.repeat(32) + '&e=' + 'b'.repeat(32);
  const s = await abrir(null, pg, { semLeaflet: true }); s.setOnde('rastreio sem mapa'); await s.p.waitForTimeout(3000);
  const st = await s.p.evaluate(() => ({ st: (document.querySelector('#stBox')?.innerText || '').trim(), sem: !!document.querySelector('#map[data-sem]') }));
  if (!st.st) s.erros.push({ u: '-', onde: 'rastreio sem mapa', tipo: 'tela', txt: 'status da entrega não apareceu sem o mapa' });
  if (!st.sem) s.erros.push({ u: '-', onde: 'rastreio sem mapa', tipo: 'tela', txt: 'aviso de mapa indisponível não apareceu' });
  todos.push(...s.erros); await s.ctx.close();
}
/* chat aberto e fechado não deixa timer para trás */
{
  const s = await abrir('loja'); s.setOnde('chat');
  const t0 = (await timers(s.p)).length;
  for (let i = 0; i < 3; i++) { await s.p.evaluate(() => ptChat('d-101', 'Serviço #101 — conversa')); await s.p.waitForTimeout(700); await s.p.evaluate(() => { chatFechar(); closeModal(); }); }
  const t1 = (await timers(s.p)).length;
  if (t1 > t0) s.erros.push({ u: 'loja', onde: 'chat', tipo: 'vazamento de timer', txt: `${t0} → ${t1} setInterval depois de abrir/fechar o chat 3 vezes` });
  todos.push(...s.erros); await s.ctx.close();
}

if (semAviso.length) console.log('aviso (não reprova): sem internet, estas telas não mostraram nenhuma mensagem de erro/conexão: ' + semAviso.join(', '));

await browser.close(); srv.close();

if (EXPLORAR) console.log('TIMERS', JSON.stringify(relatorioTimers, null, 1));
const uniq = new Map(); for (const e of todos) { const k = e.tipo + '|' + e.txt; if (!uniq.has(k)) uniq.set(k, { ...e, vezes: 0 }); uniq.get(k).vezes++; }
if (!temLeaflet) console.log('aviso: LEAFLET_DIR sem leaflet.js — mapas não testados');
if (uniq.size) { console.log(`FALHOU: ${uniq.size} problema(s) diferentes`); for (const e of uniq.values()) console.log(`- [${e.tipo}] (${e.u} · ${e.onde}) x${e.vezes}: ${e.txt}`); process.exit(1); }
console.log('OK: telas de motoboy, de quem solta e do dono abriram sem erro de console nem exceção.');
