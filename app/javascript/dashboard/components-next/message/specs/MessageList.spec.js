import { flushPromises, mount } from '@vue/test-utils';
import { defineComponent, h, nextTick } from 'vue';
import VueDOMPurifyHTML from 'vue-dompurify-html';
import { domPurifyConfig } from 'shared/helpers/HTMLSanitizer';
import { createStore } from 'vuex';
import { withFullI18n } from 'test-i18n';
import { routeLocationKey } from 'vue-router';
import MessagesView from 'dashboard/components/widgets/conversation/MessagesView.vue';
import { createPendingMessage } from 'dashboard/helper/commons';
import conversations from 'dashboard/store/modules/conversations';
import actions from 'dashboard/store/modules/conversations/actions';
import MessageList from '../MessageList.vue';
import Message from '../Message.vue';
import MessageError from '../MessageError.vue';
import MessageStatus from '../MessageStatus.vue';

withFullI18n('pt_BR');

const NOW = Math.floor(Date.now() / 1000);
const CONVERSATION_ID = 71;

const mountConversation = (
  message,
  stubs = {},
  chat = {},
  extraGetters = {}
) => {
  const currentChat = {
    id: CONVERSATION_ID,
    inbox_id: 2,
    messages: [message],
    ...chat,
  };
  const store = createStore({
    getters: {
      getSelectedChat: () => currentChat,
      getSelectedChatAttachments: () => [],
      'inboxes/getInbox': () => () => ({ channel_type: 'Channel::Api' }),
      'inboxes/getInboxById': () => () => ({ channel_type: 'Channel::Api' }),
      'globalConfig/get': () => ({}),
      'globalConfig/isOnChatwootCloud': () => false,
      getAutoTranslate: () => ({}),
      getMessageTranslationState: () => () => ({}),
      'conversationMetadata/getConversationMetadata': () => id =>
        id === currentChat.id
          ? {
              ryze_audio_transcription_enabled:
                currentChat.ryze_audio_transcription_enabled === true,
            }
          : {},
      ...extraGetters,
    },
    actions: {
      sendMessageWithData: actions.sendMessageWithData,
      updateMessage: vi.fn(),
    },
    mutations: {
      ADD_MESSAGE: () => {},
      ADD_CONVERSATION_ATTACHMENTS: () => {},
    },
  });

  return mount(MessageList, {
    props: { messages: currentChat.messages, currentUserId: 1 },
    attrs: {
      onRetry: id =>
        MessagesView.methods.handleMessageRetry.call(
          { currentChat, $store: store },
          id
        ),
    },
    global: {
      plugins: [store, [VueDOMPurifyHTML, domPurifyConfig]],
      provide: { [routeLocationKey]: { query: {} } },
      stubs: {
        Avatar: true,
        AudioBubble: true,
        TextBubble: true,
        ContextMenu: true,
        ...stubs,
      },
    },
  });
};

