<script setup>
import { computed, onMounted, reactive, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import ApiClient from 'dashboard/api/ApiClient';
import { useAccount } from 'dashboard/composables/useAccount';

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
    orcamento: '',
    reserva: '',
    os: '',
    pagamento: '',
  },
});
const mappings = ref([]);
const origins = ref([]);
const chatwootAgents = ref([]);
const viariUsers = ref([]);
const savedKey = ref(false);
const confirmDisable = ref(false);
const status = ref('');
const busy = ref(false);
const context = computed(() => accountId.value);

function load(data) {
  origins.value = data.origins || [];
  chatwootAgents.value = data.chatwoot_agents || [];
  viariUsers.value = data.viari_users || [];
  savedKey.value = data.has_key;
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
async function perform(operation) {
  if (busy.value) return;
  busy.value = true;
  const original = context.value;
  status.value = '';
  try {
    const result = await operation();
    if (original === context.value) load(result.data);
    status.value = t('VIARI.READY');
  } catch {
    status.value = t('VIARI.CONFIG_ERROR');
  } finally {
    busy.value = false;
  }
}
async function save() {
  const actors = Object.fromEntries(
    mappings.value.map(m => [m.agent.trim(), m.actor.trim()])
  );
  if (Object.keys(actors).length !== mappings.value.length) {
    status.value = t('VIARI.CONFIG_ERROR');
    return;
  }
  await perform(() => window.axios.patch(api.url, { ...form, actors }));
}
onMounted(() => perform(() => window.axios.get(api.url)));
</script>

<template>
  <form class="flex max-w-xl flex-col gap-4 p-6" @submit.prevent="save">
    <h1>{{ t('VIARI.TITLE') }}</h1>
    <label>
      <span>{{ t('VIARI.ORIGIN') }}</span>
      <select v-model="form.origin" required>
        <option v-for="url in origins" :key="url">{{ url }}</option>
      </select>
    </label>
    <label>
      <span>{{ t('VIARI.TENANT') }}</span>
      <input v-model.trim="form.namespace" required />
    </label>
    <label>
      <span>{{ t('VIARI.API_KEY') }}</span>
      <input
        v-model="form.api_key"
        autocomplete="new-password"
        type="password"
        :required="!savedKey"
        :placeholder="savedKey ? '••••••••' : ''"
      />
    </label>
    <div
      v-for="(mapping, i) in mappings"
      :key="i"
      class="flex flex-wrap items-end gap-2"
    >
      <label class="flex flex-1 flex-col gap-1">
        <span class="text-xs font-medium">{{ t('VIARI.AGENT') }}</span>
        <select
          v-if="chatwootAgents.length"
          v-model="mapping.agent"
          required
          class="rounded border border-n-weak bg-n-background px-2 py-1.5 text-sm"
        >
          <option value="" disabled>{{ t('VIARI.SELECT_AGENT') }}</option>
          <option
            v-for="agent in chatwootAgents"
            :key="agent.id"
            :value="agent.id"
          >
            {{ agent.name }} ({{ agent.email }})
          </option>
        </select>
        <input
          v-else
          v-model="mapping.agent"
          required
          pattern="[1-9][0-9]*"
          class="rounded border border-n-weak bg-n-background px-2 py-1.5 text-sm"
        />
      </label>
      <label class="flex flex-1 flex-col gap-1">
        <span class="text-xs font-medium">{{ t('VIARI.ACTOR') }}</span>
        <select
          v-if="viariUsers.length"
          v-model="mapping.actor"
          required
          class="rounded border border-n-weak bg-n-background px-2 py-1.5 text-sm"
        >
          <option value="" disabled>{{ t('VIARI.SELECT_VIARI_USER') }}</option>
          <option v-for="user in viariUsers" :key="user.id" :value="user.id">
            {{ user.nome }} ({{ user.email }}) · {{ user.perfil }}
          </option>
        </select>
        <input
          v-else
          v-model="mapping.actor"
          required
          class="rounded border border-n-weak bg-n-background px-2 py-1.5 text-sm"
        />
      </label>
      <button
        type="button"
        class="text-n-ruby-9"
        @click="mappings.splice(i, 1)"
      >
        {{ t('VIARI.REMOVE') }}
      </button>
    </div>
    <button
      type="button"
      class="self-start text-n-brand"
      @click="mappings.push({ agent: '', actor: '' })"
    >
      {{ t('VIARI.ADD_ACTOR') }}
    </button>
    <fieldset class="flex flex-col gap-2 rounded-lg border border-n-weak p-3">
      <legend class="px-1 text-sm font-semibold">
        {{ t('VIARI.AUTO_TAGS_TITLE') }}
      </legend>
      <label class="flex flex-col gap-1">
        <span class="text-xs">{{ t('VIARI.TAG_ORCAMENTO') }}</span>
        <input
          v-model.trim="form.event_tags.orcamento"
          class="rounded border border-n-weak bg-n-background px-2 py-1.5 text-sm"
        />
      </label>
      <label class="flex flex-col gap-1">
        <span class="text-xs">{{ t('VIARI.TAG_RESERVA') }}</span>
        <input
          v-model.trim="form.event_tags.reserva"
          class="rounded border border-n-weak bg-n-background px-2 py-1.5 text-sm"
        />
      </label>
      <label class="flex flex-col gap-1">
        <span class="text-xs">{{ t('VIARI.TAG_OS') }}</span>
        <input
          v-model.trim="form.event_tags.os"
          class="rounded border border-n-weak bg-n-background px-2 py-1.5 text-sm"
        />
      </label>
      <label class="flex flex-col gap-1">
        <span class="text-xs">{{ t('VIARI.TAG_PAGAMENTO') }}</span>
        <input
          v-model.trim="form.event_tags.pagamento"
          class="rounded border border-n-weak bg-n-background px-2 py-1.5 text-sm"
        />
      </label>
    </fieldset>
    <button :disabled="busy" type="submit">{{ t('VIARI.SAVE') }}</button>
    <label v-if="savedKey"
      ><input v-model="confirmDisable" type="checkbox" />{{
        t('VIARI.DISABLE')
      }}</label
    >
    <button
      v-if="confirmDisable"
      type="button"
      :disabled="busy"
      @click="
        perform(async () => {
          await window.axios.delete(api.url);
          confirmDisable = false;
          return window.axios.get(api.url);
        })
      "
    >
      {{ t('VIARI.DISABLE') }}
    </button>
    <p role="status">{{ status }}</p>
  </form>
</template>
