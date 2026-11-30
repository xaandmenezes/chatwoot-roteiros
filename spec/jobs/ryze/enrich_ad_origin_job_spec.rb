require 'rails_helper'

RSpec.describe Ryze::EnrichAdOriginJob do
  let(:channel) { create(:channel_api) }
  let(:inbox) { channel.reload.inbox }
  let(:account) { inbox.account }
  let(:contact) do
    create(
      :contact,
      account: account,
      custom_attributes: { 'lead_origin_channel' => 'meta_ads', 'lead_ad_id' => 'ad-123', 'lead_ctwa_clid' => 'ctwa-abc' }
    )
  end
  let(:contact_inbox) { create(:contact_inbox, contact: contact, inbox: inbox, source_id: '5511999999999@s.whatsapp.net') }
  let(:conversation) do
    create(
      :conversation,
      account: account,
      inbox: inbox,
      contact: contact,
      contact_inbox: contact_inbox,
      custom_attributes: {
        'session_origin_channel' => 'meta_ads',
        'session_ad_id' => 'ad-123',
        'session_ctwa_clid' => 'ctwa-abc',
        'session_origin_campaign' => 'Titulo cru do anuncio'
      }
    )
  end
  let(:attribution) do
    {
      'origin_channel' => 'meta_ads',
      'ad_id' => 'ad-123',
      'ad_url' => 'https://instagram.com/p/abc',
      'ctwa_clid' => 'ctwa-abc',
      'origin_campaign' => 'Titulo cru do anuncio'
    }
  end
  let(:result) do
    {
      'matched' => true,
      'source' => 'instagram',
      'medium' => 'cpc',
      'campaign' => 'Seguro Viagem',
      'content' => 'post-123'
    }
  end

  before do
    allow(Psr::TrackClient).to receive(:new).and_return(instance_double(Psr::TrackClient, ad_enrichment: result))
  end

  def run_for(attrs = attribution)
    with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') do
      described_class.perform_now(contact.id, conversation.id, attrs)
    end
  end

  it 'is a no-op when PSR_ATTRIBUTION_ENABLED is not true' do
    with_modified_env(PSR_ATTRIBUTION_ENABLED: 'false') do
      described_class.perform_now(contact.id, conversation.id, attribution)
    end

    expect(Psr::TrackClient).not_to have_received(:new)
  end

  it 'overwrites the current session attributes with the matched rule values' do
    run_for

    expect(conversation.reload.custom_attributes).to include(
      'session_origin_source' => 'instagram',
      'session_origin_medium' => 'cpc',
      'session_origin_campaign' => 'Seguro Viagem',
      'session_origin_content' => 'post-123'
    )
    expect(contact.reload.custom_attributes).to include('lead_origin_campaign' => 'Seguro Viagem')
  end

  it 'enriches raw extractor lead attributes for the same ad while preserving first-touch identity' do
    contact.update!(
      custom_attributes: contact.custom_attributes.merge(
        'lead_origin_source' => 'meta',
        'lead_origin_campaign' => 'Titulo cru do anuncio'
      )
    )

    run_for

    expect(contact.reload.custom_attributes).to include(
      'lead_origin_source' => 'instagram',
      'lead_origin_medium' => 'cpc',
      'lead_origin_campaign' => 'Seguro Viagem',
      'lead_origin_content' => 'post-123'
    )
  end

  it 'does not touch a lead whose first touch belongs to another channel' do
    contact.update!(
      custom_attributes: { 'lead_origin_channel' => 'tracked_link', 'lead_ref_code' => 'ABCD12', 'lead_origin_campaign' => nil }
    )

    run_for

    expect(contact.reload.custom_attributes).to eq(
      'lead_origin_channel' => 'tracked_link', 'lead_ref_code' => 'ABCD12', 'lead_origin_campaign' => nil
    )
    expect(conversation.reload.custom_attributes['session_origin_campaign']).to eq('Seguro Viagem')
  end

  it 'does not touch a session that belongs to another channel' do
    conversation.update!(custom_attributes: { 'session_origin_channel' => 'tracked_link', 'session_ref_code' => 'ABCD12' })

    run_for

    expect(conversation.reload.custom_attributes).to eq('session_origin_channel' => 'tracked_link', 'session_ref_code' => 'ABCD12')
    expect(contact.reload.custom_attributes).to include('lead_origin_campaign' => 'Seguro Viagem')
  end

  it 'does not overwrite a session that already moved to another ad' do
    conversation.update!(custom_attributes: conversation.custom_attributes.merge('session_ad_id' => 'ad-999'))

    run_for({ 'ad_id' => 'ad-123', 'ad_url' => 'https://instagram.com/p/abc', 'ctwa_clid' => 'ctwa-old' })

    expect(conversation.reload.custom_attributes['session_origin_campaign']).to eq('Titulo cru do anuncio')
  end

  it 'does not overwrite the session when identity is stored only under a different ad' do
    conversation.update!(
      custom_attributes: {
        'session_origin_channel' => 'meta_ads', 'session_ad_id' => 'ad-999', 'session_ctwa_clid' => 'ctwa-old'
      }
    )

    run_for

    expect(conversation.reload.custom_attributes['session_origin_campaign']).to be_nil
  end

  it 'does not fill a lead whose stored identity is blank for ad and ctwa' do
    contact.update!(custom_attributes: { 'lead_origin_channel' => 'meta_ads' })

    run_for

    expect(contact.reload.custom_attributes).to eq('lead_origin_channel' => 'meta_ads')
    expect(conversation.reload.custom_attributes['session_origin_campaign']).to eq('Seguro Viagem')
  end

  it 'never writes a blank value over an existing session attribute' do
    allow(Psr::TrackClient).to receive(:new)
      .and_return(instance_double(Psr::TrackClient, ad_enrichment: result.merge('campaign' => nil)))

    run_for

    expect(conversation.reload.custom_attributes['session_origin_campaign']).to eq('Titulo cru do anuncio')
    expect(conversation.custom_attributes['session_origin_source']).to eq('instagram')
  end

  it 'does nothing when the enrichment is not matched' do
    allow(Psr::TrackClient).to receive(:new)
      .and_return(instance_double(Psr::TrackClient, ad_enrichment: { 'matched' => false, 'source' => nil }))

    run_for

    expect(conversation.reload.custom_attributes['session_origin_campaign']).to eq('Titulo cru do anuncio')
  end

  it 'does nothing when neither ad_url nor ad_id is present' do
    expect(Psr::TrackClient).not_to receive(:new)

    run_for({ 'origin_channel' => 'meta_ads' })

    expect(conversation.reload.custom_attributes['session_origin_campaign']).to eq('Titulo cru do anuncio')
  end

  it 'survives a record removed between enqueue and execution' do
    contact_id = contact.id
    conversation_id = conversation.id
    contact.destroy!
    conversation.destroy!

    expect do
      with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') do
        described_class.perform_now(contact_id, conversation_id, attribution)
      end
    end.not_to raise_error
  end

  it 'swallows a ConnectionError once retries are exhausted' do
    allow(Psr::TrackClient).to receive(:new)
      .and_return(instance_double(Psr::TrackClient).tap do |client|
        allow(client).to receive(:ad_enrichment).and_raise(Psr::TrackClient::ConnectionError)
      end)
    allow(Rails.logger).to receive(:warn)

    job = described_class.new(contact.id, conversation.id, attribution)
    job.exception_executions = { '[Psr::TrackClient::ConnectionError]' => 2 }

    expect do
      with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') { job.perform_now }
    end.not_to raise_error
    expect(Rails.logger).to have_received(:warn).with(/gave up/)
  end

  it 'records a note when session enrichment writes attributes' do
    run_for
    expect(contact.notes.last.content).to include('Origem do contato:', '[psr:')
  end

  it 'records the real click time from the track payload in the note' do
    conversation.update!(created_at: Time.zone.parse("#{Time.current.year}-11-20 08:00"))
    allow(Psr::TrackClient).to receive(:new)
      .and_return(instance_double(Psr::TrackClient, ad_enrichment: result.merge('clicked_at' => "#{Time.current.year}-11-01T10:00:00Z")))

    run_for

    expect(contact.notes.last.content).to include('01/11 10:00')
  end

  it 'falls back to the conversation creation time when the payload has no click time' do
    conversation.update!(created_at: Time.zone.parse("#{Time.current.year}-11-20 08:00"))
    run_for
    expect(contact.notes.last.content).to include('20/11 08:00')
  end

  it 'does not record a note when the session is not enriched' do
    conversation.update!(custom_attributes: {})
    run_for
    expect(contact.notes).to be_empty
  end

  it 'does not record another note when a repeated enrichment changes no attributes' do
    run_for
    expect { run_for }.not_to(change { contact.notes.count })
  end

  it 'records a touch note even when session attributes already match the rule values' do
    conversation.update!(
      custom_attributes: conversation.custom_attributes.merge(
        'session_origin_source' => 'instagram',
        'session_origin_medium' => 'cpc',
        'session_origin_campaign' => 'Seguro Viagem',
        'session_origin_content' => 'post-123'
      )
    )

    expect { run_for }.to(change { contact.notes.count }.by(1))
  end

  it 'enriches ads identified only by sourceUrl when ad_id and ctwa_clid are blank' do
    contact.update!(custom_attributes: { 'lead_origin_channel' => 'meta_ads' })
    conversation.update!(custom_attributes: { 'session_origin_channel' => 'meta_ads' })

    run_for({ 'origin_channel' => 'meta_ads', 'ad_url' => 'https://instagram.com/p/url-only' })

    expect(contact.reload.custom_attributes).to include('lead_origin_campaign' => 'Seguro Viagem')
    expect(conversation.reload.custom_attributes).to include('session_origin_campaign' => 'Seguro Viagem')
    expect(contact.notes.count).to eq(1)
  end

  it 'passes message_text to TrackClient#ad_enrichment and falls back to TextRuleMatcher keeping confidence 95' do
    client = instance_double(Psr::TrackClient, ad_enrichment: { 'matched' => false })
    allow(Psr::TrackClient).to receive(:new).and_return(client)

    with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') do
      described_class.perform_now(contact.id, conversation.id, attribution, 'Olá! Quero saber sobre Caraíva *LAL-CAR*')
    end

    expect(client).to have_received(:ad_enrichment).with(
      { 'sourceUrl' => 'https://instagram.com/p/abc', 'sourceId' => 'ad-123' },
      text: 'Olá! Quero saber sobre Caraíva *LAL-CAR*'
    )
    attr = conversation.reload.psr_conversation_attribution
    expect(attr).to have_attributes(
      resolution_method: 'ad_payload',
      confidence: 95,
      utm_campaign: 'lal_views_reels',
      campaign_label: 'Lookalike Views Reels',
      utm_content: 'lal_car',
      content_label: '[LAL] Caraíva Normal x Balsa',
      passeio: 'Caraíva'
    )
  end
end
