/* global axios */

import ApiClient from './ApiClient';

export const STICKER_REQUEST_TIMEOUT_MS = 15_000;
export const STICKER_DELIVERY_TIMEOUT_MS = 30_000;
export const STICKER_UPLOAD_TIMEOUT_MS = 120_000;

class StickersAPI extends ApiClient {
  constructor() {
    super('stickers', { accountScoped: true });
  }

  get(params = {}) {
    return axios.get(this.url, {
      params,
      timeout: STICKER_REQUEST_TIMEOUT_MS,
    });
  }

  show(id) {
    return axios.get(`${this.url}/${id}`, {
      timeout: STICKER_REQUEST_TIMEOUT_MS,
    });
  }

  create(formData, onUploadProgress) {
    return axios.post(this.url, formData, {
      onUploadProgress,
      timeout: STICKER_UPLOAD_TIMEOUT_MS,
    });
  }

  update(id, formData, onUploadProgress) {
    return axios.patch(`${this.url}/${id}`, formData, {
      onUploadProgress,
      timeout: STICKER_UPLOAD_TIMEOUT_MS,
    });
  }

  archive(id) {
    return axios.post(`${this.url}/${id}/archive`, null, {
      timeout: STICKER_REQUEST_TIMEOUT_MS,
    });
  }

  unarchive(id) {
    return axios.post(`${this.url}/${id}/unarchive`, null, {
      timeout: STICKER_REQUEST_TIMEOUT_MS,
    });
  }

  updateSettings({ packName, packPublisher }) {
    return axios.patch(
      `${this.url}/settings`,
      {
        sticker_settings: {
          pack_name: packName,
          pack_publisher: packPublisher,
        },
      },
      { timeout: STICKER_REQUEST_TIMEOUT_MS }
    );
  }

  deliver({
    conversationId,
    stickerId,
    attemptKey,
    fileVersion,
    inReplyToId = null,
  }) {
    return axios.post(
      `${this.apiVersion}/accounts/${this.accountIdFromRoute}/conversations/${conversationId}/sticker_deliveries`,
      {
        sticker_delivery: {
          sticker_id: stickerId,
          attempt_key: attemptKey,
          file_version: fileVersion,
          in_reply_to: inReplyToId ?? null,
        },
      },
      { timeout: STICKER_DELIVERY_TIMEOUT_MS }
    );
  }

  saveFromMessage({
    conversationId,
    messageId,
    title,
    category = '',
    packName = '',
    packPublisher = '',
  }) {
    return axios.post(
      `${this.apiVersion}/accounts/${this.accountIdFromRoute}/conversations/${conversationId}/messages/${messageId}/save_sticker`,
      {
        sticker: {
          title,
          category,
          pack_name: packName,
          pack_publisher: packPublisher,
        },
      },
      { timeout: STICKER_DELIVERY_TIMEOUT_MS }
    );
  }
}

export default new StickersAPI();
