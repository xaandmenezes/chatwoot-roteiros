require 'rails_helper'

RSpec.describe CatalogDelivery do
  let(:catalog) { create(:catalog) }
  let(:conversation) { create(:conversation) }

  def delivery_attributes(attempt_key: 'attempt-1')
    {
      catalog: catalog,
      conversation: conversation,
      attempt_key: attempt_key,
      file_version: catalog.file_version
    }
  end

  it 'rejects a repeated attempt through the model' do
    described_class.create!(delivery_attributes)

    duplicate = described_class.new(delivery_attributes)

    expect(duplicate).not_to be_valid
    expect(duplicate.errors[:attempt_key]).to be_present
  end

  it 'enforces one attempt per conversation in the database' do
    described_class.create!(delivery_attributes)
    duplicate = described_class.new(delivery_attributes)

    expect do
      described_class.transaction(requires_new: true) { duplicate.save!(validate: false) }
    end.to raise_error(ActiveRecord::RecordNotUnique)
  end

  it 'allows the same attempt key in another conversation' do
    described_class.create!(delivery_attributes)
    other_delivery = described_class.new(delivery_attributes.merge(conversation: create(:conversation)))

    expect(other_delivery).to be_valid
  end
end
