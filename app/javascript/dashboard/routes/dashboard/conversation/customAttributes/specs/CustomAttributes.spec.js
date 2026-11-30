import { shallowMount } from '@vue/test-utils';
import { ref } from 'vue';
import { vi } from 'vitest';
import CustomAttributes from '../CustomAttributes.vue';

const dispatchMock = vi.fn().mockResolvedValue({});
const useAlertMock = vi.fn();

const DEFAULT_ATTRIBUTES = [
  {
    id: 1,
    attribute_key: 'order_id',
    attribute_display_name: 'Order ID',
    attribute_display_type: 'text',
  },
];

const mockAttributes = ref([...DEFAULT_ATTRIBUTES]);

vi.mock('dashboard/composables/store', () => ({
  useStore: () => ({ dispatch: dispatchMock }),
  useStoreGetters: () => ({
    getSelectedChat: {
      value: {
        id: 42,
        meta: { sender: { id: 7 } },
        custom_attributes: {
          order_id: '1001',
          session_utm_source: 'google',
          session_origin_channel: 'meta_ads',
        },
      },
    },
    'attributes/getAttributesByModel': {
      value: () => mockAttributes.value,
    },
    'contacts/getContact': {
      value: () => ({
        id: 7,
        custom_attributes: { lead_origin_channel: 'meta_ads' },
      }),
    },
  }),
}));

vi.mock('vue-router', () => ({
  useRoute: () => ({ params: {} }),
}));

vi.mock('vue-i18n', () => ({
  useI18n: () => ({ t: key => key }),
}));

vi.mock('dashboard/composables', () => ({
  useAlert: (...args) => useAlertMock(...args),
}));

vi.mock('dashboard/composables/useUISettings', () => ({
  useUISettings: () => ({
    uiSettings: { value: {} },
    updateUISettings: vi.fn(),
  }),
}));

vi.mock('dashboard/composables/useAdmin', () => ({
  useAdmin: () => ({ isAdmin: { value: false } }),
}));

const mountComponent = (props = {}) =>
  shallowMount(CustomAttributes, {
    props: {
      attributeType: 'conversation_attribute',
      attributeFrom: 'conversation_panel',
      ...props,
    },
    global: {
      stubs: {
        Draggable: {
          props: ['list'],
          template:
            '<div><slot v-for="element in list" name="item" :element="element" /></div>',
        },
        CustomAttribute: {
          name: 'CustomAttribute',
          props: ['attributeKey', 'value'],
          template: '<div class="custom-attr-stub" />',
        },
        NextButton: true,
        'router-link': true,
      },
    },
  });

describe('CustomAttributes', () => {
  beforeEach(() => {
    dispatchMock.mockClear();
    useAlertMock.mockClear();
    mockAttributes.value = [...DEFAULT_ATTRIBUTES];
  });

  it('dispatches updateCustomAttributes with merge: true and only the updated key for conversation attributes', async () => {
    const wrapper = mountComponent();
    const attribute = wrapper.findComponent({ name: 'CustomAttribute' });

    await attribute.vm.$emit('update', 'order_id', '2002');

    expect(dispatchMock).toHaveBeenCalledWith('updateCustomAttributes', {
      conversationId: 42,
      customAttributes: { order_id: '2002' },
      merge: true,
    });
    expect(useAlertMock).toHaveBeenCalledWith(
      'CUSTOM_ATTRIBUTES.FORM.UPDATE.SUCCESS'
    );
  });

  it('dispatches deleteCustomAttributes with only the deleted key for conversation attributes', async () => {
    const wrapper = mountComponent();
    const attribute = wrapper.findComponent({ name: 'CustomAttribute' });

    await attribute.vm.$emit('delete', 'order_id');

    expect(dispatchMock).toHaveBeenCalledWith('deleteCustomAttributes', {
      conversationId: 42,
      customAttributes: ['order_id'],
    });
    expect(useAlertMock).toHaveBeenCalledWith(
      'CUSTOM_ATTRIBUTES.FORM.DELETE.SUCCESS'
    );
  });

  it('does not render diagnostic toggle when no PSR technical attributes exist', () => {
    const wrapper = mountComponent();
    expect(
      wrapper.find('[data-testid="technical-attributes-toggle"]').exists()
    ).toBe(false);
  });

  it('excludes PSR technical keys from the main list and renders them collapsed by default', async () => {
    mockAttributes.value = [
      ...DEFAULT_ATTRIBUTES,
      {
        id: 2,
        attribute_key: 'lead_origin_channel',
        attribute_display_name: 'Canal de Origem (Lead)',
        attribute_display_type: 'text',
      },
      {
        id: 3,
        attribute_key: 'session_origin_channel',
        attribute_display_name: 'Canal de Origem (Sessao)',
        attribute_display_type: 'text',
      },
      {
        id: 4,
        attribute_key: 'lead_first_touch_at',
        attribute_display_name: 'Primeiro Contato em (Lead)',
        attribute_display_type: 'text',
      },
    ];

    const wrapper = mountComponent();

    const renderedKeysBeforeToggle = wrapper
      .findAllComponents({ name: 'CustomAttribute' })
      .map(node => node.props('attributeKey'));
    expect(renderedKeysBeforeToggle).toEqual(['order_id']);

    const toggle = wrapper.find('[data-testid="technical-attributes-toggle"]');
    expect(toggle.exists()).toBe(true);
    expect(toggle.attributes('aria-expanded')).toBe('false');
    expect(
      wrapper.find('[data-testid="technical-attributes-list"]').exists()
    ).toBe(false);

    await toggle.trigger('click');

    expect(toggle.attributes('aria-expanded')).toBe('true');
    expect(
      wrapper.find('[data-testid="technical-attributes-list"]').exists()
    ).toBe(true);

    const renderedKeysAfterToggle = wrapper
      .findAllComponents({ name: 'CustomAttribute' })
      .map(node => node.props('attributeKey'));
    expect(renderedKeysAfterToggle).toEqual([
      'order_id',
      'lead_origin_channel',
      'session_origin_channel',
      'lead_first_touch_at',
    ]);
  });
});
