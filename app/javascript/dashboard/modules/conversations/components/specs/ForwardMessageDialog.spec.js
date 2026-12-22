import { mount, flushPromises } from '@vue/test-utils';
import { withFullI18n } from 'test-i18n';
import ForwardMessageDialog from '../ForwardMessageDialog.vue';

withFullI18n('pt_BR');
vi.mock('dashboard/composables', () => ({ useAlert: vi.fn() }));

const targets = [
  { id: 22, contact_id: 32, name: 'Ana', group: false },
  { id: 23, contact_id: 33, name: 'Ana e amigos', group: true },
];

describe('ForwardMessageDialog', () => {
  let wrapper;
  let api;

  const mountDialog = (props = {}) => {
    wrapper = mount(ForwardMessageDialog, {
      props: { conversationId: 71, messageId: 11, ...props },
      global: {
        stubs: {
          Dialog: {
            name: 'Dialog',
            props: [
              'disableConfirmButton',
              'showConfirmButton',
              'disableClose',
            ],
            template: '<div><slot /></div>',
            methods: {
              open() {},
              close() {
                this.$emit('close');
              },
            },
          },
        },
      },
    });
  };

  beforeEach(() => {
    vi.useFakeTimers();
    api = {
      get: vi.fn().mockResolvedValue({ data: targets }),
      post: vi.fn().mockResolvedValue({ status: 201 }),
    };
    vi.stubGlobal('axios', api);
    mountDialog();
  });

  afterEach(() => {
    wrapper.unmount();
    vi.useRealTimers();
    vi.unstubAllGlobals();
  });

  async function search(name) {
    await wrapper.get('input[type=search]').setValue(name);
    await vi.advanceTimersByTimeAsync(350);
    await flushPromises();
  }

  async function select(index) {
    await wrapper.findAll('input[type=checkbox]')[index].setValue();
  }

  function confirm() {
    wrapper.getComponent({ name: 'Dialog' }).vm.$emit('confirm');
  }

  it.each([0, 1])('confirms only the chosen destination %i', async index => {
    await search('Ana');
    expect(api.get).toHaveBeenCalledWith(
      '/api/v1/conversations/71/messages/11/forward_targets',
      { params: { q: 'Ana' } }
    );
    expect(wrapper.text()).toContain('Ana · Contato #22');
    expect(wrapper.text()).toContain('Ana e amigos · Grupo #23');
    await select(index);
    expect(api.post).not.toHaveBeenCalled();
    expect(wrapper.text()).toContain(
      '1 mensagem(ns) para 1 de 5 destino(s). Cópias serão criadas em ordem cronológica; a entrega não é garantida.'
    );
    confirm();
    await flushPromises();
    expect(api.post).toHaveBeenCalledWith(
      '/api/v1/conversations/71/messages/11/forward',
      {
        conversation_display_id: targets[index].id,
        contact_id: targets[index].contact_id,
      }
    );
    expect(wrapper.emitted('close')).toHaveLength(1);
  });

  it('keeps selection between searches, caps targets and excludes duplicate contacts', async () => {
    const more = [
      ...targets,
      { id: 24, contact_id: 34, name: 'Bruno', group: false },
      { id: 25, contact_id: 35, name: 'Carla', group: false },
      { id: 26, contact_id: 36, name: 'Dora', group: false },
      { id: 27, contact_id: 37, name: 'Eva', group: false },
    ];
    api.get.mockResolvedValue({ data: more });
    await search('An');
    await select(0);
    await select(1);
    await select(2);
    await search('Bruno');
    expect(wrapper.findAll('input[type=checkbox]')).toHaveLength(6);
    expect(wrapper.findAll('input[type=checkbox]')[0].element.checked).toBe(
      true
    );
    await select(3);
    await select(4);
    expect(wrapper.findAll('input[type=checkbox]')[5].element.disabled).toBe(
      true
    );
    expect(wrapper.text()).toContain('1 mensagem(ns) para 5 de 5');
    expect(wrapper.findAll('button[aria-label^="Remover"]')).toHaveLength(5);
  });

  it('removes a selected destination chip without clearing others', async () => {
    await search('Ana');
    await select(0);
    await select(1);
    await wrapper
      .get('button[aria-label^="Remover Ana · Contato"]')
      .trigger('click');
    expect(wrapper.text()).toContain('1 mensagem(ns) para 1 de 5');
    expect(wrapper.get('input[type=checkbox]').element.checked).toBe(false);
  });

  it.each([true, false])(
    'confirms a first conversation (group: %s)',
    async group => {
      api.get.mockResolvedValueOnce({
        data: [{ name: 'Ana', contact_id: 32, contact_inbox_id: 41, group }],
      });
      await search('Ana');
      expect(wrapper.text()).toContain(group ? 'Grupo #32' : 'Contato #32');
      expect(wrapper.text()).toContain('Iniciar conversa');
      await select(0);
      confirm();
      await flushPromises();
      expect(api.post).toHaveBeenCalledWith(
        '/api/v1/conversations/71/messages/11/forward',
        { contact_id: 32, contact_inbox_id: 41 }
      );
    }
  );

  it('keeps selected targets after failed or empty searches and does not submit during search failure', async () => {
    await search('Ana');
    await select(0);
    api.get.mockRejectedValueOnce(new Error());
    await search('Outro');
    expect(wrapper.text()).toContain('Não foi possível buscar');
    expect(wrapper.text()).toContain('1 mensagem(ns) para 1 de 5');
    api.get.mockResolvedValueOnce({ data: [] });
    await search('Outra');
    expect(wrapper.text()).toContain('Nenhuma conversa encontrada');
    expect(wrapper.text()).toContain('1 mensagem(ns) para 1 de 5');
    expect(api.post).not.toHaveBeenCalled();
  });

  it('prevents duplicate submissions and keeps selection for a retry', async () => {
    await search('Ana');
    await select(0);
    api.post.mockRejectedValueOnce(new Error());
    const dialog = wrapper.getComponent({ name: 'Dialog' });
    dialog.vm.$emit('confirm');
    dialog.vm.$emit('confirm');
    await flushPromises();
    expect(api.post).toHaveBeenCalledTimes(1);
    expect(wrapper.emitted('close')).toBeUndefined();
    expect(wrapper.text()).toContain('Não foi possível confirmar');
    expect(wrapper.text()).toContain('1 mensagem(ns) para 1 de 5');
  });

  it('submits ordered IDs once and reports partial acceptance per recipient', async () => {
    wrapper.unmount();
    mountDialog({ messageIds: [12, 11, 12] });
    api.post.mockResolvedValueOnce({
      data: {
        results: [
          { contact_id: 32, accepted: 2 },
          { contact_id: 33, accepted: 1 },
        ],
      },
    });
    await search('Ana');
    await select(0);
    await select(1);
    expect(api.post).not.toHaveBeenCalled();
    confirm();
    await flushPromises();
    expect(api.post).toHaveBeenCalledTimes(1);
    expect(api.post).toHaveBeenCalledWith(
      '/api/v1/conversations/71/messages/forward_batch',
      {
        message_ids: [12, 11, 12],
        targets: [
          { conversation_display_id: 22, contact_id: 32 },
          { conversation_display_id: 23, contact_id: 33 },
        ],
      }
    );
    expect(wrapper.text()).toContain('2/3 aceitas para envio');
    expect(wrapper.text()).toContain('1/3 aceitas para envio');
    expect(wrapper.text()).toContain(
      'Aceite para envio não confirma a entrega.'
    );
    const dialog = wrapper.getComponent({ name: 'Dialog' });
    expect(dialog.props('disableConfirmButton')).toBe(true);
    expect(dialog.props('showConfirmButton')).toBe(false);
    dialog.vm.close();
    await flushPromises();
    expect(wrapper.emitted('complete')).toHaveLength(1);
    expect(wrapper.emitted('close')).toHaveLength(1);
  });

  it('shows an unknown receipt without closing when a single forward has uncertain acceptance', async () => {
    api.post.mockResolvedValueOnce({
      status: 202,
      data: { contact_id: 32, accepted: null },
    });
    await search('Ana');
    await select(0);
    confirm();
    await flushPromises();

    expect(wrapper.text()).toContain(
      'Aceite não confirmado. Confira a conversa de destino antes de enviar novamente'
    );
    expect(wrapper.text()).not.toContain('Mensagem na fila de envio.');
    expect(wrapper.emitted('close')).toBeUndefined();
    expect(
      wrapper.getComponent({ name: 'Dialog' }).props('showConfirmButton')
    ).toBe(false);
  });

  it('marks a null batch acceptance as unknown', async () => {
    wrapper.unmount();
    mountDialog({ messageIds: [11, 12] });
    api.post.mockResolvedValueOnce({
      data: { results: [{ contact_id: 32, accepted: null }] },
    });
    await search('Ana');
    await select(0);
    confirm();
    await flushPromises();

    expect(wrapper.text()).toContain(
      'Aceite não confirmado. Confira a conversa de destino antes de enviar novamente'
    );
    expect(wrapper.html()).toContain('text-n-slate-11');
  });

  it('marks missing or malformed acceptance as unknown and zero separately', async () => {
    wrapper.unmount();
    mountDialog({ messageIds: [11, 12] });
    api.post.mockResolvedValueOnce({
      data: {
        results: [
          { contact_id: 32, accepted: 2 },
          { contact_id: 33, accepted: 99 },
          { contact_id: 34, accepted: 0 },
        ],
      },
    });
    const selection = [
      ...targets,
      { id: 24, contact_id: 34, name: 'Bruno', group: false },
      { id: 25, contact_id: 35, name: 'Carla', group: false },
    ];
    api.get.mockResolvedValueOnce({ data: selection });
    await search('Ana');
    await select(0);
    await select(1);
    await select(2);
    await select(3);
    expect(wrapper.text()).toContain('2 mensagem(ns) para 4 de 5');
    confirm();
    await flushPromises();
    expect(wrapper.text()).toContain('2/2 aceitas para envio');
    expect(wrapper.text()).toContain('0/2 aceitas para envio');
    expect(
      wrapper.html().match(/Aceite não confirmado\. Confira/g)
    ).toHaveLength(2);
    expect(wrapper.html()).toContain('text-n-ruby-11');
    expect(wrapper.html()).not.toContain('text-n-amber-11');
  });
});
