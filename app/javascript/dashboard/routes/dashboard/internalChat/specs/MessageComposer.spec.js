import { describe, it, expect } from 'vitest';
import { mount } from '@vue/test-utils';
import { createI18n } from 'vue-i18n';
import MessageComposer from '../MessageComposer.vue';
import enInternalChat from 'dashboard/i18n/locale/en/internalChat.json';
import ptBrInternalChat from 'dashboard/i18n/locale/pt_BR/internalChat.json';

const mountComposer = locale => {
  const i18n = createI18n({
    legacy: false,
    locale,
    messages: {
      en: enInternalChat,
      pt_BR: ptBrInternalChat,
    },
  });

  return mount(MessageComposer, {
    props: {
      channelId: 1,
      agents: [{ id: 1, name: 'Vinicius' }],
    },
    global: {
      plugins: [i18n],
      stubs: {
        Icon: true,
        PollCreatorModal: true,
      },
    },
  });
};

describe('MessageComposer.vue', () => {
  it('renders textarea placeholder with escaped @ in pt_BR without vue-i18n linked syntax errors', () => {
    const wrapper = mountComposer('pt_BR');
    const textarea = wrapper.find('textarea');

    expect(textarea.exists()).toBe(true);
    expect(textarea.attributes('placeholder')).toContain('@');
  });

  it('renders textarea placeholder with escaped @ in en without vue-i18n linked syntax errors', () => {
    const wrapper = mountComposer('en');
    const textarea = wrapper.find('textarea');

    expect(textarea.exists()).toBe(true);
    expect(textarea.attributes('placeholder')).toContain('@');
  });
});
