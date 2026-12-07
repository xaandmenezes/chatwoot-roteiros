require 'rails_helper'

RSpec.describe Attachments::PdfBlobBackfill do
  let(:account) { create(:account) }
  let(:other_account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).inbox }
  let(:other_inbox) { create(:channel_api, account: other_account).inbox }
  let(:conversation_one) { create(:conversation, account: account, inbox: inbox) }
  let(:conversation_two) { create(:conversation, account: account, inbox: inbox) }
  let(:other_conversation) { create(:conversation, account: other_account, inbox: other_inbox) }
  let(:pdf_bytes) { "%PDF-1.4\nbackfill test pdf bytes\n%%EOF" }

  def attach_outgoing_pdf(conversation, filename: 'catalogo.pdf', content: pdf_bytes, message_type: :outgoing, private: false)
    message = create(:message, account: conversation.account, inbox: conversation.inbox,
                               conversation: conversation, message_type: message_type, private: private)
    attachment = message.attachments.create!(account: conversation.account, file_type: :file)
    attachment.file.attach(io: StringIO.new(content), filename: filename, content_type: 'application/pdf', identify: false)
    attachment
  end

  it 'reports recoverable groups, attachments, blobs, and bytes in dry_run without modifying database or storage' do
    first = attach_outgoing_pdf(conversation_one)
    second = attach_outgoing_pdf(conversation_two)
    third = attach_outgoing_pdf(conversation_two)

    result = nil
    expect do
      result = described_class.new(account: account, dry_run: true).perform
    end.not_to change(ActiveStorage::Blob, :count)

    expect(result).to eq(
      dry_run: true,
      groups: 1,
      repointed_attachments: 2,
      purged_blobs: 2,
      reclaimed_bytes: pdf_bytes.bytesize * 2,
      skipped_groups: 0
    )
    expect(second.reload.file.blob_id).not_to eq(first.file.blob_id)
    expect(third.reload.file.blob_id).not_to eq(first.file.blob_id)
    expect(second.file.blob.service.exist?(second.file.blob.key)).to be(true)
  end

  it 'repoints duplicates to the oldest canonical blob, purges duplicate files, and is idempotent' do
    first = attach_outgoing_pdf(conversation_one)
    second = attach_outgoing_pdf(conversation_two)
    third = attach_outgoing_pdf(conversation_two)
    canonical_blob = first.file.blob
    removed_blobs = [second.file.blob, third.file.blob]

    result = described_class.new(account: account, dry_run: false).perform

    expect(result).to eq(
      dry_run: false,
      groups: 1,
      repointed_attachments: 2,
      purged_blobs: 2,
      reclaimed_bytes: pdf_bytes.bytesize * 2,
      skipped_groups: 0
    )

    expect(second.reload.file.blob_id).to eq(canonical_blob.id)
    expect(third.reload.file.blob_id).to eq(canonical_blob.id)
    expect(canonical_blob.download).to eq(pdf_bytes)

    removed_blobs.each do |blob|
      expect(ActiveStorage::Blob.find_by(id: blob.id)).to be_nil
      expect(blob.service.exist?(blob.key)).to be(false)
    end

    second_run = described_class.new(account: account, dry_run: false).perform
    expect(second_run).to eq(
      dry_run: false,
      groups: 0,
      repointed_attachments: 0,
      purged_blobs: 0,
      reclaimed_bytes: 0,
      skipped_groups: 0
    )
  end

  it 'preserves blobs still referenced by a catalog, another account, or an incoming message' do
    first = attach_outgoing_pdf(conversation_one)
    second = attach_outgoing_pdf(conversation_two)
    shared_blob = second.file.blob

    catalog = create(:catalog, title: 'Catalogo Compartilhado')
    catalog.file.attach(shared_blob)

    incoming = attach_outgoing_pdf(conversation_one, message_type: :incoming)
    incoming_blob = incoming.file.blob
    third = attach_outgoing_pdf(conversation_two)
    third.file.attach(incoming_blob)

    other_account_att = attach_outgoing_pdf(other_conversation)

    result = described_class.new(account: account, dry_run: false).perform

    expect(result).to include(repointed_attachments: 2, purged_blobs: 0, reclaimed_bytes: 0)
    expect(second.reload.file.blob_id).to eq(first.file.blob_id)
    expect(third.reload.file.blob_id).to eq(first.file.blob_id)
    expect(catalog.reload.file.blob_id).to eq(shared_blob.id)
    expect(incoming.reload.file.blob_id).to eq(incoming_blob.id)
    expect(other_account_att.reload.file.blob_id).not_to eq(first.file.blob_id)
  end

  it 'respects the limit option across duplicate blobs' do
    attach_outgoing_pdf(conversation_one, filename: 'a.pdf')
    attach_outgoing_pdf(conversation_two, filename: 'a.pdf')
    attach_outgoing_pdf(conversation_two, filename: 'a.pdf')

    limited = described_class.new(account: account, dry_run: false, limit: 1).perform

    expect(limited[:repointed_attachments]).to eq(1)
    expect(limited[:purged_blobs]).to eq(1)

    remainder = described_class.new(account: account, dry_run: false).perform
    expect(remainder[:repointed_attachments]).to eq(1)
    expect(remainder[:purged_blobs]).to eq(1)
  end

  it 'skips groups when no existing file is present in storage' do
    missing_one = attach_outgoing_pdf(conversation_one, filename: 'missing.pdf', content: '%PDF-missing')
    missing_two = attach_outgoing_pdf(conversation_two, filename: 'missing.pdf', content: '%PDF-missing')
    missing_one.file.blob.delete
    missing_two.file.blob.delete

    result = described_class.new(account: account, dry_run: false).perform

    expect(result[:groups]).to eq(0)
    expect(result[:skipped_groups]).to eq(1)
    expect(result[:repointed_attachments]).to eq(0)
  end
end
