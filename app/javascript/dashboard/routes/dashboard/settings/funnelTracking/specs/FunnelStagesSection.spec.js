import { flushPromises, mount } from '@vue/test-utils';
import { useAlert } from 'dashboard/composables';
import psrFunnelTrackingAPI from 'dashboard/api/psrFunnelTracking';
import FunnelStagesSection from '../FunnelStagesSection.vue';

vi.mock('dashboard/api/psrFunnelTracking', () => ({
  default: {
    createStage: vi.fn(),
    updateStage: vi.fn(),
    deleteStage: vi.fn(),
    reorderStages: vi.fn(),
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

const STAGES = [
  {
    id: 2,
    name: 'Em orçamento',
    slug: 'em-orcamento',
    role: 'open_quote',
    position: 2,
    color: '#F59E0B',
    label_titles: ['orcamento-enviado'],
    active: true,
  },
  {
    id: 1,
    name: 'Novo lead',
    slug: 'novo-lead',
    role: 'lead',
    position: 1,
    color: '#3B82F6',
    label_titles: ['novo-lead', 'whatsapp'],
    active: true,
  },
];

const LABELS = [
  { id: 10, title: 'novo-lead' },
  { id: 11, title: 'orcamento-enviado' },
  { id: 12, title: 'pago' },
];

const mountSection = (props = {}) =>
  mount(FunnelStagesSection, {
    props: {
      stages: STAGES,
      labels: LABELS,
      isLoading: false,
      ...props,
    },
    global: {
      stubs: { Icon: true },
    },
  });

describe('FunnelStagesSection', () => {
  beforeEach(() => {
    psrFunnelTrackingAPI.createStage.mockReset();
    psrFunnelTrackingAPI.updateStage.mockReset();
    psrFunnelTrackingAPI.deleteStage.mockReset();
    psrFunnelTrackingAPI.reorderStages.mockReset();
    useAlert.mockReset();
  });

  it('renders stages ordered by position with role badges and label chips', () => {
    const wrapper = mountSection();
    const cards = wrapper.findAll('ul > li');

    expect(cards).toHaveLength(2);
    expect(cards[0].text()).toContain('Novo lead');
    expect(cards[0].text()).toContain('FUNNEL_TRACKING.STAGES.ROLES.LEAD');
    expect(cards[0].text()).toContain('whatsapp');
    expect(cards[1].text()).toContain('Em orçamento');
    expect(cards[1].text()).toContain(
      'FUNNEL_TRACKING.STAGES.ROLES.OPEN_QUOTE'
    );
    expect(
      wrapper.find('[data-test="move-up-1"]').attributes('disabled')
    ).toBeDefined();
    expect(
      wrapper.find('[data-test="move-down-2"]').attributes('disabled')
    ).toBeDefined();
  });

  it('renders empty state when there are no stages', () => {
    const wrapper = mountSection({ stages: [] });

    expect(wrapper.find('[data-test="stages-empty"]').exists()).toBe(true);
  });

  it('validates required stage name and creates a stage with selected labels', async () => {
    psrFunnelTrackingAPI.createStage.mockResolvedValue({
      data: { payload: {} },
    });
    const wrapper = mountSection();

    await wrapper.find('[data-test="add-stage-btn"]').trigger('click');
    await wrapper.find('[data-test="stage-form"]').trigger('submit.prevent');

    expect(wrapper.text()).toContain(
      'FUNNEL_TRACKING.STAGES.FORM.NAME_REQUIRED'
    );
    expect(psrFunnelTrackingAPI.createStage).not.toHaveBeenCalled();

    await wrapper.find('[data-test="stage-name-input"] input').setValue('Pago');
    await wrapper
      .find('[data-test="stage-role-select"] select')
      .setValue('converted');
    await wrapper.find('[data-test="stage-color-teal"]').trigger('click');

    const multiSelect = wrapper.findComponent({
      name: 'TagMultiSelectComboBox',
    });
    multiSelect.vm.$emit('update:modelValue', ['pago']);
    await flushPromises();

    await wrapper.find('[data-test="stage-form"]').trigger('submit.prevent');
    await flushPromises();

    expect(psrFunnelTrackingAPI.createStage).toHaveBeenCalledWith({
      name: 'Pago',
      role: 'converted',
      color: '#14B8A6',
      label_titles: ['pago'],
      active: true,
    });
    expect(useAlert).toHaveBeenCalledWith(
      'FUNNEL_TRACKING.STAGES.ALERTS.CREATED'
    );
    expect(wrapper.emitted('refresh')).toHaveLength(1);
  });

  it('edits an existing stage and updates via API', async () => {
    psrFunnelTrackingAPI.updateStage.mockResolvedValue({
      data: { payload: {} },
    });
    const wrapper = mountSection();

    await wrapper.find('[data-test="edit-stage-2"]').trigger('click');
    await wrapper
      .find('[data-test="stage-name-input"] input')
      .setValue('Orçamento aprovado');
    await wrapper.find('[data-test="stage-active-switch"]').trigger('click');
    await wrapper.find('[data-test="stage-form"]').trigger('submit.prevent');
    await flushPromises();

    expect(psrFunnelTrackingAPI.updateStage).toHaveBeenCalledWith(2, {
      name: 'Orçamento aprovado',
      slug: 'em-orcamento',
      role: 'open_quote',
      color: '#F59E0B',
      label_titles: ['orcamento-enviado'],
      active: false,
    });
    expect(useAlert).toHaveBeenCalledWith(
      'FUNNEL_TRACKING.STAGES.ALERTS.UPDATED'
    );
    expect(wrapper.emitted('refresh')).toHaveLength(1);
  });

  it('reorders stages via move up and move down buttons', async () => {
    psrFunnelTrackingAPI.reorderStages.mockResolvedValue({
      data: { payload: [] },
    });
    const wrapper = mountSection();

    await wrapper.find('[data-test="move-down-1"]').trigger('click');
    await flushPromises();

    expect(psrFunnelTrackingAPI.reorderStages).toHaveBeenCalledWith([2, 1]);
    expect(useAlert).toHaveBeenCalledWith(
      'FUNNEL_TRACKING.STAGES.ALERTS.REORDERED'
    );
    expect(wrapper.emitted('refresh')).toHaveLength(1);
  });

  it('deletes a stage after confirmation and reports API errors', async () => {
    psrFunnelTrackingAPI.deleteStage
      .mockResolvedValueOnce({})
      .mockRejectedValueOnce({
        response: { data: { message: 'Stage in use' } },
      });

    const wrapper = mountSection();

    await wrapper.find('[data-test="delete-stage-2"]').trigger('click');
    expect(wrapper.find('[data-test="stage-delete-confirm"]').exists()).toBe(
      true
    );

    await wrapper.find('[data-test="confirm-delete-stage"]').trigger('click');
    await flushPromises();

    expect(psrFunnelTrackingAPI.deleteStage).toHaveBeenCalledWith(2);
    expect(useAlert).toHaveBeenCalledWith(
      'FUNNEL_TRACKING.STAGES.ALERTS.DELETED'
    );
    expect(wrapper.emitted('refresh')).toHaveLength(1);

    await wrapper.find('[data-test="delete-stage-1"]').trigger('click');
    await wrapper.find('[data-test="confirm-delete-stage"]').trigger('click');
    await flushPromises();

    expect(useAlert).toHaveBeenCalledWith('Stage in use');
  });
});
