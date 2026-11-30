require 'rails_helper'

describe ContactMergeAction do
  subject(:contact_merge) { described_class.new(account: account, base_contact: base_contact, mergee_contact: mergee_contact).perform }

  let!(:account) { create(:account) }
  let!(:base_contact) do
    create(:contact, identifier: 'base_contact', email: 'old@old.com', phone_number: '', custom_attributes: { val_test: 'old', val_empty_old: '' },
                     account: account)
  end
  let!(:mergee_contact) do
    create(:contact, identifier: '', email: 'new@new.com', phone_number: '+12212345',
                     custom_attributes: { val_test: 'new', val_new: 'new', val_empty_new: '' }, account: account)
  end

  before do
    2.times.each do
      create(:conversation, contact: base_contact)
      create(:conversation, contact: mergee_contact)
      create(:message, sender: mergee_contact)
      create(:note, contact: mergee_contact, account: mergee_contact.account)
    end
  end

  describe '#perform' do
    it 'deletes mergee_contact' do
      contact_merge
      expect { mergee_contact.reload }.to raise_error(ActiveRecord::RecordNotFound)
    end

    it 'copies information from mergee contact to base contact' do
      contact_merge
      base_contact.reload
      expect(base_contact.identifier).to eq('base_contact')
      expect(base_contact.email).to eq('old@old.com')
      expect(base_contact.phone_number).to eq('+12212345')
      expect(base_contact.custom_attributes['val_test']).to eq('old')
      expect(base_contact.custom_attributes['val_new']).to eq('new')
      expect(base_contact.custom_attributes['val_empty_old']).to be_nil
      expect(base_contact.custom_attributes['val_empty_new']).to be_nil
    end

    context 'when base_contact has blank custom or additional attributes' do
      let!(:base_contact) do
        create(
          :contact,
          account: account,
          additional_attributes: { city: '', social_profiles: { twitter: '' }, opted_in: false },
          custom_attributes: { lead_origin_channel: '', val_bool: false }
        )
      end
      let(:mergee_contact) do
        create(
          :contact,
          account: account,
          additional_attributes: { city: 'Sao Paulo', social_profiles: { twitter: 'psr' } },
          custom_attributes: { lead_origin_channel: 'meta_ads', lead_ad_id: 'ad-123' }
        )
      end

      it 'does not clobber non-blank mergee values and preserves boolean false' do
        contact_merge
        base_contact.reload

        expect(base_contact.additional_attributes['city']).to eq('Sao Paulo')
        expect(base_contact.additional_attributes.dig('social_profiles', 'twitter')).to eq('psr')
        expect(base_contact.additional_attributes['opted_in']).to be(false)
        expect(base_contact.custom_attributes['val_bool']).to be(false)
        expect(base_contact.custom_attributes['lead_origin_channel']).to eq('meta_ads')
        expect(base_contact.custom_attributes['lead_ad_id']).to eq('ad-123')
      end
    end

    context 'when inheriting first-touch lead attribution' do
      context 'when base_contact has no lead_origin_channel' do
        let!(:base_contact) do
          create(:contact, account: account, custom_attributes: { note: 'existing' })
        end
        let(:mergee_contact) do
          create(
            :contact,
            account: account,
            custom_attributes: {
              lead_origin_channel: 'lp_utm',
              lead_utm_source: 'google',
              lead_utm_campaign: 'verao'
            }
          )
        end

        it 'inherits all lead_* keys from mergee_contact while keeping base non-lead attributes' do
          contact_merge
          base_contact.reload

          expect(base_contact.custom_attributes['note']).to eq('existing')
          expect(base_contact.custom_attributes['lead_origin_channel']).to eq('lp_utm')
          expect(base_contact.custom_attributes['lead_utm_source']).to eq('google')
          expect(base_contact.custom_attributes['lead_utm_campaign']).to eq('verao')
        end
      end

      context 'when both contacts have lead_origin_channel' do
        let!(:base_contact) do
          create(
            :contact,
            account: account,
            custom_attributes: {
              lead_origin_channel: 'meta_ads',
              lead_ad_id: 'base-ad',
              shared_attr: 'base'
            }
          )
        end
        let(:mergee_contact) do
          create(
            :contact,
            account: account,
            custom_attributes: {
              lead_origin_channel: 'lp_utm',
              lead_ad_id: 'mergee-ad',
              lead_origin_source: 'google',
              lead_score: 90,
              mergee_only_attr: 'kept'
            }
          )
        end

        it 'keeps base_contact first-touch attribution keys while preserving non-attribution lead_* keys' do
          contact_merge
          base_contact.reload

          expect(base_contact.custom_attributes['lead_origin_channel']).to eq('meta_ads')
          expect(base_contact.custom_attributes['lead_ad_id']).to eq('base-ad')
          expect(base_contact.custom_attributes).not_to have_key('lead_origin_source')
          expect(base_contact.custom_attributes['lead_score']).to eq(90)
          expect(base_contact.custom_attributes['shared_attr']).to eq('base')
          expect(base_contact.custom_attributes['mergee_only_attr']).to eq('kept')
        end

        it 'reloads base_contact before merging so concurrent first-touch updates are not overwritten' do
          stale_base = Contact.find(base_contact.id)
          base_contact.update!(custom_attributes: base_contact.custom_attributes.merge('lead_origin_campaign' => 'Nova Regra'))

          described_class.new(account: account, base_contact: stale_base, mergee_contact: mergee_contact).perform

          expect(base_contact.reload.custom_attributes['lead_origin_campaign']).to eq('Nova Regra')
        end
      end
    end

    context 'when mergee_contact has labels' do
      before do
        base_contact.add_labels(%w[vip existing_label])
        mergee_contact.add_labels(%w[vip lead_meta_ads])
      end

      it 'preserves mergee_contact labels alongside base_contact labels' do
        contact_merge
        expect(base_contact.reload.label_list).to match_array(%w[vip existing_label lead_meta_ads])
      end
    end

    context 'when base contact and merge contact are same' do
      it 'does not delete contact' do
        mergee_contact = base_contact
        contact_merge
        expect(mergee_contact.reload).not_to be_nil
      end
    end

    context 'when mergee contact has conversations' do
      it 'moves the conversations to base contact' do
        contact_merge
        expect(base_contact.conversations.count).to be 4
      end
    end

    context 'when mergee contact has contact inboxes' do
      it 'moves the contact inboxes to base contact' do
        contact_merge
        expect(base_contact.contact_inboxes.count).to be 4
      end
    end

    context 'when mergee contact has messages' do
      it 'moves the messages to base contact' do
        contact_merge
        expect(base_contact.messages.count).to be 2
      end
    end

    context 'when mergee contact has notes' do
      it 'moves the notes to base contact' do
        expect(base_contact.notes.count).to be 0
        expect(mergee_contact.notes.count).to be 2

        contact_merge

        expect(base_contact.reload.notes.count).to be 2
      end
    end

    context 'when mergee contact has a higher contact type' do
      let(:mergee_contact) { create(:contact, account: account, email: 'new@new.com', contact_type: :customer) }

      it 'keeps the higher contact type on base contact' do
        contact_merge
        expect(base_contact.reload).to be_customer
      end
    end

    context 'when contacts belong to a different account' do
      it 'throws an exception' do
        new_account = create(:account)
        expect do
          described_class.new(account: new_account, base_contact: base_contact,
                              mergee_contact: mergee_contact).perform
        end.to raise_error('contact does not belong to the account')
      end
    end
  end
end
