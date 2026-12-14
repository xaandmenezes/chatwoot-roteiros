import { mount } from '@vue/test-utils';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { ref } from 'vue';
import CopilotMenuBar from '../CopilotMenuBar.vue';
import { REPLY_EDITOR_MODES } from '../constants';
import { FEATURE_FLAGS } from 'dashboard/featureFlags';

const testState = vi.hoisted(() => ({
  isEnterprise: false,
  replyMode: null,
  currentAccountId: null,
  getAccount: null,
  isFeatureEnabledonAccount: null,
}));

vi.mock('dashboard/composables/useConfig', () => ({
  useConfig: () => ({ isEnterprise: testState.isEnterprise }),
}));

vi.mock('@vueuse/core', () => ({
  useElementSize: () => ({ height: ref(100) }),
  useWindowSize: () => ({ width: ref(1280) }),
}));

vi.mock('dashboard/composables/store', async () => {
  const { ref: createRef } = await import('vue');
  testState.replyMode = createRef('reply');
  testState.currentAccountId = createRef(1);
  testState.getAccount = createRef(() => ({
    id: 1,
    psr_ai_copilot_enabled: false,
  }));
  testState.isFeatureEnabledonAccount = createRef(() => false);

  return {
    useMapGetter: key => {
      if (key === 'draftMessages/getReplyEditorMode') {
        return testState.replyMode;
      }
      if (key === 'getCurrentAccountId') return testState.currentAccountId;
      if (key === 'accounts/getAccount') return testState.getAccount;
      if (key === 'accounts/isFeatureEnabledonAccount') {
        return testState.isFeatureEnabledonAccount;
      }
      return createRef(null);
    },
  };
});

const mountMenu = (props = {}) =>
  mount(CopilotMenuBar, {
    props: {
      conversationId: 42,
      hasContent: false,
      ...props,
    },
    global: {
      stubs: {
        DropdownBody: {
          template: '<div class="dropdown-body"><slot /></div>',
        },
        Button: {
          name: 'MenuButton',
          props: ['label', 'icon'],
          emits: ['click'],
          template:
            '<button type="button" @click="$emit(\'click\')">{{ label }}<slot /></button>',
        },
        Icon: {
          template: '<span />',
        },
      },
    },
  });

const getButtonLabels = wrapper =>
  wrapper.findAll('button').map(button => button.text().trim());

