// equipe-criar · só o DONO usa.
//  acao "criar": cria a conta (nome, telefone, e-mail, senha inicial) e já libera o perfil na equipe.
//  acao "meu_email": quem foi criado só com telefone cadastra o próprio e-mail (qualquer usuário logado, só uma vez).
//  acao "senha": define uma nova senha provisória para alguém da equipe (admin/funcionário/orçamento).
//  Nos dois casos a pessoa é obrigada a trocar a senha no próximo login (user_metadata.trocar_senha).
//  A chave de serviço só existe aqui no servidor (variável SUPABASE_SERVICE_ROLE_KEY do Supabase).
import { createClient } from "npm:@supabase/supabase-js@2";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const res = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { ...CORS, "Content-Type": "application/json" } });
const PAPEIS = ["admin", "funcionario", "orcamento"];
const EQ_DOM = "equipe.soltoupegou.com.br"; // e-mail provisório de quem foi criado só com telefone
const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return res(405, { erro: "Método não permitido" });

  const adm = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  // quem está chamando precisa ser o dono ativo
  const jwt = (req.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "");
  const { data: u } = await adm.auth.getUser(jwt);
  if (!u?.user) return res(401, { erro: "Entre de novo no sistema" });
  let b: Record<string, string>;
  try { b = await req.json(); } catch { return res(400, { erro: "Dados inválidos" }); }
  const acao = b.acao || "criar";

  // quem foi criado só com telefone cadastra o próprio e-mail no primeiro acesso
  if (acao === "meu_email") {
    const atual = String(u.user.email || "");
    if (!atual.endsWith("@" + EQ_DOM)) return res(400, { erro: "Seu e-mail já está cadastrado. Para trocar, fale com o dono." });
    // só vale para contas criadas pelo dono (estão na equipe com esse e-mail provisório)
    const { data: mb } = await adm.from("membros").select("papel,email").eq("user_id", u.user.id).maybeSingle();
    if (!mb || !PAPEIS.includes(mb.papel) || String(mb.email || "").toLowerCase() !== atual.toLowerCase()) return res(403, { erro: "Só para contas da equipe criadas pelo dono." });
    let email = String(b.email || "").trim().toLowerCase();
    if (!EMAIL_RE.test(email) || email.endsWith("@" + EQ_DOM)) return res(400, { erro: "Digite um e-mail válido" });
    const meta = { ...(u.user.user_metadata || {}), sem_email: false };
    const { error } = await adm.auth.admin.updateUserById(u.user.id, { email, email_confirm: true, user_metadata: meta });
    if (error) return res(400, { erro: traduz(error.message) });
    await adm.from("membros").update({ email }).eq("user_id", u.user.id);
    return res(200, { ok: true });
  }

  const { data: me } = await adm.from("membros").select("papel,ativo").eq("user_id", u.user.id).maybeSingle();
  if (!me || me.papel !== "dono" || !me.ativo) return res(403, { erro: "Só o dono pode fazer isso" });
  const senha = String(b.senha || "");
  if (senha.length < 8) return res(400, { erro: "A senha inicial precisa ter pelo menos 8 caracteres" });

  if (acao === "senha") {
    const uid = String(b.user_id || "");
    const { data: alvo } = await adm.from("membros").select("papel").eq("user_id", uid).maybeSingle();
    if (!alvo || !PAPEIS.includes(alvo.papel)) return res(400, { erro: "Só dá para trocar a senha de alguém da equipe" });
    const { data: atual } = await adm.auth.admin.getUserById(uid);
    const meta = { ...(atual?.user?.user_metadata || {}), trocar_senha: true };
    const { error } = await adm.auth.admin.updateUserById(uid, { password: senha, user_metadata: meta });
    if (error) return res(400, { erro: traduz(error.message) });
    return res(200, { ok: true });
  }

  const nome = String(b.nome || "").trim();
  const telefone = String(b.telefone || "").replace(/\D/g, "");
  let email = String(b.email || "").trim().toLowerCase();
  const papel = String(b.papel || "");
  if (nome.length < 2) return res(400, { erro: "Digite o nome" });
  if (telefone.length < 10 || telefone.length > 13) return res(400, { erro: "Digite o telefone com DDD" });
  const semEmail = !email;
  if (semEmail) email = telefone.replace(/^55(?=\d{10,11}$)/, "") + "@" + EQ_DOM;
  else if (!EMAIL_RE.test(email)) return res(400, { erro: "Digite um e-mail válido" });
  if (!PAPEIS.includes(papel)) return res(400, { erro: "Perfil inválido" });

  const { data: novo, error } = await adm.auth.admin.createUser({
    email, password: senha, email_confirm: true,
    user_metadata: { nome, telefone, trocar_senha: true, sem_email: semEmail },
  });
  if (error || !novo?.user) return res(400, { erro: traduz(error?.message || "Não consegui criar a conta") });

  const { error: e2 } = await adm.from("membros").insert({
    user_id: novo.user.id, email, papel, ativo: true, nome, telefone,
  });
  if (e2) { await adm.auth.admin.deleteUser(novo.user.id); return res(400, { erro: "Não consegui liberar o perfil: " + e2.message }); }
  return res(200, { ok: true, user_id: novo.user.id, login: semEmail ? telefone.replace(/^55(?=\d{10,11}$)/, "") : email, sem_email: semEmail });
});

function traduz(m: string) {
  if (/already (been )?registered|already exists/i.test(m)) return "Esse e-mail (ou telefone) já tem acesso no sistema.";
  if (/pwned|leaked|compromised/i.test(m)) return "Essa senha aparece em vazamentos conhecidos. Escolha outra.";
  if (/weak|password/i.test(m)) return "Senha fraca. Use pelo menos 8 caracteres, misturando letras e números.";
  return m;
}
