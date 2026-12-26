import { frontendURL } from './URLHelper';
import AuthAPI from '../api/auth';
import BaseActionCableConnector from '../../shared/helpers/BaseActionCableConnector';
import DashboardAudioNotificationHelper from './AudioAlerts/DashboardAudioNotificationHelper';
import { BUS_EVENTS } from 'shared/constants/busEvents';
import { emitter } from 'shared/helpers/mitt';
import { useImpersonation } from 'dashboard/composables/useImpersonation';
import { useCallsStore } from 'dashboard/stores/calls';
import {
  applyOutboundAnswer,
  armOutboundRecorder,
  handleWhatsappRemoteEnd,
  isLocalWhatsappCall,
} from 'dashboard/composables/useWhatsappCallSession';
import { VOICE_CALL_PROVIDERS } from 'dashboard/helper/inbox';
import { markCallDismissed, isLocalCall } from 'dashboard/helper/voice';
import { VOICE_CALL_DIRECTION } from 'dashboard/components-next/message/constants';
import { FEATURE_FLAGS } from 'dashboard/featureFlags';

const { isImpersonating } = useImpersonation();
const UNREAD_COUNTS_REFETCH_THROTTLE_MS = 5000;
const WHATSAPP_GROUPS_SUMMARY_REFETCH_THROTTLE_MS = 1000;
const HANDOFF_ALERT_WINDOW_MS = 2500;
const FILTERED_UNREAD_COUNTS_REFRESH_RETRY_MS = 30000;
const FILTERED_UNREAD_COUNTS_REFRESH_RETRY_JITTER_MS = 15000;
const MENTION_UNREAD_COUNTS_REFETCH_DELAY_MS =
  UNREAD_COUNTS_REFETCH_THROTTLE_MS;
const getFilteredUnreadCountsRefreshRetryDelay = () =>
  FILTERED_UNREAD_COUNTS_REFRESH_RETRY_MS +
  Math.random() * FILTERED_UNREAD_COUNTS_REFRESH_RETRY_JITTER_MS;

