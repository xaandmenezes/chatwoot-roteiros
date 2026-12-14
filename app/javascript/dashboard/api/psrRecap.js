/* global axios */
import ApiClient from './ApiClient';

class PsrRecapAPI extends ApiClient {
  constructor() {
    super('conversations', { accountScoped: true });
  }

  show(conversationId, { signal } = {}) {
    return axios.get(
      `${this.url}/${conversationId}/psr_recap`,
      signal ? { signal } : undefined
    );
  }

  refresh(conversationId, { signal } = {}) {
    return axios.post(
      `${this.url}/${conversationId}/psr_recap/refresh`,
      {},
      signal ? { signal } : undefined
    );
  }
}

export default new PsrRecapAPI();
