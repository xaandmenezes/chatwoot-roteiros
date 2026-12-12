require 'rails_helper'

RSpec.describe Psr::Copilot::ThreadStore do
  let(:account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).inbox }
  let(:conversation) { create(:conversation, account: account, inbox: inbox) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:other_agent) { create(:user, account: account, role: :agent) }
  let(:store) { described_class.new(account: account, conversation: conversation, user: agent) }
  let(:other_store) { described_class.new(account: account, conversation: conversation, user: other_agent) }

  after do
    Redis::Alfred.delete(store.storage_key)
    Redis::Alfred.delete(store.lock_key)
    Redis::Alfred.delete(other_store.storage_key)
    Redis::Alfred.delete(other_store.lock_key)
  end

  it 'persists threads isolated per account, conversation, and user with rolling TTL' do
    created = store.append_exchange(
      thread_id: nil,
      user_content: 'Resuma os interesses do cliente',
      assistant_content: 'Cliente busca Trancoso e Caraíva.',
      actions: { 'private_note_draft' => 'Resumo interno' },
      metadata: { 'model' => 'gpt-6-luna' }
    )

    expect(store.list.size).to eq(1)
    expect(other_store.list).to eq([])
    expect(created[:thread]['title']).to eq('Resuma os interesses do cliente')
    expect(created[:thread]['messages'].size).to eq(2)
    expect(created[:assistant_message]['actions']).to eq('private_note_draft' => 'Resumo interno')
    expect(Redis::Alfred.ttl(store.storage_key)).to be > 0
  end

  it 'appends follow-up exchanges to an existing thread and bounds total threads' do
    first = store.append_exchange(thread_id: nil, user_content: 'Primeira pergunta', assistant_content: 'Primeira resposta')
    follow_up = store.append_exchange(
      thread_id: first[:thread]['id'],
      user_content: 'Segunda pergunta',
      assistant_content: 'Segunda resposta'
    )

    expect(follow_up[:thread]['id']).to eq(first[:thread]['id'])
    expect(follow_up[:thread]['messages'].size).to eq(4)

    (described_class::MAX_THREADS + 2).times do |index|
      store.append_exchange(thread_id: nil, user_content: "Thread #{index}", assistant_content: "Resp #{index}")
    end

    expect(store.list.size).to eq(described_class::MAX_THREADS)
    expect(store.list.first['title']).to eq("Thread #{described_class::MAX_THREADS + 1}")
  end

  it 'deletes an existing thread and returns false for unknown thread ids' do
    created = store.append_exchange(thread_id: nil, user_content: 'Teste', assistant_content: 'Resposta')

    expect(store.delete('unknown-id')).to be(false)
    expect(store.delete(created[:thread]['id'])).to be(true)
    expect(store.list).to eq([])
  end

  it 'acquires and releases a short Redis lock around append_exchange and delete' do
    allow(store).to receive(:sleep)
    attempts = 0
    allow(Redis::Alfred).to receive(:set).and_wrap_original do |method, key, value, **kwargs|
      if key == store.lock_key
        attempts += 1
        next false if attempts == 1
      end
      method.call(key, value, **kwargs)
    end
    expect(Redis::Alfred).to receive(:delete_if_equals).with(store.lock_key, kind_of(String)).twice.and_call_original

    created = store.append_exchange(thread_id: nil, user_content: 'Com lock', assistant_content: 'Persistido')
    expect(attempts).to eq(2)
    expect(Redis::Alfred.get(store.lock_key)).to be_nil

    expect(store.delete(created[:thread]['id'])).to be(true)
    expect(Redis::Alfred.get(store.lock_key)).to be_nil
  end
end
