require 'rails_helper'

RSpec.describe Ryze::OutboundStickerDelivery do
  let(:account) { create(:account) }
  let(:channel) { create(:channel_api, account: account) }
  let(:inbox) { channel.inbox }
  let(:author) { create(:user, account: account) }
  let(:bridge) { create(:user, account: account) }
  let(:chat_id) { '5511999999999@s.whatsapp.net' }
  let(:lid_id) { '100200300400500@lid' }
  let(:provider_id) { '3EB0STK123456' }
  let(:client) { instance_double(Ryze::Client) }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, additional_attributes: { 'whatsapp_jid' => chat_id }) }

  around do |example|
    with_modified_env(
      RYZE_INSTANCE_NAME: 'test-instance',
      RYZE_WEBHOOK_SECRET: 'test-secret',
      RYZE_EDIT_API_TOKEN: 'test-token',
      RYZE_INBOX_ID: inbox.id.to_s,
      RYZE_PILOT_CHAT_JID: chat_id,
      RYZE_NATIVE_BRIDGE_USER_ID: bridge.id.to_s,
      RYZE_EDIT_CONVERSATION_ID: conversation.reload.display_id.to_s,
      RYZE_STICKER_PUBLIC_BASE_URL: 'https://chat.roteiros.test'
    ) { example.run }
  end

  before do
    allow(Ryze::Client).to receive(:new).with(
      instance: 'test-instance',
      token: 'test-token',
      read_timeout: described_class::READ_TIMEOUT,
      request_budget: described_class::REQUEST_BUDGET
    ).and_return(client)
  end

  def create_sticker_message(pack_name: 'Pack PSR', pack_publisher: 'Roteiros', content_attributes: {})
    message = conversation.messages.build(
      account: account,
      inbox: inbox,
      message_type: :outgoing,
      content_type: :sticker,
      content: nil,
      private: false,
      sender: author,
      content_attributes: content_attributes
    )
    attachment = message.attachments.new(account: account, file_type: :image, meta: { 'is_sticker' => true, 'animated' => false })
    attachment.file.attach(io: StringIO.new('webp-sticker'), filename: 'sticker.webp', content_type: 'image/webp')
    Ryze::OutboundDelivery.prepare_sticker(message, pack_name: pack_name, pack_publisher: pack_publisher)
    message.save!
    message
  end

  def build_mirror(content_type: nil, content: nil, attach_webp: true, sender: bridge, source_id: provider_id)
    upload = Rack::Test::UploadedFile.new(StringIO.new('webp-mirror'), 'image/webp', true, original_filename: 'mirror.webp') if attach_webp
    params = ActionController::Parameters.new(
      message_type: 'outgoing',
      content_type: content_type,
      content: content,
      source_id: source_id,
      attachments: ([upload] if upload)
    ).compact
    Messages::MessageBuilder.new(sender, conversation.reload, params, api_token_request: true).perform
  end

  def tracking_source(message)
    Ryze::OutboundMessageCorrelation.new(message).tracking_source
  end

  def success_response(message, direction: 'sent', chat: { jid: chat_id })
    data = {
      messageId: provider_id,
      direction: direction,
      messageType: 'sticker',
      source: tracking_source(message),
      content: '',
      chat: chat
    }
    instance_double(Net::HTTPResponse, code: '200', body: { success: true, status: 'sent', data: data }.to_json)
  end

  it 'prepares, posts HTTPS signed URL with sticker timeouts and replyTo, and confirms on sent/lid response' do
    target = create(:message, account: account, inbox: inbox, conversation: conversation, source_id: 'WA-REPLY-1')
    message = create_sticker_message(content_attributes: { in_reply_to: target.id })

    expect(client).to receive(:post).once do |path, payload|
      expect(path).to eq('message/sticker')
      expect(payload).to include(
        number: chat_id,
        packName: 'Pack PSR',
        packPublisher: 'Roteiros',
        source: tracking_source(message),
        replyTo: 'WA-REPLY-1'
      )
      expect(URI.parse(payload[:imageUrl])).to be_a(URI::HTTPS)
      expect(URI.parse(payload[:imageUrl]).host).to eq('chat.roteiros.test')
      success_response(message, direction: 'sent', chat: { lid: chat_id })
    end

    Ryze::DeliverOutboundMessageJob.perform_now(message.id, 1)

    expect(message.reload).to have_attributes(source_id: provider_id, status: 'sent')
    expect(message.additional_attributes).to include(Ryze::OutboundDelivery::VERIFIED_ID_KEY => provider_id)
  end

  it 'excludes direct stickers from AudioDelivery and skips resize_to_fill in Attachment#thumb_url' do
    message = create_sticker_message
    attachment = message.attachments.sole

    expect(Ryze::AudioDelivery.applies?(message)).to be(false)
    expect(attachment.file).not_to receive(:representation)
    expect(attachment.thumb_url).to eq(attachment.file_url)
  end

  it 'falls back to FRONTEND_URL, default_url_options, and env/default pack metadata' do
    message = create_sticker_message(pack_name: nil, pack_publisher: '')

    allow(client).to receive(:post) do |_path, payload|
      expect(payload[:packName]).to eq('Env Pack')
      expect(payload[:packPublisher]).to eq(described_class::DEFAULT_PACK_PUBLISHER)
      expect(URI.parse(payload[:imageUrl]).host).to eq('frontend.roteiros.test')
      success_response(message, direction: 'outgoing')
    end

    with_modified_env(
      RYZE_STICKER_PUBLIC_BASE_URL: nil,
      FRONTEND_URL: 'https://frontend.roteiros.test',
      RYZE_STICKER_PACK_NAME: 'Env Pack',
      RYZE_STICKER_PACK_PUBLISHER: nil
    ) do
      Ryze::DeliverOutboundMessageJob.perform_now(message.id, 1)
    end

    expect(message.reload.source_id).to eq(provider_id)
  end

  it 'supports HTTPS Rails.application.routes.default_url_options hash fallback with port' do
    message = create_sticker_message
    allow(Rails.application.routes).to receive(:default_url_options).and_return(
      { host: 'routes.roteiros.test', protocol: 'https', port: 8443 }
    )

    expect(client).to receive(:post) do |_path, payload|
      uri = URI.parse(payload[:imageUrl])
      expect(uri).to be_a(URI::HTTPS)
      expect(uri.host).to eq('routes.roteiros.test')
      expect(uri.port).to eq(8443)
      success_response(message)
    end

    with_modified_env(RYZE_STICKER_PUBLIC_BASE_URL: nil, FRONTEND_URL: nil) do
      Ryze::DeliverOutboundMessageJob.perform_now(message.id, 1)
    end
  end

  it 'rejects non-HTTPS, relative, data, base64, and missing public URLs without calling Ryze' do
    expect(client).not_to receive(:post)

    ['http://insecure.local', '/relative/path', 'data:image/webp;base64,AAA', 'UklGRg==', nil].each do |bad_url|
      message = create_sticker_message
      with_modified_env(RYZE_STICKER_PUBLIC_BASE_URL: bad_url, FRONTEND_URL: nil) do
        Ryze::DeliverOutboundMessageJob.perform_now(message.id, 1)
      end
      expect(message.reload).to have_attributes(status: 'failed', external_error: 'ryze_sticker_public_url_unavailable')
      expect(message.additional_attributes.dig(Ryze::OutboundDelivery::DELIVERY_KEY, 'state')).to eq('rejected')
    end
  end

  def error_response(code, body)
    instance_double(Net::HTTPResponse, code: code.to_s, body: body.to_json)
  end

  it 'maps Ryze sticker error codes and allows retry_rejected! preserving sticker metadata' do
    message = create_sticker_message
    responses = {
      'ryze_sticker_too_large' => error_response('422', { success: false, error: { code: 'sticker_too_large' } }),
      'ryze_image_invalid_sticker' => error_response('400', { success: false, error: 'image_invalid_sticker' }),
      'ryze_disconnected' => error_response('503', { success: false, error: { message: 'Instance is not connected to WhatsApp' } }),
      'ryze_image_download_failed' => error_response('500', { success: false, error: { error: 'image_download_failed' } })
    }

    responses.each_with_index do |(expected_error, resp), index|
      attempt = index + 1
      allow(client).to receive(:post).and_return(resp)
      Ryze::DeliverOutboundMessageJob.perform_now(message.id, attempt)
      expect(message.reload).to have_attributes(status: 'failed', external_error: expected_error)
      expect(Ryze::OutboundDelivery.retry_rejected!(message)).to be(true) if attempt < responses.size
    end

    expect(message.reload.additional_attributes.dig(Ryze::OutboundDelivery::DELIVERY_KEY, 'kind')).to eq('sticker')
  end

  it 'coalesces a native sticker mirror arriving before HTTP confirmation and deduplicates after' do
    message = create_sticker_message
    mirror = nil

    allow(client).to receive(:post) do
      mirror = build_mirror(content_type: nil, attach_webp: true)
      expect(mirror.content_type).to eq('sticker')
      expect(build_mirror(content_type: 'sticker', attach_webp: false).id).to eq(mirror.id)
      mirror.update!(status: :delivered)
      success_response(message)
    end

    expect { Ryze::DeliverOutboundMessageJob.perform_now(message.id, 1) }.not_to(change { conversation.messages.outgoing.count })

    expect(Message.exists?(mirror.id)).to be(false)
    expect(message.reload).to have_attributes(source_id: provider_id, status: 'delivered')
    expect(message.additional_attributes).to include(Ryze::OutboundDelivery::REPLACED_ID_KEY => mirror.id)
    expect(build_mirror(content_type: nil, attach_webp: true).id).to eq(message.id)
  end

  it 'excludes the channel webhook URL even when registered as an account webhook for direct and mirror stickers' do
    create(:webhook, account: account, url: channel.webhook_url, subscriptions: %w[message_created message_updated])
    audit = create(:webhook, account: account, subscriptions: %w[message_created message_updated])

    direct_sticker = create_sticker_message
    mirror_sticker = build_mirror(content_type: nil, attach_webp: true, source_id: 'WA-MIRROR-ONLY')

    allow(WebhookJob).to receive(:perform_later)
    WebhookListener.instance.message_created(Events::Base.new(:'message.created', Time.current, message: direct_sticker))
    WebhookListener.instance.message_created(Events::Base.new(:'message.created', Time.current, message: mirror_sticker))

    expect(WebhookJob).to have_received(:perform_later).with(
      audit.url, hash_including(event: 'message_created'), :account_webhook, secret: audit.secret, delivery_id: instance_of(String)
    ).twice
    expect(WebhookJob).not_to have_received(:perform_later).with(channel.webhook_url, any_args)
  end
end
