require 'rails_helper'

RSpec.describe Psr::Ai::MessageContent do
  let(:account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).inbox }
  let(:contact) { create(:contact, account: account) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, contact: contact) }

  describe '.text_for and Message#content_for_llm' do
    it 'prefers completed Ryze local Whisper transcriptions for audio attachments' do
      message = create(:message, account: account, inbox: inbox, conversation: conversation, sender: contact, content: nil)
      attachment = message.attachments.create!(account: account, file_type: :audio, meta: { 'transcribed_text' => 'Fallback meta' })
      Ryze::AudioTranscription.create!(attachment: attachment, status: :completed, text: 'Chegamos dia 24 de dezembro em Porto Seguro')

      expect(described_class.text_for(message.reload)).to eq('[Voice Message] Chegamos dia 24 de dezembro em Porto Seguro')
      expect(message.content_for_llm).to eq('[Voice Message] Chegamos dia 24 de dezembro em Porto Seguro')
    end

    it 'falls back to attachment meta transcription when Ryze transcription is pending or absent' do
      message = create(:message, account: account, inbox: inbox, conversation: conversation, sender: contact, content: nil)
      attachment = message.attachments.create!(account: account, file_type: :audio, meta: { 'transcribed_text' => 'OpenAI transcript' })
      Ryze::AudioTranscription.create!(attachment: attachment, status: :pending)

      expect(described_class.text_for(message.reload)).to eq('[Voice Message] OpenAI transcript')
    end

    it 'returns placeholder when attachment has no transcription and preserves regular text' do
      audio_only = create(:message, account: account, inbox: inbox, conversation: conversation, sender: contact, content: nil)
      audio_only.attachments.create!(account: account, file_type: :audio)
      text_msg = create(:message, account: account, inbox: inbox, conversation: conversation, sender: contact, content: 'Quero passeio para Trancoso')

      expect(described_class.text_for(audio_only.reload)).to eq('[Attachment]')
      expect(described_class.text_for(text_msg)).to eq('Quero passeio para Trancoso')
    end
  end

  describe '.transcript_entries' do
    it 'returns chronological entries with Bahia timestamps, Whisper audio text, and skips private notes by default' do
      create(:message, account: account, inbox: inbox, conversation: conversation, sender: contact,
                       message_type: :incoming, content: 'Oi, quero orçamento', created_at: Time.utc(2026, 12, 10, 15, 0, 0))
      audio_msg = create(:message, account: account, inbox: inbox, conversation: conversation, sender: contact,
                                   message_type: :incoming, content: nil, created_at: Time.utc(2026, 12, 10, 15, 1, 0))
      attachment = audio_msg.attachments.create!(account: account, file_type: :audio)
      Ryze::AudioTranscription.create!(attachment: attachment, status: :completed, text: 'Chego dia 24 e volto dia 31')
      create(:message, account: account, inbox: inbox, conversation: conversation, sender: agent,
                       message_type: :outgoing, private: true, content: 'Nota interna', created_at: Time.utc(2026, 12, 10, 15, 2, 0))
      create(:message, account: account, inbox: inbox, conversation: conversation, sender: agent,
                       message_type: :outgoing, content: 'Perfeito, vou montar!', created_at: Time.utc(2026, 12, 10, 15, 3, 0))

      entries = described_class.transcript_entries(conversation)

      expect(entries.size).to eq(3)
      expect(entries.pluck(:role)).to eq(%w[user user assistant])
      expect(entries[1][:content]).to eq('[Voice Message] Chego dia 24 e volto dia 31')
      expect(entries.first[:created_at]).to include('-03:00')
    end

    it 'returns all chronological messages without a gap marker when preserve_head fits within limits' do
      6.times do |idx|
        create(:message, account: account, inbox: inbox, conversation: conversation, sender: contact,
                         message_type: :incoming, content: "Mensagem #{idx + 1}")
      end

      entries = described_class.transcript_entries(conversation, limit: 10, max_chars: 1_000, preserve_head: true, head_limit: 2)

      expect(entries.pluck(:content)).to eq((1..6).map { |idx| "Mensagem #{idx}" })
    end

    it 'preserves head and tail with a gap marker when preserve_head exceeds the message limit' do
      10.times do |idx|
        create(:message, account: account, inbox: inbox, conversation: conversation, sender: contact,
                         message_type: :incoming, content: "Msg #{idx + 1}")
      end

      entries = described_class.transcript_entries(
        conversation,
        limit: 4,
        max_chars: 1_000,
        preserve_head: true,
        head_limit: 2,
        head_max_chars: 500
      )

      expected = [
        'Msg 1',
        'Msg 2',
        Psr::Ai::TranscriptWindow::GAP_MARKER_CONTENT,
        'Msg 7',
        'Msg 8',
        'Msg 9',
        'Msg 10'
      ]
      expect(entries.pluck(:content)).to eq(expected)
    end

    it 'preserves head and tail with a gap marker when preserve_head exceeds the character budget' do
      8.times do |idx|
        create(:message, account: account, inbox: inbox, conversation: conversation, sender: contact,
                         message_type: :incoming, content: "Bloco #{idx + 1}: #{'x' * 50}")
      end

      entries = described_class.transcript_entries(
        conversation,
        limit: 20,
        max_chars: 250,
        preserve_head: true,
        head_limit: 2,
        head_max_chars: 130
      )

      expect(entries.first[:content]).to start_with('Bloco 1:')
      expect(entries.second[:content]).to start_with('Bloco 2:')
      expect(entries.pluck(:content)).to include(Psr::Ai::TranscriptWindow::GAP_MARKER_CONTENT)
      expect(entries.last[:content]).to start_with('Bloco 8:')
    end

    it 'omits the gap marker when head and tail overlap with zero missing messages' do
      5.times do |idx|
        create(:message, account: account, inbox: inbox, conversation: conversation, sender: contact,
                         message_type: :incoming, content: "Item #{idx + 1}")
      end

      entries = described_class.transcript_entries(
        conversation,
        limit: 4,
        max_chars: 1_000,
        preserve_head: true,
        head_limit: 2,
        head_max_chars: 500
      )

      expect(entries.pluck(:content)).to eq(['Item 1', 'Item 2', 'Item 3', 'Item 4', 'Item 5'])
    end

    it 'orders retroactive historical messages with higher ids chronologically before live messages' do
      live_first = create(:message, account: account, inbox: inbox, conversation: conversation, sender: contact,
                                    message_type: :incoming, content: 'Live 1', created_at: Time.utc(2026, 12, 14, 15, 0, 0))
      live_second = create(:message, account: account, inbox: inbox, conversation: conversation, sender: agent,
                                     message_type: :outgoing, content: 'Live 2', created_at: Time.utc(2026, 12, 14, 15, 5, 0))
      historical_oldest = create(:message, account: account, inbox: inbox, conversation: conversation, sender: contact,
                                           message_type: :incoming, content: 'Hist 1', created_at: Time.utc(2026, 12, 10, 10, 0, 0),
                                           historical_import: true, additional_attributes: { 'ryze_historical_sync' => true })
      historical_mid = create(:message, account: account, inbox: inbox, conversation: conversation, sender: contact,
                                        message_type: :incoming, content: 'Hist 2', created_at: Time.utc(2026, 12, 11, 10, 0, 0),
                                        historical_import: true, additional_attributes: { 'ryze_historical_sync' => true })

      expect(historical_oldest.id).to be > live_second.id

      default_entries = described_class.transcript_entries(conversation, limit: 10)
      expect(default_entries.pluck(:id)).to eq([historical_oldest.id, historical_mid.id, live_first.id, live_second.id])

      windowed_entries = described_class.transcript_entries(
        conversation,
        limit: 2,
        max_chars: 1_000,
        preserve_head: true,
        head_limit: 1,
        head_max_chars: 500
      )
      expect(windowed_entries.pluck(:content)).to eq([
                                                       'Hist 1',
                                                       Psr::Ai::TranscriptWindow::GAP_MARKER_CONTENT,
                                                       'Live 1',
                                                       'Live 2'
                                                     ])
    end
  end
end
