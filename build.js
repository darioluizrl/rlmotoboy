#!/usr/bin/env node
// build.js — gera app/index.html, sistema-controle/index.html, megaentregas/index.html
// e as páginas de rastreio (rastreio/index.html, megaentregas/rastreio/index.html)
// a partir de DOIS arquivos fonte: src/app-template.html + src/variants.json
// (app principal) e sistema-controle/web/rastreio-src.html (rastreio do cliente).
//
// Por quê: os 3 arquivos do app eram cópias quase idênticas de ~6.500 linhas, mantidas
// manualmente em sincronia. Toda correção de bug precisava ser feita 3 vezes
// (foi exatamente o que aconteceu com o bug do botão "Abrir" em Ocorrências).
// O mesmo problema existia nas 2 páginas de rastreio (geradas por um script bash
// separado, sistema-controle/web/build-web.sh, que ninguém era obrigado a rodar e
// que o CI nunca conferia) — corrigido em 14/12: a geração do rastreio agora é
// parte deste mesmo comando, e o CI confere os 2 arquivos junto com os outros 3.
// A partir de agora, o app de verdade vive só em src/app-template.html (+ a fonte
// do rastreio em sistema-controle/web/rastreio-src.html).
// Edite esses arquivos (ou src/variants.json para mudar título/ícone/backend de
// uma versão) e rode `node build.js` para regerar os 5 arquivos publicados.
//
// Uso:
//   node build.js            gera (ou regera) os 5 arquivos
//   node build.js --bump     igual, e troca a versão (cache-bust) das variantes
//                            que têm o aviso de "atualização disponível"
//   node build.js --check    não escreve nada; sai com erro se algum arquivo
//                            publicado estiver fora de sincronia com as fontes
//                            (útil num passo de CI)

const fs = require('fs');
const path = require('path');
const crypto = require('crypto');

const ROOT = __dirname;
const TEMPLATE_PATH = path.join(ROOT, 'src', 'app-template.html');
const VARIANTS_PATH = path.join(ROOT, 'src', 'variants.json');
const RASTREIO_SRC_PATH = path.join(ROOT, 'sistema-controle', 'web', 'rastreio-src.html');

const CHECK = process.argv.includes('--check');
const BUMP = process.argv.includes('--bump');

function supabaseScript(sb) {
  if (!sb) return '';
  const central = sb.central ? ';window.RL_CENTRAL=true' : '';
  return `<script>window.RL_SUPABASE={url:"${sb.url}",key:"${sb.key}"}${central};</script>\n\n`;
  // (the trailing \n\n reproduces the script line + the blank line that follows it
  // in the variants that have a backend; variants without one get neither)
}
function robotsMeta(on) {
  return on ? '<meta name="robots" content="noindex">\n' : '';
}
function pwaTags(on, assetPrefix) {
  if (!on) return '';
  const icon = assetPrefix + 'marca/soltoupegou-192.png';
  return `<link rel="icon" href="${icon}"><link rel="apple-touch-icon" href="${icon}">`
    + '<meta name="apple-mobile-web-app-title" content="Soltou, Pegou"><meta name="apple-mobile-web-app-capable" content="yes">'
    + '<meta name="mobile-web-app-capable" content="yes"><meta name="apple-mobile-web-app-status-bar-style" content="default">'
    + '<meta name="theme-color" content="#E8590C">\n';
}
function updaterScript(on, version) {
  if (!on) return '';
  return `<script>(function(){var V="${version}";
function novo(n){ if(n===V) return; try{ var q=(sessionStorage.getItem("rlv")||"").split("|"); if(q[0]===n && Date.now()-Number(q[1]||0)<180000) return; }catch(e){}
  var m=document.getElementById("modal"), a=document.activeElement, ocupado=(m&&m.offsetParent)||(a&&/INPUT|TEXTAREA|SELECT/.test(a.tagName));
  function ir(){ try{ sessionStorage.setItem("rlv",n+"|"+Date.now()); }catch(e){} var u=new URL(location.href); u.searchParams.set("v",n); location.replace(u.toString()); }
  if(document.getElementById("rlNova")) return; var b=document.createElement("button"); b.id="rlNova"; b.textContent="🔔 Atualização disponível — toque para atualizar";
  b.style.cssText="position:fixed;left:10px;right:10px;top:10px;z-index:10000;background:#e85d0c;color:#fff;border:0;border-radius:14px;padding:13px 16px;font:800 15px system-ui;box-shadow:0 6px 20px rgba(0,0,0,.35)"; b.onclick=ir; document.body.appendChild(b); }
function ver(){ fetch("versao.txt?t="+Date.now(),{cache:"no-store"}).then(function(r){return r.ok?r.text():""}).then(function(t){t=(t||"").trim(); if(t) novo(t);}).catch(function(){}); }
setTimeout(ver,2000); setInterval(ver,60000); document.addEventListener("visibilitychange",function(){ if(document.visibilityState==="visible") ver(); });
})();</script>`;
}
function genVersion() {
  return crypto.randomBytes(5).toString('hex');
}

