#!/bin/sh
# testes/recarga-pix/rodar.sh — testa a regra "só pergunta ao Mercado Pago depois de 60 s e no máximo 1× a cada 30 s"
# da função recarga-pix SEM rede, SEM Deno e SEM banco: compila o index.ts com o tsc e troca o supabase-js e o fetch
# por imitações em memória (fake.mjs). Uso: sh sistema-controle/supabase/testes/recarga-pix/rodar.sh
set -e
AQUI=$(cd "$(dirname "$0")" && pwd); FN="$AQUI/../../functions/recarga-pix/index.ts"; T=$(mktemp -d)
cp "$AQUI/shim.d.ts" "$FN" "$T/"
(cd "$T" && npx --no-install tsc --strict --target es2022 --lib es2022,dom --module esnext --moduleResolution bundler --skipLibCheck --outDir out shim.d.ts index.ts)
sed 's#"npm:@supabase/supabase-js@2"#"./fake.mjs"#' "$T/out/index.js" > "$T/out/index.mjs"
cp "$AQUI/fake.mjs" "$AQUI/run.mjs" "$T/out/"
node "$T/out/run.mjs" | tee "$T/saida.txt"
grep -q "perguntas ao MP: 0 (esperado 0)" "$T/saida.txt" && grep -q "seguidas → perguntas ao MP: 1 (esperado 1)" "$T/saida.txt" \
  && grep -q "total: 2 (esperado 2)" "$T/saida.txt" && grep -q "ao mesmo tempo → perguntas: 1 (esperado 1)" "$T/saida.txt" \
  && grep -q "status: pago confirmar chamado: 1" "$T/saida.txt" && echo "recarga-pix: TODOS OK" || { echo "recarga-pix: FALHOU"; exit 1; }
