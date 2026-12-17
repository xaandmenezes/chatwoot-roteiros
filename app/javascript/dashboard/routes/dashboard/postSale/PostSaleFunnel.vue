<script setup>
import { ref, computed, onMounted } from 'vue';
import { useRouter } from 'vue-router';
import { useMapGetter } from 'dashboard/composables/store';
import ViariPostSaleAPI from 'dashboard/api/integrations/viariPostSale';

const router = useRouter();
const accountId = useMapGetter('getCurrentAccountId');

const STAGES = [
  {
    id: 'd_menos_7',
    title: '1 semana antes',
    subtitle: 'Confirmar reserva, hotel e saldo',
    label: 'viari-pos-d7',
    accent: 'border-t-sky-500',
    offset: 7,
  },
  {
    id: 'd_menos_1',
    title: '1 dia antes',
    subtitle: 'Confirmar embarque e orientações',
    label: 'viari-pos-d1',
    accent: 'border-t-amber-500',
    offset: 1,
  },
  {
    id: 'hoje_vai',
    title: 'Hoje — Vai no passeio',
    subtitle: 'Acompanhar embarque e check-in',
    label: 'viari-pos-hoje-vai',
    accent: 'border-t-emerald-500',
    offset: 0,
  },
  {
    id: 'hoje_foi',
    title: 'Hoje — Foi no passeio',
    subtitle: 'Check-in feito ou agenda encerrada',
    label: 'viari-pos-hoje-foi',
    accent: 'border-t-teal-600',
    offset: 0,
  },
  {
    id: 'd_mais_2',
    title: '2 dias depois',
    subtitle: 'Avaliação, feedback e recompra',
    label: 'viari-pos-d2',
    accent: 'border-t-violet-500',
    offset: -2,
  },
];

const TEMPLATES = [
  {
    id: 'd7',
    title: '1 semana antes — Confirmação',
    stage: 'd_menos_7',
    body: [
      'Olá, {primeiroNome}! Tudo bem? 😊',
      '',
      'Falta 1 semana para o seu passeio *{passeio}* no dia *{dataPasseio}*{horarioTrecho}!',
      '{blocoEmbarque}',
      '{blocoSaldo}',
      '{blocoVoucher}',
      'Se precisar ajustar algum detalhe ou incluir outro passeio, é só chamar por aqui!',
    ].join('\n'),
  },
  {
    id: 'd1',
    title: '1 dia antes — Embarque amanhã',
    stage: 'd_menos_1',
    body: [
      'Olá, {primeiroNome}! Passando para confirmar o seu passeio de amanhã 🌴',
      '',
      '📍 *Passeio:* {passeio}',
      '📅 *Data:* {dataPasseio}{horarioTrecho}',
      '{blocoEmbarque}',
      '{blocoSaldo}',
      '{blocoVoucher}',
      'Qualquer dúvida para amanhã, estou à disposição!',
    ].join('\n'),
  },
  {
    id: 'hoje_vai',
    title: 'Hoje — Lembrete de embarque',
    stage: 'hoje_vai',
    body: [
      'Bom dia, {primeiroNome}! Chegou o dia do seu passeio *{passeio}*! ☀️',
      '',
      '{blocoEmbarque}',
      'Por favor, esteja pronto(a) alguns minutos antes do horário combinado. Qualquer imprevisto, nos avise por aqui!',
    ].join('\n'),
  },
  {
    id: 'hoje_foi',
    title: 'Hoje — Como está sendo / foi',
    stage: 'hoje_foi',
    body: [
      'Olá, {primeiroNome}! Tudo certo com o seu passeio *{passeio}* hoje? 😊',
      '',
      'Espero que esteja aproveitando muito! Se precisar de suporte ou dicas para os próximos dias, pode contar com a gente.',
    ].join('\n'),
  },
  {
    id: 'd2',
    title: '2 dias depois — Avaliação',
    stage: 'd_mais_2',
    body: [
      'Olá, {primeiroNome}! Tudo bem? 🌴',
      '',
      'Esperamos que você tenha tido uma experiência incrível no passeio *{passeio}*!',
      '{blocoAvaliacao}',
      'Se ainda estiver por aqui ou quiser planejar os próximos passeios, estamos à disposição!',
    ].join('\n'),
  },
];

const STATUS_BADGE = {
  pendente: 'bg-n-alpha-2 text-n-slate-11',
  contatado: 'bg-blue-500/15 text-blue-700 dark:text-blue-300',
  concluido: 'bg-emerald-500/15 text-emerald-700 dark:text-emerald-300',
  ignorado: 'bg-n-alpha-2 text-n-slate-10',
};

const STATUS_TEXT = {
  pendente: 'Pendente',
  contatado: 'Contatado',
  concluido: 'Concluído',
  ignorado: 'Não necessita',
};

const loading = ref(false);
const syncingLabels = ref(false);
const shiftInfo = ref(null);
const errorMessage = ref('');
const toastMessage = ref('');

const dataBase = ref('');
const cards = ref([]);
const produtos = ref([]);

const viewMode = ref('kanban');
const stageFocus = ref('todas');
const filtersExpanded = ref(false);
const searchQuery = ref('');
const selectedProduct = ref('');
const statusFilter = ref('ativos');
const pendencyFilter = ref('todos');
const chatwootFilter = ref('todos');
const minHoursInput = ref('');

// Modal de resposta manual (1 a 1)
const activeCard = ref(null);
const selectedTemplateId = ref('d1');
const messageText = ref('');
const privateNote = ref(false);
const internalNotes = ref('');
const sending = ref(false);
const copied = ref(false);
const modalFeedback = ref(null);

const formatCurrency = val =>
  new Intl.NumberFormat('pt-BR', { style: 'currency', currency: 'BRL' }).format(
    Number(val || 0)
  );

