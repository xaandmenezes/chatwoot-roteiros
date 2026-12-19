/* global axios */
import ApiClient from '../ApiClient';

class TourInterestsAPI extends ApiClient {
  constructor() {
    super('conversations', { accountScoped: true });
  }

  get(conversationId, { signal } = {}) {
    return axios.get(
      `${this.url}/${conversationId}/tour_interests`,
      signal ? { signal } : undefined
    );
  }

  update(conversationId, tags) {
    return axios.patch(`${this.url}/${conversationId}/tour_interests`, {
      tags,
    });
  }

  importViari(conversationId) {
    return axios.post(
      `${this.url}/${conversationId}/tour_interests/import_viari`
    );
  }

  syncViari(conversationId, tags) {
    return axios.post(
      `${this.url}/${conversationId}/tour_interests/sync_viari`,
      { tags }
    );
  }
}

export default new TourInterestsAPI();