class ActionCableConnector extends BaseActionCableConnector {
  constructor(app, pubsubToken) {
    const { websocketURL = '' } = window.chatwootConfig || {};
    super(app, pubsubToken, websocketURL, undefined, { trackActivity: true });
    this.CancelTyping = [];
    this.pendingHandoffAlerts = new Map();
    this.lastUnreadCountsFetchAt = null;
    this.unreadCountsFetchTimer = null;
    this.lastWhatsAppGroupsSummaryFetchAt = null;
    this.whatsappGroupsSummaryFetchTimer = null;
    this.mentionUnreadCountsFetchTimer = null;
    this.mentionUnreadCountsRetryTimer = null;
    this.filteredUnreadCountsRetryTimer = null;
    this.events = {
      'monitor.updated': this.onMonitorUpdated,
      'message.created': this.onMessageCreated,
      'message.updated': this.onMessageUpdated,
      'message.ryze_reactions_changed': this.onMessageRyzeReactionsChanged,
      'message.ryze_reaction_echo_removed': this.onRyzeReactionEchoRemoved,
      'conversation.created': this.onConversationCreated,
      'conversation.bot_handoff': this.onConversationBotHandoff,
      'conversation.status_changed': this.onStatusChange,
      'user:logout': this.onLogout,
      'page:reload': this.onReload,
      'assignee.changed': this.onAssigneeChanged,
      'team.changed': this.onTeamChanged,
      'conversation.typing_on': this.onTypingOn,
      'conversation.typing_off': this.onTypingOff,
      'conversation.contact_changed': this.onConversationContactChange,
      'presence.update': this.onPresenceUpdate,
      'contact.deleted': this.onContactDelete,
      'contact.updated': this.onContactUpdate,
      'conversation.mentioned': this.onConversationMentioned,
      'notification.created': this.onNotificationCreated,
      'notification.deleted': this.onNotificationDeleted,
      'notification.updated': this.onNotificationUpdated,
      'conversation.read': this.onConversationRead,
      'conversation.updated': this.onConversationUpdated,
      'conversation.whatsapp_group_access_changed':
        this.onWhatsAppGroupAccessChanged,
      'conversation.whatsapp_group_classification_changed':
        this.onWhatsAppGroupClassificationChanged,
      'conversation.unread_count_changed':
        this.onConversationUnreadCountChanged,
      'conversation.access_revoked': this.onConversationAccessRevoked,
      'inbox_member.access_changed': this.onReload,
      'account.cache_invalidated': this.onCacheInvalidate,
      'account.enrichment_completed': this.onEnrichmentCompleted,
      'account.billing_updated': this.onBillingUpdated,
      'copilot.message.created': this.onCopilotMessageCreated,
      // The store upserts by ID, so an updated approval card replaces the old one.
      'copilot.message.updated': this.onCopilotMessageCreated,
      'psr_recap.updated': this.onPsrRecapUpdated,
      'captain.playground.response': this.onCaptainPlaygroundResponse,
      'voice_call.incoming': this.onVoiceCallIncoming,
      'voice_call.accepted': this.onVoiceCallAccepted,
      'voice_call.outbound_connected': this.onVoiceCallOutboundConnected,
      'voice_call.outbound_accepted': this.onVoiceCallOutboundAccepted,
      'voice_call.ended': this.onVoiceCallEnded,
      'internal_chat.message_created': this.onInternalChatMessageCreated,
      'internal_chat.message_updated': this.onInternalChatMessageUpdated,
      'internal_chat.message_deleted': this.onInternalChatMessageDeleted,
      'internal_chat.reaction_updated': this.onInternalChatReactionUpdated,
      'internal_chat.poll_updated': this.onInternalChatPollUpdated,
      'internal_chat.channel_created': this.onInternalChatChannelCreated,
      'internal_chat.channel_updated': this.onInternalChatChannelUpdated,
      'internal_chat.channel_deleted': this.onInternalChatChannelDeleted,
      'internal_chat.member_added': this.onInternalChatMemberAdded,
      'internal_chat.member_removed': this.onInternalChatMemberRemoved,
      'internal_chat.typing': this.onInternalChatTyping,
      'scheduled_message.created': this.onScheduledMessageCreated,
      'scheduled_message.updated': this.onScheduledMessageUpdated,
      'scheduled_message.deleted': this.onScheduledMessageDeleted,
      'recurring_scheduled_message.created':
        this.onRecurringScheduledMessageCreated,
      'recurring_scheduled_message.updated':
        this.onRecurringScheduledMessageUpdated,
    };
  }

  onReconnect = () => {
    if (
      this.app.$store.getters['inboxes/getInboxes']?.some(
        inbox => inbox.assignment_restricted
      )
    ) {
      this.onReload();
      return;
    }
    this.fetchConversationUnreadCounts();
    this.throttledFetchWhatsAppGroupsSummary();
    emitter.emit(BUS_EVENTS.WEBSOCKET_RECONNECT);
  };

  // eslint-disable-next-line class-methods-use-this
  onMonitorUpdated = data => {
    emitter.emit(BUS_EVENTS.MONITOR_UPDATED, data);
  };

  // eslint-disable-next-line class-methods-use-this
  onDisconnected = () => {
    emitter.emit(BUS_EVENTS.WEBSOCKET_DISCONNECT);
  };

  isAValidEvent = data => {
    return this.app.$store.getters.getCurrentAccountId === data.account_id;
  };

  onMessageUpdated = data => {
    this.app.$store.dispatch('updateMessage', data);
  };

  onMessageRyzeReactionsChanged = data => {
    this.app.$store.commit('UPDATE_MESSAGE_RYZE_REACTIONS', data);
  };

  onRyzeReactionEchoRemoved = data => {
    if (!this.isAValidEvent(data)) return;

    this.app.$store.commit('REMOVE_RYZE_REACTION_ECHO', data);
  };

