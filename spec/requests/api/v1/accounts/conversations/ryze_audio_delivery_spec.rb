require 'rails_helper'

RSpec.describe 'Delivery callbacks for outgoing Ryze audio', type: :request do
  let(:account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).inbox }
  let(:conversation) { create(:conversation, account: account, inbox: inbox).reload }
  let(:bridge) { create(:user, account: account, role: :administrator) }
  let(:audio) do
    create(:message, account: account, conversation: conversation, inbox: inbox, message_type: :outgoing).tap do |message|
      message.attachments.create!(account: account, file_type: :audio,
                                  file: { io: Rails.root.join('spec/assets/sample.ogg').open, filename: 'voice.ogg', content_type: 'audio/ogg' })
    end
  end
  let(:path) { "/api/v1/accounts/#{account.id}/conversations/#{conversation.display_id}/messages/#{audio.id}" }
  let(:provider_error) { 'Provider rejected this audio' }

  around do |example|
    with_modified_env(RYZE_INBOX_ID: inbox.id.to_s, RYZE_NATIVE_BRIDGE_USER_ID: bridge.id.to_s) { example.run }
  end

  def callback(status, error = nil, headers: { api_access_token: bridge.access_token.token })
    patch path, params: { status: status, external_error: error }.compact, headers: headers
    expect(response).to have_http_status(:success)
  end

  def fetch_error(cause_class, message = cause_class.name)
    raise cause_class
  rescue cause_class
    raise SafeFetch::FetchError, message
  end

  def read_timeout
    fetch_error(Net::ReadTimeout, 'read timed out')
  end

  def submit_webhook
    Webhooks::Trigger.execute('https://ryze.example/callback', { event: 'message_created', id: audio.id }, :api_inbox_webhook)
  end

  # Creating the audio attachment publishes its own update; count only what the callbacks add.
  def count_message_updates
    audio
    count = 0
    allow(Rails.configuration.dispatcher).to receive(:dispatch).and_wrap_original do |original, *args, **kwargs|
      count += 1 if args.first.to_s == 'message.updated'
      original.call(*args, **kwargs)
    end
    yield
    count
  end

  it 'keeps the explicit bridge acknowledgment when its HTTP request subsequently times out' do
    allow(SafeFetch).to receive(:fetch) do
      callback('sent')
      read_timeout
    end
    submit_webhook
    expect(audio.reload).to have_attributes(status: 'sent', external_error: nil)
  end

  it 'blocks resend while the result is unknown and recovers on a later bridge acknowledgment' do
    allow(SafeFetch).to receive(:fetch) { read_timeout }
    submit_webhook
    expect(audio.reload).to have_attributes(status: 'failed', external_error: 'ryze_delivery_unknown')
    expect { post "#{path}/retry", headers: bridge.create_new_auth_token }.not_to have_enqueued_job(SendReplyJob)
    expect(response).to have_http_status(:conflict)
    callback('sent')
    expect(audio.reload).to have_attributes(status: 'sent', external_error: nil)
  end

  it 'keeps a gateway timeout unconfirmed rather than treating it as a rejection' do
    allow(SafeFetch).to receive(:fetch).and_raise(SafeFetch::HttpError, '504 Gateway Timeout')
    submit_webhook
    expect(audio.reload.external_error).to eq('ryze_delivery_unknown')
  end

  it 'keeps an internal server error unconfirmed rather than treating it as a rejection' do
    allow(SafeFetch).to receive(:fetch).and_raise(SafeFetch::HttpError, '500 Internal Server Error')
    submit_webhook
    expect(audio.reload.external_error).to eq('ryze_delivery_unknown')
  end

  ['502 Bad Gateway', '503 Service Unavailable'].each do |http_error|
    it "keeps #{http_error} retryable without locking the audio" do
      allow(SafeFetch).to receive(:fetch).and_raise(SafeFetch::HttpError, http_error)
      submit_webhook
      expect(audio.reload).to have_attributes(status: 'failed', external_error: http_error)
      expect { post "#{path}/retry", headers: bridge.create_new_auth_token }.to have_enqueued_job(SendReplyJob).with(audio.id)
      expect(response).to have_http_status(:success)
    end
  end

  [Errno::ECONNREFUSED, Errno::EHOSTUNREACH, Errno::ENETUNREACH, SocketError].each do |cause_class|
    it "keeps #{cause_class} retryable without locking the audio" do
      allow(SafeFetch).to receive(:fetch) { fetch_error(cause_class, 'connection failed') }
      submit_webhook
      expect(audio.reload).to have_attributes(status: 'failed', external_error: 'connection failed')
      expect { post "#{path}/retry", headers: bridge.create_new_auth_token }.to have_enqueued_job(SendReplyJob).with(audio.id)
      expect(response).to have_http_status(:success)
    end
  end

  it 'makes a definite rejection retryable even if the provider omits a diagnostic' do
    allow(SafeFetch).to receive(:fetch) { read_timeout }
    submit_webhook
    callback('failed')
    expect(audio.reload).to have_attributes(status: 'failed', external_error: 'ryze_delivery_failed')
    expect { post "#{path}/retry", headers: bridge.create_new_auth_token }.to have_enqueued_job(SendReplyJob).with(audio.id)
  end

  it 'accepts a real negative delivery callback after acceptance, including on redelivery' do
    callback('sent')
    2.times { callback('failed', provider_error) }
    expect(audio.reload).to have_attributes(status: 'failed', external_error: provider_error)
  end

  it 'publishes each provider acknowledgment once and keeps the delivered state' do
    updates = count_message_updates do
      callback('sent')
      callback('sent')
      callback('delivered')
    end
    expect(updates).to eq(2)
    expect(audio.reload).to have_attributes(status: 'delivered', external_error: nil)
  end

  it 'records one failure event and keeps the first reason when the provider repeats the rejection' do
    updates = count_message_updates do
      callback('failed', provider_error)
      callback('failed', 'Provider rejected this audio again')
      callback('failed', provider_error)
    end
    expect(updates).to eq(1)
    expect(audio.reload).to have_attributes(status: 'failed', external_error: provider_error)
  end

  it 'keeps the first transport failure instead of rewriting the same failed delivery' do
    allow(SafeFetch).to receive(:fetch).and_raise(SafeFetch::HttpError, '502 Bad Gateway')
    updates = count_message_updates do
      submit_webhook
      allow(SafeFetch).to receive(:fetch).and_raise(SafeFetch::HttpError, '503 Service Unavailable')
      submit_webhook
    end
    expect(updates).to eq(1)
    expect(audio.reload).to have_attributes(status: 'failed', external_error: '502 Bad Gateway')
  end

  it 'replaces an unconfirmed transport failure with the provider rejection that follows it' do
    allow(SafeFetch).to receive(:fetch) { read_timeout }
    submit_webhook
    updates = count_message_updates { callback('failed', provider_error) }
    expect(updates).to eq(1)
    expect(audio.reload).to have_attributes(status: 'failed', external_error: provider_error)
  end

  it 'does not publish a failure for a rejection that arrives after delivery' do
    callback('delivered')
    updates = count_message_updates { callback('failed', provider_error) }
    expect(updates).to eq(0)
    expect(audio.reload).to have_attributes(status: 'delivered', external_error: nil)
  end

  it 'preserves a provider rejection across a late acceptance and local HTTP error, until delivery is confirmed' do
    callback('failed', provider_error)
    callback('sent')
    allow(SafeFetch).to receive(:fetch).and_raise(SafeFetch::FetchError, 'read timed out')
    submit_webhook
    expect(audio.reload).to have_attributes(status: 'failed', external_error: provider_error)
    callback('delivered')
    expect(audio.reload).to have_attributes(status: 'delivered', external_error: nil)
  end

  it 'preserves a delivered audio created before bridge receipts were recorded' do
    audio.update!(status: :delivered)
    callback('failed', provider_error)
    allow(SafeFetch).to receive(:fetch) { read_timeout }
    submit_webhook
    expect(audio.reload).to have_attributes(status: 'delivered', external_error: nil)
  end

  it 'preserves a confirmed receipt when a stale negative callback arrives' do
    callback('delivered')
    callback('failed', provider_error)
    expect(audio.reload).to have_attributes(status: 'delivered', external_error: nil)
  end

  it 'does not mistake the ordinary initial status or the agent session for a provider acknowledgment' do
    callback('sent', headers: bridge.create_new_auth_token)
    allow(SafeFetch).to receive(:fetch).and_raise(SafeFetch::HttpError, '422 Unprocessable Content')
    submit_webhook
    expect(audio.reload).to have_attributes(status: 'failed', external_error: '422 Unprocessable Content')
  end

  it 'keeps the original handling for a message whose receipt could refer to another attachment' do
    audio.attachments.create!(account: account, file_type: :location, coordinates_lat: 1, coordinates_long: 1)
    callback('sent')
    allow(SafeFetch).to receive(:fetch).and_raise(SafeFetch::FetchError, 'timed out')
    submit_webhook
    expect(audio.reload).to have_attributes(status: 'failed', external_error: 'timed out')
  end

  it 'starts a fresh attempt when an agent retries a rejected audio' do
    callback('failed', provider_error)
    post "#{path}/retry", headers: bridge.create_new_auth_token
    expect(response).to have_http_status(:success)
    allow(SafeFetch).to receive(:fetch).and_raise(SafeFetch::FetchError, 'retry timed out')
    submit_webhook
    expect(audio.reload).to have_attributes(status: 'failed', external_error: 'retry timed out')
  end

  it 'enforces delivery guards on unattributed updates without recording a bridge receipt' do
    callback('delivered')
    callback('failed', provider_error, headers: bridge.create_new_auth_token)
    expect(audio.reload).to have_attributes(status: 'delivered', external_error: nil)
  end

  it 'ignores a stale unattributed sent update after a bridge failure' do
    callback('failed', provider_error)
    callback('sent', headers: bridge.create_new_auth_token)
    expect(audio.reload).to have_attributes(status: 'failed', external_error: provider_error)
  end

  it 'preserves the previous failure reason when the bridge sends an empty external_error' do
    callback('failed', provider_error)
    callback('failed', '')
    expect(audio.reload).to have_attributes(status: 'failed', external_error: provider_error)
  end

  it 'keeps non-media attachments and text-only messages outside the delivery guard scope' do
    text_only = create(:message, account: account, conversation: conversation, inbox: inbox, message_type: :outgoing, content: 'Oi')
    location_msg = create(:message, account: account, conversation: conversation, inbox: inbox, message_type: :outgoing).tap do |msg|
      msg.attachments.create!(account: account, file_type: :location, coordinates_lat: 1, coordinates_long: 1)
    end

    expect(Ryze::AudioDelivery.applies?(text_only)).to be(false)
    expect(Ryze::AudioDelivery.applies?(location_msg)).to be(false)
  end

  [
    [:file, 'sample.pdf', 'application/pdf'],
    [:image, 'sample.png', 'image/png'],
    [:video, 'sample.mp4', 'video/mp4']
  ].each do |file_type, asset_name, content_type|
    it "guards #{file_type} attachments against read timeouts and recovers on bridge confirmation" do
      media = create(:message, account: account, conversation: conversation, inbox: inbox, message_type: :outgoing).tap do |message|
        message.attachments.create!(
          account: account,
          file_type: file_type,
          file: { io: Rails.root.join('spec/assets', asset_name).open, filename: asset_name, content_type: content_type }
        )
      end
      media_path = "/api/v1/accounts/#{account.id}/conversations/#{conversation.display_id}/messages/#{media.id}"

      allow(SafeFetch).to receive(:fetch) { read_timeout }
      Webhooks::Trigger.execute('https://ryze.example/callback', { event: 'message_created', id: media.id }, :api_inbox_webhook)

      expect(media.reload).to have_attributes(status: 'failed', external_error: 'ryze_delivery_unknown')
      post "#{media_path}/retry", headers: bridge.create_new_auth_token
      expect(response).to have_http_status(:conflict)

      patch media_path, params: { status: 'sent' }, headers: { api_access_token: bridge.access_token.token }
      expect(response).to have_http_status(:success)
      expect(media.reload).to have_attributes(status: 'sent', external_error: nil)
    end
  end
end
