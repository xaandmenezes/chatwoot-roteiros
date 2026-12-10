<script setup>
import { ref, computed, onMounted } from 'vue';
import { useRouter } from 'vue-router';
import { useMapGetter } from 'dashboard/composables/store';
import ViariFollowUpAPI from 'dashboard/api/integrations/viariFollowUp';

const router = useRouter();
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
const meta = ref({
  labels: [],
  defaultExcludedLabels: [],
  agents: [],
  inboxes: [],
});

const viewMode = ref('kanban');
const bucketFocus = ref('todos');
const filtersExpanded = ref(false);
const searchQuery = ref('');

// Filtros do servidor (visíveis e editáveis)
const statusFilter = ref('open');
const basisFilter = ref('team_message');
const directionFilter = ref('all');
const minHoursFilter = ref(24);
const lastActivityBefore = ref('');
const assigneeFilter = ref('');
const inboxFilter = ref('');
const excludedLabels = ref([]);
const includedLabels = ref([]);
const labelToExclude = ref('');
const labelToInclude = ref('');

// Filtros rápidos salvos pelo usuário
const activePresetId = ref('all_24h');
const customPresets = ref([]);
const newPresetName = ref('');
const showSavePreset = ref(false);

// Modal de envio manual 1 a 1
const activeCard = ref(null);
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
      min_hours: minHoursFilter.value || 0,
      last_activity_before: lastActivityBefore.value || undefined,
      assignee_id: assigneeFilter.value || undefined,
      inbox_id: inboxFilter.value || undefined,
      excluded_labels: excludedLabels.value.join(',') || undefined,
      included_labels: includedLabels.value.join(',') || undefined,
    });
    cards.value = res.cards || [];
    if (res.meta) meta.value = res.meta;
  } catch (err) {
    errorMessage.value =
      err?.response?.data?.error?.mensagem ||
      'Não foi possível carregar o funil de follow-up.';
  } finally {
    loading.value = false;
  }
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

const visibleBuckets = computed(() =>
  bucketFocus.value === 'todos'
    ? BUCKETS
    : BUCKETS.filter(b => b.id === bucketFocus.value)
);

const bucketCounts = computed(() => {
  const map = {};
  BUCKETS.forEach(b => {
    map[b.id] = filteredCards.value.filter(c => c.bucket === b.id).length;
  });
  return map;
});

const cardsByBucket = bucketId =>
  filteredCards.value.filter(c => c.bucket === bucketId);

const activeFilterCount = computed(() => {
  let count = excludedLabels.value.length + includedLabels.value.length;
  if (lastActivityBefore.value) count += 1;
  if (assigneeFilter.value) count += 1;
  if (inboxFilter.value) count += 1;
  if (directionFilter.value !== 'all') count += 1;
  return count;
});

const openConversation = card => {
  router.push({
    name: 'inbox_conversation',
    params: {
      accountId: accountId.value,
      conversation_id: card.conversationId,
    },
  });
};

const renderTemplate = (card, tpl) => {
  const firstName = (card.contactName || '').trim().split(/\s+/)[0] || '';
  return tpl.body.replaceAll('{primeiroNome}', firstName);
};

