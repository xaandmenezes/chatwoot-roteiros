import { mount, flushPromises } from '@vue/test-utils';
import { withFullI18n } from 'test-i18n';
import LeadTemperatureBadge from '../LeadTemperatureBadge.vue';
import { useAlert } from 'dashboard/composables';

withFullI18n('pt_BR');

const mockDispatch = vi.fn();

vi.mock('vuex', async importOriginal => {
  const actual = await importOriginal();
  return {
    ...actual,
    useStore: () => ({
      getters: {
        'commercialKanban/getConversations': [],
      },
      dispatch: mockDispatch,
    }),
  };
});

vi.mock('dashboard/composables', () => ({
  useAlert: vi.fn(),
}));

const mountBadge = (props = {}) =>
  mount(LeadTemperatureBadge, {
    props,
    global: {
      stubs: {
        teleport: true,
        Icon: true,
      },
    },
  });

describe('LeadTemperatureBadge', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mockDispatch.mockResolvedValue({});
  });

  it('renders nothing in read-only mode when temperature is unset or invalid', () => {
    const emptyWrapper = mountBadge({ value: '' });
    expect(
      emptyWrapper.find('[data-testid="lead-temperature-badge"]').exists()
    ).toBe(false);

    const invalidWrapper = mountBadge({ value: 'frio' });
    expect(
      invalidWrapper.find('[data-testid="lead-temperature-badge"]').exists()
    ).toBe(false);
  });

  it.each([
    ['morno', 'Morno'],
    ['quente', 'Quente'],
    ['muito quente', 'Muito Quente'],
  ])('renders normalized pill for %s', (value, label) => {
    const wrapper = mountBadge({ value });
    const badge = wrapper.find('[data-testid="lead-temperature-badge"]');

    expect(badge.exists()).toBe(true);
    expect(badge.attributes('data-temperature')).toBe(value);
    expect(badge.text()).toContain(label);
  });

  it('dispatches updateCustomAttributes when selecting or clearing temperature in editable mode', async () => {
    const wrapper = mountBadge({
      value: 'morno',
      conversationId: 77,
      editable: true,
    });

    await wrapper
      .find('[data-testid="lead-temperature-trigger"]')
      .trigger('click');
    await wrapper
      .find('[data-testid="lead-temperature-option-muito quente"]')
      .trigger('click');
    await flushPromises();

    expect(mockDispatch).toHaveBeenCalledWith('updateCustomAttributes', {
      conversationId: 77,
      customAttributes: { temperatura_lead: 'muito quente' },
      merge: true,
    });
    expect(wrapper.emitted('updated')).toEqual([['muito quente']]);

    mockDispatch.mockClear();
    await wrapper
      .find('[data-testid="lead-temperature-trigger"]')
      .trigger('click');
    await wrapper
      .find('[data-testid="lead-temperature-clear"]')
      .trigger('click');
    await flushPromises();

    expect(mockDispatch).toHaveBeenCalledWith('updateCustomAttributes', {
      conversationId: 77,
      customAttributes: { temperatura_lead: '' },
      merge: true,
    });
  });

  it('shows an alert if updating lead temperature fails', async () => {
    mockDispatch.mockRejectedValueOnce(new Error('422'));
    const wrapper = mountBadge({
      value: '',
      conversationId: 77,
      editable: true,
    });

    await wrapper
      .find('[data-testid="lead-temperature-trigger"]')
      .trigger('click');
    await wrapper
      .find('[data-testid="lead-temperature-option-quente"]')
      .trigger('click');
    await flushPromises();

    expect(useAlert).toHaveBeenCalledWith(
      'Não foi possível atualizar a temperatura do lead.'
    );
  });
});
