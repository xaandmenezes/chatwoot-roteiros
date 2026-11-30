/* global axios */
import ApiClient from './ApiClient';

class PsrFunnelTrackingAPI extends ApiClient {
  constructor() {
    super('psr', { accountScoped: true });
  }

  getStages() {
    return axios.get(`${this.url}/funnel_stages`);
  }

  createStage(funnelStage) {
    return axios.post(`${this.url}/funnel_stages`, {
      funnel_stage: funnelStage,
    });
  }

  updateStage(id, funnelStage) {
    return axios.patch(`${this.url}/funnel_stages/${id}`, {
      funnel_stage: funnelStage,
    });
  }

  deleteStage(id) {
    return axios.delete(`${this.url}/funnel_stages/${id}`);
  }

  reorderStages(orderedIds) {
    return axios.patch(`${this.url}/funnel_stages/reorder`, {
      ordered_ids: orderedIds,
    });
  }

  getMappings(mappingType) {
    const config = mappingType
      ? { params: { mapping_type: mappingType } }
      : undefined;
    return axios.get(`${this.url}/label_mappings`, config);
  }

  createMapping(labelMapping) {
    return axios.post(`${this.url}/label_mappings`, {
      label_mapping: labelMapping,
    });
  }

  updateMapping(id, labelMapping) {
    return axios.patch(`${this.url}/label_mappings/${id}`, {
      label_mapping: labelMapping,
    });
  }

  deleteMapping(id) {
    return axios.delete(`${this.url}/label_mappings/${id}`);
  }
}

export default new PsrFunnelTrackingAPI();
