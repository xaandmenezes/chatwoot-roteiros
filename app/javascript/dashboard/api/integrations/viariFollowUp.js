/* global axios */
import ApiClient from '../ApiClient';

class ViariFollowUpAPI extends ApiClient {
  constructor() {
    super('viari_follow_up', { accountScoped: true });
  }

  async getFunnel(params = {}) {
    const { data } = await axios.get(this.url, { params });
    return data.data;
  }

  async getConversationPreview(conversationId) {
    const { data } = await axios.get(`${this.url}/conversation_preview`, {
      params: { conversation_id: conversationId },
    });
    return data.data;
  }

  async sendManualMessage(payload) {
    const { data } = await axios.post(`${this.url}/send_message`, payload);
    return data.data;
  }

  async dismissConversation(payload) {
    const { data } = await axios.post(`${this.url}/dismiss`, payload);
    return data.data;
  }
}

export default new ViariFollowUpAPI();