  onPresenceUpdate = data => {
    if (isImpersonating.value) return;
    this.app.$store.dispatch('contacts/updatePresence', data.contacts);
    this.app.$store.dispatch('agents/updatePresence', data.users);
    this.app.$store.dispatch('setCurrentUserAvailability', data.users);
    this.app.$store.dispatch(
      'setCurrentUserWorkPreferences',
      data.work_preferences
    );
  };

  onConversationContactChange = payload => {
    const { meta, id: conversationId, contact_labels: contactLabels } = payload;
    const sender = meta?.sender;
    if (conversationId) {
      this.app.$store.dispatch('updateConversationContact', {
        conversationId,
        ...sender,
        contactLabels,
      });
    }
  };

  onAssigneeChanged = payload => {
    const { id } = payload;
    if (id) {
      this.app.$store.dispatch('updateConversation', payload);
    }
    this.fetchConversationStats();
  };

  onTeamChanged = payload => {
    const { id } = payload;
    if (id) {
      this.app.$store.dispatch('updateConversation', payload);
    }
    this.fetchConversationStats();
    this.onConversationUnreadCountChanged();
  };

  onConversationCreated = data => {
    this.app.$store.dispatch('addConversation', data);
    this.fetchConversationStats();
    if (data?.whatsapp_group === true) {
      this.throttledFetchWhatsAppGroupsSummary();
    }
  };

  onConversationBotHandoff = data => {
    // Trust the handoff event, not its request's performer: a bot handoff can
    // run inside an agent-authenticated API request.
    const key = `${data.account_id}:${data.id}`;
    if (this.pendingHandoffAlerts.has(key)) return;

    // One fixed window lets the normal store absorb assignment/status updates,
    // even assignments delivered before the handoff. Duplicates do not extend it.
    // Late assignments intentionally do not resurrect alerts after this window.
    this.pendingHandoffAlerts.set(
      key,
      setTimeout(() => {
        this.pendingHandoffAlerts.delete(key);
        if (!this.isAValidEvent(data)) return;
        this.alertOnSettledHandoff(data);
      }, HANDOFF_ALERT_WINDOW_MS)
    );
  };

  alertOnSettledHandoff = handoff => {
    const stored = this.app.$store.getters.getConversationById(handoff.id);
    // Fall back to the handoff snapshot when local state is missing or older.
    const conversation =
      stored?.updated_at >= handoff.updated_at ? stored : handoff;
    if (conversation.status !== 'open') return;

    const { assignment, meta } = conversation;
    const hasAssignmentChange =
      assignment?.updated_at > handoff.updated_at ||
      meta?.assignee?.id !== handoff.meta?.assignee?.id ||
      meta?.assignee_type !== handoff.meta?.assignee_type;

    if (hasAssignmentChange) {
      // Unrelated updates (e.g. out-of-office messages) must not cancel alerts.
      // A changed owner needs a matching automatic assignment since the handoff,
      // even if a refreshed status payload exposes it before the assignment event.
      if (
        !assignment?.automatic ||
        assignment.updated_at < handoff.updated_at ||
        assignment.assignee_id !== meta?.assignee?.id ||
        assignment.assignee_type !== meta?.assignee_type
      ) {
        return;
      }
    }
    DashboardAudioNotificationHelper.onConversationBotHandoff(conversation);
  };

  disconnect() {
    this.pendingHandoffAlerts.forEach(clearTimeout);
    this.pendingHandoffAlerts.clear();
    this.clearWhatsAppGroupsSummaryFetchTimer();
    super.disconnect();
  }

  onConversationRead = data => {
    this.app.$store.dispatch('updateConversation', data);
    if (data?.whatsapp_group === true) {
      this.throttledFetchWhatsAppGroupsSummary();
    }
  };

  // eslint-disable-next-line class-methods-use-this
  onLogout = () => AuthAPI.logout();

