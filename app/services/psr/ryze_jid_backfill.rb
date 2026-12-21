class Psr::RyzeJidBackfill
  DEFAULT_BATCH_SIZE = 500
  DIRECT_SOURCE_ID = /\A\d{8,20}\z/
  TRUE_TOKENS = %w[true 1 yes].freeze
  FALSE_TOKENS = %w[false 0 no].freeze

  Result = Data.define(
    :dry_run, :account_id, :inbox_id, :inspected, :eligible, :updated,
    :skipped_existing_jid, :skipped_duplicate_contact, :skipped_invalid_source_id, :errors
  )

  def self.parse_boolean!(value, name = 'dry_run')
    return value if [true, false].include?(value)

    token = value.to_s.strip.downcase
    return true if TRUE_TOKENS.include?(token)
    return false if FALSE_TOKENS.include?(token)

    raise ArgumentError, "Invalid #{name}: #{value.inspect}; expected true or false"
  end

  def self.format_summary(result)
    mode = result.dry_run ? '[DRY RUN]' : '[APPLIED]'
    "#{mode} account_id=#{result.account_id} inbox_id=#{result.inbox_id} " \
      "inspected=#{result.inspected} eligible=#{result.eligible} updated=#{result.updated} " \
      "skipped_existing_jid=#{result.skipped_existing_jid} " \
      "skipped_duplicate_contact=#{result.skipped_duplicate_contact} " \
      "skipped_invalid_source_id=#{result.skipped_invalid_source_id} errors=#{result.errors}"
  end

  def initialize(account:, inbox:, dry_run: true, max_conversations: nil, batch_size: DEFAULT_BATCH_SIZE)
    @account = account
    @inbox = inbox
    @dry_run = self.class.parse_boolean!(dry_run, 'dry_run')
    @max_conversations = parse_positive_integer(max_conversations, 'max_conversations') if max_conversations.present?
    @batch_size = parse_positive_integer(batch_size, 'batch_size')
    validate_scope!
  end

  def perform
    @counters = initial_counters
    @claimed_jids = Set.new

    missing_jid_scope.find_in_batches(batch_size: @batch_size) do |batch|
      process_batch(slice_for_limit(batch))
      break if limit_reached?
    end

    Result.new(dry_run: @dry_run, account_id: @account.id, inbox_id: @inbox.id, **@counters).tap do |result|
      Rails.logger.info("Psr::RyzeJidBackfill #{self.class.format_summary(result)}")
    end
  end

  private

  def validate_scope!
    raise ArgumentError, 'Inbox must belong to the specified account' unless @inbox.account_id == @account.id
    raise ArgumentError, 'Inbox must be an API inbox' unless @inbox.api?
  end

  def parse_positive_integer(value, name)
    parsed = value.is_a?(Integer) ? value : Integer(value, 10)
    raise ArgumentError, "#{name} must be positive" unless parsed.positive?

    parsed
  end

  def initial_counters
    {
      inspected: 0, eligible: 0, updated: 0,
      skipped_existing_jid: 0, skipped_duplicate_contact: 0, skipped_invalid_source_id: 0, errors: 0
    }
  end

  def missing_jid_scope
    jid_attr = whatsapp_jid_node
    @account.conversations.where(inbox_id: @inbox.id)
            .where(jid_attr.eq(nil).or(jid_attr.eq('')))
            .includes(:contact_inbox, :contact)
  end

  def slice_for_limit(batch)
    return batch unless @max_conversations

    remaining = @max_conversations - @counters[:inspected]
    remaining.positive? ? batch.first(remaining) : []
  end

  def limit_reached?
    @max_conversations.present? && @counters[:inspected] >= @max_conversations
  end

  def process_batch(batch)
    return if batch.empty?

    candidates = extract_candidates(batch)
    return if candidates.empty?

    taken_jids = existing_jids_in_inbox(candidates.map(&:last).uniq)
    latest_by_contact = latest_conversation_ids_by_contact(candidates.map { |conv, _| conv.contact_id }.uniq)
    candidates.each do |conversation, jid|
      process_candidate(conversation, jid, taken_jids: taken_jids, latest_by_contact: latest_by_contact)
    end
  end

  def extract_candidates(batch)
    batch.each_with_object([]) do |conversation, list|
      @counters[:inspected] += 1
      jid = derive_direct_jid(conversation)
      jid ? list << [conversation, jid] : @counters[:skipped_invalid_source_id] += 1
    end
  end

  def derive_direct_jid(conversation)
    return if group_conversation?(conversation)

    source_id = conversation.contact_inbox&.source_id
    return unless source_id.is_a?(String) && DIRECT_SOURCE_ID.match?(source_id)

    jid = "#{source_id}@s.whatsapp.net"
    jid if Ryze::OutgoingEditEligibility::DIRECT_JID.match?(jid)
  end

  def group_conversation?(conversation)
    [conversation.contact_inbox&.source_id, conversation.contact&.identifier].any? do |value|
      value.is_a?(String) && value.end_with?('@g.us')
    end
  end

  def existing_jids_in_inbox(jids)
    @account.conversations.where(inbox_id: @inbox.id)
            .where(whatsapp_jid_node.in(jids))
            .pluck(whatsapp_jid_node).to_set
  end

  def latest_conversation_ids_by_contact(contact_ids)
    @account.conversations.where(inbox_id: @inbox.id, contact_id: contact_ids)
            .order(last_activity_at: :desc, id: :desc)
            .pluck(:contact_id, :id)
            .each_with_object({}) { |(contact_id, conversation_id), map| map[contact_id] ||= conversation_id }
  end

  def process_candidate(conversation, jid, taken_jids:, latest_by_contact:)
    return @counters[:skipped_existing_jid] += 1 if taken_jids.include?(jid) || @claimed_jids.include?(jid)
    return @counters[:skipped_duplicate_contact] += 1 unless latest_by_contact[conversation.contact_id] == conversation.id

    if @dry_run
      @counters[:eligible] += 1
      @claimed_jids.add(jid)
      return
    end

    apply_binding(conversation, jid)
  end

  def apply_binding(conversation, jid)
    if persist_jid(conversation, jid)
      @counters[:eligible] += 1
      @counters[:updated] += 1
      @claimed_jids.add(jid)
    else
      @counters[:skipped_existing_jid] += 1
    end
  rescue ActiveRecord::ActiveRecordError => e
    @counters[:eligible] += 1
    @counters[:errors] += 1
    Rails.logger.warn("Psr::RyzeJidBackfill failed conversation_id=#{conversation.id} error=#{e.class}")
  end

  def persist_jid(conversation, jid)
    conversation.contact_inbox.with_lock do
      conversation.with_lock do
        next false if conversation.additional_attributes&.dig('whatsapp_jid').present?
        next false if jid_exists_in_inbox?(jid)

        attributes = conversation.additional_attributes.is_a?(Hash) ? conversation.additional_attributes.dup : {}
        conversation.update!(additional_attributes: attributes.merge('whatsapp_jid' => jid))
        true
      end
    end
  end

  def jid_exists_in_inbox?(jid)
    @account.conversations.where(inbox_id: @inbox.id).where(whatsapp_jid_node.eq(jid)).exists?
  end

  def whatsapp_jid_node
    Arel::Nodes::InfixOperation.new('->>', Conversation.arel_table[:additional_attributes], Arel::Nodes.build_quoted('whatsapp_jid'))
  end
end
