require 'rails_helper'

RSpec.describe Psr::ClickOriginResolver do
  describe '.resolve' do
    it 'prefers resolved_origin from track_psr as single source of truth' do
      payload = {
        'resolved_origin' => 'Google Ads',
        'utm_source' => 'site',
        'utm_medium' => 'website',
        'route' => { 'slug' => 'sitepsr', 'name' => 'Site PSR' }
      }

      expect(described_class.resolve(payload)).to eq('Google Ads')
    end

    it 'resolves Google Ads from click IDs even when route defaults set utm_source=site' do
      %w[gclid wbraid gbraid gad_source].each do |key|
        payload = {
          'utm_source' => 'site',
          'utm_medium' => 'website',
          key => '1',
          'route' => { 'slug' => 'sitepsr', 'name' => 'Site PSR' }
        }

        expect(described_class.resolve(payload)).to eq('Google Ads')
      end
    end

    it 'resolves Google Orgânico and Linktree → Site from external referrer on sitepsr' do
      google_organic = {
        'utm_source' => 'site',
        'utm_medium' => 'website',
        'referrer' => 'https://www.google.com/search?q=porto+seguro',
        'route' => { 'slug' => 'sitepsr', 'name' => 'Site PSR' }
      }
      linktree_site = {
        'utm_source' => 'linktree',
        'utm_medium' => 'social',
        'utm_campaign' => 'bio_instagram',
        'route' => { 'slug' => 'sitepsr', 'name' => 'Site PSR' }
      }

      expect(described_class.resolve(google_organic)).to eq('Google Orgânico')
      expect(described_class.resolve(linktree_site)).to eq('Linktree → Site')
    end

    it 'does not classify organic linktree or instagram bio fbclid clicks as Meta Ads' do
      linktree_bio = {
        'utm_source' => 'linktree',
        'utm_medium' => 'bio',
        'fbclid' => 'fb_organic',
        'route' => { 'slug' => 'root', 'name' => 'Instagram Bio (Root)' }
      }
      ig_bio = {
        'utm_source' => 'ig',
        'utm_medium' => 'social',
        'utm_campaign' => 'bio_instagram',
        'fbclid' => 'fb_organic',
        'referrer' => 'https://l.instagram.com/',
        'route' => { 'slug' => 'sitepsr', 'name' => 'Site PSR' }
      }
      site_paid_fb = {
        'utm_source' => 'site',
        'utm_medium' => 'website',
        'fbclid' => 'fb_paid',
        'route' => { 'slug' => 'sitepsr', 'name' => 'Site PSR' }
      }

      expect(described_class.resolve(linktree_bio)).to eq('Linktree')
      expect(described_class.resolve(ig_bio)).to eq('Instagram')
      expect(described_class.resolve(site_paid_fb)).to eq('Meta Ads')
    end

    it 'preserves Direct Instagram when instagram.com refers to direct-instagram route' do
      direct_ig = {
        'utm_source' => 'instagram',
        'utm_medium' => 'direct',
        'referrer' => 'https://instagram.com/',
        'route' => { 'slug' => 'direct-instagram', 'name' => 'Direct Instagram' }
      }
      direct_linktree = direct_ig.merge('referrer' => 'https://linktr.ee/psr')

      expect(described_class.resolve(direct_ig)).to eq('Direct Instagram')
      expect(described_class.resolve(direct_linktree)).to eq('Linktree')
    end

    it 'preserves Direct Instagram when route slug is blank unless overridden by a non-Instagram referrer' do
      expect(
        described_class.resolve('utm_source' => 'instagram', 'utm_medium' => 'direct', 'referrer' => 'https://instagram.com/')
      ).to eq('Direct Instagram')
      expect(
        described_class.resolve('utm_source' => 'instagram', 'utm_medium' => 'direct', 'referrer' => 'https://linktr.ee/psr')
      ).to eq('Linktree')
    end

    it 'falls back to source and medium when utm_source and utm_medium are blank for staggered deploys' do
      expect(described_class.resolve('source' => 'google', 'medium' => 'cpc')).to eq('Google Ads')
      expect(described_class.resolve('source' => 'instagram', 'medium' => 'direct')).to eq('Direct Instagram')
    end
  end

  describe '.resolve_first_touch' do
    it 'detects Google Ads from landing_path query params and Google Orgânico from referrer' do
      expect(
        described_class.resolve_first_touch(
          source: 'site',
          medium: 'website',
          referrer: 'https://www.google.com/',
          landing_path: '/passeios?gclid=abc123'
        )
      ).to eq('Google Ads')

      expect(
        described_class.resolve_first_touch(
          source: 'site',
          medium: 'website',
          referrer: 'https://www.google.com/',
          landing_path: '/passeios'
        )
      ).to eq('Google Orgânico')
    end

    it 'merges source/medium with landing_params, ignores empty click IDs, and respects paid_medium on fbclid' do
      expect(
        described_class.resolve_first_touch(source: 'linktree', medium: 'bio', landing_path: '/?fbclid=fb_org')
      ).to eq('Linktree')
      expect(
        described_class.resolve_first_touch(source: 'linktree', medium: 'cpc', landing_path: '/?fbclid=fb_paid')
      ).to eq('Meta Ads')
      expect(
        described_class.resolve_first_touch(
          source: 'site', medium: 'website', referrer: 'https://www.google.com/', landing_path: '/passeios?gclid='
        )
      ).to eq('Google Orgânico')
      expect(
        described_class.resolve_first_touch(source: 'instagram', medium: 'direct', referrer: 'https://instagram.com/')
      ).to eq('Direct Instagram')
    end
  end
end
