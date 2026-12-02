class InternalChat::MessageCreateService
  USER_MENTION_REGEX = %r{mention://user/(\d+)/}

  pattr_initialize [:account!, :channel!, :sender!, :params!]

  def perform
    validate_payload!
    mentioned_ids = extract_mentioned_user_ids
    message = create_message_transaction(mentioned_ids)
    dispatch_message_created(message)
    InternalChat::NotificationService.new(message: message, mentioned_user_ids: mentioned_ids).perform
    message
  end

  private

  def validate_payload!
    return if params[:content].present? || params[:attachments].present? || params[:poll].present?

    message = channel.messages.new(account: account)
    message.errors.add(:content, I18n.t('errors.internal_chat.message_content_required'))
    raise ActiveRecord::RecordInvalid, message
  end

  def create_message_transaction(mentioned_ids)
    message = nil
    ActiveRecord::Base.transaction do
      ensure_public_channel_membership
      message = build_and_save_message(mentioned_ids)
      attach_files(message)
      create_poll(message) if params[:poll].present?
      update_sender_read_state(message)
      clear_sender_draft(message)
    end
    message
  end

  def ensure_public_channel_membership
    return unless channel.public_channel?

    channel.members.find_or_create_by!(user_id: sender.id)
  end

  def build_and_save_message(mentioned_ids)
    parent = resolved_parent
    channel.messages.create!(
      account: account,
      sender: sender,
      content: params[:content],
      content_type: params[:poll].present? ? :poll : :text,
      parent: parent,
      echo_id: params[:echo_id],
      content_attributes: build_content_attributes(mentioned_ids)
    )
  end

  def resolved_parent
    return nil if params[:parent_id].blank?

    channel.messages.find(params[:parent_id])
  end

  def build_content_attributes(mentioned_ids)
    conversation_ids = InternalChat::ConversationMentionService.extract_display_ids(params[:content])
    attributes = {}
    attributes['mentioned_user_ids'] = mentioned_ids if mentioned_ids.any?
    attributes['conversation_mention_ids'] = conversation_ids if conversation_ids.any?
    attributes
  end

  def extract_mentioned_user_ids
    content_ids = params[:content].to_s.scan(USER_MENTION_REGEX).flatten.map(&:to_i)
    explicit_ids = Array(params[:mentioned_user_ids]).map(&:to_i)
    candidate_ids = (content_ids + explicit_ids).uniq - [sender.id]
    return [] if candidate_ids.empty?

    account.account_users.where(user_id: candidate_ids).pluck(:user_id)
  end

  def attach_files(message)
    Array(params[:attachments]).each do |uploaded_file|
      next if uploaded_file.blank?

      attachment = message.attachments.new(
        account: account,
        file_type: detect_file_type(uploaded_file),
        extension: File.extname(uploaded_file.original_filename.to_s).delete_prefix('.').presence
      )
      attachment.file.attach(uploaded_file)
      attachment.save!
    end
  end

  def detect_file_type(uploaded_file)
    content_type = uploaded_file.try(:content_type).to_s
    return :image if content_type.start_with?('image/')
    return :audio if content_type.start_with?('audio/')
    return :video if content_type.start_with?('video/')

    :file
  end

  def create_poll(message)
    poll_params = params[:poll]
    poll = message.build_poll(
      question: poll_params[:question],
      multiple_choice: poll_params.fetch(:multiple_choice, false),
      public_results: poll_params.fetch(:public_results, true),
      allow_revote: poll_params.fetch(:allow_revote, true),
      expires_at: poll_params[:expires_at]
    )
    Array(poll_params[:options]).each_with_index do |option_text, index|
      text = option_text.is_a?(Hash) ? option_text[:text] : option_text
      poll.options.build(text: text, position: index)
    end
    poll.save!
  end

  def update_sender_read_state(message)
    membership = channel.membership_for(sender)
    membership&.update!(last_read_at: message.created_at)
  end

  def clear_sender_draft(message)
    channel.drafts.where(user_id: sender.id, parent_id: message.parent_id).destroy_all
  end

  def dispatch_message_created(message)
    Rails.configuration.dispatcher.dispatch(
      Events::Types::INTERNAL_CHAT_MESSAGE_CREATED,
      Time.zone.now,
      message: message,
      channel: channel
    )
  end
end
