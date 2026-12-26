// testes/mapbox/contar-chamadas.mjs — conta quantas chamadas PAGAS ao Mapbox a busca de endereço faz, antes e depois,
// rodando as funções de verdade do app (buscarEnd/geocodeFino, tiradas do template) com um fetch falso (nada sai daqui).
// Uso: node testes/mapbox/contar-chamadas.mjs [ref-antes]   (padrão: escala-10mil)
import fs from "node:fs"; import vm from "node:vm"; import { execSync } from "node:child_process"; import os from "node:os"; import path from "node:path";
const RAIZ=path.resolve(path.dirname(new URL(import.meta.url).pathname),"../..");
const ANTES=path.join(os.tmpdir(),"mapbox-antes.html"); fs.writeFileSync(ANTES, execSync(`git -C "${RAIZ}" show ${process.argv[2]||"escala-10mil"}:src/app-template.html`,{maxBuffer:64e6}));
const DEPOIS=path.join(RAIZ,"src/app-template.html");
const pega=(f)=>{ const s=fs.readFileSync(f,"utf8");
  const a=s.indexOf("const GEO_CACHE=new Map();"), b=s.indexOf("async function route(a,b){");
  const n1=s.indexOf("function numPedido(q)"), n2=s.indexOf("async function ptSalvarEndOk");
  return s.slice(n1,n2)+"\n"+s.slice(a,b); };
function rodar(arquivo, cen){
  const chamadas=[]; const mem={};
  const ctx={ console, URL, Map, Set, Math, JSON, Date, Promise, setTimeout:()=>0, clearTimeout:()=>0,
    localStorage:{getItem:k=>mem[k]??null,setItem:(k,v)=>{mem[k]=String(v);}}, window:{}, document:{getElementById:()=>null},
    REST_MAPS:true, mbToken:()=>"pk.x", S:{config:{}}, getMcp:async()=>null, parseGeo:()=>[], esc:x=>x,
    fetch: async (u)=>{ const url=new URL(u); const api=url.pathname.includes("searchbox")?"searchbox":"geocoding"; chamadas.push(api);
      const q=url.searchParams.get("q")||""; const reg=url.searchParams.get("bbox")?.startsWith("-46.83");
      return { ok:true, json: async()=>({ features: cen.resp(q, api, reg) }) }; } };
  vm.createContext(ctx); vm.runInContext(pega(arquivo)+"\n;globalThis.__={sugerirEnd:(q)=>buscarEnd(q,6,true), geocodeFino, GEO_CACHE, buscarEnd};", ctx);
  return { api: ctx.__, chamadas };
}
const feat=(nome,tipo,lon=-46.6,lat=-23.6,num="")=>({ geometry:{coordinates:[lon,lat]}, properties:{ full_address:nome, name:nome.split(",")[0], feature_type:tipo, context:{ address:num?{address_number:num}:undefined, place:{name:"São Paulo"} } } });
const CEN={
  "rua, lista com 3+ opções na região": { resp:(q,api)=> api==="geocoding" ? [feat("Rua Hugo Fornaciari, Vila Mariana, São Paulo","street"),feat("Rua Hugo Fornaciari, Ipiranga, São Paulo","street",-46.61,-23.59),feat("Rua Hugo Fornaciari, Santo André","street",-46.53,-23.66)] : [] },
  "rua, só 1 opção (comum)": { resp:(q,api)=> api==="geocoding" ? [feat("Rua Hugo Fornaciari, Vila Mariana, São Paulo","street")] : [] },
  "endereço da lista já com o nº 120": { resp:(q,api)=> api==="geocoding" ? [feat("Rua Hugo Fornaciari, 120, Vila Mariana, São Paulo","address",-46.6,-23.6,"120")] : [] },
  "empresa (Geocoding não casa)": { resp:(q,api)=> api==="geocoding" ? [feat("Avenida Paulista, Bela Vista, São Paulo","street")] : [feat("Rua Augusta 100, São Paulo","poi")] },
};
const digitado=["Rua Hugo F","Rua Hugo Forn","Rua Hugo Fornaci"];   // 3 pausas por endereço (estimativa "média")
for (const [nome,cen] of Object.entries(CEN)) for (const arq of [ANTES,DEPOIS]) {
  const {api,chamadas}=rodar(arq,cen);
  for (const q of digitado) { try{ await api.sugerirEnd(q); }catch(e){} }
  const porPausa=chamadas.length/digitado.length; const n0=chamadas.length;
  // escolhe a 1ª sugestão (rua, sem número) e digita o número 120 no campo Nº
  const esc= nome.startsWith("endereço") ? {nome:"Rua Hugo Fornaciari, 120, Vila Mariana, São Paulo",lat:-23.6,lon:-46.6,tipo:"address",numero:"120"} : nome.startsWith("empresa") ? {nome:"Rua Augusta 100, São Paulo",lat:-23.6,lon:-46.6,tipo:"poi",numero:"",empresa:true} : {nome:"Rua Hugo Fornaciari, Vila Mariana, São Paulo",lat:-23.6,lon:-46.6,tipo:"street",numero:""};
  api.GEO_CACHE.set(esc.nome,esc);
  await api.geocodeFino({q:esc.nome, num:"120", geo:esc.nome.replace(/,/, ", 120,"), poi:!!esc.empresa});
  const fino=chamadas.length-n0;
  // recalcular de novo (ptAutoAgenda) com o mesmo endereço
  await api.geocodeFino({q:esc.nome, num:"120", geo:esc.nome.replace(/,/, ", 120,"), poi:!!esc.empresa});
  const fino2=chamadas.length-n0-fino;
  console.log(`${(arq===ANTES?"antes":"depois").padEnd(7)} | ${nome.padEnd(36)} | por pausa: ${porPausa.toFixed(1)} | ao calcular (rua+nº): ${fino} | recálculo: ${fino2} | detalhe: ${[...new Set(chamadas)].map(k=>k+"="+chamadas.filter(x=>x===k).length).join(" ")}`);
}
