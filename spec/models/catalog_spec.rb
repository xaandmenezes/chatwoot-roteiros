require 'rails_helper'

RSpec.describe Catalog do
  let(:pdf_file) { Rack::Test::UploadedFile.new(Rails.root.join('spec/assets/sample.pdf'), 'application/pdf') }

  describe 'validations' do
    it 'is valid with a title and a PDF file within 30 MB' do
      catalog = build(:catalog)

      expect(catalog).to be_valid
    end

    it 'requires a title and a file on create' do
      catalog = described_class.new

      expect(catalog).not_to be_valid
      expect(catalog.errors[:title]).to be_present
      expect(catalog.errors[:file]).to be_present
    end

    it 'enforces length limits on title, category and validity_description' do
      catalog = build(
        :catalog,
        title: 'a' * 256,
        category: 'b' * 256,
        validity_description: 'c' * 5001
      )

      expect(catalog).not_to be_valid
      expect(catalog.errors[:title]).to be_present
      expect(catalog.errors[:category]).to be_present
      expect(catalog.errors[:validity_description]).to be_present
    end

    it 'allows updating metadata without replacing the attached file' do
      catalog = create(:catalog)
      catalog.title = 'Novo titulo'

      expect(catalog).to be_valid
    end

    it 'rejects detaching the PDF on update' do
      catalog = create(:catalog)

      expect(catalog.update(file: nil)).to be(false)
      expect(catalog.errors[:file]).to be_present

      expect(catalog.reload.update(file: '')).to be(false)
      expect(catalog.errors[:file]).to be_present
    end

    it 'rejects non-PDF files' do
      catalog = described_class.new(title: 'Invalido')
      catalog.file.attach(io: StringIO.new('name,email'), filename: 'contacts.csv', content_type: 'text/csv')

      expect(catalog).not_to be_valid
      expect(catalog.errors[:file]).to include('must be a PDF')
    end

    it 'rejects files larger than 30 MB and accepts files at the 30 MB limit' do
      catalog = build(:catalog)
      allow(catalog.file.blob).to receive(:byte_size).and_return(Catalog::MAX_FILE_SIZE + 1)
      expect(catalog).not_to be_valid
      expect(catalog.errors[:file]).to include('must be 30 MB or smaller')

      allow(catalog.file.blob).to receive(:byte_size).and_return(Catalog::MAX_FILE_SIZE)
      expect(catalog).to be_valid
    end
  end

  describe 'associations' do
    it 'prevents destroying a catalog that has deliveries' do
      catalog = create(:catalog)
      conversation = create(:conversation)
      CatalogDelivery.create!(
        catalog: catalog,
        conversation: conversation,
        attempt_key: 'attempt-1',
        file_version: catalog.file_version
      )

      expect { catalog.destroy! }.to raise_error(ActiveRecord::DeleteRestrictionError)
    end
  end

  describe '.search' do
    let!(:northeast) { create(:catalog, title: 'Praias do Nordeste', category: 'Verao 100%') }
    let!(:south) { create(:catalog, title: 'Serra_Gaucha', category: 'Inverno') }

    it 'returns all catalogs when the query is blank or null bytes only' do
      expect(described_class.search(nil)).to contain_exactly(northeast, south)
      expect(described_class.search("  \0  ")).to contain_exactly(northeast, south)
    end

    it 'matches title or category case-insensitively and escapes SQL LIKE wildcards' do
      expect(described_class.search('praias')).to contain_exactly(northeast)
      expect(described_class.search('inverno')).to contain_exactly(south)
      expect(described_class.search('100%')).to contain_exactly(northeast)
      expect(described_class.search('Serra_')).to contain_exactly(south)
      expect(described_class.search('SerraX')).to be_empty
    end
  end

  describe 'scopes and helpers' do
    it 'filters active vs archived and orders by most recently updated' do
      older = create(:catalog, updated_at: 2.days.ago)
      newer = create(:catalog, updated_at: 1.day.ago)
      archived = create(:catalog, archived_at: Time.current)

      expect(described_class.active).to contain_exactly(older, newer)
      expect(described_class.archived).to contain_exactly(archived)
      expect(described_class.active.ordered).to eq([newer, older])
      expect(archived.archived?).to be(true)
      expect(older.archived?).to be(false)
    end

    it 'sanitizes pdf_filename and exposes file_version' do
      catalog = build(:catalog, title: "Roteiro\n2026 / Verao\\Sul")
      expect(catalog.pdf_filename).to eq('Roteiro 2026 - Verao-Sul.pdf')

      blank_title_catalog = build(:catalog, title: "\n\t")
      expect(blank_title_catalog.pdf_filename).to eq('catalogo.pdf')

      persisted = create(:catalog)
      expect(persisted.file_version).to eq(persisted.file.blob.id.to_s)
      expect(described_class.new(title: 'Sem anexo').file_version).to be_nil
    end
  end
end
