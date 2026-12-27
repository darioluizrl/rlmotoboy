// entrega-foto · cópia do que está publicado na nuvem (versão 1, verify_jwt = false).
//  Trazido para o repositório na revisão de segurança de 24/12/2026: o código só existia na nuvem.
//  Roda sem login (a página pública de rastreio do cliente usa), mas só devolve a foto para quem
//  tem os DOIS códigos do link do cliente (ver + tok da parada, 32 letras/números cada).
import { createClient } from "jsr:@supabase/supabase-js@2";

// Devolve um link temporário (5 min) da foto do comprovante, só para quem tem o código da parada.
const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const res = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return res(405, { erro: "método" });
  try {
    const { ver, tok } = await req.json();
    if (!/^[a-f0-9]{32}$/.test(String(ver || "")) || !/^[a-f0-9]{32}$/.test(String(tok || ""))) return res(400, { erro: "link inválido" });
    const adm = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
    const { data: caminho } = await adm.rpc("rastreio_cliente_foto", { p_ver: ver, p_tok: tok });
    if (!caminho) return res(404, { erro: "sem foto" });
    const { data, error } = await adm.storage.from("entregas").createSignedUrl(String(caminho), 300);
    if (error || !data?.signedUrl) return res(404, { erro: "sem foto" });
    return res(200, { url: data.signedUrl });
  } catch (_e) {
    return res(400, { erro: "pedido inválido" });
  }
});
