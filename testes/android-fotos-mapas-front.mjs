// testes/android-fotos-mapas-front.mjs — testa sem navegador as URLs assinadas guardadas (1 h, memória+sessionStorage, por usuário),
// a miniatura da selfie e a validação da URL dos tiles (config_sistema mapa). Uso: node testes/android-fotos-mapas-front.mjs
import fs from "node:fs"; import vm from "node:vm";
const s=fs.readFileSync(new URL("../src/app-template.html", import.meta.url),"utf8");
const cut=(a,b)=>{ const i=s.indexOf(a), j=s.indexOf(b,i); if(i<0||j<0) throw new Error("marcador "+a); return s.slice(i,j); };
const code=cut("const miniDe =","/* selfie enviada antes")+cut("const URLA=","async function portalUpload")+"\n"+cut("const MAPA_PADRAO=","function mapaCamada");
let pedidos=0; const ss={};
const ctx={ Date, Map, Set, JSON, Math, Object, String, Number, console, window:{}, PT:{uid:"u1"},
  sessionStorage:{getItem:k=>ss[k]??null,setItem:(k,v)=>{ss[k]=v;}},
  sbc:{storage:{from:(b)=>({createSignedUrls:async(cs,prazo)=>{ pedidos++; return {data:cs.map(c=>c.includes("falta")?{path:c,error:"Object not found",signedUrl:null}:{path:c,signedUrl:"https://x/"+b+"/"+c+"?t="+prazo})}; }})}} };
vm.createContext(ctx);
vm.runInContext(code.replace("const URLA=","var URLA=")+";globalThis.T={urlsAssinadas,fotosMini,mapaCfgGuardar,URLA};",ctx);
const T=ctx.T;
let u=await T.urlsAssinadas("documentos",["a.jpg","b.jpg"]); console.log("1ª vez:",Object.keys(u).length,"pedidos:",pedidos, "prazo na URL:", u["a.jpg"].split("t=")[1]);
u=await T.urlsAssinadas("documentos",["a.jpg","b.jpg"]); console.log("2ª vez (cache):",Object.keys(u).length,"pedidos:",pedidos, "mesma URL:", u["a.jpg"]==="https://x/documentos/a.jpg?t=3600");
T.URLA.mem.clear(); u=await T.urlsAssinadas("documentos",["a.jpg"]); console.log("depois de recarregar a página (sessionStorage):",Object.keys(u).length,"pedidos:",pedidos);
ctx.PT.uid="u2"; u=await T.urlsAssinadas("documentos",["a.jpg"]); console.log("outro usuário na mesma aba pede de novo:", pedidos===2); ctx.PT.uid="u1";
const f=await T.fotosMini(["u/selfie-1.jpg","u/falta.jpg","u/doc.pdf",null]); console.log("miniaturas:",JSON.stringify(f)); const p0=pedidos;
await T.fotosMini(["u/falta.jpg"]); console.log("miniatura que não existe não é pedida de novo:", pedidos===p0);
console.log("localStorage usado?", "localStorage" in ctx);
T.mapaCfgGuardar({token:"pk"}); console.log("só token → padrão:", ctx.window.RL_MAPA);
T.mapaCfgGuardar({tiles_url:"https://tiles.stadiamaps.com/tiles/alidade_smooth/{z}/{x}/{y}{r}.png",atribuicao:"© Stadia Maps © OpenStreetMap",atribuicao_url:"https://stadiamaps.com/"}); console.log("stadia:", JSON.stringify(ctx.window.RL_MAPA));
T.mapaCfgGuardar({tiles_url:"javascript:alert(1)/{z}/{x}/{y}"}); console.log("url ruim → padrão:", ctx.window.RL_MAPA);
T.mapaCfgGuardar({tiles_url:"https://a.b/{z}/{x}/{y}.png",atribuicao_url:"javascript:x"}); console.log("link ruim descartado:", ctx.window.RL_MAPA.atribuicao_url==="");
