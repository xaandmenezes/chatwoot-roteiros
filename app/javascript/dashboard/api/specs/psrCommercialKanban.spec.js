import psrCommercialKanbanAPI from '../psrCommercialKanban';
import ApiClient from '../ApiClient';

describe('#PsrCommercialKanbanAPI', () => {
  it('creates an account-scoped ApiClient instance for psr/commercial_kanban', () => {
    expect(psrCommercialKanbanAPI).toBeInstanceOf(ApiClient);
    expect(psrCommercialKanbanAPI.resource).toBe('psr/commercial_kanban');
    expect(psrCommercialKanbanAPI.options.accountScoped).toBe(true);
  });

  describe('API calls', () => {
    const originalAxios = window.axios;
    const originalPath = window.location.pathname;
    const axiosMock = {
      get: vi.fn(() => Promise.resolve({ data: {} })),
      post: vi.fn(() => Promise.resolve({ data: {} })),
      patch: vi.fn(() => Promise.resolve({ data: {} })),
      delete: vi.fn(() => Promise.resolve({ data: {} })),
    };

    beforeEach(() => {
      window.axios = axiosMock;
      window.history.pushState({}, '', '/app/accounts/42/commercial-kanban');
      vi.clearAllMocks();
    });

    afterEach(() => {
      window.axios = originalAxios;
      window.history.pushState({}, '', originalPath);
    });

    it('requests kanban board with filter params', () => {
      psrCommercialKanbanAPI.getBoard({
        status: 'open',
        temperature: 'quente',
        q: 'maria',
      });

      expect(axiosMock.get).toHaveBeenCalledWith(
        '/api/v1/accounts/42/psr/commercial_kanban',
        {
          params: {
            status: 'open',
            temperature: 'quente',
            q: 'maria',
          },
        }
      );
    });

    it('requests, creates, updates, deletes, and reorders stages', () => {
      psrCommercialKanbanAPI.getStages();
      expect(axiosMock.get).toHaveBeenCalledWith(
        '/api/v1/accounts/42/psr/commercial_kanban/stages'
      );

      const stagePayload = {
        name: 'Proposta Enviada',
        slug: 'proposta-enviada',
        role: 'open_quote',
        color: '#F59E0B',
        active: true,
      };
      psrCommercialKanbanAPI.createStage(stagePayload);
      expect(axiosMock.post).toHaveBeenCalledWith(
        '/api/v1/accounts/42/psr/commercial_kanban/stages',
        { funnel_stage: stagePayload }
      );

      psrCommercialKanbanAPI.updateStage(9, { name: 'Negociação Final' });
      expect(axiosMock.patch).toHaveBeenCalledWith(
        '/api/v1/accounts/42/psr/commercial_kanban/stages/9',
        { funnel_stage: { name: 'Negociação Final' } }
      );

      psrCommercialKanbanAPI.deleteStage(9);
      expect(axiosMock.delete).toHaveBeenCalledWith(
        '/api/v1/accounts/42/psr/commercial_kanban/stages/9'
      );

      psrCommercialKanbanAPI.reorderStages([3, 1, 2]);
      expect(axiosMock.patch).toHaveBeenCalledWith(
        '/api/v1/accounts/42/psr/commercial_kanban/stages/reorder',
        { ordered_ids: [3, 1, 2] }
      );
    });

    it('updates conversation funnel stage', () => {
      psrCommercialKanbanAPI.updateConversationStage(101, 12);
      expect(axiosMock.patch).toHaveBeenCalledWith(
        '/api/v1/accounts/42/conversations/101/funnel_stage',
        { stage_id: 12 }
      );

      psrCommercialKanbanAPI.updateConversationStage(101, null);
      expect(axiosMock.patch).toHaveBeenCalledWith(
        '/api/v1/accounts/42/conversations/101/funnel_stage',
        { stage_id: null }
      );
    });
  });
});
