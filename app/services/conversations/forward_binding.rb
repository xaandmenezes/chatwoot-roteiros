class Conversations::ForwardBinding
  LEGACY_DIRECT_ID = /\A\d{8,20}\z/

  class << self
    def valid?(conversation)
      return false unless coherent?(conversation)
      return Ryze::GroupConversations.group?(conversation) if Ryze::WhatsappJid.group_conversation?(conversation)
      return valid_direct?(conversation) if Ryze::HistoryBinding.direct_inbox?(conversation.inbox)

      true
    end

    private

    def coherent?(conversation)
      contact = conversation.contact
      binding = conversation.contact_inbox
      inbox = conversation.inbox
      return false unless contact && binding && inbox

      matching_links?(conversation, contact, binding) && matching_accounts?(conversation, contact, inbox)
    end

    def matching_links?(conversation, contact, binding)
      binding.contact_id == contact.id && binding.inbox_id == conversation.inbox_id
    end

    def matching_accounts?(conversation, contact, inbox)
      contact.account_id == conversation.account_id && inbox.account_id == conversation.account_id
    end

    def valid_direct?(conversation)
      canonical_jid = Ryze::OutgoingEditEligibility.conversation_jid(conversation)
      return false unless canonical_jid

      identifiers = [conversation.contact_inbox.source_id, conversation.contact.identifier]
      identifiers.compact.reject { |value| value == '' }.all? do |identifier|
        legacy_identifier_matches?(identifier, canonical_jid)
      end
    end

    def legacy_identifier_matches?(identifier, canonical_jid)
      return false unless identifier.is_a?(String)
      return true if identifier == canonical_jid
      return direct_jid_matches?(identifier, canonical_jid) if Ryze::OutgoingEditEligibility::DIRECT_JID.match?(identifier)
      return false if identifier.include?('@')
      return legacy_digits_match?(identifier, canonical_jid) if LEGACY_DIRECT_ID.match?(identifier)

      true
    end

    def direct_jid_matches?(identifier, canonical_jid)
      Ryze::WhatsappJid.expand_candidates(identifier).intersect?(Ryze::WhatsappJid.expand_candidates(canonical_jid))
    end

    def legacy_digits_match?(digits, canonical_jid)
      return canonical_jid.start_with?("#{digits}@") unless canonical_jid.end_with?('@s.whatsapp.net')

      candidate = "#{digits}@s.whatsapp.net"
      Ryze::WhatsappJid.expand_candidates(candidate).intersect?(Ryze::WhatsappJid.expand_candidates(canonical_jid))
    end
  end
end
