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

    it('includes accessible WhatsApp groups in Mine even when unassigned or assigned to another agent', () => {
      const agentRootGetters = {
        getCurrentAccountId: 1,
        getCurrentUser: {
          id: 10,
          accounts: [{ id: 1, role: 'agent', permissions: ['agent'] }],
        },
      };
      const unassignedGroup = {
        id: 10,
        status: 'open',
        inbox_id: 1,
        whatsapp_group: true,
        meta: { assignee: null, assignee_type: null },
        shared_participant_ids: [],
      };
      const coworkerGroup = {
        id: 11,
        status: 'open',
        inbox_id: 1,
        whatsapp_group: true,
        meta: { assignee: { id: 20 }, assignee_type: 'User' },
        shared_participant_ids: [],
      };
      const otherDirect = {
        id: 12,
        status: 'open',
        inbox_id: 1,
        whatsapp_group: false,
        meta: { assignee: { id: 20 }, assignee_type: 'User' },
        shared_participant_ids: [],
      };

      const state = {
        allConversations: [unassignedGroup, coworkerGroup, otherDirect],
      };

      const result = getters.getMineChats(
        state,
        {},
        {},
        agentRootGetters
      )(filters);

      expect(result.map(chat => chat.id)).toEqual([10, 11]);
    });
  });
});
