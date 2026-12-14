require 'rails_helper'

RSpec.describe Psr::TravelDates::ExtractorService do
  let(:account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).inbox }
  let(:contact) { create(:contact, account: account, custom_attributes: { 'data_de_chegada' => '2026-12-20T12:00:00.000Z' }) }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, contact: contact) }
  let(:ai_client) { instance_double(Psr::Ai::Client, configured?: true) }

  describe '#call' do
    it 'raises NotConfiguredError when no AI provider is configured for travel_dates' do
      unconfigured_client = Psr::Ai::Client.new(account: account, feature: 'travel_dates', providers: [])
      service = described_class.new(conversation: conversation, client: unconfigured_client)

      expect { service.call }.to raise_error(Psr::Ai::Client::NotConfiguredError)
    end

    it 'returns empty low-confidence result without calling LLM when conversation has no eligible messages' do
      expect(ai_client).not_to receive(:chat)

      result = described_class.new(conversation: conversation, client: ai_client).call

      expect(result).to include(data_de_chegada: nil, fim_da_viagem: nil, confidence: 'low', interests: [])
    end

    it 'passes Bahia timestamps, Whisper audio transcriptions, existing dates, and ExtractionSchema to Psr::Ai::Client' do
      audio_message = create(:message, account: account, inbox: inbox, conversation: conversation, sender: contact,
                                       message_type: :incoming, content: nil, created_at: Time.utc(2026, 12, 10, 15, 0, 0))
      attachment = audio_message.attachments.create!(account: account, file_type: :audio)
      Ryze::AudioTranscription.create!(attachment: attachment, status: :completed, text: 'Chegamos 24/12 e vamos embora 31/12, queremos Trancoso')

      captured_args = nil
      allow(ai_client).to receive(:chat) do |**kwargs|
        captured_args = kwargs
        {
          content: {
            'data_de_chegada' => '2026-12-24',
            'fim_da_viagem' => '2026-12-31',
            'confidence' => 'high',
            'evidence' => 'Áudio informa chegada 24/12 e volta 31/12',
            'interests' => %w[Trancoso trancoso Casal]
          },
          provider_id: 'prov-1',
          model: 'gemini-2.5-flash',
          usage: { input_tokens: 120, output_tokens: 45 }
        }
      end

      result = described_class.new(conversation: conversation, client: ai_client).call

      expect(captured_args[:schema]).to eq(Psr::TravelDates::ExtractionSchema)
      expect(captured_args).not_to have_key(:temperature)
      prompt_content = captured_args[:messages].first[:content]
      expect(prompt_content).to include('[Voice Message] Chegamos 24/12 e vamos embora 31/12, queremos Trancoso')
      expect(prompt_content).to include('-03:00')
      expect(prompt_content).to include('data_de_chegada: 2026-12-20')
      expect(result).to include(
        data_de_chegada: '2026-12-24',
        fim_da_viagem: '2026-12-31',
        confidence: 'high',
        evidence: 'Áudio informa chegada 24/12 e volta 31/12',
        interests: %w[Trancoso Casal]
      )
    end

    it 'uses expanded message windows and omits maxItems from ExtractionSchema for strict-mode compatibility' do
      schema = Psr::TravelDates::ExtractionSchema.new.to_json_schema
      interests_schema = schema.dig('properties', 'interests')

      expect(described_class::DEFAULT_LIMIT).to eq(300)
      expect(described_class::AUTO_LIMIT).to eq(12)
      expect(described_class::MAX_CHARS).to eq(48_000)
      expect(interests_schema).not_to have_key('maxItems')
      expect(interests_schema['description']).to match(/at most 10/i)
    end

    it 'reads full history with preserve_head on default manual extraction and keeps compact reads for AUTO_LIMIT' do
      allow(Psr::Ai::MessageContent).to receive(:transcript_entries).and_return([])

      described_class.new(conversation: conversation, client: ai_client).call
      described_class.new(conversation: conversation, limit: described_class::AUTO_LIMIT, client: ai_client).call

      expect(Psr::Ai::MessageContent).to have_received(:transcript_entries).with(
        conversation,
        hash_including(limit: 300, max_chars: 48_000, preserve_head: true)
      )
      expect(Psr::Ai::MessageContent).to have_received(:transcript_entries).with(
        conversation,
        hash_including(limit: 12, max_chars: 48_000, preserve_head: false)
      )
    end

    it 'parses JSON string fallback payloads and drops incoherent ranges cleanly' do
      create(:message, account: account, inbox: inbox, conversation: conversation, sender: contact,
                       message_type: :incoming, content: 'Chego dia 31/12 e volto dia 24/12')

      json_payload = {
        data_de_chegada: '2026-12-31',
        fim_da_viagem: '2026-12-24',
        confidence: 'high',
        evidence: 'Datas invertidas',
        interests: ['Lancha']
      }.to_json

      allow(ai_client).to receive(:chat).and_return(
        content: json_payload,
        provider_id: 'prov-1',
        model: 'gpt-6-luna',
        usage: {}
      )

      result = described_class.new(conversation: conversation, client: ai_client).call

      expect(result[:data_de_chegada]).to be_nil
      expect(result[:fim_da_viagem]).to be_nil
      expect(result[:confidence]).to eq('low')
      expect(result[:interests]).to eq(['Lancha'])
    end
  end
end
