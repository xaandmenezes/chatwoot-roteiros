/* eslint no-console: 0 */
/* global axios */
import ApiClient from '../ApiClient';

const RYZE_ACTION_TIMEOUT_MS = 30_000;

function forwardTarget(target) {
  const destination = target.contact_inbox_id
    ? { contact_inbox_id: target.contact_inbox_id }
    : { conversation_display_id: target.id };
  return { ...destination, contact_id: target.contact_id };
}

export const buildCreatePayload = ({
  message,
  isPrivate,
  contentAttributes,
  echoId,
  files,
  ccEmails = '',
  bccEmails = '',
  toEmails = '',
  subject,
  templateParams,
  isVoiceMessage = false,
  voiceMessageAttachmentIndices,
  emailHtmlContent,
  forwardedAttachmentIds,
}) => {
  let payload;
  if (files && files.length !== 0) {
    payload = new FormData();
    if (message) {
      payload.append('content', message);
    }
    files.forEach(file => {
      payload.append('attachments[]', file);
    });
    payload.append('private', isPrivate);
    payload.append('echo_id', echoId);
    payload.append('cc_emails', ccEmails);
    payload.append('bcc_emails', bccEmails);

    if (toEmails) {
      payload.append('to_emails', toEmails);
    }
    if (subject) {
      payload.append('subject', subject);
    }
    if (contentAttributes) {
      payload.append('content_attributes', JSON.stringify(contentAttributes));
    }
    if (isVoiceMessage) {
      payload.append('is_voice_message', true);
    }
    voiceMessageAttachmentIndices?.forEach(index => {
      payload.append('voice_message_attachment_indices[]', index);
    });
    if (emailHtmlContent) {
      payload.append('email_html_content', emailHtmlContent);
    }
    forwardedAttachmentIds?.forEach(id => {
      payload.append('forwarded_attachment_ids[]', id);
    });
  } else {
    payload = {
      content: message,
      private: isPrivate,
      echo_id: echoId,
      content_attributes: contentAttributes,
      cc_emails: ccEmails,
      bcc_emails: bccEmails,
      to_emails: toEmails,
      subject,
      template_params: templateParams,
      email_html_content: emailHtmlContent,
      forwarded_attachment_ids: forwardedAttachmentIds,
    };
  }
  return payload;
};

class MessageApi extends ApiClient {
  constructor() {
    super('conversations', { accountScoped: true });
  }

  create({
    conversationId,
    message,
    private: isPrivate,
    contentAttributes,
    echo_id: echoId,
    files,
    ccEmails = '',
    bccEmails = '',
    toEmails = '',
    subject,
    templateParams,
    isVoiceMessage = false,
    voiceMessageAttachmentIndices,
    emailHtmlContent,
    forwardedAttachmentIds,
  }) {
    return axios({
      method: 'post',
      url: `${this.url}/${conversationId}/messages`,
      data: buildCreatePayload({
        message,
        isPrivate,
        contentAttributes,
        echoId,
        files,
        ccEmails,
        bccEmails,
        toEmails,
        subject,
        templateParams,
        isVoiceMessage,
        voiceMessageAttachmentIndices,
        emailHtmlContent,
        forwardedAttachmentIds,
      }),
    });
  }

  forwardTargets(conversationId, messageId, q) {
    return axios.get(
      `${this.url}/${conversationId}/messages/${messageId}/forward_targets`,
      {
        params: { q },
      }
    );
  }

  forward(conversationId, messageId, target) {
    return axios.post(
      `${this.url}/${conversationId}/messages/${messageId}/forward`,
      forwardTarget(target)
    );
  }

  forwardBatch(conversationId, messageIds, targets) {
    return axios.post(`${this.url}/${conversationId}/messages/forward_batch`, {
      message_ids: messageIds,
      targets: targets.map(forwardTarget),
    });
  }

  delete(conversationID, messageId) {
    return axios.delete(`${this.url}/${conversationID}/messages/${messageId}`);
  }

  deleteOnlyInChatwoot(conversationId, messageId) {
    return axios.post(
      `${this.url}/${conversationId}/messages/${messageId}/delete_only_in_chatwoot`,
      {},
      { timeout: RYZE_ACTION_TIMEOUT_MS }
    );
  }

  deleteForEveryone(conversationId, messageId) {
    return axios.post(
      `${this.url}/${conversationId}/messages/${messageId}/delete_for_everyone`,
      {},
      { timeout: RYZE_ACTION_TIMEOUT_MS }
    );
  }

  editContent(conversationId, messageId, content) {
    return axios.post(
      `${this.url}/${conversationId}/messages/${messageId}/edit_content`,
      { content },
      { timeout: RYZE_ACTION_TIMEOUT_MS }
    );
  }

  react(conversationId, messageId, emoji) {
    return axios.post(
      `${this.url}/${conversationId}/messages/${messageId}/reaction`,
      { emoji },
      { timeout: RYZE_ACTION_TIMEOUT_MS }
    );
  }

  retry(conversationID, messageId) {
    return axios.post(
      `${this.url}/${conversationID}/messages/${messageId}/retry`
    );
  }

  getPreviousMessages({ conversationId, after, before }) {
    const params = { before };
    if (after && Number(after) !== Number(before)) {
      params.after = after;
    }
    return axios.get(`${this.url}/${conversationId}/messages`, { params });
  }

  translateMessage(conversationId, messageId, targetLanguage) {
    return axios.post(
      `${this.url}/${conversationId}/messages/${messageId}/translate`,
      {
        target_language: targetLanguage,
      }
    );
  }

  autoTranslate(conversationId, messageIds) {
    return axios.post(`${this.url}/${conversationId}/messages/auto_translate`, {
      message_ids: messageIds,
    });
  }
}

export default new MessageApi();
