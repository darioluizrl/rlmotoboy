// aviso-frete · avisa no celular dos motoboys que saiu frete novo (Firebase Cloud Messaging)
//  POST { servico_id }  -> chamado pela página logo depois de soltar o frete (servico_soltar)
//  Só quem soltou o frete (ou um admin) pode pedir o aviso, e cada frete avisa uma vez só.
//  Manda mensagem só de dados: o app monta o aviso no canal "Novos serviços" e não repete
//  para quem já está com o Disponível ligado (esse já recebe pelo aviso de sempre).
//  A conta de serviço do Firebase fica só nos segredos do Supabase (FCM_SERVICE_ACCOUNT).
import { createClient } from "npm:@supabase/supabase-js@2";
import { GoogleAuth } from "npm:google-auth-library@9";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const res = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { ...CORS, "Content-Type": "application/json" } });
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return res(405, { erro: "Método não permitido" });
  const url = Deno.env.get("SUPABASE_URL")!;
  const adm = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false, autoRefreshToken: false } });

  const jwt = (req.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "");
  const { data: u } = await adm.auth.getUser(jwt);
  if (!u?.user) return res(401, { erro: "Entre de novo no sistema" });
  let b: Record<string, unknown>;
  try { b = await req.json(); } catch { return res(400, { erro: "Dados inválidos" }); }
  const sid = String(b.servico_id || "");
  if (!UUID.test(sid)) return res(400, { erro: "Frete inválido" });

  const { data: s } = await adm.from("servicos").select("id,numero,valor,km,criado_por,status,agendado_para").eq("id", sid).maybeSingle();
  if (!s) return res(404, { erro: "Frete não encontrado" });
  if (s.criado_por !== u.user.id) {
    const { data: m } = await adm.from("membros").select("papel,ativo").eq("user_id", u.user.id).maybeSingle();
    if (!m?.ativo || !["dono", "admin"].includes(m.papel)) return res(403, { erro: "Sem permissão" });
  }
  if (s.status !== "aberto") return res(200, { avisados: 0, motivo: "frete não está aberto" });

  const conta = Deno.env.get("FCM_SERVICE_ACCOUNT") || "";
  if (!conta) return res(200, { avisados: 0, motivo: "aviso por push ainda não foi ligado" });

  const { data: primeira } = await adm.rpc("_push_marcar", { p_servico: sid });
  if (!primeira) return res(200, { avisados: 0, motivo: "já avisado" });

  const { data: alvos } = await adm.rpc("_push_destinos", { p_servico: sid });
  const tokens = [...new Set(((alvos as { token: string }[]) || []).map((a) => a.token))];
  if (!tokens.length) return res(200, { avisados: 0 });

  let sa: { project_id: string };
  try { sa = JSON.parse(conta); } catch { return res(500, { erro: "Segredo FCM_SERVICE_ACCOUNT inválido" }); }
  const auth = new GoogleAuth({ credentials: sa, scopes: ["https://www.googleapis.com/auth/firebase.messaging"] });
  const acesso = (await (await auth.getClient()).getAccessToken()).token;
  if (!acesso) return res(500, { erro: "Não consegui falar com o Firebase" });

  const valor = Number(s.valor || 0).toLocaleString("pt-BR", { style: "currency", currency: "BRL" });
  const km = s.km ? ` · ${Number(s.km).toLocaleString("pt-BR", { maximumFractionDigits: 1 })} km` : "";
  const quando = s.agendado_para ? " (agendado)" : "";
  const dados = {
    tipo: "frete_novo",
    servico_id: String(s.id),
    titulo: `🛵 Frete novo #${s.numero}${quando}`,
    texto: `${valor}${km}. Abra o app e ligue o Disponível para mandar sua proposta.`,
  };

  let ok = 0, apagados = 0;
  const envio = `https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`;
  for (let i = 0; i < tokens.length; i += 20) {
    await Promise.all(tokens.slice(i, i + 20).map(async (token) => {
      const r = await fetch(envio, {
        method: "POST",
        headers: { Authorization: `Bearer ${acesso}`, "Content-Type": "application/json" },
        body: JSON.stringify({ message: { token, data: dados, android: { priority: "high", ttl: "900s" } } }),
      }).catch(() => null);
      if (r?.ok) { ok++; return; }
      const txt = r ? await r.text().catch(() => "") : "";
      // celular desinstalou o app ou o token venceu: tira da lista
      if (r && (r.status === 404 || txt.includes("UNREGISTERED"))) {
        await adm.from("push_tokens").delete().eq("token", token); apagados++;
      }
    }));
  }
  return res(200, { avisados: ok, removidos: apagados, total: tokens.length });
});
