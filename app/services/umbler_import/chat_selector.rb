class UmblerImport::ChatSelector
  class SelectionError < StandardError; end
  class ExistingContactError < SelectionError; end
  class ChatNotFoundError < SelectionError; end
  class InvalidChatError < SelectionError; end

  DEFAULT_MAX_SCAN_PAGES = 3
  DEFAULT_MAX_AUTO_CANDIDATES = 15
  IDEAL_CANDIDATE_SCORE = 5

  Selection = Struct.new(:chat, :messages, :phone_number, :channel, :selection_mode, keyword_init: true)

  def initialize(account:, inbox:, client:, require_new_contact: true, limits: {})
    @account = account
    @inbox = inbox
    @client = client
    @require_new_contact = require_new_contact
    @max_scan_pages = limits.fetch(:max_scan_pages, DEFAULT_MAX_SCAN_PAGES)
    @max_auto_candidates = limits.fetch(:max_auto_candidates, DEFAULT_MAX_AUTO_CANDIDATES)
  end

  def select(chat_id: nil, phone: nil, channel_name: nil, channel_id: nil)
    return select_by_chat_id(chat_id, channel_name: channel_name, channel_id: channel_id) if chat_id.present?
    return select_by_phone(phone, channel_name: channel_name, channel_id: channel_id) if phone.present?
    return select_auto(channel_name: channel_name, channel_id: channel_id) if channel_name.present? || channel_id.present?

    raise ArgumentError, 'Provide chat_id, phone, channel_id, or channel_name to select an Umbler chat'
  end

  private

  def select_by_chat_id(chat_id, channel_name: nil, channel_id: nil)
    chat = @client.fetch_chat(chat_id)
    validate_chat_channel!(chat, channel_name: channel_name, channel_id: channel_id)
    phone = validate_direct_chat!(chat)
    enforce_new_contact!(phone)
    messages = @client.fetch_all_messages(chat_id: chat.fetch('id'))
    Selection.new(chat: chat, messages: messages, phone_number: phone, channel: chat['channel'], selection_mode: :chat_id)
  end

  def select_by_phone(raw_phone, channel_name:, channel_id:)
    normalized_phone = UmblerImport::PhoneMatcher.normalize(raw_phone)
    raise ArgumentError, 'Invalid phone number; expected E.164 format' unless normalized_phone

    enforce_new_contact!(normalized_phone)
    channel = resolve_channel!(channel_name: channel_name, channel_id: channel_id)
    target_candidates = UmblerImport::PhoneMatcher.candidates(normalized_phone)
    chat_summary = find_chat_matching_phones(channel.fetch('id'), target_candidates)
    unless chat_summary
      scanned_limit = @max_scan_pages * UmblerImport::Client::CHATS_PAGE_SIZE
      raise ChatNotFoundError,
            "No Umbler direct chat found in channel '#{channel['name']}' for the given phone within the most recent #{scanned_limit} chats"
    end

    chat = @client.fetch_chat(chat_summary.fetch('id'))
    phone = validate_direct_chat!(chat)
    enforce_new_contact!(phone)
    messages = @client.fetch_all_messages(chat_id: chat.fetch('id'))
    Selection.new(chat: chat, messages: messages, phone_number: phone, channel: channel, selection_mode: :phone)
  end

  def select_auto(channel_name:, channel_id:)
    channel = resolve_channel!(channel_name: channel_name, channel_id: channel_id)
    best = scan_auto_candidates(channel)
    raise ChatNotFoundError, "No eligible Umbler chat found for a new contact in channel '#{channel['name']}'" unless best

    best[:selection]
  end

  def scan_auto_candidates(channel)
    inspected = 0
    best = nil

    each_channel_chat(channel.fetch('id')) do |summary|
      next unless eligible_summary?(summary)

      inspected += 1
      evaluated = evaluate_candidate(summary, channel)
      best = pick_better_candidate(best, evaluated)
      break if best && best[:score] >= IDEAL_CANDIDATE_SCORE
      break if inspected >= @max_auto_candidates
    end

    best
  end

  def evaluate_candidate(summary, channel)
    chat = @client.fetch_chat(summary.fetch('id'))
    phone = validate_direct_chat!(chat)
    return if @require_new_contact && UmblerImport::PhoneMatcher.contact_exists?(@account, phone, inbox: @inbox)

    messages = @client.fetch_all_messages(chat_id: chat.fetch('id'))
    return if messages.empty?

    selection = Selection.new(chat: chat, messages: messages, phone_number: phone, channel: channel, selection_mode: :auto)
    { score: candidate_score(messages), selection: selection }
  rescue InvalidChatError
    nil
  end

  def pick_better_candidate(current_best, candidate)
    return current_best unless candidate
    return candidate if current_best.nil? || candidate[:score] > current_best[:score]

    current_best
  end

  def candidate_score(messages)
    score = 0
    score += 1 if messages.any? { |msg| text_message?(msg) }
    score += 2 if messages.any? { |msg| media_with_url?(msg) }
    score += 2 if messages.any? { |msg| msg['isPrivate'] == true }
    score
  end

  def text_message?(msg)
    msg['messageType'].to_s.casecmp('text').zero? && msg['content'].present?
  end

  def media_with_url?(msg)
    msg['file'].is_a?(Hash) && msg.dig('file', 'url').present?
  end

  def eligible_summary?(summary)
    return false unless direct_message_contact?(summary['contact'])

    phone = UmblerImport::PhoneMatcher.normalize(summary.dig('contact', 'phoneNumber'))
    return false unless phone
    return true unless @require_new_contact

    !UmblerImport::PhoneMatcher.contact_exists?(@account, phone, inbox: @inbox)
  end

  def find_chat_matching_phones(channel_id, target_candidates)
    each_channel_chat(channel_id) do |summary|
      next unless direct_message_contact?(summary['contact'])

      phone = UmblerImport::PhoneMatcher.normalize(summary.dig('contact', 'phoneNumber'))
      return summary if phone && target_candidates.include?(phone)
    end
    nil
  end

  def each_channel_chat(channel_id, &)
    skip = 0
    @max_scan_pages.times do
      page = @client.list_chats(channel_id: channel_id, skip: skip)
      items = page[:items]
      break if items.empty?

      items.each(&)
      skip += items.size
      break if skip >= page[:total]
    end
  end

  def resolve_channel!(channel_name:, channel_id:)
    channels = @client.channels
    matches = filter_channels(channels, channel_name: channel_name, channel_id: channel_id)
    return matches.first if matches.one?

    raise ChatNotFoundError, 'No matching Umbler channel found' if matches.empty?

    raise SelectionError, "Multiple Umbler channels matched (#{matches.size}); specify CHANNEL_ID or exact CHANNEL_NAME"
  end

  def filter_channels(channels, channel_name:, channel_id:)
    return channels.select { |ch| ch['id'].to_s == channel_id.to_s.strip } if channel_id.present?
    return channels if channel_name.blank? && channels.one?
    raise ArgumentError, 'Specify CHANNEL_NAME or CHANNEL_ID when multiple Umbler channels exist' if channel_name.blank?

    normalized_target = channel_name.to_s.strip.downcase
    channels.select { |ch| ch['name'].to_s.strip.downcase == normalized_target }
  end

  def validate_chat_channel!(chat, channel_name:, channel_id:)
    chat_channel = chat['channel'].is_a?(Hash) ? chat['channel'] : {}
    check_channel_id!(chat, chat_channel, channel_id) if channel_id.present?
    check_channel_name!(chat, chat_channel, channel_name) if channel_name.present?
  end

  def check_channel_id!(chat, chat_channel, channel_id)
    return if chat_channel['id'].to_s == channel_id.to_s.strip

    raise InvalidChatError, "Umbler chat '#{chat['id']}' does not belong to channel_id '#{channel_id}'"
  end

  def check_channel_name!(chat, chat_channel, channel_name)
    return if chat_channel['name'].to_s.strip.casecmp(channel_name.to_s.strip).zero?

    raise InvalidChatError, "Umbler chat '#{chat['id']}' does not belong to channel '#{channel_name}'"
  end

  def validate_direct_chat!(chat)
    raise InvalidChatError, 'Umbler chat payload is missing an id' if chat['id'].blank?
    raise InvalidChatError, 'Only DirectMessage (1:1) Umbler chats are supported' unless direct_message_contact?(chat['contact'])

    phone = UmblerImport::PhoneMatcher.normalize(chat.dig('contact', 'phoneNumber'))
    raise InvalidChatError, 'Umbler contact does not have a valid E.164 phone number' unless phone

    phone
  end

  def direct_message_contact?(contact)
    return false unless contact.is_a?(Hash)

    contact_type = contact['contactType'].to_s
    return false if contact_type.present? && contact_type != 'DirectMessage'

    !contact['phoneNumber'].to_s.end_with?('@g.us')
  end

  def enforce_new_contact!(phone)
    return unless @require_new_contact
    return unless UmblerImport::PhoneMatcher.contact_exists?(@account, phone, inbox: @inbox)

    raise ExistingContactError,
          "Contact #{UmblerImport::PhoneMatcher.mask(phone)} already exists in account #{@account.id}; refusing to import"
  end
end
