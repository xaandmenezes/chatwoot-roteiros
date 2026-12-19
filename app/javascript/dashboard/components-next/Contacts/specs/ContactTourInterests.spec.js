import { describe, it, expect, beforeEach, vi } from 'vitest';
import { mount, flushPromises } from '@vue/test-utils';
import { createStore } from 'vuex';
import { createI18n } from 'vue-i18n';
import ContactTourInterests from '../ContactTourInterests.vue';
import TourInterestsAPI from 'dashboard/api/conversations/tourInterests';
import psrRecapModule from 'dashboard/store/modules/psrRecap';
import conversationLabelsModule from 'dashboard/store/modules/conversationLabels';
import contactLabelsModule from 'dashboard/store/modules/contactLabels';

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

const CATALOG = [
  { slug: 'interesse-trancoso', name: 'Trancoso' },
  { slug: 'interesse-caraiva', name: 'Caraíva' },
  { slug: 'interesse-luau-barramares', name: 'Luau Barramares' },
];

const API_STATE = (tags = ['interesse-trancoso'], overrides = {}) => ({
  tags,
  catalog: CATALOG,
  viari_configured: true,
  viari_linked: true,
  ...overrides,
});

const deferred = () => {
  let resolve;
  let reject;
  const promise = new Promise((res, rej) => {
    resolve = res;
    reject = rej;
  });
  return { promise, resolve, reject };
};

const freshModule = module => ({
  ...module,
  state: () => JSON.parse(JSON.stringify(module.state)),
});

const contactsModule = {
  namespaced: true,
  state: () => ({
    uiFlags: {
      isFetching: false,
      isFetchingItem: false,
      isUpdating: false,
    },
  }),
  getters: {
    getUIFlags: state => state.uiFlags,
  },
  mutations: {
    SET_CONTACT_UI_FLAG(state, flags) {
      state.uiFlags = { ...state.uiFlags, ...flags };
    },
  },
};

const createTestStore = () =>
  createStore({
    modules: {
      psrRecap: freshModule(psrRecapModule),
      conversationLabels: freshModule(conversationLabelsModule),
      contactLabels: freshModule(contactLabelsModule),
      contacts: contactsModule,
    },
  });

const setConversationLabelsFlags = (store, flags) =>
  store.commit('conversationLabels/SET_CONVERSATION_LABELS_UI_FLAG', flags);

const mountComponent = ({
  conversationId = 42,
  contact = { id: 1, name: 'Ana' },
  store = createTestStore(),
} = {}) =>
  mount(ContactTourInterests, {
    props: { conversationId, contact },
    global: { plugins: [i18n, store] },
  });

const chipTexts = wrapper =>
  wrapper
    .findAll('[data-testid="tour-interest-chip"]')
    .map(chip => chip.text());

