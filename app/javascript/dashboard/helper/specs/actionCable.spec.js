import { describe, it, beforeEach, afterEach, expect, vi } from 'vitest';
import ActionCableConnector from '../actionCable';
import { FEATURE_FLAGS } from 'dashboard/featureFlags';
import { BUS_EVENTS } from 'shared/constants/busEvents';
import { emitter } from 'shared/helpers/mitt';
import DashboardAudioNotificationHelper from '../AudioAlerts/DashboardAudioNotificationHelper';

vi.mock('shared/helpers/mitt', () => ({
  emitter: {
    emit: vi.fn(),
  },
}));

vi.mock('dashboard/composables/useImpersonation', () => ({
  useImpersonation: () => ({
    isImpersonating: { value: false },
  }),
}));

global.chatwootConfig = {
  websocketURL: 'wss://test.chatwoot.com',
};

const mockRetryJitter = value =>
  vi.spyOn(Math, 'random').mockReturnValue(value);

describe('ActionCableConnector - Copilot Tests', () => {
  let store;
  let actionCable;
  let mockDispatch;

  beforeEach(() => {
    vi.clearAllMocks();
    mockDispatch = vi.fn();
    store = {
      $store: {
        dispatch: mockDispatch,
        commit: vi.fn(),
        getters: {
          getCurrentAccountId: 1,
          'accounts/isFeatureEnabledonAccount': vi.fn(() => true),
        },
      },
    };

    actionCable = ActionCableConnector.init(store.$store, 'test-token');
  });

  afterEach(() => {
    vi.restoreAllMocks();
    vi.clearAllTimers();
    vi.useRealTimers();
  });
  it('refreshes unread badges after reconnecting', () => {
    actionCable.onReconnect();

    expect(mockDispatch).toHaveBeenCalledWith('conversationUnreadCounts/get');
    expect(emitter.emit).toHaveBeenCalledWith(BUS_EVENTS.WEBSOCKET_RECONNECT);
  });

  it('closes the open conversation on transfer and clears cached data on other screens', () => {
    const location = { replace: vi.fn(), reload: vi.fn() };
    vi.stubGlobal('location', location);
    try {
      store.$store.state = { route: { params: { conversation_id: '42' } } };
      const revoke = { account_id: 1, conversation_id: 42 };
      actionCable.onReceived({
        event: 'conversation.access_revoked',
        data: revoke,
      });
      expect(location.replace).toHaveBeenCalledWith(
        '/app/accounts/1/dashboard'
      );
      store.$store.state.route.params = {};
      actionCable.onReceived({
        event: 'conversation.access_revoked',
        data: revoke,
      });
      expect(location.reload).toHaveBeenCalledOnce();
    } finally {
      vi.unstubAllGlobals();
    }
  });

  it('removes conversation from store without reloading on soft access revocation', () => {
    const location = { replace: vi.fn(), reload: vi.fn() };
    vi.stubGlobal('location', location);
    try {
      store.$store.state = { route: { params: { conversation_id: '99' } } };
      actionCable.onReceived({
        event: 'conversation.access_revoked',
        data: { account_id: 1, conversation_id: 42, soft: true },
      });
      expect(store.$store.commit).toHaveBeenCalledWith(
        'DELETE_CONVERSATION',
        42
      );
      expect(location.reload).not.toHaveBeenCalled();
      expect(location.replace).not.toHaveBeenCalled();
    } finally {
      vi.unstubAllGlobals();
    }
  });

  it('upserts conversation on team.changed event', () => {
    const payload = { id: 77, account_id: 1, meta: { team: { id: 2 } } };
    actionCable.onReceived({
      event: 'team.changed',
      data: payload,
    });
    expect(mockDispatch).toHaveBeenCalledWith('updateConversation', payload);
  });

  describe('copilot event handlers', () => {
    it('should register the copilot.message.created event handler', () => {
      expect(Object.keys(actionCable.events)).toContain(
        'copilot.message.created'
      );
      expect(actionCable.events['copilot.message.created']).toBe(
        actionCable.onCopilotMessageCreated
      );
    });

    it('should handle the copilot.message.created event through the ActionCable system', () => {
      const copilotData = {
        id: 2,
        content: 'This is a copilot message from ActionCable',
        conversation_id: 456,
        created_at: '2025-05-27T15:58:04-06:00',
        account_id: 1,
      };
      actionCable.onReceived({
        event: 'copilot.message.created',
        data: copilotData,
      });
      expect(mockDispatch).toHaveBeenCalledWith(
        'copilotMessages/upsert',
        copilotData
      );
    });
  });

  describe('Captain Playground event handlers', () => {
    it('registers the captain.playground.response event handler', () => {
      expect(actionCable.events['captain.playground.response']).toBe(
        actionCable.onCaptainPlaygroundResponse
      );
    });

    it('emits the Playground response on the dashboard event bus', () => {
      const playgroundData = {
        account_id: 1,
        request_id: 'playground-request-1',
        response: 'Hello from Captain',
      };

      actionCable.onReceived({
        event: 'captain.playground.response',
        data: playgroundData,
      });

      expect(emitter.emit).toHaveBeenCalledWith(
        BUS_EVENTS.CAPTAIN_PLAYGROUND_RESPONSE,
        playgroundData
      );
    });
  });

  describe('monitor.updated', () => {
    it('forwards updates for the active account', () => {
      const data = { account_id: 1, monitor_id: 2, data_revision: 3 };

      actionCable.onReceived({ event: 'monitor.updated', data });

      expect(emitter.emit).toHaveBeenCalledWith(
        BUS_EVENTS.MONITOR_UPDATED,
        data
      );
    });

    it('ignores updates from another account', () => {
      actionCable.onReceived({
        event: 'monitor.updated',
        data: { account_id: 2, monitor_id: 2 },
      });

      expect(emitter.emit).not.toHaveBeenCalledWith(
        BUS_EVENTS.MONITOR_UPDATED,
        expect.anything()
      );
    });
  });

  it('applies a reaction echo removal only in the active account', () => {
    const event = 'message.ryze_reaction_echo_removed';
    const data = { id: 2, account_id: 1, conversation_id: 71 };

    actionCable.onReceived({ event, data: { ...data, account_id: 2 } });
    actionCable.onReceived({ event, data });

    expect(store.$store.commit).toHaveBeenCalledExactlyOnceWith(
      'REMOVE_RYZE_REACTION_ECHO',
      data
    );
  });

  describe('presence.update', () => {
    it('updates the work preferences of the current user', () => {
      const workPreferences = {
        accepts_conversations: true,
        accepts_calls: false,
      };

      actionCable.onReceived({
        event: 'presence.update',
        data: {
          account_id: 1,
          users: { 1: 'online' },
          contacts: {},
          work_preferences: workPreferences,
        },
      });

      expect(mockDispatch).toHaveBeenCalledWith(
        'setCurrentUserWorkPreferences',
        workPreferences
      );
    });
  });

  it('passes the new contact labels through a conversation contact change', () => {
    actionCable.onReceived({
      event: 'conversation.contact_changed',
      data: {
        account_id: 1,
        id: 1,
        meta: { sender: { id: 72 } },
        contact_labels: ['direct-insta'],
      },
    });

    expect(mockDispatch).toHaveBeenCalledWith('updateConversationContact', {
      conversationId: 1,
      id: 72,
      contactLabels: ['direct-insta'],
    });
  });

  describe('conversation unread count event handlers', () => {
    it('should register the conversation.unread_count_changed event handler', () => {
      expect(Object.keys(actionCable.events)).toContain(
        'conversation.unread_count_changed'
      );
      expect(actionCable.events['conversation.unread_count_changed']).toBe(
        actionCable.onConversationUnreadCountChanged
      );
    });

    it('should refetch unread counts when unread count changes', () => {
      vi.useFakeTimers();
      vi.setSystemTime(new Date('2026-01-01T00:00:00Z'));
      mockRetryJitter(0.5);

      actionCable.onReceived({
        event: 'conversation.unread_count_changed',
        data: { account_id: 1 },
      });

      expect(mockDispatch).toHaveBeenCalledWith('conversationUnreadCounts/get');

      vi.advanceTimersByTime(37499);
      expect(mockDispatch).toHaveBeenCalledTimes(1);

      vi.advanceTimersByTime(1);
      expect(mockDispatch).toHaveBeenCalledTimes(2);
      expect(mockDispatch).toHaveBeenLastCalledWith(
        'conversationUnreadCounts/get'
      );
    });

    it('does not retry unread count changes when filtered counts are disabled', () => {
      vi.useFakeTimers();
      vi.setSystemTime(new Date('2026-01-01T00:00:00Z'));
      store.$store.getters[
        'accounts/isFeatureEnabledonAccount'
      ].mockImplementation(
        (_, featureFlag) =>
          featureFlag === FEATURE_FLAGS.CONVERSATION_UNREAD_COUNTS
      );

      actionCable.onReceived({
        event: 'conversation.unread_count_changed',
        data: { account_id: 1 },
      });

      expect(mockDispatch).toHaveBeenCalledTimes(1);

      vi.advanceTimersByTime(45000);
      expect(mockDispatch).toHaveBeenCalledTimes(1);
    });

    it('delays unread count refetch when a conversation is mentioned', () => {
      vi.useFakeTimers();
      vi.setSystemTime(new Date('2026-01-01T00:00:00Z'));

      const conversation = { id: 1, account_id: 1 };

      actionCable.onReceived({
        event: 'conversation.mentioned',
        data: conversation,
      });

      expect(mockDispatch).toHaveBeenCalledWith('addMentions', conversation);
      expect(mockDispatch).not.toHaveBeenCalledWith(
        'conversationUnreadCounts/get'
      );

      vi.advanceTimersByTime(4999);
      expect(mockDispatch).not.toHaveBeenCalledWith(
        'conversationUnreadCounts/get'
      );

      vi.advanceTimersByTime(1);
      expect(mockDispatch).toHaveBeenCalledWith('conversationUnreadCounts/get');
    });

    it('does not schedule mention unread count fetches when filtered counts are disabled', () => {
      vi.useFakeTimers();
      store.$store.getters[
        'accounts/isFeatureEnabledonAccount'
      ].mockImplementation(
        (_, featureFlag) =>
          featureFlag === FEATURE_FLAGS.CONVERSATION_UNREAD_COUNTS
      );

      const conversation = { id: 1, account_id: 1 };

      actionCable.onReceived({
        event: 'conversation.mentioned',
        data: conversation,
      });

      expect(mockDispatch).toHaveBeenCalledWith('addMentions', conversation);

      vi.advanceTimersByTime(45000);
      expect(mockDispatch).not.toHaveBeenCalledWith(
        'conversationUnreadCounts/get'
      );
    });

    it('retries mentioned unread counts after the backend refresh window', () => {
      vi.useFakeTimers();
      vi.setSystemTime(new Date('2026-01-01T00:00:00Z'));
      mockRetryJitter(0.5);

      actionCable.onReceived({
        event: 'conversation.mentioned',
        data: { id: 1, account_id: 1 },
      });

      const unreadCountFetches = () =>
        mockDispatch.mock.calls.filter(
          ([action]) => action === 'conversationUnreadCounts/get'
        );

      vi.advanceTimersByTime(5000);
      expect(unreadCountFetches()).toHaveLength(1);

      vi.advanceTimersByTime(32499);
      expect(unreadCountFetches()).toHaveLength(1);

      vi.advanceTimersByTime(1);
      expect(unreadCountFetches()).toHaveLength(2);
    });

    it('reschedules mentioned unread count retries for later invalidations', () => {
      vi.useFakeTimers();
      vi.setSystemTime(new Date('2026-01-01T00:00:00Z'));
      mockRetryJitter(0);

      const unreadCountFetches = () =>
        mockDispatch.mock.calls.filter(
          ([action]) => action === 'conversationUnreadCounts/get'
        );

      actionCable.onReceived({
        event: 'conversation.mentioned',
        data: { id: 1, account_id: 1 },
      });

      vi.advanceTimersByTime(5000);
      expect(unreadCountFetches()).toHaveLength(1);

      vi.advanceTimersByTime(10000);
      actionCable.onReceived({
        event: 'conversation.mentioned',
        data: { id: 1, account_id: 1 },
      });

      vi.advanceTimersByTime(5000);
      expect(unreadCountFetches()).toHaveLength(2);

      vi.advanceTimersByTime(10000);
      expect(unreadCountFetches()).toHaveLength(2);

      vi.advanceTimersByTime(15000);
      expect(unreadCountFetches()).toHaveLength(3);
    });

    it('refetches filtered unread counts after account cache invalidation', () => {
      vi.useFakeTimers();
      vi.setSystemTime(new Date('2026-01-01T00:00:00Z'));
      mockRetryJitter(0.5);

      const cacheKeys = {
        label: 'label-key',
        inbox: 'inbox-key',
        team: 'team-key',
      };
      const unreadCountFetches = () =>
        mockDispatch.mock.calls.filter(
          ([action]) => action === 'conversationUnreadCounts/get'
        );

      actionCable.onReceived({
        event: 'account.cache_invalidated',
        data: { account_id: 1, cache_keys: cacheKeys },
      });

      expect(mockDispatch).toHaveBeenCalledWith('labels/revalidate', {
        newKey: cacheKeys.label,
      });
      expect(mockDispatch).toHaveBeenCalledWith('inboxes/revalidate', {
        newKey: cacheKeys.inbox,
      });
      expect(mockDispatch).toHaveBeenCalledWith('teams/revalidate', {
        newKey: cacheKeys.team,
      });
      expect(unreadCountFetches()).toHaveLength(1);

      vi.advanceTimersByTime(37499);
      expect(unreadCountFetches()).toHaveLength(1);

      vi.advanceTimersByTime(1);
      expect(unreadCountFetches()).toHaveLength(2);
    });

    it('does not refetch unread counts after cache invalidation when filtered counts are disabled', () => {
      vi.useFakeTimers();
      store.$store.getters[
        'accounts/isFeatureEnabledonAccount'
      ].mockImplementation(
        (_, featureFlag) =>
          featureFlag === FEATURE_FLAGS.CONVERSATION_UNREAD_COUNTS
      );

      actionCable.onReceived({
        event: 'account.cache_invalidated',
        data: {
          account_id: 1,
          cache_keys: {
            label: 'label-key',
            inbox: 'inbox-key',
            team: 'team-key',
          },
        },
      });

      expect(mockDispatch).not.toHaveBeenCalledWith(
        'conversationUnreadCounts/get'
      );

      vi.advanceTimersByTime(45000);
      expect(mockDispatch).not.toHaveBeenCalledWith(
        'conversationUnreadCounts/get'
      );
    });

    it('does not refetch unread counts when unread count feature is disabled', () => {
      store.$store.getters[
        'accounts/isFeatureEnabledonAccount'
      ].mockReturnValue(false);

      actionCable.onReceived({
        event: 'conversation.unread_count_changed',
        data: { account_id: 1 },
      });

      expect(mockDispatch).not.toHaveBeenCalledWith(
        'conversationUnreadCounts/get'
      );
    });

    it('should throttle unread count refetches for repeated events', () => {
      vi.useFakeTimers();
      vi.setSystemTime(new Date('2026-01-01T00:00:00Z'));

      actionCable.onReceived({
        event: 'conversation.unread_count_changed',
        data: { account_id: 1 },
      });
      actionCable.onReceived({
        event: 'conversation.unread_count_changed',
        data: { account_id: 1 },
      });
      actionCable.onReceived({
        event: 'conversation.unread_count_changed',
        data: { account_id: 1 },
      });

      expect(mockDispatch).toHaveBeenCalledTimes(1);

      vi.advanceTimersByTime(4999);
      expect(mockDispatch).toHaveBeenCalledTimes(1);

      vi.advanceTimersByTime(1);
      expect(mockDispatch).toHaveBeenCalledTimes(2);
      expect(mockDispatch).toHaveBeenLastCalledWith(
        'conversationUnreadCounts/get'
      );
    });

    it('clears pending unread count refetch before immediate refetch', () => {
      vi.useFakeTimers();
      vi.setSystemTime(new Date('2026-01-01T00:00:00Z'));

      actionCable.onReceived({
        event: 'conversation.unread_count_changed',
        data: { account_id: 1 },
      });

      vi.advanceTimersByTime(1000);
      actionCable.onReceived({
        event: 'conversation.unread_count_changed',
        data: { account_id: 1 },
      });

      vi.setSystemTime(new Date('2026-01-01T00:00:06Z'));
      actionCable.onReceived({
        event: 'conversation.unread_count_changed',
        data: { account_id: 1 },
      });

      expect(mockDispatch).toHaveBeenCalledTimes(2);

      vi.advanceTimersByTime(4000);
      expect(mockDispatch).toHaveBeenCalledTimes(2);
    });
  });

  describe('scheduled message event handlers', () => {
    it.each([
      [
        'scheduled_message.created',
        'scheduledMessages/onScheduledMessageCreated',
      ],
      [
        'scheduled_message.updated',
        'scheduledMessages/onScheduledMessageUpdated',
      ],
      [
        'scheduled_message.deleted',
        'scheduledMessages/onScheduledMessageDeleted',
      ],
      [
        'recurring_scheduled_message.created',
        'recurringScheduledMessages/onRecurringScheduledMessageCreated',
      ],
      [
        'recurring_scheduled_message.updated',
        'recurringScheduledMessages/onRecurringScheduledMessageUpdated',
      ],
    ])(
      'dispatches %s only for the current account',
      (eventName, storeAction) => {
        const validData = { id: 10, account_id: 1, conversation_id: 42 };
        const foreignData = { id: 10, account_id: 99, conversation_id: 42 };

        actionCable.onReceived({ event: eventName, data: foreignData });
        expect(mockDispatch).not.toHaveBeenCalledWith(
          storeAction,
          expect.anything()
        );

        actionCable.onReceived({ event: eventName, data: validData });
        expect(mockDispatch).toHaveBeenCalledWith(storeAction, validData);
      }
    );
  });

  describe('notification.created', () => {
    it('emits SALES_TASK_DUE_NOTIFICATION on the event bus for sales_task_due notifications', () => {
      const notification = {
        id: 77,
        notification_type: 'sales_task_due',
        primary_actor_type: 'Psr::SalesTask',
        primary_actor_id: 12,
      };

      actionCable.onReceived({
        event: 'notification.created',
        data: { account_id: 1, notification },
      });

      expect(mockDispatch).toHaveBeenCalledWith(
        'notifications/addNotification',
        { account_id: 1, notification }
      );
      expect(emitter.emit).toHaveBeenCalledWith(
        BUS_EVENTS.SALES_TASK_DUE_NOTIFICATION,
        notification
      );
    });

    it('does not emit SALES_TASK_DUE_NOTIFICATION for other notification types', () => {
      const notification = {
        id: 78,
        notification_type: 'conversation_assignment',
        primary_actor_type: 'Conversation',
        primary_actor_id: 42,
      };

      actionCable.onReceived({
        event: 'notification.created',
        data: { account_id: 1, notification },
      });

      expect(mockDispatch).toHaveBeenCalledWith(
        'notifications/addNotification',
        { account_id: 1, notification }
      );
      expect(emitter.emit).not.toHaveBeenCalledWith(
        BUS_EVENTS.SALES_TASK_DUE_NOTIFICATION,
        expect.anything()
      );
    });
  });

  describe('psr_recap.updated', () => {
    it('registers the psr_recap.updated event handler', () => {
      expect(actionCable.events['psr_recap.updated']).toBe(
        actionCable.onPsrRecapUpdated
      );
    });

    it('dispatches psrRecap/upsert for the active account and ignores foreign accounts', () => {
      const recapData = {
        account_id: 1,
        conversation_id: 71,
        summary_text: 'Cliente busca passeio para Arraial em janeiro.',
        status: 'idle',
        generated_at: '2026-12-13T22:10:00Z',
        last_message_id: 9821,
        last_error: null,
      };

      actionCable.onReceived({
        event: 'psr_recap.updated',
        data: { ...recapData, account_id: 99 },
      });
      expect(mockDispatch).not.toHaveBeenCalledWith(
        'psrRecap/upsert',
        expect.anything()
      );

      actionCable.onReceived({
        event: 'psr_recap.updated',
        data: recapData,
      });
      expect(mockDispatch).toHaveBeenCalledWith('psrRecap/upsert', recapData);
    });

    it('commits SET_PSR_TRAVEL_DATES_PENDING_SUGGESTION without dispatching updateConversation', () => {
      const pendingSuggestion = {
        status: 'suggestion',
        source: 'auto_suggestion',
        conflict: false,
        confidence: 'medium',
        extracted: { data_de_chegada: '2027-01-10', fim_da_viagem: null },
      };

      actionCable.onReceived({
        event: 'psr_recap.updated',
        data: {
          account_id: 1,
          conversation_id: 71,
          status: 'idle',
          pending_travel_dates_suggestion: pendingSuggestion,
        },
      });

      expect(store.$store.commit).toHaveBeenCalledWith(
        'SET_PSR_TRAVEL_DATES_PENDING_SUGGESTION',
        {
          conversationId: 71,
          suggestion: pendingSuggestion,
        }
      );

      actionCable.onReceived({
        event: 'psr_recap.updated',
        data: {
          account_id: 1,
          conversation_id: 71,
          status: 'idle',
          pending_travel_dates_suggestion: null,
        },
      });

      expect(store.$store.commit).toHaveBeenCalledWith(
        'SET_PSR_TRAVEL_DATES_PENDING_SUGGESTION',
        {
          conversationId: 71,
          suggestion: null,
        }
      );
      expect(mockDispatch).not.toHaveBeenCalledWith(
        'updateConversation',
        expect.anything()
      );
    });
  });

  describe('whatsappGroupsSummary live refresh', () => {
    beforeEach(() => {
      vi.spyOn(
        DashboardAudioNotificationHelper,
        'onNewMessage'
      ).mockImplementation(() => {});
    });

    it('refreshes summary on group message.created when a groups inbox is enabled', () => {
      store.$store.getters['inboxes/getInboxes'] = [
        { id: 2, whatsapp_groups_enabled: true },
      ];

      actionCable.onReceived({
        event: 'message.created',
        data: {
          account_id: 1,
          id: 99,
          conversation_id: 50,
          conversation: { last_activity_at: 1700000000, whatsapp_group: true },
        },
      });

      expect(mockDispatch).toHaveBeenCalledWith('whatsappGroupsSummary/get');
    });

    it('does not refresh summary when no inbox has groups enabled', () => {
      store.$store.getters['inboxes/getInboxes'] = [
        { id: 2, whatsapp_groups_enabled: false },
      ];

      actionCable.onReceived({
        event: 'message.created',
        data: {
          account_id: 1,
          id: 100,
          conversation_id: 51,
          conversation: { last_activity_at: 1700000000, whatsapp_group: true },
        },
      });

      expect(mockDispatch).not.toHaveBeenCalledWith(
        'whatsappGroupsSummary/get'
      );
    });
  });
});
