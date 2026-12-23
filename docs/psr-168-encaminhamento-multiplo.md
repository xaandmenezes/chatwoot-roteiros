# PSR-168 — Encaminhamento múltiplo de mensagens

- **Issue:** [PSR-168](https://linear.app/porto-seguro-roteiros/issue/PSR-168/chatwoot-encaminhar-mensagens-entre-grupos-e-conversas-anexar-video-e)
- **Escopo desta entrega:** apenas encaminhamento de mensagens no Chatwoot, incluindo o fluxo individual já existente com destinos vinculados à Ryze.
- **Fora desta entrega:** anexar/enviar vídeo (já funciona na versão atual, conforme diagnóstico da issue) e modelos de descrição dos passeios nas mensagens facilitadas. A PSR-168 permanece aberta para os demais escopos.
- **Branch:** `feat/forward-messages`

## Objetivo

Permitir que o agente encaminhe até **30 mensagens** de uma conversa da caixa API para até **5 destinos** por vez, misturando contatos e grupos, com conferência do resumo antes de confirmar e resultado de aceite por destino.

O encaminhamento cria novas mensagens de saída no destino, sem reutilizar metadados da origem (`translations`, `in_reply_to`, `forwarded_message_id` etc.) e sem copiar notas privadas, mensagens falhas, apagadas ou com anexos incompatíveis.

## Backend

- Rotas em `config/routes.rb`:
  - `POST /messages/forward_batch` para o lote;
  - `GET /messages/:id/forward_targets` para busca de destinos;
  - `POST /messages/:id/forward` para o fluxo individual existente.
- `Api::V1::Accounts::Conversations::MessageForwardsController`:
  - exige sessão do dashboard;
  - valida o lote (mensagens entre 1 e 30 IDs positivos únicos no servidor; destinos entre 1 e 5 alvos válidos);
  - autoriza a origem via `BaseController` e consulta o `ConversationPolicy` para destinos existentes;
  - para destinos novos, exige permissão de visualização da caixa e de busca de contatos, além de vínculo Ryze válido;
  - responde `{ results: [{ contact_id, accepted }] }` por contato, isolando cada destino em um savepoint (`requires_new: true`);
  - erros esperados de um destino (`RecordInvalid`, `RecordNotFound`, `NotAuthorizedError`) retornam `accepted: 0` sem derrubar os demais;
  - falhas inesperadas (inclusive pós-commit, como `ActiveJob::EnqueueError`) retornam `accepted: null` apenas para o destino afetado, sem derrubar os recibos anteriores nem expor dados do contato em log;
  - no fluxo individual, erros esperados preservam `422`/`404`/`401`; falha inesperada responde `202 { contact_id, accepted: null }` para sinalizar aceite incerto;
  - validação estrutural inválida retorna `422` antes de gravar.
- `Messages::ForwardService`:
  - carrega as mensagens do próprio `@source.messages` com `id in ids`, ordenadas por `created_at, id` e com `lock`;
  - rejeita o lote inteiro para aquele destino se alguma mensagem sumiu ou deixou de ser elegível;
  - pré-carrega anexos e valida tipos `image`, `audio`, `video`, `file`;
  - propaga o agente como `blob_reuse_actor` ao `Messages::MessageBuilder`/`Attachment`, permitindo reutilizar anexo restrito somente quando o ator tem acesso à origem e ao destino, mesmo sem `Current.user`;
  - cria uma nova mensagem por item via `Messages::MessageBuilder`, validando `persisted?`.
- `Conversations::ForwardBinding` e `Conversations::ForwardTargets`:
  - `ForwardBinding.valid?` valida coerência de contato, vínculo, caixa e conta; grupos passam por `Ryze::GroupConversations.group?`; destinos diretos Ryze exigem `whatsapp_jid` canônico válido (`@s.whatsapp.net` ou `@lid`) e identificadores legados coerentes (dígitos, variante BR, JID ou opacos), rejeitando `whatsapp_jid` ausente/UUID/malformado/divergente ou identificadores conflitantes; caixas API genéricas continuam aceitas sem configuração Ryze;
  - busca conversas existentes na conta, na mesma caixa de origem, excluindo o próprio contato e aplicando `Conversations::PermissionFilterService`;
  - na caixa direta Ryze, restringe os candidatos já no banco às conversas com `whatsapp_jid` preenchido ou vinculadas a um grupo (`contact_inboxes.source_id` terminado em `@g.us`); conversas sem JID (por exemplo, importadas do Umbler) nunca seriam destinos válidos e não são mais percorridas em lotes. A validação em Ruby (`ForwardBinding.valid?`) continua sendo a regra final;
  - página em lotes keyset de 15 (`last_activity_at desc, id desc`) e filtra elegibilidade/deduplicação/PII antes de coletar, até 15 destinos únicos elegíveis ou esgotar os candidatos; o mesmo vale para vínculos novos (`id asc`), sem aplicar `limit(15)` antes dos filtros;
  - oferece vínculos ainda sem conversa quando os recursos de primeira conversa estão habilitados (`RYZE_DIRECT_INBOX_ENABLED`, `RYZE_GROUPS_INBOX_ENABLED`, `RYZE_INBOX_ID`), criando a conversa sob lock do vínculo e passando `trusted_whatsapp_jid` ao `ConversationBuilder` para preservar o JID após a sanitização e recusar conflito de JID na caixa;
  - na primeira conversa direta Ryze, o JID preservado mantém `Ryze::OutboundDelivery.configured_pilot?` e a mensagem encaminhada nasce com entrega Ryze `queued`;
  - aplica redação de nome/telefone conforme visibilidade de PII; com `hide_contact_phone`, consultas semelhantes a telefone/JID retornam vazio, a busca SQL considera nome bruto ou o rótulo `Contato #<id>` e o nome final é revalidado em Ruby antes de responder; busca pelo rótulo funciona sem diferenciar maiúsculas/minúsculas.
- O fluxo individual usa o mesmo serviço e as mesmas regras, preservando o endpoint e o comportamento existentes.

## Interface

- `MessageList.vue`:
  - ativa o modo de seleção a partir da ação **Selecionar mensagens** no menu de contexto de mensagens elegíveis;
  - exibe checkbox por mensagem, contador `n/30`, barra sticky de ações e atalho `Esc` para limpar a seleção;
  - usa o mesmo helper `forwardEligibility.js` de `Message.vue` para decidir elegibilidade e, no watcher das mensagens, remove da seleção itens que deixaram de ser encaminháveis (nota privada, apagada, falha/processando, entrega Ryze pendente, conteúdo não textual, anexo incompatível, texto vazio ou caixa não API);
  - limita a seleção a 30 mensagens e limpa a seleção ao trocar de conversa ou quando a mensagem deixa de existir;
  - abre o diálogo de encaminhamento para o lote selecionado.
- `ForwardMessageDialog.vue`:
  - busca destinos por nome (mínimo de 2 caracteres), preservando a seleção entre buscas, resultados vazios e falhas de rede;
  - permite misturar contatos e grupos com até 5 chips removíveis, desabilitando novos destinos ao atingir o limite;
  - mostra o resumo antes de confirmar e mantém a seleção em caso de erro para nova tentativa;
  - usa o endpoint individual quando há exatamente 1 mensagem e 1 destino; caso contrário usa o lote;
  - no fluxo individual, trata `202 { accepted: null }` como recibo desconhecido sem fechar como sucesso;
  - exibe recibo por destino com estados teal (completo), amber (parcial), ruby (zero) e cinza (desconhecido), sempre com o aviso **“Aceite para envio não confirma a entrega.”**;
  - respostas ausentes, duplicadas ou fora do intervalo esperado são tratadas como `undefined`/desconhecidas, sem confundir com sucesso; os textos de desconhecido/erro orientam conferir o destino e alertam que tentar novamente pode duplicar mensagens.
- `Message.vue`, `MessageContextMenu.vue` e `api/inbox/message.js` foram ajustados para a seleção, acessibilidade dos checkboxes e envio do lote.
- Inspiração visual adaptada do catálogo OpenSourceUI (licença MIT), nos padrões `Users Select Table`, `Combobox Field Input`, `Search Input` e `Checkbox Field Input`, usando tokens Tailwind e o tema claro/escuro do Chatwoot.
- Traduções atualizadas em `en` e `pt_BR`.

## Correções da revisão do PR #241

Os seis achados da revisão foram corrigidos com regressões dedicadas:

1. **Validação de vínculo Ryze:** extraída para `Conversations::ForwardBinding`, valida grupo/direto conforme o contrato, rejeita `whatsapp_jid` ausente/UUID/malformado/divergente e identificadores incoerentes, e preserva caixas API genéricas. Coberto por casos de legado (UUID/vazio/dígitos/variante BR/LID), JIDs inválidos/divergentes e vínculo genérico.
2. **Paginação antes da deduplicação/elegibilidade:** busca e vínculos novos usam lotes keyset de 15 até completar 15 destinos únicos elegíveis; testes cobrem mais de 15 duplicados, inválidos e vínculos inalcançáveis, além do teto de 15.
3. **Falha inesperada pós-commit:** lote mantém HTTP 200, preserva recibos anteriores e marca apenas o destino afetado como `accepted: null`; endpoint individual responde `202` com `accepted: null`; logs contêm apenas IDs internos e classe do erro, sem PII; UI mostra recibo desconhecido e alerta sobre risco de duplicação ao repetir. Testado com `ActiveJob::EnqueueError` em lote e no fluxo individual.
4. **Busca de nome redigido:** com `hide_contact_phone`, busca por `Contato #<id>` (maiúsculas ou minúsculas) retorna o rótulo sem expor nome/telefone; consultas com fragmentos de telefone retornam vazias e a resposta não contém os dados ocultos. Coberto por spec com equipe restritiva.
5. **Primeira conversa Ryze via `start!`:** `ConversationBuilder` aplica `trusted_whatsapp_jid` após sanitizar metadados, valida JID direto/grupo e conflito; `ForwardTargets#start!` exige JID canônico e recusa conflito na caixa. Specs cobrem JID preservado, conflito, grupo e entrega Ryze `queued` na primeira conversa.
6. **Elegibilidade única e anexos restritos:** `forwardEligibility.js` unifica `Message.vue` e o watcher de `MessageList.vue`, removendo seleções que se tornam inválidas (testes de transição para privada/apagada/falha/progresso/pendente/não textual/anexo incompatível/texto vazio/caixa não API). `ForwardService` propaga `blob_reuse_actor` até `Attachment::RestrictedDelivery`, com specs de reuso permitido sem `Current.user` e negado quando a origem não é acessível ao ator.

## Validação local

Executada em ambiente isolado com Ruby 3.4.13, PostgreSQL 16/pgvector e Redis locais, sem acesso externo de envio:

- **RSpec:** `63 examples, 0 failures` em 4 arquivos (`message_forwards_controller_spec`, `conversation_builder_spec`, `forward_service_spec`, `psr_attachment_reuse_spec`).
- **RuboCop:** `10 files inspected, no offenses detected`.
- **Vitest:** `4` arquivos, `82` testes passando (`forwardEligibility`, `ForwardMessageDialog`, `MessageList` e API de mensagens).
- **ESLint:** `0` erros; `1` warning preexistente (`errorKey` dinâmico em `Message.vue:469`).
- **Vite build:** concluído com sucesso (`built in 1m 58s`).
- **Formatação:** `git diff --check` limpo.
- **Validação visual:** conferida por capturas de um mock estático com dados fictícios e CSS compilado do tema, incluindo estados claro/escuro, seleção, diálogo e recibo. Não foi capturada a aplicação em execução nem houve envio real.

## Limitações e cuidados

- O encaminhamento pressupõe caixa de origem do tipo API e destino vinculado à Ryze; as permissões de caixa, atribuição e busca de contatos continuam valendo.
- O recibo representa **aceite para envio no Chatwoot**, não confirmação de entrega no WhatsApp/Ryze.
- **Nenhum envio real foi realizado nesta rodada, incluindo a conversa #71.** A #71 permanece condicionada à autorização específica do titular e nova rodada controlada.
- A VPS PSR de homologação foi consultada apenas em modo leitura e estava em revisão anterior sem as rotas desta feature; portanto não houve teste ponta a ponta em homologação. O código só será publicável em homologação após o fluxo normal de PR/revisão/merge e deploy autorizado.
- Integrações que dependem de envios reais, entrega efetiva ou aceite de destinatários externos precisam de validação controlada em homologação após autorização de deploy.
- Não há migração de banco nesta entrega.

## Disposição das pendências de pré-produção (2026-12-23)

Evidência coletada em modo somente leitura na produção (caixa API 2, 23.770 conversas):

1. **Mídia histórica pendente:** 0 mensagens com `ryze_history_pending_media`; sem impacto hoje. O backend já bloqueia o encaminhamento dessas mensagens (`accepted: 0`); a UI continua sem refletir o estado e pode ser ajustada se a importação histórica voltar a deixar mídia pendente.
2. **Janela de resposta:** a caixa 2 não tem `agent_reply_time_window` configurado, então `can_reply?` não recusa destinos por janela; sem impacto hoje. Se a janela for configurada, destinos fora dela voltam `accepted: 0` sem aviso prévio.
3. **Custo da busca ampla:** apenas 3.009 das 23.770 conversas têm `whatsapp_jid` (22 são grupos); as 19.955 importadas do Umbler não têm. O filtro em SQL reduz os candidatos de uma busca por "an" de 6.552 para 823, de "ma" de 3.143 para 403 e de "jo" de 624 para 86 (aproximadamente 8 vezes menos). A consulta em lote leva cerca de 40 ms em produção.
4. **Corrida de JID de grupo:** a primeira conversa (`start!`) só roda para vínculos sem conversa; a caixa 2 tem 0 vínculos nessa situação, então o caminho não é exercitado hoje. O risco do fallback `create_with_jid_fallback` permanece documentado para quando houver vínculos novos.

## Aviso para a operação

Contatos que existem apenas pela importação do Umbler (cerca de 20 mil, sem `whatsapp_jid`) não aparecem como destino de encaminhamento até conversarem novamente pela Ryze e a conversa passar a ter JID. Contatos e grupos que já conversaram pela Ryze aparecem normalmente.

## QA de envio em homologação (2026-12-23)

Na revisão `3bde0b2f2`, com a conversa #17 e os alvos fictícios #11–#16, foram validados envio individual (1→1), lote 2→2 com seleção em ordem inversa, lote 30→5 com limite de 30 e recibo por destino, e destino bloqueado (`0/2`). A ordem cronológica foi mantida e nenhuma nota privada ou mensagem falha foi copiada. Detalhes no [comentário da PSR-168](https://linear.app/porto-seguro-roteiros/issue/PSR-168/chatwoot-encaminhar-mensagens-entre-grupos-e-conversas-anexar-video-e). Grupos e primeira conversa ainda dependem de teste controlado em produção, com autorização específica.

## Próximos passos

1. Revisão independente do PR para `develop` e acompanhamento da CI.
2. Após aprovação e autorização de release, validar em homologação com conversa controlada e dados fictícios, sem usar a #71 sem autorização própria.
3. Manter a PSR-168 aberta até a conclusão dos demais escopos (vídeo e modelos de descrição dos passeios).
