# Plano de Implementação — PSR-110: Backfill Completo de Atribuições Estruturadas

- **Issue:** [PSR-110](https://linear.app/porto-seguro-roteiros/issue/PSR-110/backfill-completo-de-atribuicoes-estruturadas-5-camadas-para-historico)
- **Dependências já concluídas:** `PSR-103` (motor em 5 camadas), `PSR-104` (configurador de funil e etiquetas), `PSR-106`/`PSR-109` (relatórios e 5 visões), `PSR-159` (limpeza de backlog pós-importação Umbler).
- **Fora de escopo nesta rodada:** camada `temporal_window` (`65%`), que depende da `PSR-108` (sidecar Go + cliques locais no Postgres). O desenho mantém o ponto de extensão limpo para plugá-la quando a `PSR-108` entrar.

---

## 1. Diagnóstico do Estado Atual (Achados no Código)

A auditoria do código atual revelou 4 armadilhas importantes que o backfill precisa evitar:

1. **Importação Umbler pulou callbacks (esperado, mas deixou lacuna):**
   - `UmblerImport::LabelApplier` e `UmblerImport::RecordWriter` gravam mensagens, `taggings` e `cached_label_list` sem disparar callbacks/jobs.
   - As ~22.800 conversas históricas não possuem `psr_conversation_attributions` nem `psr_conversation_stage_transitions`.
2. **`Psr::BackfillTrackEnrichmentJob` atual só cobre 2 casos já pré-marcados:**
   - Ele só seleciona conversas que já têm `custom_attributes['session_ref_code']` ou `session_origin_channel == 'meta_ads'`. Ignora completamente `(ref: XXXX)` no texto da mensagem, marcadores/frases (`Psr::TextRuleMatcher`) e etiquetas (`Psr::TagOriginResolver` / `PSR-104`).
3. **`Psr::MessageEligibility.eligible_message?` rejeita `historical_import?`:**
   - Reaproveitar `ApplyRefCodeAttributionJob` ou `ApplyTextAttributionJob` diretamente descartaria todas as mensagens importadas do Umbler e do histórico Ryze.
   - Além disso, em conversas mescladas (Ryze ao vivo + histórico Umbler importado depois), `reorder(:id).first` pode escolher uma mensagem mais nova em vez da primeira cronológica. A ordenação precisa ser `created_at ASC, id ASC`.
4. **Risco de corromper `closed_at` se mutarmos `label_list` via `LeadAttributionService`:**
   - Chamar `conversation.add_labels` dispara `after_commit :enqueue_psr_label_sync` → `Psr::SyncConversationLabelsJob` com `occurred_at = Time.current`, o que carimbaria vendas de 6 meses atrás como fechadas **hoje** no relatório de funil por data de fechamento.
   - Portanto, o backfill deve escrever diretamente via `Psr::StructuredAttributionService` (que só toca `psr_conversation_attributions`, sem alterar `label_list` nem disparar webhooks) e, quando habilitado, gravar transições de funil com data histórica (`conversation.last_activity_at || conversation.updated_at || conversation.created_at`).

---

## 2. Escopo e Hierarquia das Camadas no Backfill

Para cada conversa elegível (conta alvo, inbox opcional, excluindo grupos WhatsApp via `Psr::MessageEligibility.group_conversation?`), avaliar na ordem estrita de confiança e parar na camada de maior confiança encontrada — **sem nunca sobrescrever camada superior já existente** (garantido também sob lock pelo `Psr::StructuredAttributionService`):

| Ordem | Camada | Confiança | Como detecta no histórico | Enriquecimento |
| --- | --- | --- | --- | --- |
| 1 | `ref_code` | **99%** | `custom_attributes['session_ref_code']` **ou** regex `Messages::MessageBuilder::REF_CODE_PATTERN` nas primeiras mensagens recebidas não-privadas (`created_at ASC, id ASC`) | Se `ENRICH_REMOTE=true`, consulta `Psr::TrackClient#ref_code` (com timeout curto e fallback local preservando `ref_code` se não encontrado ou indisponível) |
| 2 | `ad_payload` | **95%** | `additional_attributes['referral']`, `custom_attributes['session_ad_id']`/`session_ctwa_clid` ou `content_attributes['referral']` na 1ª mensagem recebida | Se `ENRICH_REMOTE=true`, consulta `Psr::TrackClient#ad_enrichment(ad_payload, text: first_inbound_text)` com fallback em `Psr::TextRuleMatcher` (mesma lógica do `Ryze::EnrichAdOriginJob`) |
| 3 | `attribution_rule` | **85%** | `Psr::TextRuleMatcher.match(text)` na 1ª mensagem recebida não-privada (ou primeiras N mensagens iniciais sem `ref_code`, ex.: janela inicial do cliente antes da 1ª resposta) | 100% local (marcadores `*LAL-*`, `*RMK-*`, `*RJ-*`, `*SP-*`, `*MG-*`, `*CPRJ*`, `*CPMG*`, `*CPSP*` e frases *"vim pelo Site"*, *"Instagram"*, *"TikTok"*, *"Direct"*, *"@vivonapraia"*) |
| 4 | `tag_map` | **55%** | `Psr::TagOriginResolver.resolve(labels, account: account)` usando mapeamentos da `PSR-104` + fallback canônico | 100% local; usa `conversation.label_list` (com opção configurável `INCLUDE_CONTACT_LABELS=true`, default `false` ou verificado no `DRY_RUN` para tags herdadas no contato do Umbler) |

### Metadados Complementares (`PSR-104`) e Funil (`PSR-106`)
- **Metadados `passeio` e `travel_month`:** após gravar/preservar a `psr_conversation_attribution`, aplicar os mapeamentos de etiquetas `passeio` e `travel_month` da `PSR-104` (sem enfileirar `ApplyTagAttributionJob` nem sobrescrever `passeio` já preenchido por camada superior se já existir — apenas preencher campos em branco ou seguir a regra do `LabelMetadataSyncService`).
- **Transições de funil (`SYNC_STAGE_TRANSITIONS=true|false`, default `true`):**
  - Para cada conversa com etiquetas que casem com `Psr::FunnelStage` ativo da conta, criar **apenas** transições ausentes (`source: 'label'`, `exited_at: nil`) usando `entered_at = conversation.last_activity_at || conversation.updated_at || conversation.created_at`.
  - Estritamente aditivo e idempotente: nunca fecha nem sobrescreve transições já existentes (`viari`, `manual` ou `label` anterior).
  - Não dispara `Psr::SyncConversationLabelsJob` nem altera `label_list`.

---

## 3. Arquitetura Proposta (Alinhada à PSR-159)

Seguir o mesmo padrão modular, auditável e testável adotado na `PSR-159` (`app/services/psr/backlog_cleanup/`), mantendo `Psr::BackfillTrackEnrichmentJob` compatível para não quebrar chamadas existentes:

```text
app/services/psr/attribution_backfill/
  config.rb                     # Validação de parâmetros (account_id, inbox_id, since, cursor_id, until_at, days_back, max_conversations, batch_size, dry_run, enrich_remote, sync_stage_transitions, include_contact_labels, sleep_ms, max_remote_failures)
  chunk_loader.rb               # Paginação keyset Arel (created_at ASC, id ASC) em lotes fixos (BATCH_SIZE=200), pré-carregando atribuição existente, contato/contact_inbox, 1ª mensagem recebida, mensagens com ref:, taggings e estágios ativos em batch (zero N+1)
  ad_payload_extractor.rb       # Extração de payload Meta Ads (referral da conversa ou da 1ª mensagem + custom_attributes) com fallback local em Psr::TextRuleMatcher
  candidate_resolver.rb         # Resolve a melhor camada (ref_code → ad_payload → attribution_rule → tag_map) + metadados de passeio/travel_month a partir de dados pré-carregados
  remote_enricher.rb            # Wrapper seguro sobre Psr::TrackClient com cache em memória por ref_code/ad_id durante a execução, throttling opcional (sleep_ms) e circuit breaker após falhas consecutivas
  applier.rb                    # Persiste via Psr::StructuredAttributionService (nunca rebaixa camada superior), faz enriquecimento same-tier controlado e preenche metadados passeio/travel_month ausentes
  stage_transition_backfiller.rb # Backfill aditivo e idempotente de Psr::ConversationStageTransition com entered_at histórico (sem fechar transições existentes nem alterar updated_at)
  reporter.rb                   # Relatório estruturado PII-free (totais por camada, upgraded, updated, preserved, unmatched, remote hits/misses/errors, stage_transitions e resume_hint com SINCE + CURSOR_ID)
  runner.rb                     # Orquestra loop de lotes, respeita dry_run, max_conversations e captura erros por conversa
  rake_runner.rb                # Interface CLI para rake task com defaults seguros (DRY_RUN=true por padrão)

app/jobs/psr/backfill_structured_attributions_job.rb   # Job na fila :low delegando para Runner (guardado por PSR_ATTRIBUTION_ENABLED=true)
lib/tasks/psr_backfill_attributions.rake               # Task psr:backfill_attributions[account_id,days_back,max_conversations,since,cursor_id] (DRY_RUN=true por padrão)
```

### Decisões de Performance e Confiabilidade (Escala ~22.800 conversas)
- **Zero N+1:** em cada lote de 200 conversas, carregar em 4 consultas delimitadas:
  1. `conversations` do lote (keyset `created_at, id`, já excluindo `@g.us` quando possível no escopo e revalidando com `group_conversation?`).
  2. `psr_conversation_attributions` existentes para os `conversation_ids` do lote.
  3. Primeiras mensagens `incoming` não-privadas do lote (Arel/window ou agrupamento por `conversation_id` ordenado por `created_at ASC, id ASC`, lendo apenas as 3 primeiras mensagens recebidas por conversa para captar `ref_code` / `text_rule` caso a 1ª seja só *"Oi"*).
  4. `ActsAsTaggableOn::Tagging` + `Tag` em lote para os `conversation_ids` (e `contact_ids` se `include_contact_labels=true`), além de `Psr::LabelMapping` e `Psr::FunnelStage` carregados **uma única vez** por execução.
- **Proteção contra sobrecarga no `track_psr`:**
  - Cache por `ref_code` e `ad_url`/`ad_id` em memória durante o run (anúncios repetidos consultam 1 vez em vez de centenas).
  - `SLEEP_MS` configurável entre chamadas HTTP (ex.: `50ms`) e circuit breaker simples (ex.: se houver 10 erros consecutivos de conexão no `track_psr`, pausa chamadas remotas e continua classificando localmente ou interrompe limpo com cursor de retomada).
  - Nunca enfileira milhares de jobs na fila `:default` do Sidekiq (não compete com mensagens ao vivo).
- **Idempotência e retomada:**
  - Cursor composto `(stopped_at, stopped_id)` logado ao final de cada rodada limitada por `MAX_CONVERSATIONS`.
  - Rodar duas vezes no mesmo intervalo resulta em `0` alterações (`preserved`), sem duplicar atribuições nem transições de funil.
  - Modo `DRY_RUN=true` por padrão: simula todas as camadas locais (e opcionalmente mostra quantas seriam consultadas no `track_psr` sem bater na API em dry-run, ou com `DRY_RUN_REMOTE=true` em amostra pequena).

---

## 4. Plano de Testes (RSpec)

1. **`spec/services/psr/attribution_backfill/candidate_resolver_spec.rb`**
   - Precedência estrita: `ref_code` > `ad_payload` > `attribution_rule` > `tag_map`.
   - Extração de `(ref: XXXX)` e `[ref: XXXX]` de mensagem marcada como `historical_import?` (Umbler/Ryze).
   - Conversa mesclada onde mensagem histórica tem `id` maior e `created_at` menor (garante ordem cronológica `created_at ASC, id ASC`).
   - Exclusão de grupos WhatsApp (`@g.us`) e mensagens privadas/outgoing.
   - Resolução via `tag_map` customizado (`PSR-104`) + fallback canônico + `passeio`/`travel_month`.
2. **`spec/services/psr/attribution_backfill/runner_spec.rb`**
   - Modo `dry_run: true` não grava `psr_conversation_attributions` nem `psr_conversation_stage_transitions` e reporta contadores exatos.
   - Paginação com cursor `(since, cursor_id)` e `max_conversations` retomando sem pular nem duplicar registros com mesmo `created_at`.
   - Idempotência (segunda execução preserva tudo).
   - Hierarquia: camada inferior (`tag_map` / `attribution_rule`) **nunca** sobrescreve camada superior (`ref_code` / `ad_payload`), mas camada superior faz upgrade de camada inferior existente.
   - Enriquecimento remoto via `Psr::TrackClient` stubado (hit, not_found mantendo `ref_code` local, erro de conexão/circuit breaker sem abortar dados já persistidos).
   - Backfill de `psr_conversation_stage_transitions` com `entered_at` histórico (não `Time.current`), sem duplicar transições ativas e sem fechar transições existentes.
3. **`spec/jobs/psr/backfill_structured_attributions_job_spec.rb`** e **`spec/tasks/psr/backfill_attributions_rake_spec.rb`**
   - Cobertura da fila `:low`, parsing de argumentos/ENV (`DRY_RUN`, `DAYS_BACK`, `SINCE`, `CURSOR_ID`, `MAX_CONVERSATIONS`, `INBOX_ID`, `ENRICH_REMOTE`, `SYNC_STAGE_TRANSITIONS`) e guarda de `PSR_ATTRIBUTION_ENABLED`.

---

## 5. Rollout Controlado em Produção (Pós-PR)

1. **Dry-run de diagnóstico (sem escrita, sem chamadas remotas):**
   ```bash
   DRY_RUN=true ENRICH_REMOTE=false INBOX_ID=2 DAYS_BACK=200 MAX_CONVERSATIONS=25000 \
     bundle exec rake psr:backfill_attributions[ACCOUNT_ID]
   ```
   - Valida em segundos a distribuição esperada por camada (`ref_code`, `ad_payload`, `attribution_rule`, `tag_map`, `unmatched`) e quantas chamadas seriam feitas ao `track_psr`.
2. **Amostra real pequena (ex.: 200 conversas) com `ENRICH_REMOTE=true`:**
   - Conferir no painel: Card de Origem (`PSR-105`), Auditoria (`PSR-107`) e Relatórios (`PSR-106`/`PSR-109` nos modos coorte e `closed_at`).
3. **Execução completa em lotes controlados** (ex.: `MAX_CONVERSATIONS=2000` por vez, retomando via `SINCE` + `CURSOR_ID`), registrando as contagens finais na `PSR-110`.

---

## 6. Passos de Execução no Repositório

1. Atualizar branch de trabalho a partir de `origin/develop` (`feat/psr-110-attribution-backfill`) e mover `PSR-110` para **In Progress** no Linear.
2. Implementar `app/services/psr/attribution_backfill/*`, `app/jobs/psr/backfill_structured_attributions_job.rb` e `lib/tasks/psr_backfill_attributions.rake`.
3. Adicionar specs completos e validar com `bundle exec rspec` e `bundle exec rubocop`.
4. Abrir PR para `develop` vinculado à `PSR-110` (sem build de imagem), revisar e seguir fluxo padrão de release para `prod`.
