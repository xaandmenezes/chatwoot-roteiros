import actions from '../../conversations/actions';

const commit = vi.fn();
const dispatch = vi.fn();

describe('messageReadActions and syncActiveConversationMessages temporal cursors', () => {
  const axios = {
    get: vi.fn(),
    post: vi.fn(),
  };

  beforeEach(() => {
    vi.stubGlobal('axios', axios);
    vi.clearAllMocks();
  });

  afterEach(() => {
    vi.useRealTimers();
    vi.unstubAllGlobals();
  });

  describe('#refreshPendingEdit', () => {
    const current = { id: 5, conversation_id: 71, content: 'Original' };
    const row = {
      ...current,
      content: 'Edited',
      content_attributes: { edited: true },
      additional_attributes: { ryze_edited_at: '2026-11-26T10:00:00Z' },
    };
    let state;

    beforeEach(() => {
      vi.useFakeTimers();
      state = {
        selectedChatId: 71,
        allConversations: [{ id: 71, messages: [{ ...current }] }],
      };
    });

    const refresh = () =>
      actions.refreshPendingEdit(
        { state, dispatch },
        {
          conversationId: 71,
          messageId: 5,
          content: 'Edited',
          accountUrl: '/api/v1/conversations',
        }
      );

    it('falls back to latest messages when there are no chronological neighbors', async () => {
      axios.get
        .mockResolvedValueOnce({ data: { payload: [current] } })
        .mockResolvedValueOnce({ data: { payload: [row] } });
      const done = refresh();
      await vi.runAllTimersAsync();
      await done;

      expect(axios.get).toHaveBeenCalledTimes(2);
      expect(axios.get).toHaveBeenCalledWith(
        '/api/v1/conversations/71/messages',
        { params: { before: undefined } }
      );
      expect(dispatch).toHaveBeenCalledExactlyOnceWith('updateMessage', row);
    });

    it('uses chronological neighbor cursors instead of synthetic id+1 when historical messages precede the edited message', async () => {
      state.allConversations = [
        {
          id: 71,
          messages: [
            {
              id: 6,
              conversation_id: 71,
              created_at: 100,
              historical_import: true,
            },
            { ...current, created_at: 200 },
            { id: 'pending-uuid', conversation_id: 71, created_at: 201 },
          ],
        },
      ];
      axios.get.mockResolvedValueOnce({ data: { payload: [row] } });
      const done = refresh();
      await vi.runAllTimersAsync();
      await done;

      expect(axios.get).toHaveBeenCalledExactlyOnceWith(
        '/api/v1/conversations/71/messages',
        { params: { after: 6, before: undefined } }
      );
      expect(dispatch).toHaveBeenCalledExactlyOnceWith('updateMessage', row);
    });

    it('skips same-second neighbors and uses the next strictly later persisted message as upper cursor', async () => {
      state.allConversations = [
        {
          id: 71,
          messages: [
            { ...current, created_at: 200 },
            { id: 500, conversation_id: 71, created_at: 200 },
            { id: 12, conversation_id: 71, created_at: 210 },
          ],
        },
      ];
      axios.get.mockResolvedValueOnce({ data: { payload: [row] } });
      const done = refresh();
      await vi.runAllTimersAsync();
      await done;

      expect(axios.get).toHaveBeenCalledExactlyOnceWith(
        '/api/v1/conversations/71/messages',
        { params: { after: 5, before: 12 } }
      );
      expect(dispatch).toHaveBeenCalledExactlyOnceWith('updateMessage', row);
    });

    it('falls back to latest messages when the only neighbor shares the same created_at second', async () => {
      state.allConversations = [
        {
          id: 71,
          messages: [
            { ...current, created_at: 200 },
            {
              id: 500,
              conversation_id: 71,
              created_at: 200,
              historical_import: true,
            },
          ],
        },
      ];
      axios.get.mockResolvedValueOnce({ data: { payload: [row] } });
      const done = refresh();
      await vi.runAllTimersAsync();
      await done;

      expect(axios.get).toHaveBeenCalledExactlyOnceWith(
        '/api/v1/conversations/71/messages',
        { params: { before: undefined } }
      );
      expect(dispatch).toHaveBeenCalledExactlyOnceWith('updateMessage', row);
    });
  });

  describe('#refreshPendingDeletion', () => {
    const row = {
      id: 5,
      conversation_id: 71,
      content_attributes: { deleted: true },
    };

    beforeEach(() => {
      vi.useFakeTimers();
    });

    it('refreshes the original row via latest messages when conversation state has no loaded messages', async () => {
      const state = { selectedChatId: 71 };
      axios.get
        .mockResolvedValueOnce({
          data: { payload: [{ ...row, content_attributes: {} }] },
        })
        .mockResolvedValueOnce({ data: { payload: [row] } });

      const done = actions.refreshPendingDeletion(
        { state, dispatch },
        { conversationId: 71, messageId: 5 }
      );
      await vi.runAllTimersAsync();
      await done;

      expect(axios.get).toHaveBeenCalledTimes(2);
      expect(axios.get).toHaveBeenCalledWith(
        '/api/v1/conversations/71/messages',
        { params: { before: undefined } }
      );
      expect(dispatch).toHaveBeenCalledExactlyOnceWith('updateMessage', row);
    });

    it('uses the previous chronological message cursor when a historical message with id+1 precedes the deleted message', async () => {
      const state = {
        selectedChatId: 71,
        allConversations: [
          {
            id: 71,
            messages: [
              {
                id: 6,
                conversation_id: 71,
                created_at: 100,
                historical_import: true,
              },
              { id: 5, conversation_id: 71, created_at: 200 },
            ],
          },
        ],
      };
      axios.get.mockResolvedValueOnce({ data: { payload: [row] } });

      const done = actions.refreshPendingDeletion(
        { state, dispatch },
        { conversationId: 71, messageId: 5 }
      );
      await vi.runAllTimersAsync();
      await done;

      expect(axios.get).toHaveBeenCalledExactlyOnceWith(
        '/api/v1/conversations/71/messages',
        { params: { after: 6, before: undefined } }
      );
      expect(dispatch).toHaveBeenCalledExactlyOnceWith('updateMessage', row);
    });
  });

  describe('#syncActiveConversationMessages', () => {
    it('sorts tied created_at timestamps deterministically by id', async () => {
      const conversations = [
        {
          id: 1,
          messages: [
            { id: 10, created_at: 1700000000, content: 'Second id' },
            { id: 12, created_at: 1700000010, content: 'Latest' },
          ],
          meta: { sender: { id: 1, name: 'john-doe' } },
          inbox_id: 1,
        },
      ];
      axios.get.mockResolvedValue({
        data: {
          payload: [
            {
              id: 8,
              created_at: 1700000000,
              content: 'Earlier id same second',
            },
            { id: 15, created_at: 1700000010, content: 'Newer id same second' },
          ],
          meta: {},
        },
      });

      await actions.syncActiveConversationMessages(
        {
          commit,
          dispatch,
          state: {
            allConversations: conversations,
            syncConversationsMessages: { 1: 12 },
          },
        },
        { conversationId: 1 }
      );

      const setMissingCall = commit.mock.calls.find(
        ([mutation]) => mutation === 'SET_MISSING_MESSAGES'
      );
      expect(setMissingCall[1].data.map(m => m.id)).toEqual([8, 10, 12, 15]);
    });
  });
});
