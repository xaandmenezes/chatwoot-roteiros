import { flushPromises, mount } from '@vue/test-utils';
import CatalogsAPI from 'dashboard/api/catalogs';
import Banner from 'dashboard/components-next/banner/Banner.vue';
import CatalogPickerModal from '../CatalogPickerModal.vue';

vi.mock('dashboard/api/catalogs', () => ({
  default: {
    get: vi.fn(),
    show: vi.fn(),
    deliver: vi.fn(),
  },
}));

vi.mock('vue-i18n', () => ({
  useI18n: () => ({ t: key => key }),
}));

const DialogStub = {
  name: 'Dialog',
  props: {
    title: { type: String, default: '' },
    disableClose: { type: Boolean, default: false },
  },
  emits: ['close'],
  methods: {
    open() {},
    close() {
      this.$emit('close');
    },
  },
  template: `
    <section>
      <h3 data-test="dialog-title">{{ title }}</h3>
      <slot />
      <slot name="footer" />
    </section>
  `,
};

const CATALOG = {
  id: 3,
  title: 'Praias do Nordeste',
  category: 'Viagens',
  validity_description: 'Válido até dezembro de 2026',
  filename: 'Praias do Nordeste.pdf',
  file_size: 2048,
  file_version: 'blob-1',
  updated_at: '2026-11-30T10:00:00Z',
  download_url: '/api/v1/accounts/42/catalogs/3/download',
};

const mountPicker = () =>
  mount(CatalogPickerModal, {
    props: { conversationId: 7 },
    global: {
      stubs: { Dialog: DialogStub, Icon: true, Spinner: true },
      mocks: { $t: key => key },
    },
  });

const buttonWithText = (wrapper, text) =>
  wrapper.findAll('button').find(button => button.text() === text);

const openFirstCatalog = async wrapper => {
  await wrapper.findAll('button')[0].trigger('click');
};

const clickSend = async wrapper => {
  await buttonWithText(wrapper, 'CATALOG_PICKER.SEND').trigger('click');
};

const deliveredMessage = { id: 99, conversation_id: 7 };