  onMessageCreated = data => {
    if (this.app.$store.getters.isRemovedRyzeEcho?.(data.id)) return;

    const {
      conversation: { last_activity_at: lastActivityAt },
      conversation_id: conversationId,
    } = data;
    const existingChat =
      this.app.$store.getters.getConversationById?.(conversationId);
    const wasWaiting = existingChat?.waiting_initial_reply === true;
    DashboardAudioNotificationHelper.onNewMessage(data);
    this.app.$store.dispatch('addMessage', data);
    this.app.$store.dispatch('updateConversationLastActivity', {
      lastActivityAt,
      conversationId,
    });
    if (wasWaiting && existingChat?.waiting_initial_reply === false) {
      this.fetchConversationStats();
    }
    if (data?.conversation?.whatsapp_group === true) {
      this.throttledFetchWhatsAppGroupsSummary();
    }
  };

  // eslint-disable-next-line class-methods-use-this
  onReload = () => window.location.reload();

  onStatusChange = data => {
    this.app.$store.dispatch('updateConversation', data);
    this.fetchConversationStats();
    if (data?.whatsapp_group === true) {
      this.throttledFetchWhatsAppGroupsSummary();
    }
  };

  onConversationUpdated = data => {
    this.app.$store.dispatch('updateConversation', data);
    this.fetchConversationStats();
  };

  onConversationAccessRevoked = ({
    account_id: accountId,
    conversation_id: id,
    soft = false,
  }) => {
    const route = this.app.$store.state.route;
    if (Number(route?.params?.conversation_id) === id) {
      window.location.replace(frontendURL(`accounts/${accountId}/dashboard`));
      return;
    }
    if (soft) {
      this.app.$store.commit('DELETE_CONVERSATION', id);
      this.fetchConversationStats();
      this.onConversationUnreadCountChanged();
      return;
    }
    // Clear any cached notifications, search results and open contact history.
    this.onReload();
  };

  onWhatsAppGroupAccessChanged = ({ conversation_id: conversationId }) => {
    this.app.$store.dispatch('revalidateWhatsAppGroupAccess', conversationId);
    this.onConversationUnreadCountChanged();
  };

  onWhatsAppGroupClassificationChanged = ({ inbox_id: inboxId }) => {
    const inboxes = this.app.$store.getters['inboxes/getInboxes'] || [];
    if (
      inboxes.some(inbox => inbox.id === inboxId && inbox.assignment_restricted)
    ) {
      this.onReload();
      return;
    }
    this.app.$store.dispatch('refreshWhatsAppClassification', inboxId);
    this.onConversationUnreadCountChanged();
  };

  onConversationUnreadCountChanged = () => {
    this.refreshConversationUnreadCountsWithFilteredRetry();
    this.throttledFetchWhatsAppGroupsSummary();
  };

  refreshConversationUnreadCountsWithFilteredRetry = () => {
    this.throttledFetchConversationUnreadCounts();
    this.scheduleFilteredUnreadCountsRetry();
  };

  throttledFetchConversationUnreadCounts = () => {
    const now = Date.now();
    const elapsedTime = now - this.lastUnreadCountsFetchAt;

    if (
      this.lastUnreadCountsFetchAt === null ||
      elapsedTime >= UNREAD_COUNTS_REFETCH_THROTTLE_MS
    ) {
      this.clearUnreadCountsFetchTimer();
      this.fetchConversationUnreadCounts();
      return;
    }

    if (this.unreadCountsFetchTimer) return;

    this.unreadCountsFetchTimer = setTimeout(() => {
      this.unreadCountsFetchTimer = null;
      this.fetchConversationUnreadCounts();
    }, UNREAD_COUNTS_REFETCH_THROTTLE_MS - elapsedTime);
  };

  clearUnreadCountsFetchTimer = () => {
    if (!this.unreadCountsFetchTimer) return;

    clearTimeout(this.unreadCountsFetchTimer);
    this.unreadCountsFetchTimer = null;
  };

  hasWhatsAppGroupsInbox = () => {
    const inboxes = this.app.$store.getters['inboxes/getInboxes'] || [];
    return inboxes.some(inbox => inbox.whatsapp_groups_enabled);
  };

