<script setup>
import { ref, computed, onMounted, nextTick } from 'vue';
import { useMapGetter } from 'dashboard/composables/store';
import ViariFollowUpAPI from 'dashboard/api/integrations/viariFollowUp';

const accountId = useMapGetter('getCurrentAccountId');

const CUSTOM_PRESETS_KEY = 'viari_follow_up_custom_presets_v1';

const BUCKETS = [
  {
    id: 'h24_48',
    title: '24h a 48h',
    subtitle: 'Follow-up quente',
    accent: 'border-t-sky-500',
  },
  {
    id: 'd2_5',
    title: '2 a 5 dias',
    subtitle: 'Retomar negociação',
    accent: 'border-t-amber-500',
  },
  {
    id: 'd5_7',
    title: '5 a 7 dias',
    subtitle: 'Alerta de esfriamento',
    accent: 'border-t-orange-500',
  },
  {
    id: 'd7_plus',
    title: '+7 dias',
    subtitle: 'Resgate / reativação',
    accent: 'border-t-rose-500',
  },
];

const INACTIVE_WEEKLY_BUCKETS = [
  {
    id: 'w1',
    title: '1 semana',
    subtitle: '7 a 14 dias sem retorno',
    accent: 'border-t-amber-500',
  },
  {
    id: 'w2',
    title: '2 semanas',
    subtitle: '14 a 21 dias sem retorno',
    accent: 'border-t-orange-500',
  },
  {
    id: 'w2_plus',
    title: '+2 semanas',
    subtitle: '21 a 30 dias (pré-encerramento)',
    accent: 'border-t-rose-500',
  },
];

const TEMPLATES = [
  {
    id: 'followup_orcamento',
    title: 'Orçamento sem resposta',
    body: [
      'Olá, {primeiroNome}! Tudo bem? 😊',
      '',
      'Passando para saber se você conseguiu dar uma olhada no orçamento que enviamos para a sua viagem a Porto Seguro.',
      'Se quiser ajustar algum passeio, data ou forma de pagamento, é só me chamar por aqui!',
    ].join('\n'),
  },
  {
    id: 'followup_5d',
    title: 'Retomada (5+ dias sem atividade)',
    body: [
      'Olá, {primeiroNome}! Tudo bem? 🌴',
      '',
      'Vi aqui que ficamos alguns dias sem nos falar. Ainda posso te ajudar a montar ou fechar seus passeios em Porto Seguro?',
      'Qualquer dúvida, estou por aqui!',
    ].join('\n'),
  },
  {
    id: 'followup_resgate',
    title: 'Resgate gentil (+7 dias)',
    body: [
      'Oi, {primeiroNome}! Tudo certo com o planejamento da sua viagem? ☀️',
      '',
      'Se ainda precisar de ajuda com passeios, transfers ou dicas de roteiro em Porto Seguro, pode contar com a nossa equipe!',
    ].join('\n'),
  },
];

const loading = ref(false);
const errorMessage = ref('');
const cards = ref([]);
const totalMatching = ref(0);
const meta = ref({
  labels: [],
  defaultExcludedLabels: [],
  agents: [],
  inboxes: [],
  teams: [],
});

const viewMode = ref('kanban');
const funnelMode = ref('standard');
const bucketFocus = ref('todos');
const filtersExpanded = ref(false);
const searchQuery = ref('');

// Filtros do servidor (alinhados ao filtro nativo do Chatwoot)
const statusFilter = ref('open');
const basisFilter = ref('last_activity');
const directionFilter = ref('all');
const minHoursFilter = ref(24);
const lastActivityBefore = ref('');
const lastActivityAfter = ref('');
const createdBefore = ref('');
const createdAfter = ref('');
const assigneeFilter = ref('');
const inboxFilter = ref('');
const teamFilter = ref('');
const includeDismissed = ref(false);
const excludedLabels = ref([]);
const includedLabels = ref([]);
const labelToExclude = ref('');
const labelToInclude = ref('');

// Filtros rápidos salvos pelo usuário
const activePresetId = ref('all_24h');
const customPresets = ref([]);
const newPresetName = ref('');
const showSavePreset = ref(false);

// Drawer lateral de pré-visualização + envio manual 1 a 1 (sem sair da tela)
const activeCard = ref(null);
const previewMessages = ref([]);
const previewLoading = ref(false);
const previewScrollEl = ref(null);
const selectedTemplateId = ref('followup_orcamento');
const messageText = ref('');
const privateNote = ref(false);
const sending = ref(false);
const copied = ref(false);
const modalFeedback = ref(null);

const loadCustomPresets = () => {
  try {
    const raw = localStorage.getItem(CUSTOM_PRESETS_KEY);
    if (raw) customPresets.value = JSON.parse(raw);
  } catch {
    customPresets.value = [];
  }
};

const persistCustomPresets = () => {
  try {
    localStorage.setItem(
      CUSTOM_PRESETS_KEY,
      JSON.stringify(customPresets.value)
    );
  } catch {
    // ignore storage errors
  }
};

const findMatchingLabels = patterns => {
  return (meta.value.labels || [])
    .map(l => l.title)
    .filter(title =>
      patterns.some(pat => title.toLowerCase().includes(pat.toLowerCase()))
    );
};

const formatHoursAgo = hours => {
  if (hours === null || hours === undefined) return '—';
  if (hours < 1) return `${Math.max(1, Math.round(hours * 60))} min`;
  if (hours < 24) return `${Math.round(hours)}h`;
  const days = Math.floor(hours / 24);
  const rem = Math.round(hours % 24);
  return rem > 0 ? `${days}d ${rem}h` : `${days}d`;
};

