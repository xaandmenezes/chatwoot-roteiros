require 'rails_helper'

RSpec.describe Attachments::PdfBlobDeduplicator do
  let(:account) { create(:account) }
  let(:other_account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).inbox }
  let(:other_inbox) { create(:channel_api, account: other_account).inbox }
  let(:conversation) { create(:conversation, account: account, inbox: inbox) }
  let(:other_conversation) { create(:conversation, account: other_account, inbox: other_inbox) }
  let(:pdf_bytes) { "%PDF-1.4\nsample catalog content\n%%EOF" }

  def uploaded_pdf(content: pdf_bytes, filename: 'catalogo.pdf', content_type: 'application/pdf')
    tempfile = Tempfile.new(['dedup-spec', '.pdf'])
    tempfile.binmode
    tempfile.write(content)
    tempfile.rewind
    ActionDispatch::Http::UploadedFile.new(
      tempfile: tempfile,
      filename: filename,
      type: content_type,
      head: ''
    )
  end

  def create_message_with_pdf(target_conversation:, message_type:, private: false, filename: 'catalogo.pdf', content: pdf_bytes)
    message = create(:message, account: target_conversation.account, inbox: target_conversation.inbox,
                               conversation: target_conversation, message_type: message_type, private: private)
    attachment = message.attachments.create!(account: target_conversation.account, file_type: :file)
    attachment.file.attach(io: StringIO.new(content), filename: filename, content_type: 'application/pdf', identify: false)
    attachment.file.blob
  end

  describe '.find_for_upload' do
    it 'reuses an existing outgoing public PDF blob with matching checksum, size, and filename and rewinds the IO' do
      canonical_blob = create_message_with_pdf(target_conversation: conversation, message_type: :outgoing)
      upload = uploaded_pdf
      upload.tempfile.read(5)

      found = described_class.find_for_upload(account_id: account.id, upload: upload)

      expect(found).to eq(canonical_blob)
      expect(upload.tempfile.pos).to eq(0)
      expect(upload.tempfile.read).to eq(pdf_bytes)
    ensure
      upload&.tempfile&.close!
    end

    it 'does not reuse when the filename differs' do
      create_message_with_pdf(target_conversation: conversation, message_type: :outgoing, filename: 'catalogo-a.pdf')
      upload = uploaded_pdf(filename: 'catalogo-b.pdf')

      expect(described_class.find_for_upload(account_id: account.id, upload: upload)).to be_nil
    ensure
      upload&.tempfile&.close!
    end

    it 'does not reuse across different accounts' do
      create_message_with_pdf(target_conversation: other_conversation, message_type: :outgoing)
      upload = uploaded_pdf

      expect(described_class.find_for_upload(account_id: account.id, upload: upload)).to be_nil
    ensure
      upload&.tempfile&.close!
    end

    it 'does not match incoming messages or private notes' do
      create_message_with_pdf(target_conversation: conversation, message_type: :incoming)
      create_message_with_pdf(target_conversation: conversation, message_type: :outgoing, private: true)
      upload = uploaded_pdf

      expect(described_class.find_for_upload(account_id: account.id, upload: upload)).to be_nil
    ensure
      upload&.tempfile&.close!
    end

    it 'ignores signed_id strings and non-PDF uploads' do
      canonical_blob = create_message_with_pdf(target_conversation: conversation, message_type: :outgoing)
      non_pdf = uploaded_pdf(content: 'plain text', filename: 'notes.txt', content_type: 'text/plain')

      expect(described_class.deduplicable_upload?(canonical_blob.signed_id)).to be(false)
      expect(described_class.find_for_upload(account_id: account.id, upload: canonical_blob.signed_id)).to be_nil
      expect(described_class.find_for_upload(account_id: account.id, upload: non_pdf)).to be_nil
    ensure
      non_pdf&.tempfile&.close!
    end

    it 'ignores candidate blobs whose backing file is missing from storage' do
      missing_blob = create_message_with_pdf(target_conversation: conversation, message_type: :outgoing)
      missing_blob.delete
      upload = uploaded_pdf

      expect(described_class.find_for_upload(account_id: account.id, upload: upload)).to be_nil
    ensure
      upload&.tempfile&.close!
    end
  end
end