  throttledFetchWhatsAppGroupsSummary = () => {
    if (!this.hasWhatsAppGroupsInbox()) return;

    const now = Date.now();
    const elapsedTime =
      this.lastWhatsAppGroupsSummaryFetchAt === null
        ? WHATSAPP_GROUPS_SUMMARY_REFETCH_THROTTLE_MS
        : now - this.lastWhatsAppGroupsSummaryFetchAt;

    if (
      this.lastWhatsAppGroupsSummaryFetchAt === null ||
      elapsedTime >= WHATSAPP_GROUPS_SUMMARY_REFETCH_THROTTLE_MS
    ) {
      this.clearWhatsAppGroupsSummaryFetchTimer();
      this.fetchWhatsAppGroupsSummary();
      return;
    }

    if (this.whatsappGroupsSummaryFetchTimer) return;

    this.whatsappGroupsSummaryFetchTimer = setTimeout(() => {
      this.whatsappGroupsSummaryFetchTimer = null;
      this.fetchWhatsAppGroupsSummary();
    }, WHATSAPP_GROUPS_SUMMARY_REFETCH_THROTTLE_MS - elapsedTime);
  };

  clearWhatsAppGroupsSummaryFetchTimer = () => {
    if (!this.whatsappGroupsSummaryFetchTimer) return;

    clearTimeout(this.whatsappGroupsSummaryFetchTimer);
    this.whatsappGroupsSummaryFetchTimer = null;
  };

  fetchWhatsAppGroupsSummary = () => {
    if (!this.hasWhatsAppGroupsInbox()) return;

    this.lastWhatsAppGroupsSummaryFetchAt = Date.now();
    this.app.$store.dispatch('whatsappGroupsSummary/get');
  };

  scheduleMentionUnreadCountsFetch = () => {
    if (!this.isFilteredUnreadCountsEnabled()) return;

    // Mention invalidation runs through the async dispatcher, and stale snapshots
    // can be served until the filtered-count backend refresh window opens.
    this.scheduleUnreadCountsFetchAfter(
      'mentionUnreadCountsFetchTimer',
      MENTION_UNREAD_COUNTS_REFETCH_DELAY_MS
    );
    this.scheduleUnreadCountsFetchAfter(
      'mentionUnreadCountsRetryTimer',
      getFilteredUnreadCountsRefreshRetryDelay(),
      { reset: true }
    );
  };

  scheduleFilteredUnreadCountsRetry = () => {
    if (!this.isFilteredUnreadCountsEnabled()) return;

    // Filtered snapshots can intentionally stay stale until the backend
    // refresh window opens.
    this.scheduleUnreadCountsFetchAfter(
      'filteredUnreadCountsRetryTimer',
      getFilteredUnreadCountsRefreshRetryDelay(),
      { reset: true }
    );
  };

  scheduleUnreadCountsFetchAfter = (
    timerName,
    delay,
    { reset = false } = {}
  ) => {
    if (this[timerName]) {
      if (!reset) return;

      clearTimeout(this[timerName]);
    }

    this[timerName] = setTimeout(() => {
      this[timerName] = null;
      this.throttledFetchConversationUnreadCounts();
    }, delay);
  };

  fetchConversationUnreadCounts = () => {
    if (!this.isConversationUnreadCountsEnabled()) return;

    this.lastUnreadCountsFetchAt = Date.now();
    this.app.$store.dispatch('conversationUnreadCounts/get');
  };

  isConversationUnreadCountsEnabled = () => {
    const accountId = this.app.$store.getters.getCurrentAccountId;
    const isFeatureEnabled =
      this.app.$store.getters['accounts/isFeatureEnabledonAccount'];

    return isFeatureEnabled?.(
      accountId,
      FEATURE_FLAGS.CONVERSATION_UNREAD_COUNTS
    );
  };

