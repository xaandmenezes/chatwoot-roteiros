import { describe, it, expect, beforeEach, vi } from 'vitest';
import { createStore } from 'vuex';
import axios from 'axios';
import scheduledMessagesModule, {
  SET_UI_FLAG,
  SET_RECORDS,
  SET_META,
  UPSERT_RECORD,
  DELETE_RECORD,
} from '../scheduledMessages';
import recurringScheduledMessagesModule from '../recurringScheduledMessages';

global.axios = axios;
vi.mock('axios');

const META = {
  timezone: 'America/Sao_Paulo',
  capabilities: {
    free_message: true,
    recurrence: true,
    approved_templates: false,
    transport: 'ryze_api',
    approved_templates_count: 0,
  },
};

const buildStore = () =>
  createStore({
    modules: {
      scheduledMessages: {
        ...scheduledMessagesModule,
        state: () => ({
          records: {},
          metaByConversation: {},
          uiFlags: {
            isFetching: false,
            isCreating: false,
            isUpdating: false,
            isDeleting: false,
          },
        }),
      },
      recurringScheduledMessages: {
        ...recurringScheduledMessagesModule,
        state: () => ({
          records: {},
          metaByConversation: {},
          uiFlags: {
            isFetching: false,
            isCreating: false,
            isUpdating: false,
            isDeleting: false,
          },
        }),
      },
    },
  });

