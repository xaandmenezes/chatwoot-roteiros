<script setup>
import { computed, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import Button from 'dashboard/components-next/button/Button.vue';
import Icon from 'dashboard/components-next/icon/Icon.vue';

const props = defineProps({
  poll: {
    type: Object,
    required: true,
  },
});

const emit = defineEmits(['vote', 'withdraw']);

const { t } = useI18n();

const selectedOptionIds = ref([]);

const options = computed(() => props.poll.options || []);

const userVotedOptionIds = computed(() => {
  if (Array.isArray(props.poll.user_voted_option_ids)) {
    return props.poll.user_voted_option_ids.map(Number);
  }
  return options.value
    .filter(option => option.voted_by_me)
    .map(option => Number(option.id));
});

const hasVoted = computed(() => userVotedOptionIds.value.length > 0);

const totalVotes = computed(() => {
  if (typeof props.poll.total_votes === 'number') {
    return props.poll.total_votes;
  }
  return options.value.reduce(
    (sum, option) => sum + Number(option.votes_count || 0),
    0
  );
});

const isMultiple = computed(() =>
  Boolean(props.poll.allow_multiple || props.poll.multiple_choice)
);

const canVote = computed(() => {
  if (props.poll.closed) return false;
  if (!hasVoted.value) return true;
  return Boolean(props.poll.allow_revote);
});

const isPublicResults = computed(() =>
  Boolean(props.poll.public_results || props.poll.show_voters)
);

watch(
  userVotedOptionIds,
  voted => {
    selectedOptionIds.value = [...voted];
  },
  { immediate: true }
);

const getPercentage = option => {
  if (!totalVotes.value) return 0;
  return Math.round((Number(option.votes_count || 0) / totalVotes.value) * 100);
};

const isOptionSelected = optionId =>
  selectedOptionIds.value.includes(Number(optionId));

const toggleOption = optionId => {
  if (!canVote.value) return;
  const id = Number(optionId);
  if (isMultiple.value) {
    if (selectedOptionIds.value.includes(id)) {
      selectedOptionIds.value = selectedOptionIds.value.filter(
        item => item !== id
      );
    } else {
      selectedOptionIds.value = [...selectedOptionIds.value, id];
    }
  } else {
    selectedOptionIds.value = [id];
  }
};

const submitVote = () => {
  if (!selectedOptionIds.value.length || !canVote.value) return;
  emit('vote', {
    pollId: props.poll.id,
    optionIds: selectedOptionIds.value,
  });
};

const handleWithdrawVote = () => {
  if (!hasVoted.value) return;
  emit('withdraw', {
    pollId: props.poll.id,
  });
};
</script>

<template>
  <div
    class="mt-2 rounded-xl border border-n-weak bg-n-solid-2 p-3 flex flex-col gap-3 max-w-md"
    data-testid="poll-card"
  >
    <div class="flex items-start justify-between gap-2">
      <div class="flex items-center gap-2 min-w-0">
        <Icon
          icon="i-lucide-bar-chart-3"
          class="size-4 text-n-brand shrink-0"
        />
        <h4 class="text-sm font-semibold text-n-slate-12 break-words">
          {{ poll.question }}
        </h4>
      </div>
      <span class="text-xs text-n-slate-10 shrink-0">
        {{ t('INTERNAL_CHAT.POLLS.TOTAL_VOTES', { count: totalVotes }) }}
      </span>
    </div>

    <div class="flex flex-col gap-2">
      <button
        v-for="option in options"
        :key="option.id"
        type="button"
        :disabled="!canVote"
        class="w-full text-start rounded-lg border p-2.5 transition-colors flex flex-col gap-1.5"
        :class="
          isOptionSelected(option.id)
            ? 'border-n-brand bg-n-brand/5'
            : 'border-n-weak bg-n-solid-1 hover:bg-n-alpha-1'
        "
        :data-testid="`poll-option-${option.id}`"
        @click="toggleOption(option.id)"
      >
        <div class="flex items-center justify-between gap-2 text-sm">
          <div class="flex items-center gap-2 min-w-0">
            <span
              class="size-4 flex items-center justify-center border shrink-0"
              :class="[
                isMultiple ? 'rounded' : 'rounded-full',
                isOptionSelected(option.id)
                  ? 'border-n-brand bg-n-brand text-white'
                  : 'border-n-slate-8',
              ]"
            >
              <Icon
                v-if="isOptionSelected(option.id)"
                icon="i-lucide-check"
                class="size-3"
              />
            </span>
            <span class="font-medium text-n-slate-12 truncate">
              {{ option.text || option.label }}
            </span>
          </div>
          <span class="text-xs text-n-slate-11 shrink-0">
            {{ option.votes_count || 0 }} ({{ getPercentage(option) }}%)
          </span>
        </div>

        <svg
          class="w-full h-1.5 rounded-full overflow-hidden"
          viewBox="0 0 100 6"
          preserveAspectRatio="none"
          aria-hidden="true"
        >
          <rect
            x="0"
            y="0"
            width="100"
            height="6"
            class="fill-n-slate-4"
            rx="3"
          />
          <rect
            x="0"
            y="0"
            :width="getPercentage(option)"
            height="6"
            class="fill-n-brand"
            rx="3"
          />
        </svg>

        <div
          v-if="isPublicResults && option.voters?.length"
          class="flex flex-wrap gap-1 pt-0.5"
        >
          <span
            v-for="voter in option.voters"
            :key="voter.id"
            class="text-xs px-1.5 py-0.5 rounded bg-n-alpha-2 text-n-slate-11"
          >
            {{ voter.name }}
          </span>
        </div>
      </button>
    </div>

    <div class="flex items-center justify-between gap-2 pt-1">
      <div class="flex items-center gap-2">
        <Button
          v-if="canVote"
          size="xs"
          :label="t('INTERNAL_CHAT.POLLS.VOTE')"
          :disabled="!selectedOptionIds.length"
          data-testid="poll-vote-button"
          @click="submitVote"
        />
        <Button
          v-if="hasVoted && !poll.closed"
          size="xs"
          variant="ghost"
          color="slate"
          :label="t('INTERNAL_CHAT.POLLS.WITHDRAW_VOTE')"
          data-testid="poll-withdraw-button"
          @click="handleWithdrawVote"
        />
      </div>
      <span v-if="isMultiple" class="text-xs text-n-slate-10">
        {{ t('INTERNAL_CHAT.POLLS.MULTIPLE_CHOICE_HINT') }}
      </span>
    </div>
  </div>
</template>
