/* global axios */

import ApiClient from './ApiClient';

export const CATALOG_REQUEST_TIMEOUT_MS = 15_000;
export const CATALOG_DELIVERY_TIMEOUT_MS = 30_000;
export const CATALOG_UPLOAD_TIMEOUT_MS = 120_000;

class CatalogsAPI extends ApiClient {
  constructor() {
    super('catalogs', { accountScoped: true });
  }

  get(params = {}) {
    return axios.get(this.url, { params, timeout: CATALOG_REQUEST_TIMEOUT_MS });
  }

  show(id) {
    return axios.get(`${this.url}/${id}`, {
      timeout: CATALOG_REQUEST_TIMEOUT_MS,
    });
  }

  create(formData, onUploadProgress) {
    return axios.post(this.url, formData, {
      onUploadProgress,
      timeout: CATALOG_UPLOAD_TIMEOUT_MS,
    });
  }

  update(id, formData, onUploadProgress) {
    return axios.patch(`${this.url}/${id}`, formData, {
      onUploadProgress,
      timeout: CATALOG_UPLOAD_TIMEOUT_MS,
    });
  }

  archive(id) {
    return axios.post(`${this.url}/${id}/archive`, null, {
      timeout: CATALOG_REQUEST_TIMEOUT_MS,
    });
  }

  unarchive(id) {
    return axios.post(`${this.url}/${id}/unarchive`, null, {
      timeout: CATALOG_REQUEST_TIMEOUT_MS,
    });
  }

  deliver({ conversationId, catalogId, attemptKey, fileVersion }) {
    return axios.post(
      `${this.apiVersion}/accounts/${this.accountIdFromRoute}/conversations/${conversationId}/catalog_deliveries`,
      {
        catalog_delivery: {
          catalog_id: catalogId,
          attempt_key: attemptKey,
          file_version: fileVersion,
        },
      },
      { timeout: CATALOG_DELIVERY_TIMEOUT_MS }
    );
  }
}

export default new CatalogsAPI();