const fetchFunnel = async () => {
  loading.value = true;
  errorMessage.value = '';
  try {
    const res = await ViariFollowUpAPI.getFunnel({
      status: statusFilter.value,
      basis: basisFilter.value,
      direction: directionFilter.value,
      mode: funnelMode.value,
      min_hours:
        minHoursFilter.value !== '' && minHoursFilter.value !== null
          ? minHoursFilter.value
          : undefined,
      last_activity_before: lastActivityBefore.value || undefined,
      last_activity_after: lastActivityAfter.value || undefined,
      created_before: createdBefore.value || undefined,
      created_after: createdAfter.value || undefined,
      assignee_id: assigneeFilter.value || undefined,
      inbox_id: inboxFilter.value || undefined,
      team_id: teamFilter.value || undefined,
      include_dismissed: includeDismissed.value ? 'true' : undefined,
      excluded_labels: excludedLabels.value.join(',') || undefined,
      included_labels: includedLabels.value.join(',') || undefined,
    });
    cards.value = res.cards || [];
    totalMatching.value = res.totalMatching ?? cards.value.length;
    if (res.meta) meta.value = res.meta;
  } catch (err) {
    errorMessage.value =
      err?.response?.data?.error?.mensagem ||
      'Não foi possível carregar o funil de follow-up.';
  } finally {
    loading.value = false;
  }
};

const onLastActivityBeforeChange = () => {
  if (lastActivityBefore.value) {
    minHoursFilter.value = 0;
    basisFilter.value = 'last_activity';
  }
  activePresetId.value = '';
  fetchFunnel();
};

const applyBuiltInPreset = async presetId => {
  activePresetId.value = presetId;
  bucketFocus.value = 'todos';
  lastActivityBefore.value = '';

  const paidAndBooked = findMatchingLabels([
    'pago',
    'pagamento',
    'reserva',
    'viari-os',
  ]);
  const quoteLabels = findMatchingLabels(['orcamento', 'orçamento']);

  if (presetId === 'five_days_no_paid') {
    statusFilter.value = 'open';
    basisFilter.value = 'last_activity';
    directionFilter.value = 'all';
    minHoursFilter.value = 120;
    excludedLabels.value = paidAndBooked;
    includedLabels.value = [];
  } else if (presetId === 'quote_no_reply') {
    statusFilter.value = 'open';
    basisFilter.value = 'team_message';
    directionFilter.value = 'no_customer_reply';
    minHoursFilter.value = 24;
    excludedLabels.value = paidAndBooked;
    includedLabels.value = quoteLabels;
  } else if (presetId === 'awaiting_team') {
    statusFilter.value = 'open';
    basisFilter.value = 'last_activity';
    directionFilter.value = 'no_team_reply';
    minHoursFilter.value = 24;
    excludedLabels.value = [];
    includedLabels.value = [];
  } else {
    statusFilter.value = 'open';
    basisFilter.value = 'team_message';
    directionFilter.value = 'all';
    minHoursFilter.value = 24;
    excludedLabels.value = findMatchingLabels(['pago', 'pagamento']);
    includedLabels.value = [];
  }

  await fetchFunnel();
};

const applyCustomPreset = async preset => {
  activePresetId.value = preset.id;
  statusFilter.value = preset.status || 'open';
  basisFilter.value = preset.basis || 'team_message';
  directionFilter.value = preset.direction || 'all';
  minHoursFilter.value = preset.minHours ?? 24;
  lastActivityBefore.value = preset.lastActivityBefore || '';
  assigneeFilter.value = preset.assigneeId || '';
  inboxFilter.value = preset.inboxId || '';
  excludedLabels.value = [...(preset.excludedLabels || [])];
  includedLabels.value = [...(preset.includedLabels || [])];
  await fetchFunnel();
};

const saveCurrentAsPreset = () => {
  const name = newPresetName.value.trim();
  if (!name) return;
  const preset = {
    id: `custom_${Date.now()}`,
    name,
    status: statusFilter.value,
    basis: basisFilter.value,
    direction: directionFilter.value,
    minHours: Number(minHoursFilter.value || 0),
    lastActivityBefore: lastActivityBefore.value,
    assigneeId: assigneeFilter.value,
    inboxId: inboxFilter.value,
    excludedLabels: [...excludedLabels.value],
    includedLabels: [...includedLabels.value],
  };
  customPresets.value = [...customPresets.value, preset];
  persistCustomPresets();
  activePresetId.value = preset.id;
  newPresetName.value = '';
  showSavePreset.value = false;
};

const removeCustomPreset = id => {
  customPresets.value = customPresets.value.filter(p => p.id !== id);
  persistCustomPresets();
  if (activePresetId.value === id) activePresetId.value = '';
};

const addExcludedLabel = () => {
  const val = labelToExclude.value;
  if (!val || excludedLabels.value.includes(val)) return;
  excludedLabels.value = [...excludedLabels.value, val];
  includedLabels.value = includedLabels.value.filter(l => l !== val);
  labelToExclude.value = '';
  activePresetId.value = '';
  fetchFunnel();
};

const removeExcludedLabel = title => {
  excludedLabels.value = excludedLabels.value.filter(l => l !== title);
  activePresetId.value = '';
  fetchFunnel();
};

const addIncludedLabel = () => {
  const val = labelToInclude.value;
  if (!val || includedLabels.value.includes(val)) return;
  includedLabels.value = [...includedLabels.value, val];
  excludedLabels.value = excludedLabels.value.filter(l => l !== val);
  labelToInclude.value = '';
  activePresetId.value = '';
  fetchFunnel();
};

const removeIncludedLabel = title => {
  includedLabels.value = includedLabels.value.filter(l => l !== title);
  activePresetId.value = '';
  fetchFunnel();
};

const filteredCards = computed(() => {
  const q = searchQuery.value.trim().toLowerCase();
  const qDigits = q.replace(/\D/g, '');
  return cards.value.filter(card => {
    if (bucketFocus.value !== 'todos' && card.bucket !== bucketFocus.value)
      return false;
    if (!q) return true;
    const hay = [
      card.contactName,
      card.contactPhone,
      card.assigneeName,
      card.inboxName,
      card.ultimaMsgConteudo,
      ...(card.labels || []),
    ]
      .filter(Boolean)
      .join(' ')
      .toLowerCase();
    const matchDigits =
      qDigits.length >= 4 &&
      (card.contactPhone || '').replace(/\D/g, '').includes(qDigits);
    return hay.includes(q) || matchDigits;
  });
});

