import { flushPromises, mount } from '@vue/test-utils';
import { useAlert } from 'dashboard/composables';
import psrFunnelTrackingAPI from 'dashboard/api/psrFunnelTracking';
import TabBar from 'dashboard/components-next/tabbar/TabBar.vue';
import LabelMappingsSection from '../LabelMappingsSection.vue';

vi.mock('dashboard/api/psrFunnelTracking', () => ({
  default: {
    createMapping: vi.fn(),
    updateMapping: vi.fn(),
    deleteMapping: vi.fn(),
  },
}));

vi.mock('dashboard/composables', () => ({
  useAlert: vi.fn(),
}));

vi.mock('vue-i18n', () => ({
  useI18n: () => ({
    t: (key, params) => (params ? `${key}:${JSON.stringify(params)}` : key),
  }),
}));

const MAPPINGS = [
  {
    id: 1,
    label_title: 'origem-ig',
    mapping_type: 'origin',
    canonical_value: 'Instagram Bio',
    origin_channel: 'instagram',
    utm_source: 'instagram',
    utm_medium: 'bio',
    priority: 10,
    active: true,
  },
  {
    id: 2,
    label_title: 'passeio-ilha',
    mapping_type: 'passeio',
    canonical_value: 'Ilha Grande VIP',
    active: true,
  },
];

const LABELS = [
  { id: 1, title: 'origem-ig' },
  { id: 2, title: 'passeio-ilha' },
  { id: 3, title: 'viagem-jan' },
];

const mountSection = (props = {}) =>
  mount(LabelMappingsSection, {
    props: {
      mappings: MAPPINGS,
      labels: LABELS,
      isLoading: false,
      ...props,
    },
    global: {
      stubs: { Icon: true },
    },
  });

