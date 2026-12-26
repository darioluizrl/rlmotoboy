// testes/agendador.mjs — testa o agendador dos laços de consulta do app (escala 10 mil, G1) sem navegador.
// Pega o trecho "Agendador dos laços" de src/app-template.html e roda num relógio de mentira.
// Uso: node testes/agendador.mjs   (termina com código 1 se algo falhar)
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import { fileURLToPath } from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const src = fs.readFileSync(path.join(ROOT, 'src/app-template.html'), 'utf8');
const ini = src.indexOf('/* ---------- Agendador dos laços');
const fim = src.indexOf('function loadScriptT(', ini);
if (ini < 0 || fim < 0) { console.error('FALHA: trecho do agendador não encontrado'); process.exit(1); }
const codigo = src.slice(ini, fim);

// relógio de mentira
let agora = 0, seq = 0; const fila = new Map();
const setTimeout_ = (fn, ms) => { const id = ++seq; fila.set(id, { t: agora + Math.max(0, ms || 0), fn }); return id; };
const clearTimeout_ = id => { fila.delete(id); };
async function andar(ms) {
  const alvo = agora + ms;
  for (;;) {
    await new Promise(r => setImmediate(r));   // deixa as promessas andarem
    let prox = null;
    for (const [id, x] of fila) if (x.t <= alvo && (!prox || x.t < prox[1].t)) prox = [id, x];
    if (!prox) break;
    fila.delete(prox[0]); agora = prox[1].t; prox[1].fn();
  }
  agora = alvo; await new Promise(r => setImmediate(r));
}
const ouvintes = { doc: {}, win: {} };
const document = { visibilityState: 'visible', addEventListener: (e, f) => (ouvintes.doc[e] ||= []).push(f) };
const window = { addEventListener: (e, f) => (ouvintes.win[e] ||= []).push(f) };
const navigator = { onLine: true };
const ctx = { document, window, navigator, setTimeout: setTimeout_, clearTimeout: clearTimeout_, Math, Promise, Object, console, Date: { now: () => agora } };
vm.createContext(ctx);
vm.runInContext(codigo + '\n;globalThis.__api={laco,lcRodar,lcLigar,LC};', ctx);
const { laco, lcRodar, lcLigar, LC } = ctx.__api;
const disparar = (alvo, e) => (ouvintes[alvo][e] || []).forEach(f => f());

let falhas = 0;
const ok = (nome, cond, info = '') => { console.log((cond ? 'OK     ' : 'FALHA  ') + nome + (cond ? '' : ' ' + info)); if (!cond) falhas++; };

