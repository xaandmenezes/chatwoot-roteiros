import { describe, it, expect, vi, afterEach } from 'vitest';
import actions from '../actions';
import types from '../../../mutation-types';

describe('conversations #addMessage for unified WhatsApp groups', () => {
  afterEach(() => {
    vi.useRealTimers();
  });

  it('refreshes the operational list when an unseen WhatsApp group receives a message on home', async () => {
    vi.useFakeTimers();
    const commit = vi.fn();
    const dispatch = vi.fn();
    const state = {
      allConversations: [{ id: 2 }],
      conversationFilters: { whatsappScope: undefined },
    };
    const rootState = { route: { name: 'home' } };
    const message = {
      id: 1,
      message_type: 0,
      conversation_id: 9,
      conversation: { whatsapp_group: true },
    };

    actions.addMessage({ commit, dispatch, state, rootState }, message);
    await vi.runAllTimersAsync();

    expect(commit).toHaveBeenCalledWith(types.ADD_MESSAGE, message);
    expect(dispatch).toHaveBeenCalledWith('refreshWhatsAppQueue');
  });

  it('does not refresh when whatsappScope explicitly excludes groups', async () => {
    vi.useFakeTimers();
    const commit = vi.fn();
    const dispatch = vi.fn();
    const state = {
      allConversations: [],
      conversationFilters: { whatsappScope: 'inbox' },
    };
    const rootState = { route: { name: 'home' } };
    const message = {
      id: 2,
      message_type: 0,
      conversation_id: 10,
      conversation: { whatsapp_group: true },
    };

    actions.addMessage({ commit, dispatch, state, rootState }, message);
    await vi.runAllTimersAsync();

    expect(dispatch).not.toHaveBeenCalledWith('refreshWhatsAppQueue');
  });
});
