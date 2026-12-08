class ScheduledMessages::TransportCapabilities
  class << self
    def for_conversation(conversation)
      return default_capabilities if conversation.blank?

      build_capabilities(inbox: conversation.inbox, conversation: conversation)
    end

    def for_inbox(inbox)
      return default_capabilities if inbox.blank?

      build_capabilities(inbox: inbox, conversation: nil)
    end

    def approved_templates_list(inbox)
      return [] unless inbox&.channel_type == 'Channel::Whatsapp'

      Array(inbox.channel&.message_templates).select do |template|
        template.is_a?(Hash) && template['status'].to_s.downcase == 'approved'
      end
    end

    private

    def default_capabilities
      {
        free_message: false,
        recurrence: false,
        approved_templates: false,
        transport: nil,
        approved_templates_count: 0
      }
    end

    def build_capabilities(inbox:, conversation:)
      templates = approved_templates_list(inbox)
      {
        free_message: true,
        recurrence: true,
        approved_templates: templates.any?,
        transport: resolve_transport(inbox, conversation),
        approved_templates_count: templates.size
      }
    end

    def resolve_transport(inbox, conversation)
      return 'ryze_api' if (conversation && Ryze::OutboundDelivery.configured_pilot?(conversation)) || inbox.api?
      return 'whatsapp_cloud' if inbox.whatsapp?

      inbox.channel_type.to_s.demodulize.underscore
    end
  end
end
