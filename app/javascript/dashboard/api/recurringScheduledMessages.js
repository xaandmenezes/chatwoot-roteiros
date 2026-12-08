/* global axios */
import ApiClient from './ApiClient';
import { buildScheduledMessagePayload } from './scheduledMessages';

const RECURRING_JSON_FIELDS = ['recurrence_rule', 'template_params'];

class RecurringScheduledMessagesAPI extends ApiClient {
  constructor() {
    super('conversations', { accountScoped: true });
  }

  resourceUrl(conversationId) {
    return `${this.url}/${conversationId}/recurring_scheduled_messages`;
  }

  get(conversationId) {
    return axios.get(this.resourceUrl(conversationId));
  }

  create(conversationId, payload) {
    return axios.post(
      this.resourceUrl(conversationId),
      buildScheduledMessagePayload(payload, RECURRING_JSON_FIELDS)
    );
  }

  update(conversationId, id, payload) {
    return axios.patch(
      `${this.resourceUrl(conversationId)}/${id}`,
      buildScheduledMessagePayload(payload, RECURRING_JSON_FIELDS)
    );
  }

  cancel(conversationId, id, payload = {}) {
    return axios.post(
      `${this.resourceUrl(conversationId)}/${id}/cancel`,
      payload
    );
  }

  delete(conversationId, id) {
    return axios.delete(`${this.resourceUrl(conversationId)}/${id}`);
  }
}

export default new RecurringScheduledMessagesAPI();
