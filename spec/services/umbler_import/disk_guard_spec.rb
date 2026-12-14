require 'rails_helper'

RSpec.describe UmblerImport::DiskGuard do
  describe '#free_gb and #check!' do
    it 'reads available gigabytes for an existing local path using df -Pk' do
      guard = described_class.new(min_free_gb: 0.0, path: Dir.tmpdir)

      expect(guard.free_bytes).to be_a(Integer)
      expect(guard.free_bytes).to be > 0
      expect(guard.free_gb).to be > 0
      expect(guard.check!).to eq(guard.free_gb)
    end

    it 'resolves a non-existent child directory up to its existing ancestor' do
      missing = File.join(Dir.tmpdir, 'umbler-nonexistent-subdir', 'nested')
      guard = described_class.new(min_free_gb: 0.0, path: missing)

      expect(guard.free_gb).to be > 0
    end

    it 'raises LowDiskSpaceError when free space drops below min_free_gb' do
      guard = described_class.new(min_free_gb: 20.0, path: '/app/storage', free_bytes_reader: ->(_path) { 15.gigabytes })

      expect(guard.free_gb).to eq(15.0)
      expect { guard.check! }.to raise_error(described_class::LowDiskSpaceError, /15.0 GB free.*minimum required: 20.0 GB/)
    end

    it 'passes when free space meets min_free_gb and skips check when min_free_gb is 0' do
      healthy = described_class.new(min_free_gb: 20.0, path: '/app/storage', free_bytes_reader: ->(_path) { 25.gigabytes })
      disabled = described_class.new(min_free_gb: 0, path: '/app/storage', free_bytes_reader: ->(_path) { 1.gigabyte })

      expect(healthy.check!).to eq(25.0)
      expect(disabled.check!).to eq(1.0)
    end

    it 'rejects negative or non-numeric min_free_gb' do
      expect { described_class.new(min_free_gb: -1) }.to raise_error(ArgumentError, /non-negative/)
      expect { described_class.new(min_free_gb: 'abc') }.to raise_error(ArgumentError, /Invalid min_free_disk_gb/)
    end
  end
end
