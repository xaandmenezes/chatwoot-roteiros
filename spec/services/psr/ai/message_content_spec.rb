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
  end
end
