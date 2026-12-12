import { useUISettings } from '../useUISettings';

const mockUiSettings = {
  value: {
    conversation_sidebar_items_order: [
      { name: 'conversation_actions' },
      { name: 'conversation_info' },
    ],
  },
};

vi.mock('dashboard/composables/store', () => ({
  useStore: () => ({ dispatch: vi.fn() }),
  useStoreGetters: () => ({
    getUISettings: mockUiSettings,
  }),
}));

describe('useUISettings sales_tasks sidebar compatibility', () => {
  it('appends sales_tasks to existing saved conversation_sidebar_items_order without mutating saved state', () => {
    const { conversationSidebarItemsOrder } = useUISettings();
    const names = conversationSidebarItemsOrder.value.map(item => item.name);

    expect(names.slice(0, 2)).toEqual([
      'conversation_actions',
      'conversation_info',
    ]);
    expect(names).toContain('sales_tasks');
    expect(
      mockUiSettings.value.conversation_sidebar_items_order.some(
        item => item.name === 'sales_tasks'
      )
    ).toBe(false);
  });
});