  isFilteredUnreadCountsEnabled = () => {
    const accountId = this.app.$store.getters.getCurrentAccountId;
    const isFeatureEnabled =
      this.app.$store.getters['accounts/isFeatureEnabledonAccount'];

    return (
      isFeatureEnabled?.(accountId, FEATURE_FLAGS.CONVERSATION_UNREAD_COUNTS) &&
      isFeatureEnabled?.(accountId, FEATURE_FLAGS.UNREAD_COUNT_FOR_FILTERS)
    );
  };

  onTypingOn = ({ conversation, user }) => {
    const conversationId = conversation.id;

    this.clearTimer(conversationId);
    this.app.$store.dispatch('conversationTypingStatus/create', {
      conversationId,
      user,
    });
    this.initTimer({ conversation, user });
  };

  onTypingOff = ({ conversation, user }) => {
    const conversationId = conversation.id;

    this.clearTimer(conversationId);
    this.app.$store.dispatch('conversationTypingStatus/destroy', {
      conversationId,
      user,
    });
  };

  onConversationMentioned = data => {
    this.app.$store.dispatch('addMentions', data);
    this.scheduleMentionUnreadCountsFetch();
  };

  clearTimer = conversationId => {
    const timerEvent = this.CancelTyping[conversationId];

    if (timerEvent) {
      clearTimeout(timerEvent);
      this.CancelTyping[conversationId] = null;
    }
  };

  initTimer = ({ conversation, user }) => {
    const conversationId = conversation.id;
    // Turn off typing automatically after 30 seconds
    this.CancelTyping[conversationId] = setTimeout(() => {
      this.onTypingOff({ conversation, user });
    }, 30000);
  };

  // eslint-disable-next-line class-methods-use-this
  fetchConversationStats = () => {
    emitter.emit('fetch_conversation_stats');
  };

  onContactDelete = data => {
    this.app.$store.dispatch(
      'contacts/deleteContactThroughConversations',
      data.id
    );
    this.fetchConversationStats();
  };

  onContactUpdate = data => {
    this.app.$store.dispatch('contacts/updateContact', data);
  };

  onNotificationCreated = data => {
    this.app.$store.dispatch('notifications/addNotification', data);
    if (data?.notification?.notification_type === 'sales_task_due') {
      emitter.emit(BUS_EVENTS.SALES_TASK_DUE_NOTIFICATION, data.notification);
    }
  };

  onNotificationDeleted = data => {
    this.app.$store.dispatch('notifications/deleteNotification', data);
  };

  onNotificationUpdated = data => {
    this.app.$store.dispatch('notifications/updateNotification', data);
  };

  onCopilotMessageCreated = data => {
    this.app.$store.dispatch('copilotMessages/upsert', data);
  };

  onPsrRecapUpdated = data => {
    this.app.$store.dispatch('psrRecap/upsert', data);
    if (
      data &&
      Object.prototype.hasOwnProperty.call(
        data,
        'pending_travel_dates_suggestion'
      )
    ) {
      this.syncPsrPendingTravelDatesSuggestion(
        data.conversation_id,
        data.pending_travel_dates_suggestion
      );
    }
  };

  syncPsrPendingTravelDatesSuggestion = (conversationId, suggestion) => {
    if (typeof this.app.$store.commit !== 'function') return;

    this.app.$store.commit('SET_PSR_TRAVEL_DATES_PENDING_SUGGESTION', {
      conversationId: Number(conversationId),
      suggestion: suggestion || null,
    });
  };

  // eslint-disable-next-line class-methods-use-this
  onCaptainPlaygroundResponse = data => {
    emitter.emit(BUS_EVENTS.CAPTAIN_PLAYGROUND_RESPONSE, data);
  };

  onEnrichmentCompleted = () => {
    this.app.$store.dispatch('accounts/get', { silent: true });
  };

  onBillingUpdated = data => {
    this.app.$store.dispatch('accounts/get', {
      accountId: data.account_id,
      silent: true,
    });
  };