describe('conversation messages', () => {
  const axios = vi.fn();
  axios.post = vi.fn();
  axios.get = vi.fn();

  beforeEach(() => {
    vi.stubGlobal('axios', axios);
    const response = { data: { id: 100, conversation_id: CONVERSATION_ID } };
    axios.mockResolvedValue(response);
    axios.post.mockResolvedValue(response);
  });

  it('shows one transcript panel per MP3 attachment when the conversation capability is enabled', async () => {
    axios.get.mockResolvedValue({
      data: {
        transcriptions: [
          { attachment_id: 501, status: 'completed', text: 'First transcript' },
          {
            attachment_id: 502,
            status: 'completed',
            text: 'Second transcript',
          },
        ],
      },
    });
    const message = {
      id: 100,
      status: 'sent',
      message_type: 0,
      content: null,
      conversation_id: CONVERSATION_ID,
      created_at: NOW,
      attachments: [501, 502].map(id => ({
        id,
        file_type: 'audio',
        extension: 'mp3',
        data_url: `https://example.test/${id}.mp3`,
      })),
    };
    const wrapper = mountConversation(
      message,
      { AudioBubble: false, TextBubble: false },
      { ryze_audio_transcription_enabled: true }
    );

    await flushPromises();

    expect(axios.get).toHaveBeenCalledTimes(1);
    expect(axios.get.mock.calls[0][0]).toContain(
      `/conversations/${CONVERSATION_ID}/audio_transcriptions`
    );
    expect(axios.get.mock.calls[0][1].params).toEqual({
      attachment_ids: ['501', '502'],
    });
    expect(wrapper.text()).toContain('First transcript');
    expect(wrapper.text()).toContain('Second transcript');
    expect(wrapper.findAll('audio source')).toHaveLength(2);
    wrapper.unmount();
  });

  it('does not request or decorate audio transcripts without the conversation capability', async () => {
    const message = {
      id: 100,
      status: 'sent',
      message_type: 0,
      content: null,
      conversation_id: CONVERSATION_ID,
      created_at: NOW,
      attachments: [
        {
          id: 501,
          file_type: 'audio',
          extension: 'mp3',
          data_url: 'https://example.test/501.mp3',
        },
      ],
    };
    const wrapper = mountConversation(message, { AudioBubble: false });

    await flushPromises();

    expect(axios.get).not.toHaveBeenCalled();
    expect(wrapper.text()).not.toContain('Transcription in progress');
    wrapper.unmount();
  });

  afterEach(() => {
    vi.useRealTimers();
    vi.unstubAllGlobals();
  });

  it('offers retry on a pending historical bubble independently of pagination, including after a failed attempt', async () => {
    const row = {
      id: 100,
      conversation_id: CONVERSATION_ID,
      created_at: NOW,
      status: 'sent',
      message_type: 0,
      content: 'Historical media unavailable',
      historical_import: true,
      historical_media_pending: true,
    };
    const wrapper = mountConversation(row, {}, { ryze_history_enabled: true });
    const dispatch = vi.spyOn(wrapper.vm.$store, 'dispatch');
    const repaired = { ...row, historical_media_pending: false };
    axios.post
      .mockRejectedValueOnce(new Error('Wrong size'))
      .mockResolvedValueOnce({ data: repaired });
    const retry = wrapper.getComponent({ name: 'HistoricalMediaRetry' });
    await retry.get('button').trigger('click');
    await flushPromises();
    await retry.get('button').trigger('click');
    await flushPromises();
    expect(axios.post).toHaveBeenLastCalledWith(
      `/api/v1/conversations/${CONVERSATION_ID}/ryze_history/media/100`,
      {},
      { timeout: expect.any(Number) }
    );
    expect(dispatch).toHaveBeenCalledWith('updateMessage', repaired);
    await wrapper.setProps({ messages: [repaired] });
    expect(
      wrapper.findComponent({ name: 'HistoricalMediaRetry' }).exists()
    ).toBe(false);
  });

  it('renders both confirmed edits on the same sent bubble without waiting for an animation frame', async () => {
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] });
    // Browsers can suspend animation frames for a background tab.
    vi.stubGlobal('requestAnimationFrame', vi.fn());

    const chat = { id: CONVERSATION_ID, inbox_id: 2, messages: [] };
    const store = createStore({
      ...conversations,
      state: {
        selectedChatId: CONVERSATION_ID,
        allConversations: [chat],
        attachments: {},
        autoTranslating: {},
      },
      getters: {
        ...conversations.getters,
        'inboxes/getInbox': () => () => ({ channel_type: 'Channel::Api' }),
        'inboxes/getInboxById': () => () => ({ channel_type: 'Channel::Api' }),
        'globalConfig/get': () => ({}),
        'globalConfig/isOnChatwootCloud': () => false,
        getAutoTranslate: () => ({}),
      },
    });
    const Timeline = defineComponent({
      setup: () => () =>
        h(MessageList, {
          messages: store.getters.getSelectedChat.messages,
          currentUserId: 1,
        }),
    });
    const wrapper = mount(Timeline, {
      global: {
        plugins: [store, [VueDOMPurifyHTML, domPurifyConfig]],
        provide: { [routeLocationKey]: { query: {} } },
        stubs: {
          Avatar: true,
          ContextMenu: true,
          MessageReactions: true,
          Transition: false,
        },
      },
    });

    const pending = createPendingMessage({
      conversationId: CONVERSATION_ID,
      message: 'Test **v1**',
      private: false,
    });
    const sent = {
      id: 101,
      echo_id: pending.id,
      status: 'sent',
      message_type: 1,
      content: pending.content,
      content_attributes: {},
      conversation_id: CONVERSATION_ID,
      created_at: pending.created_at,
      sender: { id: 1, type: 'user' },
      can_edit_content: true,
      can_react: true,
      source_id: 'remote-message-id',
    };
    const firstEdit = {
      ...sent,
      content: 'Test **v2**',
      content_attributes: { edited: true },
      additional_attributes: { ryze_edited_at: '2026-11-26T10:00:00Z' },
    };
    const secondEdit = {
      ...firstEdit,
      content: 'Test **v3**',
      additional_attributes: { ryze_edited_at: '2026-11-26T10:01:00Z' },
    };

    try {
      axios.mockResolvedValueOnce({ data: sent });
      const send = store.dispatch('sendMessageWithData', pending);
      await nextTick();
      expect(wrapper.get('.prose-bubble strong').text()).toBe('v1');
      expect(wrapper.getComponent(MessageStatus).props('status')).toBe(
        'progress'
      );
      await send;
      const bubble = wrapper.get('#message101');
      const visibleVersion = () => bubble.get('.prose-bubble strong').text();
      const versions = [visibleVersion()];
      expect(wrapper.findAll('[data-message-id]')).toHaveLength(1);
      expect(wrapper.getComponent(MessageStatus).props('status')).toBe('sent');

      await store.dispatch('updateMessage', firstEdit);
      expect(bubble.get('time + span').text()).toBe('Editada');
      expect(
        wrapper.getComponent({ name: 'ContextMenu' }).props('message')
      ).toMatchObject({ originalContent: firstEdit.content });
      versions.push(visibleVersion());

      axios.get.mockResolvedValueOnce({ data: { payload: [secondEdit] } });
      const confirmation = store.dispatch('refreshPendingEdit', {
        conversationId: CONVERSATION_ID,
        messageId: sent.id,
        content: secondEdit.content,
        accountUrl: '/api/v1/conversations',
      });
      await nextTick();
      expect(store.getters.getSelectedChat.messages[0].content).toBe(
        firstEdit.content
      );
      versions.push(visibleVersion());
      await vi.advanceTimersByTimeAsync(4000);
      await confirmation;

      expect(store.getters.getSelectedChat.messages[0].content).toBe(
        secondEdit.content
      );
      versions.push(visibleVersion());
      expect(versions).toEqual(['v1', 'v2', 'v2', 'v3']);
      expect(axios.get).toHaveBeenCalledExactlyOnceWith(
        '/api/v1/conversations/71/messages',
        { params: { before: undefined } }
      );
      expect(axios.post).not.toHaveBeenCalled();
      expect(wrapper.get('#message101').element).toBe(bubble.element);
      expect(wrapper.findAll('[data-message-id]')).toHaveLength(1);
    } finally {
      wrapper.unmount();
    }
  });

  it('renders a reaction on the original and leaves an uncorrelated message visible', async () => {
    const original = {
      id: 101,
      status: 'sent',
      message_type: 1,
      sender: { id: 1, type: 'user' },
      content: 'Original message',
      content_attributes: {},
      conversation_id: CONVERSATION_ID,
      created_at: NOW,
      attachments: [],
      ryze_reactions: { incoming: { emoji: '👍', author: 'WhatsApp contact' } },
    };
    const generic = {
      ...original,
      id: 102,
      content: '💬 Reagiu a uma mensagem',
      ryze_reactions: null,
    };
    const wrapper = mountConversation(original);
    await wrapper.setProps({ messages: [original, generic] });

    expect(wrapper.get('#message101 [role="img"]').text()).toBe('👍');
    expect(wrapper.get('#message102').find('[role="img"]').exists()).toBe(
      false
    );

    await wrapper.setProps({
      messages: [{ ...original, ryze_reactions: { incoming: null } }, generic],
    });
    expect(wrapper.get('#message101').find('[role="img"]').exists()).toBe(
      false
    );
    expect(wrapper.find('#message102').exists()).toBe(true);
    wrapper.unmount();
  });

  it.each([
    [{ can_edit_content: true, sender: { id: 1, type: 'user' } }, true],
    [{ can_edit_content: true, sender_id: 1, sender_type: 'User' }, true],
    [{ can_edit_content: true, sender: { id: 2, type: 'user' } }, false],
    [{ can_edit_content: true, sender: { id: 1, type: 'agent_bot' } }, false],
    [{ can_edit_content: false, sender: { id: 1, type: 'user' } }, false],
    [
      {
        can_edit_content: true,
        sender: { id: 1, type: 'user' },
        private: true,
      },
      false,
    ],
    [
      {
        can_edit_content: true,
        sender: { id: 1, type: 'user' },
        content_attributes: { deleted: true },
      },
      false,
    ],
  ])(
    'offers the editor only for own eligible messages %j',
    (message, canEdit) => {
      const wrapper = mountConversation({
        id: 101,
        status: 'sent',
        message_type: 1,
        content: 'Hello',
        content_attributes: {},
        conversation_id: CONVERSATION_ID,
        created_at: NOW,
        attachments: [],
        ...message,
      });

      const menu = wrapper.getComponent({ name: 'ContextMenu' });
      expect(menu.props('enabledOptions').edit).toBe(canEdit);
      const canForward =
        !message.private && !message.content_attributes?.deleted;
      expect(menu.props('enabledOptions').forward).toBe(canForward);
      expect(menu.props('hideButton')).toBe(!canForward);
      wrapper.unmount();
    }
  );

  it('selects up to 30 forwardable messages and clears the selection with Escape', async () => {
    const messages = Array.from({ length: 31 }, (_, index) => ({
      id: 100 + index,
      status: 'sent',
      message_type: 1,
      sender: { id: 1, type: 'user' },
      content: `Message ${index}`,
      content_attributes: {},
      conversation_id: CONVERSATION_ID,
      created_at: NOW + index,
      attachments: [],
    }));
    const dialogStub = {
      name: 'ForwardMessageDialog',
      props: ['conversationId', 'messageId', 'messageIds'],
      template: '<div />',
    };
    const wrapper = mountConversation(
      messages[0],
      { ForwardMessageDialog: dialogStub },
      { messages }
    );
    wrapper.getComponent({ name: 'ContextMenu' }).vm.$emit('selectMessages');
    await nextTick();
    expect(wrapper.findAll('input[type=checkbox]')).toHaveLength(31);
    const boxes = wrapper.findAll('input[type=checkbox]');
    await Promise.all(boxes.slice(1, 30).map(box => box.trigger('change')));
    expect(wrapper.text()).toContain('30/30 mensagens selecionadas');
    expect(wrapper.findAll('input[type=checkbox]')[30].element.disabled).toBe(
      true
    );
    const forwardButton = wrapper
      .findAll('button')
      .find(button => button.text() === 'Encaminhar');
    await forwardButton.trigger('click');
    const dialog = wrapper.getComponent({ name: 'ForwardMessageDialog' });
    expect(dialog.props('conversationId')).toBe(CONVERSATION_ID);
    expect(dialog.props('messageIds')).toHaveLength(30);
    await wrapper.get('ul').trigger('keydown', { key: 'Escape' });
    expect(wrapper.findAll('input[type=checkbox]')).toHaveLength(31);

    wrapper.getComponent({ name: 'ForwardMessageDialog' }).vm.$emit('complete');
    await nextTick();
    expect(wrapper.findAll('input[type=checkbox]')).toHaveLength(0);
    expect(wrapper.text()).not.toContain('mensagens selecionadas');
    wrapper.unmount();
  });

  it.each([
    ['private', { private: true }],
    ['deleted', { content_attributes: { deleted: true } }],
    ['failed', { status: 'failed' }],
    ['progress', { status: 'progress' }],
    ['pending Ryze delivery', { ryze_delivery_pending: true }],
    ['non-text content', { content_type: 'sticker' }],
    [
      'with an unsupported attachment',
      { attachments: [{ id: 1, file_type: 'location' }] },
    ],
    ['with empty text', { content: '   ', attachments: [] }],
  ])(
    'removes the selection when a selected message becomes %s',
    async (_, changes) => {
      const valid = {
        id: 150,
        status: 'sent',
        message_type: 1,
        content: 'Selecionável',
        content_attributes: {},
        conversation_id: CONVERSATION_ID,
        created_at: NOW,
        attachments: [],
      };
      const wrapper = mountConversation(valid, {}, { messages: [valid] });
      wrapper.getComponent({ name: 'ContextMenu' }).vm.$emit('selectMessages');
      await nextTick();
      expect(wrapper.findAll('input[type=checkbox]')).toHaveLength(1);

      await wrapper.setProps({ messages: [{ ...valid, ...changes }] });
      await nextTick();

      expect(wrapper.findAll('input[type=checkbox]')).toHaveLength(0);
      expect(wrapper.text()).not.toContain('mensagens selecionadas');
      wrapper.unmount();
    }
  );

  it('removes the selection when the message inbox stops being an API inbox', async () => {
    const valid = {
      id: 151,
      status: 'sent',
      message_type: 1,
      content: 'Selecionável',
      content_attributes: {},
      conversation_id: CONVERSATION_ID,
      created_at: NOW,
      attachments: [],
    };
    const inboxById = id => ({
      channel_type: id === 3 ? 'Channel::WebWidget' : 'Channel::Api',
    });
    const wrapper = mountConversation(
      valid,
      {},
      { messages: [valid] },
      { 'inboxes/getInbox': () => inboxById }
    );
    wrapper.getComponent({ name: 'ContextMenu' }).vm.$emit('selectMessages');
    await nextTick();
    expect(wrapper.findAll('input[type=checkbox]')).toHaveLength(1);

    await wrapper.setProps({ messages: [{ ...valid, inbox_id: 3 }] });
    await nextTick();

    expect(wrapper.findAll('input[type=checkbox]')).toHaveLength(0);
    expect(wrapper.text()).not.toContain('mensagens selecionadas');
    wrapper.unmount();
  });

  it('keeps the delete menu available on pilot messages after editing expires', async () => {
    const message = {
      id: 101,
      status: 'sent',
      message_type: 1,
      sender: { id: 1, type: 'user' },
      content: 'Old team text',
      content_attributes: {},
      conversation_id: CONVERSATION_ID,
      created_at: NOW - 3600,
      attachments: [],
    };
    const wrapper = mountConversation(message);
    const menu = wrapper.getComponent({ name: 'ContextMenu' });
    expect(menu.props('enabledOptions').ryzeDeleteScopes).toBe(false);
    await wrapper.setProps({
      messages: [{ ...message, ryze_delete_scopes: true }],
    });
    expect(menu.props('enabledOptions')).toMatchObject({
      ryzeDeleteScopes: true,
      edit: false,
      delete: true,
    });
    expect(menu.props('hideButton')).toBe(false);
    expect(menu.props('message').createdAt).toBe(message.created_at);
    wrapper.unmount();
  });

  it('keeps the action trigger in the bubble gutter when a sent message becomes editable', async () => {
    const message = {
      id: 101,
      status: 'sent',
      message_type: 1,
      sender: { id: 1, type: 'user' },
      content: 'Team text',
      content_attributes: {},
      conversation_id: CONVERSATION_ID,
      created_at: NOW,
      attachments: [],
    };
    const wrapper = mountConversation(message);
    const menu = wrapper.getComponent({ name: 'ContextMenu' });
    expect(menu.props('enabledOptions').forward).toBe(true);
    expect(menu.props('hideButton')).toBe(false);

    await wrapper.setProps({
      messages: [{ ...message, can_edit_content: true }],
    });

    expect(menu.props('hideButton')).toBe(false);
    const gutter = menu.element.parentElement;
    const avatar = wrapper.getComponent({ name: 'Avatar' });
    expect(gutter.parentElement).toBe(avatar.element.closest('.grid'));
    expect([...gutter.classList]).toEqual(
      expect.arrayContaining(['[grid-area:bubble]', 'justify-self-start'])
    );
    wrapper.unmount();
  });

  it('shows sending until Ryze confirms delivery to the channel', async () => {
    const pending = {
      id: 101,
      status: 'sent',
      message_type: 1,
      content: 'Team text',
      content_attributes: {},
      ryze_delete_scopes: true,
      ryze_delivery_pending: true,
      conversation_id: CONVERSATION_ID,
      created_at: NOW,
      attachments: [],
    };
    const wrapper = mountConversation(pending, { TextBubble: false });
    const menu = wrapper.getComponent({ name: 'ContextMenu' });
    expect(menu.props('enabledOptions').delete).toBe(false);
    expect(wrapper.getComponent(MessageStatus).props('status')).toBe(
      'progress'
    );

    await wrapper.setProps({
      messages: [
        { ...pending, ryze_delivery_pending: false, source_id: 'verified-id' },
      ],
    });
    expect(wrapper.getComponent(MessageStatus).props('status')).toBe('sent');
    expect(menu.props('enabledOptions').delete).toBe(true);
    wrapper.unmount();
  });

  it('explains uncertain Ryze delivery without offering a duplicate send', () => {
    const wrapper = mountConversation({
      id: 101,
      status: 'failed',
      message_type: 1,
      content: 'Team text with an uncertain outcome',
      content_attributes: { external_error: 'ryze_delivery_unknown' },
      conversation_id: CONVERSATION_ID,
      created_at: NOW,
      attachments: [],
    });

    const error = wrapper.getComponent(MessageError);
    expect(error.text()).toContain('Entrega sem confirmação');
    expect(error.find('button').exists()).toBe(false);
    wrapper.unmount();
  });

  it('shows Brazilian 24-hour time on the message itself', async () => {
    const wrapper = mountConversation(
      {
        id: 101,
        status: 'sent',
        message_type: 0,
        content: 'Hello',
        content_attributes: {},
        conversation_id: CONVERSATION_ID,
        created_at: new Date(2021, 10, 25, 23, 9).getTime() / 1000,
        attachments: [],
      },
      { TextBubble: false }
    );
    const { $i18n } = wrapper.vm;
    const previousLocale = $i18n.locale;
    try {
      $i18n.locale = 'pt_BR';
      await wrapper.vm.$nextTick();
      expect(wrapper.get('time').text()).toMatch(/25 de nov.*2021.*23:09/);
    } finally {
      $i18n.locale = previousLocale;
      wrapper.unmount();
    }
  });

  it.each([
    {
      name: 'an uncaptioned microphone recording',
      voiceFields: { isVoiceMessage: true },
      files: [new File(['audio'], 'recording.ogg', { type: 'audio/ogg' })],
      isPrivate: false,
      caption: null,
      voiceFlag: 'true',
      voiceIndices: [],
    },
    {
      name: 'a private mixed upload with signed file IDs',
      voiceFields: { voiceMessageAttachmentIndices: [1] },
      files: ['signed-uploaded.ogg', 'signed-recording.ogg'],
      isPrivate: true,
      caption: 'Two audio messages',
      voiceFlag: null,
      voiceIndices: ['1'],
    },
  ])(
    'resends $name after a local upload failure',
    async ({
      voiceFields,
      files,
      isPrivate,
      caption,
      voiceFlag,
      voiceIndices,
    }) => {
      const original = {
        ...createPendingMessage({
          conversationId: CONVERSATION_ID,
          message: caption,
          files,
          private: isPrivate,
          contentAttributes: { in_reply_to: 15 },
          ...voiceFields,
        }),
        status: 'failed',
      };
      const wrapper = mountConversation(original);

      await wrapper.getComponent(MessageError).get('button').trigger('click');
      await flushPromises();

      expect(axios).toHaveBeenCalledTimes(1);
      expect(axios.post).not.toHaveBeenCalled();
      const [{ url, data }] = axios.mock.calls[0];
      expect(url).toBe('/api/v1/conversations/71/messages');
      expect(data.getAll('attachments[]')).toEqual(files);
      expect(data.get('content')).toBe(caption);
      expect(data.get('content_attributes')).toBe('{"in_reply_to":15}');
      expect(data.get('private')).toBe(String(isPrivate));
      expect(data.get('is_voice_message')).toBe(voiceFlag);
      expect(data.getAll('voice_message_attachment_indices[]')).toEqual(
        voiceIndices
      );
      wrapper.unmount();
    }
  );

  it('retries an existing provider failure by its persisted message ID', async () => {
    const wrapper = mountConversation({
      id: 100,
      status: 'failed',
      message_type: 1,
      content: null,
      content_attributes: { external_error: 'delivery failed' },
      conversation_id: CONVERSATION_ID,
      created_at: NOW,
      attachments: [{ file_type: 'audio' }],
    });

    await wrapper.getComponent(MessageError).get('button').trigger('click');
    await flushPromises();

    expect(axios).not.toHaveBeenCalled();
    expect(axios.post).toHaveBeenCalledExactlyOnceWith(
      '/api/v1/conversations/71/messages/100/retry'
    );
    wrapper.unmount();
  });

  it('keeps the incoming message visible and labels its timestamp after customer deletion', async () => {
    const incoming = {
      id: 101,
      status: 'sent',
      message_type: 0,
      content: 'Edited incoming message',
      content_attributes: { edited: true },
      conversation_id: CONVERSATION_ID,
      created_at: NOW,
      attachments: [],
    };
    const wrapper = mountConversation(incoming, { TextBubble: false });
    const bubble = wrapper.getComponent(Message);
    const initialTime = bubble.get('time').text();

    expect(bubble.get('[data-bubble-name="text"]').classes()).toContain(
      'bg-n-slate-4'
    );
    expect(bubble.text()).not.toContain('Mensagem deletada pelo cliente');

    const revoked = {
      ...incoming,
      content_attributes: {
        edited: true,
        deleted: true,
        deleted_by_customer: true,
      },
    };
    await wrapper.setProps({
      messages: [revoked, { ...incoming, id: 102, content: 'Next message' }],
    });

    const updatedBubble = wrapper.getComponent(Message);
    expect(updatedBubble.vm.$.uid).toBe(bubble.vm.$.uid);
    expect(updatedBubble.text()).toContain(incoming.content);
    expect(updatedBubble.get('time').text()).toBe(initialTime);
    expect(updatedBubble.get('time + span').text()).toBe(
      'Mensagem deletada pelo cliente'
    );
    expect(updatedBubble.get('[data-bubble-name="text"]').classes()).toContain(
      'bg-n-slate-3'
    );
    const notice = updatedBubble.get('time + span');
    expect(notice.classes()).toContain('text-n-ruby-11');
    expect(
      updatedBubble.get('.prose-bubble').element.closest('.opacity-70')
    ).toBeTruthy();
    expect(notice.element.closest('.opacity-70')).toBeNull();
    expect(updatedBubble.text()).not.toContain('Editada');
    wrapper.unmount();

    const reloaded = mountConversation(revoked, { TextBubble: false });
    expect(reloaded.text()).toContain(incoming.content);
    expect(reloaded.get('time').text()).toBe(initialTime);
    expect(reloaded.get('time + span').text()).toBe(
      'Mensagem deletada pelo cliente'
    );
    reloaded.unmount();
  });

  it('does not attribute an outgoing message deletion to the customer', () => {
    const wrapper = mountConversation(
      {
        id: 101,
        status: 'sent',
        message_type: 1,
        content: 'Outgoing message',
        content_attributes: { deleted_by_customer: true },
        conversation_id: CONVERSATION_ID,
        created_at: NOW,
        attachments: [],
      },
      { TextBubble: false }
    );

    expect(wrapper.text()).not.toContain('Mensagem deletada pelo cliente');
    wrapper.unmount();
  });

  it('updates the same message bubble when the inbox marks it edited', async () => {
    const wrapper = mountConversation(
      {
        id: 101,
        status: 'sent',
        message_type: 0,
        content: 'Incoming message',
        content_attributes: {},
        conversation_id: CONVERSATION_ID,
        created_at: NOW,
        attachments: [],
      },
      { TextBubble: false }
    );
    const messageBubble = wrapper.getComponent(Message);
    const originalBubbleInstance = messageBubble.vm.$.uid;

    expect(messageBubble.props().content).toBe('Incoming message');
    expect(wrapper.text()).not.toContain('Editada');

    await wrapper.setProps({
      messages: [
        {
          id: 101,
          status: 'sent',
          message_type: 0,
          content: 'Edited incoming message',
          content_attributes: { edited: true },
          conversation_id: CONVERSATION_ID,
          created_at: NOW,
          attachments: [],
        },
      ],
    });
    const editedBubble = wrapper.getComponent(Message);

    expect(editedBubble.vm.$.uid).toBe(originalBubbleInstance);
    expect(editedBubble.props().content).toBe('Edited incoming message');
    const editedLabel = editedBubble.get('time + span');
    expect(editedLabel.text()).toBe('Editada');
    expect(editedLabel.classes()).toEqual(
      expect.arrayContaining(['text-n-blue-12', 'dark:text-n-blue-11'])
    );

    await wrapper.setProps({
      messages: [
        {
          id: 101,
          status: 'sent',
          message_type: 0,
          content: 'This message was deleted',
          content_attributes: { edited: true, deleted: true },
          conversation_id: CONVERSATION_ID,
          created_at: NOW,
          attachments: [],
        },
      ],
    });
    const deletedBubble = wrapper.getComponent(Message);

    expect(deletedBubble.vm.$.uid).toBe(originalBubbleInstance);
    expect(deletedBubble.props().content).toBe('This message was deleted');
    expect(wrapper.text()).not.toContain('Editada');
    expect(wrapper.text()).not.toContain('Mensagem deletada pelo cliente');

    wrapper.unmount();
  });

  it('renders transparent StickerBubble for sticker messages and keeps Line markdown stickers on TextBubble', () => {
    vi.stubGlobal(
      'Image',
      class {
        set src(_value) {
          this.onload?.();
        }
      }
    );

    const stickerMessage = {
      id: 201,
      status: 'sent',
      message_type: 0,
      content_type: 'sticker',
      content: null,
      content_attributes: {},
      conversation_id: CONVERSATION_ID,
      created_at: NOW,
      attachments: [
        {
          id: 901,
          file_type: 'image',
          extension: 'webp',
          data_url: 'https://example.test/sticker.webp',
          thumb_url: 'https://example.test/thumb.webp',
        },
      ],
    };

    const stickerWrapper = mountConversation(
      stickerMessage,
      {},
      {},
      { getCurrentRole: () => 'administrator' }
    );

    const bubble = stickerWrapper.get('[data-bubble-name="sticker"]');
    expect(bubble.classes()).toContain('bg-transparent');
    expect(bubble.classes()).not.toContain('bg-n-slate-4');
    expect(bubble.get('img').attributes('src')).toBe(
      'https://example.test/sticker.webp'
    );
    expect(
      stickerWrapper
        .getComponent({ name: 'ContextMenu' })
        .props('enabledOptions').saveSticker
    ).toBe(true);
    expect(
      stickerWrapper.getComponent({ name: 'ContextMenu' }).props('hideButton')
    ).toBe(false);
    stickerWrapper.unmount();

    const lineWrapper = mountConversation(
      {
        ...stickerMessage,
        id: 202,
        content: '![sticker](https://example.test/line.png)',
      },
      { TextBubble: false }
    );
    expect(lineWrapper.find('[data-bubble-name="sticker"]').exists()).toBe(
      false
    );
    expect(lineWrapper.find('[data-bubble-name="text"]').exists()).toBe(true);
    lineWrapper.unmount();
  });

  it('renders Figurinha in replyToPreview when replying to a sticker message', () => {
    const stickerTarget = {
      id: 301,
      status: 'sent',
      message_type: 0,
      content_type: 'sticker',
      content: null,
      content_attributes: {},
      conversation_id: CONVERSATION_ID,
      created_at: NOW - 30,
      attachments: [{ id: 1, file_type: 'image', extension: 'webp' }],
    };
    const reply = {
      id: 302,
      status: 'sent',
      message_type: 1,
      content: 'Adorei!',
      content_attributes: { in_reply_to: 301 },
      conversation_id: CONVERSATION_ID,
      created_at: NOW,
      attachments: [],
    };
    const wrapper = mountConversation(
      reply,
      { TextBubble: false },
      { messages: [stickerTarget, reply] }
    );

    expect(wrapper.find('[data-bubble-name="text"]').text()).toContain(
      'Figurinha'
    );
    wrapper.unmount();
  });

  it('fetches an unloaded quoted historical message using chronological parent cursor instead of synthetic id offsets', async () => {
    const reply = {
      id: 302,
      status: 'sent',
      message_type: 1,
      content: 'Respondendo histórico!',
      content_attributes: { in_reply_to: 900 },
      conversation_id: CONVERSATION_ID,
      created_at: NOW,
      attachments: [],
    };
    axios.get.mockResolvedValueOnce({
      data: {
        payload: [
          {
            id: 900,
            status: 'sent',
            message_type: 0,
            content: 'Mensagem histórica citada',
            content_attributes: {},
            conversation_id: CONVERSATION_ID,
            created_at: NOW - 86400,
            attachments: [],
          },
        ],
      },
    });
    const wrapper = mountConversation(reply, { TextBubble: false });
    await flushPromises();

    expect(axios.get).toHaveBeenCalledExactlyOnceWith(
      `/api/v1/conversations/${CONVERSATION_ID}/messages`,
      { params: { after: 900, before: 302 } }
    );
    expect(wrapper.find('[data-bubble-name="text"]').text()).toContain(
      'Mensagem histórica citada'
    );
    wrapper.unmount();
  });

  it.each([
    [
      'ryze_sticker_too_large',
      'A figurinha excede o limite de tamanho do WhatsApp.',
    ],
    [
      'ryze_image_invalid_sticker',
      'O WhatsApp recusou este arquivo como figurinha inválida.',
    ],
    [
      'ryze_disconnected',
      'A instância do WhatsApp está desconectada. Reconecte e tente novamente.',
    ],
    [
      'ryze_image_download_failed',
      'O WhatsApp não conseguiu baixar a imagem da figurinha.',
    ],
    [
      'ryze_sticker_public_url_unavailable',
      'É necessária uma URL pública HTTPS para enviar esta figurinha.',
    ],
  ])(
    'displays specific Ryze sticker error %s inline with tooltip and retry',
    (externalError, expectedText) => {
      const wrapper = mountConversation({
        id: 401,
        status: 'failed',
        message_type: 1,
        content_type: 'sticker',
        content: null,
        content_attributes: { external_error: externalError },
        conversation_id: CONVERSATION_ID,
        created_at: NOW,
        attachments: [{ id: 1, file_type: 'image', extension: 'webp' }],
      });

      const error = wrapper.getComponent(MessageError);
      expect(error.props('showErrorInline')).toBe(true);
      expect(error.get('span').text()).toBe(expectedText);
      expect(error.find('button').exists()).toBe(true);
      wrapper.unmount();
    }
  );

  it('renders scheduled messages with teal bubble differentiation and Agendada badge', () => {
    const scheduledMessage = {
      id: 501,
      status: 'delivered',
      message_type: 1,
      content: 'teste da mensagem de teste',
      content_attributes: {},
      additional_attributes: { scheduled_message_id: 42 },
      conversation_id: CONVERSATION_ID,
      created_at: NOW,
      sender_id: 1,
      sender: { id: 1, type: 'user', name: 'Agente' },
      attachments: [],
    };
    const regularMessage = {
      id: 502,
      status: 'delivered',
      message_type: 1,
      content: 'mensagem normal',
      content_attributes: {},
      additional_attributes: {},
      conversation_id: CONVERSATION_ID,
      created_at: NOW,
      sender_id: 1,
      sender: { id: 1, type: 'user', name: 'Agente' },
      attachments: [],
    };

    const wrapper = mountConversation(
      scheduledMessage,
      { TextBubble: false },
      { messages: [scheduledMessage, regularMessage] }
    );

    const bubbles = wrapper.findAll('[data-bubble-name="text"]');
    expect(bubbles).toHaveLength(2);

    expect(bubbles[0].classes()).toContain('bg-n-teal-4');
    expect(bubbles[0].classes()).toContain('border-n-teal-6');
    expect(bubbles[0].classes()).not.toContain('bg-n-solid-blue');
    const indicator = bubbles[0].find(
      '[data-test="scheduled-message-indicator"]'
    );
    expect(indicator.exists()).toBe(true);
    expect(indicator.text()).toContain('Agendada');

    expect(bubbles[1].classes()).toContain('bg-n-solid-blue');
    expect(bubbles[1].classes()).not.toContain('bg-n-teal-4');
    expect(
      bubbles[1].find('[data-test="scheduled-message-indicator"]').exists()
    ).toBe(false);
    wrapper.unmount();
  });

  it('keeps error styling on failed scheduled messages while displaying the scheduled badge', () => {
    const failedScheduled = {
      id: 503,
      status: 'failed',
      message_type: 1,
      content: 'mensagem agendada com erro',
      content_attributes: { external_error: 'ryze_delivery_failed' },
      additional_attributes: { scheduled_message_id: 43 },
      conversation_id: CONVERSATION_ID,
      created_at: NOW,
      sender_id: 1,
      sender: { id: 1, type: 'user', name: 'Agente' },
      attachments: [],
    };

    const wrapper = mountConversation(failedScheduled, { TextBubble: false });
    const bubble = wrapper.get('[data-bubble-name="text"]');

    expect(bubble.classes()).toContain('bg-n-ruby-4');
    expect(bubble.classes()).not.toContain('bg-n-teal-4');
    const indicator = bubble.find('[data-test="scheduled-message-indicator"]');
    expect(indicator.exists()).toBe(true);
    expect(indicator.classes()).toContain('bg-n-ruby-5');
    wrapper.unmount();
  });
});
