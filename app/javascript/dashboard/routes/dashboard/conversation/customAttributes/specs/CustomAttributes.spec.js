import { shallowMount } from '@vue/test-utils';
import { vi } from 'vitest';
import CustomAttributes from '../CustomAttributes.vue';

const dispatchMock = vi.fn().mockResolvedValue({});
const useAlertMock = vi.fn();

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
        },
      },
    },
    'attributes/getAttributesByModel': {
      value: () => [
        {
          id: 1,
          attribute_key: 'order_id',
          attribute_display_name: 'Order ID',
          attribute_display_type: 'text',
        },
      ],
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
});
