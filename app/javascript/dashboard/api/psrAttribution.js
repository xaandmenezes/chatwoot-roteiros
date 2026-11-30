/* global axios */
import ApiClient from './ApiClient';

class PsrAttributionAPI extends ApiClient {
  constructor() {
    super('conversations', { accountScoped: true });
  }

  get(conversationId, { signal } = {}) {
    const config = signal ? { signal } : undefined;
    return axios.get(`${this.url}/${conversationId}/psr_attribution`, config);
  }
}

export default new PsrAttributionAPI();
