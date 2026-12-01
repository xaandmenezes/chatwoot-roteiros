import { flushPromises, mount } from '@vue/test-utils';
import { useAlert } from 'dashboard/composables';
import StickersAPI from 'dashboard/api/stickers';
import SaveStickerDialog from '../SaveStickerDialog.vue';

vi.mock('dashboard/api/stickers', () => ({
  default: {
    saveFromMessage: vi.fn(),
  },
}));

vi.mock('dashboard/composables', () => ({
  useAlert: vi.fn(),
}));

vi.mock('vue-i18n', () => ({
  useI18n: () => ({ t: key => key }),
}));

const DialogStub = {
  name: 'Dialog',
  props: {
    title: String,
    confirmButtonLabel: String,
    disableConfirmButton: Boolean,
    disableClose: Boolean,
    isLoading: Boolean,
  },
  emits: ['confirm', 'close'],
  methods: {
    open() {},
    close() {
      this.$emit('close');
    },
  },
  template: `
    <section>
      <h3>{{ title }}</h3>
      <slot />
      <button type="button" data-test="confirm" @click="$emit('confirm')">
        {{ confirmButtonLabel }}
      </button>
    </section>
  `,
};

const mountDialog = (props = {}) =>
  mount(SaveStickerDialog, {
    props: {
      conversationId: 7,
      messageId: 88,
      imageUrl: 'https://example.test/s.webp',
      ...props,
    },
    global: {
      stubs: { Dialog: DialogStub },
    },
  });

describe('SaveStickerDialog', () => {
  beforeEach(() => {
    StickersAPI.saveFromMessage.mockReset();
    useAlert.mockReset();
  });

  it('requires a title before submitting', async () => {
    const wrapper = mountDialog();

    await wrapper.get('[data-test="confirm"]').trigger('click');

    expect(wrapper.text()).toContain('SAVE_STICKER.FORM.TITLE.REQUIRED');
    expect(StickersAPI.saveFromMessage).not.toHaveBeenCalled();
  });

  it('submits metadata and emits saved on success', async () => {
    const saved = { id: 12, title: 'Oi' };
    StickersAPI.saveFromMessage.mockResolvedValue({ data: { payload: saved } });

    const wrapper = mountDialog();
    const inputs = wrapper.findAll('input');
    await inputs[0].setValue(' Oi ');
    await inputs[1].setValue(' Saudações ');
    await inputs[2].setValue(' Pack PSR ');
    await inputs[3].setValue(' PSR ');

    await wrapper.get('[data-test="confirm"]').trigger('click');
    await flushPromises();

    expect(StickersAPI.saveFromMessage).toHaveBeenCalledWith({
      conversationId: 7,
      messageId: 88,
      title: 'Oi',
      category: 'Saudações',
      packName: 'Pack PSR',
      packPublisher: 'PSR',
    });
    expect(useAlert).toHaveBeenCalledWith('SAVE_STICKER.ALERTS.SAVED');
    expect(wrapper.emitted('saved')[0]).toEqual([saved]);
  });

  it('shows invalid source error banner when message attachment is invalid', async () => {
    StickersAPI.saveFromMessage.mockRejectedValue({
      response: { data: { error: 'sticker_source_invalid' } },
    });

    const wrapper = mountDialog();
    await wrapper.find('input').setValue('Oi');
    await wrapper.get('[data-test="confirm"]').trigger('click');
    await flushPromises();

    expect(wrapper.get('[role="alert"]').text()).toBe(
      'SAVE_STICKER.ERRORS.SOURCE_INVALID'
    );
    expect(wrapper.emitted('saved')).toBeUndefined();
  });
});