const formatDateBR = iso => {
  if (!iso) return '';
  const [y, m, d] = iso.split('-');
  return y && m && d ? `${d}/${m}/${y}` : iso;
};

const shiftDateIso = (iso, days) => {
  if (!iso) return '';
  const [y, m, d] = iso.split('-').map(Number);
  return new Date(Date.UTC(y, m - 1, d + days)).toISOString().slice(0, 10);
};

const formatHoursAgo = hours => {
  if (hours === null || hours === undefined) return 'Sem histórico';
  if (hours < 1) return `${Math.max(1, Math.round(hours * 60))} min`;
  if (hours < 24) return `${Math.round(hours)}h`;
  const days = Math.floor(hours / 24);
  const rem = Math.round(hours % 24);
  return rem > 0 ? `${days}d ${rem}h` : `${days}d`;
};

const renderTemplate = (card, tpl) => {
  const firstName = (card.clienteNome || '').trim().split(/\s+/)[0] || '';
  const horarioTrecho = card.horarioSaida ? ` às *${card.horarioSaida}*` : '';
  const local = card.localEmbarqueNome || card.clienteHotel;
  const blocoEmbarque = local
    ? `🏨 *Local de embarque:* ${local}`
    : '🏨 *Local de embarque:* ainda não confirmado — poderia nos informar o nome do seu hotel/pousada?';
  const blocoSaldo =
    Number(card.saldoPendente) > 0.01
      ? `💳 *Saldo pendente:* ${formatCurrency(card.saldoPendente)}`
      : '';
  const blocoVoucher = card.linkVoucher
    ? `🎟️ *Voucher:* ${card.linkVoucher}`
    : '';
  const blocoAvaliacao = card.linkAvaliacao
    ? `⭐ Pode avaliar sua experiência em menos de 1 minuto?\n${card.linkAvaliacao}`
    : '⭐ Como foi a sua experiência com a nossa equipe?';

  return tpl.body
    .replaceAll('{primeiroNome}', firstName)
    .replaceAll('{passeio}', card.produtoNome || '')
    .replaceAll('{dataPasseio}', formatDateBR(card.dataSaida))
    .replaceAll('{horarioTrecho}', horarioTrecho)
    .replaceAll('{blocoEmbarque}', blocoEmbarque)
    .replaceAll('{blocoSaldo}', blocoSaldo)
    .replaceAll('{blocoVoucher}', blocoVoucher)
    .replaceAll('{blocoAvaliacao}', blocoAvaliacao)
    .replace(/\n{3,}/g, '\n\n')
    .trim();
};

const loadFunnel = async (customDate = null) => {
  loading.value = true;
  errorMessage.value = '';
  try {
    const params = customDate ? { data: customDate } : {};
    const res = await ViariPostSaleAPI.getFunnel(params);
    dataBase.value = res.dataBase;
    cards.value = res.cards || [];
    produtos.value = res.produtos || [];
  } catch (err) {
    errorMessage.value =
      err?.response?.data?.error?.mensagem ||
      'Não foi possível carregar o funil de pós-venda do Viari. Verifique a integração em Configurações → Integrações → Viari.';
  } finally {
    loading.value = false;
  }
};

const handleSyncLabels = async () => {
  syncingLabels.value = true;
  toastMessage.value = '';
  try {
    const res = await ViariPostSaleAPI.syncLabels({
      data: dataBase.value || undefined,
    });
    cards.value = res.cards || [];
    toastMessage.value = `Etiquetas sincronizadas em ${res.syncedLabelsCount || 0} conversa(s).`;
    setTimeout(() => {
      toastMessage.value = '';
    }, 4000);
  } catch (err) {
    errorMessage.value =
      err?.response?.data?.error?.mensagem ||
      'Falha ao sincronizar etiquetas no Chatwoot.';
  } finally {
    syncingLabels.value = false;
  }
};

const filteredCards = computed(() => {
  const q = searchQuery.value.trim().toLowerCase();
  const qDigits = q.replace(/\D/g, '');
  const minH = minHoursInput.value ? Number(minHoursInput.value) : null;

  return cards.value.filter(card => {
    if (stageFocus.value !== 'todas' && card.etapa !== stageFocus.value)
      return false;
    if (selectedProduct.value && card.produtoId !== selectedProduct.value)
      return false;
    if (
      statusFilter.value === 'ativos' &&
      card.atendimentoStatus === 'ignorado'
    )
      return false;
    if (
      statusFilter.value !== 'todos' &&
      statusFilter.value !== 'ativos' &&
      card.atendimentoStatus !== statusFilter.value
    )
      return false;

    if (
      pendencyFilter.value === 'saldo_pendente' &&
      Number(card.saldoPendente) <= 0.01
    )
      return false;
    if (
      pendencyFilter.value === 'sem_embarque' &&
      (card.localEmbarqueNome || card.clienteHotel)
    )
      return false;
    if (pendencyFilter.value === 'sem_avaliacao' && card.avaliacaoNota !== null)
      return false;

    const cw = card.chatwoot;
    if (chatwootFilter.value === 'sem_conversa' && cw) return false;
    if (
      chatwootFilter.value === 'aguardando_equipe' &&
      !cw?.aguardandoRespostaEquipe
    )
      return false;
    if (
      chatwootFilter.value === 'sem_interacao_2h' &&
      (cw?.horasSemInteracao == null || cw.horasSemInteracao < 2)
    )
      return false;
    if (
      chatwootFilter.value === 'sem_interacao_24h' &&
      (cw?.horasSemInteracao == null || cw.horasSemInteracao < 24)
    )
      return false;
    if (
      chatwootFilter.value === 'sem_interacao_48h' &&
      (cw?.horasSemInteracao == null || cw.horasSemInteracao < 48)
    )
      return false;
    if (
      chatwootFilter.value === 'sem_interacao_7d' &&
      (cw?.horasSemInteracao == null || cw.horasSemInteracao < 168)
    )
      return false;

    if (minH && Number.isFinite(minH) && minH > 0) {
      if (cw?.horasSemInteracao == null || cw.horasSemInteracao < minH)
        return false;
    }

    if (q) {
      const hay = [
        card.clienteNome,
        card.clienteTelefone,
        card.produtoNome,
        card.codigoOS,
        card.localEmbarqueNome,
        card.clienteHotel,
        cw?.assigneeName,
        cw?.lastMessageContent,
      ]
        .filter(Boolean)
        .join(' ')
        .toLowerCase();
      const matchDigits =
        qDigits.length >= 4 &&
        (card.clienteTelefone || '').replace(/\D/g, '').includes(qDigits);
      if (!hay.includes(q) && !matchDigits) return false;
    }

    return true;
  });
});

