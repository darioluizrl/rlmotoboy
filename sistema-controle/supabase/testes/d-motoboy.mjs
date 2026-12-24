/* Teste de tela do app de quem PEGA (motoboy), no modo demonstração (?demo_u=moto1).
   Confere: sem erro de JS, alvos de toque >= 44 px, contraste do cartão Disponível, ✕ repetido escondido,
   aviso do bloqueio de 48 h no cartão Disponível.
   Rodar (na raiz do repo, depois de `node build.js`):
     CHROMIUM_MOD=/home/user/render/node_modules/@sparticuz/chromium/build/index.js \
     PLAYWRIGHT_MOD=/opt/node-tools/node_modules/playwright/index.mjs \
     node sistema-controle/supabase/testes/d-motoboy.mjs
   Sai com código 1 se algo falhar. */
import path from 'path';
import { fileURLToPath } from 'url';
const CHR = process.env.CHROMIUM_MOD || '/home/user/render/node_modules/@sparticuz/chromium/build/index.js';
const PWM = process.env.PLAYWRIGHT_MOD || '/opt/node-tools/node_modules/playwright/index.mjs';
const chromium = (await import(CHR)).default;
const { chromium: pw } = await import(PWM);
const raiz = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../..');
const base = 'file://' + raiz + '/megaentregas/index.html';
const falhas = [];
const ok = (cond, msg) => { if (!cond) falhas.push(msg); console.log((cond ? '  ok  ' : '  FALHOU ') + msg); };
const b = await pw.launch({ executablePath: await chromium.executablePath(), args: chromium.args, headless: true });
async function abrir(w, h, pre) {
  const ctx = await b.newContext({ viewport: { width: w, height: h }, hasTouch: true, isMobile: true });
  const p = await ctx.newPage(); const erros = [];
  p.on('pageerror', e => erros.push(e.message));
  await p.route(/fonts\.(googleapis|gstatic)|soltoupegou\.com\.br|cdn\.jsdelivr|supabase\.co/, r => r.abort());
  await p.goto(base + '?demo_u=moto1'); await p.waitForTimeout(2500);
  if (pre) { await p.evaluate(pre); await p.goto(base + '?demo_u=moto1'); await p.waitForTimeout(3000); }
  return { p, ctx, erros };
}
const tam = (p, sel) => p.evaluate(s => [...document.querySelectorAll(s)].filter(e => e.offsetParent).map(e => { const r = e.getBoundingClientRect(); return [Math.round(r.width), Math.round(r.height)]; }), sel);
const contraste = (p, sel) => p.evaluate(s => {
  const el = document.querySelector(s); if (!el) return 0;
  const L = c => { const m = c.match(/[\d.]+/g).map(Number).slice(0, 3).map(v => { v /= 255; return v <= .03928 ? v / 12.92 : Math.pow((v + .055) / 1.055, 2.4); }); return .2126 * m[0] + .7152 * m[1] + .0722 * m[2]; };
  let q = el, bg = null; while (q) { const st = getComputedStyle(q); const g = st.backgroundImage.match(/rgba?\([^)]+\)/g); if (g) { bg = g.map(L).reduce((a, x) => Math.max(a, x)); break; } if (!/rgba\(0, 0, 0, 0\)|transparent/.test(st.backgroundColor)) { bg = L(st.backgroundColor); break; } q = q.parentElement; }
  const f = L(getComputedStyle(el).color); return (Math.max(f, bg) + .05) / (Math.min(f, bg) + .05);
}, sel);
const escolhido = (st, extra = '') => `(()=>{const db=JSON.parse(localStorage.getItem("__demodb"));const s=db.servicos.find(x=>x.id==="d-102");s.status="${st}";s.pego_por="moto1";${extra}
  db.candidaturas=[{id:"c1",servico_id:"d-102",prestador_id:"moto1",status:"escolhida",criado_em:new Date().toISOString()}];localStorage.setItem("__demodb",JSON.stringify(db));localStorage.setItem("rl_nav_app","maps");})()`;

for (const [w, h] of [[390, 844], [360, 780]]) {
  console.log(`\n== ${w}x${h} ==`);
  { const { p, ctx, erros } = await abrir(w, h);
    ok(erros.length === 0, `lista: sem erro de JS (${erros.join(' | ')})`);
    const pq = await tam(p, '.ps-quero'), pn = await tam(p, '.ps-nao');
    ok(pq.length > 0 && pq.every(([a, c]) => a >= 44 && c >= 44), 'lista: botão Pegar >= 44 px');
    ok(pn.every(([a, c]) => a >= 44 && c >= 44), 'lista: botão Não quero >= 44 px');
    ok((await tam(p, '.ps-x')).length === 0, 'lista: ✕ repetido escondido (o Não quero continua)');
    ok((await tam(p, '.pt-ajus .btn, .rel-btn')).every(([, c]) => c >= 44), 'lista: Ajustes e Relatório >= 44 px de altura');
    ok((await tam(p, '.pt-fixo .btn')).every(([, c]) => c >= 44), 'topo: botões >= 44 px de altura');
    ok(await contraste(p, '.pt-disp.on b') >= 4.5, 'cartão Disponível: título com contraste >= 4,5');
    ok(await contraste(p, '.pt-disp.on span') >= 4.5, 'cartão Disponível: texto com contraste >= 4,5');
    ok(await contraste(p, '.pt-aba:not(.on) .lb-s') >= 4.5, 'barra de baixo: rótulo inativo com contraste >= 4,5');
    await p.evaluate('ptRelAbrir(true)'); await p.waitForTimeout(300);
    ok((await tam(p, '.rel-seg button, .rel-per button, .rel-hd button')).every(([, c]) => c >= 44), 'relatório: botões >= 44 px');
    await ctx.close(); }
  { const { p, ctx, erros } = await abrir(w, h, escolhido('em_andamento', 's.retirada.chegou_em=new Date(Date.now()-9e5).toISOString();s.retirada.feito_em=new Date(Date.now()-8e5).toISOString();s.paradas[0].chegou_em=new Date().toISOString();'));
    await p.evaluate('ptExec("d-102")'); await p.waitForTimeout(1200);
    ok(erros.length === 0, `tela do serviço: sem erro de JS (${erros.join(' | ')})`);
    ok((await tam(p, '.sv-rodape .sv-pri, .sv-rodape .sv-ib, .sv-volta')).every(([a, c]) => a >= 44 && c >= 44), 'tela do serviço: rodapé e voltar >= 44 px');
    ok((await tam(p, '.sv-foto-l label, .sv-campo .pt-in')).every(([, c]) => c >= 44), 'tela do serviço: campos e "Não deu para tirar" >= 44 px');
    ok(await contraste(p, '.sv-rodape .sv-pri') >= 4.5, 'tela do serviço: botão principal com contraste >= 4,5');
    await ctx.close(); }
  { const { p, ctx } = await abrir(w, h, escolhido('concluido', 's.concluido_em=new Date(Date.now()-50*3600e3).toISOString();'));
    await p.waitForTimeout(3500);
    const t = await p.evaluate(() => (document.querySelector('.pt-disp.on span') || {}).textContent || '');
    ok(/sem serviços novos/.test(t), 'bloqueio 48 h: cartão Disponível avisa que está sem serviços novos');
    await ctx.close(); }
}
await b.close();
console.log(falhas.length ? `\n${falhas.length} FALHA(S)` : '\nTUDO OK');
process.exit(falhas.length ? 1 : 0);
