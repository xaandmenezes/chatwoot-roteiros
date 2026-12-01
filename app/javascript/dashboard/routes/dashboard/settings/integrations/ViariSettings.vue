<script setup>
import { computed, onMounted, reactive, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import ApiClient from 'dashboard/api/ApiClient';
import { useAccount } from 'dashboard/composables/useAccount';
import NextButton from 'dashboard/components-next/button/Button.vue';
import SettingsLayout from '../SettingsLayout.vue';
import BaseSettingsHeader from '../components/BaseSettingsHeader.vue';

const api = new ApiClient('integrations/viari_settings', {
  accountScoped: true,
});
const { accountId } = useAccount();
const { t } = useI18n();
const form = reactive({
  origin: '',
  namespace: '',
  api_key: '',
  event_tags: {
    orcamento: 'viari-orcamento',
    reserva: 'viari-reserva',
    os: 'viari-os',
    pagamento: 'viari-pagamento',
  },
});
const mappings = ref([]);
const origins = ref([]);
const chatwootAgents = ref([]);
const viariUsers = ref([]);
const savedKey = ref(false);
const confirmDisable = ref(false);
const status = ref('');
const statusError = ref(false);
const busy = ref(false);
const loadingUsers = ref(false);
const initialLoading = ref(true);
const context = computed(() => accountId.value);
const NAMESPACE_PLACEHOLDER = 'porto-seguro-roteiros';

const formatAgentOption = agent => `${agent.name} (${agent.email})`;
const formatViariUserOption = user =>
  `${user.nome} (${user.email}) · ${user.perfil}`;

function load(data) {
  origins.value = data.origins || [];
  chatwootAgents.value = data.chatwoot_agents || [];
  viariUsers.value = data.viari_users || [];
  savedKey.value = Boolean(data.has_key);
  form.origin = data.origin || origins.value[0] || '';
  form.namespace = data.namespace || '';
  form.api_key = '';
  form.event_tags = {
    orcamento: data.event_tags?.orcamento || 'viari-orcamento',
    reserva: data.event_tags?.reserva || 'viari-reserva',
    os: data.event_tags?.os || 'viari-os',
    pagamento: data.event_tags?.pagamento || 'viari-pagamento',
  };
  mappings.value = Object.entries(data.actors || {}).map(([agent, actor]) => ({
    agent,
    actor,
  }));
}

async function perform(operation, successMessage = t('VIARI.READY')) {
  if (busy.value) return;
  busy.value = true;
  const original = context.value;
  status.value = '';
  statusError.value = false;
  try {
    const result = await operation();
    if (original === context.value) load(result.data);
    status.value = successMessage;
  } catch {
    status.value = t('VIARI.CONFIG_ERROR');
    statusError.value = true;
  } finally {
    busy.value = false;
    initialLoading.value = false;
  }
}

async function fetchViariUsers() {
  if (loadingUsers.value || !form.origin || (!form.api_key && !savedKey.value))
    return;
  loadingUsers.value = true;
  status.value = '';
  statusError.value = false;
  try {
    const { data } = await window.axios.post(`${api.url}/viari_users`, {
      origin: form.origin,
      namespace: form.namespace,
      api_key: form.api_key,
    });
    viariUsers.value = data.viari_users || [];
    if (data.has_key) {
      savedKey.value = true;
      form.api_key = '';
    }
    if (data.namespace) {
      form.namespace = data.namespace;
    }
    if (!mappings.value.length && viariUsers.value.length) {
      mappings.value.push({ agent: '', actor: '' });
    }
    status.value = t('VIARI.USERS_LOADED');
  } catch {
    status.value = t('VIARI.USERS_FETCH_ERROR');
    statusError.value = true;
  } finally {
    loadingUsers.value = false;
  }
}

function addMapping() {
  mappings.value.push({ agent: '', actor: '' });
}

function removeMapping(index) {
  mappings.value.splice(index, 1);
}

async function save() {
  const actors = Object.fromEntries(
    mappings.value.map(m => [m.agent.trim(), m.actor.trim()])
  );
  if (
    !mappings.value.length ||
    Object.keys(actors).length !== mappings.value.length
  ) {
    status.value = t('VIARI.CONFIG_ERROR');
    statusError.value = true;
    return;
  }
  await perform(() => window.axios.patch(api.url, { ...form, actors }));
}

async function disableIntegration() {
  await perform(async () => {
    await window.axios.delete(api.url);
    confirmDisable.value = false;
    return window.axios.get(api.url);
  });
}

onMounted(() => perform(() => window.axios.get(api.url), ''));
</script>

<template>
  <SettingsLayout :is-loading="initialLoading">
    <template #header>
      <BaseSettingsHeader
        :title="t('VIARI.TITLE')"
        :description="t('VIARI.SETTINGS_DESCRIPTION')"
        icon-name="briefcase"
      />
    </template>
    <template #body>
      <form class="flex max-w-4xl flex-col gap-6 pb-8" @submit.prevent="save">
        <section
          class="flex flex-col gap-4 rounded-xl border border-n-weak bg-n-solid-2 p-6"
        >
          <header class="flex flex-col gap-1">
            <h2 class="m-0 text-base font-semibold text-n-slate-12">
              {{ t('VIARI.CONNECTION_TITLE') }}
            </h2>
            <p class="m-0 text-sm text-n-slate-11">
              {{ t('VIARI.CONNECTION_SUBTITLE') }}
            </p>
          </header>

          <div class="grid grid-cols-1 gap-4 md:grid-cols-2">
            <label class="flex flex-col gap-1.5">
              <span class="text-sm font-medium text-n-slate-12">
                {{ t('VIARI.ORIGIN') }}
              </span>
              <select
                v-model="form.origin"
                required
                class="h-10 w-full rounded-lg border border-n-weak bg-n-alpha-black2 px-3 text-sm text-n-slate-12 focus:border-n-brand focus:outline-none"
              >
                <option v-for="url in origins" :key="url" :value="url">
                  {{ url }}
                </option>
              </select>
            </label>

            <label class="flex flex-col gap-1.5">
              <span class="text-sm font-medium text-n-slate-12">
                {{ t('VIARI.TENANT') }}
              </span>
              <input
                v-model.trim="form.namespace"
                required
                :placeholder="NAMESPACE_PLACEHOLDER"
                class="h-10 w-full rounded-lg border border-n-weak bg-n-alpha-black2 px-3 text-sm text-n-slate-12 focus:border-n-brand focus:outline-none"
              />
            </label>
          </div>

          <div class="flex flex-col gap-3 md:flex-row md:items-end">
            <label class="flex flex-1 flex-col gap-1.5">
              <span
                class="flex items-center gap-2 text-sm font-medium text-n-slate-12"
              >
                {{ t('VIARI.API_KEY') }}
                <span
                  v-if="savedKey"
                  class="rounded-full bg-n-teal-3 px-2 py-0.5 text-xs font-medium text-n-teal-11"
                >
                  {{ t('VIARI.KEY_SAVED') }}
                </span>
              </span>
              <input
                v-model="form.api_key"
                autocomplete="new-password"
                type="password"
                :required="!savedKey"
                :placeholder="savedKey ? '••••••••••••••••' : ''"
                class="h-10 w-full rounded-lg border border-n-weak bg-n-alpha-black2 px-3 text-sm text-n-slate-12 focus:border-n-brand focus:outline-none"
              />
            </label>

            <NextButton
              type="button"
              faded
              slate
              icon="i-lucide-refresh-cw"
              :label="t('VIARI.FETCH_USERS')"
              :is-loading="loadingUsers"
              :disabled="!form.origin || (!form.api_key && !savedKey)"
              @click="fetchViariUsers"
            />
          </div>
        </section>

        <section
          class="flex flex-col gap-4 rounded-xl border border-n-weak bg-n-solid-2 p-6"
        >
          <header
            class="flex flex-col justify-between gap-3 sm:flex-row sm:items-center"
          >
            <div class="flex flex-col gap-1">
              <h2 class="m-0 text-base font-semibold text-n-slate-12">
                {{ t('VIARI.MAPPINGS_TITLE') }}
              </h2>
              <p class="m-0 text-sm text-n-slate-11">
                {{ t('VIARI.MAPPINGS_SUBTITLE') }}
              </p>
            </div>
            <NextButton
              type="button"
              faded
              blue
              sm
              icon="i-lucide-plus"
              :label="t('VIARI.ADD_ACTOR')"
              @click="addMapping"
            />
          </header>

          <p
            v-if="!viariUsers.length"
            class="m-0 rounded-lg border border-n-weak bg-n-alpha-1 px-3 py-2 text-xs text-n-slate-11"
          >
            {{ t('VIARI.USERS_HINT') }}
          </p>

          <p
            v-if="!mappings.length"
            class="m-0 rounded-lg border border-dashed border-n-weak px-4 py-6 text-center text-sm text-n-slate-11"
          >
            {{ t('VIARI.EMPTY_MAPPINGS') }}
          </p>

          <div
            v-for="(mapping, i) in mappings"
            :key="i"
            class="grid grid-cols-1 items-end gap-3 rounded-lg border border-n-weak bg-n-background p-3 md:grid-cols-[1fr_1fr_auto]"
          >
            <label class="flex flex-col gap-1">
              <span class="text-xs font-medium text-n-slate-11">
                {{ t('VIARI.AGENT') }}
              </span>
              <select
                v-if="chatwootAgents.length"
                v-model="mapping.agent"
                required
                class="h-9 w-full rounded-lg border border-n-weak bg-n-alpha-black2 px-2.5 text-sm text-n-slate-12 focus:border-n-brand focus:outline-none"
              >
                <option value="" disabled>
                  {{ t('VIARI.SELECT_AGENT') }}
                </option>
                <option
                  v-for="agent in chatwootAgents"
                  :key="agent.id"
                  :value="agent.id"
                >
                  {{ formatAgentOption(agent) }}
                </option>
              </select>
              <input
                v-else
                v-model="mapping.agent"
                required
                pattern="[1-9][0-9]*"
                class="h-9 w-full rounded-lg border border-n-weak bg-n-alpha-black2 px-2.5 text-sm text-n-slate-12 focus:border-n-brand focus:outline-none"
              />
            </label>

            <label class="flex flex-col gap-1">
              <span class="text-xs font-medium text-n-slate-11">
                {{ t('VIARI.ACTOR') }}
              </span>
              <select
                v-if="viariUsers.length"
                v-model="mapping.actor"
                required
                class="h-9 w-full rounded-lg border border-n-weak bg-n-alpha-black2 px-2.5 text-sm text-n-slate-12 focus:border-n-brand focus:outline-none"
              >
                <option value="" disabled>
                  {{ t('VIARI.SELECT_VIARI_USER') }}
                </option>
                <option
                  v-for="user in viariUsers"
                  :key="user.id"
                  :value="user.id"
                >
                  {{ formatViariUserOption(user) }}
                </option>
              </select>
              <input
                v-else
                v-model="mapping.actor"
                required
                class="h-9 w-full rounded-lg border border-n-weak bg-n-alpha-black2 px-2.5 text-sm text-n-slate-12 focus:border-n-brand focus:outline-none"
              />
            </label>

            <NextButton
              type="button"
              faded
              ruby
              sm
              icon="i-lucide-trash-2"
              :aria-label="t('VIARI.REMOVE')"
              @click="removeMapping(i)"
            />
          </div>
        </section>

        <section
          class="flex flex-col gap-4 rounded-xl border border-n-weak bg-n-solid-2 p-6"
        >
          <header class="flex flex-col gap-1">
            <h2 class="m-0 text-base font-semibold text-n-slate-12">
              {{ t('VIARI.AUTO_TAGS_TITLE') }}
            </h2>
            <p class="m-0 text-sm text-n-slate-11">
              {{ t('VIARI.AUTO_TAGS_SUBTITLE') }}
            </p>
          </header>

          <div class="grid grid-cols-1 gap-4 md:grid-cols-2">
            <label class="flex flex-col gap-1.5">
              <span class="text-sm font-medium text-n-slate-12">
                {{ t('VIARI.TAG_ORCAMENTO') }}
              </span>
              <input
                v-model.trim="form.event_tags.orcamento"
                class="h-10 w-full rounded-lg border border-n-weak bg-n-alpha-black2 px-3 text-sm text-n-slate-12 focus:border-n-brand focus:outline-none"
              />
            </label>
            <label class="flex flex-col gap-1.5">
              <span class="text-sm font-medium text-n-slate-12">
                {{ t('VIARI.TAG_RESERVA') }}
              </span>
              <input
                v-model.trim="form.event_tags.reserva"
                class="h-10 w-full rounded-lg border border-n-weak bg-n-alpha-black2 px-3 text-sm text-n-slate-12 focus:border-n-brand focus:outline-none"
              />
            </label>
            <label class="flex flex-col gap-1.5">
              <span class="text-sm font-medium text-n-slate-12">
                {{ t('VIARI.TAG_OS') }}
              </span>
              <input
                v-model.trim="form.event_tags.os"
                class="h-10 w-full rounded-lg border border-n-weak bg-n-alpha-black2 px-3 text-sm text-n-slate-12 focus:border-n-brand focus:outline-none"
              />
            </label>
            <label class="flex flex-col gap-1.5">
              <span class="text-sm font-medium text-n-slate-12">
                {{ t('VIARI.TAG_PAGAMENTO') }}
              </span>
              <input
                v-model.trim="form.event_tags.pagamento"
                class="h-10 w-full rounded-lg border border-n-weak bg-n-alpha-black2 px-3 text-sm text-n-slate-12 focus:border-n-brand focus:outline-none"
              />
            </label>
          </div>
        </section>

        <div class="flex flex-wrap items-center justify-between gap-4">
          <p
            v-if="status"
            role="status"
            class="m-0 text-sm font-medium"
            :class="statusError ? 'text-n-ruby-11' : 'text-n-teal-11'"
          >
            {{ status }}
          </p>
          <span v-else />
          <NextButton
            type="submit"
            blue
            :is-loading="busy"
            :label="t('VIARI.SAVE')"
          />
        </div>

        <section
          v-if="savedKey"
          class="flex flex-col gap-3 rounded-xl border border-n-ruby-6 bg-n-ruby-2/40 p-5"
        >
          <label
            class="flex cursor-pointer items-center gap-2 text-sm text-n-slate-12"
          >
            <input v-model="confirmDisable" type="checkbox" />
            <span>{{ t('VIARI.DISABLE') }}</span>
          </label>
          <div v-if="confirmDisable">
            <NextButton
              type="button"
              ruby
              sm
              :is-loading="busy"
              :label="t('VIARI.DISABLE')"
              @click="disableIntegration"
            />
          </div>
        </section>
      </form>
    </template>
  </SettingsLayout>
</template>
