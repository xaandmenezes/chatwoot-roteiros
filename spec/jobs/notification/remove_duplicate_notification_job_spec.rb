require 'rails_helper'

RSpec.describe Notification::RemoveDuplicateNotificationJob do
  let(:user) { create(:user) }
  let(:conversation) { create(:conversation) }

  it 'enqueues the job' do
    duplicate_notification = create(:notification, user: user, notification_type: 'conversation_creation', primary_actor: conversation)
    expect do
      described_class.perform_later(duplicate_notification)
    end.to have_enqueued_job(described_class)
      .on_queue('default')
  end

  it 'removes duplicate notifications' do
    create(:notification, user: user, notification_type: 'conversation_creation', primary_actor: conversation)
    duplicate_notification = create(:notification, user: user, notification_type: 'conversation_creation', primary_actor: conversation)

    described_class.perform_now(duplicate_notification)
    expect(Notification.count).to eq(1)
  end

  it 'scopes deduplication by primary_actor_type so different actors with the same id do not collide' do
    account = conversation.account
    channel = account.internal_chat_channels.create!(id: conversation.id, name: 'Geral', channel_type: :public_channel)
    conversation_notification = create(
      :notification,
      account: account,
      user: user,
      notification_type: 'conversation_mention',
      primary_actor: conversation
    )
    channel_notification = create(
      :notification,
      account: account,
      user: user,
      notification_type: 'internal_chat_mention',
      primary_actor: channel
    )

    described_class.perform_now(channel_notification)

    expect(Notification.exists?(conversation_notification.id)).to be(true)
    expect(Notification.exists?(channel_notification.id)).to be(true)
  end
end
