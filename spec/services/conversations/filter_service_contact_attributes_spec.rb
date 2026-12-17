require 'rails_helper'

RSpec.describe Conversations::FilterService do
  let(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:inbox) { create(:inbox, account: account) }

  before do
    create(
      :custom_attribute_definition,
      account: account,
      attribute_model: :contact_attribute,
      attribute_display_type: :date,
      attribute_key: 'data_de_chegada',
      attribute_display_name: 'Data de Chegada'
    )
  end

  it 'filters across both open and resolved conversations by contact travel date and labels' do
    matching_contact = create(:contact, account: account, custom_attributes: { 'data_de_chegada' => '2026-12-20T12:00:00.000Z' })
    other_contact = create(:contact, account: account, custom_attributes: { 'data_de_chegada' => '2027-02-10T12:00:00.000Z' })

    resolved_match = create(:conversation, account: account, inbox: inbox, contact: matching_contact, status: :resolved)
    resolved_match.update_labels(['interesse-trancoso'])

    open_other = create(:conversation, account: account, inbox: inbox, contact: other_contact, status: :open)
    open_other.update_labels(['interesse-trancoso'])

    params = {
      payload: [
        {
          attribute_key: 'status',
          filter_operator: 'equal_to',
          values: ['all'],
          query_operator: 'and'
        },
        {
          attribute_key: 'data_de_chegada',
          custom_attribute_type: 'contact_attribute',
          filter_operator: 'is_less_than',
          values: ['2027-01-01'],
          query_operator: 'and'
        },
        {
          attribute_key: 'labels',
          filter_operator: 'equal_to',
          values: ['interesse-trancoso']
        }
      ].map(&:with_indifferent_access)
    }

    result = described_class.new(params, admin, account).perform
    expect(result[:conversations].map(&:id)).to eq([resolved_match.id])
  end
end