const template = fs.readFileSync(TEMPLATE_PATH, 'utf8');
const variants = JSON.parse(fs.readFileSync(VARIANTS_PATH, 'utf8'));

let outOfSync = [];
let wrote = [];

for (const v of variants) {
  const outPath = path.join(ROOT, v.out);
  const versaoPath = path.join(ROOT, path.dirname(v.out), 'versao.txt');

  let version = '';
  if (v.updater) {
    version = fs.existsSync(versaoPath) ? fs.readFileSync(versaoPath, 'utf8').trim() : '';
    if (BUMP || !version) version = genVersion();
  }

  const assetPrefix = v.assetPrefix != null ? v.assetPrefix : '../';
  const html = template
    .split('{{SUPABASE_SCRIPT}}').join(supabaseScript(v.supabase))
    .split('{{ROBOTS_META}}').join(robotsMeta(v.robots))
    .split('{{TITLE}}').join(v.title)
    .split('{{PWA_TAGS}}').join(pwaTags(v.pwa, assetPrefix))
    .split('{{UPDATER_SCRIPT}}').join(updaterScript(v.updater, version))
    .split('{{ASSET_PREFIX}}').join(assetPrefix);

  const prevHtml = fs.existsSync(outPath) ? fs.readFileSync(outPath, 'utf8') : null;
  const prevVersao = fs.existsSync(versaoPath) ? fs.readFileSync(versaoPath, 'utf8') : null;
  const nextVersao = v.updater ? version + '\n' : prevVersao;
  const htmlChanged = prevHtml !== html;
  const versaoChanged = v.updater && prevVersao !== nextVersao;

  if (htmlChanged || versaoChanged) {
    outOfSync.push(v.out);
    if (!CHECK) {
      fs.writeFileSync(outPath, html);
      if (v.updater) fs.writeFileSync(versaoPath, nextVersao);
      wrote.push(v.out);
    }
  }
}

// --- Rastreio do cliente: fonte única em sistema-controle/web/rastreio-src.html,
// com __LOGO__/__MARCA__/__CFG__ trocados por marca (logo e nome extraídos do
// próprio app-template.html, para nunca ficarem desatualizados em relação a ele). ---
function cfgLiteral(sb) {
  return `{url:"${sb.url}",key:"${sb.key}"}`;
}

const logoMatch = template.match(/\bconst LOGO="(data:image\/[^"]+)"/);
const logoMeMatch = template.match(/LOGO_ME="(data:image\/[^"]+)"/);
if (!logoMatch || !logoMeMatch) {
  console.error('Não encontrei as constantes LOGO/LOGO_ME em src/app-template.html — rastreio não gerado.');
  process.exit(1);
}
const appVariant = variants.find(v => v.out === 'app/index.html');
const megaVariant = variants.find(v => v.out === 'megaentregas/index.html');
if (!appVariant || !megaVariant) {
  console.error('Não encontrei as variantes app/index.html e/ou megaentregas/index.html em src/variants.json — rastreio não gerado.');
  process.exit(1);
}

const rastreioSrc = fs.readFileSync(RASTREIO_SRC_PATH, 'utf8');
const rastreioTargets = [
  // RL Motoboy (app interno) — marca e banco da RL
  { out: 'rastreio/index.html', logo: logoMatch[1], marca: 'RL Motoboy e Entregas', cfg: appVariant.supabase, title: null },
  // Soltou, Pegou (público) — marca e banco próprios
  { out: 'megaentregas/rastreio/index.html', logo: logoMeMatch[1], marca: 'Soltou, Pegou', cfg: megaVariant.supabase, title: 'Rastreio — Soltou, Pegou' },
];

for (const rt of rastreioTargets) {
  let html = rastreioSrc
    .split('__LOGO__').join(rt.logo)
    .split('__MARCA__').join(rt.marca)
    .split('__CFG__').join(cfgLiteral(rt.cfg));
  if (rt.title) html = html.replace('<title>Rastreio — RL Motoboy</title>', `<title>${rt.title}</title>`);

  const outPath = path.join(ROOT, rt.out);
  const prevHtml = fs.existsSync(outPath) ? fs.readFileSync(outPath, 'utf8') : null;
  if (prevHtml !== html) {
    outOfSync.push(rt.out);
    if (!CHECK) {
      fs.writeFileSync(outPath, html);
      wrote.push(rt.out);
    }
  }
}

if (CHECK) {
  if (outOfSync.length) {
    console.error('Fora de sincronia com src/app-template.html e/ou sistema-controle/web/rastreio-src.html:', outOfSync.join(', '));
    console.error('Rode `node build.js` para regerar.');
    process.exit(1);
  }
  console.log('OK: app/index.html, sistema-controle/index.html, megaentregas/index.html, rastreio/index.html e megaentregas/rastreio/index.html batem com as fontes.');
} else {
  console.log(wrote.length ? `Gerado: ${wrote.join(', ')}` : 'Nada mudou — já estava em sincronia.');
}
