import { flushPromises, mount } from '@vue/test-utils';
import { useAlert } from 'dashboard/composables';
import CatalogsAPI from 'dashboard/api/catalogs';
import CatalogFormDialog from '../CatalogFormDialog.vue';
import { MAX_PDF_BYTES } from '../helpers';

vi.mock('dashboard/api/catalogs', () => ({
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

const mountDialog = (catalog = null) =>
  mount(CatalogFormDialog, {
    props: { catalog },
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
};

describe('CatalogFormDialog', () => {
  beforeEach(() => {
    CatalogsAPI.create.mockReset();
    CatalogsAPI.update.mockReset();
    useAlert.mockReset();
  });

  it('validates required title and PDF file on create', async () => {
    const wrapper = mountDialog();

    await wrapper.find('[data-test="confirm"]').trigger('click');

    expect(wrapper.text()).toContain('CATALOGS.FORM.TITLE.REQUIRED');
    expect(wrapper.text()).toContain('CATALOGS.FORM.FILE.REQUIRED');
    expect(CatalogsAPI.create).not.toHaveBeenCalled();
  });

  it('rejects non-PDF files and files larger than 30 MB', async () => {
    const wrapper = mountDialog();

    await attachFile(
      wrapper,
      new File(['hello'], 'image.png', { type: 'image/png' })
    );
    expect(wrapper.text()).toContain('CATALOGS.FORM.FILE.INVALID_TYPE');

    const oversized = new File(['x'], 'big.pdf', { type: 'application/pdf' });
    Object.defineProperty(oversized, 'size', { value: MAX_PDF_BYTES + 1 });
    await attachFile(wrapper, oversized);
    expect(wrapper.text()).toContain('CATALOGS.FORM.FILE.TOO_LARGE');
  });

  it('prefills title from selected PDF and submits FormData with progress', async () => {
    CatalogsAPI.create.mockImplementation(
      async (_formData, onUploadProgress) => {
        onUploadProgress({ loaded: 50, total: 100 });
        return {};
      }
    );

    const wrapper = mountDialog();
    const pdf = new File(['%PDF-1.4'], 'Verao 2026.pdf', {
      type: 'application/pdf',
    });
    await attachFile(wrapper, pdf);

    await wrapper.find('[data-test="confirm"]').trigger('click');
    await flushPromises();

    expect(CatalogsAPI.create).toHaveBeenCalledTimes(1);
    const formData = CatalogsAPI.create.mock.calls[0][0];
    expect(formData.get('catalog[title]')).toBe('Verao 2026');
    expect(formData.get('catalog[file]')).toBe(pdf);
    expect(useAlert).toHaveBeenCalledWith('CATALOGS.ALERTS.SAVED');
    expect(wrapper.emitted('saved')).toHaveLength(1);
  });

  it('updates metadata in edit mode without requiring a new PDF', async () => {
    CatalogsAPI.update.mockResolvedValue({});

    const wrapper = mountDialog({
      id: 7,
      title: 'Catalogo Atual',
      category: 'Passeios',
      validity_description: 'Marco',
      filename: 'Catalogo Atual.pdf',
      file_size: 1024,
    });

    await wrapper.find('input[type="text"]').setValue('Catalogo Editado');
    await wrapper.find('[data-test="confirm"]').trigger('click');
    await flushPromises();

    expect(CatalogsAPI.update).toHaveBeenCalledTimes(1);
    expect(CatalogsAPI.update.mock.calls[0][0]).toBe(7);
    const formData = CatalogsAPI.update.mock.calls[0][1];
    expect(formData.get('catalog[title]')).toBe('Catalogo Editado');
    expect(formData.get('catalog[file]')).toBeNull();
    expect(wrapper.emitted('saved')).toHaveLength(1);
  });

  it('alerts on server failure and unlocks the dialog', async () => {
    CatalogsAPI.create.mockRejectedValue({
      response: { data: { message: 'File must be a PDF' } },
    });

    const wrapper = mountDialog();
    const pdf = new File(['bad'], 'broken.pdf', { type: 'application/pdf' });
    await attachFile(wrapper, pdf);

    await wrapper.find('[data-test="confirm"]').trigger('click');
    await flushPromises();

    expect(useAlert).toHaveBeenCalledWith('File must be a PDF');
    expect(wrapper.emitted('saved')).toBeUndefined();
    expect(wrapper.findComponent(DialogStub).props('disableClose')).toBe(false);
  });
});
