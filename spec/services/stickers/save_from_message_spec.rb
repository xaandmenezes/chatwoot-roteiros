require 'rails_helper'

RSpec.describe Stickers::SaveFromMessage do
  let(:account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).inbox }
  let(:conversation) { create(:conversation, account: account, inbox: inbox) }
  let(:admin) { create(:user, :administrator, account: account) }
  let(:message) { create(:message, :with_attachment, account: account, inbox: inbox, conversation: conversation) }

  def build_service(overrides = {})
    params = {
      title: overrides.fetch(:title, 'Figurinha salva'),
      category: overrides.fetch(:category, 'Atendimento'),
      pack_name: overrides.fetch(:pack_name, ''),
      pack_publisher: overrides.fetch(:pack_publisher, '')
    }
    described_class.new(
      account: overrides.fetch(:account, account),
      conversation: overrides.fetch(:conversation, conversation),
      message: overrides.fetch(:message, message),
      user: overrides.fetch(:user, admin),
      params: params
    )
  end

  it 'creates a sticker with an independent blob copy and source metadata' do
    source_blob = message.attachments.sole.file.blob
    sticker = build_service(pack_name: 'Meu Pack', pack_publisher: 'PSR').perform

    expect(sticker).to be_persisted
    expect(sticker).to have_attributes(
      account: account,
      created_by: admin,
      source_message: message,
      pack_name: 'Meu Pack',
      width: 256,
      height: 256
    )
    expect(sticker.file.blob.id).not_to eq(source_blob.id)
  end

  it 'clears blank optional attributes to nil' do
    sticker = build_service(category: ' ', pack_name: '', pack_publisher: nil).perform

    expect(sticker.category).to be_nil
    expect(sticker.pack_name).to be_nil
    expect(sticker.pack_publisher).to be_nil
  end

  it 'raises InvalidSource when the message belongs to another conversation or account or is deleted' do
    other_conversation = create(:conversation, account: account, inbox: inbox)
    expect { build_service(conversation: other_conversation).perform }.to raise_error(Stickers::SaveFromMessage::InvalidSource)

    other_account = create(:account)
    expect { build_service(account: other_account).perform }.to raise_error(Stickers::SaveFromMessage::InvalidSource)

    message.update!(content_attributes: { deleted: true })
    expect { build_service.perform }.to raise_error(Stickers::SaveFromMessage::InvalidSource)
  end

  it 'raises InvalidSource when the message has no attachments, multiple attachments, or a non-image attachment' do
    no_attachment_msg = create(:message, account: account, inbox: inbox, conversation: conversation)
    expect { build_service(message: no_attachment_msg).perform }.to raise_error(Stickers::SaveFromMessage::InvalidSource)

    pdf_msg = create(:message, account: account, inbox: inbox, conversation: conversation)
    pdf_att = pdf_msg.attachments.new(account_id: account.id, file_type: :file)
    pdf_att.file.attach(io: Rails.root.join('spec/assets/sample.pdf').open, filename: 'sample.pdf', content_type: 'application/pdf')
    pdf_msg.save!
    expect { build_service(message: pdf_msg).perform }.to raise_error(Stickers::SaveFromMessage::InvalidSource)

    multi_msg = create(:message, :with_attachment, account: account, inbox: inbox, conversation: conversation)
    second_att = multi_msg.attachments.new(account_id: account.id, file_type: :image)
    second_att.file.attach(io: Rails.root.join('spec/assets/avatar.png').open, filename: 'avatar2.png', content_type: 'image/png')
    multi_msg.save!
    expect { build_service(message: multi_msg).perform }.to raise_error(Stickers::SaveFromMessage::InvalidSource)
  end

  it 'raises InvalidSource when the source blob is missing from storage' do
    File.delete(ActiveStorage::Blob.service.path_for(message.attachments.sole.file.blob.key))

    expect { build_service.perform }.to raise_error(Stickers::SaveFromMessage::InvalidSource)
  end

  it 'raises RecordInvalid when title is blank' do
    expect { build_service(title: '').perform }.to raise_error(ActiveRecord::RecordInvalid)
  end
end