describe('ContactTourInterests', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    TourInterestsAPI.get.mockResolvedValue({
      data: API_STATE(),
    });
  });

  it('renders current tour interests and supports Viari catalog import and sync', async () => {
    TourInterestsAPI.importViari.mockResolvedValue({
      data: {
        imported_count: 2,
        ...API_STATE(),
      },
    });
    TourInterestsAPI.syncViari.mockResolvedValue({
      data: { synced: true },
    });

    const wrapper = mountComponent();
    await flushPromises();

    expect(TourInterestsAPI.get).toHaveBeenCalledTimes(1);
    expect(TourInterestsAPI.get).toHaveBeenCalledWith(42, {
      signal: expect.any(AbortSignal),
    });
    expect(chipTexts(wrapper)).toEqual(['Trancoso']);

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

  it('does not duplicate the mount fetch while recap and labels hydrate', async () => {
    const initialRequest = deferred();
    const store = createTestStore();
    TourInterestsAPI.get.mockReturnValueOnce(initialRequest.promise);

    const wrapper = mountComponent({ store });

    setConversationLabelsFlags(store, { isFetching: true });
    store.commit('conversationLabels/SET_CONVERSATION_LABELS', {
      id: 42,
      data: ['interesse-trancoso'],
    });
    setConversationLabelsFlags(store, { isFetching: false });
    store.commit('psrRecap/SET_FETCHING', {
      conversationId: 42,
      value: true,
    });
    store.commit('psrRecap/UPSERT_RECAP', {
      conversation_id: 42,
      status: 'idle',
      summary_text: 'Existing recap',
      generated_at: '2026-12-13T22:10:00Z',
    });
    store.commit('psrRecap/SET_FETCHING', {
      conversationId: 42,
      value: false,
    });
    await flushPromises();
    expect(TourInterestsAPI.get).toHaveBeenCalledTimes(1);

    initialRequest.resolve({ data: API_STATE() });
    await flushPromises();

    expect(TourInterestsAPI.get).toHaveBeenCalledTimes(1);
    expect(chipTexts(wrapper)).toEqual(['Trancoso']);
  });

  it('refreshes chips when the current conversation recap finishes updating', async () => {
    const store = createTestStore();
    const wrapper = mountComponent({ store });
    await flushPromises();
    expect(chipTexts(wrapper)).toEqual(['Trancoso']);

    TourInterestsAPI.get.mockResolvedValueOnce({
      data: API_STATE(['interesse-luau-barramares']),
    });

    await store.dispatch('psrRecap/upsert', {
      conversation_id: 42,
      status: 'updating',
      summary_text: 'Previous recap',
      generated_at: '2026-12-13T22:10:00Z',
    });
    await flushPromises();
    expect(TourInterestsAPI.get).toHaveBeenCalledTimes(1);

    await store.dispatch('psrRecap/upsert', {
      conversation_id: 42,
      status: 'idle',
      summary_text: 'Updated recap',
      generated_at: '2026-12-13T22:15:00Z',
      last_message_id: 9900,
    });
    await flushPromises();

    expect(TourInterestsAPI.get).toHaveBeenCalledTimes(2);
    expect(TourInterestsAPI.get).toHaveBeenLastCalledWith(42, {
      signal: expect.any(AbortSignal),
    });
    expect(chipTexts(wrapper)).toEqual(['Luau Barramares']);
  });

  it('ignores recap events for other conversations', async () => {
    const store = createTestStore();
    mountComponent({ store });
    await flushPromises();

    await store.dispatch('psrRecap/upsert', {
      conversation_id: 43,
      status: 'idle',
      summary_text: 'Other conversation recap',
      generated_at: '2026-12-13T22:15:00Z',
    });
    await flushPromises();

    expect(TourInterestsAPI.get).toHaveBeenCalledTimes(1);
  });

  it('refreshes chips after conversation label edits on the sidebar', async () => {
    const store = createTestStore();
    const wrapper = mountComponent({ store });
    await flushPromises();

    TourInterestsAPI.get.mockResolvedValueOnce({
      data: API_STATE(['interesse-trancoso', 'interesse-luau-barramares']),
    });

    store.commit('conversationLabels/SET_CONVERSATION_LABELS', {
      id: 42,
      data: ['interesse-trancoso', 'interesse-luau-barramares'],
    });
    setConversationLabelsFlags(store, { isUpdating: true });
    await flushPromises();

    expect(TourInterestsAPI.get).toHaveBeenCalledTimes(1);

    setConversationLabelsFlags(store, { isUpdating: false });
    await flushPromises();

    expect(TourInterestsAPI.get).toHaveBeenCalledTimes(2);
    expect(chipTexts(wrapper)).toEqual(['Trancoso', 'Luau Barramares']);
  });

  it('refreshes chips on live conversation and contact label updates', async () => {
    const store = createTestStore();
    const wrapper = mountComponent({ store });
    await flushPromises();

    TourInterestsAPI.get.mockResolvedValueOnce({
      data: API_STATE(['interesse-trancoso', 'interesse-luau-barramares']),
    });
    await store.dispatch('conversationLabels/setConversationLabel', {
      id: 42,
      data: ['interesse-trancoso', 'interesse-luau-barramares'],
    });
    await flushPromises();
    expect(TourInterestsAPI.get).toHaveBeenCalledTimes(2);

    TourInterestsAPI.get.mockResolvedValueOnce({
      data: API_STATE([
        'interesse-trancoso',
        'interesse-caraiva',
        'interesse-luau-barramares',
      ]),
    });
    await store.dispatch('contactLabels/setContactLabel', {
      id: 1,
      data: ['interesse-caraiva'],
    });
    await flushPromises();
    expect(TourInterestsAPI.get).toHaveBeenCalledTimes(3);

    TourInterestsAPI.get.mockResolvedValueOnce({
      data: API_STATE(['interesse-caraiva', 'interesse-luau-barramares']),
    });
    await wrapper.setProps({
      contact: {
        id: 1,
        name: 'Ana',
        additional_attributes: {
          psr_tour_interests: {
            tags: ['interesse-caraiva', 'interesse-luau-barramares'],
            updated_at: '2026-12-13T22:20:00Z',
          },
        },
      },
    });
    await flushPromises();
    expect(TourInterestsAPI.get).toHaveBeenCalledTimes(4);
    expect(chipTexts(wrapper)).toEqual(['Caraíva', 'Luau Barramares']);
  });

  it('does not discard live label events when another conversation is fetching', async () => {
    const store = createTestStore();
    store.commit('conversationLabels/SET_CONVERSATION_LABELS', {
      id: 42,
      data: ['interesse-trancoso'],
    });
    mountComponent({ store });
    await flushPromises();
    expect(TourInterestsAPI.get).toHaveBeenCalledTimes(1);

    setConversationLabelsFlags(store, { isFetching: true });
    await store.dispatch('conversationLabels/setConversationLabel', {
      id: 42,
      data: ['interesse-trancoso', 'interesse-caraiva'],
    });
    await flushPromises();

    expect(TourInterestsAPI.get).toHaveBeenCalledTimes(2);
  });

  it('does not fetch or render for group conversations', async () => {
    const store = createTestStore();
    const wrapper = mountComponent({
      store,
      contact: { id: 1, identifier: '120363000111@g.us' },
    });
    await flushPromises();

    await store.dispatch('psrRecap/upsert', {
      conversation_id: 42,
      status: 'idle',
      summary_text: 'Group recap',
      generated_at: '2026-12-13T22:15:00Z',
    });
    await flushPromises();

    expect(TourInterestsAPI.get).not.toHaveBeenCalled();
    expect(
      wrapper.find('[data-testid="contact-tour-interests"]').exists()
    ).toBe(false);
  });

  it('aborts an in-flight request on unmount', async () => {
    const request = deferred();
    let requestSignal;
    TourInterestsAPI.get.mockImplementationOnce((_id, { signal }) => {
      requestSignal = signal;
      return request.promise;
    });

    const wrapper = mountComponent();

    expect(requestSignal).toBeDefined();
    wrapper.unmount();

    expect(requestSignal.aborted).toBe(true);
  });

  it('ignores stale responses when switching conversations quickly', async () => {
    const store = createTestStore();
    const firstRequest = deferred();
    let firstSignal;
    TourInterestsAPI.get.mockImplementationOnce((_id, { signal }) => {
      firstSignal = signal;
      return firstRequest.promise;
    });
    TourInterestsAPI.get.mockResolvedValueOnce({
      data: API_STATE(['interesse-caraiva']),
    });

    const wrapper = mountComponent({ store });
    await flushPromises();

    await wrapper.setProps({ conversationId: 43 });
    await flushPromises();

    expect(firstSignal.aborted).toBe(true);
    expect(chipTexts(wrapper)).toEqual(['Caraíva']);

    firstRequest.resolve({
      data: API_STATE(['interesse-luau-barramares']),
    });
    await flushPromises();

    expect(chipTexts(wrapper)).toEqual(['Caraíva']);
  });

  it('keeps local mutation state during import and refreshes after it finishes', async () => {
    const store = createTestStore();
    const wrapper = mountComponent({ store });
    await flushPromises();
    expect(chipTexts(wrapper)).toEqual(['Trancoso']);

    const importRequest = deferred();
    TourInterestsAPI.importViari.mockReturnValueOnce(importRequest.promise);

    await wrapper
      .find('[data-testid="tour-interests-import-viari"]')
      .trigger('click');

    await store.dispatch('psrRecap/upsert', {
      conversation_id: 42,
      status: 'idle',
      summary_text: 'Recap finished during import',
      generated_at: '2026-12-13T22:15:00Z',
    });
    await store.dispatch('conversationLabels/setConversationLabel', {
      id: 42,
      data: ['interesse-caraiva'],
    });
    await flushPromises();

    expect(TourInterestsAPI.get).toHaveBeenCalledTimes(1);
    expect(chipTexts(wrapper)).toEqual(['Trancoso']);

    TourInterestsAPI.get.mockResolvedValueOnce({
      data: API_STATE(['interesse-caraiva', 'interesse-luau-barramares']),
    });
    importRequest.resolve({
      data: {
        imported_count: 1,
        ...API_STATE(['interesse-caraiva']),
      },
    });
    await flushPromises();

    expect(TourInterestsAPI.get).toHaveBeenCalledTimes(2);
    expect(chipTexts(wrapper)).toEqual(['Caraíva', 'Luau Barramares']);
  });
});
