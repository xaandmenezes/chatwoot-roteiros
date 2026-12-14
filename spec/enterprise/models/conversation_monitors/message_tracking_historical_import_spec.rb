require 'rails_helper'

RSpec.describe ConversationMonitors::MessageTracking do
  let(:account) { create(:account) }
  let(:monitor) { create(:conversation_monitor, account: account, created_at: 3.days.ago) }
  let(:conversation) { create(:conversation, account: account, created_at: 2.days.ago) }

  before do
    account.enable_features!('reports', 'conversation_monitors', 'automations')
    monitor
    conversation
  end

  def create_historical_message(message_type:, content: 'Historical refund request')
    create(
      :message,
      account: account,
      inbox: conversation.inbox,
      conversation: conversation,
      message_type: message_type,
      content: content,
      created_at: 4.days.ago,
      historical_import: true,
      additional_attributes: { 'ryze_historical_sync' => true }
    )
  end

  %i[incoming outgoing].each do |message_type|
    it "ignores #{message_type} historical_import messages on create, update, and destroy" do
      message = nil
      expect { message = create_historical_message(message_type: message_type) }
        .not_to have_enqueued_job(ConversationMonitors::ProcessJob)
      expect(ConversationMonitors::WorkItem.where(conversation: conversation)).not_to exist

      persisted = Message.find(message.id)
      expect { persisted.update!(content: nil) }.not_to have_enqueued_job(ConversationMonitors::ProcessJob)
      expect { persisted.destroy! }.not_to have_enqueued_job(ConversationMonitors::ProcessJob)
      expect(monitor.evaluations.where(conversation: conversation)).not_to exist
    end
  end

  it 'still schedules monitor evaluation for live messages in the same conversation' do
    expect do
      create(
        :message,
        account: account,
        inbox: conversation.inbox,
        conversation: conversation,
        message_type: :incoming,
        content: 'Live refund request'
      )
    end.to have_enqueued_job(ConversationMonitors::ProcessJob).with(conversation.id)

    expect(ConversationMonitors::WorkItem.where(conversation: conversation)).to exist
  end

  it 'does not schedule evaluation when a historical_import audio attachment receives a transcript' do
    message = create_historical_message(message_type: :incoming, content: nil)
    persisted_message = Message.find(message.id)
    attachment = persisted_message.attachments.create!(account: account, file_type: :audio, external_url: 'https://example.test/audio.ogg')
    persisted_attachment = Attachment.find(attachment.id)

    expect do
      persisted_attachment.update!(meta: { transcribed_text: 'Historical audio refund request' })
    end.not_to have_enqueued_job(ConversationMonitors::ProcessJob)

    expect(ConversationMonitors::WorkItem.where(conversation: conversation)).not_to exist
  end
end
