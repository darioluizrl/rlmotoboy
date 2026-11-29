// mp-webhook · aviso do Mercado Pago de que um pagamento mudou.
//  Não confia no que chega: busca o pagamento direto no Mercado Pago com o token e só
//  lança os créditos se estiver "approved" e bater com a recarga (external_reference).
import { createClient } from "npm:@supabase/supabase-js@2";

Deno.serve(async (req) => {
  const ok = () => new Response("ok", { status: 200 });
  try {
    const tok = Deno.env.get("MP_ACCESS_TOKEN") || "";
    if (!tok) return ok();
    const u = new URL(req.url);
    let id = u.searchParams.get("data.id") || u.searchParams.get("id") || "";
    let tipo = u.searchParams.get("type") || u.searchParams.get("topic") || "";
    if (req.method === "POST") {
      const b = await req.json().catch(() => ({}));
      id = String(b?.data?.id || id || "");
      tipo = String(b?.type || b?.topic || tipo || "");
    }
    if (!id || (tipo && !tipo.includes("payment"))) return ok();
    const p = await fetch(`https://api.mercadopago.com/v1/payments/${encodeURIComponent(id)}`, { headers: { Authorization: `Bearer ${tok}` } }).then((x) => x.json());
    if (p?.status !== "approved" || !p.external_reference) return ok();
    const adm = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
    await adm.rpc("_recarga_confirmar", { p_recarga: p.external_reference, p_mp_id: String(p.id), p_valor: Number(p.transaction_amount) });
  } catch (_e) { /* responde 200 mesmo assim; o Mercado Pago tenta de novo e a tela também confere */ }
  return ok();
});
