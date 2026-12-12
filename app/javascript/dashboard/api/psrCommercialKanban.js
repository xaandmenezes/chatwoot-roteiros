/* global axios */
import ApiClient from './ApiClient';

class PsrCommercialKanbanAPI extends ApiClient {
  constructor() {
    super('psr/commercial_kanban', { accountScoped: true });
  }

  getBoard(params = {}) {
    return axios.get(this.url, { params });
  }

  getStages() {
    return axios.get(`${this.url}/stages`);
  }

  createStage(funnelStage) {
    return axios.post(`${this.url}/stages`, {
      funnel_stage: funnelStage,
    });
  }

  updateStage(id, funnelStage) {
    return axios.patch(`${this.url}/stages/${id}`, {
      funnel_stage: funnelStage,
    });
  }

  deleteStage(id) {
    return axios.delete(`${this.url}/stages/${id}`);
  }

  reorderStages(orderedIds) {
    return axios.patch(`${this.url}/stages/reorder`, {
      ordered_ids: orderedIds,
    });
  }

  updateConversationStage(conversationId, stageId) {
    return axios.patch(
      `${this.baseUrl()}/conversations/${conversationId}/funnel_stage`,
      {
        stage_id: stageId,
      }
    );
  }
}

export default new PsrCommercialKanbanAPI();
