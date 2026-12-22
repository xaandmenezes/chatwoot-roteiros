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
  - validação estrutural inválida retorna `422` antes de gravar.
- `Messages::ForwardService`:
  - carrega as mensagens do próprio `@source.messages` com `id in ids`, ordenadas por `created_at, id` e com `lock`;
  - rejeita o lote inteiro para aquele destino se alguma mensagem sumiu ou deixou de ser elegível;
  - pré-carrega anexos e valida tipos `image`, `audio`, `video`, `file`;
  - cria uma nova mensagem por item via `Messages::MessageBuilder`, validando `persisted?`.
- `Conversations::ForwardTargets`:
  - busca conversas existentes na conta, na mesma caixa de origem, excluindo o próprio contato e aplicando `Conversations::PermissionFilterService`;
  - aceita destinos já vinculados à Ryze (contato individual `@s.whatsapp.net` com `ContactInbox.source_id == Contact.identifier`, ou grupo `@g.us` com o recurso de grupos habilitado);
  - também oferece vínculos ainda sem conversa quando os recursos de primeira conversa estão habilitados (`RYZE_DIRECT_INBOX_ENABLED`, `RYZE_GROUPS_INBOX_ENABLED`, `RYZE_INBOX_ID`), criando a conversa sob lock do vínculo;
  - aplica redação de nome/telefone conforme visibilidade de PII.
- O fluxo individual usa o mesmo serviço e as mesmas regras, preservando o endpoint e o comportamento existentes.

## Interface

- `MessageList.vue`:
  - ativa o modo de seleção a partir da ação **Selecionar mensagens** no menu de contexto de mensagens elegíveis;
  - exibe checkbox por mensagem, contador `n/30`, barra sticky de ações e atalho `Esc` para limpar a seleção;
  - limita a seleção a 30 mensagens e limpa a seleção ao trocar de conversa ou quando a mensagem deixa de existir;
  - abre o diálogo de encaminhamento para o lote selecionado.
- `ForwardMessageDialog.vue`:
  - busca destinos por nome (mínimo de 2 caracteres), preservando a seleção entre buscas, resultados vazios e falhas de rede;
  - permite misturar contatos e grupos com até 5 chips removíveis, desabilitando novos destinos ao atingir o limite;
  - mostra o resumo antes de confirmar e mantém a seleção em caso de erro para nova tentativa;
  - usa o endpoint individual quando há exatamente 1 mensagem e 1 destino; caso contrário usa o lote;
  - exibe recibo por destino com estados teal (completo), amber (parcial), ruby (zero) e cinza (desconhecido), sempre com o aviso **“Aceite para envio não confirma a entrega.”**;
  - respostas ausentes, duplicadas ou fora do intervalo esperado são tratadas como `undefined`/desconhecidas, sem confundir com sucesso.
- `Message.vue`, `MessageContextMenu.vue` e `api/inbox/message.js` foram ajustados para a seleção, acessibilidade dos checkboxes e envio do lote.
- Inspiração visual adaptada do catálogo OpenSourceUI (licença MIT), nos padrões `Users Select Table`, `Combobox Field Input`, `Search Input` e `Checkbox Field Input`, usando tokens Tailwind e o tema claro/escuro do Chatwoot.
- Traduções atualizadas em `en` e `pt_BR`.

## Validação local

Executada em ambiente isolado com Ruby 3.4.13, PostgreSQL 16/pgvector e Redis locais, sem acesso externo de envio:

- **RSpec:** `21 examples, 0 failures` no spec de encaminhamento.
- **RuboCop:** `5 files inspected, no offenses detected`.
- **Vitest:** `3` arquivos, `57` testes passando (`ForwardMessageDialog`, `MessageList`, API de mensagens).
- **ESLint:** `0` erros; `1` warning preexistente (`errorKey` dinâmico em `Message.vue:465`).
- **Vite build:** concluído com sucesso (`5392 modules transformed`, `built in 1m 57s`).
- **Formatação:** `git diff --check` limpo.
- **Validação visual:** conferida por capturas de um mock estático com dados fictícios e CSS compilado do tema, incluindo estados claro/escuro, seleção, diálogo e recibo. Não foi capturada a aplicação em execução nem houve envio real.

## Limitações e cuidados

- O encaminhamento pressupõe caixa de origem do tipo API e destino vinculado à Ryze; as permissões de caixa, atribuição e busca de contatos continuam valendo.
- O recibo representa **aceite para envio no Chatwoot**, não confirmação de entrega no WhatsApp/Ryze.
- **Nenhum envio real foi realizado nesta rodada, incluindo a conversa #71.** A #71 permanece condicionada à autorização específica do titular e nova rodada controlada.
- A VPS PSR de homologação foi consultada apenas em modo leitura e estava em revisão anterior sem as rotas desta feature; portanto não houve teste ponta a ponta em homologação. O código só será publicável em homologação após o fluxo normal de PR/revisão/merge e deploy autorizado.
- Integrações que dependem de envios reais, entrega efetiva ou aceite de destinatários externos precisam de validação controlada em homologação após autorização de deploy.
- Não há migração de banco nesta entrega.

## Próximos passos

1. Revisão independente do PR para `develop` e acompanhamento da CI.
2. Após aprovação e autorização de release, validar em homologação com conversa controlada e dados fictícios, sem usar a #71 sem autorização própria.
3. Manter a PSR-168 aberta até a conclusão dos demais escopos (vídeo e modelos de descrição dos passeios).
