import actions from '../actions';
import { mutations } from '../index';
import types from '../../../mutation-types';
import ConversationApi from '../../../../api/inbox/conversation';

vi.mock('../../../../api/inbox/conversation', () => ({
  default: {
    updateCustomAttributes: vi.fn(),
    deleteCustomAttributes: vi.fn(),
  },
}));

describe('conversations store customAttributes and funnel stage sync', () => {
  beforeEach(() => {
    vi.clearAllMocks();
  });

  it('commits replace: true on updateCustomAttributes even when merge: true so cleared keys are removed', async () => {
    const state = {
      allConversations: [
        {
          id: 42,
          custom_attributes: {
            temperatura_lead: 'quente',
            origem: 'instagram',
          },
        },
      ],
    };

    ConversationApi.updateCustomAttributes.mockResolvedValue({
      data: {
        custom_attributes: {
          origem: 'instagram',
        },
      },
    });

    const commit = vi.fn((mutationType, payload) => {
      mutations[mutationType](state, payload);
    });

    await actions.updateCustomAttributes(
      { commit },
      {
        conversationId: 42,
        customAttributes: { temperatura_lead: '' },
        merge: true,
      }
    );

    expect(ConversationApi.updateCustomAttributes).toHaveBeenCalledWith({
      conversationId: 42,
      customAttributes: { temperatura_lead: '' },
      merge: true,
    });
    expect(commit).toHaveBeenCalledWith(
      types.UPDATE_CONVERSATION_CUSTOM_ATTRIBUTES,
      {
        conversationId: 42,
        customAttributes: { origem: 'instagram' },
        replace: true,
      }
    );
    expect(state.allConversations[0].custom_attributes).toEqual({
      origem: 'instagram',
    });
    expect(
      Object.hasOwn(
        state.allConversations[0].custom_attributes,
        'temperatura_lead'
      )
    ).toBe(false);
  });

  it('updates psr_funnel_stage_id on conversation via UPDATE_CONVERSATION_FUNNEL_STAGE', () => {
    const state = {
      allConversations: [{ id: 42, psr_funnel_stage_id: 1 }],
    };

    mutations.UPDATE_CONVERSATION_FUNNEL_STAGE(state, {
      conversationId: 42,
      stageId: 5,
    });
    expect(state.allConversations[0].psr_funnel_stage_id).toBe(5);

    mutations.UPDATE_CONVERSATION_FUNNEL_STAGE(state, {
      conversationId: 42,
      stageId: null,
    });
    expect(state.allConversations[0].psr_funnel_stage_id).toBeNull();
  });

  it('updates and clears psr_travel_dates_pending_suggestion without replacing the conversation', () => {
    const originalAttrs = { tag: 'vip' };
    const state = {
      allConversations: [{ id: 42, additional_attributes: originalAttrs }],
    };
    const suggestion = {
      status: 'suggestion',
      source: 'auto_suggestion',
      conflict: false,
      extracted: { data_de_chegada: '2027-01-10', fim_da_viagem: null },
    };

    mutations[types.SET_PSR_TRAVEL_DATES_PENDING_SUGGESTION](state, {
      conversationId: 42,
      suggestion: null,
    });
    expect(state.allConversations[0].additional_attributes).toBe(originalAttrs);

    mutations[types.SET_PSR_TRAVEL_DATES_PENDING_SUGGESTION](state, {
      conversationId: 42,
      suggestion,
    });
    expect(state.allConversations[0].additional_attributes).toEqual({
      tag: 'vip',
      psr_travel_dates_pending_suggestion: suggestion,
    });

    mutations[types.SET_PSR_TRAVEL_DATES_PENDING_SUGGESTION](state, {
      conversationId: 42,
      suggestion: null,
    });
    expect(state.allConversations[0].additional_attributes).toEqual({
      tag: 'vip',
    });
  });
});
