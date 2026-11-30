# Orquestração de IA da PSR

Projeto no [Linear](https://linear.app/porto-seguro-roteiros/project/implementacao-chatwoot-roteiros-fe7deb79accd) (workspace `porto-seguro-roteiros`), UUID `0215754d-519a-40c2-be04-cfca97743aa7`.

## Fluxo no Google Antigravity (AI Ultra)

O trabalho usa os recursos nativos do **Google Antigravity (AI Ultra)**, mantendo a governança e os padrões técnicos definidos em [AGENTS.md](../AGENTS.md):

- **Plan / Execute nativo**: decisões de arquitetura, escopo e critérios de aceite rodam no modo de planejamento; implementação, testes, lint e entregas rodam no modo de execução, devolvendo para revisão (`enter_plan_mode`) quando surgir ambiguidade ou duas falhas seguidas na mesma verificação.
- **Slash commands úteis**:
  - `/plan`: planejar alterações médias/grandes antes de editar código.
  - `/grill-me`: alinhar requisitos e decisões de design em entrevista rápida antes do plano.
  - `/boost`: análises e implementações complexas que pedem verificação rigorosa.
  - `/goal`: execução contínua até atingir o critério de aceite completo.
  - `/swarm`: dividir trabalho independente em paralelo ou rodar revisão em 3 frentes (`backend-review`, `frontend-review`, `tests-and-ops`) com quadro compartilhado.
  - `/browser`: QA visual, fluxos web autenticados e inspeção de UI.
  - `/compact`: resumir contexto em sessões longas sem degradar latência nem cache de prompt.
  - `/learn`: persistir aprendizados operacionais ou correções recorrentes fora do repositório.
- **Delegação nativa**:
  - `research`: exploração ampla read-only do código ou documentação sem poluir o contexto principal.
  - `browser`: navegação, testes visuais e fluxos interativos em páginas web.
  - `self`: subtarefa isolada mantendo as mesmas ferramentas.
  - `/swarm`: execução/revisão paralela com workers isolados (autores em `workspace: "share"` quando editam ao mesmo tempo; leitores/revisores em `inherit`).
  - `run_workflow`: fan-out programático em Python quando a tarefa se divide em dezenas de arquivos ou etapas encadeadas.

## MCPs e ferramentas integradas

- **`agy-fast` MCP**: preferir as ferramentas MCP em lote em vez de múltiplas chamadas seriais no shell:
  - `batch_search`: buscas textuais, regex, glob, fuzzy e `git` read-only em lote.
  - `quick_outline` / `read_slices`: mapear arquivos grandes antes de leituras direcionadas (ou usar `read_file` em paralelo com `StartLine`/`EndLine` para faixas conhecidas).
  - `apply_edits`: edições atômicas em múltiplos hunks/arquivos com `verify` opcional.
  - `run_checks`: execução paralela de comandos não interativos (RSpec, RuboCop, Vitest, ESLint).
  - *Nota para `/swarm`*: workers de swarm não recebem MCPs montados; quando precisarem de busca/checks em lote, usem a CLI do plugin `agy-fast` (`node "<plugin>/dist/mcp-server.mjs" --cli ...`).
- **Chrome DevTools MCP & Browser/Yab**: inspeção de rede, WebSocket/ActionCable, cookies, acessibilidade (`a11y-debugging`) e LCP (`debug-optimize-lcp`), além de `yab-browser` para sessões já autenticadas do usuário.
- **Linear**: usar o plugin oficial do Linear no Antigravity (quando conectado ao workspace `porto-seguro-roteiros`) ou a API GraphQL autenticada com `LINEAR_API_KEY_PSR` (nunca usar chave de outro workspace nem imprimir o token).
- **GitHub CLI (`gh`) e SSH (`psr-vps`)**: abertura e merge de PRs, acompanhamento do workflow `Release PSR image` e conferência pós-deploy em produção (revisão ativa dos containers, `/health` e Sidekiq).

## Skills por tipo de tarefa

Consulte o `SKILL.md` correspondente antes de aplicar cada skill:

| Área | Skills disponíveis |
| --- | --- |
| Backend Ruby / Rails | `rails-best-practices-core`, `rails-patterns`, `rails-expert`, `ruby-on-rails-best-practices` |
| Frontend Vue 3 / Testes / UI | `vue-best-practices`, `vue`, `vitest`, `web-design-guidelines` |
| Revisão de código / PRs | `code-review` |
| Browser, QA, Cookies e Performance | `chrome-devtools`, `a11y-debugging`, `cookie-debugging`, `debug-optimize-lcp`, `yab-browser` |
| Orquestração programática | `run-workflow` |
| Fluxo local PSR (setup pessoal fora do repo) | `psr-chatwoot` |

## Branches, CI, deploy e equipe

- Cada issue tem responsável e branch/worktree própria a partir de `origin/develop` atualizado. Trabalho incompleto permanece na branch ou desativado.
- Entrada em `develop` e `prod` somente por PR, com revisão e validação local (testes, RuboCop, ESLint e checagem de segurança aplicáveis ao diff). Push direto em `develop` e `prod` é proibido.
- No fork privado PSR, mantenha `pt_BR` atualizado junto com `en.yml`/`en.json` para textos novos voltados à operação.
- A release segue por PR `develop` → `prod`, listando todas as issues e nomeando o responsável; obtenha autorização de deploy antes do merge. Hotfix parte de `prod`, passa por PR para `prod` com revisão, validações e autorização, e depois volta por PR para `develop`.
- O fluxo de build e deploy no GHCR/Dokploy está em [Build e deploy da imagem PSR](psr-image-ci.md). Após deploy em `prod`, confira revisão ativa dos containers, `/health` e Sidekiq.
- Confira responsável, estado e PRs existentes no Linear antes de assumir uma issue; se já houver alguém trabalhando, combine a divisão e registre o escopo de cada pessoa. Na passagem de trabalho, registre branch ou PR, resultado, pendências e próxima ação.
- Para testes reais de envio, edição, reação ou exclusão em WhatsApp, use uma conversa controlada com autorização válida apenas para a rodada e ações autorizadas; a conversa `#71` é pessoal de Vinicius A. Freire e exige autorização específica dele por rodada. Registre na issue o destino, as ações autorizadas, o responsável, o que foi confirmado e o que ainda depende de teste real.

## Prompt de inicialização — copie para uma nova conversa

> Inicie [issue ou objetivo] no Antigravity seguindo `AGENTS.md`, `docs/orquestracao-ia-psr.md` e `docs/psr-image-ci.md`. Consulte o projeto Linear `0215754d-519a-40c2-be04-cfca97743aa7` (`porto-seguro-roteiros`), confirme responsável, estado e PRs existentes da issue, carregue as skills pertinentes e use `agy-fast` MCP + worktree isolada a partir de `origin/develop`. Respeite a governança de PRs/releases (autorização antes de merge/deploy em `prod`), mantenha `pt_BR` atualizado para textos novos da PSR e nunca execute testes reais de envio/edição/reação/exclusão no WhatsApp (inclusive na conversa `#71`) sem autorização explícita para a rodada.
