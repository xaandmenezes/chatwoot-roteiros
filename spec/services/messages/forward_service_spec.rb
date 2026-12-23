require 'rails_helper'

RSpec.describe Messages::ForwardService do
  let(:account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).inbox }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:other_agent) { create(:user, account: account, role: :agent) }
  let(:source) { create(:conversation, account: account, inbox: inbox, assignee: agent) }
  let(:destination) { create(:conversation, account: account, inbox: inbox, assignee: agent) }
  let(:source_message) do
    source.messages.create!(account: account, inbox: inbox, content: 'Com anexo', message_type: :outgoing)
  end
  let(:blob) do
    source_message.attachments.create!(account: account, file_type: :audio).tap do |attachment|
      attachment.file.attach(
        io: StringIO.new('surrogate audio'),
        filename: 'test.ogg',
        content_type: 'audio/ogg',
        identify: false
      )
    end.file.blob
  end

  around do |example|
    with_modified_env(PSR_RESTRICTED_INBOX_ID: inbox.id.to_s) { example.run }
  end

  before do
    inbox.inbox_members.create!(user: agent)
    inbox.inbox_members.create!(user: other_agent)
  end

  it 'reuses a restricted attachment with the explicit actor when Current.user is absent' do
    source_message
    blob
    Current.reset

    described_class.new(source, destination, agent).perform([source_message.id])

    copy = destination.messages.outgoing.sole
    expect(copy.attachments.sole.file.blob).to eq(blob)
  ensure
    Current.reset
  end

  it 'refuses reusing a restricted attachment when the actor cannot access its origin conversation' do
    blob
    other_conversation = create(:conversation, account: account, inbox: inbox, assignee: other_agent)
    other_message = other_conversation.messages.create!(
      account: account, inbox: inbox, content: 'Origem restrita', message_type: :outgoing
    )
    attachment = other_message.attachments.build(account: account, file_type: :audio)
    attachment.skip_restricted_blob_reuse_validation = true
    attachment.file.attach(blob)
    attachment.save!

    expect do
      described_class.new(source, destination, agent).perform([source_message.id])
    end.to raise_error(ActiveRecord::RecordInvalid)
    expect(destination.messages.outgoing).to be_empty
  end
end
