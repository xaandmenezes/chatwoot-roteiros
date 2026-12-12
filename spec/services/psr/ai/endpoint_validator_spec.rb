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

    it 'blocks reserved IPv4, IPv6, and private IPv4-mapped IPv6 ranges via explicit IPAddr checks' do
      blocked_ips = %w[
        0.0.0.0 10.0.0.1 100.64.0.1 172.16.0.1 192.168.1.1 192.0.2.1 198.18.0.1 224.0.0.1 240.0.0.1
        :: ::1 fc00::1 fe80::1 ff02::1 2001:db8::1 ::ffff:127.0.0.1 ::ffff:169.254.169.254 ::ffff:10.0.0.1
      ]

      blocked_ips.each do |ip_str|
        allow(SsrfFilter::DEFAULT_RESOLVER).to receive(:call).with('blocked.example.com').and_return([IPAddr.new(ip_str)])
        expect { described_class.validate!('https://blocked.example.com/v1') }.to raise_error(described_class::InvalidEndpointError)
      end
    end

    it 'allows public IPv6 and public IPv4-mapped IPv6 addresses' do
      allow(SsrfFilter::DEFAULT_RESOLVER).to receive(:call).with('ipv6.example.com').and_return([IPAddr.new('2606:2800:220:1:248:1893:25c8:1946')])
      allow(SsrfFilter::DEFAULT_RESOLVER).to receive(:call).with('mapped.example.com').and_return([IPAddr.new('::ffff:93.184.216.34')])

      expect(described_class.validate!('https://ipv6.example.com/v1')).to eq('https://ipv6.example.com/v1')
      expect(described_class.validate!('https://mapped.example.com/v1')).to eq('https://mapped.example.com/v1')
    end

    it 'translates validation errors using I18n locales' do
      I18n.with_locale(:pt_BR) do
        expect { described_class.validate!('http://api.openai.com/v1') }
          .to raise_error(described_class::InvalidEndpointError, I18n.t('psr_ai.errors.base_url_https_required'))
      end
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
