/* global axios */
import ApiClient from './ApiClient';

export const buildScheduledMessagePayload = (
  payload = {},
  jsonFields = ['template_params']
) => {
  if (payload instanceof FormData) {
    return payload;
  }

  const jsonFieldSet = new Set(jsonFields);
  const { attachment, ...rest } = payload;

  if (attachment) {
    const formData = new FormData();
    formData.append('attachment', attachment);

    Object.entries(rest).forEach(([key, value]) => {
      if (value === undefined || value === null) return;

      if (jsonFieldSet.has(key)) {
        const serialized =
          typeof value === 'string' ? value : JSON.stringify(value);
        formData.append(key, serialized);
        return;
      }

      formData.append(key, String(value));
    });

    return formData;
  }

  const jsonPayload = {};
  Object.entries(rest).forEach(([key, value]) => {
    if (value === undefined) return;
    if (jsonFieldSet.has(key) && typeof value === 'string') {
      try {
        jsonPayload[key] = JSON.parse(value);
      } catch {
        jsonPayload[key] = value;
      }
      return;
    }
    jsonPayload[key] = value;
  });

  return jsonPayload;
};

class ScheduledMessagesAPI extends ApiClient {
  constructor() {
    super('conversations', { accountScoped: true });
  }

  resourceUrl(conversationId) {
    return `${this.url}/${conversationId}/scheduled_messages`;
  }

  get(conversationId) {
    return axios.get(this.resourceUrl(conversationId));
  }

  create(conversationId, payload) {
    return axios.post(
      this.resourceUrl(conversationId),
      buildScheduledMessagePayload(payload, ['template_params'])
    );
  }

  update(conversationId, id, payload) {
    return axios.patch(
      `${this.resourceUrl(conversationId)}/${id}`,
      buildScheduledMessagePayload(payload, ['template_params'])
    );
  }

  cancel(conversationId, id, payload = {}) {
    return axios.post(
      `${this.resourceUrl(conversationId)}/${id}/cancel`,
      payload
    );
  }

  retry(conversationId, id) {
    return axios.post(`${this.resourceUrl(conversationId)}/${id}/retry`);
  }

  delete(conversationId, id) {
    return axios.delete(`${this.resourceUrl(conversationId)}/${id}`);
  }
}

export default new ScheduledMessagesAPI();
