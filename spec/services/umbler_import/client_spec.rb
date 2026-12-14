require 'rails_helper'

RSpec.describe UmblerImport::Client do
  subject(:client) { described_class.new(token: 'secret-umbler-token', organization_id: 'org-1') }

  let(:auth_headers) { { 'Authorization' => 'Bearer secret-umbler-token', 'Accept' => 'application/json' } }

  describe '#organization_id' do
    it 'discovers the organization id from /members/me/ when omitted' do
      auto_client = described_class.new(token: 'secret-umbler-token')
      stub_request(:get, 'https://app-utalk.umbler.com/api/v1/members/me/')
        .with(headers: auth_headers)
        .to_return(body: { organizations: [{ id: 'org-discovered', name: 'PSR' }] }.to_json)

      expect(auto_client.organization_id).to eq('org-discovered')
    end

    it 'raises an explicit error when multiple organizations exist and none is configured' do
      auto_client = described_class.new(token: 'secret-umbler-token')
      stub_request(:get, 'https://app-utalk.umbler.com/api/v1/members/me/')
        .with(headers: auth_headers)
        .to_return(body: { organizations: [{ id: 'org-1' }, { id: 'org-2' }] }.to_json)

      expect { auto_client.organization_id }.to raise_error(described_class::Error, /Multiple Umbler organizations/)
    end
  end

  describe '#channels and #list_chats' do
    it 'fetches channels and direct chats using trailing slashes and verified query parameters' do
      stub_request(:get, 'https://app-utalk.umbler.com/api/v1/channels/')
        .with(query: { organizationId: 'org-1' }, headers: auth_headers)
        .to_return(body: [{ id: 'ch-1', name: 'Atendimento', channelType: 'WhatsApp', state: 'Connected' }].to_json)

      stub_request(:get, 'https://app-utalk.umbler.com/api/v1/chats/')
        .with(
          query: {
            'organizationId' => 'org-1',
            'ChatState' => 'All',
            'Channels.Rule' => 'ContainsAny',
            'Channels.Values' => 'ch-1',
            'ContactTypes' => 'DirectMessage',
            'ChatOrderBy' => 'LastMessage',
            'Order' => 'Desc',
            'Behavior' => 'CountAllAndGetSlice',
            'Skip' => '0',
            'Take' => '50'
          },
          headers: auth_headers
        )
        .to_return(body: { page: { totalItems: 1 }, items: [{ id: 'chat-1' }] }.to_json)

      expect(client.channels.first['id']).to eq('ch-1')
      expect(client.list_chats(channel_id: 'ch-1')).to eq(items: [{ 'id' => 'chat-1' }], total: 1)
    end
  end

  describe '#list_chats_page' do
    let(:since_at) { Time.iso8601('2026-06-14T00:00:00Z') }
    let(:until_at) { Time.iso8601('2026-12-14T00:00:00Z') }

    it 'uses RelativeStartFromEventUTC and LastMessage in activity mode and exposes max_take' do
      stub_request(:get, 'https://app-utalk.umbler.com/api/v1/chats/')
        .with(
          query: {
            'organizationId' => 'org-1', 'ChatState' => 'All', 'Channels.Rule' => 'ContainsAny',
            'Channels.Values' => 'ch-1', 'ContactTypes' => 'DirectMessage', 'ChatOrderBy' => 'LastMessage',
            'Order' => 'Desc', 'RelativeStartFromEventUTC' => '2026-06-14T00:00:00Z',
            'RelativeTakeDirection' => 'TakeAfter', 'Behavior' => 'CountAllAndGetSlice',
            'Skip' => '0', 'Take' => '250'
          },
          headers: auth_headers
        )
        .to_return(body: { page: { totalItems: 250, maxTake: 100 }, items: [{ id: 'chat-1' }] }.to_json)

      page = client.list_chats_page(
        channel_id: 'ch-1', skip: 0, take: 250, filter_mode: 'activity',
        window: { since_at: since_at, until_at: until_at }
      )

      expect(page).to eq(items: [{ 'id' => 'chat-1' }], total: 250, max_take: 100)
    end

    it 'uses DateStartCreatedAtUTC, DateEndCreatedAtUTC, CreatedAtUTC, and Asc order in created mode' do
      stub_request(:get, 'https://app-utalk.umbler.com/api/v1/chats/')
        .with(
          query: {
            'organizationId' => 'org-1', 'ChatState' => 'All', 'Channels.Rule' => 'ContainsAny',
            'Channels.Values' => 'ch-1', 'ContactTypes' => 'DirectMessage', 'ChatOrderBy' => 'CreatedAtUTC',
            'Order' => 'Asc', 'DateStartCreatedAtUTC' => '2026-06-14T00:00:00Z',
            'DateEndCreatedAtUTC' => '2026-12-14T00:00:00Z', 'Behavior' => 'CountAllAndGetSlice',
            'Skip' => '100', 'Take' => '100'
          },
          headers: auth_headers
        )
        .to_return(body: { page: { totalItems: 101, maxTake: 100 }, items: [{ id: 'chat-101' }] }.to_json)

      page = client.list_chats_page(
        channel_id: 'ch-1', skip: 100, take: 100, filter_mode: 'created',
        window: { since_at: since_at, until_at: until_at }
      )

      expect(page).to eq(items: [{ 'id' => 'chat-101' }], total: 101, max_take: 100)
    end
  end

  describe 'retry and rate limiting' do
    it 'retries HTTP 429 and 5xx with exponential backoff up to max_attempts and respects Retry-After' do
      slept = []
      retrying_client = described_class.new(
        token: 'secret-umbler-token', organization_id: 'org-1',
        retry_options: { max_attempts: 3, base_delay: 0.5 },
        transport_options: { sleeper: ->(seconds) { slept << seconds } }
      )

      stub_request(:get, 'https://app-utalk.umbler.com/api/v1/chats/chat-retry/')
        .with(query: { organizationId: 'org-1', includeMessages: '0', includeMetadata: 'false' })
        .to_return(
          { status: 429, headers: { 'Retry-After' => '2' }, body: 'rate limited' },
          { status: 503, body: 'unavailable' },
          { status: 200, body: { id: 'chat-retry' }.to_json }
        )

      expect(retrying_client.fetch_chat('chat-retry')['id']).to eq('chat-retry')
      expect(slept).to eq([2.0, 1.0])
    end

    it 'raises RateLimitError after exhausting max_attempts on persistent HTTP 429' do
      slept = []
      retrying_client = described_class.new(
        token: 'secret-umbler-token', organization_id: 'org-1',
        retry_options: { max_attempts: 3, base_delay: 0.25 },
        transport_options: { sleeper: ->(seconds) { slept << seconds } }
      )

      req = stub_request(:get, 'https://app-utalk.umbler.com/api/v1/chats/chat-429/')
            .with(query: { organizationId: 'org-1', includeMessages: '0', includeMetadata: 'false' })
            .to_return(status: 429, body: 'still limited')

      expect { retrying_client.fetch_chat('chat-429') }.to raise_error(described_class::RateLimitError, /HTTP 429/)
      expect(req).to have_been_requested.times(3)
      expect(slept).to eq([0.25, 0.5])
    end

    it 'retries transient network timeouts and throttles requests by request_interval_ms' do
      slept = []
      throttled_client = described_class.new(
        token: 'secret-umbler-token', organization_id: 'org-1',
        request_interval_ms: 120, retry_options: { max_attempts: 2, base_delay: 0.2 },
        transport_options: { sleeper: ->(seconds) { slept << seconds } }
      )

      stub_request(:get, 'https://app-utalk.umbler.com/api/v1/chats/chat-net/')
        .with(query: { organizationId: 'org-1', includeMessages: '0', includeMetadata: 'false' })
        .to_timeout.then
        .to_return(status: 200, body: { id: 'chat-net' }.to_json)

      expect(throttled_client.fetch_chat('chat-net')['id']).to eq('chat-net')
      expect(slept).to include(0.2)
    end
  end

  describe '#fetch_chat' do
    it 'fetches chat metadata without messages and rejects unsafe path segments' do
      stub_request(:get, 'https://app-utalk.umbler.com/api/v1/chats/chat-42/')
        .with(query: { organizationId: 'org-1', includeMessages: '0', includeMetadata: 'false' }, headers: auth_headers)
        .to_return(body: { id: 'chat-42', contact: { phoneNumber: '+5511999998888' } }.to_json)

      expect(client.fetch_chat('chat-42')['id']).to eq('chat-42')
      expect { client.fetch_chat('../other') }.to raise_error(ArgumentError, /Invalid chat_id/)
    end

    it 'raises NotFoundError on HTTP 404 without leaking the response body or token' do
      stub_request(:get, 'https://app-utalk.umbler.com/api/v1/chats/missing/')
        .with(query: { organizationId: 'org-1', includeMessages: '0', includeMetadata: 'false' }, headers: auth_headers)
        .to_return(status: 404, body: 'secret-umbler-token internal body')

      expect { client.fetch_chat('missing') }.to raise_error(described_class::NotFoundError, 'Umbler resource not found (HTTP 404)')
    end
  end

  describe '#fetch_all_messages' do
    let(:endpoint) { 'https://app-utalk.umbler.com/api/v1/chats/chat-1/relative-messages/' }

    it 'paginates backwards, handles same-timestamp ties, deduplicates by id, and sorts chronologically' do
      page_1 = [
        { id: 'm3', eventAtUTC: '2026-03-10T12:00:05.000000Z', content: 'terceira' },
        { id: 'm2b', eventAtUTC: '2026-03-10T12:00:02.000000Z', content: 'empate b' }
      ]
      page_2 = [
        { id: 'm2b', eventAtUTC: '2026-03-10T12:00:02.000000Z', content: 'empate b' },
        { id: 'm2a', eventAtUTC: '2026-03-10T12:00:02.000000Z', content: 'empate a' }
      ]
      page_3 = [{ id: 'm1', eventAtUTC: '2026-03-10T12:00:00.000000Z', content: 'primeira' }]

      stub_request(:get, endpoint)
        .with(query: hash_including(FromEventUTC: '2026-03-11T00:00:00.000000Z', Take: '2', Direction: 'TakeBefore', IncludeMetadata: 'false'))
        .to_return(body: { messages: page_1, hasMessagesBeforeAllowedOrganizationPlan: false }.to_json)
      stub_request(:get, endpoint)
        .with(query: hash_including(FromEventUTC: '2026-03-10T12:00:02.000001Z', Take: '2'))
        .to_return(body: { messages: page_2 }.to_json)
      stub_request(:get, endpoint)
        .with(query: hash_including(FromEventUTC: '2026-03-10T12:00:01.999999Z', Take: '2'))
        .to_return(body: { messages: page_3 }.to_json)

      messages = client.fetch_all_messages(chat_id: 'chat-1', initial_from_utc: '2026-03-11T00:00:00Z', take: 2)

      expect(messages.map { |m| m['id'] }).to eq(%w[m1 m2a m2b m3])
    end

    it 'preserves sub-millisecond .NET timestamps across page boundaries without skipping messages' do
      page_1 = [
        { id: 'm4', eventAtUTC: '2026-03-10T12:00:02.124000Z', content: 'quarta' },
        { id: 'm3', eventAtUTC: '2026-03-10T12:00:02.123500Z', content: 'terceira' }
      ]
      page_2 = [
        { id: 'm3', eventAtUTC: '2026-03-10T12:00:02.123500Z', content: 'terceira' },
        { id: 'm2', eventAtUTC: '2026-03-10T12:00:02.123200Z', content: 'segunda' }
      ]
      page_3 = [
        { id: 'm2', eventAtUTC: '2026-03-10T12:00:02.123200Z', content: 'segunda' },
        { id: 'm1', eventAtUTC: '2026-03-10T12:00:02.122500Z', content: 'primeira' }
      ]
      page_4 = [{ id: 'm1', eventAtUTC: '2026-03-10T12:00:02.122500Z', content: 'primeira' }]

      stub_request(:get, endpoint).with(query: hash_including(FromEventUTC: '2026-03-10T12:00:03.000000Z'))
                                  .to_return(body: { items: page_1 }.to_json)
      stub_request(:get, endpoint).with(query: hash_including(FromEventUTC: '2026-03-10T12:00:02.123501Z'))
                                  .to_return(body: { items: page_2 }.to_json)
      stub_request(:get, endpoint).with(query: hash_including(FromEventUTC: '2026-03-10T12:00:02.123201Z'))
                                  .to_return(body: { items: page_3 }.to_json)
      stub_request(:get, endpoint).with(query: hash_including(FromEventUTC: '2026-03-10T12:00:02.122501Z'))
                                  .to_return(body: { items: page_4 }.to_json)

      messages = client.fetch_all_messages(chat_id: 'chat-1', initial_from_utc: '2026-03-10T12:00:03Z', take: 2)

      expect(messages.map { |m| m['id'] }).to eq(%w[m1 m2 m3 m4])
    end

    it 'terminates safely instead of looping infinitely when the API keeps returning duplicate messages' do
      repeated = [
        { id: 'm1', eventAtUTC: '2026-03-10T12:00:00.000000Z', content: 'dup 1' },
        { id: 'm2', eventAtUTC: '2026-03-10T12:00:00.000000Z', content: 'dup 2' }
      ]
      request_stub = stub_request(:get, endpoint).with(query: hash_including(Take: '2')).to_return(body: { items: repeated }.to_json)

      messages = client.fetch_all_messages(chat_id: 'chat-1', initial_from_utc: '2026-03-10T12:00:05Z', take: 2, max_pages: 10)

      expect(messages.map { |m| m['id'] }).to contain_exactly('m1', 'm2')
      expect(request_stub).to have_been_requested.times(3)
    end

    it 'raises an explicit error when max_pages is exhausted before history completes' do
      stub_request(:get, endpoint).with(query: hash_including(FromEventUTC: '2026-03-10T12:00:05.000000Z'))
                                  .to_return(body: { items: [
                                    { id: 'm2', eventAtUTC: '2026-03-10T12:00:04.000000Z' },
                                    { id: 'm1', eventAtUTC: '2026-03-10T12:00:03.000000Z' }
                                  ] }.to_json)

      expect do
        client.fetch_all_messages(chat_id: 'chat-1', initial_from_utc: '2026-03-10T12:00:05Z', take: 2, max_pages: 1)
      end.to raise_error(described_class::Error, /exceeded max_pages/)
    end

    it 'raises an explicit error when a full page lacks valid timestamps' do
      stub_request(:get, endpoint).with(query: hash_including(Take: '2'))
                                  .to_return(body: { items: [{ id: 'm1' }, { id: 'm2' }] }.to_json)

      expect do
        client.fetch_all_messages(chat_id: 'chat-1', initial_from_utc: '2026-03-10T12:00:05Z', take: 2)
      end.to raise_error(described_class::Error, /without valid timestamps/)
    end
  end

  describe '#label_catalog' do
    it 'paginates and memoizes the organization tags catalog' do
      first_page = stub_request(:get, 'https://app-utalk.umbler.com/api/v1/tags/')
                   .with(query: { organizationId: 'org-1', Behavior: 'CountAllAndGetSlice', Skip: '0', Take: '250' }, headers: auth_headers)
                   .to_return(body: { page: { totalItems: 2 }, items: [{ id: 't1', name: 'VIP', color: 'Blue' }] }.to_json)
      second_page = stub_request(:get, 'https://app-utalk.umbler.com/api/v1/tags/')
                    .with(query: { organizationId: 'org-1', Behavior: 'CountAllAndGetSlice', Skip: '1', Take: '250' }, headers: auth_headers)
                    .to_return(body: { page: { totalItems: 2 }, items: [{ id: 't2', name: 'Urgente', color: 'Rose' }] }.to_json)

      expect(client.label_catalog.keys).to contain_exactly('t1', 't2')
      expect(client.label_catalog.keys).to contain_exactly('t1', 't2')
      expect(first_page).to have_been_requested.once
      expect(second_page).to have_been_requested.once
    end
  end
end
