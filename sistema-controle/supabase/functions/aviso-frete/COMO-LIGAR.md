# Aviso de frete novo (push) — como ligar

Hoje o motoboy só fica sabendo de um frete se estiver com o app aberto ou com o
"Disponível" ligado. Esta mudança manda um aviso no celular de todos os motoboys
aprovados (veículo compatível) assim que o frete é solto, mesmo com o Disponível desligado.

Nada disso funciona sozinho: cada passo abaixo precisa ser feito, nesta ordem.

1. **Firebase** (console do Firebase, conta Google da RL)
   - Criar um projeto (ex.: "soltou-pegou"). O plano gratuito (Spark) basta para o Cloud Messaging.
   - Adicionar um app Android com o pacote **br.com.soltoupegou** e baixar o `google-services.json`.
   - Em Configurações do projeto > Contas de serviço, gerar uma chave privada (arquivo JSON).
2. **GitHub** (Settings > Secrets and variables > Actions)
   - Criar o segredo `GOOGLE_SERVICES_JSON` com o conteúdo inteiro do `google-services.json`.
3. **Supabase** (projeto rl-motoboy-teste)
   - Rodar `sistema-controle/supabase/100-aviso-frete-push.sql` no SQL Editor (depois de 88–99, que já estão no banco).
   - Criar o segredo `FCM_SERVICE_ACCOUNT` (Edge Functions > Secrets) com o conteúdo inteiro do JSON da conta de serviço.
   - Publicar a função `aviso-frete` (pasta desta nota).
4. **Juntar esta branch na main** — o GitHub gera o APK novo e publica em download/.
5. **Pedir aos motoboys para atualizar o app** e entrar uma vez (o celular se cadastra sozinho para o aviso).

Sem o passo 1/2 o APK sai igual ao de hoje. Sem o passo 3 a página só ignora o aviso
(nenhum erro aparece para quem solta o frete).

Como testar: com um motoboy de teste aprovado, Disponível desligado e app fechado,
soltar um frete com outra conta. O aviso "🛵 Frete novo #N" deve tocar no celular dele.
A resposta da função mostra quantos foram avisados (`avisados`).

Em Configurações > Raio de busca, "Quem recebe os fretes" escolhe entre mandar o aviso para
todos da categoria (padrão) ou só para quem está com o Disponível ligado (sem push, como antes).

Limites para muitos motoboys (100):
- Se o "todos até X km" (distribuicao.raio_todos_km) estiver preenchido, o aviso vai só para quem tem a
  última posição conhecida até X km da retirada. Vazio = país inteiro, igual à lista.
- No máximo distribuicao.push_max avisos por frete (padrão 3000), os mais perto primeiro.
- A função manda 50 avisos ao mesmo tempo e para depois de 100 s (o resto aparece em "nao_enviados").

Testes (banco espelho local): `testes/push.sql` (2.000 motoboys de mentira) e
`node --experimental-strip-types sistema-controle/supabase/testes/push-funcao.mjs` (envio em lotes, sem rede).