const activeBuckets = computed(() =>
  funnelMode.value === 'inactive_weekly' ? INACTIVE_WEEKLY_BUCKETS : BUCKETS
);

const switchFunnelMode = async nextMode => {
  if (funnelMode.value === nextMode) return;
  funnelMode.value = nextMode;
  bucketFocus.value = 'todos';
  if (nextMode === 'inactive_weekly') {
    activePresetId.value = 'inactive_7d';
    statusFilter.value = 'open';
    basisFilter.value = 'last_activity';
    minHoursFilter.value = 168;
    const postSale = (meta.value.teams || []).find(team =>
      String(team.name || '')
        .toLowerCase()
        .includes('pós')
    );
    if (postSale) teamFilter.value = String(postSale.id);
  } else {
    teamFilter.value = '';
    minHoursFilter.value = 24;
  }
  await fetchFunnel();
};

const visibleBuckets = computed(() =>
  bucketFocus.value === 'todos'
    ? activeBuckets.value
    : activeBuckets.value.filter(b => b.id === bucketFocus.value)
);

const bucketCounts = computed(() => {
  const map = {};
  activeBuckets.value.forEach(b => {
    map[b.id] = filteredCards.value.filter(c => c.bucket === b.id).length;
  });
  return map;
});

const cardsByBucket = bucketId =>
  filteredCards.value.filter(c => c.bucket === bucketId);

const activeFilterCount = computed(() => {
  let count = excludedLabels.value.length + includedLabels.value.length;
  if (lastActivityBefore.value) count += 1;
  if (lastActivityAfter.value) count += 1;
  if (createdBefore.value) count += 1;
  if (createdAfter.value) count += 1;
  if (assigneeFilter.value) count += 1;
  if (inboxFilter.value) count += 1;
  if (teamFilter.value) count += 1;
  if (directionFilter.value !== 'all') count += 1;
  return count;
});

const conversationUrl = conversationId =>
  `/app/accounts/${accountId.value}/conversations/${conversationId}`;

const formatMsgTime = iso => {
  if (!iso) return '';
  const dt = new Date(iso);
  if (Number.isNaN(dt.getTime())) return '';
  return dt.toLocaleString('pt-BR', {
    day: '2-digit',
    month: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
  });
};

const renderTemplate = (card, tpl) => {
  const firstName = (card.contactName || '').trim().split(/\s+/)[0] || '';
  return tpl.body.replaceAll('{primeiroNome}', firstName);
};

const scrollPreviewToBottom = async () => {
  await nextTick();
  if (previewScrollEl.value) {
    previewScrollEl.value.scrollTop = previewScrollEl.value.scrollHeight;
  }
};

const openPreviewDrawer = async card => {
  let tpl = TEMPLATES[0];
  if (card.bucket === 'd7_plus') tpl = TEMPLATES[2];
  else if (card.bucket === 'd5_7') tpl = TEMPLATES[1];
  activeCard.value = card;
  selectedTemplateId.value = tpl.id;
  messageText.value = renderTemplate(card, tpl);
  privateNote.value = false;
  copied.value = false;
  modalFeedback.value = null;
  previewMessages.value = [];
  previewLoading.value = true;
  try {
    const res = await ViariFollowUpAPI.getConversationPreview(
      card.conversationId
    );
    previewMessages.value = res.messages || [];
    await scrollPreviewToBottom();
  } catch {
    previewMessages.value = [];
  } finally {
    previewLoading.value = false;
  }
};

const onTemplateChange = () => {
  if (!activeCard.value) return;
  const tpl = TEMPLATES.find(t => t.id === selectedTemplateId.value);
  if (tpl) messageText.value = renderTemplate(activeCard.value, tpl);
};

const sendManualMessage = async () => {
  if (!activeCard.value || !messageText.value.trim()) return;
  sending.value = true;
  modalFeedback.value = null;
  try {
    const res = await ViariFollowUpAPI.sendManualMessage({
      conversationId: activeCard.value.conversationId,
      mensagem: messageText.value,
      notaPrivada: privateNote.value,
    });
    if (res.message) {
      previewMessages.value = [...previewMessages.value, res.message];
      await scrollPreviewToBottom();
    }
    messageText.value = '';
    modalFeedback.value = {
      type: 'ok',
      text: privateNote.value
        ? 'Nota privada salva na conversa!'
        : 'Follow-up enviado manualmente na conversa!',
    };
    if (!privateNote.value) {
      cards.value = cards.value.filter(
        c => c.conversationId !== activeCard.value.conversationId
      );
    }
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
    // ignore
  }
};

const toggleDismissCard = async (card, dismissed = true) => {
  try {
    await ViariFollowUpAPI.dismissConversation({
      conversationId: card.conversationId,
      dismissed,
    });
    if (dismissed && !includeDismissed.value) {
      cards.value = cards.value.filter(
        c => c.conversationId !== card.conversationId
      );
      totalMatching.value = Math.max(0, totalMatching.value - 1);
      if (activeCard.value?.conversationId === card.conversationId) {
        activeCard.value = null;
      }
    } else {
      cards.value = cards.value.map(c =>
        c.conversationId === card.conversationId ? { ...c, dismissed } : c
      );
      if (activeCard.value?.conversationId === card.conversationId) {
        activeCard.value = { ...activeCard.value, dismissed };
      }
    }
  } catch (err) {
    errorMessage.value =
      err?.response?.data?.error?.mensagem ||
      'Não foi possível atualizar o status da conversa.';
  }
};

onMounted(async () => {
  loadCustomPresets();
  await fetchFunnel();
  if (
    meta.value.defaultExcludedLabels?.length &&
    excludedLabels.value.length === 0
  ) {
    excludedLabels.value = [...meta.value.defaultExcludedLabels];
    await fetchFunnel();
  }
});
</script>