describe('scheduledMessages and recurringScheduledMessages stores', () => {
  let store;

  beforeEach(() => {
    store = buildStore();
    axios.get.mockReset();
    axios.post.mockReset();
    axios.patch.mockReset();
    axios.delete.mockReset();
  });

  describe('scheduledMessages actions and mutations', () => {
    it('fetches records and meta for conversationId and sorts chronologically', async () => {
      axios.get.mockResolvedValue({
        data: {
          payload: [
            {
              id: 2,
              conversation_id: 10,
              status: 'pending',
              scheduled_at: 2000,
            },
            { id: 1, conversation_id: 10, status: 'sent', scheduled_at: 1000 },
          ],
          meta: META,
        },
      });

      await store.dispatch('scheduledMessages/get', 10);

      expect(axios.get).toHaveBeenCalledWith(
        '/api/v1/conversations/10/scheduled_messages'
      );
      expect(
        store.getters['scheduledMessages/getScheduledMessages'](10).map(
          item => item.id
        )
      ).toEqual([1, 2]);
      expect(
        store.getters['scheduledMessages/getMetaByConversation'](10)
      ).toEqual(META);
      expect(store.getters['scheduledMessages/getUIFlags'].isFetching).toBe(
        false
      );
    });

    it('creates JSON payload when no attachment and FormData when attachment present', async () => {
      axios.post.mockResolvedValueOnce({
        data: {
          id: 5,
          conversation_id: 10,
          status: 'pending',
          scheduled_at: 3000,
        },
      });

      await store.dispatch('scheduledMessages/create', {
        conversationId: 10,
        content: 'Olá!',
        scheduled_at: '2026-12-04T12:00:00Z',
        hold_on_reply: true,
        template_params: { name: 'tpl', language: 'pt_BR' },
      });

      expect(axios.post).toHaveBeenCalledWith(
        '/api/v1/conversations/10/scheduled_messages',
        {
          content: 'Olá!',
          scheduled_at: '2026-12-04T12:00:00Z',
          hold_on_reply: true,
          template_params: { name: 'tpl', language: 'pt_BR' },
        }
      );

      const file = new File(['hello'], 'doc.pdf', { type: 'application/pdf' });
      axios.post.mockResolvedValueOnce({
        data: {
          id: 6,
          conversation_id: 10,
          status: 'pending',
          scheduled_at: 4000,
        },
      });

      await store.dispatch('scheduledMessages/create', {
        conversationId: 10,
        content: 'Com anexo',
        scheduled_at: '2026-12-04T13:00:00Z',
        hold_on_reply: true,
        template_params: { name: 'tpl', language: 'pt_BR' },
        attachment: file,
      });

      const formPayload = axios.post.mock.calls[1][1];
      expect(formPayload).toBeInstanceOf(FormData);
      expect(formPayload.get('attachment')).toBe(file);
      expect(formPayload.get('template_params')).toBe(
        JSON.stringify({ name: 'tpl', language: 'pt_BR' })
      );
      expect(
        store.getters['scheduledMessages/getScheduledMessages'](10)
      ).toHaveLength(2);
    });

    it('updates, cancels, retries, and deletes scheduled messages', async () => {
      store.commit(`scheduledMessages/${SET_RECORDS}`, {
        conversationId: 10,
        records: [
          {
            id: 7,
            conversation_id: 10,
            content: 'Original',
            status: 'failed',
            scheduled_at: 1000,
          },
        ],
      });

      axios.patch.mockResolvedValue({
        data: {
          id: 7,
          conversation_id: 10,
          content: 'Atualizada',
          status: 'pending',
          scheduled_at: 2000,
        },
      });
      await store.dispatch('scheduledMessages/update', {
        conversationId: 10,
        id: 7,
        content: 'Atualizada',
      });
      expect(
        store.getters['scheduledMessages/getScheduledMessages'](10)[0].content
      ).toBe('Atualizada');

      axios.post.mockResolvedValueOnce({
        data: {
          id: 7,
          conversation_id: 10,
          content: 'Atualizada',
          status: 'sent',
          scheduled_at: 2000,
        },
      });
      await store.dispatch('scheduledMessages/retry', {
        conversationId: 10,
        id: 7,
      });
      expect(axios.post).toHaveBeenCalledWith(
        '/api/v1/conversations/10/scheduled_messages/7/retry'
      );
      expect(
        store.getters['scheduledMessages/getScheduledMessages'](10)[0].status
      ).toBe('sent');

      axios.post.mockResolvedValueOnce({
        data: {
          id: 7,
          conversation_id: 10,
          status: 'cancelled',
          scheduled_at: 2000,
        },
      });
      await store.dispatch('scheduledMessages/cancel', {
        conversationId: 10,
        id: 7,
      });
      expect(axios.post).toHaveBeenCalledWith(
        '/api/v1/conversations/10/scheduled_messages/7/cancel',
        {}
      );
      expect(
        store.getters['scheduledMessages/getScheduledMessages'](10)[0].status
      ).toBe('cancelled');

      axios.delete.mockResolvedValue({});
      await store.dispatch('scheduledMessages/delete', {
        conversationId: 10,
        id: 7,
      });
      expect(
        store.getters['scheduledMessages/getScheduledMessages'](10)
      ).toHaveLength(0);
    });

    it('handles ActionCable created, updated, and deleted events without duplication', async () => {
      await store.dispatch('scheduledMessages/onScheduledMessageCreated', {
        id: 11,
        conversation_id: 22,
        content: 'Primeira',
        status: 'pending',
        scheduled_at: 5000,
      });
      await store.dispatch('scheduledMessages/onScheduledMessageCreated', {
        id: 11,
        conversation_id: 22,
        content: 'Primeira',
        status: 'pending',
        scheduled_at: 5000,
      });

      expect(
        store.getters['scheduledMessages/getScheduledMessages'](22)
      ).toHaveLength(1);

      await store.dispatch('scheduledMessages/onScheduledMessageUpdated', {
        id: 11,
        conversation_id: 22,
        status: 'held',
        status_reason: 'customer_replied',
      });

      expect(
        store.getters['scheduledMessages/getScheduledMessages'](22)[0]
      ).toMatchObject({
        id: 11,
        status: 'held',
        status_reason: 'customer_replied',
      });

      await store.dispatch('scheduledMessages/onScheduledMessageDeleted', {
        id: 11,
        conversation_id: 22,
      });

      expect(
        store.getters['scheduledMessages/getScheduledMessages'](22)
      ).toHaveLength(0);
    });
  });

  describe('recurringScheduledMessages and getPendingCount', () => {
    it('serializes recurrence_rule as JSON when creating with attachment and syncs pending child', async () => {
      const file = new File(['pdf'], 'roteiro.pdf', {
        type: 'application/pdf',
      });
      const createdRecurring = {
        id: 30,
        conversation_id: 10,
        status: 'active',
        content: 'Check-in semanal',
        recurrence_rule: { frequency: 'weekly', interval: 1, week_days: [1] },
        pending_scheduled_message: {
          id: 99,
          conversation_id: 10,
          recurring_scheduled_message_id: 30,
          status: 'pending',
          scheduled_at: 6000,
        },
      };
      axios.post.mockResolvedValue({ data: createdRecurring });

      await store.dispatch('recurringScheduledMessages/create', {
        conversationId: 10,
        content: 'Check-in semanal',
        scheduled_at: '2026-12-07T12:00:00Z',
        recurrence_rule: { frequency: 'weekly', interval: 1, week_days: [1] },
        attachment: file,
      });

      const formPayload = axios.post.mock.calls[0][1];
      expect(formPayload).toBeInstanceOf(FormData);
      expect(formPayload.get('recurrence_rule')).toBe(
        JSON.stringify({ frequency: 'weekly', interval: 1, week_days: [1] })
      );

      // Pending child synced into scheduledMessages without double-counting active recurrence
      expect(
        store.getters['scheduledMessages/getScheduledMessages'](10)
      ).toHaveLength(1);
      expect(store.getters['scheduledMessages/getPendingCount'](10)).toBe(1);

      // Add one standalone pending scheduled message -> total pending count becomes 2
      store.commit(`scheduledMessages/${UPSERT_RECORD}`, {
        conversationId: 10,
        record: {
          id: 100,
          conversation_id: 10,
          status: 'pending',
          scheduled_at: 7000,
        },
      });
      expect(store.getters['scheduledMessages/getPendingCount'](10)).toBe(2);
    });

    it('handles recurring ActionCable created and updated events', async () => {
      await store.dispatch(
        'recurringScheduledMessages/onRecurringScheduledMessageCreated',
        {
          id: 40,
          conversation_id: 15,
          status: 'active',
          content: 'Follow-up',
          pending_scheduled_message: {
            id: 401,
            conversation_id: 15,
            recurring_scheduled_message_id: 40,
            status: 'pending',
            scheduled_at: 8000,
          },
        }
      );

      expect(
        store.getters[
          'recurringScheduledMessages/getRecurringScheduledMessages'
        ](15)
      ).toHaveLength(1);
      expect(store.getters['scheduledMessages/getPendingCount'](15)).toBe(1);

      await store.dispatch(
        'recurringScheduledMessages/onRecurringScheduledMessageUpdated',
        {
          id: 40,
          conversation_id: 15,
          status: 'cancelled',
          cancellation_reason: 'customer_replied',
          scheduled_messages: [
            {
              id: 401,
              conversation_id: 15,
              recurring_scheduled_message_id: 40,
              status: 'held',
              status_reason: 'customer_replied',
              scheduled_at: 8000,
            },
          ],
        }
      );

      expect(
        store.getters[
          'recurringScheduledMessages/getRecurringScheduledMessages'
        ](15)[0]
      ).toMatchObject({
        status: 'cancelled',
        cancellation_reason: 'customer_replied',
      });
      expect(
        store.getters['scheduledMessages/getScheduledMessages'](15)[0]
      ).toMatchObject({
        id: 401,
        status: 'held',
      });
      expect(store.getters['scheduledMessages/getPendingCount'](15)).toBe(0);
    });

    it('commits direct UI flag, meta, and delete mutations properly', () => {
      store.commit(`scheduledMessages/${SET_UI_FLAG}`, { isUpdating: true });
      expect(store.getters['scheduledMessages/getUIFlags'].isUpdating).toBe(
        true
      );

      store.commit(`scheduledMessages/${SET_META}`, {
        conversationId: 8,
        meta: META,
      });
      expect(
        store.getters['scheduledMessages/getMetaByConversation'](8)
      ).toEqual(META);

      store.commit(`scheduledMessages/${SET_RECORDS}`, {
        conversationId: 8,
        records: [{ id: 1, status: 'pending' }],
      });
      store.commit(`scheduledMessages/${DELETE_RECORD}`, {
        conversationId: 8,
        id: 1,
      });
      expect(
        store.getters['scheduledMessages/getScheduledMessages'](8)
      ).toEqual([]);
    });
  });
});
