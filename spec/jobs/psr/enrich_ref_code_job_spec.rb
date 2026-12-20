require 'rails_helper'

RSpec.describe Psr::EnrichRefCodeJob do
  let(:channel) { create(:channel_api) }
  let(:inbox) { channel.reload.inbox }
  let(:account) { inbox.account }
  let(:contact) do
    create(
      :contact,
      account: account,
      custom_attributes: { 'lead_origin_channel' => 'tracked_link', 'lead_ref_code' => 'ABCD12' }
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
      custom_attributes: { 'session_origin_channel' => 'tracked_link', 'session_ref_code' => 'ABCD12' }
    )
  end
  let(:clicked_at) { "#{Time.current.year}-11-01T10:00:00Z" }
  let(:response) do
    {
      'found' => true,
      'ref_code' => 'ABCD12',
      'clicked_at' => clicked_at,
      'utm_source' => 'instagram',
      'utm_medium' => 'cpc',
      'utm_campaign' => 'Seguro Viagem',
      'utm_content' => 'post-123',
      'passeio' => 'ilha-grande',
      'source' => 'instagram',
      'medium' => 'cpc',
      'route' => { 'id' => 7, 'name' => 'Ilha Grande', 'slug' => 'ilha-grande' },
      'first_touch' => { 'utm_source' => 'instagram', 'utm_medium' => 'cpc', 'utm_campaign' => 'Seguro Viagem',
                         'referrer' => 'https://instagram.com', 'landing_path' => '/ilha-grande', 'at' => clicked_at }
    }
  end

  before do
    allow(Psr::TrackClient).to receive(:new).and_return(instance_double(Psr::TrackClient, ref_code: response))
  end

  def run_for(contact, conversation, ref_code = 'ABCD12')
    with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') do
      described_class.perform_now(contact.id, conversation.id, ref_code)
    end
  end

  it 'is a no-op when PSR_ATTRIBUTION_ENABLED is not true' do
    with_modified_env(PSR_ATTRIBUTION_ENABLED: 'false') do
      described_class.perform_now(contact.id, conversation.id, 'ABCD12')
    end

    expect(Psr::TrackClient).not_to have_received(:new)
  end

  it 'fills blank lead and session fields from the real phase 1 payload' do
    run_for(contact, conversation)

    expect(contact.reload.custom_attributes).to include(
      'lead_origin_source' => 'instagram',
      'lead_origin_medium' => 'cpc',
      'lead_origin_campaign' => 'Seguro Viagem',
      'lead_origin_content' => 'post-123',
      'lead_first_touch_at' => clicked_at
    )
    expect(conversation.reload.custom_attributes).to include(
      'session_origin_source' => 'instagram',
      'session_origin_medium' => 'cpc',
      'session_origin_campaign' => 'Seguro Viagem',
      'session_origin_content' => 'post-123'
    )
  end

  it 'never overwrites values that are already present' do
    contact.update!(custom_attributes: contact.custom_attributes.merge('lead_origin_source' => 'facebook'))
    conversation.update!(custom_attributes: conversation.custom_attributes.merge('session_origin_campaign' => 'Manual'))

    run_for(contact, conversation)

    expect(contact.reload.custom_attributes['lead_origin_source']).to eq('facebook')
    expect(contact.custom_attributes['lead_origin_campaign']).to eq('Seguro Viagem')
    expect(conversation.reload.custom_attributes['session_origin_campaign']).to eq('Manual')
    expect(conversation.custom_attributes['session_origin_source']).to eq('instagram')
  end

  it 'enriches the tracked session even when the lead first touch is another channel' do
    contact.update!(
      custom_attributes: { 'lead_origin_channel' => 'meta_ads', 'lead_ref_code' => nil, 'lead_origin_campaign' => 'Ad Title' }
    )

    run_for(contact, conversation)

    expect(contact.reload.custom_attributes).to eq(
      'lead_origin_channel' => 'meta_ads', 'lead_ref_code' => nil, 'lead_origin_campaign' => 'Ad Title'
    )
    expect(conversation.reload.custom_attributes).to include(
      'session_origin_source' => 'instagram', 'session_origin_campaign' => 'Seguro Viagem'
    )
  end

  it 'enriches the lead even when the current session belongs to another channel' do
    conversation.update!(custom_attributes: { 'session_origin_channel' => 'meta_ads', 'session_ref_code' => nil })

    run_for(contact, conversation)

    expect(contact.reload.custom_attributes).to include('lead_origin_campaign' => 'Seguro Viagem')
    expect(conversation.reload.custom_attributes).to eq(
      'session_origin_channel' => 'meta_ads', 'session_ref_code' => nil
    )
  end

  it 'does not enrich a lead whose stored ref code differs from this job' do
    contact.update!(custom_attributes: contact.custom_attributes.merge('lead_ref_code' => 'CODE01'))

    run_for(contact, conversation, 'CODE02')

    expect(contact.reload.custom_attributes['lead_origin_campaign']).to be_nil
  end

  it 'does not enrich a session that already moved to another ref code' do
    conversation.update!(custom_attributes: conversation.custom_attributes.merge('session_ref_code' => 'CODE02'))

    run_for(contact, conversation, 'CODE01')

    expect(conversation.reload.custom_attributes['session_origin_campaign']).to be_nil
  end

  it 'does nothing when the ref code is not found' do
    allow(Psr::TrackClient).to receive(:new).and_return(instance_double(Psr::TrackClient, ref_code: { 'found' => false }))

    run_for(contact, conversation)

    expect(contact.reload.custom_attributes['lead_origin_campaign']).to be_nil
    expect(conversation.reload.custom_attributes['session_origin_campaign']).to be_nil
  end

  it 'does nothing when the client is disabled and returns nil' do
    allow(Psr::TrackClient).to receive(:new).and_return(instance_double(Psr::TrackClient, ref_code: nil))

    run_for(contact, conversation)

    expect(contact.reload.custom_attributes['lead_origin_campaign']).to be_nil
  end

  context 'with campaign resolution from the tracked route' do
    def response_without_campaign(route_name: 'Ilha Grande')
      response.except('utm_campaign').merge('first_touch' => response['first_touch'].except('utm_campaign'),
                                            'route' => { 'id' => 7, 'name' => route_name, 'slug' => 'ilha-grande' })
    end

    it 'uses the tracked route name when utm_campaign is empty' do
      allow(Psr::TrackClient).to receive(:new).and_return(instance_double(Psr::TrackClient, ref_code: response_without_campaign))

      run_for(contact, conversation)

      expect(contact.reload.custom_attributes['lead_origin_campaign']).to eq('Ilha Grande')
      expect(conversation.reload.custom_attributes['session_origin_campaign']).to eq('Ilha Grande')
    end

    it 'keeps utm_campaign when it is present' do
      run_for(contact, conversation)

      expect(contact.reload.custom_attributes['lead_origin_campaign']).to eq('Seguro Viagem')
      expect(conversation.reload.custom_attributes['session_origin_campaign']).to eq('Seguro Viagem')
    end

    it 'leaves the campaign blank when utm_campaign and the route name are both missing' do
      allow(Psr::TrackClient).to receive(:new)
        .and_return(instance_double(Psr::TrackClient, ref_code: response_without_campaign(route_name: nil)))

      run_for(contact, conversation)

      expect(contact.reload.custom_attributes['lead_origin_campaign']).to be_nil
      expect(conversation.reload.custom_attributes['session_origin_campaign']).to be_nil
    end
  end

  it 'survives a record removed between enqueue and execution' do
    contact_id = contact.id
    conversation_id = conversation.id
    contact.destroy!
    conversation.destroy!

    expect do
      with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') do
        described_class.perform_now(contact_id, conversation_id, 'ABCD12')
      end
    end.not_to raise_error
  end

  it 'swallows a ConnectionError once retries are exhausted' do
    allow(Psr::TrackClient).to receive(:new)
      .and_return(instance_double(Psr::TrackClient).tap { |client| allow(client).to receive(:ref_code).and_raise(Psr::TrackClient::ConnectionError) })
    allow(Rails.logger).to receive(:warn)

    job = described_class.new(contact.id, conversation.id, 'ABCD12')
    job.exception_executions = { '[Psr::TrackClient::ConnectionError]' => 2 }

    expect do
      with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') { job.perform_now }
    end.not_to raise_error
    expect(Rails.logger).to have_received(:warn).with(/gave up/)
  end

  it 'records a note when session enrichment writes attributes' do
    run_for(contact, conversation)
    expect(contact.notes.last.content).to include('Origem do contato:', '[psr:')
  end

  it 'records the real click time from the track payload in the note' do
    conversation.update!(created_at: Time.zone.parse("#{Time.current.year}-11-20 08:00"))
    run_for(contact, conversation)
    expect(contact.notes.last.content).to include('01/11 10:00')
  end

  it 'falls back to the conversation creation time when the payload has no click time' do
    conversation.update!(created_at: Time.zone.parse("#{Time.current.year}-11-20 08:00"))
    allow(Psr::TrackClient).to receive(:new)
      .and_return(instance_double(Psr::TrackClient, ref_code: response.except('clicked_at', 'first_touch')))

    run_for(contact, conversation)

    expect(contact.notes.last.content).to include('20/11 08:00')
  end

  it 'does not record a note when the session is not enriched' do
    conversation.update!(custom_attributes: {})
    run_for(contact, conversation)
    expect(contact.notes).to be_empty
  end

  it 'does not record another note when a repeated enrichment changes no attributes' do
    run_for(contact, conversation)
    expect { run_for(contact, conversation) }.not_to(change { contact.notes.count })
  end

  it 'updates lead_first_touch_at when track_psr reports an earlier click time' do
    later_message_time = "#{Time.current.year}-11-05T12:00:00Z"
    contact.update!(custom_attributes: contact.custom_attributes.merge('lead_first_touch_at' => later_message_time))

    run_for(contact, conversation)

    expect(contact.reload.custom_attributes['lead_first_touch_at']).to eq(clicked_at)
  end

  it 'records a touch note even when session attributes are already populated' do
    conversation.update!(
      custom_attributes: conversation.custom_attributes.merge(
        'session_origin_source' => 'instagram',
        'session_origin_medium' => 'cpc',
        'session_origin_campaign' => 'Seguro Viagem',
        'session_origin_content' => 'post-123'
      )
    )

    expect { run_for(contact, conversation) }.to(change { contact.notes.count }.by(1))
  end

  it 'enriches structured attribution with route, sticky_hit, first_touch, and click_to_message_seconds' do
    msg_time = Time.zone.parse(clicked_at) + 45.seconds
    sticky_response = response.merge('utm_provenance' => 'sticky_5d', 'landing_path' => '/ilha-grande', 'referrer' => 'https://instagram.com')
    allow(Psr::TrackClient).to receive(:new).and_return(instance_double(Psr::TrackClient, ref_code: sticky_response))

    with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') do
      described_class.perform_now(contact.id, conversation.id, 'ABCD12', msg_time.iso8601)
    end

    attr = conversation.reload.psr_conversation_attribution
    expect(attr).to have_attributes(
      resolution_method: 'ref_code',
      confidence: 99,
      origin_label: 'Meta Ads',
      route_name: 'Ilha Grande',
      route_slug: 'ilha-grande',
      passeio: 'ilha-grande',
      landing_path: '/ilha-grande',
      referrer: 'https://instagram.com',
      sticky_hit: true,
      click_to_message_seconds: 45,
      first_touch_source: 'instagram',
      first_touch_medium: 'cpc',
      first_touch_campaign: 'Seguro Viagem',
      first_touch_referrer: 'https://instagram.com',
      first_touch_landing_path: '/ilha-grande'
    )
    expect(attr.clicked_at).to eq(Time.zone.parse(clicked_at))
    expect(attr.message_at).to eq(msg_time)
    expect(attr.first_touch_at).to eq(Time.zone.parse(clicked_at))
    expect(attr.evidence).to include('track_psr_checked' => true, 'ref_code_verified' => true)
  end

  it 'consumes resolved_origin and first_touch_origin from track_psr and upgrades provisional confidence to 99' do
    Psr::ConversationAttribution.create!(
      conversation: conversation,
      resolution_method: 'ref_code',
      confidence: 90,
      origin_channel: 'tracked_link',
      origin_label: 'Link rastreado',
      ref_code: 'ABCD12',
      message_at: Time.zone.parse(clicked_at) + 30.seconds,
      evidence: { 'layer' => 'ref_code', 'ref_code' => 'ABCD12', 'ref_code_verified' => false }
    )
    google_response = response.merge(
      'utm_source' => 'site',
      'utm_medium' => 'website',
      'utm_campaign' => nil,
      'gclid' => 'gclid-999',
      'gad_source' => '1',
      'resolved_origin' => 'Google Ads',
      'first_touch_origin' => 'Google Orgânico',
      'route' => { 'id' => 2, 'name' => 'Site PSR', 'slug' => 'sitepsr' }
    )
    allow(Psr::TrackClient).to receive(:new).and_return(instance_double(Psr::TrackClient, ref_code: google_response))

    run_for(contact, conversation)

    attr = conversation.reload.psr_conversation_attribution
    expect(attr).to have_attributes(
      resolution_method: 'ref_code',
      confidence: 99,
      origin_label: 'Google Ads',
      route_name: 'Site PSR'
    )
    expect(attr.evidence).to include(
      'resolved_origin' => 'Google Ads',
      'first_touch_origin' => 'Google Orgânico',
      'click_ids' => %w[gclid gad_source],
      'track_psr_checked' => true,
      'ref_code_verified' => true
    )
  end

  it 'downgrades provisional ref_code confidence when track_psr returns found false' do
    Psr::ConversationAttribution.create!(
      conversation: conversation,
      resolution_method: 'ref_code',
      confidence: 90,
      origin_channel: 'tracked_link',
      origin_label: 'Link rastreado',
      ref_code: 'ABCD12',
      evidence: { 'layer' => 'ref_code', 'ref_code' => 'ABCD12', 'ref_code_verified' => false }
    )
    allow(Psr::TrackClient).to receive(:new).and_return(instance_double(Psr::TrackClient, ref_code: { 'found' => false }))

    run_for(contact, conversation)

    attr = conversation.reload.psr_conversation_attribution
    expect(attr.confidence).to eq(50)
    expect(attr.evidence).to include('track_psr_checked' => true, 'ref_code_verified' => false)
  end

  it 'does not downgrade an already-verified ref_code when a later track_psr lookup returns found false' do
    Psr::ConversationAttribution.create!(
      conversation: conversation,
      resolution_method: 'ref_code',
      confidence: 99,
      origin_channel: 'tracked_link',
      origin_label: 'Google Ads',
      ref_code: 'ABCD12',
      evidence: { 'layer' => 'ref_code', 'ref_code' => 'ABCD12', 'track_psr_checked' => true, 'ref_code_verified' => true }
    )
    allow(Psr::TrackClient).to receive(:new).and_return(instance_double(Psr::TrackClient, ref_code: { 'found' => false }))

    run_for(contact, conversation)

    attr = conversation.reload.psr_conversation_attribution
    expect(attr.confidence).to eq(99)
    expect(attr.evidence).to include('ref_code_verified' => true)
  end

  it 'upgrades concurrent ad_payload within conflict window with ad_conflict evidence even when legacy session is meta_ads' do
    ad_time = Time.zone.parse(clicked_at) + 1.minute
    msg_time = ad_time + 2.minutes
    conversation.update!(custom_attributes: { 'session_origin_channel' => 'meta_ads', 'session_ad_id' => 'ad-race' })
    Psr::ConversationAttribution.create!(
      conversation: conversation,
      resolution_method: 'ad_payload',
      confidence: 95,
      origin_channel: 'meta_ads',
      origin_label: 'Meta Ads',
      ad_id: 'ad-race',
      message_at: ad_time
    )

    with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') do
      described_class.perform_now(contact.id, conversation.id, 'ABCD12', msg_time.iso8601)
    end

    attr = conversation.reload.psr_conversation_attribution
    expect(attr).to have_attributes(resolution_method: 'ref_code', confidence: 99, ref_code: 'ABCD12', route_name: 'Ilha Grande')
    expect(attr.evidence).to include('ad_conflict' => true, 'ref_code_verified' => true)
    expect(conversation.custom_attributes).to eq('session_origin_channel' => 'meta_ads', 'session_ad_id' => 'ad-race')
    expect(contact.notes.last&.content).to include('Origem do contato:', '[psr:')
  end

  it 'preserves earlier ad_payload when message_at is omitted during rolling deploys by falling back to clicked_at' do
    earlier_ad_time = Time.zone.parse(clicked_at) - 2.hours
    conversation.update!(custom_attributes: { 'session_origin_channel' => 'meta_ads', 'session_ad_id' => 'ad-old' })
    Psr::ConversationAttribution.create!(
      conversation: conversation,
      resolution_method: 'ad_payload',
      confidence: 95,
      origin_channel: 'meta_ads',
      origin_label: 'Meta Ads',
      ad_id: 'ad-old',
      message_at: earlier_ad_time
    )

    run_for(contact, conversation)

    attr = conversation.reload.psr_conversation_attribution
    expect(attr).to have_attributes(resolution_method: 'ad_payload', confidence: 95, ad_id: 'ad-old')
    expect(attr.evidence).to include('subsequent_ref_code' => 'ABCD12', 'ad_conflict' => true)
    expect(contact.notes.last&.content).to include('Origem do contato:', '[psr:')
  end
end
