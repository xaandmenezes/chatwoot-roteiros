/* global axios */
import ApiClient from './ApiClient';

class InternalChatAPI extends ApiClient {
  constructor() {
    super('internal_chat', { accountScoped: true });
  }

  getCategories() {
    return axios.get(`${this.url}/categories`);
  }

  createCategory(category) {
    return axios.post(`${this.url}/categories`, { category });
  }

  updateCategory(id, category) {
    return axios.patch(`${this.url}/categories/${id}`, { category });
  }

  deleteCategory(id) {
    return axios.delete(`${this.url}/categories/${id}`);
  }

  getChannels(params = {}) {
    return axios.get(`${this.url}/channels`, { params });
  }

  getChannel(id) {
    return axios.get(`${this.url}/channels/${id}`);
  }

  createChannel(channel) {
    return axios.post(`${this.url}/channels`, { channel });
  }

  updateChannel(id, channel) {
    return axios.patch(`${this.url}/channels/${id}`, { channel });
  }

  deleteChannel(id) {
    return axios.delete(`${this.url}/channels/${id}`);
  }

  createDM(userIds) {
    return axios.post(`${this.url}/channels/dm`, { user_ids: userIds });
  }

  joinChannel(id) {
    return axios.post(`${this.url}/channels/${id}/join`);
  }

  leaveChannel(id) {
    return axios.post(`${this.url}/channels/${id}/leave`);
  }

  markRead(id) {
    return axios.post(`${this.url}/channels/${id}/mark_read`);
  }

  updatePreferences(id, preferences) {
    return axios.patch(`${this.url}/channels/${id}/preferences`, preferences);
  }

  sendTyping(id, typing) {
    return axios.post(`${this.url}/channels/${id}/typing`, { typing });
  }

  getMembers(channelId) {
    return axios.get(`${this.url}/channels/${channelId}/members`);
  }

  addMembers(channelId, userIds) {
    return axios.post(`${this.url}/channels/${channelId}/members`, {
      user_ids: userIds,
    });
  }

  removeMember(channelId, userId) {
    return axios.delete(`${this.url}/channels/${channelId}/members/${userId}`);
  }

  getMessages(channelId, params = {}) {
    return axios.get(`${this.url}/channels/${channelId}/messages`, { params });
  }

  createMessage(
    channelId,
    { content, parentId = null, echoId = null, attachments = [], poll = null }
  ) {
    if (attachments.length > 0) {
      const formData = new FormData();
      if (content) formData.append('content', content);
      if (parentId) formData.append('parent_id', parentId);
      if (echoId) formData.append('echo_id', echoId);
      if (poll) formData.append('poll', JSON.stringify(poll));
      attachments.forEach(file => {
        formData.append('attachments[]', file);
      });
      return axios.post(`${this.url}/channels/${channelId}/messages`, formData);
    }

    const body = { content };
    if (parentId) body.parent_id = parentId;
    if (echoId) body.echo_id = echoId;
    if (poll) body.poll = poll;

    return axios.post(`${this.url}/channels/${channelId}/messages`, body);
  }

  updateMessage(channelId, messageId, { content }) {
    return axios.patch(
      `${this.url}/channels/${channelId}/messages/${messageId}`,
      { content }
    );
  }

  deleteMessage(channelId, messageId) {
    return axios.delete(
      `${this.url}/channels/${channelId}/messages/${messageId}`
    );
  }

  addReaction(channelId, messageId, emoji) {
    return axios.post(
      `${this.url}/channels/${channelId}/messages/${messageId}/reactions`,
      { emoji }
    );
  }

  removeReaction(channelId, messageId, emoji) {
    return axios.delete(
      `${this.url}/channels/${channelId}/messages/${messageId}/reactions`,
      { data: { emoji } }
    );
  }

  votePoll(pollId, optionIds) {
    return axios.post(`${this.url}/polls/${pollId}/vote`, {
      option_ids: optionIds,
    });
  }

  withdrawVote(pollId, optionId = null) {
    const data = optionId ? { option_id: optionId } : {};
    return axios.delete(`${this.url}/polls/${pollId}/vote`, { data });
  }

  getDrafts() {
    return axios.get(`${this.url}/drafts`);
  }

  saveDraft(channelId, { content, parentId = null }) {
    return axios.put(`${this.url}/channels/${channelId}/draft`, {
      content,
      parent_id: parentId,
    });
  }

  deleteDraft(channelId, { parentId = null } = {}) {
    return axios.delete(`${this.url}/channels/${channelId}/draft`, {
      data: { parent_id: parentId },
    });
  }

  search({ q, channelId = null }) {
    const params = { q };
    if (channelId) params.channel_id = channelId;
    return axios.get(`${this.url}/search`, { params });
  }
}

export default new InternalChatAPI();
