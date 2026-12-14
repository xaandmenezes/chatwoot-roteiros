import { throwErrorMessage } from 'dashboard/store/utils/api';
import ConversationApi from '../../../../api/inbox/conversation';
import MessageApi from '../../../../api/inbox/message';
import mutationTypes from '../../../mutation-types';
import { isNewerRyzeEdit } from '../helpers';

// The Ryze bridge shares an agent's socket token, so that agent's dashboard
// must read a delayed deletion from history instead of relying on the socket.
const DELETION_REFRESH_DELAYS_MS = [4000, 8000, 12000];

const isPersistedMessageId = id => Number.isInteger(id) && id > 0;

const messageTimestamp = message => {
  const value = message?.created_at;
  if (typeof value === 'number' && Number.isFinite(value)) return value;
  const parsed = Date.parse(value);
  return Number.isNaN(parsed) ? null : parsed;
};

const buildMessageRefreshParams = (state, conversationId, originalId) => {
  const messages = state.allConversations?.find(
    chat => Number(chat.id) === Number(conversationId)
  )?.messages;
  const persistedMessages =
    messages?.filter(message => isPersistedMessageId(message?.id)) ?? [];
  const index = persistedMessages.findIndex(
    message => message.id === originalId
  );
  if (index === -1) {
    return { conversationId };
  }

  const currentTimestamp = messageTimestamp(persistedMessages[index]);
  if (currentTimestamp === null) {
    return { conversationId };
  }

  const nextMessage = persistedMessages.slice(index + 1).find(message => {
    const timestamp = messageTimestamp(message);
    return timestamp !== null && timestamp > currentTimestamp;
  });
  if (nextMessage) {
    return { conversationId, after: originalId, before: nextMessage.id };
  }

  const previousMessage = [...persistedMessages.slice(0, index)]
    .reverse()
    .find(message => {
      const timestamp = messageTimestamp(message);
      return timestamp !== null && timestamp < currentTimestamp;
    });
  if (previousMessage) {
    return { conversationId, after: previousMessage.id };
  }

  return { conversationId };
};

export default {
  async refreshPendingEdit(
    { state, dispatch },
    { conversationId, messageId, content, accountUrl }
  ) {
    const originalId = Number(messageId);
    const viewingConversation = () =>
      MessageApi.url === accountUrl &&
      Number(state.selectedChatId) === Number(conversationId);
    const currentMessage = () =>
      state.allConversations
        .find(chat => Number(chat.id) === Number(conversationId))
        ?.messages?.find(message => message.id === originalId);

    const readAfter = async attempt => {
      await new Promise(resolve => {
        setTimeout(resolve, DELETION_REFRESH_DELAYS_MS[attempt]);
      });
      if (!viewingConversation()) return;
      const current = currentMessage();
      if (
        !current ||
        current.content_attributes?.deleted ||
        current.content === content
      )
        return;

      try {
        const { data } = await MessageApi.getPreviousMessages(
          buildMessageRefreshParams(state, conversationId, originalId)
        );
        if (!viewingConversation()) return;
        const confirmed = data.payload.find(
          row => row.id === originalId && row.content === content
        );
        const visible = currentMessage();
        if (confirmed && visible) {
          if (isNewerRyzeEdit(confirmed, visible)) {
            dispatch('updateMessage', confirmed);
          }
          if (confirmed.additional_attributes?.ryze_edited_at) return;
        }
      } catch {
        // Retry a failed history read within the same bounded window.
      }
      if (attempt + 1 < DELETION_REFRESH_DELAYS_MS.length) {
        await readAfter(attempt + 1);
      }
    };
    await readAfter(0);
  },

  async refreshPendingDeletion(
    { state, dispatch },
    { conversationId, messageId }
  ) {
    const accountUrl = MessageApi.url;
    const originalId = Number(messageId);
    const viewingConversation = () =>
      MessageApi.url === accountUrl &&
      Number(state.selectedChatId) === Number(conversationId);

    const readAfter = async attempt => {
      await new Promise(resolve => {
        setTimeout(resolve, DELETION_REFRESH_DELAYS_MS[attempt]);
      });
      if (!viewingConversation()) return;

      try {
        const { data } = await MessageApi.getPreviousMessages(
          buildMessageRefreshParams(state, conversationId, originalId)
        );
        const deleted = data.payload.find(
          row => row.id === originalId && row.content_attributes?.deleted
        );
        if (deleted && viewingConversation()) {
          dispatch('updateMessage', deleted);
          return;
        }
      } catch {
        // A failed history read leaves the displayed message intact.
      }
      if (attempt + 1 < DELETION_REFRESH_DELAYS_MS.length) {
        await readAfter(attempt + 1);
      }
    };
    await readAfter(0);
  },

  markMessagesRead: async ({ commit }, data) => {
    try {
      const {
        data: { id, agent_last_seen_at: lastSeen },
      } = await ConversationApi.markMessageRead(data);
      setTimeout(
        () =>
          commit(mutationTypes.UPDATE_MESSAGE_UNREAD_COUNT, { id, lastSeen }),
        4000
      );
    } catch (error) {
      // Handle error
    }
  },

  markMessagesUnread: async ({ commit }, { id }) => {
    try {
      const {
        data: { agent_last_seen_at: lastSeen, unread_count: unreadCount },
      } = await ConversationApi.markMessagesUnread({ id });
      commit(mutationTypes.UPDATE_MESSAGE_UNREAD_COUNT, {
        id,
        lastSeen,
        unreadCount,
      });
    } catch (error) {
      throwErrorMessage(error);
    }
  },
};
