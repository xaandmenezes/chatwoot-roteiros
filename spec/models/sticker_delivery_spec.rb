require 'rails_helper'

RSpec.describe StickerDelivery do
  let(:account) { create(:account) }
  let(:sticker) { create(:sticker, account: account) }
  let(:conversation) { create(:conversation, account: account) }

  def delivery_attributes(attempt_key: 'attempt-1')
    {
      account: account,
      sticker: sticker,
      conversation: conversation,
      attempt_key: attempt_key,
      file_version: sticker.file_version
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
    other_conversation = create(:conversation, account: account)
    other_delivery = described_class.new(delivery_attributes.merge(conversation: other_conversation))

    expect(other_delivery).to be_valid
  end

  it 'validates attempt_key and file_version presence and length' do
    invalid = described_class.new(
      delivery_attributes(attempt_key: 'a' * (described_class::MAX_ATTEMPT_KEY_LENGTH + 1)).merge(file_version: '')
    )

    expect(invalid).not_to be_valid
    expect(invalid.errors[:attempt_key]).to be_present
    expect(invalid.errors[:file_version]).to be_present
  end
end
