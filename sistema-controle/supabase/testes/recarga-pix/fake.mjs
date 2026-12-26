export const DB = { rec: null, mpCalls: 0, confirm: 0, colunaExiste: true };
export function createClient() {
  const q = (tab) => { const st = { tab, op: "select", f: [], or: null, upd: null };
    const o = {
      select() { return o; }, eq(k, v) { st.f.push([k, v]); return o; },
      or(s) { st.or = s; return o; }, update(u) { st.op = "update"; st.upd = u; return o; },
      maybeSingle() { const r = DB.rec; const ok = r && st.f.every(([k, v]) => String(r[k]) === String(v)); return Promise.resolve({ data: ok ? { ...r } : null }); },
      then(res) { // update ... select
        const r = DB.rec;
        if (st.op === "update") {
          if (st.upd.mp_consultado_em !== undefined && !DB.colunaExiste) return res({ data: null, error: { message: "column does not exist" } });
          let ok = r && st.f.every(([k, v]) => String(r[k]) === String(v));
          if (ok && st.or) { const lim = st.or.split("mp_consultado_em.lt.")[1]; ok = r.mp_consultado_em == null || r.mp_consultado_em < lim; }
          if (ok) Object.assign(r, st.upd);
          return res({ data: ok ? [{ id: r.id }] : [], error: null });
        }
        return res({ data: null });
      } };
    return o; };
  return { auth: { getUser: async () => ({ data: { user: { id: "u1" } } }) }, from: q,
           rpc: async (n) => { if (n === "_recarga_confirmar") { DB.confirm++; DB.rec.status = "pago"; } return { data: null }; } };
}
