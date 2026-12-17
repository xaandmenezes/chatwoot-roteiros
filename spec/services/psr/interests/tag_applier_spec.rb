require 'rails_helper'

RSpec.describe Psr::Interests::TagApplier do
  let(:account) { create(:account) }
  let(:inbox) { create(:inbox, account: account) }
  let(:contact) { create(:contact, account: account) }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, contact: contact) }

  it 'applies standardized tour interest labels to both conversation and contact even without travel dates' do
    result = described_class.new(conversation).apply(['Trancoso', 'Recife de Fora'], source: 'ai')

    expect(result[:applied]).to contain_exactly('interesse-trancoso', 'interesse-recife-de-fora')
    expect(conversation.reload.label_list).to include('interesse-trancoso', 'interesse-recife-de-fora')
    expect(contact.reload.label_list).to include('interesse-trancoso', 'interesse-recife-de-fora')
    expect(contact.additional_attributes.dig('psr_tour_interests', 'tags')).to contain_exactly('interesse-trancoso', 'interesse-recife-de-fora')
  end

  it 'preserves non-interest labels when replacing tour interests manually' do
    conversation.update_labels(['vip', 'interesse-trancoso'])
    contact.update_labels(['vip', 'interesse-trancoso'])

    described_class.new(conversation).apply(['interesse-caraiva'], replace: true, source: 'manual')

    expect(conversation.reload.label_list).to contain_exactly('vip', 'interesse-caraiva')
    expect(contact.reload.label_list).to contain_exactly('vip', 'interesse-caraiva')
  end
end
