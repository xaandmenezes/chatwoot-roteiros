class Psr::RyzeJidBackfill
  DEFAULT_BATCH_SIZE = 500
  DIRECT_SOURCE_ID = /\A\d{8,20}\z/
  UNVERIFIED_BR_MOBILE_SOURCE_ID = /\A55(?:[3-9]\d|29)9\d{8}\z/
  TRUE_TOKENS = %w[true 1 yes].freeze
  FALSE_TOKENS = %w[false 0 no].freeze

  Result = Data.define(
    :dry_run, :account_id, :inbox_id, :inspected, :eligible, :updated,
    :skipped_existing_jid, :skipped_duplicate_contact, :skipped_invalid_source_id, :skipped_unverified_source_id, :errors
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
      "skipped_existing_jid=#{result.skipped_existing_jid} skipped_duplicate_contact=#{result.skipped_duplicate_contact} " \
      "skipped_invalid_source_id=#{result.skipped_invalid_source_id} " \
      "skipped_unverified_source_id=#{result.skipped_unverified_source_id} errors=#{result.errors}"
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
    { inspected: 0, eligible: 0, updated: 0, skipped_existing_jid: 0,
      skipped_duplicate_contact: 0, skipped_invalid_source_id: 0, skipped_unverified_source_id: 0, errors: 0 }
  end

  def missing_jid_scope
    @account.conversations.where(inbox_id: @inbox.id).where(Ryze::WhatsappJid.blank_condition).includes(:contact_inbox, :contact)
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

    context = load_batch_context(candidates)
    candidates.each { |conversation, jid| process_candidate(conversation, jid, context) }
  end

  def load_batch_context(candidates)
    expanded_jids = Ryze::WhatsappJid.expand_candidates(candidates.map(&:last))
    contact_ids = candidates.map { |conv, _| conv.contact_id }.uniq
    { taken_jids: existing_jids_in_inbox(expanded_jids), contacts_with_jid: contacts_with_existing_jid(contact_ids),
      winners: winning_conversation_ids_by_contact(contact_ids) }
  end

  def extract_candidates(batch)
    batch.each_with_object([]) do |conversation, list|
      @counters[:inspected] += 1
      status, jid = classify_source_id(conversation)
      case status
      when :ok then list << [conversation, jid]
      when :unverified then @counters[:skipped_unverified_source_id] += 1
      else @counters[:skipped_invalid_source_id] += 1
      end
    end
  end

  def classify_source_id(conversation)
    return [:invalid, nil] if Ryze::WhatsappJid.group_conversation?(conversation)

    source_id = conversation.contact_inbox&.source_id
    return [:invalid, nil] unless source_id.is_a?(String)
    return [:ok, source_id] if Ryze::OutgoingEditEligibility::DIRECT_JID.match?(source_id)

    classify_bare_digit_source(conversation, source_id)
  end

  def classify_bare_digit_source(conversation, source_id)
    return [:invalid, nil] unless DIRECT_SOURCE_ID.match?(source_id)
    return [:unverified, nil] if umbler_imported?(conversation) || UNVERIFIED_BR_MOBILE_SOURCE_ID.match?(source_id)

    [:ok, "#{source_id}@s.whatsapp.net"]
  end

  def umbler_imported?(conversation)
    Ryze::WhatsappJid.umbler_marked?(conversation.additional_attributes) ||
      Ryze::WhatsappJid.umbler_marked?(conversation.contact&.additional_attributes)
  end

  def existing_jids_in_inbox(jids)
    @account.conversations.where(inbox_id: @inbox.id).where(Ryze::WhatsappJid.in_condition(jids)).pluck(Ryze::WhatsappJid.node).to_set
  end

  def contacts_with_existing_jid(contact_ids)
    @account.conversations.where(inbox_id: @inbox.id, contact_id: contact_ids)
            .where(Ryze::WhatsappJid.present_condition).distinct.pluck(:contact_id).to_set
  end

  def winning_conversation_ids_by_contact(contact_ids)
    conversations = @account.conversations.where(inbox_id: @inbox.id, contact_id: contact_ids)
                            .where(Ryze::WhatsappJid.blank_condition).includes(:contact_inbox, :contact)
                            .order(last_activity_at: :desc, id: :desc)
    conversations.group_by(&:contact_id).transform_values { |list| elect_winner_id(list) }
  end

  def elect_winner_id(list)
    eligible = list.select { |conv| classify_source_id(conv).first == :ok }
    eligible.min_by { |conv| [conv.open? ? 0 : 1, -conv.last_activity_at.to_i, -conv.id] }&.id
  end

  def process_candidate(conversation, jid, context)
    conflict_jids = Ryze::WhatsappJid.expand_candidates(jid)
    return @counters[:skipped_existing_jid] += 1 if conflict_for_candidate?(conversation, conflict_jids, context)
    return @counters[:skipped_duplicate_contact] += 1 unless context[:winners][conversation.contact_id] == conversation.id

    if @dry_run
      @counters[:eligible] += 1
      @claimed_jids.merge(conflict_jids)
      return
    end

    apply_binding(conversation, jid, conflict_jids)
  end

  def conflict_for_candidate?(conversation, conflict_jids, context)
    context[:contacts_with_jid].include?(conversation.contact_id) ||
      conflict_jids.any? { |candidate| context[:taken_jids].include?(candidate) || @claimed_jids.include?(candidate) }
  end

  def apply_binding(conversation, jid, conflict_jids)
    if persist_jid(conversation, jid, conflict_jids)
      @counters[:eligible] += 1
      @counters[:updated] += 1
      @claimed_jids.merge(conflict_jids)
    else
      @counters[:skipped_existing_jid] += 1
    end
  rescue ActiveRecord::ActiveRecordError => e
    @counters[:eligible] += 1
    @counters[:errors] += 1
    Rails.logger.warn("Psr::RyzeJidBackfill failed conversation_id=#{conversation.id} error=#{e.class}")
  end

  def persist_jid(conversation, jid, conflict_jids)
    conversation.contact_inbox.with_lock do
      conversation.with_lock do
        next false if conversation.additional_attributes&.dig('whatsapp_jid').present?
        next false if jid_or_contact_taken?(conversation.contact_id, conflict_jids)

        Ryze::WhatsappJid.persist_without_callbacks(conversation, jid)
      end
    end
  end

  def jid_or_contact_taken?(contact_id, conflict_jids)
    scope = @account.conversations.where(inbox_id: @inbox.id)
    scope.where(Ryze::WhatsappJid.in_condition(conflict_jids)).exists? ||
      scope.where(contact_id: contact_id).where(Ryze::WhatsappJid.present_condition).exists?
  end
end
