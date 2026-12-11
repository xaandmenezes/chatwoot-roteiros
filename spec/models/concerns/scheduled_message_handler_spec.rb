require 'rails_helper'

RSpec.describe ScheduledMessageHandler do
  let(:account) { create(:account) }
  let(:channel_api) { create(:channel_api, account: account) }
  let(:conversation) { create(:conversation, account: account, inbox: channel_api.inbox) }
  let(:user) { create(:user, account: account) }

  describe 'message delivery status synchronization' do
    it 'marks scheduled_message as failed and records activity when linked message fails' do
      message = create(:message, message_type: :outgoing, conversation: conversation, account: account, inbox: conversation.inbox, sender: user)
      sm = create(:scheduled_message, :sent, conversation: conversation, author: user, message: message)

      expect do
        message.update!(status: :failed, external_error: 'Webhook timeout')
      end.to change { conversation.messages.activity.count }.by(1)

      expect(sm.reload.status).to eq('failed')
      expect(sm.failure_reason).to eq('Webhook timeout')
      expect(sm.failed_at).to be_present
    end

    it 'recovers scheduled_message back to sent when linked message becomes delivered or read' do
      message = create(:message, message_type: :outgoing, status: :failed, conversation: conversation, account: account, inbox: conversation.inbox,
                                 sender: user)
      sm = create(:scheduled_message, :failed, conversation: conversation, author: user, message: message, failure_reason: 'Temporary error')

      message.update!(status: :delivered)

      expect(sm.reload.status).to eq('sent')
      expect(sm.failure_reason).to be_nil
      expect(sm.sent_at).to be_present
    end

    it 'recovers scheduled_message back to sent when Ryze confirms an unknown delivery as sent' do
      message = create(
        :message,
        message_type: :outgoing,
        status: :failed,
        conversation: conversation,
        account: account,
        inbox: conversation.inbox,
        sender: user,
        content_attributes: { external_error: 'ryze_delivery_unknown' },
        additional_attributes: { Ryze::OutboundDelivery::DELIVERY_KEY => { 'state' => 'unknown', 'attempt' => 1 } }
      )
      sm = create(:scheduled_message, :failed, conversation: conversation, author: user, message: message, failure_reason: 'ryze_delivery_unknown')

      message.update!(
        status: :sent,
        external_error: nil,
        additional_attributes: { Ryze::OutboundDelivery::DELIVERY_KEY => { 'state' => 'confirmed', 'attempt' => 1 } }
      )

      expect(sm.reload).to have_attributes(status: 'sent', failure_reason: nil, failed_at: nil)
    end

    it 'keeps scheduled_message failed when a retry re-queues Ryze delivery without confirmation yet' do
      message = create(
        :message,
        message_type: :outgoing,
        status: :failed,
        conversation: conversation,
        account: account,
        inbox: conversation.inbox,
        sender: user,
        content_attributes: { external_error: 'ryze_delivery_failed' },
        additional_attributes: { Ryze::OutboundDelivery::DELIVERY_KEY => { 'state' => 'rejected', 'attempt' => 1 } }
      )
      sm = create(:scheduled_message, :failed, conversation: conversation, author: user, message: message, failure_reason: 'ryze_delivery_failed')

      message.update!(
        status: :sent,
        external_error: nil,
        additional_attributes: { Ryze::OutboundDelivery::DELIVERY_KEY => { 'state' => 'queued', 'attempt' => 2 } }
      )

      expect(sm.reload.status).to eq('failed')
    end

    it 'recovers scheduled_message when Ryze confirms a retried message whose status remained sent' do
      message = create(
        :message,
        message_type: :outgoing,
        status: :failed,
        conversation: conversation,
        account: account,
        inbox: conversation.inbox,
        sender: user,
        content_attributes: { external_error: 'ryze_delivery_failed' },
        additional_attributes: { Ryze::OutboundDelivery::DELIVERY_KEY => { 'state' => 'rejected', 'attempt' => 1 } }
      )
      sm = create(:scheduled_message, :failed, conversation: conversation, author: user, message: message, failure_reason: 'ryze_delivery_failed')

      message.update!(
        status: :sent,
        external_error: nil,
        additional_attributes: { Ryze::OutboundDelivery::DELIVERY_KEY => { 'state' => 'queued', 'attempt' => 2 } }
      )
      expect(sm.reload.status).to eq('failed')

      message.update!(
        status: :sent,
        source_id: 'wamid-retry-2',
        additional_attributes: { Ryze::OutboundDelivery::DELIVERY_KEY => { 'state' => 'confirmed', 'attempt' => 2 } }
      )

      expect(sm.reload).to have_attributes(status: 'sent', failure_reason: nil, failed_at: nil)
    end

    it 'recovers scheduled_message when Ryze audio bridge confirms a retried message whose status remained sent' do
      message = create(
        :message,
        message_type: :outgoing,
        status: :failed,
        conversation: conversation,
        account: account,
        inbox: conversation.inbox,
        sender: user,
        content_attributes: { external_error: 'ryze_delivery_failed' },
        additional_attributes: { Ryze::AudioDelivery::STATUS_KEY => 'failed' }
      )
      sm = create(:scheduled_message, :failed, conversation: conversation, author: user, message: message, failure_reason: 'ryze_delivery_failed')

      message.update!(status: :sent, external_error: nil, additional_attributes: {})
      expect(sm.reload.status).to eq('failed')

      message.update!(
        status: :sent,
        additional_attributes: { Ryze::AudioDelivery::STATUS_KEY => 'sent' }
      )

      expect(sm.reload).to have_attributes(status: 'sent', failure_reason: nil, failed_at: nil)
    end
  end

  describe 'customer reply suspension and recurrence cancellation' do
    it 'holds pending scheduled messages and cancels active hold_on_reply recurring series' do
      recurring = create(:recurring_scheduled_message, conversation: conversation, author: user, hold_on_reply: true)
      pending_in_series = create(:scheduled_message, conversation: conversation, author: user, recurring_scheduled_message: recurring,
                                                     scheduled_at: 2.hours.from_now, hold_on_reply: true)
      standalone_holdable = create(:scheduled_message, conversation: conversation, author: user, scheduled_at: 2.hours.from_now, hold_on_reply: true)
      no_hold_sm = create(:scheduled_message, conversation: conversation, author: user, scheduled_at: 2.hours.from_now, hold_on_reply: false)

      reply = create(:message, message_type: :incoming, conversation: conversation, account: account, inbox: conversation.inbox)

      expect(pending_in_series.reload.status).to eq('held')
      expect(pending_in_series.held_by_message_id).to eq(reply.id)
      expect(recurring.reload.status).to eq('cancelled')
      expect(recurring.cancellation_reason).to eq('customer_replied')
      expect(standalone_holdable.reload.status).to eq('held')
      expect(no_hold_sm.reload.status).to eq('pending')
      expect(conversation.messages.activity.count).to eq(2)
    end

    it 'cancels active hold_on_reply recurring series even without a pending occurrence' do
      recurring = create(:recurring_scheduled_message, conversation: conversation, author: user, hold_on_reply: true)

      create(:message, message_type: :incoming, conversation: conversation, account: account, inbox: conversation.inbox)

      expect(recurring.reload.status).to eq('cancelled')
      expect(recurring.cancellation_reason).to eq('customer_replied')
      expect(conversation.messages.activity.count).to eq(1)
    end

    it 'ignores historical imports, private notes, and reaction messages' do
      sm = create(:scheduled_message, conversation: conversation, author: user, scheduled_at: 2.hours.from_now, hold_on_reply: true)

      create(:message, message_type: :incoming, conversation: conversation, account: account, inbox: conversation.inbox,
                       additional_attributes: { 'ryze_historical_sync' => true })
      create(:message, message_type: :incoming, conversation: conversation, account: account, inbox: conversation.inbox,
                       private: true)
      create(:message, message_type: :incoming, conversation: conversation, account: account, inbox: conversation.inbox,
                       content_attributes: { 'is_reaction' => true })

      expect(sm.reload.status).to eq('pending')
    end
  end
end
