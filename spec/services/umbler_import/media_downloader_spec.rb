require 'rails_helper'

RSpec.describe UmblerImport::MediaDownloader do
  let(:umbler_host) { 'media.utalk.umbler.com' }
  let(:external_host) { 'files.third-party.example' }
  let(:media_url) { "https://#{umbler_host}/files/photo.png" }
  let(:sample_png) { Rails.root.join('spec/assets/avatar.png').binread }

  before do
    allow(Resolv).to receive(:getaddresses).and_call_original
    allow(Resolv).to receive(:getaddresses).with(umbler_host).and_return(['93.184.216.34'])
    allow(Resolv).to receive(:getaddresses).with(external_host).and_return(['93.184.216.34'])
  end

  it 'downloads valid media without Authorization first and uploads an ActiveStorage blob' do
    downloader = described_class.new(token: 'umbler-token', dry_run: false)
    req = stub_request(:get, media_url).to_return(status: 200, body: sample_png, headers: { 'Content-Type' => 'image/png' })

    result = downloader.fetch(
      'id' => 'msg-1', 'messageType' => 'Image',
      'file' => { 'url' => media_url, 'contentType' => 'image/png', 'originalName' => 'foto.png', 'originalSizeBytes' => sample_png.bytesize }
    )

    expect(req).to have_been_requested.once
    expect(result).to be_downloaded
    expect(result.file_type).to eq(:image)
    expect(result.filename).to eq('foto.png')
    expect(result.blob).to be_a(ActiveStorage::Blob)
    expect(result.blob.byte_size).to eq(sample_png.bytesize)
  ensure
    result&.blob&.purge
  end

  it 'retries with Bearer token on HTTPS 401/403 only for trusted Umbler domains and preserves audio transcription' do
    audio_url = "https://#{umbler_host}/files/voice.ogg"
    downloader = described_class.new(token: 'umbler-token', dry_run: false)
    stub_request(:get, audio_url)
      .with { |req| !req.headers.key?('Authorization') }
      .to_return(status: 401, body: '')
    auth_req = stub_request(:get, audio_url)
               .with(headers: { 'Authorization' => 'Bearer umbler-token' })
               .to_return(status: 200, body: 'OggS-audio-bytes', headers: { 'Content-Type' => 'audio/ogg' })

    result = downloader.fetch(
      'id' => 'msg-2', 'messageType' => 'Audio',
      'file' => { 'url' => audio_url, 'contentType' => 'audio/ogg', 'originalName' => 'nota.ogg', 'transcription' => 'Olá equipe' }
    )

    expect(auth_req).to have_been_requested.once
    expect(result).to be_downloaded
    expect(result.file_type).to eq(:audio)
    expect(result.meta).to eq('transcribed_text' => 'Olá equipe')
  ensure
    result&.blob&.purge
  end

  it 'never sends the Umbler Bearer token to non-Umbler HTTPS hosts or plain HTTP URLs on 401/403' do
    downloader = described_class.new(token: 'umbler-secret-token', dry_run: false)
    external_url = "https://#{external_host}/expired-presigned.pdf"
    http_url = "http://#{umbler_host}/insecure.png"

    stub_request(:get, external_url).to_return(status: 403, body: 'AccessDenied')
    stub_request(:get, http_url).to_return(status: 401, body: 'Unauthorized')

    ext_result = downloader.fetch('id' => 'msg-ext', 'messageType' => 'File', 'file' => { 'url' => external_url, 'originalName' => 'a.pdf' })
    http_result = downloader.fetch('id' => 'msg-http', 'messageType' => 'Image', 'file' => { 'url' => http_url, 'originalName' => 'b.png' })

    expect(ext_result).to be_fallback
    expect(http_result).to be_fallback
    expect(WebMock).not_to have_requested(:get, external_url).with(headers: { 'Authorization' => /Bearer/ })
    expect(WebMock).not_to have_requested(:get, http_url).with(headers: { 'Authorization' => /Bearer/ })
  end

  it 'returns a clear fallback without making HTTP calls when declared size exceeds max_media_bytes' do
    downloader = described_class.new(max_media_bytes: 15.megabytes, dry_run: false)
    raw = {
      'id' => 'msg-big', 'messageType' => 'File',
      'file' => { 'url' => media_url, 'contentType' => 'application/pdf', 'originalName' => 'roteiro.pdf', 'originalSizeBytes' => 16.megabytes }
    }

    result = downloader.fetch(raw)

    expect(result).to be_fallback
    expect(result.reason).to eq(:exceeds_size_limit)
    expect(result.placeholder).to include('roteiro.pdf', '16.0 MB', '15.0 MB')
    expect(WebMock).not_to have_requested(:get, media_url)
  end

  it 'returns a fallback when streamed response exceeds max_media_bytes or has zero bytes' do
    stub_request(:get, media_url).to_return(status: 200, body: 'x' * 200, headers: { 'Content-Type' => 'image/png' })
    empty_url = "https://#{umbler_host}/files/empty.png"
    stub_request(:get, empty_url).to_return(status: 200, body: '', headers: { 'Content-Type' => 'image/png' })

    big_result = described_class.new(max_media_bytes: 64, dry_run: false).fetch(
      'id' => 'msg-stream-big', 'messageType' => 'Image', 'file' => { 'url' => media_url }
    )
    empty_result = described_class.new(dry_run: false).fetch(
      'id' => 'msg-empty', 'messageType' => 'Image', 'file' => { 'url' => empty_url, 'originalName' => 'vazio.png' }
    )

    expect(big_result).to have_attributes(status: :fallback, reason: :exceeds_size_limit, blob: nil)
    expect(empty_result).to have_attributes(status: :fallback, reason: :empty_file, blob: nil)
  end

  it 'blocks private-network SSRF URLs and falls back without raising' do
    downloader = described_class.new(dry_run: false)
    result = downloader.fetch(
      'id' => 'msg-ssrf', 'messageType' => 'Image',
      'file' => { 'url' => 'http://169.254.169.254/latest/meta-data/', 'originalName' => 'meta.png' }
    )

    expect(result).to be_fallback
    expect(result.reason).to eq(:unsafe_url)
    expect(result.placeholder).to include('meta.png')
  end

  it 'returns a fallback without HTTP calls when failDownload is true or dry_run is enabled' do
    failed_result = described_class.new(dry_run: false).fetch(
      'id' => 'msg-fail', 'messageType' => 'Video',
      'file' => { 'url' => media_url, 'originalName' => 'clip.mp4', 'failDownload' => true }
    )
    dry_result = described_class.new(dry_run: true).fetch(
      'id' => 'msg-dry', 'messageType' => 'Image',
      'file' => { 'url' => media_url, 'originalName' => 'foto.png', 'originalSizeBytes' => 1024 }
    )

    expect(failed_result).to be_fallback
    expect(failed_result.reason).to eq(:source_download_failed)
    expect(dry_result.status).to eq(:dry_run_downloadable)
    expect(dry_result.blob).to be_nil
    expect(WebMock).not_to have_requested(:get, media_url)
  end
end
