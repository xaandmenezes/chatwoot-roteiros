require 'rails_helper'

RSpec.describe Ryze::PayloadSchemaLogger do
  let(:jid) { '5511999999999@s.whatsapp.net' }
  let(:long_key) { 'a' * 49 }
  let(:numeric_key) { '123456' }
  let(:source_id) { 'ryze-msg-001' }
  let(:base_payload) do
    ActionController::Parameters.new(
      event: 'message.exchange',
      instanceData: { instance: 'psr-instance', token: 'secret-provider-token' },
      data: {
        id: source_id,
        direction: 'incoming',
        timestamp: '2026-11-29T12:00:00Z',
        chat: { jid: jid, lid: '100200300400500@lid', type: 'private', name: 'Alice Silva' },
        message: {
          type: 'text',
          content: 'Oi vim pelo anuncio',
          referral: {
            sourceUrl: 'https://fb.me/ad-link-123',
            ctwaClid: 'ctwa-secret-click-id',
            sourceType: 'ad'
          },
          contextInfo: {
            externalAdReply: {
              title: 'Seguro Viagem PSR',
              renderLargerThumbnail: true,
              mediaType: 1
            }
          },
          attachments: [
            { mimeType: 'image/jpeg', size: 4096 },
            { secondOnlyKey: 'should-not-appear' }
          ],
          mentions: []
        }.merge(jid => { receipt: true }, numeric_key => 42, long_key => false)
      }
    )
  end

  def capture_schema_logs
    logs = []
    allow(Rails.logger).to receive(:info).and_call_original
    allow(Rails.logger).to receive(:info).with(/\ARyze payload schema /) { |line| logs << line }
    yield
    logs
  end

  it 'does not log when RYZE_LOG_PAYLOAD_SCHEMA is unset or false' do
    unset_logs = capture_schema_logs do
      with_modified_env(RYZE_LOG_PAYLOAD_SCHEMA: nil) { described_class.log_if_enabled(base_payload) }
    end
    false_logs = capture_schema_logs do
      with_modified_env(RYZE_LOG_PAYLOAD_SCHEMA: 'false') { described_class.log_if_enabled(base_payload) }
    end

    expect(unset_logs).to be_empty
    expect(false_logs).to be_empty
  end

  it 'skips outgoing payloads even when enabled' do
    outgoing_payload = ActionController::Parameters.new(
      base_payload.to_unsafe_h.deep_merge(data: { direction: 'outgoing' })
    )

    logs = capture_schema_logs do
      with_modified_env(RYZE_LOG_PAYLOAD_SCHEMA: 'true') { described_class.log_if_enabled(outgoing_payload) }
    end

    expect(logs).to be_empty
  end

  it 'logs nested paths, scalar types, allowlisted metadata, and redacts dynamic keys without leaking PII' do
    logs = capture_schema_logs do
      with_modified_env(RYZE_LOG_PAYLOAD_SCHEMA: 'true') { described_class.log_if_enabled(base_payload) }
    end

    expect(logs.size).to eq(1)
    line = logs.first
    expected_id_hash = Digest::SHA256.hexdigest(source_id).first(16)
    expect(line).to start_with("Ryze payload schema direction=incoming chat_type=private message_type=text id_hash=#{expected_id_hash} keys=")

    parsed_keys = JSON.parse(line.split('keys=', 2).last)
    expect(parsed_keys).to include(
      'chat.jid' => ['String'],
      'message.referral.sourceUrl' => ['String'],
      'message.contextInfo.externalAdReply.renderLargerThumbnail' => ['TrueClass'],
      'message.contextInfo.externalAdReply.mediaType' => ['Integer'],
      'message.attachments[].mimeType' => ['String'],
      'message.mentions' => ['EmptyArray'],
      'message.<redacted_key>.receipt' => ['TrueClass'],
      'message.<redacted_key>' => %w[Integer FalseClass]
    )
    expect(parsed_keys).not_to have_key('message.attachments[].secondOnlyKey')
    expect(line).not_to include(
      'Oi vim pelo anuncio', 'https://fb.me/ad-link-123', 'ctwa-secret-click-id', 'Seguro Viagem PSR',
      'Alice Silva', jid, '100200300400500@lid', 'secret-provider-token', numeric_key, long_key, source_id
    )
  end

  it 'maps unknown chat and message types to other and missing id to missing' do
    unknown_payload = ActionController::Parameters.new(
      data: {
        direction: 'incoming',
        chat: { type: 'broadcast_channel' },
        message: { type: 'custom_provider_event' }
      }
    )

    logs = capture_schema_logs do
      with_modified_env(RYZE_LOG_PAYLOAD_SCHEMA: 'true') { described_class.log_if_enabled(unknown_payload) }
    end

    expect(logs.first).to include('direction=incoming chat_type=other message_type=other id_hash=missing')
  end

  it 'bounds depth and maximum tracked key paths' do
    deep_hash = { leaf: 'value' }
    12.times { |idx| deep_hash = { "level_#{idx}" => deep_hash } }
    wide_hash = (1..140).each_with_object({}) { |idx, acc| acc["key_#{idx}"] = 'x' }
    bounded_payload = ActionController::Parameters.new(
      data: { direction: 'incoming', deep: deep_hash, wide: wide_hash }
    )

    logs = capture_schema_logs do
      with_modified_env(RYZE_LOG_PAYLOAD_SCHEMA: 'true') { described_class.log_if_enabled(bounded_payload) }
    end

    parsed_keys = JSON.parse(logs.first.split('keys=', 2).last)
    expect(parsed_keys.size).to be <= described_class::MAX_PATHS
    expect(parsed_keys.keys.none? { |path| path.include?('leaf') }).to be(true)
  end

  it 'rescues internal failures and logs a warning without raising' do
    allow(Rails.logger).to receive(:warn)
    allow(described_class).to receive(:new).and_raise(RuntimeError, 'boom')

    expect do
      with_modified_env(RYZE_LOG_PAYLOAD_SCHEMA: 'true') { described_class.log_if_enabled(base_payload) }
    end.not_to raise_error

    expect(Rails.logger).to have_received(:warn).with('Ryze payload schema log failed (RuntimeError)')
  end
end
