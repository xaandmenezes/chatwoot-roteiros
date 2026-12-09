import { describe, it, expect, vi, beforeEach } from 'vitest';
import internalChatModule from '../../internalChat';
import InternalChatAPI from 'dashboard/api/internalChat';

vi.mock('dashboard/api/internalChat', () => ({
  default: {
    getChannels: vi.fn(),
    getMessages: vi.fn(),
    createMessage: vi.fn(),
    votePoll: vi.fn(),
    withdrawVote: vi.fn(),
    getDrafts: vi.fn(),
    saveDraft: vi.fn(),
    deleteDraft: vi.fn(),
    search: vi.fn(),
  },
}));

const createFreshState = () => ({
  categories: [],
  channels: [],
  activeChannelId: null,
  membersByChannel: {},
  messagesByChannel: {},
  hasMoreMessagesByChannel: {},
  threadsByParent: {},
  drafts: [],
  searchResults: [],
  typingByChannel: {},
  uiFlags: {
    isFetchingChannels: false,
    isFetchingMessages: false,
    isCreatingMessage: false,
    isCreatingChannel: false,
    isSearching: false,
    isFetchingDrafts: false,
    isFetchingMembers: false,
  },
});

const { getters, mutations, actions } = internalChatModule;

describe('internalChat Vuex module', () => {
  let state;
  let commit;

  beforeEach(() => {
    vi.clearAllMocks();
    state = createFreshState();
    commit = (type, payload) => mutations[type](state, payload);
  });

  it('filters channels by type and computes total unread count excluding muted/hidden', () => {
    mutations.SET_CHANNELS(state, [
      {
        id: 1,
        name: 'general',
        channel_type: 'public_channel',
        unread_count: 3,
      },
      {
        id: 2,
        name: 'ops',
        channel_type: 'private_channel',
        unread_count: 2,
        favorited: true,
      },
      {
        id: 3,
        name: 'muted-channel',
        channel_type: 'public_channel',
        unread_count: 5,
        muted: true,
      },
      {
        id: 4,
        name: 'Ana',
        channel_type: 'direct_message',
        unread_count: 1,
      },
      {
        id: 5,
        name: 'hidden-dm',
        channel_type: 'direct_message',
        unread_count: 4,
        hidden: true,
      },
    ]);

    expect(getters.getPublicChannels(state)).toHaveLength(2);
    expect(getters.getPrivateChannels(state)).toHaveLength(1);
    expect(getters.getDirectMessages(state)).toHaveLength(1);
    expect(getters.getFavoriteChannels(state)).toHaveLength(1);
    expect(getters.getTotalUnreadCount(state)).toBe(6);
  });

  it('deduplicates optimistic messages by echo_id when broadcast arrives', async () => {
    InternalChatAPI.createMessage.mockResolvedValue({
      data: {
        message: {
          id: 101,
          channel_id: 1,
          content: 'Hello team',
          echo_id: 'echo-1',
        },
      },
    });

    mutations.UPSERT_MESSAGE(state, {
      channelId: 1,
      message: {
        id: 'echo-1',
        echo_id: 'echo-1',
        channel_id: 1,
        content: 'Hello team',
        status: 'sending',
      },
    });

    actions.onMessageCreated(
      { commit, state, rootGetters: { getCurrentUserID: 7 } },
      {
        message: {
          id: 101,
          echo_id: 'echo-1',
          channel_id: 1,
          sender_id: 7,
          content: 'Hello team',
        },
      }
    );

    const messages = getters.getMessagesByChannel(state)(1);
    expect(messages).toHaveLength(1);
    expect(messages[0].id).toBe(101);
  });

  it('increments unread count for incoming messages in inactive channels from other users', () => {
    mutations.SET_CHANNELS(state, [
      { id: 1, name: 'general', channel_type: 'public', unread_count: 0 },
      { id: 2, name: 'sales', channel_type: 'public', unread_count: 1 },
    ]);
    mutations.SET_ACTIVE_CHANNEL_ID(state, 1);

    actions.onMessageCreated(
      { commit, state, rootGetters: { getCurrentUserID: 7 } },
      {
        message: {
          id: 201,
          channel_id: 2,
          sender_id: 9,
          content: 'Ping!',
        },
      }
    );

    expect(getters.getChannelById(state)(2).unread_count).toBe(2);
  });

  it('votes and withdraws vote on a poll and updates the message poll', async () => {
    mutations.SET_MESSAGES(state, {
      channelId: 1,
      messages: [
        {
          id: 50,
          channel_id: 1,
          poll: {
            id: 10,
            question: 'Lunch?',
            user_vote_option_ids: [],
            total_votes: 0,
          },
        },
      ],
    });

    InternalChatAPI.votePoll.mockResolvedValue({
      data: {
        poll: {
          id: 10,
          question: 'Lunch?',
          user_vote_option_ids: [1],
          total_votes: 1,
        },
      },
    });

    await actions.votePoll(
      { commit },
      { channelId: 1, messageId: 50, pollId: 10, optionIds: [1] }
    );
    expect(getters.getMessagesByChannel(state)(1)[0].poll.total_votes).toBe(1);

    InternalChatAPI.withdrawVote.mockResolvedValue({
      data: {
        poll: {
          id: 10,
          question: 'Lunch?',
          user_vote_option_ids: [],
          total_votes: 0,
        },
      },
    });

    await actions.withdrawVote(
      { commit },
      { channelId: 1, messageId: 50, pollId: 10 }
    );
    expect(getters.getMessagesByChannel(state)(1)[0].poll.total_votes).toBe(0);
    expect(
      getters.getMessagesByChannel(state)(1)[0].poll.user_vote_option_ids
    ).toEqual([]);
  });

  it('removes private channel when current user is removed as member', () => {
    mutations.SET_CHANNELS(state, [
      {
        id: 12,
        name: 'secret',
        channel_type: 'private_channel',
        member_count: 2,
      },
    ]);
    mutations.SET_ACTIVE_CHANNEL_ID(state, 12);

    actions.onMemberRemoved(
      { commit, state, rootGetters: { getCurrentUserID: 7 } },
      { channel_id: 12, user_id: 7 }
    );

    expect(getters.getChannels(state)).toHaveLength(0);
    expect(getters.getActiveChannel(state)).toBeNull();
  });

  it('saves, deletes drafts and searches messages', async () => {
    InternalChatAPI.saveDraft.mockResolvedValue({
      data: { draft: { channel_id: 1, parent_id: null, content: 'WIP' } },
    });
    InternalChatAPI.deleteDraft.mockResolvedValue({});
    InternalChatAPI.search.mockResolvedValue({
      data: {
        messages: [{ id: 300, channel_id: 1, content: 'quarterly plan' }],
      },
    });

    await actions.saveDraft({ commit }, { channelId: 1, content: 'WIP' });
    expect(getters.getDraftForChannel(state)(1)?.content).toBe('WIP');

    await actions.deleteDraft({ commit }, { channelId: 1 });
    expect(getters.getDraftForChannel(state)(1)).toBeNull();

    await actions.searchMessages({ commit }, { q: 'quarterly' });
    expect(getters.getSearchResults(state)).toHaveLength(1);
    expect(getters.getSearchResults(state)[0].id).toBe(300);
  });

  it('resolves direct message display name from members on channel_created and preserves it on channel_updated', () => {
    actions.onChannelCreated(
      { commit, rootGetters: { getCurrentUserID: 7 } },
      {
        id: 42,
        name: null,
        channel_type: 'direct_message',
        members: [
          { user_id: 7, user: { id: 7, name: 'Current User' } },
          {
            user_id: 9,
            user: {
              id: 9,
              name: 'Alexandre Menezes',
              available_name: 'Alexandre Menezes',
            },
          },
        ],
      }
    );

    expect(getters.getChannelById(state)(42).name).toBe('Alexandre Menezes');

    actions.onChannelUpdated(
      { commit, state, rootGetters: { getCurrentUserID: 7 } },
      {
        id: 42,
        name: null,
        channel_type: 'direct_message',
        last_activity_at: '2026-12-09T17:00:00Z',
      }
    );

    expect(getters.getChannelById(state)(42).name).toBe('Alexandre Menezes');
  });
});