const visibleStages = computed(() =>
  stageFocus.value === 'todas'
    ? STAGES
    : STAGES.filter(s => s.id === stageFocus.value)
);

const activeFilterCount = computed(() => {
  let count = 0;
  if (selectedProduct.value) count += 1;
  if (statusFilter.value !== 'ativos') count += 1;
  if (pendencyFilter.value !== 'todos') count += 1;
  if (chatwootFilter.value !== 'todos') count += 1;
  if (minHoursInput.value) count += 1;
  return count;
});

const stageCounts = computed(() => {
  const map = {};
  STAGES.forEach(s => {
    const list = cards.value.filter(c => c.etapa === s.id);
    map[s.id] = {
      total: list.length,
      pendentes: list.filter(c => c.atendimentoStatus === 'pendente').length,
    };
  });
  return map;
});

const cardsByStage = stageId =>
  filteredCards.value.filter(c => c.etapa === stageId);

const patchCardLocal = (reservaId, etapa, patch) => {
  cards.value = cards.value.map(c =>
    c.reservaId === reservaId && c.etapa === etapa ? { ...c, ...patch } : c
  );
  if (
    activeCard.value &&
    activeCard.value.reservaId === reservaId &&
    activeCard.value.etapa === etapa
  ) {
    activeCard.value = { ...activeCard.value, ...patch };
  }
};

const openConversation = async card => {
  if (!card.chatwoot?.conversationId) return;
  try {
    const res = await ViariPostSaleAPI.claimConversation({
      conversationId: card.chatwoot.conversationId,
    });
    if (res?.team_id) {
      patchCardLocal(card.reservaId, card.etapa, {
        chatwoot: {
          ...card.chatwoot,
          teamId: res.team_id,
          teamName: res.team_name,
        },
      });
    }
  } catch {
    // Allow navigation fallback if user already has access (e.g. administrator).
  }
  router.push({
    name: 'inbox_conversation',
    params: {
      accountId: accountId.value,
      conversation_id: card.chatwoot.conversationId,
    },
  });
};

const openModal = card => {
  const tpl = TEMPLATES.find(t => t.stage === card.etapa) || TEMPLATES[0];
  activeCard.value = card;
  selectedTemplateId.value = tpl.id;
  messageText.value = renderTemplate(card, tpl);
  privateNote.value = false;
  internalNotes.value = card.atendimentoObservacoes || '';
  copied.value = false;
  modalFeedback.value = null;
};

const onTemplateChange = () => {
  if (!activeCard.value) return;
  const tpl = TEMPLATES.find(t => t.id === selectedTemplateId.value);
  if (tpl) messageText.value = renderTemplate(activeCard.value, tpl);
};

const markCardStatus = async (card, novoStatus, obs = undefined) => {
  sending.value = true;
  modalFeedback.value = null;
  try {
    const res = await ViariPostSaleAPI.markStage({
      reservaId: card.reservaId,
      etapa: card.etapa,
      status: novoStatus,
      observacoes: obs !== undefined ? obs : card.atendimentoObservacoes,
      chatwootConversationId: card.chatwoot?.conversationId || null,
      chatwootContactId: card.chatwoot?.contactId || null,
    });
    patchCardLocal(card.reservaId, card.etapa, {
      atendimentoStatus: res.status || novoStatus,
      atendimentoObservacoes:
        obs !== undefined ? obs : card.atendimentoObservacoes,
      tratadoPorNome: res.tratadoPorNome || null,
      tratadoEm: res.tratadoEm || null,
    });
    if (activeCard.value?.reservaId === card.reservaId) {
      modalFeedback.value = {
        type: 'ok',
        text: `Etapa marcada como "${STATUS_TEXT[novoStatus]}".`,
      };
    }
  } catch (err) {
    modalFeedback.value = {
      type: 'error',
      text:
        err?.response?.data?.error?.mensagem ||
        'Falha ao atualizar status no Viari.',
    };
  } finally {
    sending.value = false;
  }
};

const sendManualMessage = async () => {
  if (!activeCard.value?.chatwoot?.conversationId || !messageText.value.trim())
    return;
  sending.value = true;
  modalFeedback.value = null;
  try {
    const res = await ViariPostSaleAPI.sendManualMessage({
      reservaId: activeCard.value.reservaId,
      etapa: activeCard.value.etapa,
      conversationId: activeCard.value.chatwoot.conversationId,
      mensagem: messageText.value,
      notaPrivada: privateNote.value,
      observacoes: internalNotes.value || null,
    });
    if (!privateNote.value) {
      patchCardLocal(activeCard.value.reservaId, activeCard.value.etapa, {
        atendimentoStatus: res.mark?.status || 'contatado',
        atendimentoObservacoes: internalNotes.value || null,
        ultimaMensagemEnviadaEm: res.created_at,
      });
    }
    modalFeedback.value = {
      type: 'ok',
      text: privateNote.value
        ? 'Nota privada salva na conversa!'
        : 'Mensagem enviada manualmente na conversa!',
    };
  } catch (err) {
    modalFeedback.value = {
      type: 'error',
      text:
        err?.response?.data?.error?.mensagem ||
        'Não foi possível enviar a mensagem.',
    };
  } finally {
    sending.value = false;
  }
};

