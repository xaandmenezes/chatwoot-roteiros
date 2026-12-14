require 'rails_helper'

RSpec.describe '/rails/active_storage/disk', type: :request do
  let(:expected_max_age) { "max-age=#{ActiveStorage.service_urls_expire_in.to_i}" }

  describe 'GET /rails/active_storage/disk/:encoded_key/*filename' do
    context 'with a stored blob' do
      let(:payload) { Rails.root.join('spec/assets/avatar.png').binread }
      let(:blob) do
        ActiveStorage::Blob.create_and_upload!(
          io: StringIO.new(payload),
          filename: 'avatar.png',
          content_type: 'image/png'
        )
      end
      let(:disk_url) do
        ActiveStorage::Current.set(url_options: { host: 'http://www.example.com' }) { blob.url }
      end

      after do
        blob.purge
      end

      it 'serves the blob with private immutable cache headers for the signed URL lifetime' do
        get disk_url

        expect(response).to have_http_status(:ok)
        expect(response.media_type).to eq('image/png')
        expect(response.body.b).to eq(payload)
        expect(response.headers['Cache-Control']).to include('private', 'immutable', expected_max_age)
        expect(response.headers['Cache-Control']).not_to include('public')
      end

      it 'returns 200 instead of a bare 304 when conditional request headers match Last-Modified' do
        get disk_url
        last_modified = response.headers['Last-Modified']
        expect(last_modified).to be_present

        get disk_url, headers: { 'If-Modified-Since' => last_modified, 'If-None-Match' => '"stale-etag"' }

        expect(response).to have_http_status(:ok)
        expect(response.media_type).to eq('image/png')
        expect(response.body.b).to eq(payload)
        expect(response.headers['Cache-Control']).to include('private', 'immutable', expected_max_age)
        expect(response.headers['Cache-Control']).not_to include('no-cache')
      end

      it 'preserves partial content range responses with private immutable cache headers' do
        get disk_url, headers: { 'Range' => 'bytes=0-15' }

        expect(response).to have_http_status(:partial_content)
        expect(response.body.b).to eq(payload.byteslice(0, 16))
        expect(response.headers['Content-Range']).to eq("bytes 0-15/#{payload.bytesize}")
        expect(response.headers['Cache-Control']).to include('private', 'immutable', expected_max_age)
      end
    end

    context 'with an invalid key' do
      it 'returns 404 without immutable cache headers' do
        get '/rails/active_storage/disk/invalid-key/avatar.png'

        expect(response).to have_http_status(:not_found)
        expect(response.headers['Cache-Control'].to_s).not_to include('immutable')
        expect(response.headers['Cache-Control'].to_s).not_to include(expected_max_age)
      end
    end
  end
end
