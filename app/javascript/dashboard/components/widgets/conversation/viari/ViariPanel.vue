<script setup>
import { computed, onBeforeUnmount, onMounted, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { copyTextToClipboard } from 'shared/helpers/clipboard';
import { emitter } from 'shared/helpers/mitt';
import { BUS_EVENTS } from 'shared/constants/busEvents';
import { useAbortableRequest } from 'dashboard/composables/useAbortableRequest';
import api from 'dashboard/api/integrations/viari';
import NativeModal from './ViariNativeModal.vue';
import { runIntention } from './intention';

const props = defineProps({
  conversationId: { type: Number, required: true },
  contact: { type: Object, required: true },
  inlineNative: { type: Boolean, default: false },
});
const emit = defineEmits(['expand']);
const { t, locale } = useI18n();
const resolvedLocale = computed(() => {
  const raw = String(locale?.value || 'pt-BR').replace(/_/g, '-');
  try {
    return Intl.NumberFormat.supportedLocalesOf([raw]).length ? raw : 'pt-BR';
  } catch {
    return 'pt-BR';
  }
});
const request = useAbortableRequest();
const context = ref(null);
const detail = ref(null);
const auditEvents = ref([]);
const selected = ref('');
const negotiations = ref([]);
const negotiation = computed(() =>
  negotiations.value.find(item => item.id === selected.value)
);
const stage = ref('quote');
const selectedGroup = ref('');
const selectedQuote = ref('');
const selectedReservation = ref('');
const relatedReservations = computed(() =>
  negotiations.value.filter(
    item =>
      item.tipo === 'reserva' &&
      item.reservaIds.some(id => negotiation.value?.reservaIds.includes(id))
  )
);
const relatedQuotes = computed(() =>
  negotiations.value.filter(
    item =>
      item.tipo === 'orcamento' &&
      item.orcamentoIds.some(id => negotiation.value?.orcamentoIds.includes(id))
  )
);
const activeNegotiation = computed(() =>
  stage.value === 'quote'
    ? negotiations.value.find(item => item.id === selectedQuote.value)
    : negotiations.value.find(
        item => item.tipo === 'os' && item.grupoId === selectedGroup.value
      ) ||
      negotiations.value.find(item => item.id === selectedReservation.value) ||
      (negotiation.value?.tipo !== 'orcamento' ? negotiation.value : null)
);
const error = ref('');
const session = ref(null);
const MODAL_REFRESH_INTERVAL = 15000;
let refreshTimer;
onBeforeUnmount(() => clearInterval(refreshTimer));
const candidates = ref(null);
const linking = ref(false);
const linkingDialog = ref(null);
watch(linking, value => {
  if (value) linkingDialog.value.showModal();
  else linkingDialog.value.close();
});
const proposal = ref('');
const copiedProposal = ref(false);
watch(
  () => activeNegotiation.value?.id,
  () => {
    proposal.value = '';
    copiedProposal.value = false;
  }
);
const can = action => context.value?.acoes?.includes(action);
const hideContactPhone = computed(() =>
  Boolean(context.value?.hideContactPhone)
);
const canOpenNative = computed(() => context.value?.canOpenNative !== false);
const items = computed(() => activeNegotiation.value?.passeios || []);
const totals = computed(() => activeNegotiation.value?.financeiro);
const STAGE_SEPARATOR = '—';
const OPERATOR_SEPARATOR = '↔';
const pax = ['Adt', 'Chd', 'Inf', 'Sen', 'Free'];
const money = value =>
  value == null
    ? '—'
    : new Intl.NumberFormat(resolvedLocale.value, {
        style: 'currency',
        currency: 'BRL',
      }).format(Number(value));
const date = value =>
  value ? value.slice(0, 10).split('-').reverse().join('/') : '—';
const dateTime = value => {
  if (!value) return '—';
  const parsed = new Date(value);
  if (Number.isNaN(parsed.getTime())) return date(value);
  return new Intl.DateTimeFormat(resolvedLocale.value, {
    day: '2-digit',
    month: '2-digit',
    year: 'numeric',
    hour: '2-digit',
    minute: '2-digit',
  }).format(parsed);
};
const eventLabel = key => {
  const map = {
    orcamento: t('VIARI.EVENT_ORCAMENTO'),
    reserva: t('VIARI.EVENT_RESERVA'),
    os: t('VIARI.EVENT_OS'),
    pagamento: t('VIARI.EVENT_PAGAMENTO'),
  };
  return map[key] || key;
};
async function run(operation) {
  error.value = '';
  try {
    await request.run(operation);
  } catch (e) {
    error.value = e.response?.data?.error?.mensagem || t('VIARI.ERROR');
  }
}
const read = (action, params, signal) =>
  api.read(props.conversationId, action, params, signal);
const command = (action, params, signal) =>
  runIntention(
    [
      context.value.accountId,
      context.value.userId,
      props.conversationId,
      props.contact.id,
    ],
    action,
    params,
    key => api.command(props.conversationId, action, params, key, signal)
  );
function selectNegotiation(id) {
  selected.value = id;
  proposal.value = '';
  copiedProposal.value = false;
  selectedReservation.value = relatedReservations.value[0]?.id || '';
  selectedQuote.value = relatedQuotes.value[0]?.id || '';
  selectedGroup.value =
    negotiation.value?.grupoId || negotiation.value?.grupoIds[0] || '';
  stage.value = negotiation.value?.tipo === 'orcamento' ? 'quote' : 'order';
}
async function refresh(signal) {
  context.value = await read('contexto', {}, signal);
  auditEvents.value = Array.isArray(context.value.auditEvents)
    ? context.value.auditEvents
    : [];
  detail.value = context.value.clienteId
    ? await read('cliente_detalhe', {}, signal)
    : null;
  if (context.value.clienteId) {
    const summary = await read('resumo_comercial', {}, signal);
    negotiations.value = summary.negociacoes;
    if (Array.isArray(summary.auditEvents)) {
      auditEvents.value = summary.auditEvents;
    }
  } else {
    negotiations.value = [];
  }
  proposal.value = '';
  copiedProposal.value = false;
  if (!negotiations.value.some(item => item.id === selected.value)) {
    selectNegotiation(negotiations.value[0]?.id || '');
    return;
  }
  if (!negotiation.value.grupoIds.includes(selectedGroup.value))
    selectedGroup.value =
      negotiation.value.grupoId || negotiation.value.grupoIds[0] || '';
  if (
    !relatedReservations.value.some(
      item => item.id === selectedReservation.value
    )
  )
    selectedReservation.value = relatedReservations.value[0]?.id || '';
  if (!relatedQuotes.value.some(item => item.id === selectedQuote.value))
    selectedQuote.value = relatedQuotes.value[0]?.id || '';
  if (stage.value === 'quote' && !selectedQuote.value) stage.value = 'order';
  if (
    stage.value !== 'quote' &&
    !selectedGroup.value &&
    !selectedReservation.value &&
    negotiation.value.tipo === 'orcamento'
  )
    stage.value = 'quote';
}
async function openNative(destino, signal, target = null) {
  const result = await command(
    'abrir_nativo',
    {
      dados: {
        destino,
        ...(target?.orcamentoId ? { orcamentoId: target.orcamentoId } : {}),
        ...(target?.reservaId ? { reservaId: target.reservaId } : {}),
        ...(target?.grupoId ? { grupoId: target.grupoId } : {}),
        ...(!target &&
        ['orcamento', 'orcamento_editar', 'orcamento_converter'].includes(
          destino
        ) &&
        negotiation.value?.orcamentoIds?.length
          ? {
              orcamentoId: (stage.value === 'quote'
                ? activeNegotiation.value
                : negotiation.value
              ).orcamentoIds[0],
            }
          : {}),
        ...(!target &&
        ['os', 'pagamento'].includes(destino) &&
        activeNegotiation.value?.grupoId
          ? { grupoId: activeNegotiation.value.grupoId }
          : {}),
        ...(!target &&
        ['reserva', 'pagamento'].includes(destino) &&
        activeNegotiation.value?.tipo === 'reserva'
          ? { reservaId: activeNegotiation.value.reservaIds[0] }
          : {}),
      },
    },
    signal
  );
  const url = new URL(result.url);
  const allowedLocalHttp =
    url.protocol === 'http:' &&
    ['localhost', '127.0.0.1'].includes(url.hostname);
  if (
    result.mode === 'external' ||
    url.origin !== result.origin ||
    (url.protocol !== 'https:' && !allowedLocalHttp) ||
    !result.channel
  ) {
    error.value = t('VIARI.NATIVE_UNAVAILABLE');
    return false;
  }
  session.value = result;
  return true;
}
async function closeNative() {
  session.value = null;
  await run(refresh);
}
async function find(signal) {
  candidates.value = (await read('cliente_buscar', {}, signal)).clientes;
}
async function savedNative(event) {
  session.value = null;
  await run(async signal => {
    if (!context.value?.clienteId && event?.clienteId) {
      await command(
        'cliente_vincular',
        { clienteId: event.clienteId, recemCriado: true },
        signal
      );
      await refresh(signal);
      return;
    }
    await refresh(signal);
    if (!context.value.clienteId) {
      linking.value = true;
      await find(signal);
    }
  });
}
async function navigateNative(event) {
  const destinations = [
    'orcamento_converter',
    'orcamento_editar',
    'pagamento',
    'cliente_editar',
    'os',
    'reserva',
  ];
  if (!destinations.includes(event.destino)) return;
  await run(async signal => {
    const opened = await openNative(event.destino, signal, event);
    if (!opened) return;
    await refresh(signal);
    const target = negotiations.value.find(item => {
      if (event.grupoId)
        return item.tipo === 'os' && item.grupoId === event.grupoId;
      if (event.reservaId)
        return (
          item.tipo === 'reserva' && item.reservaIds.includes(event.reservaId)
        );
      return (
        event.orcamentoId &&
        item.tipo === 'orcamento' &&
        item.orcamentoIds.includes(event.orcamentoId)
      );
    });
    if (target) {
      selectNegotiation(target.id);
      if (event.destino === 'pagamento') stage.value = 'payment';
    }
  });
}
async function link(customer, signal) {
  await command('cliente_vincular', { clienteId: customer.id }, signal);
  linking.value = false;
  await refresh(signal);
}
async function quickCreateCustomer(signal) {
  const fallbackName =
    hideContactPhone.value && !canOpenNative.value && props.contact?.id
      ? `Contato #${props.contact.id}`
      : '';
  const nome = String(
    props.contact.name ||
      (!hideContactPhone.value ? props.contact.phone_number : '') ||
      props.contact.email ||
      fallbackName
  ).trim();
  if (nome.length < 2) {
    if (canOpenNative.value) await openNative('cliente_criar', signal);
    return;
  }
  const dados = { nome };
  const telefone = hideContactPhone.value
    ? ''
    : String(props.contact.phone_number || '').trim();
  const email = String(props.contact.email || '').trim();
  if (telefone) dados.telefone = telefone;
  if (email) dados.email = email;
  await command('cliente_criar', { dados }, signal);
  await refresh(signal);
}
async function prepare(signal) {
  const orcamentoId = activeNegotiation.value.orcamentoIds[0];
  const response = await read('orcamento', { orcamentoId }, signal);
  if (
    signal.aborted ||
    activeNegotiation.value?.orcamentoIds[0] !== orcamentoId
  )
    return;
  const quote = response.orcamento || response;
  const result = await command(
    'orcamento_enviar',
    {
      orcamentoId,
      dados: { revisao: quote.revisao || quote.atualizadoEm },
    },
    signal
  );
  if (
    signal.aborted ||
    activeNegotiation.value?.orcamentoIds[0] !== orcamentoId
  )
    return;
  await refresh(signal);
  if (
    signal.aborted ||
    activeNegotiation.value?.orcamentoIds[0] !== orcamentoId
  )
    return;
  proposal.value = result.textoWhatsapp || '';
  copiedProposal.value = false;
}
async function copyProposal(signal) {
  copiedProposal.value = false;
  const orcamentoId = activeNegotiation.value.orcamentoIds[0];
  const result = await read('orcamento_texto', { orcamentoId }, signal);
  if (
    signal.aborted ||
    activeNegotiation.value?.orcamentoIds[0] !== orcamentoId
  )
    return;
  proposal.value = result.textoWhatsapp;
  await copyTextToClipboard(proposal.value);
  if (
    !signal.aborted &&
    activeNegotiation.value?.orcamentoIds[0] === orcamentoId
  )
    copiedProposal.value = true;
}
watch(session, value => {
  emit('expand', Boolean(value));
  clearInterval(refreshTimer);
  if (value)
    refreshTimer = setInterval(() => {
      if (!request.isPending.value) run(refresh);
    }, MODAL_REFRESH_INTERVAL);
});
onMounted(() => run(refresh));
</script>

<template>
  <section
    class="flex min-h-0 min-w-0 flex-1 flex-col gap-3 text-sm"
    :aria-busy="request.isPending.value"
  >
    <p
      v-if="error"
      role="alert"
      class="m-0 rounded-lg border border-n-ruby-6 bg-n-ruby-2 px-3 py-2 text-xs text-n-ruby-11"
    >
      {{ error }}
    </p>
    <p
      v-if="request.isPending.value"
      role="status"
      class="m-0 text-xs text-n-slate-11"
    >
      {{ t('VIARI.LOADING') }}
    </p>
    <NativeModal
      v-if="session && inlineNative"
      :session="session"
      inline
      @saved="savedNative"
      @navigate="navigateNative"
      @refresh="run(refresh)"
      @close="closeNative"
    />
    <template v-else>
      <div
        v-if="context?.viariActor?.nome || context?.agentName"
        class="rounded-xl border border-n-weak bg-n-solid-2 px-3 py-2 text-xs text-n-slate-11"
      >
        <span class="font-medium text-n-slate-12">
          {{ t('VIARI.OPERATOR') }}
        </span>
        {{ context.agentName || '—' }}
        <span v-if="context.viariActor?.nome">
          {{ OPERATOR_SEPARATOR }} {{ context.viariActor.nome }}
        </span>
      </div>
      <div
        v-if="context && !context.clienteId"
        class="flex flex-col gap-2.5 rounded-xl border border-n-weak bg-n-solid-2 p-3"
      >
        <p class="m-0 text-xs text-n-slate-11">
          {{ t('VIARI.LINK_REQUIRED') }}
        </p>
        <p v-if="hideContactPhone" class="m-0 text-[11px] text-n-slate-11">
          {{ t('VIARI.PHONE_AUTO_LINKED') }}
        </p>
        <button
          type="button"
          class="flex items-center justify-center gap-1.5 rounded-lg border border-n-weak bg-n-alpha-1 px-3 py-2 text-xs font-medium text-n-slate-12 hover:bg-n-alpha-2"
          @click="
            linking = true;
            run(find);
          "
        >
          {{ t('VIARI.SEARCH') }}
        </button>
        <button
          v-if="can('cliente_criar')"
          type="button"
          class="flex items-center justify-center gap-1.5 rounded-lg bg-n-brand px-3 py-2 text-xs font-medium text-white hover:opacity-90"
          @click="run(quickCreateCustomer)"
        >
          {{ t('VIARI.NEW_CUSTOMER') }}
        </button>
      </div>
      <template v-if="detail">
        <div
          class="flex flex-col gap-3 rounded-xl border border-n-weak bg-n-solid-2 p-3"
        >
          <header class="flex items-center justify-between gap-2">
            <div class="flex min-w-0 items-center gap-1.5">
              <strong class="truncate text-sm text-n-slate-12">{{
                detail.cliente.nome
              }}</strong>
              <span
                v-if="detail.cliente.id || context?.clienteId"
                class="shrink-0 rounded bg-n-alpha-2 px-1.5 py-0.5 font-mono text-[11px] text-n-slate-11"
              >
                {{ t('VIARI.CUSTOMER_ID') }} #{{
                  detail.cliente.id || context.clienteId
                }}
              </span>
            </div>
            <button
              v-if="can('cliente_editar') && canOpenNative"
              type="button"
              class="rounded-md px-2 py-1 text-xs font-medium text-n-brand hover:bg-n-alpha-2"
              @click="run(signal => openNative('cliente', signal))"
            >
              {{ t('VIARI.EDIT') }}
            </button>
          </header>
          <label class="flex flex-col gap-1">
            <span class="text-xs font-medium text-n-slate-11">{{
              t('VIARI.NEGOTIATION')
            }}</span>
            <select
              :value="selected"
              class="h-9 w-full min-w-0 rounded-lg border border-n-weak bg-n-alpha-black2 px-2.5 text-xs text-n-slate-12 focus:border-n-brand focus:outline-none"
              @change="selectNegotiation($event.target.value)"
            >
              <option v-if="!negotiations.length" value="">
                {{ t('VIARI.NO_QUOTES') }}
              </option>
              <option
                v-for="item in negotiations"
                :key="item.id"
                :value="item.id"
              >
                {{ item.codigo || item.id }} ·
                {{ item.status || date(item.passeios[0]?.data) }}
              </option>
            </select>
          </label>
          <div v-if="canOpenNative" class="grid grid-cols-2 gap-2">
            <button
              v-if="can('orcamento_criar')"
              type="button"
              class="flex items-center justify-center rounded-lg bg-n-brand px-2.5 py-2 text-xs font-medium text-white hover:opacity-90"
              @click="run(signal => openNative('orcamento_novo', signal))"
            >
              {{ t('VIARI.QUOTE') }}
            </button>
            <button
              v-if="can('reserva_criar')"
              type="button"
              class="flex items-center justify-center rounded-lg border border-n-weak bg-n-alpha-1 px-2.5 py-2 text-xs font-medium text-n-slate-12 hover:bg-n-alpha-2"
              @click="run(signal => openNative('reserva_criar', signal))"
            >
              {{ t('VIARI.NEW_ORDER') }}
            </button>
          </div>
        </div>
        <template v-if="negotiation">
          <nav
            class="flex items-center justify-between gap-1 rounded-xl bg-n-alpha-2 p-1"
            :aria-label="t('VIARI.STAGES')"
          >
            <button
              type="button"
              :disabled="!negotiation.orcamentoIds.length"
              :aria-current="stage === 'quote' ? 'step' : undefined"
              class="flex-1 rounded-lg px-2 py-1.5 text-center text-xs font-medium transition-colors disabled:opacity-40"
              :class="
                stage === 'quote'
                  ? 'bg-n-solid-2 text-n-slate-12 shadow-sm'
                  : 'text-n-slate-11 hover:text-n-slate-12'
              "
              @click="stage = 'quote'"
            >
              {{ t('VIARI.QUOTE_STAGE') }}
            </button>
            <span aria-hidden="true" class="text-xs text-n-slate-9">{{
              STAGE_SEPARATOR
            }}</span>
            <button
              type="button"
              :disabled="
                !negotiation.grupoIds.length && !negotiation.reservaIds.length
              "
              :aria-current="stage === 'order' ? 'step' : undefined"
              class="flex-1 rounded-lg px-2 py-1.5 text-center text-xs font-medium transition-colors disabled:opacity-40"
              :class="
                stage === 'order'
                  ? 'bg-n-solid-2 text-n-slate-12 shadow-sm'
                  : 'text-n-slate-11 hover:text-n-slate-12'
              "
              @click="stage = 'order'"
            >
              {{ t('VIARI.ORDER') }}
            </button>
            <span aria-hidden="true" class="text-xs text-n-slate-9">{{
              STAGE_SEPARATOR
            }}</span>
            <button
              type="button"
              :disabled="
                !negotiation.grupoIds.length && !negotiation.reservaIds.length
              "
              :aria-current="stage === 'payment' ? 'step' : undefined"
              class="flex-1 rounded-lg px-2 py-1.5 text-center text-xs font-medium transition-colors disabled:opacity-40"
              :class="
                stage === 'payment'
                  ? 'bg-n-solid-2 text-n-slate-12 shadow-sm'
                  : 'text-n-slate-11 hover:text-n-slate-12'
              "
              @click="stage = 'payment'"
            >
              {{ t('VIARI.PAYMENT_STAGE') }}
            </button>
          </nav>
          <select
            v-if="stage !== 'quote' && negotiation.grupoIds.length > 1"
            v-model="selectedGroup"
            :aria-label="t('VIARI.ORDER')"
          >
            <option v-for="id in negotiation.grupoIds" :key="id" :value="id">
              {{
                negotiations.find(
                  item => item.tipo === 'os' && item.grupoId === id
                )?.codigo || id
              }}
            </option>
          </select>
          <select
            v-if="stage === 'quote' && relatedQuotes.length > 1"
            v-model="selectedQuote"
            :aria-label="t('VIARI.QUOTE_STAGE')"
          >
            <option
              v-for="item in relatedQuotes"
              :key="item.id"
              :value="item.id"
            >
              {{ item.codigo || item.id }}
            </option>
          </select>
          <select
            v-if="
              stage !== 'quote' &&
              !negotiation.grupoIds.length &&
              relatedReservations.length > 1
            "
            v-model="selectedReservation"
            :aria-label="t('VIARI.ORDER')"
          >
            <option
              v-for="item in relatedReservations"
              :key="item.id"
              :value="item.id"
            >
              {{ item.codigo || item.id }}
            </option>
          </select>
          <ol
            v-if="stage !== 'payment'"
            class="m-0 flex list-none flex-col gap-2 p-0"
          >
            <li
              v-for="item in items"
              :key="item.id"
              class="rounded-lg border border-n-weak p-2"
            >
              <p class="m-0 font-medium">
                {{
                  item.produtoNome ||
                  item.produto?.nome ||
                  item.agenda?.produto?.nome ||
                  item.nome
                }}
              </p>
              <p class="m-0 text-xs text-n-slate-11">
                {{ date(item.data) }} {{ item.horario || '' }}
              </p>
              <p class="m-0 text-xs">
                {{
                  pax
                    .map(
                      type =>
                        type.toUpperCase() + ' ' + (item['qtd' + type] ?? 0)
                    )
                    .join(' · ')
                }}
                <span class="ms-2">
                  {{ t('VIARI.PAX') }} {{ item.totalPax }}
                </span>
              </p>
              <p v-if="item.status" class="m-0 text-xs">
                {{
                  item.status === 'cancelada'
                    ? t('VIARI.CANCELED_ACTIVITY')
                    : item.status === 'noshow'
                      ? t('VIARI.NO_SHOW_ACTIVITY')
                      : item.status
                }}
              </p>
              <p
                v-if="['cancelada', 'noshow'].includes(item.status)"
                class="m-0 text-end font-medium"
              >
                {{ t('VIARI.RETENTION_FINANCIAL') }}
                {{ money(item.valorFinanceiro) }}
              </p>
              <p v-else-if="stage !== 'quote'" class="m-0 text-end font-medium">
                {{ t('VIARI.CURRENT_AMOUNT') }} {{ money(item.valor) }}
              </p>
              <dl class="m-0 grid grid-cols-2 gap-1 text-xs">
                <dt>
                  {{
                    ['cancelada', 'noshow'].includes(item.status)
                      ? t('VIARI.RECORDED_PIX')
                      : t('VIARI.PIX_CASH')
                  }}
                </dt>
                <dd class="m-0 text-end">{{ money(item.valorPix) }}</dd>
                <dt>
                  {{
                    ['cancelada', 'noshow'].includes(item.status)
                      ? t('VIARI.RECORDED_CARD')
                      : t('VIARI.CARD_OTHER')
                  }}
                </dt>
                <dd class="m-0 text-end">{{ money(item.valorNormal) }}</dd>
              </dl>
            </li>
          </ol>
          <dl class="m-0 grid grid-cols-2 gap-1 rounded-lg bg-n-alpha-2 p-2">
            <template v-if="stage !== 'quote' || totals?.condicao">
              <dt>{{ t('VIARI.EFFECTIVE_TOTAL') }}</dt>
              <dd class="m-0 text-end">{{ money(totals?.total) }}</dd>
            </template>
            <dt>
              {{
                stage === 'payment'
                  ? t('VIARI.RECORDED_CARD')
                  : t('VIARI.CARD_OTHER')
              }}
            </dt>
            <dd class="m-0 text-end">{{ money(totals?.totalNormal) }}</dd>
            <dt>
              {{
                stage === 'payment'
                  ? t('VIARI.RECORDED_PIX')
                  : t('VIARI.PIX_CASH')
              }}
            </dt>
            <dd class="m-0 text-end">{{ money(totals?.totalPix) }}</dd>
            <dt>{{ t('VIARI.TOTAL_PAID') }}</dt>
            <dd class="m-0 text-end">{{ money(totals?.pago) }}</dd>
            <dt>{{ t('VIARI.BALANCE') }}</dt>
            <dd class="m-0 text-end">{{ money(totals?.saldo) }}</dd>
          </dl>
          <dl
            v-if="
              activeNegotiation?.gerencial?.vendedorNome ||
              activeNegotiation?.gerencial?.criadoEm
            "
            class="m-0 grid grid-cols-2 gap-1 rounded-lg border border-n-weak px-2.5 py-2 text-xs"
          >
            <template v-if="activeNegotiation?.gerencial?.vendedorNome">
              <dt class="text-n-slate-11">{{ t('VIARI.CREATED_BY') }}</dt>
              <dd class="m-0 text-end font-medium">
                {{ activeNegotiation.gerencial.vendedorNome }}
              </dd>
            </template>
            <template v-if="activeNegotiation?.gerencial?.criadoEm">
              <dt class="text-n-slate-11">{{ t('VIARI.CREATED_AT') }}</dt>
              <dd class="m-0 text-end">
                {{ dateTime(activeNegotiation.gerencial.criadoEm) }}
              </dd>
            </template>
          </dl>
          <template v-if="stage === 'payment'">
            <dl
              class="m-0 grid grid-cols-2 gap-1 rounded-lg border border-n-weak p-2"
            >
              <dt>{{ t('VIARI.PIX_BALANCE') }}</dt>
              <dd class="m-0 text-end">{{ money(totals?.saldoPix) }}</dd>
              <dt>{{ t('VIARI.CARD_BALANCE') }}</dt>
              <dd class="m-0 text-end">{{ money(totals?.saldoCartao) }}</dd>
              <dt>{{ t('VIARI.APPLICABLE_PIX_TOTAL') }}</dt>
              <dd class="m-0 text-end">
                {{ money(totals?.totalPixAplicavel) }}
              </dd>
            </dl>
            <p
              v-if="totals?.condicao === 'normal'"
              role="status"
              class="m-0 text-xs"
            >
              {{ t('VIARI.NORMAL_APPLIED') }}
            </p>
          </template>
          <button
            v-if="canOpenNative"
            type="button"
            class="text-start text-n-brand"
            @click="
              run(signal =>
                openNative(
                  stage === 'quote'
                    ? 'orcamento'
                    : stage === 'payment'
                      ? 'pagamento'
                      : activeNegotiation.tipo === 'reserva'
                        ? 'reserva'
                        : 'os',
                  signal
                )
              )
            "
          >
            {{ t('VIARI.OPEN_NATIVE') }}
          </button>
          <button
            v-if="
              stage === 'quote' &&
              negotiation.orcamentoIds.length &&
              activeNegotiation?.status === 'rascunho' &&
              can('orcamento_enviar')
            "
            type="button"
            class="text-start text-n-brand"
            @click="run(prepare)"
          >
            {{ t('VIARI.MARK_PROPOSAL_SENT') }}
          </button>
          <button
            v-if="
              stage === 'quote' &&
              activeNegotiation?.orcamentoIds.length &&
              can('orcamento_texto')
            "
            type="button"
            class="text-start text-n-brand"
            @click="run(copyProposal)"
          >
            {{ t('VIARI.COPY_PROPOSAL') }}
          </button>
          <p v-if="copiedProposal" role="status" class="m-0 text-xs">
            {{ t('VIARI.PROPOSAL_COPIED') }}
          </p>
          <button
            v-if="proposal"
            type="button"
            class="text-start text-n-brand"
            @click="emitter.emit(BUS_EVENTS.INSERT_INTO_RICH_EDITOR, proposal)"
          >
            {{ t('VIARI.COMPOSER') }}
          </button>
        </template>
      </template>
      <div
        v-if="auditEvents.length"
        class="flex flex-col gap-1.5 rounded-lg border border-n-weak bg-n-alpha-1 p-2.5 text-xs"
      >
        <p class="m-0 font-semibold text-n-slate-12">
          {{ t('VIARI.TAGS_AUDIT') }}
        </p>
        <ul class="m-0 flex list-none flex-col gap-1.5 p-0">
          <li
            v-for="item in auditEvents"
            :key="item.event"
            class="flex flex-col gap-0.5 rounded border border-n-weak bg-n-background px-2 py-1.5"
          >
            <div class="flex items-center justify-between gap-2">
              <span class="font-medium text-n-slate-12">
                {{ eventLabel(item.event) }}
              </span>
              <span
                class="rounded bg-n-alpha-2 px-1.5 py-0.5 font-mono text-[11px] text-n-brand"
              >
                #{{ item.tag }}
              </span>
            </div>
            <p class="m-0 text-[11px] text-n-slate-11">
              {{ t('VIARI.TAG_APPLIED_AT') }}: {{ dateTime(item.applied_at) }}
              <span v-if="item.vendedor_nome || item.actor_name">
                · {{ item.vendedor_nome || item.actor_name }}
              </span>
            </p>
          </li>
        </ul>
      </div>
      <button
        type="button"
        class="text-start text-n-brand"
        @click="run(refresh)"
      >
        {{ t('VIARI.REFRESH') }}
      </button>
    </template>
    <dialog
      ref="linkingDialog"
      class="fixed inset-0 z-50 rounded-xl border border-n-weak bg-n-background p-4"
      :aria-label="t('VIARI.SEARCH')"
      @cancel.prevent="linking = false"
    >
      <div class="flex flex-col gap-3">
        <p v-if="candidates && !candidates.length" class="m-0">
          {{ t('VIARI.NO_MATCH') }}
        </p>
        <button
          v-for="candidate in can('cliente_vincular') ? candidates : []"
          :key="candidate.id"
          type="button"
          class="text-start text-n-brand"
          @click="run(signal => link(candidate, signal))"
        >
          {{
            [
              t('VIARI.LINK'),
              `${t('VIARI.CUSTOMER_ID')} #${candidate.id}`,
              candidate.nome,
              candidate.telefone,
            ]
              .filter(Boolean)
              .join(' · ')
          }}
        </button>
        <button type="button" @click="linking = false">
          {{ t('VIARI.CLOSE') }}
        </button>
      </div>
    </dialog>
    <NativeModal
      v-if="session && !inlineNative"
      :session="session"
      @saved="savedNative"
      @navigate="navigateNative"
      @refresh="run(refresh)"
      @close="closeNative"
    />
  </section>
</template>
