class Ryze::ConversationResolver
  class AmbiguousMatchError < StandardError; end

  Result = Data.define(:conversation, :message, :contact) do
    def found?
      conversation.present? || contact.present?
    end
  end

  def initialize(inbox:, chat_ids:, source_id: nil)
    @inbox = inbox
    @chat_ids = Array(chat_ids)
    @source_id = source_id
  end

  def resolve
    return empty_result unless @inbox&.api? && !group_chat?

    resolve_by_source_id ||
      resolve_by_direct_ids ||
      empty_result
  rescue AmbiguousMatchError
    empty_result
  end

  private

  def resolve_by_direct_ids
    ids = direct_chat_ids
    return if ids.empty?

    resolve_by_whatsapp_jid(ids) ||
      resolve_by_contact_inbox(ids) ||
      resolve_by_identifier(ids) ||
      resolve_by_phone(ids)
  end

  def resolve_by_source_id
    return if @source_id.blank?

    message = @inbox.messages.incoming.where(account_id: @inbox.account_id, private: false, source_id: @source_id).first
    return unless message
    return empty_result if group_conversation?(message.conversation)

    Result.new(conversation: message.conversation, message: message, contact: message.conversation.contact)
  end

  def resolve_by_whatsapp_jid(ids)
    jid_attr = Arel::Nodes::InfixOperation.new('->>', Conversation.arel_table[:additional_attributes], Arel::Nodes.build_quoted('whatsapp_jid'))
    matches = @inbox.conversations.where(account_id: @inbox.account_id).where(jid_attr.in(ids)).order(id: :desc).limit(10).to_a
    raise AmbiguousMatchError if matches.map(&:contact_id).uniq.many?

    conversation = matches.first
    return unless conversation
    return empty_result if group_conversation?(conversation)

    Result.new(conversation: conversation, message: nil, contact: conversation.contact)
  end

  def resolve_by_contact_inbox(ids)
    contact_inboxes = @inbox.contact_inboxes.where(source_id: ids).order(id: :desc).limit(2).to_a
    raise AmbiguousMatchError if contact_inboxes.map(&:contact_id).uniq.many?

    contact_inbox = contact_inboxes.first
    return unless contact_inbox

    conversation = contact_inbox.conversations.where(account_id: @inbox.account_id, inbox_id: @inbox.id).order(id: :desc).first
    return empty_result if group_conversation?(conversation)

    Result.new(conversation: conversation, message: nil, contact: contact_inbox.contact)
  end

  def resolve_by_identifier(ids)
    contacts = @inbox.account.contacts.where(identifier: ids).limit(2).to_a
    raise AmbiguousMatchError if contacts.many?

    contact = contacts.first
    return unless contact

    conversation = latest_contact_inbox_conversation(contact)
    return empty_result if group_conversation?(conversation)

    Result.new(conversation: conversation, message: nil, contact: contact)
  end

  def latest_contact_inbox_conversation(contact)
    contact_inbox = contact.contact_inboxes.find_by(inbox_id: @inbox.id)
    return unless contact_inbox

    contact_inbox.conversations.where(account_id: @inbox.account_id, inbox_id: @inbox.id).order(id: :desc).first
  end

  def resolve_by_phone(ids)
    phones = phone_candidates(ids)
    return if phones.empty?

    contacts = @inbox.account.contacts.joins(:contact_inboxes)
                     .where(contact_inboxes: { inbox_id: @inbox.id }, phone_number: phones)
                     .distinct.limit(2).to_a
    raise AmbiguousMatchError if contacts.many?

    contact = contacts.first
    return unless contact

    conversation = @inbox.conversations.where(account_id: @inbox.account_id, contact_id: contact.id).order(id: :desc).first
    return empty_result if group_conversation?(conversation)

    Result.new(conversation: conversation, message: nil, contact: contact)
  end

  def phone_candidates(ids)
    whatsapp_jids = ids.select { |id| id.end_with?('@s.whatsapp.net') }
    return [] if whatsapp_jids.empty?

    normalizer = Whatsapp::PhoneNormalizers::BrazilPhoneNormalizer.new
    whatsapp_jids.flat_map do |jid|
      digits = jid.delete_suffix('@s.whatsapp.net')
      normalizer.contact_candidates(digits).map { |candidate| "+#{candidate}" }
    end.uniq
  end

  def direct_chat_ids
    @chat_ids.select { |id| id.is_a?(String) && id.match?(Ryze::OutgoingEditEligibility::DIRECT_JID) }.uniq
  end

  def group_chat?
    @chat_ids.any? { |id| id.is_a?(String) && id.end_with?('@g.us') }
  end

  def group_conversation?(conversation)
    return false unless conversation

    jid = conversation.additional_attributes&.fetch('whatsapp_jid', nil)
    source_id = conversation.contact_inbox&.source_id
    [jid, source_id].any? { |value| value.is_a?(String) && value.end_with?('@g.us') }
  end

  def empty_result
    Result.new(conversation: nil, message: nil, contact: nil)
  end
end
