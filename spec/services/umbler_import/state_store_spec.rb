require 'rails_helper'
require 'tmpdir'

RSpec.describe UmblerImport::StateStore do
  let(:temp_dir) { Dir.mktmpdir('umbler-state-spec') }
  let(:state_file) { File.join(temp_dir, 'batch-1.json') }
  let(:store) { described_class.new(batch_id: 'batch-1', state_file: state_file) }
  let(:metadata) { { 'account_id' => 1, 'inbox_id' => 2, 'filter_mode' => 'activity' } }
  let(:channels) { [{ 'id' => 'ch-1', 'name' => 'PSR 02' }] }

  after { FileUtils.rm_rf(temp_dir) }

  it 'initializes, saves atomically, and reloads state across runs' do
    state = store.load_or_initialize(metadata: metadata, channels: channels)
    store.advance_channel_cursor!(state['channels']['ch-1'], 25, 'chat-25')
    store.save!(state)

    reloaded = store.load_or_initialize(metadata: metadata, channels: channels)
    expect(reloaded['channels']['ch-1']).to include('next_skip' => 25, 'last_chat_id' => 'chat-25', 'processed_in_channel' => 1)
    expect(Dir.glob(File.join(temp_dir, '*.tmp.*'))).to be_empty
  end

  it 'rejects resuming a state file belonging to another account or inbox' do
    state = store.load_or_initialize(metadata: metadata, channels: channels)
    store.save!(state)

    expect do
      store.load_or_initialize(metadata: metadata.merge('inbox_id' => 99), channels: channels)
    end.to raise_error(ArgumentError, /belongs to account=1 inbox=2/)
  end

  it 'rejects unsafe batch_ids with path traversal characters or dots' do
    expect { described_class.new(batch_id: '../evil') }.to raise_error(ArgumentError, /Invalid batch_id/)
    expect { described_class.new(batch_id: '..') }.to raise_error(ArgumentError, /Invalid batch_id/)
    expect { described_class.new(batch_id: '.') }.to raise_error(ArgumentError, /Invalid batch_id/)
  end

  it 'rejects mismatched explicit filter_mode or batch_id on resume' do
    state = store.load_or_initialize(metadata: metadata, channels: channels)
    store.save!(state)

    expect do
      store.load_or_initialize(
        metadata: metadata.merge('filter_mode' => 'created'), channels: channels, explicit_checks: { filter_mode: true }
      )
    end.to raise_error(ArgumentError, /has filter_mode="activity"/)

    other_store = described_class.new(batch_id: 'other-batch', state_file: state_file)
    expect do
      other_store.load_or_initialize(metadata: metadata, channels: channels, explicit_checks: { batch_id: true })
    end.to raise_error(ArgumentError, /has batch_id="batch-1"/)
  end

  it 'redacts contiguous and formatted phone numbers and bearer tokens when recording failures' do
    state = store.load_or_initialize(metadata: metadata, channels: channels)
    error = StandardError.new('Failed for +55 (73) 99911-2233 and +5573999112233 with Bearer secret-token-123')

    store.record_failure(state, channel_id: 'ch-1', chat_id: 'chat-1', error: error)

    recorded = state['failures'].sole
    expect(recorded['error_message']).not_to include('99911-2233', '5573999112233', 'secret-token-123')
    expect(recorded['error_message']).to include('[REDACTED_PHONE]', 'Bearer [REDACTED]')
  end
end
