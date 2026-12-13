require 'rails_helper'

RSpec.describe Contacts::PiiRedactor do
  describe '.safe_name' do
    it 'replaces phone-like contact names with a safe fallback ID' do
      expect(described_class.safe_name('+55 71 99999-1234', contact_id: 42, phone_number: '+5571999991234')).to eq('Contato #42')
      expect(described_class.safe_name('5571999991234@s.whatsapp.net', contact_id: 42)).to eq('Contato #42')
    end

    it 'preserves normal human names' do
      expect(described_class.safe_name('Maria Silva', contact_id: 42, phone_number: '+5571999991234')).to eq('Maria Silva')
    end
  end

  describe '.redact_identifier' do
    it 'preserves WhatsApp group identifiers and hides individual phone JIDs' do
      expect(described_class.redact_identifier('120363012345678901@g.us')).to eq('120363012345678901@g.us')
      expect(described_class.redact_identifier('5571999991234@s.whatsapp.net')).to be_nil
      expect(described_class.redact_identifier('+5571999991234')).to be_nil
    end
  end

  describe '.redact_event_payload' do
    let(:conversation_payload) do
      {
        id: 10,
        channel: 'Channel::Whatsapp',
        contact_inbox: { source_id: '5571999991234' },
        meta: {
          sender: {
            id: 42,
            name: '+5571999991234',
            phone_number: '+5571999991234',
            identifier: '5571999991234@s.whatsapp.net',
            additional_attributes: { city: 'Salvador', whatsapp_number: '5571999991234' }
          }
        },
        messages: [
          {
            id: 99,
            sender_type: 'Contact',
            sender: { id: 42, type: 'contact', name: 'Maria', phone_number: '+5571999991234' },
            conversation: { contact_inbox: { source_id: '5571999991234' } }
          }
        ]
      }
    end

    it 'redacts sender phone, identifier, name, and attributes on conversation events' do
      redacted = described_class.redact_event_payload('conversation.updated', conversation_payload)

      expect(redacted.dig(:meta, :sender, :phone_number)).to be_nil
      expect(redacted.dig(:meta, :sender, :phone_hidden)).to be(true)
      expect(redacted.dig(:meta, :sender, :identifier)).to be_nil
      expect(redacted.dig(:meta, :sender, :name)).to eq('Contato #42')
      expect(redacted.dig(:meta, :sender, :additional_attributes)).to eq({ city: 'Salvador' })
    end

    it 'redacts contact_inbox source_id and nested message sender on conversation events' do
      redacted = described_class.redact_event_payload('conversation.updated', conversation_payload)

      expect(redacted.dig(:contact_inbox, :source_id)).to be_nil
      expect(redacted[:messages].first.dig(:sender, :phone_number)).to be_nil
      expect(redacted[:messages].first.dig(:conversation, :contact_inbox, :source_id)).to be_nil
    end
  end

  describe '.redact_viari_payload' do
    it 'removes customer phone fields and scrubs phone from textoWhatsapp while preserving partner phone' do
      payload = {
        'ok' => true,
        'data' => {
          'cliente' => { 'id' => 'cli-1', 'nome' => 'Ana', 'telefone' => '+5571999991234' },
          'parceiro' => { 'id' => 'par-1', 'nome' => 'Receptivo', 'telefone' => '7133334444' },
          'textoWhatsapp' => 'Proposta para Ana (+55 71 99999-1234) - Valor R$ 200'
        }
      }

      redacted = described_class.redact_viari_payload(payload, contact_phone: '+5571999991234')

      expect(redacted.dig('data', 'cliente', 'telefone')).to be_nil
      expect(redacted.dig('data', 'cliente', 'id')).to eq('cli-1')
      expect(redacted.dig('data', 'parceiro', 'telefone')).to eq('7133334444')
      expect(redacted.dig('data', 'textoWhatsapp')).not_to include('99999')
    end
  end
end
