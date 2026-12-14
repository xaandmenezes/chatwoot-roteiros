require 'rails_helper'

RSpec.describe UmblerImport::PhoneMatcher do
  let(:account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).reload.inbox }

  describe '.primary_source_id' do
    it 'returns pure digits without a WhatsApp JID suffix' do
      expect(described_class.primary_source_id('+5567999994559')).to eq('5567999994559')
      expect(described_class.primary_source_id('55 (67) 99999-4559')).to eq('5567999994559')
    end

    it 'raises ArgumentError for invalid numbers' do
      expect { described_class.primary_source_id('invalid') }.to raise_error(ArgumentError, /Invalid E.164/)
    end
  end

  describe '.source_id_candidates' do
    it 'includes pure digits, E.164 with plus, and @s.whatsapp.net for Brazilian variants' do
      expect(described_class.source_id_candidates('+5573999112233')).to contain_exactly(
        '5573999112233',
        '+5573999112233',
        '5573999112233@s.whatsapp.net',
        '557399112233',
        '+557399112233',
        '557399112233@s.whatsapp.net'
      )
    end
  end

  describe '.existing_contacts' do
    it 'matches contacts by pure-digit, E.164, or JID identifier across Brazilian variants' do
      digits_contact = create(:contact, account: account, phone_number: nil, identifier: '557399112233')
      plus_contact = create(:contact, account: account, phone_number: nil, identifier: '+5573999112233')
      jid_contact = create(:contact, account: account, phone_number: nil, identifier: '5573999112233@s.whatsapp.net')

      expect(described_class.existing_contacts(account, '+5573999112233'))
        .to contain_exactly(digits_contact, plus_contact, jid_contact)
    end

    it 'matches contacts by pure-digit, E.164, or JID contact_inbox source_id across Brazilian variants' do
      digits_contact = create(:contact, account: account, phone_number: nil, identifier: nil)
      plus_contact = create(:contact, account: account, phone_number: nil, identifier: nil)
      jid_contact = create(:contact, account: account, phone_number: nil, identifier: nil)

      create(:contact_inbox, contact: digits_contact, inbox: inbox, source_id: '557399112233')
      create(:contact_inbox, contact: plus_contact, inbox: inbox, source_id: '+5573999112233')
      create(:contact_inbox, contact: jid_contact, inbox: inbox, source_id: '5573999112233@s.whatsapp.net')

      expect(described_class.existing_contacts(account, '+5573999112233', inbox: inbox))
        .to contain_exactly(digits_contact, plus_contact, jid_contact)
    end
  end

  describe '.resolve_existing_contact' do
    it 'prefers the contact with an open non-group conversation in the target inbox over duplicate variants' do
      orphan = create(:contact, account: account, phone_number: '+557399112233')
      live_contact = create(:contact, account: account, phone_number: '+5573999112233', identifier: '5573999112233')
      ci = create(:contact_inbox, contact: live_contact, inbox: inbox, source_id: '5573999112233')
      create(:conversation, account: account, inbox: inbox, contact: live_contact, contact_inbox: ci, status: :open)

      expect(described_class.resolve_existing_contact(account, '+557399112233', inbox: inbox)).to eq(live_contact)
      expect(orphan.id).to be < live_contact.id
    end
  end
end