describe('CopilotMenuBar', () => {
  beforeEach(() => {
    testState.isEnterprise = false;
    testState.replyMode.value = REPLY_EDITOR_MODES.REPLY;
    testState.currentAccountId.value = 1;
    testState.getAccount.value = () => ({
      id: 1,
      psr_ai_copilot_enabled: false,
    });
    testState.isFeatureEnabledonAccount.value = () => false;
  });

  it('hides ask_copilot and summarize on Community while keeping reply_suggestion visible', async () => {
    testState.isEnterprise = false;
    testState.isFeatureEnabledonAccount.value = () => true;

    const wrapper = mountMenu();
    const labels = getButtonLabels(wrapper);

    expect(labels).toContain(
      'INTEGRATION_SETTINGS.OPEN_AI.REPLY_OPTIONS.SUGGESTION'
    );
    expect(labels).not.toContain(
      'INTEGRATION_SETTINGS.OPEN_AI.REPLY_OPTIONS.SUMMARIZE'
    );
    expect(labels).not.toContain(
      'INTEGRATION_SETTINGS.OPEN_AI.REPLY_OPTIONS.ASK_COPILOT'
    );

    const buttons = wrapper.findAll('button');
    expect(buttons).toHaveLength(1);
    await buttons[0].trigger('click');

    expect(wrapper.emitted('executeCopilotAction')).toEqual([
      ['reply_suggestion'],
    ]);
  });

  it('hides ask_copilot and summarize on Enterprise when captain_integration feature is disabled', () => {
    testState.isEnterprise = true;
    testState.isFeatureEnabledonAccount.value = () => false;

    const wrapper = mountMenu();
    const labels = getButtonLabels(wrapper);

    expect(labels).toContain(
      'INTEGRATION_SETTINGS.OPEN_AI.REPLY_OPTIONS.SUGGESTION'
    );
    expect(labels).not.toContain(
      'INTEGRATION_SETTINGS.OPEN_AI.REPLY_OPTIONS.SUMMARIZE'
    );
    expect(labels).not.toContain(
      'INTEGRATION_SETTINGS.OPEN_AI.REPLY_OPTIONS.ASK_COPILOT'
    );
  });

  it('shows ask_copilot without summarize when Enterprise and captain_integration are both enabled', async () => {
    testState.isEnterprise = true;
    testState.isFeatureEnabledonAccount.value = (accountId, flag) =>
      accountId === 1 && flag === FEATURE_FLAGS.CAPTAIN;

    const wrapper = mountMenu();
    const labels = getButtonLabels(wrapper);

    expect(labels).toContain(
      'INTEGRATION_SETTINGS.OPEN_AI.REPLY_OPTIONS.SUGGESTION'
    );
    expect(labels).not.toContain(
      'INTEGRATION_SETTINGS.OPEN_AI.REPLY_OPTIONS.SUMMARIZE'
    );
    expect(labels).toContain(
      'INTEGRATION_SETTINGS.OPEN_AI.REPLY_OPTIONS.ASK_COPILOT'
    );

    const askCopilotButton = wrapper
      .findAll('button')
      .find(
        button =>
          button.text().trim() ===
          'INTEGRATION_SETTINGS.OPEN_AI.REPLY_OPTIONS.ASK_COPILOT'
      );
    await askCopilotButton.trigger('click');

    expect(wrapper.emitted('executeCopilotAction')).toEqual([['ask_copilot']]);
  });

  it('shows ask_copilot on Community when psr_ai_copilot_enabled is true', async () => {
    testState.isEnterprise = false;
    testState.getAccount.value = () => ({
      id: 1,
      psr_ai_copilot_enabled: true,
    });

    const wrapper = mountMenu();
    const labels = getButtonLabels(wrapper);

    expect(labels).toContain(
      'INTEGRATION_SETTINGS.OPEN_AI.REPLY_OPTIONS.ASK_COPILOT'
    );
    expect(labels).not.toContain(
      'INTEGRATION_SETTINGS.OPEN_AI.REPLY_OPTIONS.SUMMARIZE'
    );

    const askCopilotButton = wrapper
      .findAll('button')
      .find(
        button =>
          button.text().trim() ===
          'INTEGRATION_SETTINGS.OPEN_AI.REPLY_OPTIONS.ASK_COPILOT'
      );
    await askCopilotButton.trigger('click');

    expect(wrapper.emitted('executeCopilotAction')).toEqual([['ask_copilot']]);
  });

  it('does not render DropdownBody in empty private note mode when copilot is unavailable', () => {
    testState.replyMode.value = REPLY_EDITOR_MODES.NOTE;

    const wrapper = mountMenu({ hasContent: false });

    expect(wrapper.find('.dropdown-body').exists()).toBe(false);
    expect(getButtonLabels(wrapper)).toEqual([]);
  });

  it('shows ask_copilot without summarize in empty private note mode when psr_ai_copilot_enabled is true', () => {
    testState.replyMode.value = REPLY_EDITOR_MODES.NOTE;
    testState.getAccount.value = () => ({
      id: 1,
      psr_ai_copilot_enabled: true,
    });

    const wrapper = mountMenu({ hasContent: false });
    const labels = getButtonLabels(wrapper);

    expect(wrapper.find('.dropdown-body').exists()).toBe(true);
    expect(labels).toEqual([
      'INTEGRATION_SETTINGS.OPEN_AI.REPLY_OPTIONS.ASK_COPILOT',
    ]);
  });
});