  onCacheInvalidate = data => {
    const keys = data.cache_keys;
    this.app.$store.dispatch('labels/revalidate', { newKey: keys.label });
    this.app.$store.dispatch('inboxes/revalidate', { newKey: keys.inbox });
    this.app.$store.dispatch('teams/revalidate', { newKey: keys.team });
    this.app.$store.dispatch('revalidateCannedResponses', {
      newKey: keys.canned_response,
    });

    if (this.isFilteredUnreadCountsEnabled()) {
      // Inbox/team/label visibility changes can change the accessible set used
      // by filtered unread counts even when no conversation row changes.
      this.refreshConversationUnreadCountsWithFilteredRetry();
    }
  };

  onVoiceCallIncoming = data => {
    if (data?.provider !== VOICE_CALL_PROVIDERS.WHATSAPP) return;
    // Defense in depth: the server already filters to online agent streams that
    // take calls, but if anything ever broadcasts to a broader stream (e.g.
    // account-wide), an agent who is not online or has turned calls off
    // shouldn't ring.
    if (!this.app.$store.getters.getCurrentUserReceivesCalls) return;

    useCallsStore().addCall({
      callSid: data.call_id,
      callId: data.id,
      conversationId: data.conversation_id,
      inboxId: data.inbox_id,
      callDirection: VOICE_CALL_DIRECTION.INBOUND,
      provider: VOICE_CALL_PROVIDERS.WHATSAPP,
      sdpOffer: data.sdp_offer,
      iceServers: data.ice_servers,
      recordingEnabled: data.recording_enabled !== false,
      caller: data.caller,
    });
  };

  // Inbound call accepted (in this tab or a sibling tab/window on the same
  // account, on either provider). Broadcast is account-wide, so drop the
  // ringing card everywhere except the tab that actually owns the now-active
  // call — removing an active call here would tear down its live WebRTC
  // session. Check isLocalWhatsappCall/isLocalCall (both set synchronously
  // before their respective accept/join API calls) rather than the store's
  // isActive flag, which this tab may not have set yet.
  // Mark dismissed regardless of locality: the ringing message.created for
  // this call is queued through ActionCableBroadcastJob and can still be
  // delivered after this (synchronous) broadcast, which would otherwise
  // re-add the call as ringing once it finally arrives.
  // eslint-disable-next-line class-methods-use-this
  onVoiceCallAccepted = data => {
    if (!data?.provider) return;
    markCallDismissed(data.call_id);
    const isLocal =
      data.provider === VOICE_CALL_PROVIDERS.WHATSAPP
        ? isLocalWhatsappCall(data.id)
        : isLocalCall(data.call_id);
    if (isLocal) return;
    useCallsStore().removeCall(data.call_id);
  };

  // `connect` is the WebRTC tunnel-ready signal (fires ~20s before pickup
  // for outbound). Apply the SDP answer so the handshake completes during
  // ringing, but stay non-active until `outbound_accepted` arrives.
  // eslint-disable-next-line class-methods-use-this
  onVoiceCallOutboundConnected = async data => {
    if (data?.provider !== VOICE_CALL_PROVIDERS.WHATSAPP || !data.sdp_answer)
      return;
    // Account-wide broadcast that can arrive before /initiate sets this tab's
    // call id. applyOutboundAnswer filters foreign calls and buffers the answer
    // until the id is known, so we must not drop it here on a null activeCallId.
    try {
      await applyOutboundAnswer(data.id, data.sdp_answer);
    } catch (_) {
      /* noop */
    }
  };

  // Real pickup signal — Meta sends status=ACCEPTED on the call when the
  // contact answers. Flip active (timer starts) and arm the recorder.
  // eslint-disable-next-line class-methods-use-this
  onVoiceCallOutboundAccepted = data => {
    if (data?.provider !== VOICE_CALL_PROVIDERS.WHATSAPP) return;
    const store = useCallsStore();
    if (!store.calls.some(c => c.callSid === data.call_id)) return;
    store.setCallActive(data.call_id);
    armOutboundRecorder();
  };

