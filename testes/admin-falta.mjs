// testes/admin-falta.mjs — confere, cadastro por cadastro, que o "o que falta" e o "tipo" calculados no banco
// (_cad_falta / _cad_tipo_tem da migração 89, usados por adm_cadastros) dão o MESMO que as funções do navegador
// (cadFaltando / cadTipoTem de src/app-template.html). Só no banco ESPELHO (psql local), nunca na produção.
// Uso: DB=adm_esc PORTA=5434 node testes/admin-falta.mjs        (sai 1 se alguma linha divergir)
import fs from 'node:fs';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const DB = process.env.DB || 'adm_esc', PORTA = process.env.PORTA || '5434';
if (PORTA === '5435') { console.error('a porta 5435 é do teste de carga: use o seu banco na 5434'); process.exit(2); }
const src = fs.readFileSync(path.join(ROOT, 'src/app-template.html'), 'utf8');

// pega as funções do navegador pelo nome (até a próxima linha que começa uma declaração no topo)
function trecho(re) {
  const m = src.match(re); if (!m) throw new Error('não achei ' + re);
  const i = m.index; const fim = src.slice(i + 1).search(/\n(?:function |const |let |async function |\/\*)/);
  return src.slice(i, fim < 0 ? undefined : i + 1 + fim);
}
const codigo = [
  trecho(/const ptRecebe = /), trecho(/const ptEnvia  = /), trecho(/const cadEhMoto = /),
  trecho(/function cadTipoTem\(/), trecho(/function cadDocsNecessarios\(/), trecho(/function cadDocsIndexar\(/), trecho(/function cadFaltando\(/),
].join('\n');
const CAD = {};
const navegador = new Function('CAD', codigo + '\nreturn {cadFaltando, cadTipoTem};')(CAD);

const sql = `select json_agg(x) from (
  select p.user_id, p.nome, p.tipo, p.pessoa, p.documento, p.telefone, p.cidade, p.veiculo, p.placa, p.modelo, p.cnh_validade,
         p.pix_chave, p.pix_nome, p.pix_banco, p.envia, p.recebe, p.equipe,
         coalesce((select json_agg(d.tipo) from public.documentos d where d.user_id = p.user_id), '[]') docs,
         public._cad_falta(p.recebe, p.envia, p.pessoa, p.equipe, p.nome, p.documento, p.telefone, p.cidade, p.veiculo, p.placa, p.modelo,
                           p.cnh_validade, p.pix_chave, p.pix_nome, p.pix_banco, (select array_agg(distinct d.tipo) from public.documentos d where d.user_id = p.user_id)) falta_banco,
         (select json_object_agg(t, public._cad_tipo_tem(t, p.recebe, p.envia, p.pessoa, p.equipe, p.veiculo))
            from unnest(array['', 'motoboy', 'motorista', 'empresa', 'pessoa', 'ambos', 'equipe']) t) tipos_banco
  from public.perfis p) x`;
const saida = execFileSync('psql', ['-h', '/tmp', '-p', PORTA, '-U', 'postgres', '-d', DB, '-X', '-At', '-c', sql], { maxBuffer: 512 << 20 }).toString();
const linhas = JSON.parse(saida || '[]') || [];
let ruins = 0, nFalta = 0;
for (const p of linhas) {
  CAD.docs = p.docs.map(t => ({ user_id: p.user_id, tipo: t })); CAD.docsPor = null;
  const js = navegador.cadFaltando({ ...p, falta: undefined });
  if (js.length) nFalta++;
  const igual = JSON.stringify(js) === JSON.stringify(p.falta_banco || []);
  const tiposOk = Object.entries(p.tipos_banco).every(([k, v]) => navegador.cadTipoTem(p, k) === v);
  if (!igual || !tiposOk) { if (ruins++ < 5) console.log('DIFERENTE', p.user_id, { navegador: js, banco: p.falta_banco, tiposOk }); }
}
console.log(`${linhas.length} cadastros conferidos (${nFalta} com algo faltando): ${ruins ? ruins + ' DIFERENTES' : 'todos iguais ao navegador'}`);
process.exit(ruins || !linhas.length ? 1 : 0);
