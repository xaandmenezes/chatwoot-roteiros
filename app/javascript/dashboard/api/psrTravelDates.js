/* global axios */
import ApiClient from './ApiClient';

class PsrTravelDatesAPI extends ApiClient {
  constructor() {
    super('conversations', { accountScoped: true });
  }

  extract(conversationId, { signal } = {}) {
    return axios.post(
      `${this.url}/${conversationId}/travel_dates/extract`,
      {},
      { signal }
    );
  }

  apply(conversationId, payload, { signal } = {}) {
    return axios.post(
      `${this.url}/${conversationId}/travel_dates/apply`,
      payload,
      { signal }
    );
  }
}

export default new PsrTravelDatesAPI();
