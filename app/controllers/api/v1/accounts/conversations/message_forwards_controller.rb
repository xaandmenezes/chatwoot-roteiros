class Api::V1::Accounts::Conversations::MessageForwardsController < Api::V1::Accounts::Conversations::BaseController
  before_action :require_dashboard_user
  before_action :load_source, except: :batch

  def index
    query = params[:q]
    return head :unprocessable_entity unless query.is_a?(String) && query.strip.length.between?(2, 100)

    results = targets.search(query.strip)
    results.concat(targets.new_targets(query.strip)) if policy(@conversation.inbox).show? && policy(Contact).search?
    render json: results
  end

  def create
    target = params.permit(:conversation_display_id, :contact_id, :contact_inbox_id).to_h
    return head :unprocessable_entity unless valid_target?(target)

    forward_to(target, [@source.id])
    head :created
  rescue ActiveRecord::RecordInvalid
    head :unprocessable_entity
  rescue ActiveRecord::RecordNotFound, Pundit::NotAuthorizedError
    raise
  rescue StandardError => e
    log_forward_failure(target, e)
    render json: { contact_id: target[:contact_id], accepted: nil }, status: :accepted
  end

  def batch
    ids = params[:message_ids]
    recipients = normalized_recipients(params[:targets])
    return head :unprocessable_entity unless valid_batch?(ids, recipients)

    unique_ids = ids.uniq
    unique_targets = recipients.uniq { |target| target[:contact_id] }
    results = unique_targets.map { |target| forward_result(target, unique_ids) }
    render json: { results: results }
  end

  private

  def normalized_recipients(recipients)
    return recipients unless recipients.is_a?(Array)

    recipients.map { |target| target.respond_to?(:to_unsafe_h) ? target.to_unsafe_h : target }
  end

  def valid_batch?(ids, recipients)
    @conversation.inbox.api? && valid_message_ids?(ids) && valid_recipients?(recipients)
  end

  def valid_message_ids?(ids)
    ids.is_a?(Array) && ids.length.between?(1, 30) && ids.all? { |id| positive_integer?(id) }
  end

  def valid_recipients?(recipients)
    recipients.is_a?(Array) && recipients.length.between?(1, 5) && recipients.all? { |target| target.is_a?(Hash) && valid_target?(target) }
  end

  def forward_result(target, ids)
    recipient = target.slice(:conversation_display_id, :contact_id, :contact_inbox_id)
    forward_to(recipient, ids)
    { contact_id: recipient[:contact_id], accepted: ids.length }
  rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotFound, Pundit::NotAuthorizedError
    { contact_id: recipient[:contact_id], accepted: 0 }
  rescue StandardError => e
    log_forward_failure(recipient, e)
    { contact_id: recipient[:contact_id], accepted: nil }
  end

  def log_forward_failure(target, error)
    Rails.logger.error(
      "Message forward failed source_message_id=#{@source&.id} source_conversation_id=#{@conversation&.id} " \
      "destination_contact_id=#{target&.dig(:contact_id)} error=#{error.class.name}"
    )
  end

  def forward_to(target, ids)
    Conversation.transaction(requires_new: true) do
      destination = resolve_destination(target)
      authorize destination, :show?
      raise ActiveRecord::RecordInvalid, destination unless available_destination?(destination)

      Messages::ForwardService.new(@conversation, destination, Current.user).perform(ids)
    end
  end

  def require_dashboard_user
    head :forbidden unless dashboard_user?
  end

  def load_source
    @source = @conversation.messages.find(params[:id])
    head :unprocessable_entity unless @conversation.inbox.api? && Messages::ForwardService.available?(@source)
  end

  def valid_target?(target)
    target.keys.length == 2 && positive_integer?(target[:contact_id]) &&
      (positive_integer?(target[:conversation_display_id]) ^ positive_integer?(target[:contact_inbox_id]))
  end

  def positive_integer?(value)
    value.is_a?(Integer) && value.positive?
  end

  def targets
    @targets ||= Conversations::ForwardTargets.new(@conversation, Current.user)
  end

  def resolve_destination(target)
    if target.key?(:contact_inbox_id)
      authorize @conversation.inbox, :show?
      authorize Contact, :search?
      return targets.start!(target)
    end

    Current.account.conversations.find_by!(
      display_id: target[:conversation_display_id], inbox_id: @conversation.inbox_id, contact_id: target[:contact_id]
    )
  end

  def available_destination?(destination)
    destination.contact_id != @conversation.contact_id && !destination.contact.blocked? &&
      destination.can_reply? && Conversations::ForwardBinding.valid?(destination)
  end
end
