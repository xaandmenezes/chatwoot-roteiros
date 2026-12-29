import { mount } from '@vue/test-utils';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { createStore } from 'vuex';
import { emitter } from 'shared/helpers/mitt';
import { BUS_EVENTS } from 'shared/constants/busEvents';
import Editor from './Editor.vue';

vi.mock('vue-router', () => ({
  useRoute: () => ({ params: { accountId: 1 } }),
  useRouter: () => ({ push: vi.fn() }),
}));

let view = null;

// The component keeps its EditorView in a module local, so subclass it to
// reach the DOM event handlers it registers.
vi.mock('@chatwoot/prosemirror-schema', async importOriginal => {
  const actual = await importOriginal();
  class TrackedEditorView extends actual.EditorView {
    constructor(...args) {
      super(...args);
      view = this;
    }
  }
  return { ...actual, EditorView: TrackedEditorView };
});

// jsdom has no layout, and ProseMirror measures the caret through Range rects.
const zeroRect = { top: 0, bottom: 0, left: 0, right: 0, width: 0, height: 0 };
Range.prototype.getClientRects = () => [zeroRect];
Range.prototype.getBoundingClientRect = () => zeroRect;
Element.prototype.scrollIntoView = () => {};

const createEditorStore = (editorMessageKey = 'enter') =>
  createStore({
    getters: {
      getUISettings: () => ({ editor_message_key: editorMessageKey }),
      getSelectedChat: () => ({}),
      'globalConfig/get': () => ({}),
      'globalConfig/isOnChatwootCloud': () => false,
      'accounts/getAccount': () => () => ({}),
      'accounts/getUIFlags': () => ({}),
      'accounts/isFeatureEnabledonAccount': () => () => false,
      'draftMessages/getReplyEditorMode': () => 'reply',
    },
  });

let wrapper = null;

afterEach(() => {
  wrapper?.unmount();
  wrapper = null;
});

const mountEditor = (props = {}, { editorMessageKey = 'enter' } = {}) => {
  wrapper = mount(Editor, {
    props: { modelValue: 'thanks for reaching ou', ...props },
    global: { plugins: [createEditorStore(editorMessageKey)] },
    attachTo: document.body,
  });
};

// Runs the editor's own keydown handler, without ProseMirror's keymap, so the
// assertion is about what this component does with the event.
const editorKeydown = init => {
  const event = new KeyboardEvent('keydown', {
    key: 'Enter',
    code: 'Enter',
    cancelable: true,
    ...init,
  });
  view.someProp('handleDOMEvents', handlers => handlers.keydown?.(view, event));
  return event;
};

describe('Editor', () => {
  describe('Enter with enter-to-send enabled', () => {
    it('prevents the line break on a normal Enter', () => {
      mountEditor();
      expect(editorKeydown({}).defaultPrevented).toBe(true);
    });

    it('leaves Enter alone while an IME composition is active', () => {
      mountEditor();
      expect(editorKeydown({ isComposing: true }).defaultPrevented).toBe(false);
    });

    it('leaves Enter alone when WebKit reports the composition only through keyCode 229', () => {
      mountEditor();
      expect(editorKeydown({ keyCode: 229 }).defaultPrevented).toBe(false);
    });
  });

  describe('Enter with cmd_enter-to-send enabled', () => {
    it('inserts a compact single line break on first Enter and splits paragraph on double Enter', () => {
      mountEditor(
        { modelValue: 'Reserva #123', channelType: 'Channel::Whatsapp' },
        { editorMessageKey: 'cmd_enter' }
      );
      const endPos = view.state.doc.content.size - 1;
      view.dispatch(
        view.state.tr.setSelection(
          view.state.selection.constructor.near(view.state.doc.resolve(endPos))
        )
      );

      const firstEnter = editorKeydown({});
      expect(firstEnter.defaultPrevented).toBe(true);
      view.dispatch(view.state.tr.insertText('Data: 15/01'));
      expect(wrapper.emitted('update:modelValue')?.at(-1)?.[0]).toBe(
        'Reserva #123\\\nData: 15/01'
      );

      const secondEnter = editorKeydown({});
      expect(secondEnter.defaultPrevented).toBe(true);
      const thirdEnter = editorKeydown({});
      expect(thirdEnter.defaultPrevented).toBe(true);
      view.dispatch(view.state.tr.insertText('Valor: R$ 200'));
      expect(wrapper.emitted('update:modelValue')?.at(-1)?.[0]).toBe(
        'Reserva #123\\\nData: 15/01\n\nValor: R$ 200'
      );
    });
  });

  describe('plain text paste line breaks', () => {
    const viariBudget = [
      '🏠 Orçamento dos passeios:',
      'Nome: Girlsda381',
      '📞 Telefone: +553197882683',
      '',
      '1° - Praia do Espelho Tradicional ADT | R$\u00a0105,00 | Pax: 2',
      '',
      '💳 Cartão em até 6x s/ juros',
      'Preço Total no Cartão: R$\u00a0210,00',
      'Sinal para reserva de vagas (PIX): R$\u00a0105,00',
      'Valor a acertar no dia do 1° passeio: R$\u00a0105,00',
      '',
      '✅ PIX',
      'Preço Total no Pix: R$\u00a0200,00',
      'Sinal para reserva de vagas (PIX): R$\u00a0100,00',
      'Valor a acertar no dia do 1° passeio: R$\u00a0100,00',
    ].join('\n');

    it.each(['Channel::Whatsapp', 'Channel::Api'])(
      'keeps single newlines compact when pasting a copied proposal into %s',
      channelType => {
        mountEditor({ modelValue: '', channelType });
        // jsdom has no ClipboardEvent; pass a bare paste event carrying text/plain.
        const paste = new Event('paste', { bubbles: true, cancelable: true });
        paste.clipboardData = {
          files: [],
          getData: type => (type === 'text/plain' ? viariBudget : ''),
        };
        view.dom.dispatchEvent(paste);

        const emitted = wrapper.emitted('update:modelValue')?.at(-1)?.[0];
        expect(emitted).toBe(
          [
            '🏠 Orçamento dos passeios:\\\nNome: Girlsda381\\\n📞 Telefone: +553197882683',
            '1° - Praia do Espelho Tradicional ADT | R$\u00a0105,00 | Pax: 2',
            '💳 Cartão em até 6x s/ juros\\\nPreço Total no Cartão: R$\u00a0210,00\\\nSinal para reserva de vagas (PIX): R$\u00a0105,00\\\nValor a acertar no dia do 1° passeio: R$\u00a0105,00',
            '✅ PIX\\\nPreço Total no Pix: R$\u00a0200,00\\\nSinal para reserva de vagas (PIX): R$\u00a0100,00\\\nValor a acertar no dia do 1° passeio: R$\u00a0100,00',
          ].join('\n\n')
        );
      }
    );

    it('matches INSERT_INTO_RICH_EDITOR spacing when pasting the same proposal text', () => {
      mountEditor({
        modelValue: '',
        channelType: 'Channel::Api',
        enableInsertEvents: true,
      });
      view.pasteText(viariBudget, new Event('paste'));
      const pastedOutput = wrapper.emitted('update:modelValue')?.at(-1)?.[0];

      wrapper.unmount();
      wrapper = null;

      mountEditor({
        modelValue: '',
        channelType: 'Channel::Api',
        enableInsertEvents: true,
      });
      emitter.emit(BUS_EVENTS.INSERT_INTO_RICH_EDITOR, viariBudget);
      const insertedOutput = wrapper.emitted('update:modelValue')?.at(-1)?.[0];

      expect(pastedOutput).toBe(insertedOutput);
    });
  });
});
