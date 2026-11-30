require 'rails_helper'
require 'rake'

RSpec.describe Rake::Task do
  let(:account) { create(:account) }
  let(:other_account) { create(:account) }
  let(:conversation) { create(:conversation, account: account) }

  def run_task(account_id: nil)
    task = described_class['psr:attribution_rename_origin_labels']
    task.reenable
    with_modified_env(ACCOUNT_ID: account_id&.to_s) { task.invoke(account_id&.to_s) }
  end

  def tag_conversation(title, target_account = account)
    target_conversation = target_account == account ? conversation : create(:conversation, account: target_account)
    target_conversation.update!(label_list: [title])
    target_conversation
  end

  before do
    allow(Labels::UpdateJob).to receive(:perform_later)
  end

  context 'when the replacement label does not exist in the account' do
    it 'renames the legacy label and keeps the tagged history' do
      create(:label, account: account, title: 'origem-meta-ads')
      tag_conversation('origem-meta-ads')

      run_task(account_id: account.id)

      expect(account.labels.pluck(:title)).to contain_exactly('meta-ads')
      expect(conversation.reload.label_list).to eq(['meta-ads'])
    end

    it 'renames both legacy titles in a single run' do
      create(:label, account: account, title: 'origem-meta-ads')
      create(:label, account: account, title: 'origem-link-rastreado')
      tag_conversation('origem-link-rastreado')

      run_task(account_id: account.id)

      expect(account.labels.pluck(:title)).to contain_exactly('meta-ads', 'link-rastreado')
      expect(conversation.reload.label_list).to eq(['link-rastreado'])
    end
  end

  context 'when both legacy and replacement labels already exist in the account' do
    it 'moves the tagged records to the replacement label and removes the empty legacy label' do
      create(:label, account: account, title: 'origem-meta-ads')
      create(:label, account: account, title: 'meta-ads')
      tag_conversation('origem-meta-ads')

      run_task(account_id: account.id)

      expect(account.labels.pluck(:title)).to contain_exactly('meta-ads')
      expect(conversation.reload.label_list).to eq(['meta-ads'])
    end

    it 'does not duplicate the label on a record that already carries both titles' do
      create(:label, account: account, title: 'origem-meta-ads')
      create(:label, account: account, title: 'meta-ads')
      conversation.update!(label_list: %w[origem-meta-ads meta-ads])

      run_task(account_id: account.id)

      expect(conversation.reload.label_list).to eq(['meta-ads'])
    end
  end

  context 'when the task runs more than once' do
    it 'is idempotent for the rename path' do
      create(:label, account: account, title: 'origem-meta-ads')
      tag_conversation('origem-meta-ads')

      run_task(account_id: account.id)
      run_task(account_id: account.id)

      expect(account.labels.pluck(:title)).to contain_exactly('meta-ads')
      expect(conversation.reload.label_list).to eq(['meta-ads'])
    end

    it 'is idempotent for the merge path' do
      create(:label, account: account, title: 'origem-meta-ads')
      create(:label, account: account, title: 'meta-ads')
      tag_conversation('origem-meta-ads')

      run_task(account_id: account.id)
      run_task(account_id: account.id)

      expect(account.labels.pluck(:title)).to contain_exactly('meta-ads')
      expect(conversation.reload.label_list).to eq(['meta-ads'])
    end
  end

  it 'does not touch labels of another account' do
    create(:label, account: account, title: 'origem-meta-ads')
    other_label = create(:label, account: other_account, title: 'origem-meta-ads')
    other_conversation = tag_conversation('origem-meta-ads', other_account)

    run_task(account_id: account.id)

    expect(account.labels.pluck(:title)).to contain_exactly('meta-ads')
    expect(other_label.reload.title).to eq('origem-meta-ads')
    expect(other_conversation.reload.label_list).to eq(['origem-meta-ads'])
  end

  it 'fails with a clear message when the account cannot be inferred' do
    create_list(:account, 2)

    expect { run_task }.to raise_error(ArgumentError, /Informe a conta explicitamente/)
  end

  it 'uses the only account in the installation when no account is given' do
    Account.delete_all
    account.update!(name: 'PSR')
    create(:label, account: account, title: 'origem-link-rastreado')

    run_task

    expect(account.labels.pluck(:title)).to contain_exactly('link-rastreado')
  end
end
