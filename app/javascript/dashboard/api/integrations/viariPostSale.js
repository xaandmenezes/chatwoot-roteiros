/* global axios */
import ApiClient from '../ApiClient';

class ViariPostSaleAPI extends ApiClient {
  constructor() {
    super('viari_post_sale', { accountScoped: true });
  }

  async getFunnel(params = {}) {
    const { data } = await axios.get(this.url, { params });
    return data.data;
  }

  async getShift(params = {}) {
    const { data } = await axios.get(`${this.url}/shift`, { params });
    return data.data;
  }

  async syncLabels(params = {}) {
    const { data } = await axios.post(`${this.url}/sync_labels`, params);
    return data.data;
  }

  async markStage(payload) {
    const { data } = await axios.post(`${this.url}/mark`, payload);
    return data.data;
  }

  async sendManualMessage(payload) {
    const { data } = await axios.post(`${this.url}/send_message`, payload);
    return data.data;
  }

  async claimConversation(payload) {
    const { data } = await axios.post(`${this.url}/claim`, payload);
    return data.data;
  }
}

export default new ViariPostSaleAPI();
