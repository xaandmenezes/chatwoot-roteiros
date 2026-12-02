class CleanupBlankInternalChatMessages < ActiveRecord::Migration[7.1]
  def up
    blank_messages = InternalChat::Message
                     .left_outer_joins(:attachments, :poll)
                     .where(sender_id: nil, content: [nil, ''], content_type: :text)
                     .where(internal_chat_message_attachments: { id: nil }, internal_chat_polls: { id: nil })

    channel_ids = blank_messages.distinct.pluck(:internal_chat_channel_id)
    blank_messages.find_each(&:destroy!)
    channel_ids.each { |channel_id| InternalChat::Channel.reset_counters(channel_id, :messages) }
  end

  def down
    # Ghost messages created by association autosave are intentionally not restored.
  end
end
