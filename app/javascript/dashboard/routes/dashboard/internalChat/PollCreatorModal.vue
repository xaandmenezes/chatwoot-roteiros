<script setup>
import { computed, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import Button from 'dashboard/components-next/button/Button.vue';
import Icon from 'dashboard/components-next/icon/Icon.vue';

const props = defineProps({
  show: {
    type: Boolean,
    default: false,
  },
});

const emit = defineEmits(['close', 'create']);

const { t } = useI18n();

const question = ref('');
const options = ref(['', '']);
const allowMultiple = ref(false);
const allowRevote = ref(true);
const publicResults = ref(true);

const resetForm = () => {
  question.value = '';
  options.value = ['', ''];
  allowMultiple.value = false;
  allowRevote.value = true;
  publicResults.value = true;
};

watch(
  () => props.show,
  isOpen => {
    if (isOpen) resetForm();
  }
);

const validOptions = computed(() =>
  options.value.map(item => item.trim()).filter(Boolean)
);

const canSubmit = computed(
  () => question.value.trim().length > 0 && validOptions.value.length >= 2
);

const addOption = () => {
  options.value = [...options.value, ''];
};

const removeOption = index => {
  if (options.value.length <= 2) return;
  options.value = options.value.filter((_, idx) => idx !== index);
};

const handleSubmit = () => {
  if (!canSubmit.value) return;
  emit('create', {
    question: question.value.trim(),
    options: validOptions.value,
    allow_multiple: allowMultiple.value,
    allow_revote: allowRevote.value,
    public_results: publicResults.value,
  });
  emit('close');
};
</script>

<template>
  <div
    v-if="show"
    class="fixed inset-0 z-50 flex items-center justify-center bg-n-alpha-black1 p-4"
    @click.self="emit('close')"
  >
    <div
      class="w-full max-w-md rounded-xl border border-n-weak bg-n-solid-2 p-5 shadow-xl flex flex-col gap-4"
    >
      <div class="flex items-center justify-between">
        <h3 class="text-base font-semibold text-n-slate-12">
          {{ t('INTERNAL_CHAT.POLLS.CREATE_TITLE') }}
        </h3>
        <Button
          size="xs"
          variant="ghost"
          color="slate"
          icon="i-lucide-x"
          @click="emit('close')"
        />
      </div>

      <div class="flex flex-col gap-1.5">
        <label class="text-xs font-medium text-n-slate-11">
          {{ t('INTERNAL_CHAT.POLLS.QUESTION_LABEL') }}
        </label>
        <input
          v-model="question"
          type="text"
          class="w-full rounded-lg border border-n-weak bg-n-solid-1 px-3 py-2 text-sm text-n-slate-12 focus:outline-none focus:border-n-brand"
          :placeholder="t('INTERNAL_CHAT.POLLS.QUESTION_PLACEHOLDER')"
        />
      </div>

      <div class="flex flex-col gap-2">
        <label class="text-xs font-medium text-n-slate-11">
          {{ t('INTERNAL_CHAT.POLLS.OPTIONS_LABEL') }}
        </label>
        <div
          v-for="(_, index) in options"
          :key="index"
          class="flex items-center gap-2"
        >
          <input
            v-model="options[index]"
            type="text"
            class="flex-1 rounded-lg border border-n-weak bg-n-solid-1 px-3 py-1.5 text-sm text-n-slate-12 focus:outline-none focus:border-n-brand"
            :placeholder="
              t('INTERNAL_CHAT.POLLS.OPTION_PLACEHOLDER', {
                number: index + 1,
              })
            "
          />
          <Button
            v-if="options.length > 2"
            size="xs"
            variant="ghost"
            color="slate"
            icon="i-lucide-trash-2"
            @click="removeOption(index)"
          />
        </div>
        <Button
          size="xs"
          variant="ghost"
          color="slate"
          icon="i-lucide-plus"
          class="self-start"
          :label="t('INTERNAL_CHAT.POLLS.ADD_OPTION')"
          @click="addOption"
        />
      </div>

      <div class="flex flex-col gap-2 pt-1 border-t border-n-weak">
        <label
          class="flex items-center justify-between text-sm text-n-slate-12 cursor-pointer"
        >
          <span>{{ t('INTERNAL_CHAT.POLLS.ALLOW_MULTIPLE') }}</span>
          <input v-model="allowMultiple" type="checkbox" class="rounded" />
        </label>
        <label
          class="flex items-center justify-between text-sm text-n-slate-12 cursor-pointer"
        >
          <span>{{ t('INTERNAL_CHAT.POLLS.ALLOW_REVOTE') }}</span>
          <input v-model="allowRevote" type="checkbox" class="rounded" />
        </label>
        <label
          class="flex items-center justify-between text-sm text-n-slate-12 cursor-pointer"
        >
          <span>{{ t('INTERNAL_CHAT.POLLS.PUBLIC_RESULTS') }}</span>
          <input v-model="publicResults" type="checkbox" class="rounded" />
        </label>
      </div>

      <div class="flex items-center justify-end gap-2 pt-2">
        <Button
          size="sm"
          variant="faded"
          color="slate"
          :label="t('INTERNAL_CHAT.ACTIONS.CANCEL')"
          @click="emit('close')"
        />
        <Button
          size="sm"
          :disabled="!canSubmit"
          :label="t('INTERNAL_CHAT.POLLS.CREATE_BUTTON')"
          @click="handleSubmit"
        >
          <template #icon>
            <Icon icon="i-lucide-bar-chart-3" class="size-4" />
          </template>
        </Button>
      </div>
    </div>
  </div>
</template>
