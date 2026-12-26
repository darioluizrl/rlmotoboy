// testes/admin-mapa.mjs — o mapa do Operacional montado só com as atualizações "desde" (adm_motoboys_v2) fica IGUAL
// ao mapa montado com a lista inteira. Usa as funções do navegador (mmDeLinha, mmBuscarMotoboys de src/app-template.html)
// com um "sbc" falso que chama o banco ESPELHO local por psql como o dono. Mexe nos dados do banco: use um banco SEU.
// Uso: DB=adm_esc PORTA=5434 node testes/admin-mapa.mjs     (sai 1 se divergir)
import fs from 'node:fs';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const DB = process.env.DB || 'adm_esc', PORTA = process.env.PORTA || '5434';
if (PORTA === '5435') { console.error('a porta 5435 é do teste de carga'); process.exit(2); }
const src = fs.readFileSync(path.join(ROOT, 'src/app-template.html'), 'utf8');
const trecho = re => { const m = src.match(re); const i = m.index; const f = src.slice(i + 1).search(/\n(?:function |const |let |async function |\/\*|document\.)/); return src.slice(i, i + 1 + f); };
const psql = sql => execFileSync('psql', ['-h', '/tmp', '-p', PORTA, '-U', 'postgres', '-d', DB, '-X', '-At', '-c', sql], { maxBuffer: 256 << 20 }).toString().trim();
const dono = psql(`select user_id from public.membros where papel = 'dono'`);
const chamadas = [];
const sbc = { async rpc(nome, a) {
  const args = Object.entries(a || {}).map(([k, v]) => `${k} => ${v == null ? 'null' : Array.isArray(v) ? `array[${v.map(x => `'${x}'`).join(',')}]::uuid[]` : `'${v}'`}`).join(', ');
  const q = `select set_config('request.jwt.claims', '{"sub":"${dono}","role":"authenticated"}', false); set role authenticated; select public.${nome}(${args})::text;`;
  const out = psql(q).split('\n').pop(); chamadas.push([nome, out.length]); return { data: JSON.parse(out), error: null };
} };
const MM = {};
const f = new Function('sbc', 'MM', [trecho(/const MM_SC=/), trecho(/function mmDeLinha\(/), trecho(/async function mmBuscarMotoboys\(/)].join('\n') + '\nreturn {mmBuscarMotoboys};')(sbc, MM);
const foto = () => JSON.stringify([...MM.byId.values()].map(x => [x.user_id, x.lat, x.lon, x.atualizado_em, x.situacao, x.servico_numero ?? null, x.servico_id ?? null, x.rastreio_ver ?? null, x.nome, x.veiculo, x.placa, x.telefone]).sort());
const espera = ms => new Promise(r => setTimeout(r, ms));

psql(`update public.perfis set disponivel = abs(hashtext('d' || user_id::text)) % 10 < 6 where recebe`);
psql(`update public.localizacoes set atualizado_em = case when abs(hashtext(user_id::text)) % 20 = 0 then now() - interval '30 minutes' else now() - random() * interval '60 seconds' end`);
await f.mmBuscarMotoboys();                                  // lista inteira
const n0 = MM.byId.size;
// o mundo muda: 300 andam, 1 frete termina (vira livre), 1 motoboy sai, 1 motoboy que estava parado volta
await espera(1100);
psql(`update public.localizacoes set lat = lat + 0.001, atualizado_em = now() where user_id in (select user_id from public.localizacoes order by user_id limit 300)`);
const fim = psql(`select id from public.servicos where status = 'em_andamento' order by id limit 1`);
psql(`update public.servicos set status = 'concluido', concluido_em = now(), atualizado_em = now() where id = '${fim}'`);
psql(`update public.perfis set disponivel = false, disponivel_em = now() where user_id = (select l.user_id from public.localizacoes l join public.perfis p using (user_id) where p.disponivel and l.atualizado_em > now() - interval '5 minutes' and not exists (select 1 from public.servicos s where s.pego_por = p.user_id and s.status in ('aceito','em_andamento')) order by l.user_id desc limit 1)`);
psql(`update public.perfis set disponivel = abs(hashtext('d' || user_id::text)) % 10 < 6 where recebe`);
psql(`update public.localizacoes set atualizado_em = now() where user_id = (select l.user_id from public.localizacoes l join public.perfis p using (user_id) where p.disponivel and p.recebe and p.status = 'aprovado' and l.atualizado_em < now() - interval '20 minutes' limit 1)`);
await f.mmBuscarMotoboys();                                  // só o que mudou (+ pedido dos que ele não conhecia)
const porDelta = foto(), nDelta = MM.byId.size, bytesDelta = chamadas.slice(1).reduce((a, c) => a + c[1], 0);
MM.cheiaEm = 0; await f.mmBuscarMotoboys();                  // força a lista inteira de novo
const porCheia = foto();
const ok = porDelta === porCheia;
console.log(`motoboys no mapa: ${n0} → ${nDelta}; resposta inteira ${chamadas[0][1]} bytes, atualização "desde" ${bytesDelta} bytes (${chamadas.length - 2} chamadas)`);
console.log(ok ? 'mapa por atualizações = mapa pela lista inteira: IGUAL' : 'DIFERENTE');
process.exit(ok ? 0 : 1);
