class V2::Reports::TrackingAudit::LidDetector
  include V2::Reports::Attribution::FieldNodes

  def initialize(scoped_conversations:, sample_limit:)
    @scoped_conversations = scoped_conversations
    @sample_limit = sample_limit
  end

  def build
    {
      count: lid_scope.count,
      samples: lid_samples
    }
  end

  private

  attr_reader :scoped_conversations, :sample_limit

  def lid_scope
    @lid_scope ||= begin
      contacts = Contact.arel_table
      contact_inboxes = ContactInbox.arel_table
      whatsapp_jid = json_text_node(Conversation.arel_table, :additional_attributes, 'whatsapp_jid')
      trimmed_phone = Arel::Nodes::NamedFunction.new('BTRIM', [contacts[:phone_number]])

      missing_phone = contacts[:phone_number].eq(nil).or(trimmed_phone.eq(''))
      lid_match = contacts[:identifier].matches('%@lid')
                                       .or(contact_inboxes[:source_id].matches('%@lid'))
                                       .or(whatsapp_jid.matches('%@lid'))

      scoped_conversations
        .joins(:contact)
        .left_outer_joins(:contact_inbox)
        .where(missing_phone.and(lid_match))
    end
  end

  def lid_samples
    lid_scope
      .includes(:contact, :contact_inbox, :inbox, :assignee, :psr_conversation_attribution)
      .reorder(created_at: :desc, id: :desc)
      .limit(sample_limit)
      .map { |conversation| serialize_lid(conversation) }
  end

  def serialize_lid(conversation)
    attribution = conversation.psr_conversation_attribution
    {
      id: conversation.id,
      display_id: conversation.display_id,
      contact_id: conversation.contact_id,
      contact_name: conversation.contact&.name,
      lid_identifier: extract_lid_identifier(conversation),
      inbox_name: conversation.inbox&.name,
      assignee_name: conversation.assignee&.name,
      created_at: conversation.created_at.to_i,
      origin_label: attribution&.origin_label,
      resolution_method: attribution&.resolution_method
    }
  end

  def extract_lid_identifier(conversation)
    candidates = [
      conversation.additional_attributes&.fetch('whatsapp_jid', nil),
      conversation.contact_inbox&.source_id,
      conversation.contact&.identifier
    ]
    candidates.find { |value| value.is_a?(String) && value.downcase.end_with?('@lid') }
  end
end
