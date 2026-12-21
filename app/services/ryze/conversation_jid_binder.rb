class Ryze::ConversationJidBinder
  class AmbiguousMatchError < StandardError; end

  def initialize(inbox:, event:)
    @inbox = inbox
    @event = event
  end

  def perform
    return false unless eligible_event?

    direct_ids = direct_chat_ids
    preferred_jid = select_preferred_jid(direct_ids)
    return false unless preferred_jid

    conflict_ids = Ryze::WhatsappJid.expand_candidates(direct_ids)
    return false if jid_taken_in_inbox?(conflict_ids)

    conversation = resolve_target_conversation(direct_ids)
    return false unless bindable_conversation?(conversation)

    bind_conversation(conversation, preferred_jid, conflict_ids)
  end

  private

  def eligible_event?
    Ryze::OutgoingEditEligibility.direct_inbox_enabled? && configured_ryze_inbox? && @event.direct_chat? && !group_event?
  end

  def configured_ryze_inbox?
    return false unless @inbox&.api?

    configured_id = Integer(ENV.fetch('RYZE_INBOX_ID', ''), 10, exception: false)
    configured_id.present? && @inbox.id == configured_id
  end

  def group_event?
    @event.chat_ids.any? { |id| id.is_a?(String) && id.end_with?('@g.us') }
  end

  def direct_chat_ids
    @event.chat_ids.select { |id| id.is_a?(String) && id.match?(Ryze::OutgoingEditEligibility::DIRECT_JID) }.uniq
  end

  def select_preferred_jid(direct_ids)
    direct_ids.find { |id| id.end_with?('@s.whatsapp.net') } || direct_ids.first
  end

  def resolve_target_conversation(direct_ids)
    by_source = resolve_by_source_id
    return if by_source == :group
    return by_source if by_source

    resolve_by_contact(direct_ids)
  end

  def resolve_by_source_id
    return if @event.source_id.blank?

    message = @inbox.messages.where(account_id: @inbox.account_id, private: false, source_id: @event.source_id)
                    .includes(conversation: [:contact_inbox, :contact])
                    .order(id: :desc)
                    .first
    return unless message

    Ryze::WhatsappJid.group_conversation?(message.conversation) ? :group : message.conversation
  end

  def resolve_by_contact(direct_ids)
    contact = find_unambiguous_contact(direct_ids)
    return unless contact

    pick_best_conversation(contact)
  rescue AmbiguousMatchError
    nil
  end

  def find_unambiguous_contact(direct_ids)
    candidates = source_id_candidates(direct_ids)
    find_contact_by_contact_inbox(candidates) ||
      find_contact_by_identifier(candidates) ||
      find_contact_by_phone(direct_ids)
  end

  def source_id_candidates(direct_ids)
    bare_digits = direct_ids.select { |id| id.end_with?('@s.whatsapp.net') }.flat_map do |jid|
      Whatsapp::PhoneNormalizers::BrazilPhoneNormalizer.new.contact_candidates(jid.delete_suffix('@s.whatsapp.net'))
    end
    (direct_ids + bare_digits).uniq
  end

  def find_contact_by_contact_inbox(candidates)
    bindings = @inbox.contact_inboxes.where(source_id: candidates).includes(:contact).order(id: :desc).limit(2).to_a
    raise AmbiguousMatchError if bindings.map(&:contact_id).uniq.many?

    bindings.first&.contact
  end

  def find_contact_by_identifier(candidates)
    contacts = @inbox.account.contacts.where(identifier: candidates).limit(2).to_a
    raise AmbiguousMatchError if contacts.many?

    contacts.first
  end

  def find_contact_by_phone(direct_ids)
    phones = phone_candidates(direct_ids)
    return if phones.empty?

    contacts = @inbox.account.contacts.joins(:contact_inboxes)
                     .where(contact_inboxes: { inbox_id: @inbox.id }, phone_number: phones)
                     .distinct.limit(2).to_a
    raise AmbiguousMatchError if contacts.many?

    contacts.first
  end

  def phone_candidates(direct_ids)
    normalizer = Whatsapp::PhoneNormalizers::BrazilPhoneNormalizer.new
    direct_ids.select { |id| id.end_with?('@s.whatsapp.net') }.flat_map do |jid|
      normalizer.contact_candidates(jid.delete_suffix('@s.whatsapp.net')).map { |candidate| "+#{candidate}" }
    end.uniq
  end

  def pick_best_conversation(contact)
    return if contact_owns_any_jid?(contact.id)

    base = @inbox.conversations.where(account_id: @inbox.account_id, contact_id: contact.id)
                 .where(Ryze::WhatsappJid.blank_condition)
                 .includes(:contact_inbox, :contact)
                 .order(last_activity_at: :desc, id: :desc)
    open_match = base.where(status: :open).limit(10).find { |conv| !Ryze::WhatsappJid.group_conversation?(conv) }
    return open_match if open_match

    base.limit(20).reject { |conv| Ryze::WhatsappJid.group_conversation?(conv) }.min_by { |conv| non_open_priority(conv) }
  end

  def non_open_priority(conversation)
    [Ryze::WhatsappJid.umbler_marked?(conversation.additional_attributes) ? 1 : 0, -(conversation.last_activity_at&.to_i || 0), -conversation.id]
  end

  def bindable_conversation?(conversation)
    return false unless conversation&.contact_inbox
    return false unless conversation.account_id == @inbox.account_id && conversation.inbox_id == @inbox.id
    return false if conversation.additional_attributes&.dig('whatsapp_jid').present?

    !Ryze::WhatsappJid.group_conversation?(conversation)
  end

  def bind_conversation(conversation, preferred_jid, conflict_ids)
    conversation.contact_inbox.with_lock do
      conversation.with_lock do
        next false unless bindable_conversation?(conversation)
        next false if jid_taken_in_inbox?(conflict_ids) || contact_owns_any_jid?(conversation.contact_id)

        Ryze::WhatsappJid.persist_without_callbacks(conversation, preferred_jid)
      end
    end
  end

  def jid_taken_in_inbox?(jids)
    @inbox.conversations.where(account_id: @inbox.account_id).where(Ryze::WhatsappJid.node.in(jids)).exists?
  end

  def contact_owns_any_jid?(contact_id)
    @inbox.conversations.where(account_id: @inbox.account_id, contact_id: contact_id)
          .where(Ryze::WhatsappJid.present_condition)
          .exists?
  end
end
