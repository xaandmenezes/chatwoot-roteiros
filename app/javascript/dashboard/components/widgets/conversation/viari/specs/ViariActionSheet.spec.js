import { describe, expect, it, vi, beforeEach } from 'vitest';
import { flushPromises, mount } from '@vue/test-utils';
import { h, ref } from 'vue';
import ViariActionSheet from '../ViariActionSheet.vue';

const uiSettings = ref({ is_viari_sidebar_open: true });
const updateUISettings = vi.fn(patch => {
  uiSettings.value = { ...uiSettings.value, ...patch };
});
const currentAccount = ref({ id: 7, viari_enabled: true });

vi.mock('vue-i18n', () => ({ useI18n: () => ({ t: key => key }) }));
vi.mock('../ViariPanel.vue', () => ({
  default: {
    name: 'ViariPanelStub',
    props: ['inlineNative'],
    emits: ['expand'],
    setup(_props, { emit }) {
      return () =>
        h('button', {
          'data-test': 'expand',
          onClick: () => emit('expand', true),
        });
    },
  },
}));
vi.mock('dashboard/composables/useUISettings', () => ({
  useUISettings: () => ({ uiSettings, updateUISettings }),
}));
vi.mock('dashboard/composables/useAccount', () => ({
  useAccount: () => ({ currentAccount }),
}));
vi.mock('dashboard/composables/store', () => ({
  useStore: () => ({ dispatch: vi.fn() }),
  useMapGetter: () =>
    ref(() => ({ id: 9, name: 'Ana', phone_number: '+5573999999999' })),
}));

describe('ViariActionSheet', () => {
  beforeEach(() => {
    uiSettings.value = { is_viari_sidebar_open: true };
    currentAccount.value = { id: 7, viari_enabled: true };
    updateUISettings.mockClear();
  });

  it('docks on the right without a blocking overlay and widens when ViariPanel opens a native workspace', async () => {
    const wrapper = mount(ViariActionSheet, {
      props: {
        currentChat: { id: 12, meta: { sender: { id: 9, identifier: '123' } } },
      },
      global: {
        stubs: {
          SidebarActionsHeader: {
            template:
              '<header><button @click="$emit(\'close\')">X</button></header>',
          },
        },
      },
    });
    await flushPromises();

    const aside = wrapper.find('aside');
    expect(aside.exists()).toBe(true);
    expect(aside.classes()).toContain('md:w-[340px]');
    expect(wrapper.find('.bg-black\\/30').exists()).toBe(false);

    await wrapper.find('[data-test="expand"]').trigger('click');
    await flushPromises();
    expect(wrapper.find('aside').classes()).toContain('md:w-[540px]');
  });

  it('does not render for WhatsApp group conversations', async () => {
    const wrapper = mount(ViariActionSheet, {
      props: {
        currentChat: {
          id: 12,
          meta: { sender: { id: 9, identifier: '120363000@g.us' } },
        },
      },
      global: {
        stubs: {
          SidebarActionsHeader: true,
        },
      },
    });
    await flushPromises();
    expect(wrapper.find('aside').exists()).toBe(false);
  });
});
