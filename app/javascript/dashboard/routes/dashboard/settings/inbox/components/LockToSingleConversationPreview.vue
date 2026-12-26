<script setup>
import Label from 'dashboard/components-next/label/Label.vue';
import RadioCard from 'dashboard/components-next/radioCard/RadioCard.vue';

const props = defineProps({
  lockToSingleConversation: {
    type: Boolean,
    default: true,
  },
  enforced: {
    type: Boolean,
    default: true,
  },
});

const emit = defineEmits(['update']);

const handleSelect = value => {
  if (props.enforced && !value) return;

  emit('update', value);
};
</script>

<template>
  <div
    class="flex flex-col sm:flex-row flex-col items-start gap-4 mt-3 min-w-0"
  >
    <RadioCard
      id="disabled"
      :label="$t('INBOX_MGMT.EDIT.LOCK_TO_SINGLE_CONVERSATION.DISABLED')"
      :description="
        $t('INBOX_MGMT.EDIT.LOCK_TO_SINGLE_CONVERSATION.DISABLED_DESCRIPTION')
      "
      :is-active="!enforced && !lockToSingleConversation"
      :disabled="enforced"
      :disabled-label="
        enforced
          ? $t('INBOX_MGMT.EDIT.LOCK_TO_SINGLE_CONVERSATION.DISABLED_BADGE')
          : ''
      "
      :disabled-message="
        enforced
          ? $t(
              'INBOX_MGMT.EDIT.LOCK_TO_SINGLE_CONVERSATION.ENFORCED_DESCRIPTION'
            )
          : ''
      "
      class="flex-1"
      @select="handleSelect(false)"
    />

    <RadioCard
      id="enabled"
      :label="$t('INBOX_MGMT.EDIT.LOCK_TO_SINGLE_CONVERSATION.ENABLED')"
      :description="
        $t('INBOX_MGMT.EDIT.LOCK_TO_SINGLE_CONVERSATION.ENABLED_DESCRIPTION')
      "
      :is-active="enforced || lockToSingleConversation"
      class="flex-1"
      @select="handleSelect(true)"
    >
      <template v-if="enforced" #badge>
        <Label
          :label="
            $t('INBOX_MGMT.EDIT.LOCK_TO_SINGLE_CONVERSATION.ENFORCED_BADGE')
          "
          color="blue"
          compact
        />
      </template>
    </RadioCard>
  </div>
</template>