<template>
  <!-- eslint-disable vue/no-bare-strings-in-template, @intlify/vue-i18n/no-raw-text -->
  <div
    class="flex flex-col w-full h-full overflow-hidden bg-n-surface-1 px-4 pt-3 pb-3 gap-2.5"
  >
    <!-- Header compacto -->
    <div class="shrink-0 flex flex-wrap items-center justify-between gap-2">
      <div class="flex items-baseline gap-2.5 min-w-0">
        <h1 class="text-lg font-semibold text-n-slate-12 truncate">
          Funil de Follow-Up
        </h1>
        <span class="text-xs text-n-slate-10 whitespace-nowrap">
          {{ filteredCards.length }} exibida(s)
          <template v-if="totalMatching > filteredCards.length">
            · {{ totalMatching }} no filtro
          </template>
        </span>
      </div>

      <div class="flex flex-wrap items-center gap-2">
        <div
          class="h-9 inline-flex items-center rounded-lg border border-n-weak bg-n-solid-2 p-0.5"
        >
          <button
            type="button"
            class="h-full px-3 rounded-md text-xs font-medium"
            :class="
              funnelMode === 'standard'
                ? 'bg-n-brand text-white'
                : 'text-n-slate-11'
            "
            @click="switchFunnelMode('standard')"
          >
            Follow-Up (até 7d)
          </button>
          <button
            type="button"
            class="h-full px-3 rounded-md text-xs font-medium"
            :class="
              funnelMode === 'inactive_weekly'
                ? 'bg-n-brand text-white'
                : 'text-n-slate-11'
            "
            @click="switchFunnelMode('inactive_weekly')"
          >
            Inativos Pós-Venda (+7d)
          </button>
        </div>

        <button
          type="button"
          :disabled="loading"
          class="h-9 px-3 inline-flex items-center rounded-lg border border-n-weak bg-n-solid-2 text-xs font-medium text-n-slate-12 hover:bg-n-alpha-2 disabled:opacity-50"
          @click="fetchFunnel"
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

    <!-- Filtros rápidos (presets de 1 clique + presets salvos) -->
    <div class="shrink-0 flex flex-wrap items-center gap-1.5">
      <span class="text-[11px] font-medium text-n-slate-10 mr-1">
        Filtros rápidos:
      </span>
      <button
        type="button"
        class="h-7 px-2.5 rounded-full border text-xs font-medium transition"
        :class="
          activePresetId === 'five_days_no_paid'
            ? 'border-n-brand bg-n-brand text-white'
            : 'border-n-weak bg-n-solid-2 text-n-slate-12 hover:bg-n-alpha-2'
        "
        @click="applyBuiltInPreset('five_days_no_paid')"
      >
        5+ dias sem atividade (sem pago/reserva)
      </button>
      <button
        type="button"
        class="h-7 px-2.5 rounded-full border text-xs font-medium transition"
        :class="
          activePresetId === 'quote_no_reply'
            ? 'border-n-brand bg-n-brand text-white'
            : 'border-n-weak bg-n-solid-2 text-n-slate-12 hover:bg-n-alpha-2'
        "
        @click="applyBuiltInPreset('quote_no_reply')"
      >
        Orçamento sem resposta
      </button>
      <button
        type="button"
        class="h-7 px-2.5 rounded-full border text-xs font-medium transition"
        :class="
          activePresetId === 'awaiting_team'
            ? 'border-n-brand bg-n-brand text-white'
            : 'border-n-weak bg-n-solid-2 text-n-slate-12 hover:bg-n-alpha-2'
        "
        @click="applyBuiltInPreset('awaiting_team')"
      >
        Aguardando equipe
      </button>
      <button
        type="button"
        class="h-7 px-2.5 rounded-full border text-xs font-medium transition"
        :class="
          activePresetId === 'all_24h'
            ? 'border-n-brand bg-n-brand text-white'
            : 'border-n-weak bg-n-solid-2 text-n-slate-12 hover:bg-n-alpha-2'
        "
        @click="applyBuiltInPreset('all_24h')"
      >
        Todos +24h (sem pago)
      </button>

      <!-- Presets customizados salvos -->
      <span
        v-for="preset in customPresets"
        :key="preset.id"
        class="inline-flex items-center h-7 rounded-full border text-xs font-medium overflow-hidden"
        :class="
          activePresetId === preset.id
            ? 'border-n-brand bg-n-brand text-white'
            : 'border-n-weak bg-n-solid-2 text-n-slate-12'
        "
      >
        <button
          type="button"
          class="px-2.5 h-full"
          @click="applyCustomPreset(preset)"
        >
          {{ preset.name }}
        </button>
        <button
          type="button"
          class="px-1.5 h-full opacity-75 hover:opacity-100"
          title="Remover filtro rápido"
          @click="removeCustomPreset(preset.id)"
        >
          ×
        </button>
      </span>
    </div>

    <!-- Barra compacta: pills dos buckets + busca + botão Filtros -->
    <div class="shrink-0 flex flex-col gap-2">
      <div class="flex flex-wrap items-center gap-2">
        <div class="flex items-center gap-1.5 overflow-x-auto flex-1 min-w-0">
          <button
            v-for="b in activeBuckets"
            :key="b.id"
            type="button"
            class="shrink-0 inline-flex items-center gap-2 px-2.5 py-1.5 rounded-lg border border-n-weak bg-n-solid-2 border-t-2 text-xs transition"
            :class="[
              b.accent,
              bucketFocus === b.id
                ? 'ring-1 ring-n-brand border-n-brand'
                : 'hover:border-n-strong',
            ]"
            @click="bucketFocus = bucketFocus === b.id ? 'todos' : b.id"
          >
            <span class="font-medium text-n-slate-12">{{ b.title }}</span>
            <span
              class="px-1.5 py-0.5 rounded-full text-[11px] font-semibold bg-n-alpha-2 text-n-slate-12"
            >
              {{ bucketCounts[b.id] || 0 }}
            </span>
          </button>
        </div>

        <div class="flex items-center gap-2 shrink-0">
          <input
            v-model="searchQuery"
            type="text"
            placeholder="Buscar cliente, telefone, etiqueta ou mensagem..."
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
            <span>Editar filtros</span>
            <span
              v-if="activeFilterCount > 0"
              class="px-1.5 rounded-full bg-n-brand text-white text-[10px]"
            >
              {{ activeFilterCount }}
            </span>
          </button>
        </div>
      </div>

      <!-- Resumo sempre visível das regras ativas de tags -->
      <div
        v-if="excludedLabels.length > 0 || includedLabels.length > 0"
        class="flex flex-wrap items-center gap-1.5 text-[11px]"
      >
        <span
          v-for="tag in includedLabels"
          :key="`inc-${tag}`"
          class="inline-flex items-center gap-1 px-2 py-0.5 rounded-full bg-emerald-500/15 text-emerald-700 dark:text-emerald-300 border border-emerald-500/30"
        >
          <span>Com: {{ tag }}</span>
          <button
            type="button"
            class="hover:opacity-75"
            @click="removeIncludedLabel(tag)"
          >
            ×
          </button>
        </span>
        <span
          v-for="tag in excludedLabels"
          :key="`exc-${tag}`"
          class="inline-flex items-center gap-1 px-2 py-0.5 rounded-full bg-rose-500/15 text-rose-700 dark:text-rose-300 border border-rose-500/30"
        >
          <span>Sem: {{ tag }}</span>
          <button
            type="button"
            class="hover:opacity-75"
            @click="removeExcludedLabel(tag)"
          >
            ×
          </button>
        </span>
      </div>

      <!-- Painel recolhível de edição completa dos filtros -->
      <div
        v-if="filtersExpanded"
        class="rounded-xl border border-n-weak bg-n-solid-2 p-3 space-y-2.5"
      >
        <div class="flex flex-wrap items-center gap-2">
          <select
            v-model="statusFilter"
            class="!m-0 !h-8 !py-0 px-2.5 rounded-lg border border-n-weak bg-n-solid-1 text-xs text-n-slate-12"
            @change="fetchFunnel"
          >
            <option value="open">Status: Aberta</option>
            <option value="pending">Status: Pendente</option>
            <option value="snoozed">Status: Adiada</option>
            <option value="resolved">Status: Resolvida</option>
            <option value="open_pending">Status: Aberta + Pendente</option>
            <option value="all">Status: Todas</option>
          </select>

          <select
            v-model="basisFilter"
            class="!m-0 !h-8 !py-0 px-2.5 rounded-lg border border-n-weak bg-n-solid-1 text-xs text-n-slate-12"
            @change="fetchFunnel"
          >
            <option value="last_activity">Base: Última atividade</option>
            <option value="team_message">Base: Sem msg da equipe</option>
          </select>

          <select
            v-model="directionFilter"
            class="!m-0 !h-8 !py-0 px-2.5 rounded-lg border border-n-weak bg-n-solid-1 text-xs text-n-slate-12"
            @change="fetchFunnel"
          >
            <option value="all">Direção: Todas</option>
            <option value="no_customer_reply">
              Equipe mandou último (follow-up)
            </option>
            <option value="no_team_reply">
              Cliente mandou último (sem resposta)
            </option>
          </select>

          <input
            v-model.number="minHoursFilter"
            type="number"
            min="0"
            placeholder="Mín. horas"
            title="Mínimo de horas sem atividade/mensagem (0 = sem mínimo; 120 = 5 dias)"
            class="!m-0 !h-8 !py-0 w-24 px-2.5 rounded-lg border border-n-weak bg-n-solid-1 text-xs text-n-slate-12"
            @change="fetchFunnel"
          />

          <div class="inline-flex items-center gap-1.5">
            <span class="text-[11px] text-n-slate-10">Ativ. antes de:</span>
            <input
              v-model="lastActivityBefore"
              type="date"
              class="!m-0 !h-8 !py-0 px-2 rounded-lg border border-n-weak bg-n-solid-1 text-xs text-n-slate-12 [color-scheme:light] dark:[color-scheme:dark]"
              @change="onLastActivityBeforeChange"
            />
          </div>

          <div class="inline-flex items-center gap-1.5">
            <span class="text-[11px] text-n-slate-10">Ativ. depois de:</span>
            <input
              v-model="lastActivityAfter"
              type="date"
              class="!m-0 !h-8 !py-0 px-2 rounded-lg border border-n-weak bg-n-solid-1 text-xs text-n-slate-12 [color-scheme:light] dark:[color-scheme:dark]"
              @change="fetchFunnel"
            />
          </div>

          <select
            v-model="assigneeFilter"
            class="!m-0 !h-8 !py-0 px-2.5 rounded-lg border border-n-weak bg-n-solid-1 text-xs text-n-slate-12"
            @change="fetchFunnel"
          >
            <option value="">Atendente: Todos</option>
            <option value="unassigned">Sem atendente</option>
            <option v-for="ag in meta.agents" :key="ag.id" :value="ag.id">
              {{ ag.name }}
            </option>
          </select>

          <select
            v-if="meta.teams && meta.teams.length > 0"
            v-model="teamFilter"
            class="!m-0 !h-8 !py-0 px-2.5 rounded-lg border border-n-weak bg-n-solid-1 text-xs text-n-slate-12"
            @change="fetchFunnel"
          >
            <option value="">Time: Todos</option>
            <option v-for="tm in meta.teams" :key="tm.id" :value="tm.id">
              {{ tm.name }}
            </option>
          </select>

          <select
            v-model="inboxFilter"
            class="!m-0 !h-8 !py-0 px-2.5 rounded-lg border border-n-weak bg-n-solid-1 text-xs text-n-slate-12"
            @change="fetchFunnel"
          >
            <option value="">Canal: Todos</option>
            <option v-for="ib in meta.inboxes" :key="ib.id" :value="ib.id">
              {{ ib.name }}
            </option>
          </select>

          <label
            class="inline-flex items-center gap-1.5 text-xs text-n-slate-11 cursor-pointer ml-1"
          >
            <input
              v-model="includeDismissed"
              type="checkbox"
              class="!m-0"
              @change="fetchFunnel"
            />
            <span>Mostrar dispensados</span>
          </label>
        </div>

        <!-- Seletor explícito de incluir/excluir qualquer etiqueta + salvar preset -->
        <div
          class="flex flex-wrap items-center justify-between gap-2 pt-1 border-t border-n-weak"
        >
          <div class="flex flex-wrap items-center gap-2">
            <select
              v-model="labelToExclude"
              class="!m-0 !h-8 !py-0 px-2.5 rounded-lg border border-n-weak bg-n-solid-1 text-xs text-n-slate-12"
              @change="addExcludedLabel"
            >
              <option value="">+ Excluir etiqueta…</option>
              <option
                v-for="lb in meta.labels"
                :key="`ex-${lb.title}`"
                :value="lb.title"
              >
                Excluir: {{ lb.title }}
              </option>
            </select>

            <select
              v-model="labelToInclude"
              class="!m-0 !h-8 !py-0 px-2.5 rounded-lg border border-n-weak bg-n-solid-1 text-xs text-n-slate-12"
              @change="addIncludedLabel"
            >
              <option value="">+ Exigir etiqueta…</option>
              <option
                v-for="lb in meta.labels"
                :key="`in-${lb.title}`"
                :value="lb.title"
              >
                Exigir: {{ lb.title }}
              </option>
            </select>
          </div>

          <div class="flex items-center gap-1.5">
            <template v-if="showSavePreset">
              <input
                v-model="newPresetName"
                type="text"
                placeholder="Nome do filtro rápido..."
                class="!m-0 !h-8 !py-0 w-44 px-2.5 rounded-lg border border-n-weak bg-n-solid-1 text-xs text-n-slate-12"
                @keyup.enter="saveCurrentAsPreset"
              />
              <button
                type="button"
                class="h-8 px-2.5 rounded-lg bg-n-brand text-white text-xs font-medium"
                @click="saveCurrentAsPreset"
              >
                Salvar
              </button>
              <button
                type="button"
                class="h-8 px-2 rounded-lg border border-n-weak text-xs text-n-slate-11"
                @click="showSavePreset = false"
              >
                Cancelar
              </button>
            </template>
            <button
              v-else
              type="button"
              class="h-8 px-2.5 rounded-lg border border-n-weak text-xs font-medium text-n-slate-12 hover:bg-n-alpha-2"
              @click="showSavePreset = true"
            >
              + Salvar como filtro rápido
            </button>
          </div>
        </div>
      </div>
    </div>

    <div
      v-if="errorMessage"
      class="shrink-0 rounded-lg border border-red-500/30 bg-red-500/10 px-3 py-2 text-xs text-red-700 dark:text-red-300"
    >
      {{ errorMessage }}
    </div>

    <div
      v-if="loading"
      class="flex-1 flex items-center justify-center text-sm text-n-slate-11"
    >
      Carregando conversas para follow-up…
    </div>

    <!-- Kanban Full-Height -->
    <div
      v-else-if="viewMode === 'kanban'"
      class="flex-1 min-h-0 flex gap-3 overflow-x-auto pb-1 items-stretch"
    >
      <div
        v-for="b in visibleBuckets"
        :key="b.id"
        class="h-full min-h-0 min-w-[290px] flex-1 max-w-[380px] rounded-xl border border-n-weak bg-n-solid-2 border-t-4 flex flex-col"
        :class="b.accent"
      >
        <div
          class="px-3.5 py-2.5 border-b border-n-weak flex items-center justify-between"
        >
          <div>
            <h2 class="text-sm font-semibold text-n-slate-12">{{ b.title }}</h2>
            <p class="text-[11px] text-n-slate-10">{{ b.subtitle }}</p>
          </div>
          <span
            class="px-2 py-0.5 rounded-full text-xs font-semibold bg-n-alpha-2 text-n-slate-12"
          >
            {{ cardsByBucket(b.id).length }}
          </span>
        </div>

        <div class="p-2.5 space-y-2.5 overflow-y-auto flex-1">
          <div
            v-if="cardsByBucket(b.id).length === 0"
            class="text-center py-10 text-xs text-n-slate-10"
          >
            Nenhuma conversa nesta faixa.
          </div>

          <div
            v-for="card in cardsByBucket(b.id)"
            :key="card.conversationId"
            class="rounded-lg border border-n-weak bg-n-solid-1 p-3 space-y-2"
          >
            <div class="flex items-start justify-between gap-2">
              <div class="min-w-0">
                <p class="text-sm font-semibold text-n-slate-12 truncate">
                  {{ card.contactName }}
                </p>
                <p class="text-[11px] text-n-slate-10 truncate">
                  {{ card.contactPhone || 'Sem telefone' }}
                  <span v-if="card.assigneeName">
                    · {{ card.assigneeName }}
                  </span>
                </p>
              </div>
              <span class="shrink-0 text-[11px] font-mono text-n-slate-10">
                #{{ card.conversationId }}
              </span>
            </div>

            <div class="flex flex-wrap gap-1 text-[10px]">
              <span
                class="px-1.5 py-0.5 rounded font-medium"
                :class="
                  card.aguardandoEquipe
                    ? 'bg-rose-500/15 text-rose-700 dark:text-rose-300'
                    : 'bg-amber-500/15 text-amber-700 dark:text-amber-300'
                "
              >
                {{
                  card.aguardandoEquipe
                    ? `Sem resposta há ${formatHoursAgo(card.horasSemAtividade)}`
                    : `Sem msg equipe há ${formatHoursAgo(card.horasSemMsgEquipe)}`
                }}
              </span>
              <span
                v-for="tag in card.labels"
                :key="tag"
                class="px-1.5 py-0.5 rounded bg-n-alpha-2 text-n-slate-11"
              >
                {{ tag }}
              </span>
            </div>

            <p
              v-if="card.ultimaMsgConteudo"
              class="text-xs text-n-slate-11 line-clamp-2 bg-n-alpha-1 rounded px-2 py-1.5"
            >
              <span class="font-medium">
                {{ card.ultimaMsgTipo === 'incoming' ? 'Cliente:' : 'Equipe:' }}
              </span>
              {{ card.ultimaMsgConteudo }}
            </p>

            <div
              class="pt-1.5 border-t border-n-weak flex items-center gap-1.5"
            >
              <button
                type="button"
                class="flex-1 h-8 px-2.5 rounded-lg bg-n-brand text-white text-xs font-medium hover:opacity-90"
                @click="openPreviewDrawer(card)"
              >
                Pré-visualizar
              </button>
              <button
                type="button"
                class="h-8 px-2 rounded-lg border border-n-weak text-[11px] text-n-slate-11 hover:bg-n-alpha-2"
                :title="
                  card.dismissed
                    ? 'Restaurar para o funil'
                    : 'Cliente não necessita de follow-up'
                "
                @click="toggleDismissCard(card, !card.dismissed)"
              >
                {{ card.dismissed ? 'Restaurar' : 'Não necessita' }}
              </button>
              <a
                :href="conversationUrl(card.conversationId)"
                target="_blank"
                rel="noopener noreferrer"
                title="Abrir conversa em nova aba"
                class="h-8 px-2 inline-flex items-center rounded-lg border border-n-weak text-xs text-n-slate-12 hover:bg-n-alpha-2"
              >
                ↗
              </a>
            </div>
          </div>
        </div>
      </div>
    </div>

    <!-- Lista Full-Height -->
    <div
      v-else
      class="flex-1 min-h-0 rounded-xl border border-n-weak bg-n-solid-2 overflow-auto"
    >
      <div
        v-if="filteredCards.length === 0"
        class="text-center py-12 text-sm text-n-slate-10"
      >
        Nenhuma conversa encontrada.
      </div>
      <table v-else class="w-full text-sm">
        <thead class="border-b border-n-weak text-xs text-n-slate-11">
          <tr>
            <th class="px-4 py-2.5 text-left">Cliente</th>
            <th class="px-4 py-2.5 text-left">Tempo sem contato</th>
            <th class="px-4 py-2.5 text-left">Etiquetas</th>
            <th class="px-4 py-2.5 text-left">Última mensagem</th>
            <th class="px-4 py-2.5 text-right">Ações</th>
          </tr>
        </thead>
        <tbody class="divide-y divide-n-weak">
          <tr v-for="card in filteredCards" :key="card.conversationId">
            <td class="px-4 py-2.5">
              <p class="font-medium text-n-slate-12">{{ card.contactName }}</p>
              <p class="text-xs text-n-slate-10">
                #{{ card.conversationId }} · {{ card.contactPhone || '—' }}
              </p>
            </td>
            <td class="px-4 py-2.5 text-xs text-n-slate-12 whitespace-nowrap">
              {{ formatHoursAgo(card.horasReferencia) }}
            </td>
            <td class="px-4 py-2.5">
              <div class="flex flex-wrap gap-1">
                <span
                  v-for="tag in card.labels"
                  :key="tag"
                  class="text-[11px] px-1.5 py-0.5 rounded bg-n-alpha-2 text-n-slate-11"
                >
                  {{ tag }}
                </span>
              </div>
            </td>
            <td class="px-4 py-2.5 text-xs text-n-slate-11 max-w-xs truncate">
              {{ card.ultimaMsgConteudo || '—' }}
            </td>
            <td class="px-4 py-2.5 text-right whitespace-nowrap">
              <button
                type="button"
                class="h-8 px-3 rounded-lg bg-n-brand text-white text-xs font-medium mr-1.5"
                @click="openPreviewDrawer(card)"
              >
                Pré-visualizar
              </button>
              <button
                type="button"
                class="h-8 px-2.5 rounded-lg border border-n-weak text-xs text-n-slate-11 hover:bg-n-alpha-2 mr-1.5"
                @click="toggleDismissCard(card, !card.dismissed)"
              >
                {{ card.dismissed ? 'Restaurar' : 'Não necessita' }}
              </button>
              <a
                :href="conversationUrl(card.conversationId)"
                target="_blank"
                rel="noopener noreferrer"
                class="h-8 px-2.5 inline-flex items-center rounded-lg border border-n-weak text-xs text-n-slate-12 hover:bg-n-alpha-2"
              >
                Nova aba ↗
              </a>
            </td>
          </tr>
        </tbody>
      </table>
    </div>

    <!-- Drawer lateral de pré-visualização rápida + resposta manual sem sair do funil -->
    <div
      v-if="activeCard"
      class="fixed inset-0 z-50 bg-black/40 flex justify-end"
      @click="activeCard = null"
    >
      <div
        class="bg-n-solid-2 border-l border-n-weak shadow-2xl w-full max-w-lg h-full flex flex-col overflow-hidden"
        @click.stop
      >
        <div
          class="shrink-0 px-4 py-3 border-b border-n-weak flex items-start justify-between gap-3"
        >
          <div class="min-w-0">
            <div class="flex items-center gap-2">
              <h2 class="text-sm font-semibold text-n-slate-12 truncate">
                {{ activeCard.contactName }}
              </h2>
              <span class="text-[11px] font-mono text-n-slate-10">
                #{{ activeCard.conversationId }}
              </span>
            </div>
            <p class="text-xs text-n-slate-10 mt-0.5 truncate">
              {{ activeCard.contactPhone || 'Sem telefone' }} · sem contato há
              {{ formatHoursAgo(activeCard.horasReferencia) }}
            </p>
            <div
              v-if="activeCard.labels && activeCard.labels.length"
              class="flex flex-wrap gap-1 mt-1.5"
            >
              <span
                v-for="tag in activeCard.labels"
                :key="tag"
                class="text-[10px] px-1.5 py-0.5 rounded bg-n-alpha-2 text-n-slate-11"
              >
                {{ tag }}
              </span>
            </div>
          </div>

          <div class="flex items-center gap-1.5 shrink-0">
            <button
              type="button"
              class="h-7 px-2.5 inline-flex items-center rounded-lg border border-n-weak bg-n-solid-1 text-[11px] font-medium text-n-slate-11 hover:bg-n-alpha-2"
              @click="toggleDismissCard(activeCard, !activeCard.dismissed)"
            >
              {{ activeCard.dismissed ? 'Restaurar' : 'Não necessita' }}
            </button>
            <a
              :href="conversationUrl(activeCard.conversationId)"
              target="_blank"
              rel="noopener noreferrer"
              class="h-7 px-2.5 inline-flex items-center rounded-lg border border-n-weak bg-n-solid-1 text-[11px] font-medium text-n-slate-12 hover:bg-n-alpha-2"
            >
              Nova aba ↗
            </a>
            <button
              type="button"
              class="h-7 w-7 inline-flex items-center justify-center rounded-lg text-n-slate-10 hover:text-n-slate-12 hover:bg-n-alpha-2"
              @click="activeCard = null"
            >
              ✕
            </button>
          </div>
        </div>

        <div
          ref="previewScrollEl"
          class="flex-1 min-h-0 overflow-y-auto p-4 space-y-2.5 bg-n-surface-1"
        >
          <div
            v-if="previewLoading"
            class="text-center py-10 text-xs text-n-slate-10"
          >
            Carregando histórico da conversa…
          </div>
          <div
            v-else-if="previewMessages.length === 0"
            class="text-center py-10 text-xs text-n-slate-10"
          >
            Nenhuma mensagem encontrada.
          </div>
          <template v-else>
            <div
              v-for="msg in previewMessages"
              :key="msg.id"
              class="flex flex-col"
              :class="
                msg.messageType === 'activity'
                  ? 'items-center'
                  : msg.messageType === 'outgoing'
                    ? 'items-end'
                    : 'items-start'
              "
            >
              <div
                v-if="msg.messageType === 'activity'"
                class="text-[10px] text-n-slate-10 bg-n-alpha-2 px-2.5 py-0.5 rounded-full"
              >
                {{ msg.content }}
              </div>
              <div
                v-else
                class="max-w-[85%] rounded-xl px-3 py-2 text-xs space-y-1 border"
                :class="
                  msg.private
                    ? 'bg-amber-500/15 border-amber-500/30 text-n-slate-12'
                    : msg.messageType === 'outgoing'
                      ? 'bg-n-brand/15 border-n-brand/30 text-n-slate-12'
                      : 'bg-n-solid-2 border-n-weak text-n-slate-12'
                "
              >
                <div
                  class="flex items-center justify-between gap-3 text-[10px] text-n-slate-10"
                >
                  <span class="font-medium">
                    {{
                      msg.private
                        ? 'Nota privada'
                        : msg.senderName ||
                          (msg.messageType === 'outgoing'
                            ? 'Equipe'
                            : 'Cliente')
                    }}
                  </span>
                  <span>{{ formatMsgTime(msg.createdAt) }}</span>
                </div>
                <p
                  v-if="msg.content"
                  class="whitespace-pre-wrap break-words leading-relaxed"
                >
                  {{ msg.content }}
                </p>
                <p
                  v-if="msg.attachmentsCount > 0"
                  class="text-[10px] text-n-slate-10 italic"
                >
                  📎 {{ msg.attachmentsCount }} anexo(s)
                </p>
              </div>
            </div>
          </template>
        </div>

        <div
          class="shrink-0 p-3.5 border-t border-n-weak bg-n-solid-2 space-y-2.5"
        >
          <div class="flex items-center justify-between gap-2">
            <label class="text-[11px] font-semibold text-n-slate-12">
              Responder / Follow-up manual
            </label>
            <select
              v-model="selectedTemplateId"
              class="!m-0 !h-7 !py-0 px-2 rounded-lg border border-n-weak bg-n-solid-1 text-[11px] text-n-slate-12"
              @change="onTemplateChange"
            >
              <option v-for="t in TEMPLATES" :key="t.id" :value="t.id">
                {{ t.title }}
              </option>
            </select>
          </div>

          <textarea
            v-model="messageText"
            rows="4"
            placeholder="Digite seu follow-up manual..."
            class="!m-0 w-full rounded-lg border border-n-weak bg-n-solid-1 p-2.5 text-xs text-n-slate-12 focus:outline-none focus:border-n-brand"
          />

          <div
            v-if="modalFeedback"
            class="rounded-lg px-2.5 py-1.5 text-[11px] font-medium"
            :class="
              modalFeedback.type === 'ok'
                ? 'bg-emerald-500/15 text-emerald-700 dark:text-emerald-300'
                : 'bg-red-500/15 text-red-700 dark:text-red-300'
            "
          >
            {{ modalFeedback.text }}
          </div>

          <div class="flex flex-wrap items-center justify-between gap-2">
            <label
              class="inline-flex items-center gap-1.5 text-[11px] text-n-slate-11 cursor-pointer"
            >
              <input v-model="privateNote" type="checkbox" class="!m-0" />
              <span>Nota privada</span>
            </label>

            <div class="flex items-center gap-1.5">
              <button
                type="button"
                class="h-8 px-2.5 rounded-lg border border-n-weak bg-n-solid-1 text-xs font-medium text-n-slate-12"
                @click="copyText"
              >
                {{ copied ? 'Copiado!' : 'Copiar' }}
              </button>
              <button
                type="button"
                :disabled="sending || !messageText.trim()"
                class="h-8 px-3.5 rounded-lg bg-n-brand text-white text-xs font-semibold disabled:opacity-50"
                @click="sendManualMessage"
              >
                {{
                  sending
                    ? 'Enviando…'
                    : privateNote
                      ? 'Salvar nota'
                      : 'Enviar na conversa'
                }}
              </button>
            </div>
          </div>
        </div>
      </div>
    </div>
  </div>
</template>
