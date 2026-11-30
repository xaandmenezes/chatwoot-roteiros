require 'rails_helper'

RSpec.describe Psr::AccountResolver do
  describe '.resolve!' do
    it 'resolves the account given explicitly' do
      account = create(:account)

      expect(described_class.resolve!(account.id)).to eq(account)
      expect(described_class.resolve!(account.id.to_s)).to eq(account)
    end

    it 'resolves the single account when no id is given' do
      account = create(:account)
      allow(Account).to receive(:count).and_return(1)
      allow(Account).to receive(:first).and_return(account)

      expect(described_class.resolve!(nil)).to eq(account)
      expect(described_class.resolve!('')).to eq(account)
    end

    it 'raises when no id is given and several accounts exist' do
      allow(Account).to receive(:count).and_return(2)

      expect { described_class.resolve!(nil) }.to raise_error(ArgumentError, /existem 2 contas/)
    end

    it 'raises when no id is given and no account exists' do
      allow(Account).to receive(:count).and_return(0)

      expect { described_class.resolve!(nil) }.to raise_error(ArgumentError, /existem 0 contas/)
    end
  end
end
