class ConversationBuilder
  pattr_initialize [:params!, :contact_inbox!, { user: nil }, { api_token_request: false }, { trusted_whatsapp_jid: nil }]

  SERVER_MANAGED_ADDITIONAL_ATTRIBUTES = %w[auto_reply captain_waiting_resolved_at].freeze
  CHANNEL_MANAGED_ADDITIONAL_ATTRIBUTES = {
    'Channel::Telegram' => %w[chat_id business_connection_id].freeze,
    'Channel::Tiktok' => %w[conversation_id tiktok_capabilities].freeze,
    'Channel::Whatsapp' => %w[call_permission_requests call_permission_requested_at call_permission_request_message_id].freeze
  }.freeze

  def perform
    look_up_exising_conversation || create_new_conversation
  end

  private

  def look_up_exising_conversation
    return unless @contact_inbox.inbox.lock_to_single_conversation?

    @contact_inbox.conversations.last
  end

  def create_new_conversation
    return ::Conversation.create!(conversation_params) unless Ryze::HistoryBinding.direct_inbox?(@contact_inbox.inbox)

    create_ryze_conversation
  end

  def create_ryze_conversation
    @contact_inbox.with_lock do
      attrs = conversation_params
      create_with_jid_fallback(attrs)
    end
  end

  def create_with_jid_fallback(attrs)
    ::Conversation.transaction(requires_new: true) { ::Conversation.create!(attrs) }
  rescue ActiveRecord::RecordNotUnique => e
    raise unless attrs[:additional_attributes]['whatsapp_jid'].present? && Ryze::WhatsappJid.duplicate_index_error?(e)

    ::Conversation.create!(attrs.merge(additional_attributes: attrs[:additional_attributes].except('whatsapp_jid')))
  end

  def conversation_params
    custom_attributes = params[:custom_attributes]&.permit! || {}
    status = params[:status].present? ? { status: params[:status] } : {}

    # TODO: temporary fallback for the old bot status in conversation, we will remove after couple of releases
    # commenting this out to see if there are any errors, if not we can remove this in subsequent releases
    # status = { status: 'pending' } if status[:status] == 'bot'
    {
      account_id: @contact_inbox.inbox.account_id,
      inbox_id: @contact_inbox.inbox_id,
      contact_id: @contact_inbox.contact_id,
      contact_inbox_id: @contact_inbox.id,
      additional_attributes: additional_attributes,
      custom_attributes: custom_attributes,
      snoozed_until: params[:snoozed_until],
      assignee_id: params[:assignee_id],
      team_id: params[:team_id]
    }.merge(status)
  end

  def additional_attributes
    filtered = filtered_additional_attributes
    attributes = Ryze::HistoryBinding.direct_inbox?(@contact_inbox.inbox) ? sanitize_ryze_additional_attributes(filtered) : filtered
    apply_trusted_whatsapp_jid(attributes)
  end

  def filtered_additional_attributes
    return {} unless params.key?(:additional_attributes)

    attributes = params.slice(:additional_attributes).permit(additional_attributes: {})[:additional_attributes]
    channel_attributes = CHANNEL_MANAGED_ADDITIONAL_ATTRIBUTES.fetch(@contact_inbox.inbox.channel_type, [])
    attributes.to_h.except(*SERVER_MANAGED_ADDITIONAL_ATTRIBUTES, *channel_attributes)
  end

  def sanitize_ryze_additional_attributes(filtered)
    sanitized = filtered.reject { |key, _| key == 'whatsapp_jid' || key.start_with?('ryze_') }
    jid = filtered['whatsapp_jid']
    sanitized['whatsapp_jid'] = jid if preserve_ryze_whatsapp_jid?(jid)
    sanitized
  end

  def apply_trusted_whatsapp_jid(attributes)
    jid = @trusted_whatsapp_jid
    return attributes if jid.blank?
    raise ActiveRecord::RecordInvalid, Conversation.new unless valid_ryze_whatsapp_jid?(jid) && !whatsapp_jid_conflict_in_inbox?(jid)

    attributes.merge('whatsapp_jid' => jid)
  end

  def preserve_ryze_whatsapp_jid?(jid)
    @api_token_request == true &&
      Ryze::OutboundDelivery.bridge_user?(@user || Current.user) &&
      valid_ryze_whatsapp_jid?(jid) &&
      !whatsapp_jid_conflict_in_inbox?(jid)
  end

  def valid_ryze_whatsapp_jid?(jid)
    jid.is_a?(String) && (jid.match?(Ryze::OutgoingEditEligibility::DIRECT_JID) || Ryze::GroupConversations.group_jid?(jid))
  end

  def whatsapp_jid_conflict_in_inbox?(jid)
    inbox = @contact_inbox.inbox
    scope = inbox.conversations.where(account_id: inbox.account_id)
    candidates = Ryze::WhatsappJid.expand_candidates(jid)
    return true if scope.where(Ryze::WhatsappJid.in_condition(candidates)).exists?

    scope.where(contact_id: @contact_inbox.contact_id).where(Ryze::WhatsappJid.present_condition).exists?
  end
end