describe('CatalogPickerModal', () => {
  beforeEach(() => {
    CatalogsAPI.get.mockReset();
    CatalogsAPI.show.mockReset();
    CatalogsAPI.deliver.mockReset();
  });

  afterEach(() => {
    vi.useRealTimers();
  });

  it('loads the global active catalogs', async () => {
    CatalogsAPI.get.mockResolvedValue({ data: { payload: [CATALOG] } });

    const wrapper = mountPicker();
    await flushPromises();

    expect(CatalogsAPI.get).toHaveBeenCalledWith({
      status: 'active',
      query: undefined,
    });
    expect(wrapper.text()).toContain('CATALOG_PICKER.TITLE');
    expect(wrapper.text()).toContain('Praias do Nordeste');
    expect(wrapper.text()).toContain('Viagens · 2 KB');
  });

  it('shows the empty state', async () => {
    CatalogsAPI.get.mockResolvedValue({ data: { payload: [] } });

    const wrapper = mountPicker();
    await flushPromises();

    expect(wrapper.text()).toContain('CATALOG_PICKER.EMPTY');
  });

  it('shows a load error and retries', async () => {
    CatalogsAPI.get
      .mockRejectedValueOnce(new Error('network'))
      .mockResolvedValueOnce({ data: { payload: [CATALOG] } });

    const wrapper = mountPicker();
    await flushPromises();

    expect(wrapper.text()).toContain('CATALOG_PICKER.LOAD_ERROR');

    await wrapper.findComponent(Banner).vm.$emit('action');
    await flushPromises();

    expect(wrapper.text()).toContain('Praias do Nordeste');
  });

  it('searches the catalog list after the debounce', async () => {
    vi.useFakeTimers();
    CatalogsAPI.get.mockResolvedValue({ data: { payload: [CATALOG] } });

    const wrapper = mountPicker();
    await flushPromises();

    await wrapper.find('input[type="search"]').setValue('praia');
    await vi.advanceTimersByTimeAsync(300);
    await flushPromises();

    expect(CatalogsAPI.get).toHaveBeenLastCalledWith({
      status: 'active',
      query: 'praia',
    });
  });

  it('shows a scroll hint while more catalogs remain below', async () => {
    CatalogsAPI.get.mockResolvedValue({ data: { payload: [CATALOG] } });

    const wrapper = mountPicker();
    await flushPromises();

    const list = wrapper.find('ul');
    const setListMetrics = ({ scrollHeight, clientHeight, scrollTop }) => {
      Object.defineProperties(list.element, {
        scrollHeight: { configurable: true, value: scrollHeight },
        clientHeight: { configurable: true, value: clientHeight },
        scrollTop: { configurable: true, value: scrollTop },
      });
    };
    const hint = () => wrapper.find('[data-test="catalog-scroll-hint"]');

    setListMetrics({ scrollHeight: 640, clientHeight: 320, scrollTop: 0 });
    await list.trigger('scroll');
    expect(hint().exists()).toBe(true);

    setListMetrics({ scrollHeight: 640, clientHeight: 320, scrollTop: 320 });
    await list.trigger('scroll');
    expect(hint().exists()).toBe(false);
  });

  it('shows the catalog title, validity, updated date and authenticated PDF link before sending', async () => {
    CatalogsAPI.get.mockResolvedValue({ data: { payload: [CATALOG] } });

    const wrapper = mountPicker();
    await flushPromises();
    await openFirstCatalog(wrapper);

    expect(wrapper.find('[data-test="dialog-title"]').text()).toBe(
      'Praias do Nordeste'
    );
    expect(wrapper.text()).toContain('Válido até dezembro de 2026');
    expect(wrapper.text()).toContain('Praias do Nordeste.pdf');
    expect(wrapper.text()).toContain('Viagens · 2 KB');
    expect(wrapper.text()).toContain('2026');

    const link = wrapper.find(`a[href="${CATALOG.download_url}"]`);
    expect(link.exists()).toBe(true);
    expect(link.attributes('target')).toBe('_blank');
    expect(link.attributes('rel')).toBe('noopener noreferrer');
  });

  it('sends immediately with the catalog version and renews the attempt key', async () => {
    CatalogsAPI.get.mockResolvedValue({ data: { payload: [CATALOG] } });
    CatalogsAPI.deliver.mockResolvedValue({
      data: { payload: { message_id: 99, message: deliveredMessage } },
    });

    const wrapper = mountPicker();
    await flushPromises();
    await openFirstCatalog(wrapper);
    await clickSend(wrapper);
    await flushPromises();

    expect(CatalogsAPI.deliver).toHaveBeenCalledTimes(1);
    const firstAttempt = CatalogsAPI.deliver.mock.calls[0][0];
    expect(firstAttempt).toMatchObject({
      conversationId: 7,
      catalogId: 3,
      fileVersion: 'blob-1',
    });
    expect(firstAttempt.attemptKey).toBeTruthy();
    expect(wrapper.emitted('sent')[0]).toEqual([deliveredMessage]);

    await buttonWithText(wrapper, 'CATALOG_PICKER.BACK').trigger('click');
    await openFirstCatalog(wrapper);
    await clickSend(wrapper);
    await flushPromises();

    const secondAttempt = CatalogsAPI.deliver.mock.calls[1][0];
    expect(secondAttempt.attemptKey).not.toBe(firstAttempt.attemptKey);
  });

  it('prevents a second send while the first is in flight', async () => {
    let resolveDelivery;
    CatalogsAPI.get.mockResolvedValue({ data: { payload: [CATALOG] } });
    CatalogsAPI.deliver.mockReturnValue(
      new Promise(resolve => {
        resolveDelivery = resolve;
      })
    );

    const wrapper = mountPicker();
    await flushPromises();
    await openFirstCatalog(wrapper);

    const sendButton = buttonWithText(wrapper, 'CATALOG_PICKER.SEND');
    await sendButton.trigger('click');
    await sendButton.trigger('click');

    expect(CatalogsAPI.deliver).toHaveBeenCalledTimes(1);

    resolveDelivery({
      data: { payload: { message_id: 99, message: deliveredMessage } },
    });
    await flushPromises();
  });

  it('keeps the attempt key when the catalog changed and refreshes the version', async () => {
    CatalogsAPI.get.mockResolvedValue({ data: { payload: [CATALOG] } });
    CatalogsAPI.show.mockResolvedValue({
      data: { payload: { ...CATALOG, file_version: 'blob-2' } },
    });
    CatalogsAPI.deliver
      .mockRejectedValueOnce({
        response: { data: { error: 'catalog_changed' } },
      })
      .mockResolvedValueOnce({
        data: { payload: { message_id: 99, message: deliveredMessage } },
      });

    const wrapper = mountPicker();
    await flushPromises();
    await openFirstCatalog(wrapper);
    await clickSend(wrapper);
    await flushPromises();

    expect(wrapper.text()).toContain('CATALOG_PICKER.SEND_ERROR.CHANGED');
    const firstAttempt = CatalogsAPI.deliver.mock.calls[0][0];
    expect(firstAttempt.fileVersion).toBe('blob-1');

    await clickSend(wrapper);
    await flushPromises();

    const secondAttempt = CatalogsAPI.deliver.mock.calls[1][0];
    expect(secondAttempt.attemptKey).toBe(firstAttempt.attemptKey);
    expect(secondAttempt.fileVersion).toBe('blob-2');
  });

  it('marks an archived catalog and blocks sending', async () => {
    CatalogsAPI.get.mockResolvedValue({ data: { payload: [CATALOG] } });
    CatalogsAPI.show.mockResolvedValue({
      data: { payload: { ...CATALOG, archived: true } },
    });
    CatalogsAPI.deliver.mockRejectedValueOnce({
      response: { data: { error: 'catalog_archived' } },
    });

    const wrapper = mountPicker();
    await flushPromises();
    await openFirstCatalog(wrapper);
    await clickSend(wrapper);
    await flushPromises();

    expect(wrapper.text()).toContain('CATALOG_PICKER.SEND_ERROR.ARCHIVED');
    expect(
      buttonWithText(wrapper, 'CATALOG_PICKER.SEND').attributes('disabled')
    ).toBeDefined();
  });

  it('does not emit a sent message when the response has no message', async () => {
    CatalogsAPI.get.mockResolvedValue({ data: { payload: [CATALOG] } });
    CatalogsAPI.deliver.mockResolvedValue({ data: { payload: {} } });

    const wrapper = mountPicker();
    await flushPromises();
    await openFirstCatalog(wrapper);
    await clickSend(wrapper);
    await flushPromises();

    expect(wrapper.emitted('sent')).toBeUndefined();
    expect(wrapper.text()).toContain('CATALOG_PICKER.SEND_ERROR.FAILED');
  });

  it('unlocks the modal and preserves the attempt key on timeout without auto-retrying', async () => {
    CatalogsAPI.get.mockResolvedValue({ data: { payload: [CATALOG] } });
    CatalogsAPI.deliver
      .mockRejectedValueOnce({ code: 'ECONNABORTED', message: 'timeout' })
      .mockResolvedValueOnce({
        data: { payload: { message_id: 99, message: deliveredMessage } },
      });

    const wrapper = mountPicker();
    await flushPromises();
    await openFirstCatalog(wrapper);
    await clickSend(wrapper);
    await flushPromises();

    expect(CatalogsAPI.deliver).toHaveBeenCalledTimes(1);
    expect(wrapper.text()).toContain('CATALOG_PICKER.SEND_ERROR.FAILED');
    expect(
      buttonWithText(wrapper, 'CATALOG_PICKER.BACK').attributes('disabled')
    ).toBeUndefined();
    expect(wrapper.findComponent(DialogStub).props('disableClose')).toBe(false);

    await clickSend(wrapper);
    await flushPromises();

    expect(CatalogsAPI.deliver.mock.calls[1][0].attemptKey).toBe(
      CatalogsAPI.deliver.mock.calls[0][0].attemptKey
    );
    expect(wrapper.emitted('sent')[0]).toEqual([deliveredMessage]);
  });
});
