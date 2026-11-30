require 'rails_helper'

RSpec.describe Psr::AttributionOriginLabelRenamer do
  let(:account) { create(:account) }
  let(:renamer) { described_class.new(account) }

  def create_labels!(titles)
    titles.each { |title| create(:label, account: account, title: title) }
  end

  def tag_contact!(contact, titles)
    contact.label_list.add(*titles)
    contact.save!
    contact.reload
  end

  describe '#perform' do
    context 'when a record already carries the replacement title' do
      it 'migrates the legacy title away without raising on the duplicate' do
        create_labels!(%w[origem-meta-ads meta-ads origem-link-rastreado])
        contact = create(:contact, account: account)
        create(:conversation, account: account, contact: contact)
        tag_contact!(contact, %w[origem-meta-ads meta-ads])

        renamed = renamer.perform

        expect(contact.reload.label_list).to contain_exactly('meta-ads')
        expect(renamed).to contain_exactly(
          { legacy: 'origem-meta-ads', replacement: 'meta-ads' },
          { legacy: 'origem-link-rastreado', replacement: 'link-rastreado' }
        )
      end
    end

    context 'when a listener tags the record between the check and the save' do
      it 'reloads, sees the migrated state and keeps the replacement title once' do
        create_labels!(%w[origem-meta-ads origem-link-rastreado])
        contact = create(:contact, account: account)
        tag_contact!(contact, %w[origem-meta-ads])
        tag_contact!(contact, %w[origem-link-rastreado])

        race_done = false
        allow(contact).to receive(:save!).and_wrap_original do |save, *_args|
          unless race_done
            race_done = true
            # Simulate the attribution listener winning the race: on its own fresh
            # record instance it persists the migrated state, and the renamer's
            # save collides with a uniqueness error right after.
            fresh = Contact.find(contact.id)
            fresh.label_list.remove('origem-meta-ads')
            fresh.label_list.add('meta-ads')
            fresh.save!
            raise ActiveRecord::RecordInvalid, 'Tag has already been taken'
          end
          save.call
        end

        expect { renamer.perform }.not_to raise_error
        expect(contact.reload.label_list).to include('meta-ads', 'link-rastreado')
        expect(contact.label_list).not_to include('origem-meta-ads', 'origem-link-rastreado')
      end
    end

    it 'is idempotent on a second run and reports nothing to rename' do
      create_labels!(%w[origem-meta-ads origem-link-rastreado])
      contact = create(:contact, account: account)
      create(:conversation, account: account, contact: contact)
      tag_contact!(contact, %w[origem-meta-ads origem-link-rastreado])

      expect(renamer.perform).to contain_exactly(
        { legacy: 'origem-meta-ads', replacement: 'meta-ads' },
        { legacy: 'origem-link-rastreado', replacement: 'link-rastreado' }
      )
      expect(renamer.perform).to be_empty
      expect(contact.reload.label_list).to contain_exactly('meta-ads', 'link-rastreado')
    end

    it 'renames through both paths: create-replacement first, then rename-in-place' do
      create_labels!(%w[origem-meta-ads origem-link-rastreado])
      contact_meta = create(:contact, account: account)
      contact_link = create(:contact, account: account)
      tag_contact!(contact_meta, %w[origem-meta-ads])
      tag_contact!(contact_link, %w[origem-link-rastreado])

      renamer.perform

      meta_label = account.labels.find_by(title: 'meta-ads')
      expect(meta_label).to be_present
      # Pair 1 goes through merge (replacement created by attribution runtime),
      # pair 2 through rename — both leave no legacy label behind.
      expect(account.labels.where(title: %w[origem-meta-ads origem-link-rastreado])).to be_empty
      expect(contact_meta.reload.label_list).to contain_exactly('meta-ads')
      expect(contact_link.reload.label_list).to contain_exactly('link-rastreado')
    end
  end
end