const copyText = async () => {
  try {
    await navigator.clipboard.writeText(messageText.value);
    copied.value = true;
    setTimeout(() => {
      copied.value = false;
    }, 2000);
  } catch {
    // ignore clipboard failure
  }
};

const clearFilters = () => {
  stageFocus.value = 'todas';
  searchQuery.value = '';
  selectedProduct.value = '';
  statusFilter.value = 'ativos';
  pendencyFilter.value = 'todos';
  chatwootFilter.value = 'todos';
  minHoursInput.value = '';
};

const loadShift = async (customDate = null) => {
  try {
    const params = customDate ? { data: customDate } : {};
    shiftInfo.value = await ViariPostSaleAPI.getShift(params);
  } catch {
    shiftInfo.value = null;
  }
};

onMounted(() => {
  loadFunnel();
  loadShift();
});
</script>

<template>
  <!-- eslint-disable vue/no-bare-strings-in-template, @intlify/vue-i18n/no-raw-text -->
  <div
    class="flex flex-col w-full h-full overflow-hidden bg-n-surface-1 px-4 pt-3 pb-3 gap-2.5"
  >
    <!-- Header compacto e alinhado -->
    <div class="shrink-0 flex flex-wrap items-center justify-between gap-2">
      <div class="flex items-baseline gap-2.5 min-w-0">
        <h1 class="text-lg font-semibold text-n-slate-12 truncate">
          Funil de Pós-Venda Viari
        </h1>
        <span class="text-xs text-n-slate-10 whitespace-nowrap">
          {{ filteredCards.length }} de {{ cards.length }}
        </span>
        <span
          v-if="shiftInfo?.available && shiftInfo?.plantonista_atual"
          data-testid="viari-active-shift-badge"
          class="inline-flex items-center gap-1.5 rounded-full bg-n-teal-3 px-2.5 py-0.5 text-xs font-medium text-n-teal-11 whitespace-nowrap"
        >
          <span class="i-lucide-clock size-3" />
          {{
            `Turno: ${shiftInfo.plantonista_atual.turno_nome || 'Escala'} (${shiftInfo.plantonista_atual.hora_inicio || ''}–${shiftInfo.plantonista_atual.hora_fim || ''}) · ${shiftInfo.plantonista_atual.chatwoot_agent_name || shiftInfo.plantonista_atual.nome}`
          }}
        </span>
      </div>

      <div class="flex flex-wrap items-center gap-2">
        <!-- Seletor de data perfeitamente alinhado com altura h-9 -->
        <div
          class="inline-flex items-center h-9 rounded-lg border border-n-weak bg-n-solid-2 overflow-hidden"
        >
          <button
            type="button"
            class="h-full w-8 inline-flex items-center justify-center text-n-slate-11 hover:bg-n-alpha-2 transition"
            title="Dia anterior"
            @click="loadFunnel(shiftDateIso(dataBase, -1))"
          >
            <span class="i-lucide-chevron-left size-4" />
          </button>
          <input
            v-model="dataBase"
            type="date"
            class="!m-0 !h-full !py-0 !px-2.5 !border-0 !border-x !border-n-weak !rounded-none !shadow-none !bg-transparent text-xs leading-none text-n-slate-12 focus:outline-none [color-scheme:light] dark:[color-scheme:dark]"
            @change="loadFunnel(dataBase)"
          />
          <button
            type="button"
            class="h-full w-8 inline-flex items-center justify-center text-n-slate-11 hover:bg-n-alpha-2 transition"
            title="Próximo dia"
            @click="loadFunnel(shiftDateIso(dataBase, 1))"
          >
            <span class="i-lucide-chevron-right size-4" />
          </button>
        </div>

        <button
          type="button"
          :disabled="syncingLabels || loading"
          class="h-9 px-3 inline-flex items-center rounded-lg border border-n-weak bg-n-solid-2 text-xs font-medium text-n-slate-12 hover:bg-n-alpha-2 disabled:opacity-50"
          @click="handleSyncLabels"
        >
          {{ syncingLabels ? 'Sincronizando…' : 'Sincronizar etiquetas' }}
        </button>

        <button
          type="button"
          :disabled="loading"
          class="h-9 px-3 inline-flex items-center rounded-lg border border-n-weak bg-n-solid-2 text-xs font-medium text-n-slate-12 hover:bg-n-alpha-2 disabled:opacity-50"
          @click="loadFunnel(dataBase)"
        >
          Atualizar
        </button>

        <div
          class="h-9 inline-flex items-center rounded-lg border border-n-weak bg-n-solid-2 p-0.5"
        >
          <button
            type="button"
            class="h-full px-3 rounded-md text-xs font-medium"
            :class="
              viewMode === 'kanban'
                ? 'bg-n-brand text-white'
                : 'text-n-slate-11'
            "
            @click="viewMode = 'kanban'"
          >
            Funil
          </button>
          <button
            type="button"
            class="h-full px-3 rounded-md text-xs font-medium"
            :class="
              viewMode === 'lista' ? 'bg-n-brand text-white' : 'text-n-slate-11'
            "
            @click="viewMode = 'lista'"
          >
            Lista
          </button>
        </div>
      </div>
    </div>

    <div
      v-if="toastMessage"
      class="shrink-0 rounded-lg border border-emerald-500/30 bg-emerald-500/10 px-3 py-2 text-xs font-medium text-emerald-700 dark:text-emerald-300"
    >
      {{ toastMessage }}
    </div>

    <div
      v-if="errorMessage"
      class="shrink-0 rounded-lg border border-red-500/30 bg-red-500/10 px-3 py-2 text-xs text-red-700 dark:text-red-300"
    >
      {{ errorMessage }}
    </div>

    <!-- Barra única compacta: etapas + busca + botão recolhível de filtros -->
    <div class="shrink-0 flex flex-col gap-2">
      <div class="flex flex-wrap items-center gap-2">
        <!-- Pills das 5 etapas -->
        <div class="flex items-center gap-1.5 overflow-x-auto flex-1 min-w-0">
          <button
            v-for="stage in STAGES"
            :key="stage.id"
            type="button"
            class="shrink-0 inline-flex items-center gap-2 px-2.5 py-1.5 rounded-lg border border-n-weak bg-n-solid-2 border-t-2 text-xs transition"
            :class="[
              stage.accent,
              stageFocus === stage.id
                ? 'ring-1 ring-n-brand border-n-brand'
                : 'hover:border-n-strong',
            ]"
            @click="stageFocus = stageFocus === stage.id ? 'todas' : stage.id"
          >
            <span class="font-medium text-n-slate-12">{{ stage.title }}</span>
            <span
              class="px-1.5 py-0.5 rounded-full text-[11px] font-semibold bg-n-alpha-2 text-n-slate-12"
            >
              {{ stageCounts[stage.id]?.total || 0 }}
            </span>
          </button>
        </div>

        <!-- Busca + Botão Filtros recolhível -->
        <div class="flex items-center gap-2 shrink-0">
          <input
            v-model="searchQuery"
            type="text"
            placeholder="Buscar cliente, telefone, OS, passeio..."
            class="!m-0 !h-8 !py-0 w-72 lg:w-80 px-3 rounded-lg border border-n-weak bg-n-solid-2 text-xs text-n-slate-12 focus:outline-none focus:border-n-brand"
          />

          <button
            type="button"
            class="h-8 px-2.5 inline-flex items-center gap-1.5 rounded-lg border text-xs font-medium transition"
            :class="
              filtersExpanded || activeFilterCount > 0
                ? 'border-n-brand bg-n-brand/10 text-n-brand'
                : 'border-n-weak bg-n-solid-2 text-n-slate-12 hover:bg-n-alpha-2'
            "
            @click="filtersExpanded = !filtersExpanded"
          >
            <span class="i-lucide-sliders-horizontal size-3.5" />
            <span>Filtros</span>
            <span
              v-if="activeFilterCount > 0"
              class="px-1.5 rounded-full bg-n-brand text-white text-[10px]"
            >
              {{ activeFilterCount }}
            </span>
          </button>

          <button
            v-if="
              activeFilterCount > 0 || searchQuery || stageFocus !== 'todas'
            "
            type="button"
            class="h-8 px-2 rounded-lg border border-n-weak text-xs text-n-slate-11 hover:bg-n-alpha-2"
            title="Limpar filtros"
            @click="clearFilters"
          >
            Limpar
          </button>
        </div>
      </div>

      <!-- Painel recolhível de filtros avançados -->
      <div
        v-if="filtersExpanded"
        class="rounded-xl border border-n-weak bg-n-solid-2 p-2.5 flex flex-wrap items-center gap-2"
      >
        <select
          v-model="chatwootFilter"
          class="!m-0 !h-8 !py-0 px-2.5 rounded-lg border border-n-weak bg-n-solid-1 text-xs text-n-slate-12"
        >
          <option value="todos">Conversa: Todas</option>
          <option value="aguardando_equipe">
            Aguardando resposta da equipe
          </option>
          <option value="sem_interacao_2h">Sem interação há +2h</option>
          <option value="sem_interacao_24h">Sem interação há +24h</option>
          <option value="sem_interacao_48h">Sem interação há +48h</option>
          <option value="sem_interacao_7d">Sem interação há +7 dias</option>
          <option value="sem_conversa">Sem conversa vinculada</option>
        </select>

        <input
          v-model="minHoursInput"
          type="number"
          min="1"
          placeholder="Sem msg há +Xh"
          class="!m-0 !h-8 !py-0 w-36 px-2.5 rounded-lg border border-n-weak bg-n-solid-1 text-xs text-n-slate-12"
        />

        <select
          v-model="statusFilter"
          class="!m-0 !h-8 !py-0 px-2.5 rounded-lg border border-n-weak bg-n-solid-1 text-xs text-n-slate-12"
        >
          <option value="ativos">Status: Ativos (sem dispensados)</option>
          <option value="pendente">Somente Pendentes</option>
          <option value="contatado">Contatados</option>
          <option value="concluido">Concluídos</option>
          <option value="ignorado">Não necessita (Dispensados)</option>
          <option value="todos">Todos (incluindo dispensados)</option>
        </select>

        <select
          v-model="selectedProduct"
          class="!m-0 !h-8 !py-0 px-2.5 rounded-lg border border-n-weak bg-n-solid-1 text-xs text-n-slate-12"
        >
          <option value="">Todos os passeios</option>
          <option v-for="p in produtos" :key="p.id" :value="p.id">
            {{ p.nome }}
          </option>
        </select>

        <select
          v-model="pendencyFilter"
          class="!m-0 !h-8 !py-0 px-2.5 rounded-lg border border-n-weak bg-n-solid-1 text-xs text-n-slate-12"
        >
          <option value="todos">Pendências: Todas</option>
          <option value="saldo_pendente">Com saldo pendente</option>
          <option value="sem_embarque">Sem local de embarque</option>
          <option value="sem_avaliacao">Ainda sem avaliação</option>
        </select>
      </div>
    </div>

    <div
      v-if="loading"
      class="flex-1 flex items-center justify-center text-sm text-n-slate-11"
    >
      Carregando funil de pós-venda do Viari…
    </div>

    <!-- Visão Funil Kanban ocupando 100% da altura restante -->
    <div
      v-else-if="viewMode === 'kanban'"
      class="flex-1 min-h-0 flex gap-3 overflow-x-auto pb-1 items-stretch"
    >
      <div
        v-for="stage in visibleStages"
        :key="stage.id"
        class="h-full min-h-0 min-w-[290px] flex-1 max-w-[360px] rounded-xl border border-n-weak bg-n-solid-2 border-t-4 flex flex-col"
        :class="stage.accent"
      >
        <div
          class="px-3.5 py-3 border-b border-n-weak flex items-center justify-between"
        >
          <div>
            <h2 class="text-sm font-semibold text-n-slate-12">
              {{ stage.title }}
            </h2>
            <p class="text-[11px] text-n-slate-10">
              {{ formatDateBR(shiftDateIso(dataBase, stage.offset)) }} ·
              {{ stage.label }}
            </p>
          </div>
          <span
            class="px-2 py-0.5 rounded-full text-xs font-semibold bg-n-alpha-2 text-n-slate-12"
          >
            {{ cardsByStage(stage.id).length }}
          </span>
        </div>

        <div class="p-2.5 space-y-2.5 overflow-y-auto flex-1">
          <div
            v-if="cardsByStage(stage.id).length === 0"
            class="text-center py-10 text-xs text-n-slate-10"
          >
            Nenhum cliente nesta etapa.
          </div>

          <div
            v-for="card in cardsByStage(stage.id)"
            :key="`${card.reservaId}-${card.etapa}`"
            class="rounded-lg border border-n-weak bg-n-solid-1 p-3 space-y-2.5"
          >
            <div class="flex items-start justify-between gap-2">
              <div class="min-w-0">
                <p class="text-sm font-semibold text-n-slate-12 truncate">
                  {{ card.clienteNome }}
                </p>
                <p class="text-xs text-n-slate-11 truncate">
                  {{ card.produtoNome
                  }}{{ card.horarioSaida ? ` · ${card.horarioSaida}` : '' }}
                </p>
              </div>
              <span
                class="shrink-0 text-[10px] font-medium px-2 py-0.5 rounded-full"
                :class="STATUS_BADGE[card.atendimentoStatus]"
              >
                {{ STATUS_TEXT[card.atendimentoStatus] }}
              </span>
            </div>

            <div class="flex flex-wrap gap-1.5 text-[11px]">
              <span
                v-if="card.codigoOS"
                class="px-1.5 py-0.5 rounded bg-n-alpha-2 text-n-slate-11 font-mono"
              >
                {{ card.codigoOS }}
              </span>
              <span class="px-1.5 py-0.5 rounded bg-n-alpha-2 text-n-slate-11">
                {{ card.qtdPax }} PAX
              </span>
              <span
                v-if="Number(card.saldoPendente) > 0.01"
                class="px-1.5 py-0.5 rounded bg-red-500/15 text-red-700 dark:text-red-300 font-medium"
              >
                Falta {{ formatCurrency(card.saldoPendente) }}
              </span>
              <span
                v-else
                class="px-1.5 py-0.5 rounded bg-emerald-500/15 text-emerald-700 dark:text-emerald-300"
              >
                Pago
              </span>
              <span
                v-if="card.avaliacaoNota !== null"
                class="px-1.5 py-0.5 rounded bg-amber-500/15 text-amber-700 dark:text-amber-300 font-medium"
              >
                ★ {{ card.avaliacaoNota }}/5
              </span>
            </div>

            <p class="text-[11px] text-n-slate-11 truncate">
              🏨
              {{
                card.localEmbarqueNome ||
                card.clienteHotel ||
                'Embarque não informado'
              }}
            </p>

            <!-- Status da conversa local no Chatwoot -->
            <div
              v-if="card.chatwoot"
              class="rounded-md px-2.5 py-1.5 text-[11px] border"
              :class="
                card.chatwoot.aguardandoRespostaEquipe
                  ? 'bg-rose-500/10 border-rose-500/30 text-rose-700 dark:text-rose-300'
                  : 'bg-n-alpha-1 border-n-weak text-n-slate-11'
              "
            >
              <div class="flex items-center justify-between gap-2 font-medium">
                <span>
                  {{
                    card.chatwoot.aguardandoRespostaEquipe
                      ? 'Aguardando equipe'
                      : `Últ. msg há ${formatHoursAgo(card.chatwoot.horasSemInteracao)}`
                  }}
                </span>
                <span class="opacity-75">
                  #{{ card.chatwoot.conversationId }}
                </span>
              </div>
              <p
                v-if="card.chatwoot.lastMessageContent"
                class="mt-1 line-clamp-2 opacity-85"
              >
                {{ card.chatwoot.lastMessageContent }}
              </p>
            </div>
            <p v-else class="text-[11px] text-n-slate-10">
              Sem conversa vinculada ({{
                card.clienteTelefone || 'sem telefone'
              }})
            </p>

            <div class="pt-2 border-t border-n-weak flex items-center gap-1.5">
              <button
                type="button"
                class="flex-1 h-8 px-2.5 rounded-lg bg-n-brand text-white text-xs font-medium hover:opacity-90"
                @click="openModal(card)"
              >
                Responder / Enviar
              </button>
              <button
                v-if="card.chatwoot?.conversationId"
                type="button"
                class="h-8 px-2.5 rounded-lg border border-n-weak text-xs text-n-slate-12 hover:bg-n-alpha-2"
                title="Abrir conversa no Chatwoot"
                @click="openConversation(card)"
              >
                Chat
              </button>
              <button
                v-if="card.atendimentoStatus !== 'concluido'"
                type="button"
                class="h-8 px-2 rounded-lg border border-n-weak text-xs text-emerald-700 dark:text-emerald-300 hover:bg-n-alpha-2"
                title="Marcar concluído"
                @click="markCardStatus(card, 'concluido')"
              >
                ✓
              </button>
              <button
                type="button"
                class="h-8 px-2 rounded-lg border border-n-weak text-[11px] text-n-slate-11 hover:bg-n-alpha-2"
                :title="
                  card.atendimentoStatus === 'ignorado'
                    ? 'Restaurar para o funil'
                    : 'Cliente não necessita de pós-venda'
                "
                @click="
                  markCardStatus(
                    card,
                    card.atendimentoStatus === 'ignorado'
                      ? 'pendente'
                      : 'ignorado'
                  )
                "
              >
                {{
                  card.atendimentoStatus === 'ignorado'
                    ? 'Restaurar'
                    : 'Não necessita'
                }}
              </button>
            </div>
          </div>
        </div>
      </div>
    </div>

    <!-- Visão Lista ocupando 100% da altura restante -->
    <div
      v-else
      class="flex-1 min-h-0 rounded-xl border border-n-weak bg-n-solid-2 overflow-auto"
    >
      <div
        v-if="filteredCards.length === 0"
        class="text-center py-12 text-sm text-n-slate-10"
      >
        Nenhum atendimento encontrado.
      </div>
      <table v-else class="w-full text-sm">
        <thead class="border-b border-n-weak text-xs text-n-slate-11">
          <tr>
            <th class="px-4 py-3 text-left">Etapa</th>
            <th class="px-4 py-3 text-left">Cliente</th>
            <th class="px-4 py-3 text-left">Passeio</th>
            <th class="px-4 py-3 text-right">Saldo</th>
            <th class="px-4 py-3 text-left">Conversa</th>
            <th class="px-4 py-3 text-left">Status</th>
            <th class="px-4 py-3 text-right">Ações</th>
          </tr>
        </thead>
        <tbody class="divide-y divide-n-weak">
          <tr
            v-for="card in filteredCards"
            :key="`${card.reservaId}-${card.etapa}`"
          >
            <td class="px-4 py-3 text-xs font-medium text-n-slate-12">
              {{ STAGES.find(s => s.id === card.etapa)?.title }}
            </td>
            <td class="px-4 py-3">
              <p class="font-medium text-n-slate-12">{{ card.clienteNome }}</p>
              <p class="text-xs text-n-slate-10">
                {{ card.clienteTelefone || '—' }}
              </p>
            </td>
            <td class="px-4 py-3">
              <p class="text-n-slate-12">{{ card.produtoNome }}</p>
              <p class="text-xs text-n-slate-10">
                {{ formatDateBR(card.dataSaida)
                }}{{ card.horarioSaida ? ` · ${card.horarioSaida}` : '' }} ·
                {{ card.qtdPax }} PAX
              </p>
            </td>
            <td class="px-4 py-3 text-right font-mono text-xs">
              <span
                v-if="Number(card.saldoPendente) > 0.01"
                class="text-red-600 font-semibold"
              >
                {{ formatCurrency(card.saldoPendente) }}
              </span>
              <span v-else class="text-emerald-600">Pago</span>
            </td>
            <td class="px-4 py-3 text-xs">
              <template v-if="card.chatwoot">
                <p
                  :class="
                    card.chatwoot.aguardandoRespostaEquipe
                      ? 'text-rose-600 font-medium'
                      : 'text-n-slate-11'
                  "
                >
                  {{
                    card.chatwoot.aguardandoRespostaEquipe
                      ? 'Aguardando equipe'
                      : `Há ${formatHoursAgo(card.chatwoot.horasSemInteracao)}`
                  }}
                </p>
                <button
                  type="button"
                  class="text-n-brand hover:underline text-[11px]"
                  @click="openConversation(card)"
                >
                  Abrir #{{ card.chatwoot.conversationId }}
                </button>
              </template>
              <span v-else class="text-n-slate-10">Sem conversa</span>
            </td>
            <td class="px-4 py-3">
              <span
                class="text-xs font-medium px-2 py-0.5 rounded-full"
                :class="STATUS_BADGE[card.atendimentoStatus]"
              >
                {{ STATUS_TEXT[card.atendimentoStatus] }}
              </span>
            </td>
            <td class="px-4 py-3 text-right">
              <button
                type="button"
                class="h-8 px-3 rounded-lg bg-n-brand text-white text-xs font-medium"
                @click="openModal(card)"
              >
                Responder
              </button>
            </td>
          </tr>
        </tbody>
      </table>
    </div>

    <!-- Modal de Envio Manual 1 a 1 -->
    <div
      v-if="activeCard"
      class="fixed inset-0 z-50 bg-black/50 flex items-center justify-center p-4"
      @click="activeCard = null"
    >
      <div
        class="bg-n-solid-2 border border-n-weak rounded-2xl shadow-2xl w-full max-w-2xl max-h-[90vh] flex flex-col overflow-hidden"
        @click.stop
      >
        <div
          class="px-5 py-4 border-b border-n-weak flex items-start justify-between gap-4"
        >
          <div>
            <h2 class="text-base font-semibold text-n-slate-12">
              {{ activeCard.clienteNome }}
            </h2>
            <p class="text-xs text-n-slate-11 mt-0.5">
              {{ activeCard.produtoNome }} ·
              {{ formatDateBR(activeCard.dataSaida) }}
              {{
                activeCard.horarioSaida ? `às ${activeCard.horarioSaida}` : ''
              }}
              · {{ activeCard.qtdPax }} PAX
            </p>
          </div>
          <button
            type="button"
            class="text-n-slate-10 hover:text-n-slate-12 text-lg leading-none"
            @click="activeCard = null"
          >
            ✕
          </button>
        </div>

        <div class="p-5 overflow-y-auto space-y-4">
          <div class="grid grid-cols-1 sm:grid-cols-2 gap-3 text-xs">
            <div
              class="rounded-lg border border-n-weak bg-n-solid-1 p-3 space-y-1"
            >
              <p class="font-semibold text-n-slate-12">Viari</p>
              <p class="text-n-slate-11">
                <strong>Telefone:</strong>
                {{ activeCard.clienteTelefone || '—' }}
              </p>
              <p class="text-n-slate-11">
                <strong>Embarque:</strong>
                {{
                  activeCard.localEmbarqueNome ||
                  activeCard.clienteHotel ||
                  'Não informado'
                }}
              </p>
              <p class="text-n-slate-11">
                <strong>Saldo:</strong>
                {{
                  Number(activeCard.saldoPendente) > 0.01
                    ? formatCurrency(activeCard.saldoPendente)
                    : 'Quitado'
                }}
              </p>
            </div>
            <div
              class="rounded-lg border border-n-weak bg-n-solid-1 p-3 space-y-1"
            >
              <p class="font-semibold text-n-slate-12">Conversa no Chatwoot</p>
              <template v-if="activeCard.chatwoot">
                <p class="text-n-slate-11">
                  <strong>#{{ activeCard.chatwoot.conversationId }}</strong> ({{
                    activeCard.chatwoot.status
                  }})
                </p>
                <p class="text-n-slate-11">
                  <strong>Última interação:</strong> há
                  {{ formatHoursAgo(activeCard.chatwoot.horasSemInteracao) }}
                </p>
                <p
                  v-if="activeCard.chatwoot.lastMessageContent"
                  class="text-n-slate-10 italic line-clamp-2"
                >
                  "{{ activeCard.chatwoot.lastMessageContent }}"
                </p>
              </template>
              <p v-else class="text-n-slate-10">
                Nenhuma conversa localizada para este cliente.
              </p>
            </div>
          </div>

          <div class="space-y-2">
            <div class="flex items-center justify-between gap-2">
              <label class="text-xs font-semibold text-n-slate-12">
                Mensagem manual (revise antes de enviar)
              </label>
              <select
                v-model="selectedTemplateId"
                class="h-8 px-2.5 rounded-lg border border-n-weak bg-n-solid-1 text-xs text-n-slate-12"
                @change="onTemplateChange"
              >
                <option v-for="t in TEMPLATES" :key="t.id" :value="t.id">
                  {{ t.title }}
                </option>
              </select>
            </div>

            <textarea
              v-model="messageText"
              rows="7"
              class="w-full rounded-xl border border-n-weak bg-n-solid-1 p-3 text-sm text-n-slate-12 focus:outline-none"
            />

            <label
              v-if="activeCard.chatwoot?.conversationId"
              class="inline-flex items-center gap-2 text-xs text-n-slate-11 cursor-pointer"
            >
              <input v-model="privateNote" type="checkbox" />
              Enviar como <strong>nota privada</strong> (interna)
            </label>
          </div>

          <div class="grid grid-cols-1 sm:grid-cols-2 gap-3">
            <div>
              <label class="block text-xs font-semibold text-n-slate-12 mb-1">
                Observação interna
              </label>
              <input
                v-model="internalNotes"
                type="text"
                placeholder="Ex.: embarque confirmado às 08h"
                class="w-full h-9 px-3 rounded-lg border border-n-weak bg-n-solid-1 text-sm text-n-slate-12"
              />
            </div>
            <div>
              <label class="block text-xs font-semibold text-n-slate-12 mb-1">
                Status no Viari
              </label>
              <div class="flex gap-1.5">
                <button
                  v-for="st in [
                    'pendente',
                    'contatado',
                    'concluido',
                    'ignorado',
                  ]"
                  :key="st"
                  type="button"
                  :disabled="sending"
                  class="flex-1 h-9 rounded-lg text-xs font-medium border border-n-weak"
                  :class="
                    activeCard.atendimentoStatus === st
                      ? 'bg-n-brand text-white border-n-brand'
                      : 'bg-n-solid-1 text-n-slate-12'
                  "
                  @click="markCardStatus(activeCard, st, internalNotes)"
                >
                  {{ STATUS_TEXT[st] }}
                </button>
              </div>
            </div>
          </div>

          <div
            v-if="modalFeedback"
            class="rounded-lg px-3 py-2 text-xs font-medium"
            :class="
              modalFeedback.type === 'ok'
                ? 'bg-emerald-500/15 text-emerald-700 dark:text-emerald-300'
                : 'bg-red-500/15 text-red-700 dark:text-red-300'
            "
          >
            {{ modalFeedback.text }}
          </div>
        </div>

        <div
          class="px-5 py-3.5 border-t border-n-weak flex flex-wrap items-center justify-between gap-2"
        >
          <div class="flex items-center gap-2">
            <button
              type="button"
              class="h-9 px-3 rounded-lg border border-n-weak bg-n-solid-1 text-xs font-medium text-n-slate-12"
              @click="copyText"
            >
              {{ copied ? 'Copiado!' : 'Copiar texto' }}
            </button>
            <button
              v-if="activeCard.chatwoot?.conversationId"
              type="button"
              class="h-9 px-3 rounded-lg border border-n-weak bg-n-solid-1 text-xs font-medium text-n-slate-12"
              @click="openConversation(activeCard)"
            >
              Abrir conversa
            </button>
          </div>

          <button
            v-if="activeCard.chatwoot?.conversationId"
            type="button"
            :disabled="sending || !messageText.trim()"
            class="h-9 px-4 rounded-lg bg-n-brand text-white text-xs font-semibold disabled:opacity-50"
            @click="sendManualMessage"
          >
            {{
              sending
                ? 'Enviando…'
                : privateNote
                  ? 'Salvar nota privada'
                  : 'Enviar na conversa'
            }}
          </button>
        </div>
      </div>
    </div>
  </div>
</template>
