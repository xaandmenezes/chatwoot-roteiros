require 'rails_helper'

RSpec.describe 'Catalogs API', type: :request do
  let(:account) { create(:account) }
  let(:admin) { create(:user, :administrator, account: account) }
  let(:agent) { create(:user, account: account) }
  let(:other_account) { create(:account) }
  let(:other_admin) { create(:user, :administrator, account: other_account) }
  let(:admin_headers) { admin.create_new_auth_token }
  let(:agent_headers) { agent.create_new_auth_token }
  let(:base_path) { "/api/v1/accounts/#{account.id}/catalogs" }
  let(:pdf_upload) { Rack::Test::UploadedFile.new(Rails.root.join('spec/assets/sample.pdf'), 'application/pdf') }

  def payload
    response.parsed_body['payload']
  end

  describe 'GET /api/v1/accounts/:account_id/catalogs' do
    it 'lets an agent read the active global library and hides archived catalogs' do
      catalog = create(:catalog, title: 'Praias do Nordeste')
      archived = create(:catalog, title: 'Catalogo antigo', archived_at: Time.current)

      get base_path, headers: agent_headers

      expect(response).to have_http_status(:ok)
      expect(payload.pluck('id')).to eq([catalog.id])
      expect(payload.sole).to include(
        'title' => 'Praias do Nordeste',
        'archived' => false,
        'file_version' => catalog.file_version,
        'filename' => 'Praias do Nordeste.pdf'
      )
      expect(payload.sole['download_url']).to include("/api/v1/accounts/#{account.id}/catalogs/#{catalog.id}/download")
      expect(payload.sole['id']).not_to eq(archived.id)
    end

    it 'filters by archived status and title or category query' do
      active = create(:catalog, title: 'Serra Gaucha', category: 'Inverno')
      archived = create(:catalog, title: 'Litoral', archived_at: Time.current)

      get base_path, params: { status: 'archived' }, headers: agent_headers
      expect(payload.pluck('id')).to eq([archived.id])

      get base_path, params: { status: 'all' }, headers: agent_headers
      expect(payload.pluck('id')).to contain_exactly(active.id, archived.id)

      get base_path, params: { query: 'Inverno' }, headers: agent_headers
      expect(payload.pluck('id')).to eq([active.id])
    end
  end

  describe 'GET /api/v1/accounts/:account_id/catalogs/:id' do
    it 'returns a catalog to any account member' do
      catalog = create(:catalog, title: 'Praias do Nordeste')

      get "#{base_path}/#{catalog.id}", headers: agent_headers

      expect(response).to have_http_status(:ok)
      expect(payload['title']).to eq('Praias do Nordeste')
    end
  end

  describe 'authentication and account isolation' do
    let!(:catalog) { create(:catalog, title: 'Praias do Nordeste') }
    let(:outsider) { create(:user, :administrator) }
    let(:outsider_headers) { outsider.create_new_auth_token }

    it 'returns 401 when unauthenticated across CRUD and download endpoints' do
      get base_path
      expect(response).to have_http_status(:unauthorized)

      get "#{base_path}/#{catalog.id}"
      expect(response).to have_http_status(:unauthorized)

      post base_path, params: { catalog: { title: 'Novo', file: pdf_upload } }
      expect(response).to have_http_status(:unauthorized)

      patch "#{base_path}/#{catalog.id}", params: { catalog: { title: 'Editado' } }
      expect(response).to have_http_status(:unauthorized)

      post "#{base_path}/#{catalog.id}/archive"
      expect(response).to have_http_status(:unauthorized)

      post "#{base_path}/#{catalog.id}/unarchive"
      expect(response).to have_http_status(:unauthorized)

      get "#{base_path}/#{catalog.id}/download"
      expect(response).to have_http_status(:unauthorized)
    end

    it 'returns 401 for an invalid API access token' do
      invalid_token_headers = { 'api_access_token' => 'invalid-token' }

      get base_path, headers: invalid_token_headers
      expect(response).to have_http_status(:unauthorized)

      get "#{base_path}/#{catalog.id}/download", headers: invalid_token_headers
      expect(response).to have_http_status(:unauthorized)
    end

    it 'rejects an authenticated user who is not a member of the account' do
      get base_path, headers: outsider_headers
      expect(response).to have_http_status(:unauthorized)

      post base_path, params: { catalog: { title: 'Novo', file: pdf_upload } }, headers: outsider_headers
      expect(response).to have_http_status(:unauthorized)

      patch "#{base_path}/#{catalog.id}", params: { catalog: { title: 'Editado' } }, headers: outsider_headers
      expect(response).to have_http_status(:unauthorized)

      get "#{base_path}/#{catalog.id}/download", headers: outsider_headers
      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe 'POST /api/v1/accounts/:account_id/catalogs' do
    it 'lets an administrator of another account manage the global library' do
      post "/api/v1/accounts/#{other_account.id}/catalogs",
           params: { catalog: { title: 'Serra Gaucha', category: 'Inverno', validity_description: 'Ate julho', file: pdf_upload } },
           headers: other_admin.create_new_auth_token

      expect(response).to have_http_status(:ok)
      expect(payload).to include('title' => 'Serra Gaucha', 'filename' => 'Serra Gaucha.pdf', 'archived' => false)
      expect(payload['file_size']).to be_positive
      expect(Catalog.find(payload['id'])).to be_persisted

      get base_path, headers: agent_headers
      expect(payload.pluck('title')).to eq(['Serra Gaucha'])
    end

    it 'returns 403 for an agent and creates nothing' do
      expect do
        post base_path,
             params: { catalog: { title: 'Proibido', file: pdf_upload } },
             headers: agent_headers
      end.not_to change(Catalog, :count)

      expect(response).to have_http_status(:forbidden)
      expect(response.parsed_body['error']).to be_present
    end

    it 'rejects a non PDF file' do
      text_upload = Rack::Test::UploadedFile.new(Rails.root.join('spec/assets/contacts.csv'), 'text/csv')

      post base_path,
           params: { catalog: { title: 'Invalido', file: text_upload } },
           headers: admin_headers

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body['attributes']).to include('file')
      expect(response.parsed_body['message']).to eq('File must be a PDF')
    end

    it 'rejects a file above 30 MB' do
      tempfile = Tempfile.new(['catalog', '.pdf'])
      tempfile.truncate(Catalog::MAX_FILE_SIZE + 1)
      tempfile.rewind
      oversized_upload = Rack::Test::UploadedFile.new(tempfile.path, 'application/pdf')

      post base_path,
           params: { catalog: { title: 'Grande', file: oversized_upload } },
           headers: admin_headers

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body['attributes']).to include('file')
      expect(response.parsed_body['message']).to eq('File must be 30 MB or smaller')
    ensure
      tempfile&.close!
    end
  end

  describe 'PATCH /api/v1/accounts/:account_id/catalogs/:id' do
    it 'updates the catalog metadata for an administrator' do
      catalog = create(:catalog, title: 'Praias')

      patch "#{base_path}/#{catalog.id}",
            params: { catalog: { title: 'Praias do Nordeste', category: 'Verao', validity_description: 'Ate marco' } },
            headers: admin_headers

      expect(response).to have_http_status(:ok)
      expect(payload).to include('title' => 'Praias do Nordeste', 'category' => 'Verao', 'validity_description' => 'Ate marco')
      expect(catalog.reload.title).to eq('Praias do Nordeste')
    end

    it 'replaces the PDF file and updates file_version and file_size' do
      catalog = create(:catalog, title: 'Praias')
      previous_version = catalog.file_version
      replacement_pdf = Rack::Test::UploadedFile.new(Rails.root.join('spec/assets/sample.pdf'), 'application/pdf')

      patch "#{base_path}/#{catalog.id}",
            params: { catalog: { file: replacement_pdf } },
            headers: admin_headers

      expect(response).to have_http_status(:ok)
      expect(payload['file_version']).not_to eq(previous_version)
      expect(payload['file_size']).to eq(catalog.reload.file.byte_size)
      expect(catalog.file_version).to eq(payload['file_version'])
    end

    it 'rejects removing the PDF or uploading a non-PDF file while keeping the previous PDF' do
      catalog = create(:catalog, title: 'Praias')
      previous_blob_id = catalog.file.blob.id
      text_upload = Rack::Test::UploadedFile.new(Rails.root.join('spec/assets/contacts.csv'), 'text/csv')

      patch "#{base_path}/#{catalog.id}",
            params: { catalog: { file: nil } },
            headers: admin_headers
      expect(response).to have_http_status(:unprocessable_entity)
      expect(catalog.reload.file).to be_attached
      expect(catalog.file.blob.id).to eq(previous_blob_id)

      patch "#{base_path}/#{catalog.id}",
            params: { catalog: { file: text_upload } },
            headers: admin_headers
      expect(response).to have_http_status(:unprocessable_entity)
      expect(catalog.reload.file).to be_attached
      expect(catalog.file.blob.id).to eq(previous_blob_id)
    end

    it 'returns 403 for an agent and keeps the catalog unchanged' do
      catalog = create(:catalog, title: 'Praias')

      patch "#{base_path}/#{catalog.id}",
            params: { catalog: { title: 'Alterado' } },
            headers: agent_headers

      expect(response).to have_http_status(:forbidden)
      expect(catalog.reload.title).to eq('Praias')
    end
  end

  describe 'POST /api/v1/accounts/:account_id/catalogs/:id/archive and /unarchive' do
    it 'archives and restores the catalog for an administrator' do
      catalog = create(:catalog)

      post "#{base_path}/#{catalog.id}/archive", headers: admin_headers
      expect(response).to have_http_status(:ok)
      expect(payload['archived']).to be(true)
      expect(catalog.reload.archived?).to be(true)

      post "#{base_path}/#{catalog.id}/unarchive", headers: admin_headers
      expect(response).to have_http_status(:ok)
      expect(payload['archived']).to be(false)
      expect(catalog.reload.archived?).to be(false)
    end

    it 'returns 403 for an agent on archive and unarchive' do
      catalog = create(:catalog)

      post "#{base_path}/#{catalog.id}/archive", headers: agent_headers
      expect(response).to have_http_status(:forbidden)
      expect(catalog.reload.archived?).to be(false)

      catalog.update!(archived_at: Time.current)
      post "#{base_path}/#{catalog.id}/unarchive", headers: agent_headers
      expect(response).to have_http_status(:forbidden)
      expect(catalog.reload.archived?).to be(true)
    end
  end

  describe 'GET /api/v1/accounts/:account_id/catalogs/:id/download' do
    let(:catalog) { create(:catalog, title: 'Praias do Nordeste') }
    let(:download_path) { "#{base_path}/#{catalog.id}/download" }

    it 'streams the PDF inline with a no-store response to account members' do
      get download_path, headers: agent_headers

      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq('application/pdf')
      expect(response.headers['Cache-Control']).to include('no-store')
      expect(response.headers['Content-Disposition']).to include('inline', 'Praias do Nordeste.pdf')
      expect(response.headers['Content-Length']).to eq(catalog.file.byte_size.to_s)
      expect(response.body.bytesize).to eq(catalog.file.byte_size)
    end

    it 'returns 404 when the underlying blob file is missing from storage' do
      File.delete(ActiveStorage::Blob.service.path_for(catalog.file.blob.key))

      get download_path, headers: agent_headers

      expect(response).to have_http_status(:not_found)
    end

    it 'accepts the dashboard cookie used by a native browser navigation' do
      cookies['cw_d_session_info'] = agent_headers.to_json

      get download_path

      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq('application/pdf')
      expect(response.headers['Cache-Control']).to include('no-store')
    end

    it 'does not fall back to the dashboard cookie when explicit credentials are denied' do
      cookies['cw_d_session_info'] = admin_headers.to_json

      get download_path, headers: create(:user).create_new_auth_token

      expect(response).to have_http_status(:unauthorized)
    end
  end
end
