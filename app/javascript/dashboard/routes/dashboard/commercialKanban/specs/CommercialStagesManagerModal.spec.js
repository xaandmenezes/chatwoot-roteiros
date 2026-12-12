import { flushPromises, mount } from '@vue/test-utils';
import { createStore } from 'vuex';
import { withFullI18n } from 'test-i18n';
import { useAlert } from 'dashboard/composables';
import CommercialStagesManagerModal from '../CommercialStagesManagerModal.vue';

withFullI18n('pt_BR');

vi.mock('dashboard/composables', () => ({
  useAlert: vi.fn(),
}));

const STAGES = [
  {
    id: 2,
    name: 'Sondagem',
    slug: 'sondagem',
    role: 'other',
    position: 1,
    color: '#5B5BD6',
    active: true,
  },
  {
    id: 1,
    name: 'Novo Lead',
    slug: 'novo-lead',
    role: 'lead',
    position: 0,
    color: '#3B82F6',
    active: true,
  },
  {
    id: 3,
    name: 'Antiga',
    slug: 'antiga',
    role: 'lost',
    position: 2,
    color: '#64748B',
    active: false,
  },
];

const createActions = () => ({
  createStage: vi.fn().mockResolvedValue({ id: 4, name: 'Proposta' }),
  updateStage: vi.fn().mockResolvedValue({ id: 2, name: 'Sondagem 2' }),
  deleteStage: vi.fn().mockResolvedValue({}),
  reorderStages: vi.fn().mockResolvedValue([]),
});

const mountModal = (props = {}, actionsOverride = {}) => {
  const actions = { ...createActions(), ...actionsOverride };
  const store = createStore({
    modules: {
      commercialKanban: {
        namespaced: true,
        actions,
      },
    },
  });

  const wrapper = mount(CommercialStagesManagerModal, {
    props: {
      show: true,
      stages: STAGES,
      isSaving: false,
      ...props,
    },
    global: {
      plugins: [store],
      stubs: {
        teleport: true,
        Icon: true,
      },
    },
  });

  return { wrapper, actions };
};

describe('CommercialStagesManagerModal', () => {
  beforeEach(() => {
    vi.clearAllMocks();
  });

  it('renders stages ordered by position including inactive badge', () => {
    const { wrapper } = mountModal();
    const rows = wrapper.findAll('ul > li');

    expect(rows).toHaveLength(3);
    expect(rows[0].text()).toContain('Novo Lead');
    expect(rows[1].text()).toContain('Sondagem');
    expect(rows[2].text()).toContain('Antiga');
    expect(rows[2].text()).toContain('Inativa');
  });

  it('creates and edits stages via commercialKanban store actions', async () => {
    const { wrapper, actions } = mountModal();

    await wrapper
      .find('[data-testid="stage-manager-add-btn"]')
      .trigger('click');
    await wrapper
      .find('[data-testid="stage-name-input"] input')
      .setValue('Proposta enviada');
    await wrapper
      .find('[data-testid="stage-slug-input"] input')
      .setValue('proposta-enviada');
    await wrapper
      .find('[data-testid="stage-role-select"] select')
      .setValue('open_quote');
    await wrapper.find('[data-testid="stage-color-amber"]').trigger('click');
    await wrapper
      .find('[data-testid="stage-manager-form"]')
      .trigger('submit.prevent');
    await flushPromises();

    expect(actions.createStage).toHaveBeenCalledWith(expect.anything(), {
      name: 'Proposta enviada',
      slug: 'proposta-enviada',
      role: 'open_quote',
      color: '#F59E0B',
      active: true,
    });
    expect(wrapper.emitted('updated')).toHaveLength(1);

    await wrapper.find('[data-testid="edit-stage-2"]').trigger('click');
    await wrapper
      .find('[data-testid="stage-name-input"] input')
      .setValue('Qualificação');
    await wrapper
      .find('[data-testid="stage-manager-form"]')
      .trigger('submit.prevent');
    await flushPromises();

    expect(actions.updateStage).toHaveBeenCalledWith(expect.anything(), {
      id: 2,
      name: 'Qualificação',
      slug: 'sondagem',
      role: 'other',
      color: '#5B5BD6',
      active: true,
    });
  });

  it('surfaces backend validation errors inline and via alert', async () => {
    const { wrapper } = mountModal(
      {},
      {
        createStage: vi.fn().mockRejectedValue({
          response: {
            data: { message: 'Slug já está em uso' },
          },
        }),
      }
    );

    await wrapper
      .find('[data-testid="stage-manager-add-btn"]')
      .trigger('click');
    await wrapper
      .find('[data-testid="stage-name-input"] input')
      .setValue('Novo Lead');
    await wrapper
      .find('[data-testid="stage-manager-form"]')
      .trigger('submit.prevent');
    await flushPromises();

    expect(
      wrapper.find('[data-testid="stage-manager-error"]').text()
    ).toContain('Slug já está em uso');
    expect(useAlert).toHaveBeenCalledWith('Slug já está em uso');
  });

  it('reorders stages via move up and move down buttons', async () => {
    const { wrapper, actions } = mountModal();

    await wrapper.find('[data-testid="move-down-1"]').trigger('click');
    await flushPromises();

    expect(actions.reorderStages).toHaveBeenCalledWith(
      expect.anything(),
      [2, 1, 3]
    );
  });

  it('warns about historical transitions on delete and allows deactivation alternative or permanent delete', async () => {
    const { wrapper, actions } = mountModal();

    await wrapper.find('[data-testid="delete-stage-1"]').trigger('click');
    const confirmBox = wrapper.find('[data-testid="stage-delete-confirm"]');
    expect(confirmBox.exists()).toBe(true);
    expect(confirmBox.text()).toContain('registros históricos de transição');
    expect(confirmBox.text()).toContain('desativar a etapa');

    await wrapper
      .find('[data-testid="deactivate-stage-alternative"]')
      .trigger('click');
    await flushPromises();

    expect(actions.updateStage).toHaveBeenCalledWith(expect.anything(), {
      id: 1,
      active: false,
    });
    expect(actions.deleteStage).not.toHaveBeenCalled();

    await wrapper.find('[data-testid="delete-stage-2"]').trigger('click');
    await wrapper.find('[data-testid="confirm-delete-stage"]').trigger('click');
    await flushPromises();

    expect(actions.deleteStage).toHaveBeenCalledWith(expect.anything(), 2);
  });
});
