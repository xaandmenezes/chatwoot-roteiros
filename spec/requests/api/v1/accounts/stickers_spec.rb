require 'rails_helper'

RSpec.describe 'Stickers API', type: :request do
  let(:account) { create(:account) }
  let(:other_account) { create(:account) }
  let(:admin) { create(:user, :administrator, account: account) }
  let(:agent) { create(:user, account: account) }
  let(:admin_headers) { admin.create_new_auth_token }
  let(:agent_headers) { agent.create_new_auth_token }
  let(:base_path) { "/api/v1/accounts/#{account.id}/stickers" }
  let(:png_upload) { Rack::Test::UploadedFile.new(Rails.root.join('spec/assets/avatar.png'), 'image/png') }

  def payload
    response.parsed_body['payload']
  end

  def meta
    response.parsed_body['meta']
  end

  def animated_webp_upload(width: 512, height: 512)
    dims = [width - 1].pack('V').byteslice(0, 3) + [height - 1].pack('V').byteslice(0, 3)
    bytes = 'RIFF'.b + [22].pack('V') + 'WEBPVP8X'.b + [10].pack('V') + "\x02\x00\x00\x00".b + dims
    tempfile = Tempfile.new(['anim', '.webp'])
    tempfile.binmode
    tempfile.write(bytes)
    tempfile.rewind
    Rack::Test::UploadedFile.new(tempfile.path, 'image/webp')
  end

  describe 'GET /api/v1/accounts/:account_id/stickers' do
    it 'returns active stickers for the current account with pack meta defaults' do
      sticker = create(:sticker, :animated_webp, account: account, title: 'Oi')
      archived = create(:sticker, :archived, account: account, title: 'Arquivada')
      other = create(:sticker, account: other_account, title: 'Outra Conta')

      get base_path, headers: agent_headers

      expect(response).to have_http_status(:ok)
      expect(payload.pluck('id')).to eq([sticker.id])
      expect(payload.sole).to include(
        'title' => 'Oi',
        'animated' => true,
        'width' => 512,
        'height' => 512,
        'archived' => false,
        'file_version' => sticker.file_version,
        'filename' => 'Oi.webp',
        'content_type' => 'image/webp',
        'effective_pack_name' => Sticker::DEFAULT_PACK_NAME,
        'effective_pack_publisher' => Sticker::DEFAULT_PACK_PUBLISHER
      )
      expect(payload.sole['image_url']).to include("/api/v1/accounts/#{account.id}/stickers/#{sticker.id}/download")
      expect(payload.pluck('id')).not_to include(archived.id, other.id)
      expect(meta).to eq(
        'pack_name' => Sticker::DEFAULT_PACK_NAME,
        'pack_publisher' => Sticker::DEFAULT_PACK_PUBLISHER
      )
    end

    it 'filters by status and search query' do
      active = create(:sticker, account: account, title: 'Bom dia', category: 'Manha')
      archived = create(:sticker, :archived, account: account, title: 'Tarde')

      get base_path, params: { status: 'archived' }, headers: agent_headers
      expect(payload.pluck('id')).to eq([archived.id])

      get base_path, params: { status: 'all' }, headers: agent_headers
      expect(payload.pluck('id')).to contain_exactly(active.id, archived.id)

      get base_path, params: { query: 'Manha' }, headers: agent_headers
      expect(payload.pluck('id')).to eq([active.id])
    end
  end

  describe 'GET /api/v1/accounts/:account_id/stickers/:id' do
    it 'returns an account sticker and hides stickers from other accounts' do
      sticker = create(:sticker, account: account, title: 'Boas vindas')
      other_sticker = create(:sticker, account: other_account)

      get "#{base_path}/#{sticker.id}", headers: agent_headers
      expect(response).to have_http_status(:ok)
      expect(payload['title']).to eq('Boas vindas')

      get "#{base_path}/#{other_sticker.id}", headers: agent_headers
      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'authentication and isolation' do
    let!(:sticker) { create(:sticker, account: account) }
    let(:outsider) { create(:user, :administrator, account: other_account) }
    let(:outsider_headers) { outsider.create_new_auth_token }

    it 'returns 401 when unauthenticated or from another account' do
      get base_path
      expect(response).to have_http_status(:unauthorized)

      post base_path, params: { sticker: { title: 'Oi', file: png_upload } }
      expect(response).to have_http_status(:unauthorized)

      patch "#{base_path}/settings", params: { sticker_settings: { pack_name: 'Novo' } }
      expect(response).to have_http_status(:unauthorized)

      get base_path, headers: outsider_headers
      expect(response).to have_http_status(:unauthorized)

      get "#{base_path}/#{sticker.id}/download", headers: { 'api_access_token' => 'invalid-token' }
      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe 'POST /api/v1/accounts/:account_id/stickers' do
    it 'allows an administrator to create a sticker and inspects dimensions' do
      post base_path,
           params: { sticker: { title: 'Logo', category: 'Marca', pack_name: 'Custom', file: png_upload } },
           headers: admin_headers

      expect(response).to have_http_status(:ok)
      expect(payload).to include(
        'title' => 'Logo',
        'category' => 'Marca',
        'pack_name' => 'Custom',
        'animated' => false,
        'width' => 256,
        'height' => 256,
        'content_type' => 'image/png',
        'filename' => 'Logo.png'
      )
      expect(Sticker.find(payload['id']).created_by).to eq(admin)
    end

    it 'returns 403 for an agent' do
      expect do
        post base_path, params: { sticker: { title: 'Proibido', file: png_upload } }, headers: agent_headers
      end.not_to change(Sticker, :count)

      expect(response).to have_http_status(:forbidden)
    end

    it 'rejects invalid file types and non-512x512 animated WebP uploads' do
      csv_upload = Rack::Test::UploadedFile.new(Rails.root.join('spec/assets/contacts.csv'), 'text/csv')
      post base_path, params: { sticker: { title: 'CSV', file: csv_upload } }, headers: admin_headers
      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body['attributes']).to include('file')

      bad_anim = animated_webp_upload(width: 256, height: 256)
      post base_path, params: { sticker: { title: 'Bad Anim', file: bad_anim } }, headers: admin_headers
      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body['attributes']).to include('file')
    end
  end

  describe 'PATCH /api/v1/accounts/:account_id/stickers/:id' do
    it 'updates metadata and replaces the file for an administrator' do
      sticker = create(:sticker, :png, account: account, title: 'Antes')
      previous_version = sticker.file_version

      patch "#{base_path}/#{sticker.id}", params: { sticker: { title: 'Depois' } }, headers: admin_headers
      expect(response).to have_http_status(:ok)
      expect(payload['title']).to eq('Depois')
      expect(payload['file_version']).to eq(previous_version)

      patch "#{base_path}/#{sticker.id}", params: { sticker: { file: animated_webp_upload } }, headers: admin_headers
      expect(response).to have_http_status(:ok)
      expect(payload['file_version']).not_to eq(previous_version)
      expect(payload['animated']).to be(true)
      expect(payload['content_type']).to eq('image/webp')
    end

    it 'rejects clearing or replacing with an invalid file and denies agents' do
      sticker = create(:sticker, account: account, title: 'Antes')
      previous_blob_id = sticker.file.blob.id

      patch "#{base_path}/#{sticker.id}", params: { sticker: { file: nil } }, headers: admin_headers
      expect(response).to have_http_status(:unprocessable_entity)
      expect(sticker.reload.file.blob.id).to eq(previous_blob_id)

      patch "#{base_path}/#{sticker.id}", params: { sticker: { title: 'Negado' } }, headers: agent_headers
      expect(response).to have_http_status(:forbidden)
    end
  end

  describe 'POST /archive, POST /unarchive, and PATCH /settings' do
    it 'archives and unarchives for administrators and forbids agents' do
      sticker = create(:sticker, account: account)

      post "#{base_path}/#{sticker.id}/archive", headers: admin_headers
      expect(response).to have_http_status(:ok)
      expect(payload['archived']).to be(true)

      post "#{base_path}/#{sticker.id}/unarchive", headers: admin_headers
      expect(response).to have_http_status(:ok)
      expect(payload['archived']).to be(false)

      post "#{base_path}/#{sticker.id}/archive", headers: agent_headers
      expect(response).to have_http_status(:forbidden)
    end

    it 'updates account pack defaults via settings endpoint and validates length' do
      patch "#{base_path}/settings",
            params: { sticker_settings: { pack_name: 'Pack PSR', pack_publisher: 'PSR Oficial' } },
            headers: admin_headers,
            as: :json

      expect(response).to have_http_status(:ok)
      expect(payload).to eq('pack_name' => 'Pack PSR', 'pack_publisher' => 'PSR Oficial')

      get base_path, headers: agent_headers
      expect(meta).to eq('pack_name' => 'Pack PSR', 'pack_publisher' => 'PSR Oficial')

      patch "#{base_path}/settings",
            params: { sticker_settings: { pack_name: 'a' * 129 } },
            headers: admin_headers,
            as: :json
      expect(response).to have_http_status(:unprocessable_entity)

      patch "#{base_path}/settings",
            params: { sticker_settings: { pack_name: 'Negado' } },
            headers: agent_headers,
            as: :json
      expect(response).to have_http_status(:forbidden)
    end
  end

  describe 'GET /api/v1/accounts/:account_id/stickers/:id/download' do
    let(:sticker) { create(:sticker, :png, account: account, title: 'Logo PSR') }
    let(:download_path) { "#{base_path}/#{sticker.id}/download" }

    it 'streams the sticker inline with no-store headers and supports dashboard cookie' do
      get download_path, headers: agent_headers

      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq('image/png')
      expect(response.headers['Cache-Control']).to include('no-store')
      expect(response.headers['Content-Disposition']).to include('inline', 'Logo PSR.png')
      expect(response.headers['Content-Length']).to eq(sticker.file.byte_size.to_s)

      cookies['cw_d_session_info'] = agent_headers.to_json
      get download_path
      expect(response).to have_http_status(:ok)
    end

    it 'returns 404 when blob is missing and does not fall back to cookie when credentials fail' do
      cookies['cw_d_session_info'] = admin_headers.to_json
      get download_path, headers: create(:user).create_new_auth_token
      expect(response).to have_http_status(:unauthorized)

      File.delete(ActiveStorage::Blob.service.path_for(sticker.file.blob.key))
      get download_path, headers: agent_headers
      expect(response).to have_http_status(:not_found)
    end
  end
end
