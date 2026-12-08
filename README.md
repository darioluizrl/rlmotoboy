# rlmotoboy

- `index.html` — página RL Motoboy Fretes
- [`sistema-controle/`](sistema-controle/) — sistema de controle logístico (online e programa para Windows)

### ⬇ [Baixar o programa RL Motoboy para Windows](https://github.com/darioluizrl/rlmotoboy/releases/latest/download/RL-Motoboy-Windows.zip)

### 🌐 [Abrir o sistema web (login com e-mail e senha)](https://darioluizrl.github.io/rlmotoboy/app/)

## Como editar o sistema (app / sistema-controle / megaentregas)

`app/index.html`, `sistema-controle/index.html` e `megaentregas/index.html` são **gerados
automaticamente** a partir de um único arquivo fonte — eles não devem ser editados direto
(cada um começa com um comentário avisando isso).

- **Fonte única do app**: [`src/app-template.html`](src/app-template.html) — é aqui que mora
  todo o HTML/CSS/JS do sistema (~6.500 linhas). Qualquer tela, função ou correção de bug é
  editada **uma vez só** aqui.
- **O que muda em cada versão publicada**: título da aba, ícone/PWA, qual banco Supabase ela
  usa e se mostra o aviso de nova versão — tudo isso fica em
  [`src/variants.json`](src/variants.json), um arquivo por versão.
- **Depois de editar, gere os 3 arquivos de novo**:
  ```
  node build.js
  ```
  Isso regrava `app/index.html`, `sistema-controle/index.html` e `megaentregas/index.html`.
  Para forçar o aviso de "atualização disponível" nos usuários que já estão com o app aberto,
  use `node build.js --bump`.
- Um checar automático (`node build.js --check`, também rodado no CI em
  `.github/workflows/check-build.yml`) garante que ninguém editou os arquivos publicados por
  engano, sem passar pelo template.

Por quê: antes, os 3 arquivos eram cópias quase idênticas mantidas manualmente em sincronia —
todo bug precisava ser corrigido 3 vezes (foi o que aconteceu com o bug do botão "Abrir" em
Ocorrências). Agora existe um único lugar pra editar.
