#!/bin/bash
# roda testes/fluxo.sql num espelho novo. Uso: testes/fluxo.sh [atual|86|pilha] [continuar]
#   atual = só a produção de hoje (mostra as falhas) · 86 = produção + 86 · pilha = produção + 84 + 85 + 86 (pastas dos colegas)
set -e
AQUI=$(cd "$(dirname "$0")/.." && pwd)
DB=${DB:-espelho_fluxo}
(cd /home/user/espelho && ./montar.sh $DB >/dev/null 2>&1)
P="psql -h /tmp -p 5433 -U postgres -d $DB -q -v ON_ERROR_STOP=1"
case "${1:-86}" in
  pilha) $P -f /home/claude/wt/seguranca/sistema-controle/supabase/84-seguranca.sql >/dev/null 2>&1
         $P -f /home/claude/wt/banco/sistema-controle/supabase/85-desempenho.sql >/dev/null 2>&1
         $P -f $AQUI/86-fluxo.sql >/dev/null 2>&1 ;;
  86)    $P -f $AQUI/86-fluxo.sql >/dev/null 2>&1 ;;
esac
cd $AQUI/testes
PGOPTIONS="-c tst.continuar=$([ "$2" = continuar ] && echo on || echo off)" $P -f fluxo.sql 2>&1 | grep -E "FALHOU|ERROR|verificações|TUDO" || true
