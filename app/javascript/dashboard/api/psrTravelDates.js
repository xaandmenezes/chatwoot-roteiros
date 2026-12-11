/* global axios */
import ApiClient from './ApiClient';

class PsrTravelDatesAPI extends ApiClient {
  constructor() {
    super('conversations', { accountScoped: true });
  }

  extract(conversationId) {
    return axios.post(`${this.url}/${conversationId}/travel_dates/extract`);
  }

  apply(conversationId, payload) {
    return axios.post(
      `${this.url}/${conversationId}/travel_dates/apply`,
      payload
    );
  }
}

export default new PsrTravelDatesAPI();
