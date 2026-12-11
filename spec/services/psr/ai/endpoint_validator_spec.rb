require 'rails_helper'

RSpec.describe Psr::Ai::EndpointValidator do
  let(:public_ip) { IPAddr.new('93.184.216.34') }
  let(:loopback_ip) { IPAddr.new('127.0.0.1') }
  let(:metadata_ip) { IPAddr.new('169.254.169.254') }

  describe '.validate!' do
    it 'accepts valid HTTPS URLs resolving to public IP addresses and strips trailing slash' do
      allow(SsrfFilter::DEFAULT_RESOLVER).to receive(:call).with('api.openai.com').and_return([public_ip])

      expect(described_class.validate!('https://api.openai.com/v1/')).to eq('https://api.openai.com/v1')
    end

    it 'rejects blank, non-HTTPS, credentialed, query, or fragment URLs' do
      expect { described_class.validate!('') }.to raise_error(described_class::InvalidEndpointError)
      expect { described_class.validate!('http://api.openai.com/v1') }.to raise_error(described_class::InvalidEndpointError)
      expect { described_class.validate!('ftp://api.openai.com/v1') }.to raise_error(described_class::InvalidEndpointError)
      expect { described_class.validate!('https://user:pass@api.openai.com/v1') }.to raise_error(described_class::InvalidEndpointError)
      expect { described_class.validate!('https://api.openai.com/v1?foo=bar') }.to raise_error(described_class::InvalidEndpointError)
      expect { described_class.validate!('https://api.openai.com/v1#hash') }.to raise_error(described_class::InvalidEndpointError)
    end

    it 'blocks private loopback and cloud metadata addresses' do
      allow(SsrfFilter::DEFAULT_RESOLVER).to receive(:call).with('local.internal').and_return([loopback_ip])
      allow(SsrfFilter::DEFAULT_RESOLVER).to receive(:call).with('metadata.internal').and_return([metadata_ip])

      expect { described_class.validate!('https://local.internal/v1') }.to raise_error(described_class::InvalidEndpointError)
      expect { described_class.validate!('https://metadata.internal/v1') }.to raise_error(described_class::InvalidEndpointError)
    end

    it 'blocks hosts when any resolved address is private or resolution fails' do
      allow(SsrfFilter::DEFAULT_RESOLVER).to receive(:call).with('dual.example.com').and_return([public_ip, loopback_ip])
      allow(SsrfFilter::DEFAULT_RESOLVER).to receive(:call).with('missing.example.com').and_raise(Resolv::ResolvError)

      expect { described_class.validate!('https://dual.example.com/v1') }.to raise_error(described_class::InvalidEndpointError)
      expect { described_class.validate!('https://missing.example.com/v1') }.to raise_error(described_class::InvalidEndpointError)
    end

    it 'allows HTTP local gateways when SAFE_FETCH_ALLOW_PRIVATE_NETWORK is enabled' do
      with_modified_env(SAFE_FETCH_ALLOW_PRIVATE_NETWORK: 'true') do
        expect(described_class.validate!('http://litellm:4000/v1/')).to eq('http://litellm:4000/v1')
      end
    end
  end

  describe '.same_origin?' do
    it 'matches equal scheme, host, and port regardless of path' do
      expect(described_class.same_origin?('https://api.openai.com/v1', 'https://API.OPENAI.COM/v2')).to be(true)
      expect(described_class.same_origin?('https://api.openai.com/v1', 'https://evil.example.com/v1')).to be(false)
      expect(described_class.same_origin?('https://api.openai.com:443/v1', 'https://api.openai.com:8443/v1')).to be(false)
    end
  end
end
