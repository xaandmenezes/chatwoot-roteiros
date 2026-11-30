require 'rails_helper'

RSpec.describe Psr::TrackClient do
  let(:api_url) { 'https://track-psr.test' }
  let(:api_token) { 'secret-token' }
  let(:env) { { TRACK_PSR_API_URL: api_url, TRACK_PSR_API_TOKEN: api_token } }

  def with_client_env(overrides = env, &)
    with_modified_env(overrides, &)
  end

  it 'is disabled when either env is missing and returns nil without HTTP' do
    expect(Net::HTTP).not_to receive(:start)

    with_client_env(TRACK_PSR_API_URL: api_url, TRACK_PSR_API_TOKEN: nil) do
      client = described_class.new

      expect(described_class.enabled?).to be(false)
      expect(client.ref_code('ABCD12')).to be_nil
      expect(client.ad_enrichment({ 'sourceId' => 'ad-1' })).to be_nil
    end
  end

  it 'parses a 200 ref_code response, including a not-found hash' do
    stub_request(:get, "#{api_url}/api/v1/ref_codes/ABCD12")
      .with(headers: { 'Authorization' => "Bearer #{api_token}" })
      .to_return(status: 200, body: { found: true, source: 'instagram', first_touch: { at: '2026-11-01T10:00:00Z' } }.to_json)

    stub_request(:get, "#{api_url}/api/v1/ref_codes/NOPE99")
      .to_return(status: 200, body: { found: false }.to_json)

    with_client_env do
      client = described_class.new

      expect(described_class.enabled?).to be(true)
      expect(client.ref_code('ABCD12')).to include('found' => true, 'source' => 'instagram')
      expect(client.ref_code('ABCD12').dig('first_touch', 'at')).to eq('2026-11-01T10:00:00Z')
      expect(client.ref_code('NOPE99')).to eq('found' => false)
    end
  end

  it 'returns nil for unauthorized and raises ConnectionError on transient server or rate-limit errors' do
    stub_request(:get, "#{api_url}/api/v1/ref_codes/ABCD12").to_return(status: 401, body: '')
    stub_request(:get, "#{api_url}/api/v1/ref_codes/GONE44").to_return(status: 404, body: '')
    stub_request(:get, "#{api_url}/api/v1/ref_codes/ERR500").to_return(status: 500, body: 'boom')
    stub_request(:get, "#{api_url}/api/v1/ref_codes/RATE429").to_return(status: 429, body: 'slow down')

    with_client_env do
      client = described_class.new

      expect(client.ref_code('ABCD12')).to be_nil
      expect(client.ref_code('GONE44')).to be_nil
      expect { client.ref_code('ERR500') }.to raise_error(described_class::ConnectionError)
      expect { client.ref_code('RATE429') }.to raise_error(described_class::ConnectionError)
    end
  end

  it 'returns nil when a 200 body is not valid JSON' do
    stub_request(:get, "#{api_url}/api/v1/ref_codes/ABCD12").to_return(status: 200, body: '<html>oops</html>')

    with_client_env do
      expect(described_class.new.ref_code('ABCD12')).to be_nil
    end
  end

  it 'posts the ad enrichment payload with the bearer token' do
    stub_request(:post, "#{api_url}/api/v1/ad_enrichment")
      .with(headers: { 'Authorization' => "Bearer #{api_token}", 'Content-Type' => 'application/json' },
            body: { ad: { sourceUrl: 'https://instagram.com/p/abc', sourceId: 'ad-1' }, text: nil }.to_json)
      .to_return(status: 200, body: { matched: true, source: 'instagram', campaign: 'Seguro Viagem' }.to_json)

    with_client_env do
      result = described_class.new.ad_enrichment({ 'sourceUrl' => 'https://instagram.com/p/abc', 'sourceId' => 'ad-1' })

      expect(result).to include('matched' => true, 'campaign' => 'Seguro Viagem')
    end
  end

  it 'raises ConnectionError when the network fails' do
    stub_request(:get, "#{api_url}/api/v1/ref_codes/ABCD12").to_timeout

    with_client_env do
      expect { described_class.new.ref_code('ABCD12') }.to raise_error(described_class::ConnectionError)
    end
  end
end