describe('LabelMappingsSection', () => {
  beforeEach(() => {
    psrFunnelTrackingAPI.createMapping.mockReset();
    psrFunnelTrackingAPI.updateMapping.mockReset();
    psrFunnelTrackingAPI.deleteMapping.mockReset();
    useAlert.mockReset();
  });

  it('filters mappings by origin, passeio, and travel_month tabs', async () => {
    const wrapper = mountSection();

    expect(wrapper.findAll('ul > li')).toHaveLength(1);
    expect(wrapper.text()).toContain('Instagram Bio');
    expect(wrapper.text()).not.toContain('Ilha Grande VIP');

    const tabBar = wrapper.findComponent(TabBar);
    const buttons = tabBar.findAll('button');
    await buttons[1].trigger('click');

    expect(wrapper.findAll('ul > li')).toHaveLength(1);
    expect(wrapper.text()).toContain('Ilha Grande VIP');

    await buttons[2].trigger('click');
    expect(wrapper.find('[data-test="mappings-empty"]').exists()).toBe(true);
  });

  it('validates required fields and shows origin fields only for origin type', async () => {
    psrFunnelTrackingAPI.createMapping.mockResolvedValue({
      data: { payload: {} },
    });
    const wrapper = mountSection();

    await wrapper.find('[data-test="add-mapping-btn"]').trigger('click');
    expect(wrapper.find('[data-test="origin-extra-fields"]').exists()).toBe(
      true
    );

    await wrapper.find('[data-test="mapping-form"]').trigger('submit.prevent');
    expect(wrapper.text()).toContain(
      'FUNNEL_TRACKING.MAPPINGS.FORM.LABEL_TITLE_REQUIRED'
    );
    expect(wrapper.text()).toContain(
      'FUNNEL_TRACKING.MAPPINGS.FORM.CANONICAL_REQUIRED'
    );
    expect(psrFunnelTrackingAPI.createMapping).not.toHaveBeenCalled();

    await wrapper
      .find('[data-test="mapping-type-select"] select')
      .setValue('travel_month');
    expect(wrapper.find('[data-test="origin-extra-fields"]').exists()).toBe(
      false
    );

    const comboBox = wrapper.findComponent({ name: 'ComboBox' });
    comboBox.vm.$emit('update:modelValue', 'viagem-jan');
    await wrapper
      .find('[data-test="mapping-canonical-input"] input')
      .setValue('2027-01');
    await wrapper.find('[data-test="mapping-form"]').trigger('submit.prevent');
    await flushPromises();

    expect(psrFunnelTrackingAPI.createMapping).toHaveBeenCalledWith({
      label_title: 'viagem-jan',
      mapping_type: 'travel_month',
      canonical_value: '2027-01',
      active: true,
    });
    expect(useAlert).toHaveBeenCalledWith(
      'FUNNEL_TRACKING.MAPPINGS.ALERTS.CREATED'
    );
    expect(wrapper.emitted('refresh')).toHaveLength(1);
  });

  it('edits an origin mapping including origin_channel, utm fields, and priority', async () => {
    psrFunnelTrackingAPI.updateMapping.mockResolvedValue({
      data: { payload: {} },
    });
    const wrapper = mountSection();

    await wrapper.find('[data-test="edit-mapping-1"]').trigger('click');
    await wrapper
      .find('[data-test="mapping-canonical-input"] input')
      .setValue('Instagram Stories');
    await wrapper
      .find('[data-test="mapping-origin-channel-input"] input')
      .setValue('meta_ads');
    await wrapper
      .find('[data-test="mapping-priority-input"] input')
      .setValue('20');
    await wrapper.find('[data-test="mapping-form"]').trigger('submit.prevent');
    await flushPromises();

    expect(psrFunnelTrackingAPI.updateMapping).toHaveBeenCalledWith(1, {
      label_title: 'origem-ig',
      mapping_type: 'origin',
      canonical_value: 'Instagram Stories',
      origin_channel: 'meta_ads',
      utm_source: 'instagram',
      utm_medium: 'bio',
      priority: 20,
      active: true,
    });
    expect(useAlert).toHaveBeenCalledWith(
      'FUNNEL_TRACKING.MAPPINGS.ALERTS.UPDATED'
    );
    expect(wrapper.emitted('refresh')).toHaveLength(1);
  });

  it('sends null for cleared optional origin fields and when switching type on edit', async () => {
    psrFunnelTrackingAPI.updateMapping.mockResolvedValue({
      data: { payload: {} },
    });
    const wrapper = mountSection();

    await wrapper.find('[data-test="edit-mapping-1"]').trigger('click');
    await wrapper
      .find('[data-test="mapping-origin-channel-input"] input')
      .setValue('');
    await wrapper
      .find('[data-test="mapping-utm-source-input"] input')
      .setValue('   ');
    await wrapper
      .find('[data-test="mapping-utm-medium-input"] input')
      .setValue('');
    await wrapper.find('[data-test="mapping-form"]').trigger('submit.prevent');
    await flushPromises();

    expect(psrFunnelTrackingAPI.updateMapping).toHaveBeenNthCalledWith(1, 1, {
      label_title: 'origem-ig',
      mapping_type: 'origin',
      canonical_value: 'Instagram Bio',
      origin_channel: null,
      utm_source: null,
      utm_medium: null,
      priority: 10,
      active: true,
    });

    await wrapper.find('[data-test="edit-mapping-1"]').trigger('click');
    await wrapper
      .find('[data-test="mapping-type-select"] select')
      .setValue('passeio');
    await wrapper.find('[data-test="mapping-form"]').trigger('submit.prevent');
    await flushPromises();

    expect(psrFunnelTrackingAPI.updateMapping).toHaveBeenNthCalledWith(2, 1, {
      label_title: 'origem-ig',
      mapping_type: 'passeio',
      canonical_value: 'Instagram Bio',
      origin_channel: null,
      utm_source: null,
      utm_medium: null,
      active: true,
    });
  });

  it('deletes a mapping and reports API failure via useAlert', async () => {
    psrFunnelTrackingAPI.deleteMapping
      .mockResolvedValueOnce({})
      .mockRejectedValueOnce({
        response: { data: { error: 'Cannot delete mapping' } },
      });

    const wrapper = mountSection();

    await wrapper.find('[data-test="delete-mapping-1"]').trigger('click');
    await wrapper.find('[data-test="confirm-delete-mapping"]').trigger('click');
    await flushPromises();

    expect(psrFunnelTrackingAPI.deleteMapping).toHaveBeenCalledWith(1);
    expect(useAlert).toHaveBeenCalledWith(
      'FUNNEL_TRACKING.MAPPINGS.ALERTS.DELETED'
    );

    await wrapper.find('[data-test="delete-mapping-1"]').trigger('click');
    await wrapper.find('[data-test="confirm-delete-mapping"]').trigger('click');
    await flushPromises();

    expect(useAlert).toHaveBeenCalledWith('Cannot delete mapping');
  });
});
