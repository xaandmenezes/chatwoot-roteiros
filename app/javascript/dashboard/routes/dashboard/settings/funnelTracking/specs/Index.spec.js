import { flushPromises, mount } from '@vue/test-utils';
import { ref } from 'vue';
import { useAlert } from 'dashboard/composables';
import psrFunnelTrackingAPI from 'dashboard/api/psrFunnelTracking';
import Banner from 'dashboard/components-next/banner/Banner.vue';
import TabBar from 'dashboard/components-next/tabbar/TabBar.vue';
import Index from '../Index.vue';
import FunnelStagesSection from '../FunnelStagesSection.vue';
import LabelMappingsSection from '../LabelMappingsSection.vue';

const mockDispatch = vi.fn(() => Promise.resolve());
const mockLabels = ref([
  { id: 1, title: 'novo-lead' },
  { id: 2, title: 'origem-ig' },
]);

vi.mock('dashboard/composables/store', () => ({
  useStore: () => ({ dispatch: mockDispatch }),
  useStoreGetters: () => ({ 'labels/getLabels': mockLabels }),
}));

vi.mock('dashboard/api/psrFunnelTracking', () => ({
  default: {
    getStages: vi.fn(),
    getMappings: vi.fn(),
  },
}));

vi.mock('dashboard/composables', () => ({
  useAlert: vi.fn(),
}));

vi.mock('vue-i18n', () => ({
  useI18n: () => ({ t: key => key }),
}));

const SettingsLayoutStub = {
  name: 'SettingsLayout',
  props: {
    isLoading: Boolean,
    loadingMessage: String,
  },
  template: `
    <div>
      <slot name="header" />
      <p v-if="isLoading" data-test="loading">{{ loadingMessage }}</p>
      <slot name="body" />
    </div>
  `,
};

const BaseSettingsHeaderStub = {
  name: 'BaseSettingsHeader',
  props: {
    title: String,
    description: String,
  },
  template: `
    <div>
      <h1>{{ title }}</h1>
      <slot name="tabs" />
    </div>
  `,
};

const createDeferred = () => {
  let resolve;
  const promise = new Promise(res => {
    resolve = res;
  });
  return { promise, resolve };
};

const mountPage = () =>
  mount(Index, {
    global: {
      stubs: {
        SettingsLayout: SettingsLayoutStub,
        BaseSettingsHeader: BaseSettingsHeaderStub,
        FunnelStagesSection: {
          name: 'FunnelStagesSection',
          props: ['stages', 'labels', 'isLoading'],
          emits: ['refresh'],
          template: '<div data-test="stages-section" />',
        },
        LabelMappingsSection: {
          name: 'LabelMappingsSection',
          props: ['mappings', 'labels', 'isLoading'],
          emits: ['refresh'],
          template: '<div data-test="mappings-section" />',
        },
      },
    },
  });

describe('FunnelTrackingSettings Index', () => {
  beforeEach(() => {
    mockDispatch.mockClear();
    psrFunnelTrackingAPI.getStages.mockReset();
    psrFunnelTrackingAPI.getMappings.mockReset();
    useAlert.mockReset();
  });

  it('loads labels, stages, and mappings on mount after showing loading state', async () => {
    const stagesDeferred = createDeferred();
    psrFunnelTrackingAPI.getStages.mockReturnValue(stagesDeferred.promise);
    psrFunnelTrackingAPI.getMappings.mockResolvedValue({
      data: { payload: [{ id: 10, label_title: 'origem-ig' }] },
    });

    const wrapper = mountPage();
    expect(wrapper.find('[data-test="loading"]').exists()).toBe(true);

    stagesDeferred.resolve({
      data: { payload: [{ id: 1, name: 'Lead', role: 'lead' }] },
    });
    await flushPromises();

    expect(mockDispatch).toHaveBeenCalledWith('labels/get');
    expect(psrFunnelTrackingAPI.getStages).toHaveBeenCalledTimes(1);
    expect(psrFunnelTrackingAPI.getMappings).toHaveBeenCalledTimes(1);
    expect(wrapper.find('[data-test="loading"]').exists()).toBe(false);

    const stagesSection = wrapper.findComponent(FunnelStagesSection);
    expect(stagesSection.exists()).toBe(true);
    expect(stagesSection.props('stages')).toHaveLength(1);
    expect(stagesSection.props('labels')).toHaveLength(2);
  });

  it('switches between commercial funnel and label mappings tabs', async () => {
    psrFunnelTrackingAPI.getStages.mockResolvedValue({
      data: { payload: [{ id: 1, name: 'Lead' }] },
    });
    psrFunnelTrackingAPI.getMappings.mockResolvedValue({
      data: { payload: [{ id: 2, label_title: 'origem-ig' }] },
    });

    const wrapper = mountPage();
    await flushPromises();

    expect(wrapper.find('[data-test="stages-section"]').exists()).toBe(true);
    expect(wrapper.find('[data-test="mappings-section"]').exists()).toBe(false);

    const tabButtons = wrapper.findComponent(TabBar).findAll('button');
    await tabButtons[1].trigger('click');

    expect(wrapper.find('[data-test="stages-section"]').exists()).toBe(false);
    const mappingsSection = wrapper.findComponent(LabelMappingsSection);
    expect(mappingsSection.exists()).toBe(true);
    expect(mappingsSection.props('mappings')).toHaveLength(1);
  });

  it('shows error banner on initial fetch failure and retries on action', async () => {
    psrFunnelTrackingAPI.getStages
      .mockRejectedValueOnce({
        response: { data: { message: 'Server error' } },
      })
      .mockResolvedValueOnce({ data: { payload: [] } });
    psrFunnelTrackingAPI.getMappings.mockResolvedValue({
      data: { payload: [] },
    });

    const wrapper = mountPage();
    await flushPromises();

    expect(useAlert).toHaveBeenCalledWith('Server error');
    const banner = wrapper.findComponent(Banner);
    expect(banner.exists()).toBe(true);

    await banner.vm.$emit('action');
    await flushPromises();

    expect(psrFunnelTrackingAPI.getStages).toHaveBeenCalledTimes(2);
    expect(wrapper.findComponent(Banner).exists()).toBe(false);
  });

  it('refreshes stages or mappings when child sections emit refresh', async () => {
    psrFunnelTrackingAPI.getStages.mockResolvedValue({
      data: { payload: [] },
    });
    psrFunnelTrackingAPI.getMappings.mockResolvedValue({
      data: { payload: [] },
    });

    const wrapper = mountPage();
    await flushPromises();

    await wrapper.findComponent(FunnelStagesSection).vm.$emit('refresh');
    await flushPromises();
    expect(psrFunnelTrackingAPI.getStages).toHaveBeenCalledTimes(2);

    const tabButtons = wrapper.findComponent(TabBar).findAll('button');
    await tabButtons[1].trigger('click');
    await wrapper.findComponent(LabelMappingsSection).vm.$emit('refresh');
    await flushPromises();
    expect(psrFunnelTrackingAPI.getMappings).toHaveBeenCalledTimes(2);
  });
});
