/* global axios */
import ApiClient from './ApiClient';

class PsrSalesTasksAPI extends ApiClient {
  constructor() {
    super('psr/sales_tasks', { accountScoped: true });
  }

  getTasks(params = {}) {
    return axios.get(this.url, { params });
  }

  createTask(task) {
    return axios.post(this.url, {
      sales_task: task,
    });
  }

  updateTask(id, task) {
    return axios.patch(`${this.url}/${id}`, {
      sales_task: task,
    });
  }

  deleteTask(id) {
    return axios.delete(`${this.url}/${id}`);
  }

  completeTask(id) {
    return axios.post(`${this.url}/${id}/complete`);
  }

  reopenTask(id) {
    return axios.post(`${this.url}/${id}/reopen`);
  }

  getConversationTasks(conversationId, params = {}) {
    return axios.get(
      `${this.baseUrl()}/conversations/${conversationId}/sales_tasks`,
      { params }
    );
  }

  createConversationTask(conversationId, task) {
    return axios.post(
      `${this.baseUrl()}/conversations/${conversationId}/sales_tasks`,
      { sales_task: task }
    );
  }

  updateConversationTask(conversationId, taskId, task) {
    return axios.patch(
      `${this.baseUrl()}/conversations/${conversationId}/sales_tasks/${taskId}`,
      { sales_task: task }
    );
  }

  deleteConversationTask(conversationId, taskId) {
    return axios.delete(
      `${this.baseUrl()}/conversations/${conversationId}/sales_tasks/${taskId}`
    );
  }

  completeConversationTask(conversationId, taskId) {
    return axios.post(
      `${this.baseUrl()}/conversations/${conversationId}/sales_tasks/${taskId}/complete`
    );
  }

  reopenConversationTask(conversationId, taskId) {
    return axios.post(
      `${this.baseUrl()}/conversations/${conversationId}/sales_tasks/${taskId}/reopen`
    );
  }
}

export default new PsrSalesTasksAPI();
