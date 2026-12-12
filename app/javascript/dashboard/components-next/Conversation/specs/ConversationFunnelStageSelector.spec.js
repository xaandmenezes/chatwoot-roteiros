import { mount, flushPromises } from '@vue/test-utils';
import { ref } from 'vue';
import { withFullI18n } from 'test-i18n';
import ConversationFunnelStageSelector from '../ConversationFunnelStageSelector.vue';
import { useAlert } from 'dashboard/composables';

withFullI18n('pt_BR');

const mockStages = ref([]);
const mockDispatch = vi.fn();

vi.mock('vuex', async importOriginal => {
  const actual = await importOriginal();
  return {
    ...actual,
    useStore: () => ({
      getters: {
        getCurrentAccountId: 1,
        'commercialKanban/getStages': mockStages.value,
      },
      dispatch: mockDispatch,
    }),
  };
});

vi.mock('dashboard/composables', () => ({
  useAlert: vi.fn(),
}));

const mountSelector = (props = {}) =>
  mount(ConversationFunnelStageSelector, {
    props: {
      conversationId: 55,
      ...props,
    },
    global: {
      stubs: {
        teleport: true,
        Icon: true,
      },
    },
  });

describe('ConversationFunnelStageSelector', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mockDispatch.mockResolvedValue({});
    mockStages.value = [
      { id: 1, name: 'Novo Lead', position: 0, color: '#3B82F6', active: true },
      { id: 2, name: 'Sondagem', position: 1, color: '#5B5BD6', active: true },
      {
        id: 3,
        name: 'Arquivada',
        position: 2,
        color: '#999999',
        active: false,
      },
    ];
  });

  it('fetches stages on mount and shows active stage name', async () => {
    const wrapper = mountSelector({ stageId: 2 });

    expect(mockDispatch).toHaveBeenCalledWith('commercialKanban/fetchStages');
    expect(
      wrapper.find('[data-testid="funnel-stage-selector-trigger"]').text()
    ).toContain('Sondagem');

    await wrapper
      .find('[data-testid="funnel-stage-selector-trigger"]')
      .trigger('click');
    expect(wrapper.find('[data-testid="funnel-stage-option-3"]').exists()).toBe(
      false
    );
  });

  it('shows "Sem etapa" when stageId is null or belongs to an inactive stage', () => {
    const nullWrapper = mountSelector({ stageId: null });
    expect(
      nullWrapper.find('[data-testid="funnel-stage-selector-trigger"]').text()
    ).toContain('Sem etapa');

    const inactiveWrapper = mountSelector({ stageId: 3 });
    expect(
      inactiveWrapper
        .find('[data-testid="funnel-stage-selector-trigger"]')
        .text()
    ).toContain('Sem etapa');
  });

  it('dispatches updateConversationStage when selecting or clearing a stage', async () => {
    const wrapper = mountSelector({ stageId: 1 });

    await wrapper
      .find('[data-testid="funnel-stage-selector-trigger"]')
      .trigger('click');
    await wrapper
      .find('[data-testid="funnel-stage-option-2"]')
      .trigger('click');
    await flushPromises();

    expect(mockDispatch).toHaveBeenCalledWith(
      'commercialKanban/updateConversationStage',
      {
        conversationId: 55,
        stageId: 2,
      }
    );
    expect(wrapper.emitted('updated')).toEqual([[2]]);

    mockDispatch.mockClear();
    await wrapper
      .find('[data-testid="funnel-stage-selector-trigger"]')
      .trigger('click');
    await wrapper
      .find('[data-testid="funnel-stage-option-none"]')
      .trigger('click');
    await flushPromises();

    expect(mockDispatch).toHaveBeenCalledWith(
      'commercialKanban/updateConversationStage',
      {
        conversationId: 55,
        stageId: null,
      }
    );
  });

  it('alerts when updating conversation stage fails', async () => {
    mockDispatch.mockImplementation(action => {
      if (action === 'commercialKanban/updateConversationStage') {
        return Promise.reject(new Error('500'));
      }
      return Promise.resolve({});
    });

    const wrapper = mountSelector({ stageId: 1 });
    await wrapper
      .find('[data-testid="funnel-stage-selector-trigger"]')
      .trigger('click');
    await wrapper
      .find('[data-testid="funnel-stage-option-2"]')
      .trigger('click');
    await flushPromises();

    expect(useAlert).toHaveBeenCalledWith(
      'Não foi possível alterar a etapa da conversa.'
    );
  });
});
