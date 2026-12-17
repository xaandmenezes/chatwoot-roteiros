<script setup>
import { ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import LeadTrackingAPI from 'dashboard/api/conversations/leadTracking';
import Avatar from 'next/avatar/Avatar.vue';

const props = defineProps({
  conversationId: {
    type: [Number, String],
    required: true,
  },
});

const { t } = useI18n();
const expanded = ref(false);
const loading = ref(false);
const tracking = ref(null);

const fetchTracking = async () => {
  if (!props.conversationId) return;

  loading.value = true;
  try {
    const { data } = await LeadTrackingAPI.get(props.conversationId);
    tracking.value = data;
  } catch {
    tracking.value = null;
  } finally {
    loading.value = false;
  }
};

const toggleExpanded = () => {
  expanded.value = !expanded.value;
  if (expanded.value && !tracking.value && !loading.value) {
    fetchTracking();
  }
};

watch(
  () => props.conversationId,
  () => {
    tracking.value = null;
    if (expanded.value) {
      fetchTracking();
    }
  }
);
</script>

<template>
  <section
    data-testid="lead-tracking-panel"
    class="mx-2 mb-3 rounded-lg border border-n-weak bg-n-solid-2 p-2.5 flex flex-col gap-2"
  >
    <button
      type="button"
      data-testid="lead-tracking-toggle"
      class="flex items-center justify-between w-full text-start text-xs font-semibold text-n-slate-12"
      @click="toggleExpanded"
    >
      <span class="inline-flex items-center gap-1.5">
        <span class="i-lucide-history size-3.5 text-n-slate-11" />
        {{ t('CONTACT_PANEL.LEAD_TRACKING.TITLE') }}
      </span>
      <span
        class="size-3.5 text-n-slate-10"
        :class="expanded ? 'i-lucide-chevron-up' : 'i-lucide-chevron-down'"
      />
    </button>

    <div v-if="expanded" class="flex flex-col gap-2.5 text-xs">
      <p v-if="loading" class="text-n-slate-10 m-0">
        {{ t('CONTACT_PANEL.LEAD_TRACKING.LOADING') }}
      </p>

      <template v-else-if="tracking">
        <div
          v-if="
            tracking.current_shift?.available &&
            tracking.current_shift?.plantonista_atual
          "
          data-testid="lead-tracking-shift"
          class="rounded-md bg-n-teal-3/60 px-2 py-1 text-n-teal-11 font-medium"
        >
          {{
            t('CONTACT_PANEL.LEAD_TRACKING.ACTIVE_SHIFT', {
              shift: tracking.current_shift.plantonista_atual.turno_nome || '-',
              name:
                tracking.current_shift.plantonista_atual.chatwoot_agent_name ||
                tracking.current_shift.plantonista_atual.nome,
            })
          }}
        </div>

        <div v-if="tracking.participants?.length" class="flex flex-col gap-1">
          <span class="font-medium text-n-slate-11">
            {{ t('CONTACT_PANEL.LEAD_TRACKING.PARTICIPANTS') }}
          </span>
          <div
            v-for="participant in tracking.participants"
            :key="participant.id"
            data-testid="lead-tracking-participant"
            class="flex items-center justify-between gap-2 rounded-md bg-n-alpha-1 px-2 py-1"
          >
            <span class="inline-flex items-center gap-1.5 min-w-0">
              <Avatar
                :name="participant.name"
                :src="participant.thumbnail"
                :size="18"
                rounded-full
                class="flex-shrink-0"
              />
              <span class="truncate text-n-slate-12 font-medium">
                {{ participant.name }}
              </span>
            </span>
            <span class="text-n-slate-10 shrink-0">
              {{
                t('CONTACT_PANEL.LEAD_TRACKING.MESSAGES_COUNT', {
                  count: participant.messages_count,
                })
              }}
            </span>
          </div>
        </div>

        <div v-if="tracking.stage_history?.length" class="flex flex-col gap-1">
          <span class="font-medium text-n-slate-11">
            {{ t('CONTACT_PANEL.LEAD_TRACKING.STAGE_HISTORY') }}
          </span>
          <div
            v-for="entry in tracking.stage_history"
            :key="entry.id"
            data-testid="lead-tracking-stage"
            class="flex flex-col gap-0.5 rounded-md bg-n-alpha-1 px-2 py-1"
          >
            <div class="flex items-center justify-between gap-1">
              <span class="font-medium text-n-slate-12 truncate">
                {{ entry.stage_name }}
              </span>
              <span v-if="entry.actor_name" class="text-n-slate-11 truncate">
                {{ entry.actor_name }}
              </span>
            </div>
            <span
              v-if="entry.shift_name || entry.shift_window"
              class="text-[11px] text-n-slate-10"
            >
              {{
                [entry.shift_name, entry.shift_window]
                  .filter(Boolean)
                  .join(' · ')
              }}
            </span>
          </div>
        </div>
      </template>
    </div>
  </section>
</template>
