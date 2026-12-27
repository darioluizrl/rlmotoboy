// Teste local da função aviso-frete com Firebase, Supabase e Deno de mentira (nada sai desta máquina).
// Uso (na raiz do repositório): node --experimental-strip-types sistema-controle/supabase/testes/push-funcao.mjs
import { readFileSync, writeFileSync, mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
const FN = join(dirname(fileURLToPath(import.meta.url)), "..", "functions", "aviso-frete", "index.ts");
const tmp = join(mkdtempSync(join(tmpdir(), "aviso-frete-")), "fn.ts");
writeFileSync(tmp, readFileSync(FN, "utf8")
  .replace('import { createClient } from "npm:@supabase/supabase-js@2";', "const { createClient } = globalThis.__mock;")
  .replace('import { GoogleAuth } from "npm:google-auth-library@9";', "const { GoogleAuth } = globalThis.__mock;"));
const N = Number(process.env.N || 2000);
const tokens = Array.from({ length: N }, (_, i) => ({ token: "t" + i, dist_km: i * 0.05 }));
let emVoo = 0, maxVoo = 0, chamadas = 0, apagados = null, marcado = false;
const S = { id: "3f000000-0000-0000-0000-000000000001", numero: 990001, valor: 25, km: 8, criado_por: "u1", status: "aberto", agendado_para: null };
const adm = {
  auth: { getUser: async (j) => ({ data: { user: j === "jwt-bom" ? { id: "u1" } : null } }) },
  from: (t) => ({ select: () => ({ eq: () => ({ maybeSingle: async () => ({ data: t === "servicos" ? S : null }) }) }) }),
  rpc: async (f, a) => {
    if (f === "_push_marcar") { const r = !marcado; marcado = true; return { data: r }; }
    if (f === "_push_destinos") return { data: tokens };
    if (f === "_push_tokens_apagar") { apagados = a.p_tokens; return { data: a.p_tokens.length }; }
  },
};
globalThis.__mock = { createClient: () => adm, GoogleAuth: class { async getClient() { return { getAccessToken: async () => ({ token: "acesso" }) }; } } };
globalThis.fetch = async (url, o) => {
  chamadas++; emVoo++; maxVoo = Math.max(maxVoo, emVoo);
  await new Promise((r) => setTimeout(r, 40 + Math.random() * 80));   // ~40–120 ms por pedido, como o FCM
  emVoo--;
  const tok = JSON.parse(o.body).message.token;
  if (tok.endsWith("7")) return new Response('{"error":{"status":"NOT_FOUND","details":[{"errorCode":"UNREGISTERED"}]}}', { status: 404 });
  return new Response("{}", { status: 200 });
};
let handler;
globalThis.Deno = { env: { get: (k) => ({ SUPABASE_URL: "x", SUPABASE_SERVICE_ROLE_KEY: "x", FCM_SERVICE_ACCOUNT: '{"project_id":"teste"}' })[k] }, serve: (h) => { handler = h; } };
await import(tmp);
const pedir = (jwt) => handler(new Request("http://x", { method: "POST", headers: { Authorization: "Bearer " + jwt }, body: JSON.stringify({ servico_id: S.id }) }));
const t0 = Date.now();
const r1 = await (await pedir("jwt-bom")).json();
const ms = Date.now() - t0;
const r2 = await (await pedir("jwt-bom")).json();
const r3 = await pedir("jwt-ruim");
const ok = (c, m) => { console.log((c ? "ok   " : "FALHOU ") + m); if (!c) process.exitCode = 1; };
ok(r1.total === N, `destinos: ${r1.total}`);
ok(r1.avisados === N - N / 10, `avisados ${r1.avisados} (1 em 10 com token morto)`);
ok(apagados && apagados.length === N / 10, `tokens mortos apagados de uma vez: ${apagados && apagados.length}`);
ok(maxVoo <= 50 && maxVoo >= 45, `no máximo 50 pedidos ao mesmo tempo (pico ${maxVoo})`);
ok(chamadas === N, `um pedido por celular (${chamadas})`);
ok(ms < 15000, `2.000 avisos em ${ms} ms`);
ok(r2.motivo === "já avisado", "segundo pedido do mesmo frete não avisa de novo");
ok(r3.status === 401, "sem login: 401");