const openModal = card => {
  let tpl = TEMPLATES[0];
  if (card.bucket === 'd7_plus') tpl = TEMPLATES[2];
  else if (card.bucket === 'd5_7') tpl = TEMPLATES[1];
  activeCard.value = card;
  selectedTemplateId.value = tpl.id;
  messageText.value = renderTemplate(card, tpl);
  privateNote.value = false;
  copied.value = false;
  modalFeedback.value = null;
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
    await ViariFollowUpAPI.sendManualMessage({
      conversationId: activeCard.value.conversationId,
      mensagem: messageText.value,
      notaPrivada: privateNote.value,
    });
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
          {{ filteredCards.length }} conversa(s)
        </span>
      </div>

      <div class="flex flex-wrap items-center gap-2">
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
            v-for="b in BUCKETS"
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
            <option value="open_pending">Status: Aberta + Pendente</option>
            <option value="all">Status: Todas</option>
          </select>

          <select
            v-model="basisFilter"
            class="!m-0 !h-8 !py-0 px-2.5 rounded-lg border border-n-weak bg-n-solid-1 text-xs text-n-slate-12"
            @change="fetchFunnel"
          >
            <option value="team_message">Base: Sem msg da equipe</option>
            <option value="last_activity">Base: Última atividade</option>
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
            title="Mínimo de horas sem atividade/mensagem (ex.: 120 = 5 dias)"
            class="!m-0 !h-8 !py-0 w-28 px-2.5 rounded-lg border border-n-weak bg-n-solid-1 text-xs text-n-slate-12"
            @change="fetchFunnel"
          />

          <div class="inline-flex items-center gap-1.5">
            <span class="text-[11px] text-n-slate-10">Ativ. antes de:</span>
            <input
              v-model="lastActivityBefore"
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
            v-model="inboxFilter"
            class="!m-0 !h-8 !py-0 px-2.5 rounded-lg border border-n-weak bg-n-solid-1 text-xs text-n-slate-12"
            @change="fetchFunnel"
          >
            <option value="">Canal: Todos</option>
            <option v-for="ib in meta.inboxes" :key="ib.id" :value="ib.id">
              {{ ib.name }}
            </option>
          </select>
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
                @click="openModal(card)"
              >
                Follow-up manual
              </button>
              <button
                type="button"
                class="h-8 px-2.5 rounded-lg border border-n-weak text-xs text-n-slate-12 hover:bg-n-alpha-2"
                @click="openConversation(card)"
              >
                Chat
              </button>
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
                @click="openModal(card)"
              >
                Follow-up
              </button>
              <button
                type="button"
                class="h-8 px-2.5 rounded-lg border border-n-weak text-xs text-n-slate-12"
                @click="openConversation(card)"
              >
                Chat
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
        class="bg-n-solid-2 border border-n-weak rounded-2xl shadow-2xl w-full max-w-xl max-h-[88vh] flex flex-col overflow-hidden"
        @click.stop
      >
        <div
          class="px-5 py-4 border-b border-n-weak flex items-start justify-between gap-4"
        >
          <div>
            <h2 class="text-base font-semibold text-n-slate-12">
              {{ activeCard.contactName }}
            </h2>
            <p class="text-xs text-n-slate-11 mt-0.5">
              Conversa #{{ activeCard.conversationId }} · sem contato há
              {{ formatHoursAgo(activeCard.horasReferencia) }}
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

        <div class="p-5 overflow-y-auto space-y-3">
          <div class="flex items-center justify-between gap-2">
            <label class="text-xs font-semibold text-n-slate-12">
              Mensagem manual de follow-up
            </label>
            <select
              v-model="selectedTemplateId"
              class="!m-0 !h-8 !py-0 px-2.5 rounded-lg border border-n-weak bg-n-solid-1 text-xs text-n-slate-12"
              @change="onTemplateChange"
            >
              <option v-for="t in TEMPLATES" :key="t.id" :value="t.id">
                {{ t.title }}
              </option>
            </select>
          </div>

          <textarea
            v-model="messageText"
            rows="6"
            class="!m-0 w-full rounded-xl border border-n-weak bg-n-solid-1 p-3 text-sm text-n-slate-12 focus:outline-none"
          />

          <label
            class="inline-flex items-center gap-2 text-xs text-n-slate-11 cursor-pointer"
          >
            <input v-model="privateNote" type="checkbox" class="!m-0" />
            <span>Enviar como nota privada (interna)</span>
          </label>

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
              type="button"
              class="h-9 px-3 rounded-lg border border-n-weak bg-n-solid-1 text-xs font-medium text-n-slate-12"
              @click="openConversation(activeCard)"
            >
              Abrir conversa
            </button>
          </div>

          <button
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
