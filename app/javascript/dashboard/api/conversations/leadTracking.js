/* global axios */
import ApiClient from '../ApiClient';

class LeadTrackingAPI extends ApiClient {
  constructor() {
    super('conversations', { accountScoped: true });
  }

  get(conversationId) {
    return axios.get(`${this.url}/${conversationId}/lead_tracking`);
  }
}

export default new LeadTrackingAPI();
