import { flushPromises, mount } from '@vue/test-utils';
import { useAlert } from 'dashboard/composables';
import StickersAPI from 'dashboard/api/stickers';
import Banner from 'dashboard/components-next/banner/Banner.vue';
import TabBar from 'dashboard/components-next/tabbar/TabBar.vue';
import Index from '../Index.vue';
import StickerFormDialog from '../StickerFormDialog.vue';

vi.mock('dashboard/api/stickers', () => ({
  default: {
    get: vi.fn(),
    archive: vi.fn(),
    unarchive: vi.fn(),
    updateSettings: vi.fn(),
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
      <slot name="preBody" />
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

const StickerFormDialogStub = {
  name: 'StickerFormDialog',
  props: {
    sticker: { type: Object, default: null },
  },
  emits: ['close', 'saved'],
  template: '<div data-test="sticker-form-dialog" />',
};

const ACTIVE_STICKER = {
  id: 1,
  title: 'Joia Animada',
  category: 'Reacoes',
  pack_name: '',
  pack_publisher: '',
  effective_pack_name: 'PSR Pack',
  effective_pack_publisher: 'PSR Team',
  animated: true,
  width: 512,
  height: 512,
  file_size: 2048,
  updated_at: '2026-11-30T10:00:00Z',
  archived: false,
  image_url: '/api/v1/accounts/42/stickers/1/download',
};

const ARCHIVED_STICKER = {
  ...ACTIVE_STICKER,
  id: 2,
  title: 'Antiga',
  animated: false,
  archived: true,
};

const META = {
  pack_name: 'PSR Pack',
  pack_publisher: 'PSR Team',
};

const mountPage = () =>
  mount(Index, {
    global: {
      stubs: {
        SettingsLayout: SettingsLayoutStub,
        BaseSettingsHeader: BaseSettingsHeaderStub,
        StickerFormDialog: StickerFormDialogStub,
        Icon: true,
      },
      mocks: { $t: key => key },
    },
  });

describe('StickersSettings Index', () => {
  beforeEach(() => {
    StickersAPI.get.mockReset();
    StickersAPI.archive.mockReset();
    StickersAPI.unarchive.mockReset();
    StickersAPI.updateSettings.mockReset();
    useAlert.mockReset();
  });

  afterEach(() => {
    vi.useRealTimers();
  });

  it('shows loading state and renders active stickers with pack defaults', async () => {
    StickersAPI.get.mockReturnValue(new Promise(() => {}));
    const loadingWrapper = mountPage();
    expect(loadingWrapper.find('[data-test="loading"]').text()).toBe(
      'STICKERS.LOADING'
    );

    StickersAPI.get.mockResolvedValue({
      data: { payload: [ACTIVE_STICKER], meta: META },
    });

    const wrapper = mountPage();
    await flushPromises();

    expect(StickersAPI.get).toHaveBeenCalledWith({
      status: 'active',
      query: undefined,
    });
    expect(wrapper.text()).toContain('Joia Animada');
    expect(wrapper.text()).toContain('Reacoes');
    expect(wrapper.text()).toContain('STICKERS.LIST.ANIMATED_BADGE');
    expect(wrapper.text()).toContain('512×512');
    expect(
      wrapper.find(`img[src="${ACTIVE_STICKER.image_url}"]`).exists()
    ).toBe(true);

    const packInputs = wrapper.findAll('form input');
    expect(packInputs[0].element.value).toBe('PSR Pack');
    expect(packInputs[1].element.value).toBe('PSR Team');
  });

  it('saves updated pack defaults via StickersAPI.updateSettings', async () => {
    StickersAPI.get.mockResolvedValue({
      data: { payload: [ACTIVE_STICKER], meta: META },
    });
    StickersAPI.updateSettings.mockResolvedValue({
      data: { payload: { pack_name: 'Novo Pack', pack_publisher: 'PSR' } },
    });

    const wrapper = mountPage();
    await flushPromises();

    const packInputs = wrapper.findAll('form input');
    await packInputs[0].setValue(' Novo Pack ');
    await packInputs[1].setValue(' PSR ');
    await wrapper.find('form').trigger('submit');
    await flushPromises();

    expect(StickersAPI.updateSettings).toHaveBeenCalledWith({
      packName: 'Novo Pack',
      packPublisher: 'PSR',
    });
    expect(useAlert).toHaveBeenCalledWith('STICKERS.SETTINGS.SAVED');
  });

  it('shows empty states across active, archived, all tabs and search', async () => {
    vi.useFakeTimers();
    StickersAPI.get.mockResolvedValue({
      data: { payload: [], meta: META },
    });

    const wrapper = mountPage();
    await flushPromises();
    expect(wrapper.find('[data-test="empty"]').text()).toBe(
      'STICKERS.LIST.404'
    );

    wrapper.findComponent(TabBar).vm.$emit('tabChanged', { key: 'archived' });
    await flushPromises();
    expect(wrapper.find('[data-test="empty"]').text()).toBe(
      'STICKERS.LIST.404_ARCHIVED'
    );

    wrapper.findComponent(TabBar).vm.$emit('tabChanged', { key: 'all' });
    await flushPromises();
    expect(wrapper.find('[data-test="empty"]').text()).toBe(
      'STICKERS.LIST.404_ALL'
    );

    await wrapper.find('input[type="search"]').setValue('inexistente');
    await vi.advanceTimersByTimeAsync(300);
    await flushPromises();
    expect(StickersAPI.get).toHaveBeenLastCalledWith({
      status: 'all',
      query: 'inexistente',
    });
    expect(wrapper.find('[data-test="empty"]').text()).toBe(
      'STICKERS.LIST.NO_RESULTS'
    );
  });

  it('shows a load error banner and retries on action', async () => {
    StickersAPI.get
      .mockRejectedValueOnce(new Error('network'))
      .mockResolvedValueOnce({
        data: { payload: [ACTIVE_STICKER], meta: META },
      });

    const wrapper = mountPage();
    await flushPromises();
    expect(wrapper.text()).toContain('STICKERS.LIST.ERROR');

    await wrapper.findComponent(Banner).vm.$emit('action');
    await flushPromises();
    expect(wrapper.text()).toContain('Joia Animada');
  });

  it('opens the form dialog for create/edit and archives/restores stickers', async () => {
    StickersAPI.get
      .mockResolvedValueOnce({
        data: { payload: [ACTIVE_STICKER], meta: META },
      })
      .mockResolvedValueOnce({
        data: { payload: [ACTIVE_STICKER], meta: META },
      })
      .mockResolvedValueOnce({
        data: { payload: [ARCHIVED_STICKER], meta: META },
      })
      .mockResolvedValueOnce({ data: { payload: [], meta: META } });
    StickersAPI.archive.mockResolvedValue({});
    StickersAPI.unarchive.mockResolvedValue({});

    const wrapper = mountPage();
    await flushPromises();

    const createButton = wrapper
      .findAll('button')
      .find(button => button.text() === 'STICKERS.HEADER_BTN_TXT');
    await createButton.trigger('click');
    const dialog = wrapper.findComponent(StickerFormDialog);
    expect(dialog.exists()).toBe(true);
    expect(dialog.props('sticker')).toBeNull();
    dialog.vm.$emit('saved');
    await flushPromises();
    expect(wrapper.findComponent(StickerFormDialog).exists()).toBe(false);

    await wrapper
      .find('button[aria-label="STICKERS.LIST.ACTIONS.EDIT"]')
      .trigger('click');
    expect(wrapper.findComponent(StickerFormDialog).props('sticker')).toEqual(
      ACTIVE_STICKER
    );

    await wrapper
      .find('button[aria-label="STICKERS.LIST.ACTIONS.ARCHIVE"]')
      .trigger('click');
    await flushPromises();
    expect(StickersAPI.archive).toHaveBeenCalledWith(1);
    expect(useAlert).toHaveBeenCalledWith('STICKERS.ALERTS.ARCHIVED');

    await wrapper
      .find('button[aria-label="STICKERS.LIST.ACTIONS.UNARCHIVE"]')
      .trigger('click');
    await flushPromises();
    expect(StickersAPI.unarchive).toHaveBeenCalledWith(2);
    expect(useAlert).toHaveBeenCalledWith('STICKERS.ALERTS.UNARCHIVED');
  });
});
