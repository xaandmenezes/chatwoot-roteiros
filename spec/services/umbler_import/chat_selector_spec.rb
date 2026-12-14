require 'rails_helper'

RSpec.describe UmblerImport::ChatSelector do
  let(:account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).reload.inbox }
  let(:client) { instance_double(UmblerImport::Client) }
  let(:selector) { described_class.new(account: account, inbox: inbox, client: client) }

  let(:phone) { '+5567999994559' }
  let(:chat_summary) { { 'id' => 'chat-1', 'contact' => { 'phoneNumber' => phone, 'contactType' => 'DirectMessage' } } }
  let(:full_chat) do
    {
      'id' => 'chat-1',
      'contact' => { 'id' => 'c-1', 'name' => 'Cliente Teste', 'phoneNumber' => phone, 'contactType' => 'DirectMessage' }
    }
  end
  let(:messages) { [{ 'id' => 'm-1', 'eventAtUTC' => '2026-02-01T10:00:00Z', 'source' => 'Contact', 'messageType' => 'Text', 'content' => 'Oi' }] }

  def stub_selected_channel(channel_id)
    allow(client).to receive(:list_chats).with(channel_id: channel_id, skip: 0).and_return(items: [chat_summary], total: 1)
    allow(client).to receive(:fetch_chat).with('chat-1').and_return(full_chat)
    allow(client).to receive(:fetch_all_messages).with(chat_id: 'chat-1').and_return(messages)
  end

  describe 'channel disambiguation by channel_name' do
    let(:live_channel) { { 'id' => 'ch-live', 'name' => 'Atendimento PSR', 'state' => 'Live' } }
    let(:deleted_channel) { { 'id' => 'ch-deleted', 'name' => 'Atendimento Psr', 'state' => 'Deleted' } }

    it 'prefers exact case-sensitive match among Live channels over Deleted duplicates' do
      allow(client).to receive(:channels).and_return([deleted_channel, live_channel])
      stub_selected_channel('ch-live')

      selection = selector.select(channel_name: 'Atendimento PSR')

      expect(selection.channel).to eq(live_channel)
    end

    it 'falls back to case-insensitive match among Live channels before considering Deleted channels' do
      allow(client).to receive(:channels).and_return([deleted_channel, live_channel])
      stub_selected_channel('ch-live')

      selection = selector.select(channel_name: 'atendimento psr')

      expect(selection.channel).to eq(live_channel)
    end

    it 'disambiguates two Live channels by exact casing and raises SelectionError when still ambiguous' do
      other_live = { 'id' => 'ch-live-2', 'name' => 'Atendimento Psr', 'state' => 'Live' }
      allow(client).to receive(:channels).and_return([live_channel, other_live])
      stub_selected_channel('ch-live')

      selection = selector.select(channel_name: 'Atendimento PSR')
      expect(selection.channel).to eq(live_channel)

      expect { selector.select(channel_name: 'atendimento psr') }
        .to raise_error(described_class::SelectionError, /Multiple Umbler channels matched \(2\)/)
    end

    it 'raises SelectionError when multiple Live channels share the exact same name' do
      duplicate_live = { 'id' => 'ch-live-dup', 'name' => 'Atendimento PSR', 'state' => 'Live' }
      allow(client).to receive(:channels).and_return([live_channel, duplicate_live])

      expect { selector.select(channel_name: 'Atendimento PSR') }
        .to raise_error(described_class::SelectionError, /Multiple Umbler channels matched \(2\)/)
    end

    it 'falls back to exact match across any state when no Live channel matches' do
      disconnected_channel = { 'id' => 'ch-disc', 'name' => 'Atendimento PSR', 'state' => 'Disconnected' }
      allow(client).to receive(:channels).and_return([deleted_channel, disconnected_channel])
      stub_selected_channel('ch-disc')

      selection = selector.select(channel_name: 'Atendimento PSR')

      expect(selection.channel).to eq(disconnected_channel)
    end

    it 'raises SelectionError when multiple non-Live channels match only case-insensitively' do
      disconnected_channel = { 'id' => 'ch-disc', 'name' => 'Atendimento PSR', 'state' => 'Disconnected' }
      allow(client).to receive(:channels).and_return([deleted_channel, disconnected_channel])

      expect { selector.select(channel_name: 'atendimento psr') }
        .to raise_error(described_class::SelectionError, /Multiple Umbler channels matched \(2\)/)
    end

    it 'falls back to case-insensitive match across any state when only one non-Live channel matches' do
      disconnected_channel = { 'id' => 'ch-disc', 'name' => 'Atendimento PSR', 'state' => 'Disconnected' }
      allow(client).to receive(:channels).and_return([disconnected_channel])
      stub_selected_channel('ch-disc')

      selection = selector.select(channel_name: 'atendimento psr')

      expect(selection.channel).to eq(disconnected_channel)
    end

    it 'prefers explicit channel_id even when multiple Live channels share the same name' do
      duplicate_live = { 'id' => 'ch-live-dup', 'name' => 'Atendimento PSR', 'state' => 'Live' }
      allow(client).to receive(:channels).and_return([live_channel, duplicate_live])
      stub_selected_channel('ch-live-dup')

      selection = selector.select(channel_id: 'ch-live-dup', channel_name: 'Atendimento PSR')

      expect(selection.channel).to eq(duplicate_live)
    end

    it 'raises ChatNotFoundError when no channel matches' do
      allow(client).to receive(:channels).and_return([live_channel, deleted_channel])

      expect { selector.select(channel_name: 'Canal Inexistente') }
        .to raise_error(described_class::ChatNotFoundError, /No matching Umbler channel found/)
    end
  end

  describe 'chat_id channel validation' do
    let(:deleted_chat) do
      full_chat.merge('channel' => { 'id' => 'ch-deleted', 'name' => 'Atendimento Psr', 'state' => 'Deleted' })
    end

    it 'rejects a Deleted channel chat when guarded by channel_name but allows explicit channel_id' do
      allow(client).to receive(:fetch_chat).with('chat-1').and_return(deleted_chat)
      allow(client).to receive(:fetch_all_messages).with(chat_id: 'chat-1').and_return(messages)

      expect { selector.select(chat_id: 'chat-1', channel_name: 'Atendimento PSR') }
        .to raise_error(described_class::InvalidChatError, /Deleted channel/)

      selection = selector.select(chat_id: 'chat-1', channel_id: 'ch-deleted', channel_name: 'Atendimento Psr')
      expect(selection.channel).to eq(deleted_chat['channel'])
    end
  end
end
