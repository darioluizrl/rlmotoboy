#!/bin/bash
# Simula N motoboys online contra um Postgres ESPELHO (nunca a produção).
# Uso: ./roda.sh N [segundos] [clientes] [porta] [banco] [nucleo]
#   Mistura por motoboy online (chamadas/min, contadas no src/app-template.html e no android/):
#   30% com o app aberto, 50% com o app minimizado (só o serviço nativo), 20% em frete
#   (+ quem soltou acompanhando 50% do tempo e o cliente no rastreio 30% do tempo) + 2 admins com o painel aberto.
set -e
N=${1:?N}; T=${2:-60}; C=${3:-10}; PORT=${4:-5434}; DB=${5:-nano}; CORE=${6:-3}
cd "$(dirname "$0")"
NFR=$(( N / 5 )); [ $NFR -lt 1 ] && NFR=1; [ $NFR -gt 300 ] && NFR=300
P="psql -h /tmp -p $PORT -U postgres -d $DB -qAt"
$P -v non=$N -f cenario.sql >/dev/null
$P -c "select pg_stat_statements_reset()" >/dev/null 2>&1 || true
# taxa (pedidos por segundo) = N * 18,78 / 60  (ver infra.md); pesos = chamadas/min x 100
if [ "${MIX:-atual}" = "otimizado" ]; then
  # intervalos propostos no infra.md (avisos 20 s, comunicados 60 s, nativo pausado com o app na frente, rastreio 10 s, cliente 10 s)
  RATE=$(python3 -c "print(round($N*10.58/60,2))")
  W="-f pgb/m_disp.sql@100 -f pgb/m_avping.sql@100 -f pgb/m_avnovos.sql@180 -f pgb/m_prox.sql@100 -f pgb/m_pos.sql@150 -f pgb/m_com.sql@60 -f pgb/m_estou.sql@60 -f pgb/m_trab.sql@50 -f pgb/m_sup.sql@30 -f pgb/f_rast.sql@120 -f pgb/s_mapa.sql@60 -f pgb/c_ver.sql@36 -f pgb/c_prev.sql@12"
else
RATE=$(python3 -c "print(round($N*18.78/60,2))")
W="-f pgb/m_disp.sql@200 -f pgb/m_avping.sql@200 -f pgb/m_avnovos.sql@450 -f pgb/m_prox.sql@100 -f pgb/m_pos.sql@150 -f pgb/m_com.sql@180 -f pgb/m_estou.sql@60 -f pgb/m_trab.sql@50 -f pgb/m_sup.sql@80 -f pgb/f_rast.sql@240 -f pgb/s_mapa.sql@60 -f pgb/c_ver.sql@72 -f pgb/c_prev.sql@36"
fi
# CPU gasta pelo Postgres de teste (postmaster + processos filhos já encerrados + vivos), em segundos de CPU
PM=$(head -1 "$($P -c 'show data_directory')/postmaster.pid")
HZ=$(getconf CLK_TCK)
cpu(){ local s=0; for pid in $PM $(pgrep -P $PM); do s=$((s + $(awk '{print $14+$15+$16+$17}' /proc/$pid/stat 2>/dev/null || echo 0))); done; echo $s $(date +%s.%N); }
read b0 t0 < <(cpu)
taskset -c 0-2 pgbench -h /tmp -p $PORT -U postgres -n -T $T -c 2 -j 1 -R 0.47 -D non=$N -D nfr=$NFR -f pgb/a_motos.sql@24 -f pgb/a_cadm.sql@4 $DB > /tmp/carga_adm_$N.txt 2>&1 &
taskset -c 0-2 pgbench -h /tmp -p $PORT -U postgres -n -T $T -c $C -j 2 -R $RATE -L 1000 -D non=$N -D nfr=$NFR $W $DB > /tmp/carga_$N.txt 2>&1
wait
read b1 t1 < <(cpu)
UTIL=$(python3 -c "print(round(100*($b1-$b0)/$HZ/($t1-$t0),1))")
echo "MIX=${MIX:-atual} N=$N alvo=${RATE}/s clientes=$C duracao=${T}s cpu_postgres=${UTIL}%_de_1_nucleo"
grep -E "^(number of transactions actually processed|number of failed|latency average|latency stddev|rate limit schedule lag|number of transactions (skipped|above)|tps)" /tmp/carga_$N.txt
echo "-- admin:"; grep -E "^(latency average|tps)" /tmp/carga_adm_$N.txt
echo "-- por script (latência média ms):"
awk '/^SQL script/{split($4,a,"/"); n=a[2]; sub(".sql","",n)} /^ - latency average/{printf "%s=%s ", n, $5}' /tmp/carga_$N.txt; echo
