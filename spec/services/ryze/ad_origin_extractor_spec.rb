require 'rails_helper'

RSpec.describe Ryze::AdOriginExtractor do
  let(:timestamp) { '2026-11-29T18:30:00-03:00' }

  describe '#extract' do
    it 'extracts attribution and snake_case referral for an Instagram image ad' do
      ad_origin = ActionController::Parameters.new(
        entryPointSource: 'global_search_new_chat',
        entryPointApp: 'whatsapp',
        adType: 'ctwa',
        sourceId: '12020999888777',
        sourceApp: 'instagram',
        sourceType: 'ad',
        sourceUrl: 'https://www.instagram.com/p/C9xyz123/',
        ctwaClid: 'ARxyz123ctwa',
        title: 'Seguro Viagem Europa 2026',
        body: 'Fale com um especialista PSR agora.',
        mediaType: 'image',
        mediaUrl: 'https://cdn.example.com/ad-image.jpg',
        originalImageUrl: 'https://cdn.example.com/ad-original.jpg',
        thumbnailUrl: 'https://cdn.example.com/ad-thumb.jpg',
        automatedGreetingShown: true,
        greetingMessageBody: 'Oi! Vim pelo anuncio do Instagram.'
      )

      result = described_class.extract(ad_origin, timestamp: timestamp)

      expect(result.attribution_attributes).to eq(
        origin_channel: 'meta_ads',
        origin_source: 'instagram',
        origin_medium: 'cpc',
        origin_campaign: 'Seguro Viagem Europa 2026',
        origin_content: '12020999888777',
        ctwa_clid: 'ARxyz123ctwa',
        ad_id: '12020999888777',
        ad_url: 'https://www.instagram.com/p/C9xyz123/',
        touched_at: '2026-11-29T21:30:00Z'
      )
      expect(result.referral_attributes).to eq(
        'source_url' => 'https://www.instagram.com/p/C9xyz123/',
        'source_type' => 'ad',
        'headline' => 'Seguro Viagem Europa 2026',
        'body' => 'Fale com um especialista PSR agora.',
        'media_type' => 'image',
        'image_url' => 'https://cdn.example.com/ad-original.jpg',
        'media_url' => 'https://cdn.example.com/ad-image.jpg',
        'thumbnail_url' => 'https://cdn.example.com/ad-thumb.jpg',
        'ctwa_clid' => 'ARxyz123ctwa',
        'source_id' => '12020999888777',
        'welcome_message' => { 'text' => 'Oi! Vim pelo anuncio do Instagram.' }
      )
    end

    it 'extracts Facebook video post referral and falls back campaign to sourceId' do
      result = described_class.extract(
        {
          sourceId: 'ad-video-99',
          sourceType: 'POST',
          sourceUrl: 'http://fb.me/promo-psr',
          conversionSource: 'FB_Ads',
          mediaType: 'VIDEO',
          mediaUrl: 'https://cdn.example.com/reel.mp4',
          originalImageUrl: 'https://cdn.example.com/poster.jpg'
        }
      )

      expect(result.attribution_attributes).to include(
        origin_channel: 'meta_ads',
        origin_source: 'facebook',
        origin_campaign: 'ad-video-99',
        ad_id: 'ad-video-99',
        ad_url: 'http://fb.me/promo-psr'
      )
      expect(result.referral_attributes).to include(
        'source_type' => 'post',
        'media_type' => 'video',
        'video_url' => 'https://cdn.example.com/reel.mp4',
        'thumbnail_url' => 'https://cdn.example.com/poster.jpg'
      )
      expect(result.referral_attributes).not_to have_key('image_url')
    end

    it 'falls back origin_source to meta when no platform hint matches' do
      result = described_class.extract({ ctwaClid: 'ctwa-only-1', entryPointApp: 'whatsapp' })

      expect(result.attribution_attributes).to include(
        origin_channel: 'meta_ads',
        origin_source: 'meta',
        ctwa_clid: 'ctwa-only-1'
      )
    end

    it 'returns nil for organic entryPointSource-only payloads' do
      organic = ActionController::Parameters.new(
        entryPointSource: 'qr_code',
        entryPointApp: 'whatsapp',
        entryPointDelaySeconds: 12,
        automatedGreetingShown: false
      )

      expect(described_class.extract(organic)).to be_nil
      expect(described_class.new(organic)).not_to be_paid_ad
    end

    it 'returns nil when gate keys are blank or non-string' do
      expect(described_class.extract(nil)).to be_nil
      expect(described_class.extract({})).to be_nil
      expect(described_class.extract({ ctwaClid: '   ', sourceId: 123, sourceUrl: '', adType: nil })).to be_nil
    end

    it 'sanitizes unsafe URL schemes and keeps only http or https URLs' do
      result = described_class.extract(
        {
          ctwaClid: 'ctwa-safe',
          sourceUrl: 'javascript:alert(1)',
          mediaType: 'image',
          mediaUrl: 'data:text/html,<script>alert(1)</script>',
          originalImageUrl: 'ftp://files.example.com/ad.png',
          thumbnailUrl: 'https://cdn.example.com/safe-thumb.jpg'
        }
      )

      expect(result.attribution_attributes).not_to have_key(:ad_url)
      expect(result.referral_attributes).not_to have_key('source_url')
      expect(result.referral_attributes).not_to have_key('media_url')
      expect(result.referral_attributes).not_to have_key('image_url')
      expect(result.referral_attributes['thumbnail_url']).to eq('https://cdn.example.com/safe-thumb.jpg')
    end
  end
end
