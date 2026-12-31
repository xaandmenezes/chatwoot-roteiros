import { mutations } from '../index';
import types from '../../../mutation-types';

describe('#mutations', () => {
  it('applies reaction revisions only to the loaded original and keeps removals across stale updates', () => {
    const injected = {
      id: 71,
      messages: [{ id: 101, content: 'Original', conversation_id: 71 }],
    };
    const other = {
      id: 72,
      messages: [{ id: 101, content: 'Different conversation' }],
    };
    const state = { allConversations: [injected, other] };
    const patch = {
      id: 101,
      conversation_id: 71,
      ryze_reactions: { revision: 3, incoming: null, pending: false },
    };
    const older = {
      ...patch,
      ryze_reactions: { revision: 2, incoming: { emoji: '👍' } },
    };

    mutations[types.UPDATE_MESSAGE_RYZE_REACTIONS](state, patch);
    mutations[types.UPDATE_MESSAGE_RYZE_REACTIONS](state, older);
    mutations[types.ADD_MESSAGE](state, {
      ...older,
      content: 'Updated original',
    });
    mutations[types.SET_MISSING_MESSAGES](state, {
      id: 71,
      data: [{ ...older, content: 'Updated original' }],
    });

    expect(injected.messages).toEqual([
      { ...patch, content: 'Updated original' },
    ]);
    expect(other.messages[0].ryze_reactions).toBeUndefined();
  });

  it('removes a confirmed echo from the thread and preview despite late message updates', () => {
    const original = { id: 101, content: 'Original', conversation_id: 71 };
    const echo = { id: 102, content: 'Provider mirror', conversation_id: 71 };
    const chat = {
      id: 71,
      messages: [original, echo],
      last_non_activity_message: echo,
      last_activity_at: 20,
      timestamp: 20,
    };
    const state = { allConversations: [chat] };

    mutations[types.REMOVE_RYZE_REACTION_ECHO](state, {
      id: echo.id,
      conversation_id: chat.id,
      echo_created_at: 20,
      last_non_activity_message: original,
      last_activity_at: 10,
    });
    mutations[types.ADD_MESSAGE](state, echo);
    mutations[types.SET_PREVIOUS_CONVERSATIONS](state, {
      id: chat.id,
      data: [echo],
    });

    expect(chat).toMatchObject({
      messages: [original],
      last_non_activity_message: original,
      last_activity_at: 10,
      timestamp: 10,
    });
  });

  it('clears waiting_initial_reply on new public replies but keeps it on status updates and private notes', () => {
    const greeting = {
      id: 201,
      conversation_id: 88,
      message_type: 1,
      private: false,
      status: 'sent',
      content: 'Bem-vindo!',
    };
    const chat = {
      id: 88,
      waiting_initial_reply: true,
      messages: [greeting],
    };
    const state = { allConversations: [chat], selectedChatId: null };

    // Delivery receipt for existing greeting must not clear waiting state
    mutations[types.ADD_MESSAGE](state, { ...greeting, status: 'read' });
    expect(chat.waiting_initial_reply).toBe(true);

    // Private note must not clear waiting state
    mutations[types.ADD_MESSAGE](state, {
      id: 202,
      conversation_id: 88,
      message_type: 1,
      private: true,
      status: 'sent',
      content: 'Nota',
    });
    expect(chat.waiting_initial_reply).toBe(true);

    // Optimistic progress message must not clear before server confirms
    mutations[types.ADD_MESSAGE](state, {
      id: 'temp-1',
      echo_id: 'temp-1',
      conversation_id: 88,
      message_type: 1,
      private: false,
      status: 'progress',
      content: 'Oi!',
    });
    expect(chat.waiting_initial_reply).toBe(true);

    // Confirmed server reply replacing pending echo clears waiting state
    mutations[types.ADD_MESSAGE](state, {
      id: 203,
      echo_id: 'temp-1',
      conversation_id: 88,
      message_type: 1,
      private: false,
      status: 'sent',
      content: 'Oi!',
    });
    expect(chat.waiting_initial_reply).toBe(false);

    // Incoming customer reply clears waiting state and sets waiting_since if empty
    chat.waiting_initial_reply = true;
    chat.waiting_since = 0;
    mutations[types.ADD_MESSAGE](state, {
      id: 204,
      conversation_id: 88,
      message_type: 0,
      private: false,
      status: 'sent',
      created_at: 1767180500,
      content: 'Quero agendar',
    });
    expect(chat.waiting_initial_reply).toBe(false);
    expect(chat.waiting_since).toBe(1767180500);
  });

  describe('#UPDATE_MESSAGE_CALL_STATUS', () => {
    it('does nothing if conversation is not found', () => {
      const state = { allConversations: [] };
      mutations[types.UPDATE_MESSAGE_CALL_STATUS](state, {
        conversationId: 1,
        callStatus: 'ringing',
        callSid: 'CA123',
      });
      expect(state.allConversations).toEqual([]);
    });

    it('does nothing if no matching voice call message exists', () => {
      const state = {
        allConversations: [
          { id: 1, messages: [{ id: 1, content_type: 'text' }] },
        ],
      };
      mutations[types.UPDATE_MESSAGE_CALL_STATUS](state, {
        conversationId: 1,
        callStatus: 'ringing',
        callSid: 'CA123',
      });
      expect(state.allConversations[0].messages[0]).toEqual({
        id: 1,
        content_type: 'text',
      });
    });

    it('updates only the voice call message matching the given callSid', () => {
      const state = {
        allConversations: [
          {
            id: 1,
            messages: [
              {
                id: 1,
                content_type: 'voice_call',
                call: { provider_call_id: 'CA111', status: 'ringing' },
              },
              {
                id: 2,
                content_type: 'voice_call',
                call: { provider_call_id: 'CA222', status: 'ringing' },
              },
            ],
          },
        ],
      };
      mutations[types.UPDATE_MESSAGE_CALL_STATUS](state, {
        conversationId: 1,
        callStatus: 'in-progress',
        callSid: 'CA111',
      });
      expect(state.allConversations[0].messages[0].call.status).toBe(
        'in-progress'
      );
      expect(state.allConversations[0].messages[1].call.status).toBe('ringing');
    });

    it('preserves existing call fields when updating status', () => {
      const state = {
        allConversations: [
          {
            id: 1,
            messages: [
              {
                id: 1,
                content_type: 'voice_call',
                call: {
                  provider_call_id: 'CA123',
                  status: 'ringing',
                  direction: 'incoming',
                  duration_seconds: null,
                },
              },
            ],
          },
        ],
      };
      mutations[types.UPDATE_MESSAGE_CALL_STATUS](state, {
        conversationId: 1,
        callStatus: 'in-progress',
        callSid: 'CA123',
      });
      expect(state.allConversations[0].messages[0].call).toEqual({
        provider_call_id: 'CA123',
        status: 'in-progress',
        direction: 'incoming',
        duration_seconds: null,
      });
    });

    it('handles empty messages array', () => {
      const state = {
        allConversations: [{ id: 1, messages: [] }],
      };
      mutations[types.UPDATE_MESSAGE_CALL_STATUS](state, {
        conversationId: 1,
        callStatus: 'ringing',
        callSid: 'CA123',
      });
      expect(state.allConversations[0].messages).toEqual([]);
    });

    it('does nothing if matching message has no call object yet', () => {
      const state = {
        allConversations: [
          {
            id: 1,
            messages: [
              {
                id: 1,
                content_type: 'voice_call',
                call: { provider_call_id: 'CA-OTHER' },
              },
            ],
          },
        ],
      };
      mutations[types.UPDATE_MESSAGE_CALL_STATUS](state, {
        conversationId: 1,
        callStatus: 'completed',
        callSid: 'CA-MISSING',
      });
      expect(state.allConversations[0].messages[0].call).toEqual({
        provider_call_id: 'CA-OTHER',
      });
    });
  });

  describe('#UPDATE_CONVERSATION_SHARED_PARTICIPANTS', () => {
    it('updates shared_participant_ids on the target conversation', () => {
      const state = {
        allConversations: [
          { id: 1, shared_participant_ids: [] },
          { id: 2, shared_participant_ids: [3] },
        ],
      };

      mutations.UPDATE_CONVERSATION_SHARED_PARTICIPANTS(state, {
        conversationId: 1,
        sharedParticipantIds: [7, 9],
      });

      expect(state.allConversations[0].shared_participant_ids).toEqual([7, 9]);
      expect(state.allConversations[1].shared_participant_ids).toEqual([3]);
    });
  });
});
