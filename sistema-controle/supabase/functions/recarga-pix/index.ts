// recarga-pix · recarga de créditos por PIX (Mercado Pago)
//  acao "criar"  { valor }  -> cria o PIX (mínimo R$ 10) e devolve QR Code e copia-e-cola
//  acao "status" { id }     -> diz se já foi pago. Lê a tabela recargas_pix (quem confirma é o mp-webhook).
//                              Só pergunta ao Mercado Pago (segunda chance, se o aviso atrasar) quando a recarga
//                              está pendente há mais de 60 s E a última pergunta tem mais de 30 s (mp_consultado_em,
//                              migração 91). A confirmação e o crédito continuam no _recarga_confirmar, iguais.
//  O token do Mercado Pago fica só nos segredos do Supabase (MP_ACCESS_TOKEN).
import { createClient } from "npm:@supabase/supabase-js@2";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const res = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { ...CORS, "Content-Type": "application/json" } });
const MP = "https://api.mercadopago.com/v1/payments";
const MP_ESPERA_MS = 60_000;     // recarga pendente há menos de 60 s: nem pergunta (o webhook costuma chegar antes)
const MP_INTERVALO_MS = 30_000;  // no máximo 1 pergunta ao Mercado Pago a cada 30 s por recarga

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return res(405, { erro: "Método não permitido" });
  const url = Deno.env.get("SUPABASE_URL")!;
  const adm = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false, autoRefreshToken: false } });
  const tok = Deno.env.get("MP_ACCESS_TOKEN") || "";

  const jwt = (req.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "");
  const { data: u } = await adm.auth.getUser(jwt);
  if (!u?.user) return res(401, { erro: "Entre de novo no sistema" });
  let b: Record<string, unknown>;
  try { b = await req.json(); } catch { return res(400, { erro: "Dados inválidos" }); }

  if (b.acao === "status") {
    const { data: r } = await adm.from("recargas_pix").select("id,status,creditos,valor,mp_id,criado_em")
      .eq("id", String(b.id || "")).eq("user_id", u.user.id).maybeSingle();
    if (!r) return res(404, { erro: "Recarga não encontrada" });
    if (r.status === "pendente" && tok && r.mp_id && Date.now() - Date.parse(String(r.criado_em)) > MP_ESPERA_MS) {
      // "pega a vez" de perguntar: só uma chamada a cada 30 s por recarga, mesmo com várias abas/pedidos ao mesmo tempo
      // (o UPDATE com a condição na hora é atômico: se outra chamada acabou de perguntar, este não atualiza nada)
      const agora = new Date();
      const limite = new Date(agora.getTime() - MP_INTERVALO_MS).toISOString();
      const { data: vez, error: ev } = await adm.from("recargas_pix").update({ mp_consultado_em: agora.toISOString() })
        .eq("id", r.id).eq("status", "pendente").or(`mp_consultado_em.is.null,mp_consultado_em.lt.${limite}`).select("id");
      // sem a migração 91 (coluna não existe) o UPDATE dá erro: pergunta como antes (o app só chama 1×/min)
      const perguntar = ev ? true : (vez?.length ?? 0) > 0;
      if (perguntar) {
        const p = await fetch(`${MP}/${r.mp_id}`, { headers: { Authorization: `Bearer ${tok}` } }).then((x) => x.json()).catch(() => null);
        if (p?.status === "approved") { await adm.rpc("_recarga_confirmar", { p_recarga: r.id, p_mp_id: String(p.id), p_valor: Number(p.transaction_amount) }); r.status = "pago"; }
        else if (p && ["cancelled", "rejected", "expired"].includes(p.status)) { await adm.from("recargas_pix").update({ status: "expirado" }).eq("id", r.id).eq("status", "pendente"); r.status = "expirado"; }
      }
    }
    return res(200, { status: r.status, creditos: r.creditos, valor: r.valor });
  }

  // criar
  if (!tok) return res(503, { erro: "A recarga automática ainda não foi ligada. Fale com o Soltou, Pegou para recarregar." });
  const valor = Math.round(Number(b.valor) * 100) / 100;
  if (!(valor >= 10)) return res(400, { erro: "A recarga mínima é de R$ 10,00" });
  if (valor > 2000) return res(400, { erro: "Valor muito alto. Para recargas acima de R$ 2.000 fale com o Soltou, Pegou." });
  const { data: perfil } = await adm.from("perfis").select("status,nome").eq("user_id", u.user.id).maybeSingle();
  if (!perfil || perfil.status !== "aprovado") return res(403, { erro: "Seu cadastro precisa estar aprovado para recarregar" });
  // limite contra abuso: no máximo 5 PIX gerados por pessoa a cada 30 minutos
  const desde = new Date(Date.now() - 30 * 60e3).toISOString();
  const { count: recentes } = await adm.from("recargas_pix").select("id", { count: "exact", head: true }).eq("user_id", u.user.id).gte("criado_em", desde);
  if ((recentes || 0) >= 5) return res(429, { erro: "Você gerou muitos PIX agora. Pague um dos que já gerou ou espere alguns minutos." });
  const { data: cfg } = await adm.rpc("_cred_cfg");
  const creditos = Math.round(valor / Number(cfg?.valor_credito || 0.75) * 100) / 100;

  const { data: rec, error: e1 } = await adm.from("recargas_pix").insert({ user_id: u.user.id, valor, creditos, expira_em: new Date(Date.now() + 30 * 60e3).toISOString() }).select().single();
  if (e1 || !rec) return res(500, { erro: "Não consegui iniciar a recarga" });
  const email = String(u.user.email || "");
  const pagador = email && !email.endsWith("@equipe.soltoupegou.com.br") ? email : `cliente+${u.user.id.slice(0, 8)}@soltoupegou.com.br`;
  const r = await fetch(MP, {
    method: "POST",
    headers: { Authorization: `Bearer ${tok}`, "Content-Type": "application/json", "X-Idempotency-Key": rec.id },
    body: JSON.stringify({
      transaction_amount: valor, payment_method_id: "pix",
      description: `Créditos Soltou, Pegou (${creditos} créditos)`,
      external_reference: rec.id,
      notification_url: `${url}/functions/v1/mp-webhook`,
      date_of_expiration: new Date(Date.now() + 30 * 60e3).toISOString().replace("Z", "+00:00"),
      payer: { email: pagador, first_name: String(perfil.nome || "Cliente").split(" ")[0] },
    }),
  });
  const p = await r.json().catch(() => ({}));
  const td = p?.point_of_interaction?.transaction_data;
  if (!r.ok || !td?.qr_code) {
    await adm.from("recargas_pix").update({ status: "erro" }).eq("id", rec.id);
    return res(502, { erro: "O Mercado Pago não gerou o PIX agora. Tente de novo em instantes." });
  }
  await adm.from("recargas_pix").update({ mp_id: String(p.id), qr: td.qr_code }).eq("id", rec.id);
  return res(200, { id: rec.id, valor, creditos, qr: td.qr_code, qr_img: td.qr_code_base64, expira_em: rec.expira_em });
});
