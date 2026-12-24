# Teste de carga do Soltou, Pegou (só no banco ESPELHO)

Nunca rode isto contra a produção, o site ou o domínio. Os scripts só falam com um Postgres local.

## O que simula
Cada "pedido" é o que o PostgREST faz numa chamada do app: abre transação, troca o papel
(`anon` ou `authenticated`), põe o usuário em `request.jwt.claims` e chama a função RPC.
Intervalos contados em `src/app-template.html` e `android/` (24/12/2026):

| Perfil | Chamadas por minuto |
|---|---|
| Motoboy Disponível com o app aberto | 22,8 (avisos_novos 7,5 · comunicados 3 · disp_ping 2 + avisos_ping 2 do nativo · servicos_proximos 2 · minha_posicao ~3 · suporte 1,3 · estou_aqui 1 · meus_trabalhos 1) |
| Motoboy Disponível com o app minimizado (só o serviço nativo) | 4 (disp_ping 2 + avisos_ping 2) |
| Motoboy em frete com o app aberto | 34,8 (o de cima + rastreio_posicao 12 do nativo) |
| Quem soltou acompanhando o mapa | 18,8 (servico_mapa 6 + avisos 7,5 + ...) |
| Cliente na página de rastreio | 18 (rastreio_ver 12 + previsão 6) |
| Admin com o painel Operacional aberto | 26,8 (adm_motoboys 12 + ...) |

Mistura por motoboy online: 30% app aberto, 50% minimizado, 20% em frete; para cada frete,
quem soltou olha 50% do tempo e o cliente 30%; mais 2 admins com o painel aberto.
Média: **18,78 chamadas/min (0,31 por segundo) por motoboy online**.
`MIX=otimizado` usa os intervalos propostos no relatório (10,58 por minuto).

## Como rodar
```bash
# 1) Postgres de teste parecido com o Nano: 1 núcleo, shared_buffers 224 MB, 60 conexões, porta 5434
B=/usr/lib/postgresql/16/bin; D=/home/pgtest/nano_infra
mkdir -p $D && chown pgtest $D && chmod 700 $D
su pgtest -s /bin/bash -c "$B/initdb -D $D -U postgres --auth=trust -E UTF8"
cat >> $D/postgresql.conf <<'EOF'
port=5434
listen_addresses=''
unix_socket_directories='/tmp'
max_connections=60
shared_buffers=224MB
effective_cache_size=384MB
work_mem=2184kB
maintenance_work_mem=32MB
shared_preload_libraries='pg_stat_statements'
EOF
su pgtest -s /bin/bash -c "taskset -c 3 $B/pg_ctl -D $D -l $D/log.txt start"

# 2) esquema da produção (o montar.sh do espelho, apontando para a porta 5434)
cd /home/user/espelho && sed 's/-p 5433/-p ${PORTA:-5433}/g' montar.sh > /tmp/montar-porta.sh && chmod +x /tmp/montar-porta.sh
PORTA=5434 /tmp/montar-porta.sh nano
#    (opcional) aplicar as migrações novas por cima: 84 → 85 → 86 → 87

# 3) dados inventados (2.000 motoboys, 300 lojas, 50 mil fretes antigos, 200 abertos, 300 em andamento)
cd testes/carga
psql -h /tmp -p 5434 -U postgres -d nano -v nm=2000 -v nl=300 -v nab=200 -v nfr=300 -v nhist=50000 -v nav=200000 -v nmsg=100000 -f semear.sql

# 4) carga: N motoboys online, segundos, conexões (pool do PostgREST), porta, banco
./roda.sh 400 45 10 5434 nano
MIX=otimizado ./roda.sh 2000 45 10 5434 nano
```
`roda.sh` mostra a CPU gasta pelo Postgres de teste (em % de 1 núcleo), pedidos por segundo,
latência média e o atraso da fila (`schedule lag`: quando cresce, o banco não está dando conta).

## Diferença para a produção
- Produção: Nano da Supabase, CPU compartilhada ARM (aarch64), até 0,5 GB de RAM, disco em rede,
  e o PostgREST/Auth/Storage rodando na mesma máquina. Aqui: 1 núcleo x86 dedicado, disco local,
  sem PostgREST nem HTTP. Por isso cada chamada aqui custa ~3× menos (comparado com pg_stat_statements
  da produção) e o relatório divide a capacidade medida por ~5 (faixa 4 a 8).
- O stub `auth.uid()` do espelho foi trocado pelo igual ao da Supabase (com `nullif`), senão
  depois de um `disp_ping` na mesma conexão o usuário "some".