  // eslint-disable-next-line class-methods-use-this
  onVoiceCallEnded = async data => {
    if (!Object.values(VOICE_CALL_PROVIDERS).includes(data?.provider)) return;
    // A still-queued ringing message.created (see onVoiceCallAccepted) must not
    // resurrect a call that has already ended.
    markCallDismissed(data.call_id);
    // The store entry should always be removed for this account-wide broadcast,
    // but the WebRTC/recorder teardown must only run for the call this tab owns
    // — otherwise an unrelated agent's call ending would stop this tab's
    // recorder and upload its chunks against the wrong call id. For Twilio,
    // removeCall's own isActive check already scopes teardown to the owning
    // tab (via TwilioVoiceClient.endClientCall in teardownByProvider), so no
    // extra guard is needed here — only WhatsApp's recorder upload must be
    // awaited before the store entry (and its in-memory chunks) is wiped.
    if (
      data.provider === VOICE_CALL_PROVIDERS.WHATSAPP &&
      isLocalWhatsappCall(data.id)
    ) {
      // Await upload before removeCall — the store's sync teardown would otherwise
      // wipe the recorder chunks before they reach the server.
      try {
        await handleWhatsappRemoteEnd(data.id);
      } catch (_) {
        /* noop */
      }
    }
    useCallsStore().removeCall(data.call_id);
  };

  onInternalChatMessageCreated = data => {
    this.app.$store.dispatch('internalChat/onMessageCreated', data);
  };

  onInternalChatMessageUpdated = data => {
    this.app.$store.dispatch('internalChat/onMessageUpdated', data);
  };

  onInternalChatMessageDeleted = data => {
    this.app.$store.dispatch('internalChat/onMessageDeleted', data);
  };

  onInternalChatReactionUpdated = data => {
    this.app.$store.dispatch('internalChat/onReactionUpdated', data);
  };

  onInternalChatPollUpdated = data => {
    this.app.$store.dispatch('internalChat/onPollUpdated', data);
  };

  onInternalChatChannelCreated = data => {
    this.app.$store.dispatch('internalChat/onChannelCreated', data);
  };

  onInternalChatChannelUpdated = data => {
    this.app.$store.dispatch('internalChat/onChannelUpdated', data);
  };

  onInternalChatChannelDeleted = data => {
    this.app.$store.dispatch('internalChat/onChannelDeleted', data);
  };

  onInternalChatMemberAdded = data => {
    this.app.$store.dispatch('internalChat/onMemberAdded', data);
  };

  onInternalChatMemberRemoved = data => {
    this.app.$store.dispatch('internalChat/onMemberRemoved', data);
  };

  onInternalChatTyping = data => {
    this.app.$store.dispatch('internalChat/onTyping', data);
  };

  onScheduledMessageCreated = data => {
    if (!this.isAValidEvent(data)) return;
    this.app.$store.dispatch(
      'scheduledMessages/onScheduledMessageCreated',
      data
    );
  };

  onScheduledMessageUpdated = data => {
    if (!this.isAValidEvent(data)) return;
    this.app.$store.dispatch(
      'scheduledMessages/onScheduledMessageUpdated',
      data
    );
  };

  onScheduledMessageDeleted = data => {
    if (!this.isAValidEvent(data)) return;
    this.app.$store.dispatch(
      'scheduledMessages/onScheduledMessageDeleted',
      data
    );
  };

  onRecurringScheduledMessageCreated = data => {
    if (!this.isAValidEvent(data)) return;
    this.app.$store.dispatch(
      'recurringScheduledMessages/onRecurringScheduledMessageCreated',
      data
    );
  };

  onRecurringScheduledMessageUpdated = data => {
    if (!this.isAValidEvent(data)) return;
    this.app.$store.dispatch(
      'recurringScheduledMessages/onRecurringScheduledMessageUpdated',
      data
    );
  };
}

export default {
  init(store, pubsubToken) {
    return new ActionCableConnector({ $store: store }, pubsubToken);
  },
};
