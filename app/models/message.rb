# == Schema Information
#
# Table name: messages
#
#  id                        :integer          not null, primary key
#  additional_attributes     :jsonb
#  content                   :text
#  content_attributes        :json
#  content_type              :integer          default("text"), not null
#  external_source_ids       :jsonb
#  message_type              :integer          not null
#  private                   :boolean          default(FALSE), not null
#  processed_message_content :text
#  sender_type               :string
#  sentiment                 :jsonb
#  status                    :integer          default("sent")
#  created_at                :datetime         not null
#  updated_at                :datetime         not null
#  account_id                :integer          not null
#  conversation_id           :integer          not null
#  inbox_id                  :integer          not null
#  sender_id                 :bigint
#  source_id                 :text
#
# Indexes
#
#  idx_messages_account_content_created                 (account_id,content_type,created_at)
#  index_messages_on_account_created_type               (account_id,created_at,message_type)
#  index_messages_on_account_id                         (account_id)
#  index_messages_on_account_id_and_inbox_id            (account_id,inbox_id)
#  index_messages_on_additional_attributes_campaign_id  (((additional_attributes -> 'campaign_id'::text))) USING gin
#  index_messages_on_content                            (content) USING gin
#  index_messages_on_conversation_account_type_created  (conversation_id,account_id,message_type,created_at)
#  index_messages_on_conversation_id                    (conversation_id)
#  index_messages_on_created_at                         (created_at)
#  index_messages_on_inbox_id                           (inbox_id)
#  index_messages_on_sender_and_created                 (sender_type,sender_id,created_at)
#  index_messages_on_source_id                          (source_id)
#

