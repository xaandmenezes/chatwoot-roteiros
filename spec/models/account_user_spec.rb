# frozen_string_literal: true

require 'rails_helper'

RSpec.describe AccountUser do
  include ActiveJob::TestHelper

  let!(:account_user) { create(:account_user) }
  let!(:inbox) { create(:inbox, account: account_user.account) }

  describe 'notification_settings' do
    it 'gets created without email notification flags enabled by default' do
      expect(account_user.user.notification_settings).not_to be_nil

      expect(account_user.user.notification_settings.first.email_conversation_creation?).to be(false)
      expect(account_user.user.notification_settings.first.email_conversation_assignment?).to be(false)
    end

    it 'enables email_conversation_assignment when PSR_USER_EMAILS_ONLY is false' do
      with_modified_env(PSR_USER_EMAILS_ONLY: 'false') do
        unlocked_account_user = create(:account_user)
        expect(unlocked_account_user.user.notification_settings.first.email_conversation_assignment?).to be(true)
      end
    end
  end

  describe 'work preferences' do
    it 'allows turning off one of conversations or calls' do
      expect(account_user.update(accepts_calls: false)).to be(true)
    end

    it 'rejects turning off both conversations and calls' do
      expect(account_user.update(accepts_conversations: false, accepts_calls: false)).to be(false)
      expect(account_user.errors[:base]).to include('Receive conversations or Receive voice calls must stay on')
    end
  end

  describe 'pilot assignment on availability changes' do
    it 'wakes the queue when a member becomes available for conversations' do
      inbox.update!(enable_auto_assignment: true)
      create(:inbox_member, inbox: inbox, user: account_user.user)
      account_user.update!(availability: :offline, auto_offline: false)
      expect(AutoAssignment::AssignmentJob).to receive(:enqueue_for_inbox).once.with(inbox.id)

      with_modified_env(PSR_RESTRICTED_INBOX_ID: inbox.id.to_s, PSR_RANDOM_ASSIGNMENT_START_AT: 1.day.ago.iso8601) do
        account_user.online!
        account_user.busy!
      end
    end
  end

  describe 'permissions' do
    it 'returns the right permissions' do
      expect(account_user.permissions).to eq(['agent'])
    end

    it 'returns the right permissions for administrator' do
      account_user.administrator!
      expect(account_user.permissions).to eq(['administrator'])
    end
  end

  describe 'destroy call agent::destroy service' do
    it 'gets created with the right default settings' do
      create(:conversation, account: account_user.account, assignee: account_user.user, inbox: inbox)
      user = account_user.user

      expect(user.assigned_conversations.count).to eq(1)

      perform_enqueued_jobs do
        account_user.destroy!
      end

      expect(user.assigned_conversations.count).to eq(0)
    end
  end

  describe 'filtered unread count invalidation' do
    let(:account) { create(:account) }
    let(:user) { create(:user) }
    let(:invalidator) { instance_double(Conversations::UnreadCounts::FilteredCountInvalidator, user_visibility_changed!: true) }

    before do
      allow(Conversations::UnreadCounts::FilteredCountInvalidator).to receive(:new).and_return(invalidator)
      allow(Rails.configuration.dispatcher).to receive(:dispatch)
    end

    it 'invalidates filtered counts when the user is added to an account' do
      create(:account_user, account: account, user: user)

      expect(invalidator).to have_received(:user_visibility_changed!).with(user_id: user.id)
    end

    it 'invalidates filtered counts when the user role changes' do
      account_user = create(:account_user, account: account, user: user)

      account_user.update!(role: :administrator)

      expect(invalidator).to have_received(:user_visibility_changed!).with(user_id: user.id).twice
      expect(Rails.configuration.dispatcher).to have_received(:dispatch).with(
        'account.cache_invalidated',
        kind_of(Time),
        account: account,
        cache_keys: account.cache_keys
      )
    end

    it 'invalidates filtered counts when the user is removed from an account' do
      account_user = create(:account_user, account: account, user: user)

      account_user.destroy!

      expect(invalidator).to have_received(:user_visibility_changed!).with(user_id: user.id).twice
    end
  end
end
