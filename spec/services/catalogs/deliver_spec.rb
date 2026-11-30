require 'rails_helper'

RSpec.describe Catalogs::Deliver do
  let(:account) { create(:account) }
  let(:inbox) { create(:inbox, account: account) }
  let(:conversation) { create(:conversation, account: account, inbox: inbox) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:catalog) { create(:catalog, title: 'Praias do Nordeste') }
  let(:attempt_key) { 'attempt-1' }

  def build_service(overrides = {})
    described_class.new(
      catalog: overrides.fetch(:catalog, catalog),
      conversation: overrides.fetch(:conversation, conversation),
      user: overrides.fetch(:user, agent),
      attempt_key: overrides.fetch(:attempt_key, attempt_key),
      file_version: overrides.fetch(:file_version, catalog.file_version)
    )
  end

  it 'validates attempt_key before downloading the PDF from storage' do
    expect(catalog.file.blob).not_to receive(:open)

    expect do
      build_service(attempt_key: '').perform
    end.to raise_error(ActiveRecord::RecordInvalid)

    expect do
      build_service(attempt_key: 'a' * (CatalogDelivery::MAX_ATTEMPT_KEY_LENGTH + 1)).perform
    end.to raise_error(ActiveRecord::RecordInvalid)
  end

  it 'raises CatalogChanged and cleans up the tempfile when ActiveStorage::FileNotFoundError occurs' do
    tempfile = Tempfile.new(['catalog-test', '.pdf'])
    tempfile_path = tempfile.path
    allow(Tempfile).to receive(:new).and_call_original
    allow(Tempfile).to receive(:new).with(['catalog', '.pdf']).and_return(tempfile)
    allow(catalog.file.blob).to receive(:open).and_raise(ActiveStorage::FileNotFoundError)

    expect do
      build_service.perform
    end.to raise_error(Catalogs::Deliver::CatalogChanged)

    expect(tempfile.closed?).to be(true)
    expect(File.exist?(tempfile_path)).to be(false)
    expect(CatalogDelivery.count).to eq(0)
  end

  it 'rechecks archived status inside the transaction before creating the message' do
    service = build_service
    allow(service).to receive(:catalog_upload).and_wrap_original do |original|
      upload = original.call
      Catalog.find(catalog.id).update!(archived_at: Time.current)
      upload
    end

    expect do
      service.perform
    end.to raise_error(Catalogs::Deliver::CatalogArchived)

    expect(CatalogDelivery.count).to eq(0)
    expect(conversation.messages.count).to eq(0)
  end

  it 'rechecks file_version inside the transaction when the PDF changes concurrently' do
    service = build_service
    allow(service).to receive(:catalog_upload).and_wrap_original do |original|
      upload = original.call
      other_catalog = create(:catalog)
      Catalog.find(catalog.id).file.attach(other_catalog.file.blob)
      upload
    end

    expect do
      service.perform
    end.to raise_error(Catalogs::Deliver::CatalogChanged)

    expect(CatalogDelivery.count).to eq(0)
    expect(conversation.messages.count).to eq(0)
  end

  it 'returns the winning delivery on a concurrent RecordNotUnique race with matching catalog and version' do
    winner = CatalogDelivery.create!(
      catalog: catalog,
      conversation: conversation,
      user: agent,
      attempt_key: attempt_key,
      file_version: catalog.file_version
    )

    service = build_service
    allow(service).to receive(:existing_delivery).and_return(nil, winner)
    allow(service).to receive(:validate_delivery_attributes!)
    allow(service).to receive(:create_delivery).and_raise(ActiveRecord::RecordNotUnique.new('duplicate key'))

    expect(service.perform).to eq(winner)
  end

  it 'raises AttemptMismatch on a concurrent RecordInvalid race when catalog or version differs' do
    other_catalog = create(:catalog)
    winner = CatalogDelivery.create!(
      catalog: other_catalog,
      conversation: conversation,
      user: agent,
      attempt_key: attempt_key,
      file_version: other_catalog.file_version
    )

    service = build_service
    allow(service).to receive(:existing_delivery).and_return(nil, winner)
    allow(service).to receive(:validate_delivery_attributes!)
    allow(service).to receive(:create_delivery).and_raise(ActiveRecord::RecordInvalid.new(CatalogDelivery.new))

    expect do
      service.perform
    end.to raise_error(Catalogs::Deliver::AttemptMismatch)
  end

  it 'rolls back CatalogDelivery and cleans up the tempfile when Messages::MessageBuilder fails' do
    tempfile = Tempfile.new(['catalog-test', '.pdf'])
    tempfile_path = tempfile.path
    allow(Tempfile).to receive(:new).and_call_original
    allow(Tempfile).to receive(:new).with(['catalog', '.pdf']).and_return(tempfile)
    builder = instance_double(Messages::MessageBuilder)
    allow(Messages::MessageBuilder).to receive(:new).and_return(builder)
    allow(builder).to receive(:perform).and_raise(StandardError, 'delivery failed')

    expect do
      build_service.perform
    end.to raise_error(StandardError, 'delivery failed')

    expect(CatalogDelivery.count).to eq(0)
    expect(conversation.messages.count).to eq(0)
    expect(tempfile.closed?).to be(true)
    expect(File.exist?(tempfile_path)).to be(false)
  end
end