class Message < ApplicationRecord
  searchkick callbacks: false if ChatwootApp.advanced_search_allowed?

  include MessageFilterHelpers
  include Liquidable
  include ScheduledMessageHandler
  NUMBER_OF_PERMITTED_ATTACHMENTS = 15
  INCOMING_ATTACHMENT_FINGERPRINT_KEY = 'incoming_attachment_fingerprint'.freeze
  BOT_SENDER_TYPES = %w[AgentBot Captain::Assistant].freeze

  TEMPLATE_PARAMS_SCHEMA = {
    'type': 'object',
    'properties': {
      'template_params': {
        'type': 'object',
        'properties': {
          'name': { 'type': 'string' },
          'category': { 'type': 'string' },
          'language': { 'type': 'string' },
          'namespace': { 'type': 'string' },
          'content_mode': { 'type': 'string', 'enum': %w[raw_template rendered] },
          'processed_params': { 'type': 'object' }
        },
        'required': %w[name]
      }
    }
  }.to_json.freeze

  before_validation :ensure_content_type
  before_validation :prevent_message_flooding, if: :will_save_change_to_conversation_id?
  before_save :ensure_processed_message_content
  before_save :ensure_in_reply_to

  validates :account_id, presence: true
  validates :inbox_id, presence: true
  validates :conversation_id, presence: true
  validates_with ContentAttributeValidator
  validates_with JsonSchemaValidator,
                 schema: TEMPLATE_PARAMS_SCHEMA,
                 attribute_resolver: ->(record) { record.additional_attributes }

  validates :content_type, presence: true
  validates :content, length: { maximum: 150_000 }
  validates :processed_message_content, length: { maximum: 150_000 }

  # when you have a temperory id in your frontend and want it echoed back via action cable
  attr_accessor :echo_id
  # Transient flag used to skip waiting_since clearing for specific bot/system messages.
  attr_accessor :preserve_waiting_since
  # Transient flag used to skip callbacks/hooks on historical sync imports.
  attr_accessor :historical_import

  def historical_import?
    historical_import == true || additional_attributes&.fetch('ryze_historical_sync', false) == true
  end

  def historical_media_pending?
    historical_import? && !deleted && additional_attributes.key?(Ryze::HistoricalSync::MediaAttacher::PENDING_KEY)
  end

  def historical_event_data
    { historical_import: true, historical_media_pending: historical_media_pending? }
  end

  def suppress_ryze_bridge_event?
    (historical_import? && inbox.api?) || Ryze::MessageDeletion.suppress_bridge_event?(self)
  end

  enum :message_type, { incoming: 0, outgoing: 1, activity: 2, template: 3 }
  enum :content_type, {
    text: 0,
    input_text: 1,
    input_textarea: 2,
    input_email: 3,
    input_select: 4,
    cards: 5,
    form: 6,
    article: 7,
    incoming_email: 8,
    input_csat: 9,
    integrations: 10,
    sticker: 11,
    voice_call: 12
  }
  enum :status, { sent: 0, delivered: 1, read: 2, failed: 3 }
  # [:submitted_email, :items, :submitted_values] : Used for bot message types
  # [:email] : Used by conversation_continuity incoming email messages
  # [:in_reply_to] : Used to reply to a particular tweet in threads
  # [:deleted] : Used to denote whether the message was deleted by the agent
  # [:external_created_at] : Can specify if the message was created at a different timestamp externally
  # [:external_error : Can specify if the message creation failed due to an error at external API
  # [:data] : Used for structured content types such as voice_call
  store :content_attributes, accessors: [:submitted_email, :items, :submitted_values, :email, :in_reply_to, :deleted,
                                         :external_created_at, :story_sender, :story_id, :external_error,
                                         :translations, :translation_failed, :translation_provider, :source_language,
                                         :in_reply_to_external_id,
                                         :is_unsupported, :data], coder: JSON

  store :external_source_ids, accessors: [:slack], coder: JSON, prefix: :external_source_id

  scope :created_since, ->(datetime) { where('created_at > ?', datetime) }
  scope :without_history_imports, -> { where(not_historical_condition) }
  scope :history_imports, -> { where(arel_table[:additional_attributes].contains({ ryze_historical_sync: true })) }

  def self.not_historical_condition
    key = Arel::Nodes.build_quoted('ryze_historical_sync')
    Arel::Nodes::InfixOperation.new('->>', arel_table[:additional_attributes], key).is_distinct_from('true')
  end
  scope :chat, -> { where.not(message_type: :activity).where(private: false) }
  scope :non_activity_messages, -> { where.not(message_type: :activity).reorder('created_at desc') }
  scope :today, -> { where("date_trunc('day', created_at) = ?", Date.current) }
  scope :not_forwarded, -> { where("(messages.content_attributes #>> '{}')::jsonb -> 'forwarded_message_id' IS NULL") }
  scope :voice_calls, -> { where(content_type: :voice_call) }
  scope :without_missed_call_messages, lambda {
    where(Arel::Nodes::InfixOperation.new('->>', arel_table[:additional_attributes], Arel::Nodes.build_quoted('missed_call_message')).eq(nil))
  }

  # TODO: Get rid of default scope
  # https://stackoverflow.com/a/1834250/939299
  # if you want to change order, use `reorder`
  default_scope { order(created_at: :asc) }

  belongs_to :account
  belongs_to :inbox
  belongs_to :conversation
  belongs_to :sender, polymorphic: true, optional: true

  has_many :attachments, dependent: :destroy, autosave: true, before_add: :validate_attachments_limit
  has_one :customer_revocation, class_name: 'MessageRevocation', inverse_of: :message, dependent: :destroy
  has_one :csat_survey_response, dependent: :destroy_async
  has_one :scheduled_message, dependent: :nullify
  has_many :held_scheduled_messages, class_name: 'ScheduledMessage', foreign_key: :held_by_message_id,
                                     inverse_of: :held_by_message, dependent: :nullify
  has_many :notifications, as: :primary_actor, dependent: :destroy_async

  after_create_commit :execute_after_create_commit_callbacks

  after_update_commit :dispatch_update_event
  after_commit :reindex_for_search, if: :should_index?, on: [:create, :update]

  # Only confirmed channel edits use this path. Status receipts and internal
  # updates continue to publish their ordinary message update event.
  def update_edited_content!(revision:, **attributes)
    update!(**attributes)
    if saved_change_to_content? && !deleted && !Current.executed_by.is_a?(AutomationRule)
      AutomationRules::MessageEditedJob.perform_later(self, revision, content, Time.current)
    end
    true
  end

  # A translation provider can finish after the contact edits or revokes the source text.
  def with_current_content(original_content)
    with_lock { yield if !deleted && content == original_content }
  end

  # Enterprise records the actor and request address for dashboard deletions.
  def mark_deleted_by_agent!(additional_attributes: nil, **_audit_context)
    mark_deleted!(additional_attributes: additional_attributes)
  end

  def mark_deleted!(by_customer: false, additional_attributes: nil)
    with_lock do
      return if by_customer && deleted

      self.additional_attributes = additional_attributes if additional_attributes
      update_customer_revocation_archive(by_customer)

      # Preserve the forward marker so replies to a deleted forward stay out of this conversation.
      attributes = content_attributes.slice('forwarded_message_id').merge(deleted: true)
      attributes[:deleted_by_customer] = true if by_customer
      update!(content: I18n.t('conversations.messages.deleted'), content_type: :text, content_attributes: attributes)
      attachments.destroy_all
    end
  end

  def channel_token
    @token ||= inbox.channel.try(:page_access_token)
  end

  def incoming_attachment_fingerprint
    additional_attributes&.[](INCOMING_ATTACHMENT_FINGERPRINT_KEY)
  end

  def attachments_event_data(webhook: false)
    files = incoming_attachment_fingerprint ? attachments.sort_by(&:id) : attachments
    webhook ? files.map(&:webhook_event_data) : files.map(&:push_event_data)
  end

  def push_event_data
    data = attributes.symbolize_keys.merge(
      created_at: created_at.to_i,
      message_type: message_type_before_type_cast,
      conversation_id: conversation&.display_id,
      conversation: conversation.present? ? conversation_push_event_data : nil
    )
    data[:echo_id] = echo_id if echo_id.present?
    data.merge!(historical_event_data) if historical_import?
    data[:attachments] = attachments_event_data if attachments.present?
    data[:additional_attributes] = public_additional_attributes
    merge_sender_attributes(data)
  end

  def deleted_by_customer?
    content_attributes['deleted_by_customer'] == true
  end

  def ryze_editable?(conversation: nil)
    eligibility = Ryze::OutgoingEditEligibility.new(self, conversation: conversation)
    eligibility.permitted? && !eligibility.expired?
  end

  def agent_view_data(data, conversation: self.conversation, viewer: nil)
    data = data.merge(ryze_reaction_data(conversation: conversation))
    data = data.merge(ryze_delete_scopes: true) if Ryze::OutgoingEditEligibility.pilot_conversation?(conversation)
    if data[:ryze_delete_scopes] && (!viewer || sender_id == viewer.id) && ryze_editable?(conversation: conversation)
      return data.merge(can_edit_content: true)
    end

    deleted_by_customer? ? agent_revocation_data(data) : data
  end

  def ryze_reaction_data(conversation: self.conversation, unique_source_ids: nil)
    return {} unless Ryze::MessageReactions.pilot?(conversation) && Ryze::MessageReactions.target?(self)

    reactions = Ryze::MessageReactions.new(self)
    data = { can_react: Ryze::MessageReactions.sendable?(self, conversation: conversation, unique_source_ids: unique_source_ids) }
    data[:ryze_reactions] = reactions.payload.fetch(:ryze_reactions) if reactions.state.present?
    data
  end

  # ActiveRecord::Store wraps the JSON column in serialized JSON.
  def self.content_attributes_json
    serialized = Arel::Nodes::InfixOperation.new('#>>', arel_table[:content_attributes], Arel::Nodes.build_quoted('{}'))
    Arel::Nodes::NamedFunction.new('CAST', [Arel::Nodes::Grouping.new(serialized).as('jsonb')])
  end

  def referenced_in_conversation?
    attributes = self.class.content_attributes_json
    references = %w[in_reply_to forwarded_message_id].map do |attribute|
      Arel::Nodes::InfixOperation.new('->>', attributes, Arel::Nodes.build_quoted(attribute)).eq(id.to_s)
    end
    conversation.messages.where(references.reduce(&:or)).exists?
  end

  def agent_revocation_data(data)
    revocation = customer_revocation
    return data unless revocation

    attributes = (data[:content_attributes] || content_attributes).slice('forwarded_message_id', :forwarded_message_id)
    attributes['deleted'] = true
    attributes['deleted_by_customer'] = true
    attributes['edited'] = true if revocation.edited?

    data.merge(content: revocation.content, processed_message_content: revocation.content, content_type: 'text',
               content_attributes: attributes)
  end

  def conversation_push_event_data
    {
      assignee_id: conversation.assignee_id,
      unread_count: conversation.unread_incoming_messages.count,
      last_activity_at: conversation.last_activity_at.to_i,
      contact_inbox: { source_id: conversation.contact_inbox.source_id }
    }
  end

  def merge_sender_attributes(data)
    data[:sender] = sender.push_event_data if sender && !sender.is_a?(AgentBot)
    data[:sender] = sender.push_event_data(inbox) if sender.is_a?(AgentBot)
    data
  end

  # The widget learns only that a contact sent the message, not the contact's stored details
  def widget_sender_data
    return { type: 'contact' } if sender.is_a?(Contact)

    sender.push_event_data
  end

  # The widget renders the whole message and forwards it to the host page, so the payload stays whole
  # and only a contact sender loses its stored details. Pass a built push_event_data to skip building it again.
  def widget_push_event_data(data = push_event_data)
    sender.is_a?(Contact) ? data.merge(sender: widget_sender_data) : data
  end

  def webhook_push_event_data
    data = push_event_data.merge(
      content: Messages::WebhookContentNormalizer.normalize(content),
      processed_message_content: Messages::WebhookContentNormalizer.normalize(processed_message_content)
    )
    data[:attachments] = attachments_event_data(webhook: true) if attachments.present?
    data
  end

  def webhook_data
    data = {
      account: account.webhook_data,
      additional_attributes: public_additional_attributes,
      content_attributes: content_attributes,
      content_type: content_type,
      content: webhook_content,
      conversation: conversation.webhook_data,
      created_at: created_at,
      id: id,
      inbox: inbox.webhook_data,
      message_type: message_type,
      private: private,
      sender: sender.try(:webhook_data),
      source_id: source_id
    }
    data[:attachments] = attachments_event_data(webhook: true) if attachments.present?
    data
  end

  def public_additional_attributes
    attributes_without_keys(additional_attributes, [Ryze::MessageReactions::KEY, Ryze::AudioDelivery::STATUS_KEY])
  end
  private :public_additional_attributes

  def attributes_without_keys(attributes, keys)
    return attributes unless attributes&.keys&.intersect?(keys)

    attributes.except(*keys)
  end
  private :attributes_without_keys

  # Method to get content with survey URL for outgoing channel delivery
  def outgoing_content
    MessageContentPresenter.new(self).outgoing_content
  end

  # Raw content with survey URL (no markdown rendering) for webhook consumers
  def webhook_content
    MessageContentPresenter.new(self).webhook_content
  end

  def email_notifiable_message?
    return false if private?
    return false if %w[outgoing template].exclude?(message_type)
    return false if template? && %w[input_csat text].exclude?(content_type)

    true
  end

  def forwarded?
    content_attributes['forwarded_message_id'].present?
  end

  def auto_reply_email?
    return false unless incoming_email? || inbox.email?

    content_attributes.dig(:email, :auto_reply) == true
  end

  def valid_first_reply?
    return false unless human_response? && !private?
    return false if conversation.first_reply_created_at.present?
    return false if conversation.messages.outgoing
                                .where.not(sender_type: BOT_SENDER_TYPES)
                                .where.not(private: true)
                                .not_forwarded
                                .where("(additional_attributes->'campaign_id') is null")
                                .where("(additional_attributes->>'#{Ryze::OutboundDelivery::MIRROR_KEY}') IS DISTINCT FROM 'true'")
                                .count > 1

    true
  end

  def save_story_info(story_info)
    self.content_attributes = content_attributes.merge(
      {
        story_id: story_info['id'],
        story_sender: inbox.channel.instagram_id,
        story_url: story_info['url']
      }
    )
    save!
  end

  def send_update_event
    Rails.configuration.dispatcher.dispatch(MESSAGE_UPDATED, Time.zone.now, message: self, performed_by: Current.executed_by,
                                                                            previous_changes: public_previous_changes)
  end

  def public_previous_changes
    changes = previous_changes
    attributes = changes['additional_attributes']
    return changes unless attributes

    # Option (a): keep Ryze::AudioDelivery::STATUS_KEY in previous_changes because
    # WebhookListener#suppress_audio_metadata_echo? reads it here to suppress bridge echo webhooks.
    changes.merge('additional_attributes' => attributes.map { |value| attributes_without_keys(value, [Ryze::MessageReactions::KEY]) })
  end
  private :public_previous_changes

  def should_index?
    return false unless ChatwootApp.advanced_search_allowed?
    return false unless incoming? || outgoing?
    # For Chatwoot Cloud:
    #   - Enable indexing only if the account is paid.
    #   - The `advanced_search_indexing` feature flag is used only in the cloud.
    #
    # For Self-hosted:
    #   - Adding an extra feature flag here would cause confusion.
    #   - If the user has configured Elasticsearch, enabling `advanced_search`
    #     should automatically work without any additional flags.
    return false if ChatwootApp.chatwoot_cloud? && !account.feature_enabled?('advanced_search_indexing')

    true
  end

  def search_data
    Messages::SearchDataPresenter.new(self).search_data
  end

  # Returns message content suitable for LLM consumption
  # Falls back to audio transcription or attachment placeholder when content is nil
  def content_for_llm
    Psr::Ai::MessageContent.text_for(self)
  end

  private

  def update_customer_revocation_archive(by_customer)
    if by_customer
      create_customer_revocation!(content: content, edited: content_attributes['edited'] == true) if content.present?
    elsif deleted_by_customer?
      customer_revocation&.destroy!
    end
  end

  def prevent_message_flooding
    # Added this to cover the validation specs in messages
    # We can revisit and see if we can remove this later
    return if historical_import? || conversation.blank?

    # there are cases where automations can result in message loops, we need to prevent such cases.
    if conversation.messages.where('created_at >= ?', 1.minute.ago).count >= Limits.conversation_message_per_minute_limit
      Rails.logger.error "Too many message: Account Id - #{account_id} : Conversation id - #{conversation_id}"
      errors.add(:base, 'Too many messages')
    end
  end

  def ensure_processed_message_content
    text_content_quoted = content_attributes.dig(:email, :text_content, :quoted)
    html_content_quoted = content_attributes.dig(:email, :html_content, :quoted)

    message_content = text_content_quoted || html_content_quoted || content
    self.processed_message_content = message_content&.truncate(150_000)
  end

  # fetch the in_reply_to message and set the external id
  def ensure_in_reply_to
    in_reply_to = content_attributes[:in_reply_to]
    in_reply_to_external_id = content_attributes[:in_reply_to_external_id]

    Messages::InReplyToMessageBuilder.new(
      message: self,
      in_reply_to: in_reply_to,
      in_reply_to_external_id: in_reply_to_external_id
    ).perform
  end

  def ensure_content_type
    self.content_type ||= Message.content_types[:text]
  end

  def execute_after_create_commit_callbacks
    if historical_import?
      preserve_latest_conversation_activity
      return
    end

    # rails issue with order of active record callbacks being executed https://github.com/rails/rails/issues/20911
    assign_default_team_on_incoming_message
    reopen_conversation
    mark_pending_conversation_as_open_for_human_response
    set_conversation_activity
    dispatch_create_events
    send_reply
    execute_message_template_hooks
    update_contact_activity
  end

  def preserve_latest_conversation_activity
    table = Conversation.arel_table
    activity = Arel::Nodes::NamedFunction.new('COALESCE', [table[:last_activity_at], table[:created_at]])
    scope = Conversation.where(id: conversation_id, account_id: account_id)
    # Compare and update atomically, without firing live conversation callbacks for history.
    scope.where(activity.lt(created_at)).update_all(last_activity_at: created_at, updated_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
  end

  def update_contact_activity
    sender.update(last_activity_at: DateTime.now) if sender.is_a?(Contact)
  end

  def update_waiting_since
    clear_waiting_since_on_outgoing_response if conversation.waiting_since.present? && !private
    set_waiting_since_on_incoming_message
  end

  def clear_waiting_since_on_outgoing_response
    if human_response?
      Rails.configuration.dispatcher.dispatch(
        REPLY_CREATED, Time.zone.now, waiting_since: conversation.waiting_since, message: self
      )
      conversation.update(waiting_since: nil)
      return
    end

    # Bot responses also clear waiting_since (simpler than checking on next customer message)
    conversation.update(waiting_since: nil) if bot_response? && !preserve_waiting_since
  end

  def set_waiting_since_on_incoming_message
    # Set waiting_since when customer sends a message (if currently blank)
    conversation.update(waiting_since: created_at) if incoming? && conversation.waiting_since.blank?
  end

  def human_response?
    # if the sender is not a user, it's not a human response
    # if automation rule id is present, it's not a human response
    # if campaign id is present, it's not a human response
    # external echo messages are responses sent from the native app (WhatsApp Business, Instagram)
    # forwarded emails go to a third party, not to the contact
    outgoing? &&
      !forwarded? &&
      content_attributes['automation_rule_id'].blank? &&
      additional_attributes['campaign_id'].blank? &&
      !automated_native_mirror_reply? &&
      (sender.is_a?(User) || content_attributes['external_echo'].present?)
  end

  def automated_native_mirror_reply?
    return @automated_native_mirror_reply if defined?(@automated_native_mirror_reply)

    @automated_native_mirror_reply = compute_automated_native_mirror_reply
  end

  def compute_automated_native_mirror_reply
    return false unless Ryze::OutboundDelivery.native_mirror?(self)

    prior_public_messages = conversation.messages.reorder(created_at: :desc, id: :desc)
                                        .where(private: false, message_type: %i[incoming outgoing])
                                        .where.not(id: id)
    return false unless prior_public_messages.first&.incoming?

    prior_outgoing = prior_public_messages_in_current_episode(prior_public_messages).where(message_type: :outgoing).first
    prior_outgoing.nil? || !Ryze::OutboundDelivery.native_mirror?(prior_outgoing)
  end

  def prior_public_messages_in_current_episode(relation)
    reopened_at = conversation.status_changed_at
    return relation unless reopened_at.present? && reopened_at > conversation.created_at + 1.second

    episode_start = reopened_at.change(usec: 0)
    created_at >= episode_start ? relation.where(created_at: episode_start..) : relation
  end

  def bot_response?
    # Check if this is a response from AgentBot or Captain::Assistant
    outgoing? && sender_type.in?(BOT_SENDER_TYPES)
  end

  def dispatch_create_events
    Rails.configuration.dispatcher.dispatch(MESSAGE_CREATED, Time.zone.now, message: self, performed_by: Current.executed_by)

    if valid_first_reply?
      Rails.configuration.dispatcher.dispatch(FIRST_REPLY_CREATED, Time.zone.now, message: self, performed_by: Current.executed_by)
      conversation.update(first_reply_created_at: created_at, waiting_since: nil)
    else
      update_waiting_since
      notify_waiting_initial_reply_change
    end
  end

  def notify_waiting_initial_reply_change
    return unless outgoing? && !private? && automated_native_mirror_reply?

    conversation.dispatch_conversation_updated_event if Conversations::WaitingInitialReply.match?(conversation)
  end

  def dispatch_update_event
    # ref: https://github.com/rails/rails/issues/44500
    # we want to skip the update event if the message is not updated
    return if previous_changes.blank?
    # Moving a failed media retry to the back of the queue changes no visible fields.
    return if historical_import? && previous_changes.keys == ['updated_at']

    send_update_event
  end

  def send_reply
    # FIXME: Giving it few seconds for the attachment to be uploaded to the service
    # active storage attaches the file only after commit
    attachments.blank? ? ::SendReplyJob.perform_later(id) : ::SendReplyJob.set(wait: 2.seconds).perform_later(id)
  end

  def assign_default_team_on_incoming_message
    return unless should_assign_default_team?

    locked_conversation = Conversation.find(conversation_id)
    locked_conversation.with_lock do
      next if locked_conversation.team_id.present?

      locked_conversation.update!(team_id: locked_conversation.inbox.default_team_id)
    end
    conversation.reload
  end

  def should_assign_default_team?
    incoming? &&
      !private? &&
      !conversation.muted? &&
      conversation.team_id.blank? &&
      conversation.inbox&.default_team_id.present? &&
      !Ryze::GroupConversations.group?(conversation)
  end

  def reopen_conversation
    return if conversation.muted?
    return unless incoming?

    conversation.open! if conversation.snoozed?

    reopen_resolved_conversation if conversation.resolved?
  end

  def mark_pending_conversation_as_open_for_human_response
    return unless captain_pending_conversation?
    return unless human_response?
    return if private?

    conversation.open!
  end

  def captain_pending_conversation?
    false
  end

  def reopen_resolved_conversation
    # mark resolved bot conversation as pending to be reopened by bot processor service
    if conversation.inbox.active_bot?
      conversation.pending!
    elsif conversation.inbox.api?
      Current.executed_by = sender if reopened_by_contact?
      conversation.open!
    else
      conversation.open!
    end
  end

  def reopened_by_contact?
    incoming? && !private? && Current.user.class != sender.class && sender.instance_of?(Contact)
  end

  def execute_message_template_hooks
    ::MessageTemplates::HookExecutionService.new(message: self).perform
  end

  def validate_attachments_limit(_attachment)
    errors.add(:attachments, message: 'exceeded maximum allowed') if attachments.size >= NUMBER_OF_PERMITTED_ATTACHMENTS
  end

  def set_conversation_activity
    return unless updates_conversation_activity?

    # rubocop:disable Rails/SkipsModelValidations
    conversation.update_columns(last_activity_at: created_at, updated_at: Time.current)
    # rubocop:enable Rails/SkipsModelValidations
  end

  def updates_conversation_activity?
    !private? && (incoming? || outgoing?)
  end

  def reindex_for_search
    return unless respond_to?(:reindex)

    reindex(mode: :async)
  end
end

Message.prepend_mod_with('Message')
Message.include_mod_with('Concerns::Message')
