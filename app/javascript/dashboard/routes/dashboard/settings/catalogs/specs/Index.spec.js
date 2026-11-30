import { flushPromises, mount } from '@vue/test-utils';
import { useAlert } from 'dashboard/composables';
import CatalogsAPI from 'dashboard/api/catalogs';
import Banner from 'dashboard/components-next/banner/Banner.vue';
import TabBar from 'dashboard/components-next/tabbar/TabBar.vue';
import Index from '../Index.vue';
import CatalogFormDialog from '../CatalogFormDialog.vue';

vi.mock('dashboard/api/catalogs', () => ({
  default: {
    get: vi.fn(),
    archive: vi.fn(),
    unarchive: vi.fn(),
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
    noRecordsFound: Boolean,
    loadingMessage: String,
    noRecordsMessage: String,
  },
  template: `
    <div>
      <slot name="header" />
      <p v-if="isLoading" data-test="loading">{{ loadingMessage }}</p>
      <p v-else-if="noRecordsFound" data-test="empty">{{ noRecordsMessage }}</p>
      <slot name="body" />
      <slot />
    </div>
  `,
};

const BaseSettingsHeaderStub = {
  name: 'BaseSettingsHeader',
  props: {
    title: String,
    searchPlaceholder: String,
    searchQuery: String,
  },
  emits: ['update:searchQuery'],
  template: `
    <div>
      <h1>{{ title }}</h1>
      <input
        type="search"
        :value="searchQuery"
        @input="$emit('update:searchQuery', $event.target.value)"
      />
      <slot name="tabs" />
      <slot name="count" />
      <slot name="actions" />
    </div>
  `,
};

const CatalogFormDialogStub = {
  name: 'CatalogFormDialog',
  props: {
    catalog: { type: Object, default: null },
  },
  emits: ['close', 'saved'],
  template: '<div data-test="catalog-form-dialog" />',
};

const ACTIVE_CATALOG = {
  id: 1,
  title: 'Praias do Nordeste',
  category: 'Verao',
  validity_description: 'Valido ate dezembro',
  filename: 'Praias do Nordeste.pdf',
  file_size: 2048,
  updated_at: '2026-11-30T10:00:00Z',
  archived: false,
  download_url: '/api/v1/accounts/42/catalogs/1/download',
};

const ARCHIVED_CATALOG = {
  ...ACTIVE_CATALOG,
  id: 2,
  title: 'Inverno 2025',
  archived: true,
};

const mountPage = () =>
  mount(Index, {
    global: {
      stubs: {
        SettingsLayout: SettingsLayoutStub,
        BaseSettingsHeader: BaseSettingsHeaderStub,
        CatalogFormDialog: CatalogFormDialogStub,
        Icon: true,
      },
      mocks: { $t: key => key },
    },
  });

describe('CatalogsSettings Index', () => {
  beforeEach(() => {
    CatalogsAPI.get.mockReset();
    CatalogsAPI.archive.mockReset();
    CatalogsAPI.unarchive.mockReset();
    useAlert.mockReset();
  });

  afterEach(() => {
    vi.useRealTimers();
  });

  it('shows the loading state before the first fetch resolves', () => {
    CatalogsAPI.get.mockReturnValue(new Promise(() => {}));

    const wrapper = mountPage();

    expect(wrapper.find('[data-test="loading"]').text()).toBe(
      'CATALOGS.LOADING'
    );
  });

  it('renders active catalogs with authenticated download links and metadata', async () => {
    CatalogsAPI.get.mockResolvedValue({
      data: { payload: [ACTIVE_CATALOG] },
    });

    const wrapper = mountPage();
    await flushPromises();

    expect(CatalogsAPI.get).toHaveBeenCalledWith({
      status: 'active',
      query: undefined,
    });
    expect(wrapper.text()).toContain('Praias do Nordeste');
    expect(wrapper.text()).toContain('Verao');
    expect(wrapper.text()).toContain('Valido ate dezembro');
    expect(wrapper.text()).toContain('Praias do Nordeste.pdf');
    expect(
      wrapper.find(`a[href="${ACTIVE_CATALOG.download_url}"]`).exists()
    ).toBe(true);
  });

  it('shows empty states across active, archived, all tabs and search', async () => {
    vi.useFakeTimers();
    CatalogsAPI.get.mockResolvedValue({ data: { payload: [] } });

    const wrapper = mountPage();
    await flushPromises();
    expect(wrapper.find('[data-test="empty"]').text()).toBe(
      'CATALOGS.LIST.404'
    );

    wrapper.findComponent(TabBar).vm.$emit('tabChanged', { key: 'archived' });
    await flushPromises();
    expect(CatalogsAPI.get).toHaveBeenLastCalledWith({
      status: 'archived',
      query: undefined,
    });
    expect(wrapper.find('[data-test="empty"]').text()).toBe(
      'CATALOGS.LIST.404_ARCHIVED'
    );

    wrapper.findComponent(TabBar).vm.$emit('tabChanged', { key: 'all' });
    await flushPromises();
    expect(wrapper.find('[data-test="empty"]').text()).toBe(
      'CATALOGS.LIST.404_ALL'
    );

    await wrapper.find('input[type="search"]').setValue('inexistente');
    await vi.advanceTimersByTimeAsync(300);
    await flushPromises();
    expect(CatalogsAPI.get).toHaveBeenLastCalledWith({
      status: 'all',
      query: 'inexistente',
    });
    expect(wrapper.find('[data-test="empty"]').text()).toBe(
      'CATALOGS.LIST.NO_RESULTS'
    );
  });

  it('shows a load error banner and retries on action', async () => {
    CatalogsAPI.get
      .mockRejectedValueOnce(new Error('network'))
      .mockResolvedValueOnce({ data: { payload: [ACTIVE_CATALOG] } });

    const wrapper = mountPage();
    await flushPromises();

    expect(wrapper.text()).toContain('CATALOGS.LIST.ERROR');

    await wrapper.findComponent(Banner).vm.$emit('action');
    await flushPromises();

    expect(wrapper.text()).toContain('Praias do Nordeste');
  });

  it('opens the form dialog for create and edit and refreshes after save', async () => {
    CatalogsAPI.get.mockResolvedValue({
      data: { payload: [ACTIVE_CATALOG] },
    });

    const wrapper = mountPage();
    await flushPromises();

    const createButton = wrapper
      .findAll('button')
      .find(button => button.text() === 'CATALOGS.HEADER_BTN_TXT');
    await createButton.trigger('click');

    const dialog = wrapper.findComponent(CatalogFormDialog);
    expect(dialog.exists()).toBe(true);
    expect(dialog.props('catalog')).toBeNull();

    dialog.vm.$emit('saved');
    await flushPromises();

    expect(wrapper.findComponent(CatalogFormDialog).exists()).toBe(false);
    expect(CatalogsAPI.get).toHaveBeenCalledTimes(2);

    const editButton = wrapper.find(
      'button[aria-label="CATALOGS.LIST.ACTIONS.EDIT"]'
    );
    await editButton.trigger('click');
    expect(wrapper.findComponent(CatalogFormDialog).props('catalog')).toEqual(
      ACTIVE_CATALOG
    );
  });

  it('archives and unarchives a catalog and alerts on failure', async () => {
    CatalogsAPI.get
      .mockResolvedValueOnce({ data: { payload: [ACTIVE_CATALOG] } })
      .mockResolvedValueOnce({ data: { payload: [ARCHIVED_CATALOG] } })
      .mockResolvedValueOnce({ data: { payload: [] } });
    CatalogsAPI.archive.mockResolvedValue({});
    CatalogsAPI.unarchive.mockResolvedValue({});

    const wrapper = mountPage();
    await flushPromises();

    await wrapper
      .find('button[aria-label="CATALOGS.LIST.ACTIONS.ARCHIVE"]')
      .trigger('click');
    await flushPromises();

    expect(CatalogsAPI.archive).toHaveBeenCalledWith(1);
    expect(useAlert).toHaveBeenCalledWith('CATALOGS.ALERTS.ARCHIVED');

    await wrapper
      .find('button[aria-label="CATALOGS.LIST.ACTIONS.UNARCHIVE"]')
      .trigger('click');
    await flushPromises();

    expect(CatalogsAPI.unarchive).toHaveBeenCalledWith(2);
    expect(useAlert).toHaveBeenCalledWith('CATALOGS.ALERTS.UNARCHIVED');
  });

  it('alerts when archive mutation fails', async () => {
    CatalogsAPI.get.mockResolvedValue({
      data: { payload: [ACTIVE_CATALOG] },
    });
    CatalogsAPI.archive.mockRejectedValue({
      response: { data: { message: 'Archive failed' } },
    });

    const wrapper = mountPage();
    await flushPromises();

    await wrapper
      .find('button[aria-label="CATALOGS.LIST.ACTIONS.ARCHIVE"]')
      .trigger('click');
    await flushPromises();

    expect(useAlert).toHaveBeenCalledWith('Archive failed');
  });
});