// 1) intervalo com ±20% e sem sobreposição mesmo com a resposta demorando mais que o intervalo
{
  const chamadas = []; let noAr = 0, maxNoAr = 0;
  laco('t1', async () => { chamadas.push(agora); noAr++; maxNoAr = Math.max(maxNoAr, noAr); await new Promise(r => setTimeout_(r, 25000)); noAr--; }, { ms: 10000, ini: 1000 });
  await andar(10 * 60000);
  const gaps = chamadas.slice(1).map((t, i) => t - chamadas[i]);
  ok('1a nunca 2 pedidos do mesmo laço no ar', maxNoAr === 1, 'max=' + maxNoAr);
  ok('1b próximo só depois da resposta (25 s) + intervalo (8–12 s)', gaps.every(g => g >= 25000 + 8000 && g <= 25000 + 12000), JSON.stringify(gaps.slice(0, 5)));
  lcLigar('t1', false);
}
// 2) jitter: intervalos variam e ficam em 80–120%
{
  const ch = [];
  laco('t2', () => { ch.push(agora); }, { ms: 20000, ini: 100 });
  await andar(60 * 60000);
  const g = ch.slice(1).map((t, i) => t - ch[i]);
  ok('2a intervalos entre 16 s e 24 s', g.every(x => x >= 16000 && x <= 24000), Math.min(...g) + '..' + Math.max(...g));
  ok('2b intervalos não são todos iguais (aleatório)', new Set(g).size > g.length / 2);
  lcLigar('t2', false);
}
// 3) espera crescente em erro, teto de 5 min, volta ao normal no 1º sucesso
{
  const ch = []; let quebrado = true;
  laco('t3', () => { ch.push(agora); return quebrado ? false : undefined; }, { ms: 20000, ini: 100 });
  await andar(40 * 60000);
  const g = ch.slice(1).map((t, i) => t - ch[i]);
  ok('3a 1ª espera depois do erro ~40 s (2×)', g[0] >= 32000 && g[0] <= 48000, g[0]);
  ok('3b 2ª ~80 s, 3ª ~160 s', g[1] >= 64000 && g[1] <= 96000 && g[2] >= 128000 && g[2] <= 192000, g.slice(0, 3));
  ok('3c teto de 5 min (±20%)', g.every(x => x <= 360000) && g.slice(4).every(x => x >= 240000), JSON.stringify(g));
  quebrado = false; const n = ch.length; await andar(6 * 60000);   // o próximo (até 6 min) dá certo
  const depois = ch.slice(n - 1); const g2 = depois.slice(2).map((t, i) => t - depois[i + 1]);
  ok('3d depois do 1º sucesso volta a ~20 s', g2.length > 3 && g2.every(x => x >= 16000 && x <= 24000), JSON.stringify(g2));
  lcLigar('t3', false);
}
// 3e) erro lançado (exceção) conta como falha
{
  const ch = [];
  laco('t3e', () => { ch.push(agora); throw new Error('x'); }, { ms: 20000, ini: 100 });
  await andar(3 * 60000);
  const g = ch.slice(1).map((t, i) => t - ch[i]);
  ok('3e exceção também dobra a espera', g[0] >= 32000 && g[1] >= 64000, JSON.stringify(g));
  lcLigar('t3e', false);
}
// 4) aba escondida para; ao voltar roda 1 vez em 0–3 s
{
  const ch = [];
  laco('t4', () => { ch.push(agora); }, { ms: 20000, ini: 100 });
  await andar(61000); const n = ch.length;
  document.visibilityState = 'hidden'; disparar('doc', 'visibilitychange');
  await andar(30 * 60000);
  ok('4a escondido: nenhum pedido em 30 min', ch.length === n, ch.length - n);
  const volta = agora; document.visibilityState = 'visible'; disparar('doc', 'visibilitychange');
  await andar(3001);
  ok('4b ao voltar: 1 pedido em até 3 s', ch.length === n + 1 && ch[n] - volta <= 3000, (ch[n] - volta));
  // troca rápida de app: escondeu e voltou 5 s depois do último pedido → não dispara de novo, espera o resto do intervalo
  await andar(1000); const n2 = ch.length, ultimo = ch[ch.length - 1];
  document.visibilityState = 'hidden'; disparar('doc', 'visibilitychange'); await andar(4000);
  document.visibilityState = 'visible'; disparar('doc', 'visibilitychange'); await andar(3001);
  ok('4c voltou 5 s depois do último pedido: não pede na hora', ch.length === n2, ch.length - n2);
  await andar(20000);
  ok('4d pede quando completar o intervalo (~20 s do último)', ch.length === n2 + 1 && ch[n2] - ultimo >= 19000 && ch[n2] - ultimo <= 21000, ch[n2] - ultimo);
  lcLigar('t4', false);
}
// 5) laço com intervalo "oculto" continua escondido, no intervalo oculto
{
  const ch = [];
  laco('t5', () => { ch.push(agora); }, { ms: 20000, oculto: 60000, ini: 100 });
  await andar(1000); document.visibilityState = 'hidden'; disparar('doc', 'visibilitychange');
  const n = ch.length; await andar(10 * 60000);
  const g = ch.slice(n).map((t, i, a) => i ? t - a[i - 1] : null).filter(Boolean);
  ok('5a escondido com oculto=60 s: ~10 pedidos em 10 min, intervalos 48–72 s', ch.length - n >= 8 && ch.length - n <= 12 && g.every(x => x >= 48000 && x <= 72000), ch.length - n);
  document.visibilityState = 'visible'; disparar('doc', 'visibilitychange'); lcLigar('t5', false);
}
// 6) sem internet para; volta quando a rede volta (0–3 s), zerando a espera crescente
{
  const ch = [];
  laco('t6', () => { ch.push(agora); return navigator.onLine ? undefined : false; }, { ms: 20000, ini: 100 });
  await andar(1000); const n = ch.length;
  navigator.onLine = false; disparar('win', 'offline'); await andar(20 * 60000);
  ok('6a sem rede: nenhum pedido em 20 min', ch.length === n, ch.length - n);
  navigator.onLine = true; const volta = agora; disparar('win', 'online'); await andar(3001);
  ok('6b rede voltou: 1 pedido em até 3 s', ch.length === n + 1 && ch[n] - volta <= 3000);
  lcLigar('t6', false);
}
// 7) chamada manual no meio de um pedido: espera esse, roda mais 1, sem sobrepor; a promessa só volta depois
{
  let noAr = 0, max = 0, n = 0;
  laco('t7', async () => { n++; noAr++; max = Math.max(max, noAr); await new Promise(r => setTimeout_(r, 5000)); noAr--; }, { ms: 60000, on: false });
  let fim1 = false, fim2 = false;
  lcRodar('t7').then(() => fim1 = true); lcRodar('t7').then(() => fim2 = true); lcRodar('t7');
  await andar(5001);
  ok('7a 1ª terminou, 2ª (juntando as duas chamadas do meio) ainda no ar', fim1 && !fim2 && n === 2);
  await andar(5001);
  ok('7b 3 chamadas viram 2 pedidos, nunca 2 ao mesmo tempo', fim2 && n === 2 && max === 1, n + '/' + max);
  await andar(10 * 60000);
  ok('7c laço desligado (on:false) não agenda sozinho', n === 2, n);
}
// 8) "quando" falso: não pede nada, confere de novo em "recheca"
{
  let tela = false; const ch = [];
  laco('t8', () => { ch.push(agora); }, { ms: 120000, recheca: 10000, ini: 100, quando: () => tela });
  await andar(5 * 60000);
  ok('8a sem a tela: nenhum pedido', ch.length === 0);
  tela = true; const t = agora; await andar(13000);
  ok('8b a tela apareceu: pede em até ~12 s', ch.length === 1 && ch[0] - t <= 12000, ch.map(x => x - t));
  lcLigar('t8', false);
}

console.log(falhas ? `testes/agendador.mjs: ${falhas} FALHA(S)` : 'testes/agendador.mjs: TODOS OK');
process.exit(falhas ? 1 : 0);
