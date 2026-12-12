import psrSalesTasksAPI from '../psrSalesTasks';
import ApiClient from '../ApiClient';

describe('#PsrSalesTasksAPI', () => {
  it('creates an account-scoped ApiClient instance for psr/sales_tasks', () => {
    expect(psrSalesTasksAPI).toBeInstanceOf(ApiClient);
    expect(psrSalesTasksAPI.resource).toBe('psr/sales_tasks');
    expect(psrSalesTasksAPI.options.accountScoped).toBe(true);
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
      window.history.pushState({}, '', '/app/accounts/42/tasks');
      vi.clearAllMocks();
    });

    afterEach(() => {
      window.axios = originalAxios;
      window.history.pushState({}, '', originalPath);
    });

    it('performs account-wide sales task operations', () => {
      psrSalesTasksAPI.getTasks({ bucket: 'overdue' });
      expect(axiosMock.get).toHaveBeenCalledWith(
        '/api/v1/accounts/42/psr/sales_tasks',
        { params: { bucket: 'overdue' } }
      );

      const taskPayload = {
        title: 'Enviar orçamento',
        due_at: '2026-12-12T14:00:00Z',
        conversation_id: 55,
      };
      psrSalesTasksAPI.createTask(taskPayload);
      expect(axiosMock.post).toHaveBeenCalledWith(
        '/api/v1/accounts/42/psr/sales_tasks',
        { sales_task: taskPayload }
      );

      psrSalesTasksAPI.updateTask(7, { title: 'Atualizado' });
      expect(axiosMock.patch).toHaveBeenCalledWith(
        '/api/v1/accounts/42/psr/sales_tasks/7',
        { sales_task: { title: 'Atualizado' } }
      );

      psrSalesTasksAPI.completeTask(7);
      expect(axiosMock.post).toHaveBeenCalledWith(
        '/api/v1/accounts/42/psr/sales_tasks/7/complete'
      );

      psrSalesTasksAPI.reopenTask(7);
      expect(axiosMock.post).toHaveBeenCalledWith(
        '/api/v1/accounts/42/psr/sales_tasks/7/reopen'
      );

      psrSalesTasksAPI.deleteTask(7);
      expect(axiosMock.delete).toHaveBeenCalledWith(
        '/api/v1/accounts/42/psr/sales_tasks/7'
      );
    });

    it('performs conversation-scoped sales task operations', () => {
      psrSalesTasksAPI.getConversationTasks(88, { scope: 'all' });
      expect(axiosMock.get).toHaveBeenCalledWith(
        '/api/v1/accounts/42/conversations/88/sales_tasks',
        { params: { scope: 'all' } }
      );

      const payload = {
        title: 'Ligar para cliente',
        due_at: '2026-12-12T15:00Z',
      };
      psrSalesTasksAPI.createConversationTask(88, payload);
      expect(axiosMock.post).toHaveBeenCalledWith(
        '/api/v1/accounts/42/conversations/88/sales_tasks',
        { sales_task: payload }
      );

      psrSalesTasksAPI.updateConversationTask(88, 3, { title: 'Novo título' });
      expect(axiosMock.patch).toHaveBeenCalledWith(
        '/api/v1/accounts/42/conversations/88/sales_tasks/3',
        { sales_task: { title: 'Novo título' } }
      );

      psrSalesTasksAPI.completeConversationTask(88, 3);
      expect(axiosMock.post).toHaveBeenCalledWith(
        '/api/v1/accounts/42/conversations/88/sales_tasks/3/complete'
      );

      psrSalesTasksAPI.reopenConversationTask(88, 3);
      expect(axiosMock.post).toHaveBeenCalledWith(
        '/api/v1/accounts/42/conversations/88/sales_tasks/3/reopen'
      );

      psrSalesTasksAPI.deleteConversationTask(88, 3);
      expect(axiosMock.delete).toHaveBeenCalledWith(
        '/api/v1/accounts/42/conversations/88/sales_tasks/3'
      );
    });
  });
});
