import { describe, it, expect } from 'vitest';
import getters from '../getters';

describe('#getters', () => {
  describe('#getMineChats', () => {
    const rootGetters = {
      getCurrentUser: { id: 10 },
    };

    const filters = {
      status: 'open',
      inboxId: 0,
      labels: [],
    };

    it('includes conversations assigned to the user or shared via shared_participant_ids', () => {
      const assignedToMe = {
        id: 1,
        status: 'open',
        inbox_id: 1,
        meta: { assignee: { id: 10 }, assignee_type: 'User' },
        shared_participant_ids: [],
      };
      const sharedWithMe = {
        id: 2,
        status: 'open',
        inbox_id: 1,
        meta: { assignee: { id: 20 }, assignee_type: 'User' },
        shared_participant_ids: [10],
      };
      const sharedUnassigned = {
        id: 3,
        status: 'open',
        inbox_id: 1,
        meta: { assignee: null, assignee_type: null },
        shared_participant_ids: [10],
      };
      const otherConversation = {
        id: 4,
        status: 'open',
        inbox_id: 1,
        meta: { assignee: { id: 20 }, assignee_type: 'User' },
        shared_participant_ids: [30],
      };

      const state = {
        allConversations: [
          assignedToMe,
          sharedWithMe,
          sharedUnassigned,
          otherConversation,
        ],
      };

      const result = getters.getMineChats(state, {}, {}, rootGetters)(filters);

      expect(result.map(chat => chat.id)).toEqual([1, 2, 3]);
    });
  });
});
