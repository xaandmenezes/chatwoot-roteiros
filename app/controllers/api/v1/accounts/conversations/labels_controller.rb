class Api::V1::Accounts::Conversations::LabelsController < Api::V1::Accounts::Conversations::BaseController
  include LabelConcern

  def create
    super
    enqueue_psr_tag_attribution
  end

  private

  def model
    @model ||= @conversation
  end

  def permitted_params
    params.permit(:conversation_id, labels: [])
  end

  def enqueue_psr_tag_attribution
    return unless ENV['PSR_ATTRIBUTION_ENABLED'] == 'true'
    return if @conversation.psr_conversation_attribution.present?
    return if Psr::TagOriginResolver.resolve(@labels, account: Current.account).blank?

    Psr::ApplyTagAttributionJob.perform_later(@conversation.id)
  rescue ActiveJob::EnqueueError => e
    Rails.logger.warn("PSR tag attribution could not be queued (#{e.class})")
  end
end
