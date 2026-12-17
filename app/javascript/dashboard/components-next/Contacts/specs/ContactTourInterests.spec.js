import { describe, it, expect, beforeEach, vi } from 'vitest';
import { mount, flushPromises } from '@vue/test-utils';
import { createI18n } from 'vue-i18n';
import ContactTourInterests from '../ContactTourInterests.vue';
import TourInterestsAPI from 'dashboard/api/conversations/tourInterests';

vi.mock('dashboard/api/conversations/tourInterests', () => ({
  default: {
    get: vi.fn(),
    update: vi.fn(),
    importViari: vi.fn(),
    syncViari: vi.fn(),
  },
}));

vi.mock('dashboard/composables', () => ({
  useAlert: vi.fn(),
}));

const i18n = createI18n({
  legacy: false,
  locale: 'en',
  messages: {
    en: {
      CONTACT_PANEL: {
        TOUR_INTERESTS: {
          TITLE: 'Tour interests',
          EMPTY: 'No tour interests identified yet.',
          ADD_PLACEHOLDER: 'Add tour interest...',
          REMOVE: 'Remove tour interest',
          IMPORT_VIARI: 'Import tours from Viari catalog',
          SYNC_VIARI: 'Send interests to Viari',
          IMPORT_SUCCESS: '{count} tours imported',
          IMPORT_ERROR: 'Import error',
          SYNC_SUCCESS: 'Synced',
          SYNC_ERROR: 'Sync error',
          UPDATE_ERROR: 'Update error',
        },
      },
    },
  },
});

describe('ContactTourInterests', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    TourInterestsAPI.get.mockResolvedValue({
      data: {
        tags: ['interesse-trancoso'],
        catalog: [
          { slug: 'interesse-trancoso', name: 'Trancoso' },
          { slug: 'interesse-caraiva', name: 'Caraíva' },
        ],
        viari_configured: true,
        viari_linked: true,
      },
    });
  });

  it('renders current tour interests and supports Viari catalog import and sync', async () => {
    TourInterestsAPI.importViari.mockResolvedValue({
      data: {
        imported_count: 2,
        tags: ['interesse-trancoso'],
        catalog: [
          { slug: 'interesse-trancoso', name: 'Trancoso' },
          { slug: 'interesse-caraiva', name: 'Caraíva' },
        ],
        viari_configured: true,
        viari_linked: true,
      },
    });
    TourInterestsAPI.syncViari.mockResolvedValue({
      data: { synced: true },
    });

    const wrapper = mount(ContactTourInterests, {
      props: { conversationId: 42, contact: { id: 1, name: 'Ana' } },
      global: { plugins: [i18n] },
    });

    await flushPromises();

    expect(wrapper.findAll('[data-testid="tour-interest-chip"]')).toHaveLength(
      1
    );
    expect(wrapper.text()).toContain('Trancoso');

    await wrapper
      .find('[data-testid="tour-interests-import-viari"]')
      .trigger('click');
    await flushPromises();
    expect(TourInterestsAPI.importViari).toHaveBeenCalledWith(42);

    await wrapper
      .find('[data-testid="tour-interests-sync-viari"]')
      .trigger('click');
    await flushPromises();
    expect(TourInterestsAPI.syncViari).toHaveBeenCalledWith(42, [
      'interesse-trancoso',
    ]);
  });
});
