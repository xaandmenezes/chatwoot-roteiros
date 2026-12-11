/* global axios */
import ApiClient from './ApiClient';

class PsrCopilotAPI extends ApiClient {
  constructor() {
    super('conversations', { accountScoped: true });
  }

  getState(conversationId) {
    return axios.get(`${this.url}/${conversationId}/psr_copilot`);
  }

  sendMessage(conversationId, payload) {
    return axios.post(
      `${this.url}/${conversationId}/psr_copilot/messages`,
      payload
    );
  }

  deleteThread(conversationId, threadId) {
    return axios.delete(
      `${this.url}/${conversationId}/psr_copilot/threads/${threadId}`
    );
  }

  createPrivateNote(conversationId, content) {
    return axios.post(
      `${this.url}/${conversationId}/psr_copilot/private_note`,
      { content }
    );
  }
}

export default new PsrCopilotAPI();
