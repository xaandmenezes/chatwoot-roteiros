require 'rails_helper'

RSpec.describe Sticker do
  def build_animated_webp(width: 512, height: 512)
    w = width - 1
    h = height - 1
    'RIFF'.b + [22].pack('V') + 'WEBPVP8X'.b + [10].pack('V') + [0x02, 0, 0, 0].pack('C4') +
      [w & 0xFF, (w >> 8) & 0xFF, (w >> 16) & 0xFF, h & 0xFF, (h >> 8) & 0xFF, (h >> 16) & 0xFF].pack('C6')
  end

  def build_jpeg
    "\xFF\xD8\xFF\xE0\x00\x10JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00\xFF\xD9".b
  end

  def build_gif
    'GIF89a'.b + [128, 64].pack('v2') + "\x00\x00\x00".b
  end

  describe 'validations' do
    it 'accepts PNG, JPEG, GIF, static WebP, and 512x512 animated WebP' do
      account = create(:account)
      expect(build(:sticker, account: account)).to be_valid
      expect(build(:sticker, :png, account: account)).to be_valid
      expect(build(:sticker, :animated_webp, account: account)).to be_valid

      jpeg_sticker = described_class.new(account: account, title: 'JPEG')
      jpeg_sticker.file.attach(io: StringIO.new(build_jpeg), filename: 'photo.jpg', content_type: 'image/jpeg')
      expect(jpeg_sticker).to be_valid

      gif_sticker = described_class.new(account: account, title: 'GIF')
      gif_sticker.file.attach(io: StringIO.new(build_gif), filename: 'anim.gif', content_type: 'image/gif')
      expect(gif_sticker).to be_valid
    end

    it 'requires account, title, and file' do
      sticker = described_class.new

      expect(sticker).not_to be_valid
      expect(sticker.errors[:account]).to be_present
      expect(sticker.errors[:title]).to be_present
      expect(sticker.errors[:file]).to be_present
    end

    it 'enforces length limits on title, category, pack_name, and pack_publisher' do
      sticker = build(
        :sticker,
        title: 'a' * 256,
        category: 'b' * 256,
        pack_name: 'c' * 129,
        pack_publisher: 'd' * 129
      )

      expect(sticker).not_to be_valid
      expect(sticker.errors[:title]).to be_present
      expect(sticker.errors[:category]).to be_present
      expect(sticker.errors[:pack_name]).to be_present
      expect(sticker.errors[:pack_publisher]).to be_present
    end

    it 'rejects unsupported file types and spoofed files' do
      account = create(:account)

      csv_sticker = described_class.new(account: account, title: 'CSV')
      csv_sticker.file.attach(io: StringIO.new('a,b'), filename: 'data.csv', content_type: 'text/csv')
      expect(csv_sticker).not_to be_valid
      expect(csv_sticker.errors[:file]).to include('must be a valid PNG, JPEG, GIF, or WebP image')

      fake_webp = described_class.new(account: account, title: 'Fake WebP')
      fake_webp.file.attach(io: StringIO.new('not a webp'), filename: 'fake.webp', content_type: 'image/webp')
      expect(fake_webp).not_to be_valid
      expect(fake_webp.errors[:file]).to include('must be a valid PNG, JPEG, GIF, or WebP image')

      spoofed_blob = ActiveStorage::Blob.create_and_upload!(
        io: Rails.root.join('spec/assets/avatar.png').open,
        filename: 'spoof.webp',
        content_type: 'image/webp',
        identify: false
      )
      spoofed = described_class.new(account: account, title: 'Spoofed Blob')
      spoofed.file.attach(spoofed_blob)
      expect(spoofed).not_to be_valid
      expect(spoofed.errors[:file]).to include('must be a valid PNG, JPEG, GIF, or WebP image')
    end

    it 'rejects static files over 16 MB and accepts files at 16 MB' do
      sticker = build(:sticker)
      allow(sticker.file.blob).to receive(:byte_size).and_return(described_class::MAX_FILE_SIZE + 1)
      expect(sticker).not_to be_valid
      expect(sticker.errors[:file]).to include('must be 16 MB or smaller')

      allow(sticker.file.blob).to receive(:byte_size).and_return(described_class::MAX_FILE_SIZE)
      expect(sticker).to be_valid
    end

    it 'enforces 1 MB size and 512x512 dimension limits on animated WebP' do
      account = create(:account)
      oversized_animated = build(:sticker, :animated_webp, account: account)
      allow(oversized_animated.file.blob).to receive(:byte_size).and_return(described_class::MAX_ANIMATED_WEBP_SIZE + 1)
      expect(oversized_animated).not_to be_valid
      expect(oversized_animated.errors[:file]).to include('animated WebP stickers must be 1 MB or smaller')

      wrong_dims = described_class.new(account: account, title: 'Wrong size')
      wrong_dims.file.attach(io: StringIO.new(build_animated_webp(width: 256, height: 512)),
                             filename: 'wrong.webp', content_type: 'image/webp')
      expect(wrong_dims).not_to be_valid
      expect(wrong_dims.errors[:file]).to include('animated WebP stickers must be 512x512 pixels')
    end

    it 'populates animated, width, and height on save and supports metadata-only updates without reading storage' do
      sticker = create(:sticker, :animated_webp)
      expect(sticker).to have_attributes(animated: true, width: 512, height: 512)

      File.delete(ActiveStorage::Blob.service.path_for(sticker.file.blob.key))
      expect(sticker.update(title: 'Novo titulo')).to be(true)
      expect(sticker.reload.title).to eq('Novo titulo')
    end

    it 'rejects detaching the file on update' do
      sticker = create(:sticker)

      expect(sticker.update(file: nil)).to be(false)
      expect(sticker.errors[:file]).to be_present

      expect(sticker.reload.update(file: '')).to be(false)
      expect(sticker.errors[:file]).to be_present
    end
  end

  describe 'pack metadata and filename helpers' do
    it 'falls back from env to default pack metadata when overrides are blank' do
      sticker = build(:sticker)

      with_modified_env(RYZE_STICKER_PACK_NAME: nil, RYZE_STICKER_PACK_PUBLISHER: nil) do
        expect(sticker.effective_pack_name).to eq(described_class::DEFAULT_PACK_NAME)
        expect(sticker.effective_pack_publisher).to eq(described_class::DEFAULT_PACK_PUBLISHER)
      end

      with_modified_env(RYZE_STICKER_PACK_NAME: 'Env Pack', RYZE_STICKER_PACK_PUBLISHER: 'Env Pub') do
        expect(sticker.effective_pack_name).to eq('Env Pack')
        expect(sticker.effective_pack_publisher).to eq('Env Pub')
      end
    end

    it 'prefers sticker overrides over account settings and env defaults' do
      account = create(:account, sticker_pack_name: 'Account Pack', sticker_pack_publisher: 'Account Pub')
      sticker = build(:sticker, account: account)

      with_modified_env(RYZE_STICKER_PACK_NAME: 'Env Pack', RYZE_STICKER_PACK_PUBLISHER: 'Env Pub') do
        expect(sticker.effective_pack_name).to eq('Account Pack')
        expect(sticker.effective_pack_publisher).to eq('Account Pub')

        sticker.pack_name = 'Sticker Pack'
        sticker.pack_publisher = 'Sticker Pub'
        expect(sticker.effective_pack_name).to eq('Sticker Pack')
        expect(sticker.effective_pack_publisher).to eq('Sticker Pub')
      end
    end

    it 'sanitizes download_filename and maps content type extensions' do
      webp = build(:sticker, title: "Bom\ndia / Sol\\Mar")
      expect(webp.download_filename).to eq('Bom dia - Sol-Mar.webp')

      png = build(:sticker, :png, title: "\n\t")
      expect(png.download_filename).to eq('sticker.png')
    end
  end

  describe '.search and scopes' do
    let(:account) { create(:account) }
    let!(:greeting) { create(:sticker, account: account, title: 'Bom dia 100%', category: 'Manha_Sol', updated_at: 2.days.ago) }
    let!(:night) { create(:sticker, account: account, title: 'Boa noite', category: 'Noite', updated_at: 1.day.ago) }
    let!(:archived) { create(:sticker, :archived, account: account, title: 'Antiga') }

    it 'searches safely by title and category with escaped SQL LIKE wildcards' do
      expect(described_class.search(nil)).to contain_exactly(greeting, night, archived)
      expect(described_class.search("  \0  ")).to contain_exactly(greeting, night, archived)
      expect(described_class.search('100%')).to contain_exactly(greeting)
      expect(described_class.search('Manha_')).to contain_exactly(greeting)
      expect(described_class.search('ManhaX')).to be_empty
    end

    it 'filters active vs archived and orders by most recently updated' do
      expect(described_class.active.ordered).to eq([night, greeting])
      expect(described_class.archived).to contain_exactly(archived)
      expect(archived.archived?).to be(true)
      expect(greeting.archived?).to be(false)
    end
  end
end
