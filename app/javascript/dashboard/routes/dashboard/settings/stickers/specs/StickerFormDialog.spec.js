import { flushPromises, mount } from '@vue/test-utils';
import { useAlert } from 'dashboard/composables';
import StickersAPI from 'dashboard/api/stickers';
import StickerFormDialog from '../StickerFormDialog.vue';
import { MAX_ANIMATED_WEBP_BYTES, MAX_STICKER_BYTES } from '../helpers';

vi.mock('dashboard/api/stickers', () => ({
  default: {
    create: vi.fn(),
    update: vi.fn(),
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
    title: { type: String, default: '' },
    confirmButtonLabel: { type: String, default: '' },
    disableConfirmButton: { type: Boolean, default: false },
    disableClose: { type: Boolean, default: false },
    isLoading: { type: Boolean, default: false },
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
      <h3 data-test="dialog-title">{{ title }}</h3>
      <slot />
      <button type="button" data-test="confirm" @click="$emit('confirm')">
        {{ confirmButtonLabel }}
      </button>
    </section>
  `,
};

const buildWebpFile = ({
  name = 'sticker.webp',
  animated = false,
  width = 512,
  height = 512,
  size = 1024,
} = {}) => {
  const bytes = new Uint8Array(30);
  bytes.set([0x52, 0x49, 0x46, 0x46], 0);
  bytes.set([0x57, 0x45, 0x42, 0x50], 8);
  bytes.set([0x56, 0x50, 0x38, 0x58], 12); // VP8X
  bytes[20] = animated ? 0x02 : 0x00;
  const w = width - 1;
  const h = height - 1;
  bytes[24] = w % 256;
  bytes[25] = Math.floor(w / 256) % 256;
  bytes[26] = Math.floor(w / 65536) % 256;
  bytes[27] = h % 256;
  bytes[28] = Math.floor(h / 256) % 256;
  bytes[29] = Math.floor(h / 65536) % 256;

  const file = new File([bytes], name, { type: 'image/webp' });
  Object.defineProperty(file, 'size', { value: size });
  file.slice = () => ({ arrayBuffer: async () => bytes.buffer });
  file.arrayBuffer = async () => bytes.buffer;
  return file;
};

const mountDialog = (sticker = null) =>
  mount(StickerFormDialog, {
    props: { sticker },
    global: {
      stubs: { Dialog: DialogStub, Icon: true },
      mocks: { $t: key => key },
    },
  });

const attachFile = async (wrapper, file) => {
  const input = wrapper.find('input[type="file"]');
  Object.defineProperty(input.element, 'files', {
    configurable: true,
    value: [file],
  });
  await input.trigger('change');
  await flushPromises();
};

describe('StickerFormDialog', () => {
  const originalCreateObjectURL = globalThis.URL?.createObjectURL;
  const originalRevokeObjectURL = globalThis.URL?.revokeObjectURL;

  beforeEach(() => {
    StickersAPI.create.mockReset();
    StickersAPI.update.mockReset();
    useAlert.mockReset();
    if (globalThis.URL) {
      globalThis.URL.createObjectURL = vi.fn(() => 'blob:sticker-preview');
      globalThis.URL.revokeObjectURL = vi.fn();
    }
  });

  afterEach(() => {
    if (globalThis.URL) {
      globalThis.URL.createObjectURL = originalCreateObjectURL;
      globalThis.URL.revokeObjectURL = originalRevokeObjectURL;
    }
  });

  it('validates required title and image file on create', async () => {
    const wrapper = mountDialog();

    await wrapper.find('[data-test="confirm"]').trigger('click');
    await flushPromises();

    expect(wrapper.text()).toContain('STICKERS.FORM.TITLE.REQUIRED');
    expect(wrapper.text()).toContain('STICKERS.FORM.FILE.REQUIRED');
    expect(StickersAPI.create).not.toHaveBeenCalled();
  });

  it('rejects unsupported file types, oversized images, and invalid animated WebP files', async () => {
    const wrapper = mountDialog();

    await attachFile(
      wrapper,
      new File(['hello'], 'doc.pdf', { type: 'application/pdf' })
    );
    expect(wrapper.text()).toContain('STICKERS.FORM.FILE.INVALID_TYPE');

    const oversized = new File(['x'], 'big.png', { type: 'image/png' });
    Object.defineProperty(oversized, 'size', { value: MAX_STICKER_BYTES + 1 });
    await attachFile(wrapper, oversized);
    expect(wrapper.text()).toContain('STICKERS.FORM.FILE.TOO_LARGE');

    await attachFile(
      wrapper,
      buildWebpFile({ animated: true, width: 256, height: 256, size: 1024 })
    );
    expect(wrapper.text()).toContain(
      'STICKERS.FORM.FILE.ANIMATED_INVALID_DIMENSIONS'
    );

    await attachFile(
      wrapper,
      buildWebpFile({
        animated: true,
        width: 512,
        height: 512,
        size: MAX_ANIMATED_WEBP_BYTES + 1,
      })
    );
    expect(wrapper.text()).toContain('STICKERS.FORM.FILE.ANIMATED_TOO_LARGE');
  });

  it('renders live preview, prefills title, and submits FormData with pack overrides', async () => {
    StickersAPI.create.mockImplementation(
      async (_formData, onUploadProgress) => {
        onUploadProgress({ loaded: 50, total: 100 });
        return {};
      }
    );

    const wrapper = mountDialog();
    const webp = buildWebpFile({
      name: 'Joia Legal.webp',
      animated: true,
      width: 512,
      height: 512,
      size: 4096,
    });
    await attachFile(wrapper, webp);

    expect(wrapper.find('img').attributes('src')).toBe('blob:sticker-preview');

    const textInputs = wrapper.findAll('input[type="text"]');
    await textInputs[1].setValue('Saudações');
    await textInputs[2].setValue('Pack VIP');
    await textInputs[3].setValue('PSR');

    await wrapper.find('[data-test="confirm"]').trigger('click');
    await flushPromises();

    expect(StickersAPI.create).toHaveBeenCalledTimes(1);
    const formData = StickersAPI.create.mock.calls[0][0];
    expect(formData.get('sticker[title]')).toBe('Joia Legal');
    expect(formData.get('sticker[category]')).toBe('Saudações');
    expect(formData.get('sticker[pack_name]')).toBe('Pack VIP');
    expect(formData.get('sticker[pack_publisher]')).toBe('PSR');
    expect(formData.get('sticker[file]')).toBe(webp);
    expect(useAlert).toHaveBeenCalledWith('STICKERS.ALERTS.SAVED');
    expect(wrapper.emitted('saved')).toHaveLength(1);
  });

  it('updates metadata in edit mode without requiring a new file', async () => {
    StickersAPI.update.mockResolvedValue({});

    const wrapper = mountDialog({
      id: 7,
      title: 'Atual',
      category: 'Geral',
      pack_name: 'Pack A',
      pack_publisher: 'PSR',
      filename: 'Atual.webp',
      file_size: 1024,
      image_url: '/api/v1/accounts/42/stickers/7/download',
    });

    expect(wrapper.find('img').attributes('src')).toBe(
      '/api/v1/accounts/42/stickers/7/download'
    );

    await wrapper.find('input[type="text"]').setValue('Editada');
    await wrapper.find('[data-test="confirm"]').trigger('click');
    await flushPromises();

    expect(StickersAPI.update).toHaveBeenCalledTimes(1);
    expect(StickersAPI.update.mock.calls[0][0]).toBe(7);
    const formData = StickersAPI.update.mock.calls[0][1];
    expect(formData.get('sticker[title]')).toBe('Editada');
    expect(formData.get('sticker[file]')).toBeNull();
    expect(wrapper.emitted('saved')).toHaveLength(1);
  });
});
