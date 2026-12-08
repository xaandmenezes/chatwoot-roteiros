require 'rails_helper'

RSpec.describe ScheduledMessages::TemplateContractValidator do
  let(:account) { create(:account) }
  let(:whatsapp_channel) do
    create(
      :channel_whatsapp,
      account: account,
      sync_templates: false,
      validate_provider_config: false,
      message_templates: [
        {
          'name' => 'order_update',
          'status' => 'APPROVED',
          'language' => 'pt_BR',
          'components' => [
            { 'type' => 'HEADER', 'format' => 'TEXT', 'text' => 'Pedido {{1}}' },
            { 'type' => 'BODY', 'text' => 'Ola {{1}}, seu pedido {{2}} saiu.' }
          ]
        },
        {
          'name' => 'named_alert',
          'status' => 'APPROVED',
          'language' => 'en',
          'parameter_format' => 'NAMED',
          'components' => [
            { 'type' => 'HEADER', 'format' => 'IMAGE' },
            { 'type' => 'BODY', 'text' => 'Hi {{customer_name}}, code {{ticket_id}}.' }
          ]
        },
        {
          'name' => 'pending_template',
          'status' => 'PENDING',
          'language' => 'en',
          'components' => [{ 'type' => 'BODY', 'text' => 'Waiting approval' }]
        }
      ]
    )
  end
  let(:whatsapp_conversation) { create(:conversation, account: account, inbox: whatsapp_channel.inbox) }

  it 'rejects template_params on non-template channels like Channel::Api' do
    api_channel = create(:channel_api, account: account)
    api_conversation = create(:conversation, account: account, inbox: api_channel.inbox)
    sm = build(:scheduled_message, conversation: api_conversation, template_params: { 'name' => 'order_update', 'language' => 'pt_BR' })

    expect(sm).not_to be_valid
    expect(sm.errors[:template_params]).to be_present
  end

  it 'requires name and language and an approved template match' do
    missing_lang = build(:scheduled_message, conversation: whatsapp_conversation, template_params: { 'name' => 'order_update' })
    unapproved = build(:scheduled_message, conversation: whatsapp_conversation, template_params: { 'name' => 'pending_template', 'language' => 'en' })

    expect(missing_lang).not_to be_valid
    expect(unapproved).not_to be_valid
  end

  it 'validates positional BODY and TEXT HEADER placeholders in enhanced and legacy formats' do
    valid_enhanced = build(
      :scheduled_message,
      conversation: whatsapp_conversation,
      content: nil,
      template_params: {
        'name' => 'order_update',
        'language' => 'pt_BR',
        'processed_params' => { 'header' => { '1' => '123' }, 'body' => { '1' => 'Ana', '2' => '123' } }
      }
    )
    missing_header = build(
      :scheduled_message,
      conversation: whatsapp_conversation,
      content: nil,
      template_params: {
        'name' => 'order_update',
        'language' => 'pt_BR',
        'processed_params' => { 'body' => { '1' => 'Ana', '2' => '123' } }
      }
    )
    blank_body = build(
      :scheduled_message,
      conversation: whatsapp_conversation,
      content: nil,
      template_params: {
        'name' => 'order_update',
        'language' => 'pt_BR',
        'processed_params' => { 'header' => { '1' => '123' }, 'body' => { '1' => 'Ana', '2' => '   ' } }
      }
    )

    expect(valid_enhanced).to be_valid
    expect(missing_header).not_to be_valid
    expect(blank_body).not_to be_valid
  end

  it 'validates legacy array format for body-only templates' do
    channel = create(:channel_whatsapp, account: account, sync_templates: false, validate_provider_config: false)
    conv = create(:conversation, account: account, inbox: channel.inbox)
    sm = build(
      :scheduled_message,
      conversation: conv,
      content: nil,
      template_params: { 'name' => 'sample_shipping_confirmation', 'language' => 'en_US', 'processed_params' => ['3'] }
    )

    expect(sm).to be_valid
  end

  it 'validates named parameters and media headers' do
    valid_named = build(
      :scheduled_message,
      conversation: whatsapp_conversation,
      content: nil,
      template_params: {
        'name' => 'named_alert',
        'language' => 'en',
        'processed_params' => {
          'header' => { 'media_url' => 'https://example.com/pic.png', 'media_type' => 'image' },
          'body' => { 'customer_name' => 'Lucas', 'ticket_id' => '99' }
        }
      }
    )
    missing_media = build(
      :scheduled_message,
      conversation: whatsapp_conversation,
      content: nil,
      template_params: {
        'name' => 'named_alert',
        'language' => 'en',
        'processed_params' => { 'body' => { 'customer_name' => 'Lucas', 'ticket_id' => '99' } }
      }
    )

    expect(valid_named).to be_valid
    expect(missing_media).not_to be_valid
  end
end
