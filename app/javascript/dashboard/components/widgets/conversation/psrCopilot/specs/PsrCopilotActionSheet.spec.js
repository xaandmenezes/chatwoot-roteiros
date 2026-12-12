import { mount } from '@vue/test-utils';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { ref } from 'vue';
import PsrCopilotActionSheet from '../PsrCopilotActionSheet.vue';

const uiSettings = ref({ is_psr_copilot_sidebar_open: true });
const updateUISettings = vi.fn(patch => {
  uiSettings.value = { ...uiSettings.value, ...patch };
});
const currentAccount = ref({ id: 7, psr_ai_copilot_enabled: true });

vi.mock('../PsrCopilotPanel.vue', () => ({
  default: {
    name: 'PsrCopilotPanelStub',
    props: ['conversationId', 'contactId'],
    template: '<div data-testid="psr-copilot-panel-stub" />',
  },
}));

vi.mock('dashboard/composables/useAccount', () => ({
  useAccount: () => ({ currentAccount }),
}));

vi.mock('dashboard/composables/useUISettings', () => ({
  useUISettings: () => ({ uiSettings, updateUISettings }),
}));

describe('PsrCopilotActionSheet', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    uiSettings.value = { is_psr_copilot_sidebar_open: true };
    currentAccount.value = { id: 7, psr_ai_copilot_enabled: true };
  });

  it('renders docked sidebar when open and psr_ai_copilot_enabled is true, and closes on close button', async () => {
    const wrapper = mount(PsrCopilotActionSheet, {
      props: {
        currentChat: { id: 55, meta: { sender: { id: 9 } } },
      },
      global: {
        stubs: {
          SidebarActionsHeader: {
            props: ['title', 'buttons'],
            emits: ['click', 'close'],
            template:
              '<div><button data-testid="expand-btn" @click="$emit(\'click\', \'toggle_expand\')" /><button data-testid="close-btn" @click="$emit(\'close\')" /></div>',
          },
        },
      },
    });

    const aside = wrapper.find('[data-testid="psr-copilot-sidebar"]');
    expect(aside.exists()).toBe(true);
    expect(
      wrapper.find('[data-testid="psr-copilot-panel-stub"]').exists()
    ).toBe(true);

    await wrapper.find('[data-testid="expand-btn"]').trigger('click');
    expect(aside.classes()).toContain('md:w-[32.5rem]');

    await wrapper.find('[data-testid="close-btn"]').trigger('click');
    expect(updateUISettings).toHaveBeenCalledWith({
      is_psr_copilot_sidebar_open: false,
    });
  });

  it('does not render when psr_ai_copilot_enabled is false', () => {
    currentAccount.value = { id: 7, psr_ai_copilot_enabled: false };
    const wrapper = mount(PsrCopilotActionSheet, {
      props: {
        currentChat: { id: 55, meta: { sender: { id: 9 } } },
      },
    });

    expect(wrapper.find('[data-testid="psr-copilot-sidebar"]').exists()).toBe(
      false
    );
  });

  it('closes on Escape only when no modal dialog is open', async () => {
    const wrapper = mount(PsrCopilotActionSheet, {
      props: {
        currentChat: { id: 55, meta: { sender: { id: 9 } } },
      },
      global: {
        stubs: {
          SidebarActionsHeader: true,
        },
      },
    });

    const modal = document.createElement('div');
    modal.setAttribute('role', 'dialog');
    modal.setAttribute('aria-modal', 'true');
    document.body.appendChild(modal);

    window.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape' }));
    expect(updateUISettings).not.toHaveBeenCalled();

    modal.remove();

    window.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape' }));
    expect(updateUISettings).toHaveBeenCalledWith({
      is_psr_copilot_sidebar_open: false,
    });

    wrapper.unmount();
  });
});
